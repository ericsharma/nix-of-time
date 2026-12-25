{ config, pkgs, ... }:

# Sessions come back after a reboot: what tmux-resurrect and continuum did for
# the old tmux workspace. trigkey is the client that sees every
# machine (`mm hosts`), so the checkpoint is taken here, for all of them:
# ~/.config/manymux/checkpoint.toml. An agent comes back on its last
# conversation in the same directory, without its first prompt (`claude
# --continue`; the same for codex, gemini, grok and agy); shells as login
# shells there.
#
# - manymux-checkpoint.timer: every 15 minutes, keep a dated copy of the last
#   checkpoint, then save a new one. No save while no session runs anywhere
#   (a node that just started), so an empty node cannot overwrite a good file.
# - manymux-restore.service: once when trigkey starts. A restore leaves every
#   session that still runs alone, so it only puts back trigkey's own (and
#   another machine's, if it went down too).
#
# After gmktec or the m1-mini alone reboots: `mm checkpoint restore --host <it>`.
# An older checkpoint: copy one from ~/.local/state/manymux/checkpoints/ over
# ~/.config/manymux/checkpoint.toml, then `mm checkpoint restore`.
#
# NOT backed up — the checkpoints are rewritten every 15 minutes.
let
  copies = 96; # one day of 15-minute copies
  save = pkgs.writeShellApplication {
    name = "manymux-checkpoint-save";
    runtimeInputs = [
      pkgs.manymux
      pkgs.coreutils
      pkgs.findutils
    ];
    text = ''
      file=$HOME/.config/manymux/checkpoint.toml
      dir=''${XDG_STATE_HOME:-$HOME/.local/state}/manymux/checkpoints
      if [ "$(mm ls 2>/dev/null)" = "no sessions" ]; then
        echo "no sessions running; keeping the last checkpoint"
        exit 0
      fi
      mkdir -p "$dir"
      if [ -f "$file" ]; then
        cp "$file" "$dir/$(date +%Y%m%d-%H%M).toml"
        # Dated names sort by time: newest first, remove all after the first ${toString copies}.
        find "$dir" -maxdepth 1 -name '*.toml' | sort -r | tail -n +${toString (copies + 1)} | xargs -r rm -f
      fi
      # `mm` exits 1 when it cannot describe one session, although it wrote the
      # others: a shell in a deleted worktree kept this unit red for 15 hours
      # (2026-12-24). That is a warning. Only a file that was not written fails.
      before=$(stat -c %y "$file" 2>/dev/null || true)
      status=0
      mm checkpoint save || status=$?
      [ "$status" -eq 0 ] && exit 0
      if [ "$(stat -c %y "$file" 2>/dev/null || true)" = "$before" ]; then
        echo "error: the checkpoint was not written" >&2
        exit "$status"
      fi
      echo "warning: the checkpoint was written without the sessions named above" >&2
    '';
  };
  restore = pkgs.writeShellApplication {
    name = "manymux-restore";
    runtimeInputs = [
      pkgs.manymux
      pkgs.coreutils
      pkgs.gnugrep
    ];
    text = ''
      # The node and etd (for the other machines) may still be starting.
      for _ in $(seq 30); do
        mm ls >/dev/null 2>&1 && break
        sleep 1
      done
      for _ in $(seq 60); do
        [ -S "$HOME/.local/state/etd/etd.sock" ] && break
        sleep 1
      done
      mm checkpoint show
      # One machine at a time. Only trigkey's own sessions decide success: a
      # laptop that sleeps used to fail the whole unit on every boot and every
      # deploy (2026-12). Another machine gets three tries a minute apart, so
      # after a power cut gmktec has time to come up, then a warning.
      status=0
      mapfile -t hosts < <(grep -oP '^host = "\K[^"]+' "$HOME/.config/manymux/checkpoint.toml" | sort -u)
      for host in "''${hosts[@]}"; do
        if [ "$host" = trigkey ]; then
          mm checkpoint restore --host trigkey || status=1
          continue
        fi
        for try in 1 2 3; do
          mm checkpoint restore --host "$host" && break
          if [ "$try" = 3 ]; then
            echo "warning: $host not reachable, its sessions were not restored. Later: mm checkpoint restore --host $host"
          else
            sleep 60
          fi
        done
      done
      exit "$status"
    '';
  };
  # The units reach the other machines through etd (etd-ssh), not ssh.
  env = [
    "MM_SSH=${config.services.etd.package}/bin/etd-ssh"
    "PATH=/run/wrappers/bin:/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin"
  ];
in
{
  systemd.user.services.manymux-checkpoint = {
    Unit.Description = "Save the manymux sessions of every machine";
    Service = {
      Type = "oneshot";
      ExecStart = "${save}/bin/manymux-checkpoint-save";
      Environment = env;
    };
  };

  systemd.user.timers.manymux-checkpoint = {
    Unit.Description = "Save the manymux sessions every 15 minutes";
    Timer = {
      OnBootSec = "15min";
      OnUnitActiveSec = "15min";
    };
    Install.WantedBy = [ "timers.target" ];
  };

  systemd.user.services.manymux-restore = {
    Unit = {
      Description = "Start the saved manymux sessions again after a reboot";
      After = [
        "manymux.service"
        "etd.service"
      ];
      Wants = [ "etd.service" ];
      Requires = [ "manymux.service" ];
      # Once per boot. Not on a deploy: a restore while everything runs
      # would do nothing, but it has no business running then.
      X-RestartIfChanged = false;
    };
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${restore}/bin/manymux-restore";
      Environment = env;
    };
    Install.WantedBy = [ "default.target" ];
  };
}
