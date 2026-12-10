{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:

# Watchdog outside the house: an Always Free e2-micro in GCP project
# aptos-glass-door (us-east1-b). Every minute it checks the public edge, a few
# trigkey routes and gmktec's heartbeat, pushes to ntfy.sh when something goes
# down or comes back, and publishes the result at https://status.ericsharma.xyz.
# Grafana and Home Assistant run on trigkey, so they cannot report a house
# outage; this can. Use and fix: docs/services/watchdog.md.
#
# Does not import ../common: that pulls in eric's password from secrets.yaml,
# which this internet-facing host must not be able to read. Root by key only.
let
  # One line per check: name|kind|target|expected|label. kind http: expected
  # is the status code. kind tcp: host:port must accept a connection. kind
  # heartbeat: a message on the heartbeat topic within the last `expected`
  # minutes. `label` is what the status page shows.
  # flix (gmktec's only route) sits behind Pangolin SSO, which answers 401
  # before the request reaches gmktec, so gmktec is covered by the heartbeat.
  checks = [
    "pangolin|http|https://pangolin.ericsharma.xyz/|200|Pangolin dashboard"
    "racknerd-pangolin|tcp|172.245.86.223:443||Edge node 1"
    "racknerd|tcp|198.46.199.125:443||Edge node 2"
    "vault|http|https://vault.ericsharma.xyz/alive|200|trigkey: Vaultwarden"
    "polygons|http|https://polygons.ericsharma.xyz/|200|trigkey: Polygons site"
    "gmktec|heartbeat||45|gmktec heartbeat" # 3 missed 15-minute beats (gmktec/watchdog-heartbeat.nix)
  ];

  # Consecutive failed runs before an alert. One run per minute.
  failThreshold = 3;

  statusUrl = "https://status.ericsharma.xyz";

  # The page is static; it reads status.json, which the check writes each run.
  page = pkgs.writeTextDir "index.html" (builtins.readFile ./status.html);

  watchdog = pkgs.writeShellScript "watchdog" ''
    set -uo pipefail
    PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.curl
        pkgs.gnugrep
        pkgs.bash
        pkgs.jq
      ]
    }
    alert_topic=$(cat "$CREDENTIALS_DIRECTORY/alert-topic")
    hb_topic=$(cat "$CREDENTIALS_DIRECTORY/heartbeat-topic")
    now=$(date +%s)
    pub="$STATE_DIRECTORY/public" events="$STATE_DIRECTORY/events.log"
    mkdir -p "$pub"
    down_new=() up_new=() rows=()

    # Returns 0 up, 1 down, 2 unknown (the watchdog could not ask).
    probe() {
      local kind=$1 target=$2 expected=$3 code
      case $kind in
        http)
          code=$(curl -s -o /dev/null -m 15 -w '%{http_code}' "$target") || return 1
          [ "$code" = "$expected" ]
          ;;
        tcp)
          timeout 10 bash -c "</dev/tcp/''${target%:*}/''${target##*:}" 2>/dev/null
          ;;
        heartbeat)
          local body
          body=$(curl -sf -m 15 "https://ntfy.sh/$hb_topic/json?poll=1&since=''${expected}m") || return 2
          grep -q '"event":"message"' <<<"$body"
          ;;
      esac
    }

    while IFS='|' read -r name kind target expected label; do
      [ -n "$name" ] || continue
      fails_f="$STATE_DIRECTORY/$name.fails" down_f="$STATE_DIRECTORY/$name.down"
      since_f="$STATE_DIRECTORY/$name.since"
      [ -f "$since_f" ] || echo "$now" > "$since_f"
      probe "$kind" "$target" "$expected"; rc=$?
      if [ $rc -eq 0 ]; then
        rm -f "$fails_f"
        if [ -f "$down_f" ]; then
          mins=$(( (now - $(cat "$down_f")) / 60 ))
          up_new+=("$name (down ~$mins min)")
          rm -f "$down_f"
          echo "$now" > "$since_f"
          echo "$now $name up" >> "$events"
        fi
        status=up
      elif [ $rc -eq 1 ]; then
        fails=$(( $(cat "$fails_f" 2>/dev/null || echo 0) + 1 ))
        echo $fails > "$fails_f"
        # A heartbeat window is already 45 minutes; alert on the first miss.
        threshold=${toString failThreshold}
        [ "$kind" = heartbeat ] && threshold=1
        if [ $fails -ge $threshold ] && [ ! -f "$down_f" ]; then
          echo "$now" > "$down_f"
          echo "$now" > "$since_f"
          echo "$now $name down" >> "$events"
          down_new+=("$name")
        fi
        echo "$name: down ($fails)" >&2
        if [ -f "$down_f" ]; then status=down; else status=failing; fi
      else
        if [ -f "$down_f" ]; then status=down; else status=unknown; fi
      fi
      rows+=("$name|$label|$status|$(cat "$since_f")")
    done <<'EOF'
    ${lib.concatStringsSep "\n" checks}
    EOF

    # Keep the last 200 changes; the page shows the newest 30.
    if [ -f "$events" ]; then
      tail -n 200 "$events" > "$events.tmp" && mv "$events.tmp" "$events"
    fi
    printf '%s\n' "''${rows[@]}" | jq -R -s \
      --argjson now "$now" \
      --rawfile ev <(tail -n 30 "$events" 2>/dev/null || true) '
      { updated: $now,
        checks: (split("\n") | map(select(length > 0) | split("|")
          | {name: .[0], label: .[1], status: .[2], since: (.[3] | tonumber)})),
        events: ($ev | split("\n") | map(select(length > 0) | split(" ")
          | {t: (.[0] | tonumber), name: .[1], change: .[2]}) | reverse) }' \
      > "$pub/status.json.tmp" && mv "$pub/status.json.tmp" "$pub/status.json"

    send() { # title priority tags body
      curl -s -m 15 -o /dev/null -H "Title: $1" -H "Priority: $2" -H "Tags: $3" \
        -H "Click: ${statusUrl}" -d "$4" "https://ntfy.sh/$alert_topic" \
        || echo "ntfy send failed" >&2
    }
    if [ ''${#down_new[@]} -gt 0 ]; then
      send "DOWN: ''${down_new[*]}" high rotating_light \
        "Seen from GCP. All of vault, polygons and gmktec down at once means the house is offline."
    fi
    if [ ''${#up_new[@]} -gt 0 ]; then
      send "Recovered: ''${up_new[*]}" default white_check_mark "Seen from GCP."
    fi
    exit 0
  '';

  # Monday 09:00: proof the watchdog itself is alive. No message on a Monday
  # means the VM is down.
  weekly = pkgs.writeShellScript "watchdog-weekly" ''
    set -uo pipefail
    PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.curl
        pkgs.gnused
      ]
    }
    down=$(cd "$STATE_DIRECTORY" && ls *.down 2>/dev/null | sed 's/\.down$//' | tr '\n' ' ')
    curl -s -m 15 -o /dev/null -H "Title: Watchdog alive" -H "Priority: low" -H "Tags: dog" \
      -H "Click: ${statusUrl}" -d "Weekly check-in. Down now: ''${down:-nothing}" \
      "https://ntfy.sh/$(cat "$CREDENTIALS_DIRECTORY/alert-topic")"
  '';

  # A static user, not DynamicUser: Caddy has to read public/status.json, and
  # a DynamicUser state directory sits under the 0700 /var/lib/private.
  unitDefaults = {
    Type = "oneshot";
    User = "watchdog";
    Group = "watchdog";
    StateDirectory = "watchdog";
    StateDirectoryMode = "0755";
    UMask = "0022";
    LoadCredential = [
      "alert-topic:${config.sops.secrets."ntfy/alert-topic".path}"
      "heartbeat-topic:${config.sops.secrets."ntfy/heartbeat-topic".path}"
    ];
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    NoNewPrivileges = true;
  };
in
{
  imports = [ (modulesPath + "/virtualisation/google-compute-image.nix") ];

  networking.hostName = "gcp-watchdog";
  system.stateVersion = "26.11";

  # ── Secrets ──────────────────────────────────────────────────────────────────
  sops.defaultSopsFile = ../../../secrets/watchdog.yaml;
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
  sops.secrets."ntfy/alert-topic" = { };
  sops.secrets."ntfy/heartbeat-topic" = { };

  # ── Checks ───────────────────────────────────────────────────────────────────
  users.users.watchdog = {
    isSystemUser = true;
    group = "watchdog";
  };
  users.groups.watchdog = { };

  systemd.services.watchdog = {
    description = "Check the homelab from outside and push changes to ntfy";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = unitDefaults // {
      ExecStart = watchdog;
    };
  };
  systemd.timers.watchdog = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnCalendar = "minutely";
  };

  systemd.services.watchdog-weekly = {
    description = "Weekly watchdog check-in to ntfy";
    serviceConfig = unitDefaults // {
      ExecStart = weekly;
    };
  };
  systemd.timers.watchdog-weekly = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Mon 09:00";
      Persistent = true;
    };
  };

  # ── Status page ──────────────────────────────────────────────────────────────
  # Served from this VM, not through Pangolin, so it stays up when the house or
  # the edge is down. DNS: a grey-cloud (DNS only) A record in Cloudflare,
  # status.ericsharma.xyz → this VM's static IP; it overrides the wildcard that
  # points at the Pangolin nodes. The sslip.io name needs no DNS of ours, so it
  # still works if Cloudflare or the record is the thing that broke.
  services.caddy = {
    enable = true;
    email = "contact@ericsharma.xyz";
    virtualHosts."status.ericsharma.xyz, 136-108-91-145.sslip.io".extraConfig = ''
      encode gzip
      header {
        X-Content-Type-Options nosniff
        Referrer-Policy no-referrer
        -Server
      }
      handle /status.json {
        root * /var/lib/watchdog/public
        header Cache-Control no-store
        file_server
      }
      handle {
        root * ${page}
        file_server
      }
    '';
  };

  # ── Nix ──────────────────────────────────────────────────────────────────────
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  # 30 GB disk (the free-tier limit). Deploys copy closures in from gmktec.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  nix.optimise.automatic = true;
  documentation.nixos.enable = false;

  time.timeZone = "America/New_York";
  services.journald.settings.Journal.SystemMaxUse = "200M";

  # 1 GB RAM. Activation and nix copy need headroom.
  zramSwap = {
    enable = true;
    memoryPercent = 100;
  };

  # ── SSH and firewall ─────────────────────────────────────────────────────────
  # GCP's firewall admits 22 from the home IP and IAP only, and 80/443 from
  # anywhere (docs/services/watchdog.md). Deploys run as root from gmktec or
  # trigkey.
  # The GCE profile turns OS Login on. Its PAM account module refuses root
  # ("Access denied for user root by PAM account configuration"), so deploys
  # could not log in. Root keys come from this file instead.
  security.googleOsLogin.enable = lib.mkForce false;
  networking.firewall.enable = true;
  networking.firewall.allowedTCPPorts = [
    22
    80 # ACME HTTP-01 and the redirect to HTTPS
    443
  ];
  services.openssh.settings.PasswordAuthentication = false;
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO5VwnSo02kL3IXOVayB8NGXykpqML1aysXuxX5iLhjS trigkey"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBbzujAWHoq5q6WUSqYt6sVfBp4LjrD9wm+e0kP3x14b gmktec-deploy"
  ];
}
