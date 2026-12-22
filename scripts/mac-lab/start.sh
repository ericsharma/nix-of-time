# start.sh <name>: a fresh copy of the clean Mac, running, screen on VNC
S=~/.local/state/lab; T=$S/tart/bin/tart; n=$1
for i in $(seq 40); do $T list | grep -q 'et-golden .*running' || break; perl -e 'select undef,undef,undef,1'; done
$T clone et-golden et-$n && mm new -d -n l6-$n sh -c "$T run et-$n --no-graphics --vnc-experimental 2>&1 | tee $S/$n.log"
IP=$($T ip et-$n --wait 60); O="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=3"
for i in $(seq 40); do ssh $O -i $S/id_lab admin@$IP 'pgrep -x loginwindow >/dev/null && spctl --status --verbose' 2>/dev/null && break; perl -e 'select undef,undef,undef,1'; done; $T list | grep local
