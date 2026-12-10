{ config, pkgs, ... }:

# Heartbeat for the GCP watchdog (hosts/nixos/gcp-watchdog): every 15 minutes,
# one message on a private ntfy.sh topic. The watchdog alerts when none has
# arrived for 45 minutes. gmktec's only public route is behind Pangolin SSO,
# so a probe from outside cannot tell whether gmktec itself is up.
#
# ntfy.sh allows 250 anonymous messages per day per IP, shared by the whole
# house; 96 a day leaves room. Do not shorten the interval below ~10 minutes.
{
  sops.secrets."ntfy/heartbeat-topic".sopsFile = ../../../secrets/watchdog.yaml;

  systemd.services.watchdog-heartbeat = {
    description = "Heartbeat to the GCP watchdog via ntfy.sh";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      LoadCredential = "topic:${config.sops.secrets."ntfy/heartbeat-topic".path}";
      ExecStart = pkgs.writeShellScript "watchdog-heartbeat" ''
        exec ${pkgs.curl}/bin/curl -sf -m 20 -o /dev/null -H "Priority: min" \
          -d gmktec "https://ntfy.sh/$(cat "$CREDENTIALS_DIRECTORY/topic")"
      '';
    };
  };
  systemd.timers.watchdog-heartbeat = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*:0/15";
      Persistent = true;
    };
  };
}
