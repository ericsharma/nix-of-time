{ pkgs, config, ... }:

let
  # Free-text notes on your taste, given to Claude with the watch history. The
  # Jellyfin library is small, so this steers the picks more than the history
  # does. Edit, deploy, then: systemctl start seerr-recs
  tasteNotes = "";
in
{
  # ── Seerr AI recommendations ───────────────────────────────────────────────
  # Weekly picks into Seerr without requesting anything: picks land on the
  # Seerr watchlist ("Your Watchlist" on Discover) and a few "For you: ..."
  # keyword rows sit right after it. See ./seerr-recs.py.
  #
  # Uses Claude through `claude -p` on the subscription logged in for eric
  # (~/.claude/.credentials.json), not an API key: a subscription token must not
  # be handed to a third-party app, but Claude Code itself may run it.
  # Log in again if runs fail with an auth error: `claude` then `/login`.
  #
  # Data: /var/lib/seerr-recs/state.json — which watchlist entries and sliders
  #   this job owns. NOT backed up: losing it only means last week's picks stay
  #   on the watchlist until removed by hand.

  systemd.services.seerr-recs = {
    description = "Weekly AI recommendations into Seerr (watchlist and Discover rows)";
    after = [
      "seerr.service"
      "jellyfin.service"
      "network-online.target"
    ];
    wants = [ "network-online.target" ];
    requires = [ "seerr.service" ];
    environment = {
      HOME = "/home/eric";
      CLAUDE_BIN = "/etc/profiles/per-user/eric/bin/claude";
      RECS_TASTE_FILE = "${pkgs.writeText "seerr-recs-taste" tasteNotes}";
    };
    serviceConfig = {
      Type = "oneshot";
      # eric, because the Claude login lives in eric's home.
      User = "eric";
      StateDirectory = "seerr-recs";
      # settings.json holds both the Seerr and Jellyfin API keys and is only
      # readable by Seerr's DynamicUser; systemd copies it in as root.
      LoadCredential = "seerr-settings:${config.services.seerr.configDir}/settings.json";
      ExecStart = "${pkgs.python3}/bin/python3 -I ${./seerr-recs.py}";
      TimeoutStartSec = "20min";
      NoNewPrivileges = true;
      PrivateTmp = true;
    };
  };

  systemd.timers.seerr-recs = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "Sun 10:00";
      Persistent = true;
      RandomizedDelaySec = "30m";
    };
  };
}
