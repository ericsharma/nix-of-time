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

      for h in "''${hosts[@]}"; do
        if [ "$h" = "$self" ]; then
          "''${dry[@]}" nh os switch "$flake"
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
        if [ "$h" = docker-services ] && [ "$self" != trigkey ]; then
          echo "deploy: docker-services (10.0.100.10) is reachable from trigkey only" >&2
          exit 1
        fi
        sudo=(--sudo)
        if [[ $t == root@* ]]; then
          sudo=()
        fi
        "''${dry[@]}" nixos-rebuild switch --flake "$flake#$h" --target-host "$t" "''${sudo[@]}"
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
