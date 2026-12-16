{
  config,
  lib,
  pkgs,
  ...
}:

let
  port = 7878;
  servarrApi = import ./servarr-api.nix { inherit pkgs; };

  reconcile = pkgs.writeShellScript "radarr-reconcile" ''
    set -euo pipefail

    PATH=${
      pkgs.lib.makeBinPath [
        pkgs.curl
        pkgs.jq
        pkgs.coreutils
      ]
    }

    api_url="http://127.0.0.1:${toString port}/api/v3"
    key="$RADARR__AUTH__APIKEY"
    . ${servarrApi}

    wait_ready

    ensure_root_folder /data/media/movies

    # Rename each imported film to "{Movie Title} ({Release Year}) {Quality
    # Full}" instead of keeping the release name. Off by default in Radarr.
    set_config naming '.renameMovies = true'

    # Refuse to import when / would drop below 50 GB free. /data shares the root
    # disk with every service's state, so a full disk breaks more than media.
    set_config mediamanagement '.minimumFreeSpaceWhenImporting = 51200'

    sab="$(
      api GET /downloadclient/schema \
        | jq -e 'map(select(.implementation == "Sabnzbd")) | .[0] // empty'
    )" || { echo "no Sabnzbd entry in Radarr's download client schema" >&2; exit 1; }
    # Category "movies" matches the [[movies]] category in sabnzbd.ini, so
    # finished films land in /data/usenet/complete/movies — same filesystem as
    # the root folder above, which is what lets Radarr hardlink instead of copy.
    upsert downloadclient SABnzbd "$(sabnzbd_payload "$(cat ${
      config.sops.secrets."sabnzbd/api-key".path
    })" movies <<<"$sab")"
  '';
in
{
  # ── Radarr (film management) ─────────────────────────────────────────────────
  # Port: 7878 (LAN only, see the nftables rule below)
  # Config: this module. config.xml comes from `settings` as RADARR__* env vars;
  #   the root folder and the SABnzbd download client are reconciled through the
  #   REST API by radarr-reconcile.service.
  # Data: /var/lib/radarr (SQLite), library at /data/media/movies
  # NOT backed up — the database holds only the film list and history, both
  # rebuilt from the library and the indexer. The library itself is
  # re-downloadable; see ./media-storage.nix.

  # restartUnits: a changed key must reach the running app and be pushed back
  # through the reconcile, or the stored objects keep the old value.
  sops.secrets."radarr/env".restartUnits = [
    "radarr.service"
    "radarr-reconcile.service"
    # Prowlarr stores this key in its app link, so that must be rewritten too.
    "prowlarr-reconcile.service"
  ];

  services.radarr = {
    enable = true;
    # openFirewall would publish 7878 on every interface. The scoped nftables
    # rule below is narrower.
    openFirewall = false;
    environmentFiles = [ config.sops.secrets."radarr/env".path ];
    settings = {
      server = {
        inherit port;
        bindaddress = "*";
      };
      # Same posture as Prowlarr: RFC1918 clients — all the firewall admits —
      # skip the login entirely, so no account is ever created.
      auth = {
        method = "Forms";
        required = "DisabledForLocalAddresses";
      };
      update.mechanism = "external";
      log.analyticsEnabled = false;
    };
  };

  # The upstream module declares this user; add only the shared group that lets
  # Radarr read SABnzbd's output and hardlink it into /data/media/movies.
  users.users.radarr.extraGroups = [ "media" ];

  systemd.services.radarr = {
    unitConfig.RequiresMountsFor = "/data";
    serviceConfig = {
      # 0002 keeps the setgid `media` group writable on everything Radarr
      # creates in the library. mkForce: the 26.05 radarr module sets 0022.
      UMask = lib.mkForce "0002";
      ReadWritePaths = [ "/data" ];
    };
  };

  systemd.services.radarr-reconcile = {
    description = "Reconcile Radarr root folder and download client";
    after = [
      "radarr.service"
      "sabnzbd.service"
    ];
    requires = [ "radarr.service" ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [ reconcile ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      EnvironmentFile = config.sops.secrets."radarr/env".path;
      ExecStart = reconcile;
      # Runs as root only to read the SABnzbd API key; it touches nothing else.
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
    };
  };

  # LAN subnet only. Radarr asks for no login from a local address, so whoever
  # reaches this port controls the library.
  networking.firewall.extraInputRules = ''
    ip saddr 192.168.0.0/24 tcp dport ${toString port} accept comment "radarr web UI from LAN"
  '';
}
