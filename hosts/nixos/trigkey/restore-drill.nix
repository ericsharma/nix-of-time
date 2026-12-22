{
  config,
  pkgs,
  ...
}:

# Monthly restore drill. Proves the restic backups restore, in both the
# gmktec repository and the S3 copy: the Postgres dump is intact and loads
# into a throwaway Postgres with Immich's extensions, Vaultwarden's SQLite
# restores, row counts match live within 5%, and five random Immich
# originals checksum equal to the live files.
#
# It never writes to a live path. Everything lands in a temp dir under
# /var/tmp that an EXIT trap always deletes (it holds the vault). Cost: about
# 70 MB read from S3 per run, under $0.01.
#
# The program reads its settings from its environment (the unit sets them),
# so a test run can point it elsewhere. It writes metrics only when
# RESTORE_DRILL_METRICS=1, which only the unit sets. The metric names differ
# from restic_last_success_timestamp_seconds on purpose: the "restic backup
# is stale" alert fires on that name after 36 h, which a monthly job would
# trip. Alert rule: optional/monitoring/alerts.nix, group "backups".
let
  pg = config.services.postgresql.finalPackage;

  drill = pkgs.writeShellApplication {
    name = "restore-drill";
    runtimeInputs = [
      pkgs.restic
      pkgs.zstd
      pkgs.sqlite
      pkgs.coreutils
      pkgs.findutils
      pkgs.gnugrep
      pkgs.gawk
      pkgs.jq
      pkgs.util-linux
      pg
    ];
    # No `set -e` (writeShellApplication adds it): every check must run and
    # be reported.
    text = ''
      set +e
      set -u

      D=$(mktemp -d /var/tmp/restore-drill.XXXX)
      # 711: only so the postgres user can reach $D/pg and $D/sock.
      # The restored data dirs below are 700.
      chmod 711 "$D"
      PG_STARTED=0
      cleanup() {
        if [ "$PG_STARTED" = 1 ]; then
          runuser -u postgres -- pg_ctl -D "$D/pg" stop -m immediate >/dev/null 2>&1
        fi
        rm -rf "$D"
      }
      trap cleanup EXIT
      trap 'exit 143' TERM INT

      START=$SECONDS
      METRICS_FILE=/var/lib/node-exporter-textfile/restore_drill.prom
      LIVE_VW=/var/lib/vaultwarden/db.sqlite3
      CUR=local
      FAILS_local=0
      FAILS_offsite=0

      # check NAME CMD...: run CMD, print PASS or FAIL (with its output).
      check() {
        local name=$1 out
        shift
        if out=$("$@" 2>&1); then
          echo "PASS $name"
        else
          echo "FAIL $name: $(printf '%s' "$out" | head -n 5 | tr '\n' ' ')"
          if [ "$CUR" = offsite ]; then
            FAILS_offsite=$((FAILS_offsite + 1))
          else
            FAILS_local=$((FAILS_local + 1))
          fi
        fi
      }

      # within5 RESTORED LIVE: restored is within 5% of live (integers).
      within5() {
        case "$1$2" in *[!0-9]* | "") echo "not numbers: '$1' '$2'"; return 1 ;; esac
        if [ $(($1 * 100)) -ge $(($2 * 95)) ] && [ $(($1 * 100)) -le $(($2 * 105)) ]; then
          return 0
        fi
        echo "restored $1 vs live $2"
        return 1
      }

      # pg_dumpall ends with the marker comment, a closing "--" and a blank
      # line, so look at the last few lines, not just the last one.
      dump_complete() {
        zstd -dc "$1" | tail -n 5 | grep -q 'PostgreSQL database cluster dump complete'
      }

      vw_integrity() {
        [ "$(sqlite3 "$1" 'pragma integrity_check')" = ok ]
      }

      vw_count() {
        local r l
        r=$(sqlite3 "$1" 'select count(*) from ciphers') || return 1
        l=$(sqlite3 "file:$LIVE_VW?mode=ro" 'select count(*) from ciphers') || return 1
        echo "restored $r live $l" >&2
        within5 "$r" "$l"
      }

      # The Board is JSON with at least one task.
      board_ok() {
        jq -e '.tasks | length > 0' "$1" > /dev/null
      }

      # The offsite pass unsets RESTIC_REPOSITORY_FILE, so keep the local value.
      LOCAL_REPO_FILE=''${RESTIC_REPOSITORY_FILE:?}
      for repo in local offsite; do
        CUR=$repo
        if [ "$repo" = local ]; then
          export RESTIC_REPOSITORY_FILE=$LOCAL_REPO_FILE
          unset RESTIC_REPOSITORY
        else
          export RESTIC_REPOSITORY=''${RESTORE_DRILL_OFFSITE_REPO:?}
          unset RESTIC_REPOSITORY_FILE
        fi
        mkdir -m 700 "$D/$repo"

        # `--path` matches any snapshot whose path set contains it, so it also
        # finds the multi-path system-state snapshot for Vaultwarden.
        check "restore dumps ($repo)" restic restore latest \
          --path /var/backup/dumps/trigkey --target "$D/$repo"
        check "restore vaultwarden ($repo)" restic restore latest \
          --path /var/lib/vaultwarden --include /var/lib/vaultwarden --target "$D/$repo"

        dump=$D/$repo/var/backup/dumps/trigkey/postgresql.sql.zst
        check "dump zstd integrity ($repo)" zstd -t "$dump"
        check "dump is complete ($repo)" dump_complete "$dump"
        check "vaultwarden integrity ($repo)" vw_integrity "$D/$repo/var/lib/vaultwarden/db.sqlite3"
        check "vaultwarden ciphers within 5% of live ($repo)" vw_count "$D/$repo/var/lib/vaultwarden/db.sqlite3"

        check "restore etd board ($repo)" restic restore latest \
          --path /home/eric/.local/share/etd --include /home/eric/.local/share/etd/board.json --target "$D/$repo"
        check "etd board is readable ($repo)" board_ok "$D/$repo/home/eric/.local/share/etd/board.json"
      done

      # ── Load the local dump into a throwaway Postgres ───────────────────────
      # Same package as the live server (with vchord and vector) and the same
      # preload, or the Immich part of the dump cannot restore. The offsite
      # dump passed the checks above and is the same data.
      CUR=local
      PGPORT_DRILL=5499
      psql_drill() {
        runuser -u postgres -- psql -h "$D/sock" -p "$PGPORT_DRILL" -X -At "$@"
      }
      psql_live() {
        runuser -u postgres -- psql -X -At "$@"
      }

      install -d -o postgres -m 700 "$D/pg" "$D/sock"
      check "initdb throwaway cluster" runuser -u postgres -- initdb -D "$D/pg" -A trust --no-sync
      PG_STARTED=1
      # -l is required: without it the server inherits check's $(...) pipe
      # and the command substitution never returns (hung to the 2 h timeout).
      check "start throwaway postgres" runuser -u postgres -- pg_ctl -D "$D/pg" -w -l "$D/pg/server.log" \
        -o "-p $PGPORT_DRILL -k $D/sock -c listen_addresses= -c shared_preload_libraries=vchord.so -c fsync=off" start

      # --clean dumps emit DROP errors on a fresh cluster. Those are expected.
      zstd -dc "$D/local/var/backup/dumps/trigkey/postgresql.sql.zst" \
        | runuser -u postgres -- psql -h "$D/sock" -p "$PGPORT_DRILL" -q -X -o /dev/null postgres 2> "$D/load.err"

      load_errors() {
        local bad
        # The dump has CREATE ROLE postgres, which a fresh cluster already has.
        bad=$(grep 'ERROR:' "$D/load.err" | grep -v 'does not exist' | grep -v 'current user cannot be dropped' | grep -v 'role "postgres" already exists')
        if [ -n "$bad" ]; then
          echo "$bad" | head -n 5
          return 1
        fi
      }
      check "dump loads without unexpected errors" load_errors

      db_count() { # db table
        local r l
        r=$(psql_drill -d "$1" -c "select count(*) from $2") || return 1
        l=$(psql_live -d "$1" -c "select count(*) from $2") || return 1
        echo "$1.$2 restored $r live $l" >&2
        within5 "$r" "$l"
      }
      check "immich asset count within 5% of live" db_count immich asset
      check "immich album count within 5% of live" db_count immich album

      all_dbs_present() {
        local live restored missing
        live=$(psql_live -d postgres -c "select datname from pg_database where not datistemplate order by 1") || return 1
        restored=$(psql_drill -d postgres -c "select datname from pg_database where not datistemplate order by 1") || return 1
        missing=$(comm -23 <(echo "$live") <(echo "$restored"))
        if [ -n "$missing" ]; then
          echo "missing databases: $missing"
          return 1
        fi
      }
      check "every live database exists in the restore" all_dbs_present

      check "stop throwaway postgres" runuser -u postgres -- pg_ctl -D "$D/pg" stop -m fast
      PG_STARTED=0

      # ── Immich originals sample (local repository) ──────────────────────────
      export RESTIC_REPOSITORY_FILE=$LOCAL_REPO_FILE
      unset RESTIC_REPOSITORY
      immich_sample() {
        local files=() args=() f n=0 bad=0 skipped=0
        mapfile -t files < <(restic ls latest --path /mnt/immich-data/immich --json \
          | jq -r 'select(((.struct_type // .message_type) == "node") and .type == "file") | .path' \
          | grep '^/mnt/immich-data/immich/upload/' | grep -v '/\.immich$' | shuf -n 5)
        [ "''${#files[@]}" -gt 0 ] || { echo "listing returned no upload files"; return 1; }
        for f in "''${files[@]}"; do args+=(--include "$f"); done
        mkdir -m 700 "$D/immich"
        restic restore latest --path /mnt/immich-data/immich --target "$D/immich" "''${args[@]}" >/dev/null || return 1
        for f in "''${files[@]}"; do
          if [ ! -e "$f" ]; then
            skipped=$((skipped + 1))
            continue
          fi
          n=$((n + 1))
          if [ "$(sha256sum < "$D/immich$f")" != "$(sha256sum < "$f")" ]; then
            echo "checksum differs: $f"
            bad=$((bad + 1))
          fi
        done
        echo "compared $n, skipped $skipped (deleted since), differing $bad" >&2
        [ "$n" -gt 0 ] && [ "$bad" -eq 0 ]
      }
      check "immich originals sample matches live" immich_sample

      # ── Metrics ─────────────────────────────────────────────────────────────
      prev() { # repo -> previous last-success value, 0 if none
        local v
        v=$(grep "^restore_drill_last_success_timestamp_seconds{repo=\"$1\"}" "$METRICS_FILE" 2>/dev/null | awk '{print $2}')
        echo "''${v:-0}"
      }
      write_metrics() {
        local now repo fails ok
        now=$(date +%s)
        {
          for repo in local offsite; do
            if [ "$repo" = local ]; then fails=$FAILS_local; else fails=$FAILS_offsite; fi
            if [ "$fails" -eq 0 ]; then
              echo "restore_drill_success{repo=\"$repo\"} 1"
              ok=$now
            else
              echo "restore_drill_success{repo=\"$repo\"} 0"
              ok=$(prev "$repo")
            fi
            echo "restore_drill_last_success_timestamp_seconds{repo=\"$repo\"} $ok"
          done
          echo "restore_drill_last_run_timestamp_seconds $now"
          echo "restore_drill_duration_seconds $((SECONDS - START))"
        } > "$METRICS_FILE.tmp"
        mv "$METRICS_FILE.tmp" "$METRICS_FILE"
      }
      if [ "''${RESTORE_DRILL_METRICS:-0}" = 1 ]; then
        write_metrics
      fi

      echo "failures: local=$FAILS_local offsite=$FAILS_offsite"
      [ "$FAILS_local" -eq 0 ] && [ "$FAILS_offsite" -eq 0 ]
    '';
  };
in
{
  systemd.services.restore-drill = {
    description = "Monthly restore drill of the restic backups";
    # A deploy must not kill a drill in progress (same as restic-offsite).
    restartIfChanged = false;
    wants = [ "network-online.target" ];
    after = [
      "network-online.target"
      "postgresql.service"
    ];
    environment = {
      RESTIC_PASSWORD_FILE = config.sops.secrets."restic/password".path;
      RESTIC_REPOSITORY_FILE = config.sops.secrets."restic/repository".path;
      # Same repository as offsiteRepository in backup.nix.
      RESTORE_DRILL_OFFSITE_REPO = "s3:s3.us-east-2.amazonaws.com/trigkey-restic-offsite-6dfab2";
      AWS_DEFAULT_REGION = "us-east-2";
      RESTIC_CACHE_DIR = "%C/restore-drill";
      RESTORE_DRILL_METRICS = "1";
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${drill}/bin/restore-drill";
      EnvironmentFile = config.sops.secrets."restic/offsite-env".path;
      CacheDirectory = "restore-drill";
      PrivateTmp = true;
      Nice = 10;
      IOSchedulingClass = "idle";
      TimeoutStartSec = "2h";
    };
  };

  systemd.timers.restore-drill = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      # After the 07:00 off-site copy.
      OnCalendar = "*-*-08 10:00";
      Persistent = true;
      RandomizedDelaySec = "30m";
    };
  };
}
