{
  config,
  lib,
  pkgs,
  ...
}:

let
  # ── Tunables ───────────────────────────────────────────────────────────────
  bucket = "radio";
  mountDir = "/var/lib/radio/music";
  garageS3Endpoint = "http://127.0.0.1:3900";
  garageRegion = "garage"; # matches services.garage.settings.s3_api.s3_region

  mount = "/stream";
  bitrateKbps = 128;
  # Burst on connect, pinned rather than Icecast's 64 KB default because
  # radio-video.nix shifts capture audio by it. Bytes = seconds × kbps × 125.
  burstBytes = config.eternatv.radioBurstSeconds * bitrateKbps * 125;

  # The public route (Pangolin) points here, never at Icecast: this nginx
  # passes only GETs of the mount, so the admin pages, status pages and source
  # logins stay on loopback.
  edgePort = 8001;

  controlSocket = "/run/radio-autodj/control.sock";
  icecast = config.services.icecast;
  secret = config.sops.placeholder;

  radioScript = pkgs.writeText "radio.liq" ''
    settings.log.stdout.set(true)
    settings.log.level.set(3)

    # `sudo radio-ctl music.reload` picks up new uploads. A restart would drop
    # every Icecast listener.
    settings.server.socket.set(true)
    settings.server.socket.path.set("${controlSocket}")

    music = playlist(
      id="music",
      reload=600,
      mode="randomize",
      "${mountDir}"
    )
    safe = mksafe(music)

    output.icecast(
      %mp3(bitrate=${toString bitrateKbps}),
      host="127.0.0.1",
      port=${toString icecast.listen.port},
      password=environment.get("ICECAST_SOURCE_PASSWORD"),
      mount="${mount}",
      name="trigkey radio",
      description="autoDJ from garage",
      safe
    )
  '';

  radioCtl = pkgs.writeShellScriptBin "radio-ctl" ''
    # One command to the radio's Liquidsoap: music.reload, music.skip, help.
    printf '%s\nquit\n' "$*" | ${pkgs.socat}/bin/socat - UNIX-CONNECT:${controlSocket}
  '';
in
{
  # ── Users ─────────────────────────────────────────────────────────────────
  # `radio` owns the rclone mount. icecast runs as the dynamic `icecast` user
  # that the nixpkgs module (26.05) allocates. liquidsoap is created by the
  # nixpkgs module.
  users.users.radio = {
    isSystemUser = true;
    group = "radio";
    home = "/var/lib/radio";
    createHome = false;
  };
  users.groups.radio = { };

  # The nixpkgs liquidsoap module creates the `liquidsoap` user; we just need
  # it to traverse `/var/lib/radio` and read the rclone FUSE mount, both
  # owned by `radio`.
  users.users.liquidsoap.extraGroups = [ "radio" ];

  # ── Secrets ───────────────────────────────────────────────────────────────
  # Icecast checks the source password and Liquidsoap sends it, so it is one
  # secret rendered into two files below. Keys:
  #
  #   radio/icecast-source-password, radio/icecast-admin-password: scalars
  #   radio/rclone-env:
  #     AWS_ACCESS_KEY_ID=...
  #     AWS_SECRET_ACCESS_KEY=...
  sops.secrets."radio/icecast-source-password" = { };
  sops.secrets."radio/icecast-admin-password" = { };
  sops.secrets."radio/rclone-env" = {
    owner = "radio";
  };

  # The upstream module writes icecast.xml into the world-readable nix store,
  # so the real one is a sops template, handed to its DynamicUser through
  # LoadCredential (see the icecast unit override below).
  sops.templates."icecast.xml" = {
    restartUnits = [ "icecast.service" ];
    content = ''
      <icecast>
        <hostname>${icecast.hostname}</hostname>

        <authentication>
          <admin-user>${icecast.admin.user}</admin-user>
          <admin-password>${secret."radio/icecast-admin-password"}</admin-password>
        </authentication>

        <paths>
          <logdir>/var/log/icecast</logdir> <!-- the unit's LogsDirectory -->
          <adminroot>${pkgs.icecast}/share/icecast/admin</adminroot>
          <webroot>${pkgs.icecast}/share/icecast/web</webroot>
          <alias source="/" dest="/status.xsl"/>
        </paths>

        <listen-socket>
          <port>${toString icecast.listen.port}</port>
          <bind-address>${icecast.listen.address}</bind-address>
        </listen-socket>

        <!-- No changeowner: the unit starts as its DynamicUser, not root. -->
        <security>
          <chroot>0</chroot>
        </security>

        <mount type="normal">
          <mount-name>${mount}</mount-name>
          <password>${secret."radio/icecast-source-password"}</password>
          <max-listeners>200</max-listeners>
          <burst-size>${toString burstBytes}</burst-size>
          <public>0</public>
        </mount>
      </icecast>
    '';
  };

  sops.templates."radio-autodj.env" = {
    owner = "liquidsoap";
    restartUnits = [ "radio-autodj.service" ];
    content = ''
      ICECAST_SOURCE_PASSWORD=${secret."radio/icecast-source-password"}
    '';
  };

  # ── FUSE: needed for `rclone mount --allow-other` ─────────────────────────
  # NixOS 26.11 makes FUSE opt-in: without enable there is no fusermount3
  # wrapper and no /etc/fuse.conf, so the mount fails.
  programs.fuse.enable = true;
  programs.fuse.userAllowOther = true;

  # ── State dirs ────────────────────────────────────────────────────────────
  systemd.tmpfiles.rules = [
    "d /var/lib/radio       0755 radio radio -"
    "d /var/lib/radio/music 0755 radio radio -"
  ];

  # ── rclone mount: garage bucket → ${mountDir} ─────────────────────────────
  systemd.services.rclone-radio = {
    description = "rclone FUSE mount of garage bucket '${bucket}' for liquidsoap";
    after = [
      "network-online.target"
      "garage.service"
    ];
    wants = [ "network-online.target" ];
    requires = [ "garage.service" ];
    wantedBy = [ "multi-user.target" ];

    # Inline rclone S3 remote called "radio" via env vars — no config file on
    # disk, secrets stay in the sops-managed env file.
    environment = {
      RCLONE_CONFIG_RADIO_TYPE = "s3";
      RCLONE_CONFIG_RADIO_PROVIDER = "Other";
      RCLONE_CONFIG_RADIO_ENDPOINT = garageS3Endpoint;
      RCLONE_CONFIG_RADIO_REGION = garageRegion;
      RCLONE_CONFIG_RADIO_FORCE_PATH_STYLE = "true";
      # Required so the named remote falls back to AWS_ACCESS_KEY_ID /
      # AWS_SECRET_ACCESS_KEY from the sops env file (without this, rclone
      # ignores them and tries anonymous access against garage).
      RCLONE_CONFIG_RADIO_ENV_AUTH = "true";
    };

    # rclone mount shells out to fusermount3; --allow-other only works when it
    # finds the setuid wrapper in /run/wrappers/bin (the in-store fusermount
    # exits with EPERM when called by a non-root user).
    path = [ "/run/wrappers" ];

    serviceConfig = {
      Type = "notify";
      User = "radio";
      Group = "radio";
      EnvironmentFile = config.sops.secrets."radio/rclone-env".path;
      ExecStart = lib.concatStringsSep " " [
        "${pkgs.rclone}/bin/rclone mount"
        "radio:${bucket}"
        mountDir
        "--read-only"
        "--allow-other"
        "--vfs-cache-mode full"
        "--dir-cache-time 1m"
        "--poll-interval 30s"
      ];
      ExecStop = "/run/wrappers/bin/fusermount3 -u ${mountDir}";
      Restart = "on-failure";
      RestartSec = "10s";
    };
  };

  # ── Icecast2 ──────────────────────────────────────────────────────────────
  # The upstream module gives the unit (DynamicUser, logs, reload). Its own
  # config file is unused: ExecStart reads the sops template above.
  services.icecast = {
    enable = true;
    hostname = "radio.ericsharma.xyz";
    listen = {
      address = "127.0.0.1";
      port = 8000;
    };
    admin = {
      user = "admin";
      # Required by the module, and lands in its unused store config.
      password = "unused-see-sops-template";
    };
  };

  systemd.services.icecast.serviceConfig = {
    LoadCredential = "icecast.xml:${config.sops.templates."icecast.xml".path}";
    ExecStart = lib.mkForce "${lib.getExe pkgs.icecast} -c %d/icecast.xml";
  };

  # ── Public edge: the stream only ──────────────────────────────────────────
  services.nginx = {
    enable = true;
    virtualHosts."radio-edge" = {
      listen = [
        {
          addr = "127.0.0.1";
          port = edgePort;
        }
      ];
      locations."= ${mount}" = {
        proxyPass = "http://127.0.0.1:${toString icecast.listen.port}";
        extraConfig = ''
          # GET (and HEAD) only: a source login is a PUT.
          limit_except GET { deny all; }
          # A live stream: pass each byte on as it arrives.
          proxy_buffering off;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        '';
      };
      locations."/".return = "404";
    };
  };

  # ── Liquidsoap stream ─────────────────────────────────────────────────────
  # `services.liquidsoap.streams.<name>` from nixpkgs creates a systemd unit
  # named `<name>.service`. We name it `radio-autodj` for clarity.
  services.liquidsoap.streams.radio-autodj = radioScript;

  systemd.services.radio-autodj = {
    after = [
      "icecast.service"
      "rclone-radio.service"
    ];
    requires = [
      "icecast.service"
      "rclone-radio.service"
    ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      EnvironmentFile = config.sops.templates."radio-autodj.env".path;
      # Holds the control socket.
      RuntimeDirectory = "radio-autodj";
    };
  };

  environment.systemPackages = [ radioCtl ];

  # ── Post-deploy one-time setup (manual) ───────────────────────────────────
  #
  # 1. Create the garage bucket and a read-only key:
  #      sudo garage bucket create radio
  #      sudo garage key create radio-ro
  #      sudo garage bucket allow radio --read --key radio-ro
  #      sudo garage key info radio-ro --show-secret
  #    Drop the access key + secret into `radio/rclone-env` via
  #    `sops secrets/secrets.yaml`.
  #
  # 2. Generate the icecast passwords into the two scalar secrets above
  #    (letters and digits only: they land in XML unescaped):
  #      openssl rand -hex 24
  #
  # 3. Upload audio into the bucket root (any S3 client; rclone copy works).
  #    Liquidsoap reloads the playlist every 10 minutes. For now:
  #      sudo radio-ctl music.reload
  #
  # 4. In Pangolin, route radio.ericsharma.xyz → 127.0.0.1:${toString edgePort}
  #    (blueprint: pangolin/blueprints/radio.yaml). Never 8000.
}
