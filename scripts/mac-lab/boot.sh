# boot.sh <vm> <user>: start a stopped VM, log in (last user is at the bottom), wait up to 40 s for etd
n=$1 u=$2
timeout 60 etd-ssh mac-mini -- "S=~/.local/state/lab; T=\$S/tart/bin/tart; mm kill l6-$n >/dev/null 2>&1; mm new -d -n l6-$n-b sh -c \"\$T run et-$n --no-graphics --vnc-experimental 2>&1 | tee \$S/$n.log\"; \$T ip et-$n --wait 50"
for i in $(seq 15); do VM=et-$n timeout 12 bash g.sh admin 'pgrep -x loginwindow >/dev/null && echo up' 2>/dev/null | grep -q '^up' && break; sleep 2; done
bash s.sh $n pause 9 key esc pause 1 move 443 606 click 1 pause 2 type lab-$u key enter pause 8
VM=et-$n timeout 70 bash g.sh $u 'echo console: $(stat -f %Su /dev/console); for i in $(seq 40); do pgrep -f "MacOS/etd$" >/dev/null && break; perl -e "select undef,undef,undef,1"; done; echo "waited $i s; etd: $(pgrep -f "MacOS/etd$" | wc -l)"; perl -e "select undef,undef,undef,8"; echo "8 s later, etd: $(pgrep -f "MacOS/etd$" | wc -l)"; for l in xyz.ericsharma.et.etd xyz.ericsharma.et.etd.path; do echo $l; launchctl print gui/$(id -u)/$l 2>&1 | grep -E "^.state =|runs =|last exit|Could"; done; tail -5 ~/Library/Logs/et-mac.log | cut -c1-140'
bash s.sh $n pause 1
