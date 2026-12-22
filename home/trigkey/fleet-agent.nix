{
  pkgs,
  lib,
  inventory,
  ...
}:

# The fleet agent: a Grafana alert (or the daily sweep) starts `claude -p` on
# trigkey with read-only tools. It writes a diagnosis and one proposed fix,
# opens a manymux session that resumes the same conversation, and pushes the
# diagnosis to E.T. Tapping the push opens that session: "apply it" continues
# with the normal permission prompts. Use and fix: docs/services/fleet-agent.md.
#
# Runs as eric (user services): the Claude login, manymux and the E.T. push
# all live in eric's home. Grafana posts to 127.0.0.1:4260
# (optional/monitoring/alerts.nix, contact point "home-assistant").
#
# The headless run can do only what fleet-ro and fleet-prom allow, plus reading
# ~/nixos-config. Those two scripts are the security boundary: keep their
# lists read-only.
let
  stateDir = "/home/eric/.local/state/fleet-agent";

  # Hosts from inventory.deployTargets: null means this machine.
  targetOf = lib.mapAttrs (_: t: if t == null then "" else t) inventory.deployTargets;

  # fleet-ro HOST COMMAND [ARGS...]: one read-only command on one fleet host.
  # Anything not on the lists below is refused. Arguments are quoted with %q
  # before they reach a remote shell, so none of them can start a command.
  fleet-ro = pkgs.writeShellApplication {
    name = "fleet-ro";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.openssh
    ];
    text = ''
      usage() {
        echo "usage: fleet-ro <host> <command> [args...]" >&2
        echo "hosts: ${lib.concatStringsSep " " (lib.attrNames targetOf)}" >&2
        echo "commands: journalctl, systemctl (status show cat list-units list-timers list-unit-files is-active is-failed is-enabled, --failed), df, free, uptime, findmnt, lsblk, uname, ss, ip (show forms), docker|podman (ps logs inspect images top port, stats --no-stream), wg show, nft list" >&2
        exit 2
      }
      refuse() {
        echo "fleet-ro: refused: $*" >&2
        exit 3
      }
      [ $# -ge 2 ] || usage
      host=$1
      cmd=$2
      shift 2
      declare -A target=(
        ${lib.concatStrings (lib.mapAttrsToList (h: t: "[${h}]=\"${t}\" ") targetOf)}
      )
      [[ -v target[$host] ]] || refuse "unknown host '$host'"
      t=''${target[$host]}

      args=("$@")
      any_arg() { # any_arg REGEX
        local a
        for a in "''${args[@]}"; do
          [[ $a =~ $1 ]] && return 0
        done
        return 1
      }
      first_word() { # the first argument that is not an option
        local a
        for a in "''${args[@]}"; do
          [[ $a == -* ]] || {
            echo "$a"
            return
          }
        done
      }

      root=() # commands that need root where we log in as eric
      case $cmd in
        journalctl)
          any_arg '^--(vacuum|rotate|flush|sync|relinquish-var|smart-relinquish-var|setup-keys|update-catalog|follow)' && refuse "journalctl ''${args[*]}"
          any_arg '^-[a-zA-Z]*f' && refuse "journalctl -f"
          ;;
        systemctl)
          any_arg '^(-H|--host|-M|--machine)' && refuse "systemctl remote options"
          verb=$(first_word)
          if [ -z "$verb" ]; then
            any_arg '^--failed$' || refuse "systemctl without a verb"
          else
            case $verb in
              status | show | cat | list-units | list-timers | list-unit-files | is-active | is-failed | is-enabled) ;;
              *) refuse "systemctl $verb" ;;
            esac
          fi
          if any_arg '^--user$' && [ -n "$t" ]; then refuse "systemctl --user on a remote host"; fi
          ;;
        df | free | uptime | findmnt | lsblk | uname) ;;
        ss)
          any_arg '^(-K|--kill|-D|--diag)' && refuse "ss ''${args[*]}"
          ;;
        ip)
          any_arg '^(add|del|delete|change|replace|set|flush|append|prepend|save|restore|exec|monitor)$' && refuse "ip ''${args[*]}"
          ;;
        docker | podman)
          verb=$(first_word)
          case $verb in
            ps | logs | inspect | images | top | port) ;;
            stats) any_arg '^--no-stream$' || refuse "stats needs --no-stream" ;;
            *) refuse "$cmd $verb" ;;
          esac
          any_arg '^(-f|--follow)$' && refuse "$cmd logs --follow"
          root=(sudo -n)
          ;;
        wg)
          [ "$(first_word)" = show ] || refuse "wg ''${args[*]}"
          root=(sudo -n)
          ;;
        nft)
          [ "$(first_word)" = list ] || refuse "nft ''${args[*]}"
          root=(sudo -n)
          ;;
        *) refuse "command '$cmd'" ;;
      esac

      if [ -z "$t" ]; then
        timeout 60 "''${root[@]}" "$cmd" "''${args[@]}" 2>&1 | head -n 3000
      else
        [[ $t == root@* ]] && root=()
        remote=$(printf '%q ' "''${root[@]}" "$cmd" "''${args[@]}")
        timeout 60 ssh -o BatchMode=yes -o ConnectTimeout=8 "$t" -- "$remote" 2>&1 | head -n 3000
      fi
    '';
  };

  # fleet-prom [--range DURATION] PROMQL: query trigkey's Prometheus.
  fleet-prom = pkgs.writeShellApplication {
    name = "fleet-prom";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      if [ "''${1:-}" = --range ]; then
        range=$2
        shift 2
        end=$(date +%s)
        start=$((end - $(date -d "1970-01-01 UTC + $range" +%s 2>/dev/null || echo 21600)))
        curl -s --get http://127.0.0.1:9090/api/v1/query_range \
          --data-urlencode "query=$1" --data-urlencode "start=$start" \
          --data-urlencode "end=$end" --data-urlencode "step=300" |
          jq -c '.error // (.data.result[] | {metric, values: [.values[] | .[1]]})'
      else
        curl -s --get http://127.0.0.1:9090/api/v1/query --data-urlencode "query=$1" |
          jq -c '.error // (.data.result[] | {metric, value: .value[1]})'
      fi
    '';
  };

  agent = "${pkgs.python3}/bin/python3 -I ${./fleet-agent.py}";
  environment = [
    "FLEET_AGENT_STATE=${stateDir}"
    # fleet-ro and fleet-prom (here), et-notify, mm, git, and claude itself.
    "PATH=${
      lib.makeBinPath [
        fleet-ro
        fleet-prom
        pkgs.git
        pkgs.coreutils
      ]
    }:/etc/profiles/per-user/eric/bin:/home/eric/.local/bin:/run/current-system/sw/bin"
  ];
in
{
  home.packages = [
    fleet-ro
    fleet-prom
  ];

  # Grafana's webhook lands here and queues one job per newly firing alert.
  systemd.user.services.fleet-agent-hook = {
    Unit.Description = "Fleet agent: Grafana webhook on 127.0.0.1:4260";
    Service = {
      ExecStart = "${agent} serve";
      Environment = environment;
      Restart = "always";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # A queued job starts the run, which drains the queue one job at a time.
  systemd.user.paths.fleet-agent = {
    Unit.Description = "Fleet agent: start a run when a job is queued";
    Path = {
      DirectoryNotEmpty = "${stateDir}/queue";
      MakeDirectory = true;
    };
    Install.WantedBy = [ "default.target" ];
  };
  systemd.user.services.fleet-agent = {
    Unit.Description = "Fleet agent: diagnose the queued alerts with Claude";
    Service = {
      Type = "oneshot";
      ExecStart = "${agent} run";
      Environment = environment;
      TimeoutStartSec = "2h";
    };
  };

  # The daily sweep: the same run, for the whole fleet. Pushes only when
  # something needs attention.
  systemd.user.services.fleet-agent-sweep = {
    Unit.Description = "Fleet agent: queue the daily health sweep";
    Service = {
      Type = "oneshot";
      ExecStart = "${agent} sweep";
      Environment = environment;
    };
  };
  systemd.user.timers.fleet-agent-sweep = {
    Unit.Description = "Fleet agent: daily health sweep";
    Timer = {
      OnCalendar = "07:30";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
