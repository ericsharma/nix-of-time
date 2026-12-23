{ config, pkgs, ... }:

# manymux node (`mm daemon`) for the primary user: it owns this machine's
# terminal sessions. trigkey reaches it with `ssh <host> mm agent`; the E.T.
# app reaches it through etd on trigkey. Plan: ~/et-ios/docs/PLAN-manymux.md.
#
# environment.systemPackages, not home.packages: a non-interactive ssh here
# has /run/current-system/sw/bin in PATH but not the per-user profile.
#
# A darwin-rebuild that changes the agent (a manymux bump) reloads the agent
# but does NOT stop a node that is already running with sessions: the new `mm
# daemon` exits with "something is already listening" and launchd retries every
# 10 s (seen 2026-12-22: the node had run the Oct 31 build since boot). It takes
# over when that node has no sessions left. To restart now:
# docs/services/manymux.md.
#
# NOT backed up — sessions live in memory; the config is empty on this host.
let
  user = config.system.primaryUser;
  home = config.users.users.${user}.home;
  # Claude Code here is the self-updating install in ~/.claude/local, which
  # the shell only knows as an alias. The node runs a session's command
  # without a shell, so `mm new claude` (and E.T.'s New session > Claude)
  # needs a real `claude` on PATH.
  claude = pkgs.writeShellScriptBin "claude" ''
    exec ${home}/.claude/local/claude "$@"
  '';
in
{
  environment.systemPackages = [
    pkgs.manymux
    claude
  ];

  launchd.user.agents.manymux.serviceConfig = {
    # --no-notify: headless; bells reach the phone through etd on trigkey.
    # `mm stop` first ends a node that some `mm` command started while this one
    # was down; without --force it leaves a node with sessions alone (Board
    # #113, the same as ExecStartPre in etd's systemd unit).
    ProgramArguments = [
      "/bin/sh"
      "-c"
      "\"$0\" stop; exec \"$0\" \"$@\""
      "${pkgs.manymux}/bin/mm"
      "daemon"
      "--no-notify"
    ];
    # launchd's default PATH is only /usr/bin:/bin:/usr/sbin:/sbin; sessions
    # started with a command (not a login shell) find programs through this.
    EnvironmentVariables.PATH = builtins.concatStringsSep ":" [
      "${home}/.nix-profile/bin"
      "/run/current-system/sw/bin"
      "/nix/var/nix/profiles/default/bin"
      "/opt/homebrew/bin"
      "/usr/local/bin"
      "/usr/bin"
      "/bin"
      "/usr/sbin"
      "/sbin"
    ];
    RunAtLoad = true;
    KeepAlive = true;
    StandardErrorPath = "${home}/Library/Logs/manymux-daemon.log";
  };
}
