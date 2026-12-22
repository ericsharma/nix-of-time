# a1.sh <machine> <command>: as user lab on a lab machine
m=$1; shift
timeout 40 ssh -o BatchMode=yes eric@192.168.0.202 "incus --project lab exec $m --user 1500 --group 1500 --env HOME=/home/lab --env XDG_RUNTIME_DIR=/run/user/1500 --env PATH=/home/lab/.local/bin:/usr/bin:/bin -- bash -lic $(printf %q "$*") </dev/null"
