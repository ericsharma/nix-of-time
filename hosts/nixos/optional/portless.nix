{
  config,
  lib,
  pkgs,
  ...
}:

# ── Portless LAN proxy — friendly *.local URLs for every LAN service ─────────
# TCP 443 serves HTTPS. TCP 80 only redirects. UDP 5353 is mDNS via Avahi.
# /var/lib/portless holds disposable route state. The public certificates
# live in certs/portless and systemd supplies this host's key from SOPS.
#
# LAN mode publishes each alias as an mDNS record through avahi, so any device
# on the Wi-Fi resolves the name without touching /etc/hosts or the router's
# DNS. `services.avahi.publish` below is what makes the announcements go out;
# portless drives it via `avahi-publish-address`.
#
# ── Sharing across hosts (gmktec and trigkey) ────────────────────────────────
# trigkey and gmktec both import this module. It activates the proxy only
# when `services.portless.aliases != {}`, so importing it alone does NOT
# stand up a daemon — set the option on each host that wants it.
#
# mDNS resolves conflicts by suffixing (`jellyfin-2.local`, unpredictable
# across reboots), so the two hosts must never publish the same alias name.
#
# The convention here: the host that owns the service publishes the bare name,
# and any other host prefixes its own host name. local-finance runs on :5174 on
# both boxes, so gmktec publishes `finance.local` (development happens there)
# and trigkey publishes `trigkey-finance.local`.
#
# Use a hyphen, not a dot, to prefix. Portless would publish `a.b` as the
# multi-label name `a.b.local`, and avahi answers for it, but the hosts' own
# resolver (nss-mdns `mdns4_minimal`) and Windows' built-in mDNS resolve
# single-label `.local` names only. `trigkey.finance.local` failed that way
# on trigkey itself, which broke it for etd and E.T.'s Browser (2026-12-17).
#
# The `.local` suffix itself is not negotiable. Portless has a `--tld` flag,
# but `resolveProxyConfig` in the CLI hard-sets `tld = "local"` whenever LAN
# mode is on, and LAN mode is what publishes the mDNS records. A name like
# `finance.trigkey` would need a real DNS server, not mDNS, since mDNS only
# ever answers for `.local` (RFC 6762).

let
  cfg = config.services.portless;
  aliases = cfg.aliases;
  enabled = aliases != { };
  host = config.networking.hostName;
  ca = ../../../certs/portless/ca.crt;
  cert = ../../../certs/portless + "/${host}.crt";

  # Fail the build if a new alias wasn't included when issuing the cert.
  # Wall-clock expiry is checked by blackbox, outside the Nix sandbox.
  checkedCert = pkgs.runCommand "portless-${host}.crt" { } ''
    ${lib.concatMapStringsSep "\n" (name: ''
      ${pkgs.openssl}/bin/openssl verify -no_check_time -purpose sslserver \
        -CAfile ${ca} -verify_hostname ${lib.escapeShellArg "${name}.local"} ${cert}
    '') (lib.attrNames aliases)}
    cp ${cert} "$out"
  '';

  reconcile = pkgs.writeShellScript "portless-reconcile" ''
        set -euo pipefail
        PATH=${
          lib.makeBinPath [
            pkgs.portless
            pkgs.coreutils
            pkgs.gnused
          ]
        }

        # Wait for the daemon to bind. `portless doctor` does not exist in 0.13.0
        # (the CLI has no such command, and polling it burned 30 seconds and then
        # raced the daemon for the route lock). The proxy writes its port into the
        # state dir once it listens, so wait for that file and then for a socket
        # that accepts a connection.
        port_file=$PORTLESS_STATE_DIR/proxy.port
        for _ in $(seq 1 30); do
          if [ -s "$port_file" ] && (exec 3<>/dev/tcp/127.0.0.1/"$(cat "$port_file")") 2>/dev/null; then
            break
          fi
          sleep 1
        done

        # `alias --force` overwrites an existing route, so rerunning the unit
        # changes nothing. Same idempotence contract as the *arr reconcile units.
    ${lib.concatMapStringsSep "\n" (
      name: "    portless alias ${name} ${toString aliases.${name}.port} --force"
    ) (lib.attrNames aliases)}

        # Drop any route portless still remembers that is no longer declared.
        # Portless persists routes to its state dir, so a removed alias here would
        # otherwise keep serving stale content on the next boot.
        #
        # `list` has no --json in 0.13.0; it prints one line per route, of the form
        #   https://sonarr.local  ->  localhost:8989  (alias)
        # Accept both the bare name and the old :1355 form, including dots
        # within an alias like gmktec.adguard.
        declared="${lib.concatStringsSep " " (lib.attrNames aliases)}"
        portless list 2>/dev/null \
          | sed -En 's|^[[:space:]]*https?://([^ /:]+)\.local(:[0-9]+)?[[:space:]].*|\1|p' \
          | while read -r n; do
              case " $declared " in
                *" $n "*) ;;
                *) portless alias --remove "$n" || true ;;
              esac
            done
  '';

in
{
  options.services.portless = {
    aliases = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }:
          {
            options = {
              port = lib.mkOption {
                type = lib.types.port;
                description = "Local TCP port to proxy `<alias>.local` to.";
              };
              name = lib.mkOption {
                type = lib.types.str;
                default = name;
                description = ''
                  Human-readable name for the service behind this alias, e.g.
                  "SABnzbd" for the `sabnzbd` alias. Nothing on this host reads
                  it — the proxy routes on the attribute key, which is the mDNS
                  name. It exists so monitoring/prometheus.nix can label the
                  Portless Services dashboard with something other than the slug.
                  Defaults to the alias itself.
                '';
              };
            };
          }
        )
      );
      default = { };
      example = {
        sonarr = {
          port = 8989;
          name = "Sonarr";
        };
        sabnzbd = {
          port = 8080;
          name = "SABnzbd";
        };
      };
      description = ''
        Map of alias name to the service behind it. Each entry becomes
        `<name>.local` on the LAN. Setting this to a non-empty value turns the
        module on; leaving it empty leaves the module inert, which is what lets
        trigkey glob this file harmlessly.
      '';
    };

    lanSubnet = lib.mkOption {
      type = lib.types.str;
      default = "192.168.0.0/24";
      description = "CIDR that the firewall admits to the proxy and to mDNS.";
    };
  };

  config = lib.mkIf enabled {
    # ── Avahi (mDNS) ───────────────────────────────────────────────────────────
    services.avahi = {
      enable = true;
      openFirewall = false; # LAN-only rule below
      nssmdns4 = true;
      settings.publish = {
        disable-publishing = false;
        publish-addresses = true;
        publish-workstation = true;
        # Portless runs as its own system user and publishes each name with
        # `avahi-publish-address`. Without this, avahi sets
        # `disable-user-service-publishing=yes` and every publish dies with
        # "Failed to create entry group: Not permitted" — the proxy still
        # serves, but no name ever resolves on the LAN.
        disable-user-service-publishing = false;
      };
    };

    security.pki.certificateFiles = [ ca ];
    sops.secrets.portless-key = {
      sopsFile = ../../../secrets + "/${host}/portless.yaml";
      key = "key";
      restartUnits = [ "portless.service" ];
    };

    # ── Proxy daemon ───────────────────────────────────────────────────────────
    users.users.portless = {
      isSystemUser = true;
      group = "portless";
      home = "/var/lib/portless";
    };
    users.groups.portless = { };

    systemd.services.portless = {
      description = "Portless proxy (LAN mode)";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
        "avahi-daemon.service"
      ];
      wants = [ "network-online.target" ];
      # portless spawns one avahi-publish-address per name and never respawns
      # one that exits. If avahi is not up yet, every child exits at once and
      # all names stay dark until portless restarts (2026-12-03 switch: portless
      # started 1 s before avahi). `after` alone does not order them, because
      # avahi is D-Bus/socket activated and so is not always in the same
      # transaction. `requires` pulls it in, and an avahi stop or restart now
      # also restarts portless, which republishes every name.
      requires = [ "avahi-daemon.service" ];
      # portless spawns avahi-publish-address to announce each name.
      path = [ pkgs.avahi ];
      environment = {
        PORTLESS_STATE_DIR = "/var/lib/portless";
        PORTLESS_LAN = "1";
        PORTLESS_SYSTEMD_BIND = "1";
        # Disable /etc/hosts sync — the box is a headless server, no browser
        # here needs a hosts entry, and portless would otherwise mutate a file
        # NixOS considers immutable.
        PORTLESS_SYNC_HOSTS = "0";
        HOME = "/var/lib/portless";
      };
      serviceConfig = {
        Type = "simple";
        LoadCredential = "server.key:${config.sops.secrets.portless-key.path}";
        ExecStart =
          "${pkgs.portless}/bin/portless proxy start --lan --foreground"
          + " --port 443 --https --skip-trust --cert ${checkedCert} --key %d/server.key";
        Restart = "on-failure";
        RestartSec = "10s";

        User = "portless";
        Group = "portless";
        StateDirectory = "portless";
        StateDirectoryMode = "0750";

        # The same process binds both 443 and the port 80 redirect.
        AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
        CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];

        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
        ReadWritePaths = [ "/var/lib/portless" ];
      };
    };

    # ── Alias reconcile ────────────────────────────────────────────────────────
    # Same pattern as prowlarr-reconcile: an oneshot that drives the running
    # daemon's CLI to match what is declared in Nix. Portless has no config
    # file we can pin from a module, so this is where the declarative story
    # lives.
    systemd.services.portless-reconcile = {
      description = "Reconcile portless aliases against the declared list";
      after = [ "portless.service" ];
      partOf = [ "portless.service" ];
      requires = [ "portless.service" ];
      wantedBy = [ "multi-user.target" ];
      restartTriggers = [ reconcile ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = "portless";
        Group = "portless";
        Environment = [
          "PORTLESS_STATE_DIR=/var/lib/portless"
          "HOME=/var/lib/portless"
        ];
        ExecStart = reconcile;

        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        # `alias` takes a lock file in the state dir before it writes a route.
        # Without this the whole of /var/lib is read-only under
        # ProtectSystem=strict, the lock cannot be made, and the unit fails
        # with "Failed to acquire route lock" — which reads like a race and is
        # not one.
        ReadWritePaths = [ "/var/lib/portless" ];
      };
    };

    # Both listeners bind directly. Keep the redirect, HTTPS and mDNS LAN-only.
    networking.firewall.extraInputRules = ''
      ip saddr ${cfg.lanSubnet} tcp dport { 80, 443 } accept comment "portless proxy from LAN"
      ip saddr ${cfg.lanSubnet} udp dport 5353 accept comment "mDNS (avahi) from LAN"
    '';
  };
}
