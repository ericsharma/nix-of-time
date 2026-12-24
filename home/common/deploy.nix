{
  pkgs,
  lib,
  inventory,
  ...
}:

# `deploy [-n] [host...]` switches NixOS hosts from ~/nixos-config.
#   deploy                 this machine (nh os switch, with its diff)
#   deploy gmktec racknerd those hosts, over ssh (nixos-rebuild --target-host)
#   deploy all             every host in inventory.deployTargets, in name order
#   deploy -n ...          print the commands, run nothing
# Targets: inventory.nix `deployTargets`. A real program, not an alias, so a
# non-interactive shell (an agent, ssh host cmd) can run it.
# `rebuild` is the same program under its old name.
let
  targets = inventory.deployTargets;
  deploy = pkgs.writeShellApplication {
    name = "deploy";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.util-linux
    ];
    text = ''
      flake=''${DEPLOY_FLAKE:-$HOME/nixos-config}
      self=$(uname -n)
      dry=()
      if [ "''${1:-}" = "-n" ]; then
        dry=(echo)
        shift
      fi

      declare -A target=(
        ${lib.concatStrings (lib.mapAttrsToList (h: t: "[${h}]=\"${toString t}\" ") targets)}
      )

      hosts=("$@")
      if [ ''${#hosts[@]} -eq 0 ]; then
        hosts=("$self")
      elif [ "''${hosts[0]}" = all ]; then
        hosts=(${lib.concatStringsSep " " (lib.attrNames targets)})
      fi

      # One deploy at a time per machine. Two at once collide on nh's fixed
      # systemd-run unit name and the second fails with "Privileged steps
      # failed" (trigkey, 2026-12-17, two agents). Wait instead. The lock is
      # taken before the staleness check, so a deploy that waited checks
      # again against what the first one pushed.
      if [ ''${#dry[@]} -eq 0 ]; then
        exec 9>"/tmp/deploy-$(id -u).lock"
        if ! flock -n 9; then
          echo "deploy: another deploy is running on $self; waiting (up to 30 min)" >&2
          flock -w 1800 9 || { echo "deploy: gave up waiting for the other deploy" >&2; exit 1; }
        fi
      fi

      # A deploy builds this checkout. If the remote has commits it lacks,
      # the deploy rolls back whatever another session already deployed from
      # them (gmktec, twice on 2026-12-16). Refuse; DEPLOY_STALE_OK=1 skips.
      if [ ''${#dry[@]} -eq 0 ] && [ -z "''${DEPLOY_STALE_OK:-}" ]; then
        if git -C "$flake" fetch -q 2>/dev/null; then
          behind=$(git -C "$flake" rev-list --count 'HEAD..@{u}' 2>/dev/null || echo 0)
          if [ "$behind" != 0 ]; then
            echo "deploy: $flake is $behind commit(s) behind its upstream; git pull first (or DEPLOY_STALE_OK=1)" >&2
            exit 1
          fi
        else
          echo "deploy: git fetch failed, so newer commits were not checked" >&2
        fi
      fi

      # One deploy at a time per target, whichever machine starts it: the
      # flock above sees only this machine's deploys. `etd lock run` waits
      # for the lock <host>/deploy on the Board, runs the switch and gives it
      # back (etd Board #143); a Board that does not answer never stops it.
      # An etd without `etd lock`, or none: the switch runs as before.
      locked() {
        local h=$1
        shift
        if [ ''${#dry[@]} -eq 0 ] && command -v etd >/dev/null 2>&1 && etd lock help >/dev/null 2>&1; then
          etd lock run "$h/deploy" -- "$@"
        else
          "''${dry[@]}" "$@"
        fi
      }

      for h in "''${hosts[@]}"; do
        if [ "$h" = "$self" ]; then
          locked "$h" nh os switch "$flake"
          continue
        fi
        if [[ ! -v target[$h] ]]; then
          echo "deploy: unknown host '$h' (known: ''${!target[*]})" >&2
          exit 1
        fi
        t=''${target[$h]}
        if [ -z "$t" ]; then
          echo "deploy: run 'deploy' on $h itself" >&2
          exit 1
        fi
        sudo=(--sudo)
        if [[ $t == root@* ]]; then
          sudo=()
        fi
        locked "$h" nixos-rebuild switch --flake "$flake#$h" --target-host "$t" "''${sudo[@]}"
      done
    '';
  };
in
{
  home.packages = [
    deploy
    (pkgs.writeShellScriptBin "rebuild" ''exec ${deploy}/bin/deploy "$@"'')
  ];
}
