# full.sh <name> <user> <y on the login screen> <release> <vm to stop first>: fresh Mac → release from Safari → first open
n=$1 u=$2 y=$3 R=$4
timeout 25 etd-ssh mac-mini -- "~/.local/state/lab/tart/bin/tart stop et-$5" >/dev/null 2>&1
timeout 90 etd-ssh mac-mini -- "bash -c $(printf %q "$(cat start.sh)") x $n" 2>&1 | grep -E "developer|et-$n " | cut -c1-20
bash s.sh $n pause 9 key esc pause 1 move 443 $y click 1 pause 2 type lab-$u key enter pause 13
VM=et-$n bash g.sh $u "echo console: \$(stat -f %Su /dev/console); open 'https://github.com/ericsharma/et-ios/releases/download/mac-$R/ET-0.1-$R.zip'"
bash s.sh $n pause 6; bash rest.sh $n $u
