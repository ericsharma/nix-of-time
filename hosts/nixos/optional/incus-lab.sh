# lab: throwaway machines for etd and E.T. (plans/016-etd-test-lab.md).
# Everything is in the Incus project `lab`, and nothing outside it is touched.

usage() {
  cat <<'USAGE'
lab up [one-lan]      make the machines, install etd, join them into one network
lab check [one-lan]   test them: join, send, sessions, reboot, revoke
lab sh <machine>      a shell in one machine, as the user `lab`
lab ls                the machines
lab down              delete every lab machine
USAGE
}

# name:image, the first one starts the network.
machines=(a1:ubuntu/26.04 a2:debian/13 a3:fedora/45)
uid=1500
logs=${XDG_RUNTIME_DIR:-/tmp}/lab-logs

# incus reads an instance's config from stdin when stdin is not a terminal.
inc() { incus --project lab "$@" </dev/null; }

# A command as the user would type it in a new terminal: login and interactive,
# so the startup files that `etd install` changes count.
as_user() {
  local m=$1
  shift
  timeout 60 incus --project lab exec "$m" --user $uid --group $uid --cwd /home/lab \
    --env HOME=/home/lab --env USER=lab --env SHELL=/bin/bash --env TERM=xterm \
    --env XDG_RUNTIME_DIR=/run/user/$uid -- bash -lic "$*" </dev/null
}

say() { printf '%s\n' "$*"; }
fail() {
  say "lab: $*" >&2
  exit 1
}

# until_ok <seconds> <command…>: retries until it works.
until_ok() {
  local end=$((SECONDS + $1))
  shift
  until "$@" >/dev/null 2>&1; do
    [ "$SECONDS" -lt "$end" ] || return 1
    sleep 1
  done
}

scenario() {
  [ "${1:-one-lan}" = one-lan ] || fail "no scenario called $1 (there is: one-lan)"
}

# has <pattern> <command…>: the output matches, whatever the exit code. Not a
# pipe: with pipefail, grep -q or a timeout inside would fail it at random.
has() {
  local pattern=$1 out
  shift
  out=$("$@" 2>/dev/null) || true
  grep -Eq -- "$pattern" <<<"$out"
}

names() { inc list -f csv -c n; }
exists() { has "^$1\$" names; }
resolves() { inc exec "$1" -- getent hosts github.com; }

# ── up ─────────────────────────────────────────────────────────────────────

make_machine() {
  local m=$1 image=$2
  inc launch "images:$image" "$m" -q
  until_ok 60 resolves "$m" || fail "$m has no network"
  inc exec "$m" -- useradd -m -u $uid -s /bin/bash lab
  until_ok 30 inc exec "$m" -- loginctl enable-linger lab || fail "$m: systemd did not start"
  until_ok 20 inc exec "$m" -- test -S /run/user/$uid/bus || fail "$m has no user session"
  # The README's command, word for word.
  as_user "$m" 'curl -fsSL https://raw.githubusercontent.com/ericsharma/etd/main/install.sh | sh'
  # A link made before etd knows its addresses does not work (Board, etd).
  until_ok 30 has_address "$m" || fail "etd on $m has no address"
}

has_address() { has '^relay  *https' as_user "$1" 'etd status'; }

join() {
  local link
  link=$(as_user a1 'etd invite --machine --url' 2>/dev/null | grep '^et://') || return 1
  as_user "$1" "etd join '$link'"
}

up() {
  local x m pids=() bad=0 start=$SECONDS
  [ -z "$(names)" ] || fail "the lab has machines already. \`lab down\` first"
  mkdir -p "$logs"
  say "making ${machines[*]}"
  for x in "${machines[@]}"; do
    m=${x%%:*}
    make_machine "$m" "${x#*:}" >"$logs/$m.log" 2>&1 &
    pids+=("$!:$m")
  done
  for x in "${pids[@]}"; do
    if ! wait "${x%%:*}"; then
      bad=1
      say "FAIL ${x#*:}:"
      tail -n 15 "$logs/${x#*:}.log"
    fi
  done
  [ $bad = 0 ] || exit 1
  for x in "${machines[@]:1}"; do
    m=${x%%:*}
    join "$m" >>"$logs/$m.log" 2>&1 || {
      tail -n 8 "$logs/$m.log"
      fail "$m did not join"
    }
  done
  say "ready in $((SECONDS - start)) s: $(as_user a1 'etd status' 2>/dev/null | grep '^host\|^running' | tr -s ' ' | tr '\n' ' ')"
}

# ── check ──────────────────────────────────────────────────────────────────

failed=0
t() {
  local what=$1
  shift
  if "$@" >"$logs/check.log" 2>&1; then
    say "PASS $what"
  else
    say "FAIL $what"
    failed=$((failed + 1))
    tail -n 5 "$logs/check.log" | sed 's/^/     /'
  fi
}

# members <machine> <name…>: exactly these are in its network.
members() {
  local m=$1 got
  shift
  got=$(as_user "$m" 'etd status --json' 2>/dev/null | jq -r '[.network.members[].name] | sort | join(" ")')
  [ "$got" = "$*" ]
}
# One call each: is-active with two units succeeds when either one is active.
services() { as_user "$1" 'systemctl --user is-active etd && systemctl --user is-active manymux'; }
run_on() { [ "$(as_user "$1" "etd-ssh $2 -- hostname" 2>/dev/null | tr -d '\r')" = "$2" ]; }
not_run_on() { ! run_on "$1" "$2"; }
send_file() {
  local word=lab-$RANDOM
  as_user "$1" "echo $word > /tmp/$word.txt && etd send /tmp/$word.txt $2" || return 1
  as_user "$2" "grep -rqx $word ~/etd-downloads"
}
new_session() { as_user "$1" "mm new -d -n $2 sh -c 'echo mark-\$((40 + 2)); exec sleep 900'"; }
sees_session() { has "$2.*$3|$3.*$2" as_user "$1" 'mm ls'; }
attaches() { has mark-42 as_user "$1" "timeout 4 script -qc 'mm attach $2/$3' /dev/null"; }
rejoin() {
  as_user "$1" 'systemctl --user stop etd; rm ~/.config/etd/network.json; systemctl --user start etd'
  until_ok 30 has_address "$1" && join "$1"
}

check() {
  local m s=lab$RANDOM start=$SECONDS
  for m in a1 a2 a3; do exists $m || fail "no machine $m. \`lab up\` first"; done
  mkdir -p "$logs"

  for m in a1 a2 a3; do
    t "$m: etd and manymux run" services $m
    t "$m: knows a1, a2 and a3" until_ok 20 members $m a1 a2 a3
  done
  t "a1 runs a command on a2" until_ok 20 run_on a1 a2
  t "a3 runs a command on a1" until_ok 20 run_on a3 a1
  t "a1 sends a file to a3" send_file a1 a3
  t "a2 starts a session" new_session a2 $s
  t "a1 lists the session on a2" until_ok 20 sees_session a1 a2 $s
  t "a1 attaches to the session on a2" attaches a1 a2 $s

  t "a2 reboots" inc restart a2
  t "a2: etd and manymux start by themselves" until_ok 60 services a2
  t "a1 runs a command on a2 again" until_ok 60 run_on a1 a2

  t "a1 revokes a3" as_user a1 'etd revoke a3'
  t "a2 hears it" until_ok 30 members a2 a1 a2
  t "a3 cannot run a command on a1" not_run_on a3 a1
  t "a3 cannot run a command on a2" not_run_on a3 a2
  t "a3 joins again" rejoin a3
  t "a3 runs a command on a1 again" until_ok 30 run_on a3 a1

  if [ $failed = 0 ]; then
    say "all passed in $((SECONDS - start)) s"
  else
    say "$failed failed in $((SECONDS - start)) s"
    exit 1
  fi
}

# ── the rest ───────────────────────────────────────────────────────────────

down() {
  local all
  mapfile -t all < <(names)
  [ ${#all[@]} -gt 0 ] || {
    say "the lab is empty"
    return
  }
  inc delete -f "${all[@]}"
  say "deleted ${all[*]}"
}

cmd=${1:-}
[ $# -eq 0 ] || shift
case $cmd in
up) scenario "$@" && up ;;
check) scenario "$@" && check ;;
sh)
  [ $# -eq 1 ] || fail "which machine? lab sh <machine>"
  exec incus --project lab exec "$1" -t --user $uid --group $uid --cwd /home/lab \
    --env HOME=/home/lab --env USER=lab --env SHELL=/bin/bash \
    --env XDG_RUNTIME_DIR=/run/user/$uid -- bash -l
  ;;
ls) inc list -c ns4tm ;;
down) down ;;
*)
  usage
  [ -z "$cmd" ] || exit 2
  ;;
esac
