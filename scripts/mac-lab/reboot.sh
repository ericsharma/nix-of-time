# reboot.sh <vm> <user>: restart, log in (the last user is preselected at the bottom), wait up to 60 s for etd
n=$1 u=$2
VM=et-$n bash g.sh admin '(sudo shutdown -r now) >/dev/null 2>&1' >/dev/null
sleep 12
for i in $(seq 15); do VM=et-$n timeout 12 bash g.sh admin 'pgrep -x loginwindow >/dev/null && echo up' 2>/dev/null | grep -q '^up' && break; sleep 2; done
bash s.sh $n pause 9 key esc pause 1; cp lab-$n.jpg lab-$n-login.jpg
bash s.sh $n move 443 606 click 1 pause 2 type lab-$u key enter pause 10
VM=et-$n bash g.sh $u 'echo console: $(stat -f %Su /dev/console); for i in $(seq 60); do pgrep -f "MacOS/etd$" >/dev/null && break; perl -e "select undef,undef,undef,1"; done; echo "waited $i s; etd running: $(pgrep -f "MacOS/etd$" | wc -l)"; launchctl print gui/$(id -u)/xyz.ericsharma.et.etd 2>&1 | grep -E "state = [sr]|runs|last exit"; tail -3 ~/Library/Logs/et-mac.log'
bash s.sh $n pause 1; echo finished
