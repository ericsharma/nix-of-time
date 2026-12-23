# fresh.sh <name> <user> <y> <zip on mac-mini, or https://…>: fresh Mac, that zip through Safari, first open; prints RESULT, stops the VM
# <y>: height of the user on the first login screen: 555 tbash, 503 tzsh. KEEP=1: leave the VM running.
n=$1 u=$2 y=$3 zip=$4
fin() { [ "$KEEP" = 1 ] || timeout 30 etd-ssh mac-mini -- "~/.local/state/lab/tart/bin/tart stop et-$n" >/dev/null 2>&1; echo "$1"; echo finished; exit; }
timeout 90 etd-ssh mac-mini -- "bash -c $(printf %q "$(cat start.sh)") x $n" 2>&1 | grep developer
case $zip in https:*) url=$zip ;; *) url=http://192.168.65.1:8123/et.zip; timeout 20 etd-ssh mac-mini -- 'D=~/.local/state/lab/www; mkdir -p $D; cp '"$zip"' $D/et.zip; mm kill l6-www >/dev/null 2>&1; mm new -d -n l6-www /usr/bin/python3 -m http.server 8123 --bind 192.168.65.1 --directory $D' ;; esac
bash s.sh $n pause 9 key esc pause 1 move 443 $y click 1 pause 2 type lab-$u key enter pause 12
VM=et-$n bash g.sh $u 'for i in $(seq 25); do [ "$(stat -f %Su /dev/console)" = $USER ] && pgrep -x Dock >/dev/null && open '"$url"' && echo asked && break; perl -e "select undef,undef,undef,2"; done' | grep asked || fin "VOID no login"
got=
for k in 1 2 3 4 5 6; do
  bash s.sh $n pause 3 move 600 420 pause 0.5 move 688 447 pause 0.6 mousedown 1 pause 0.2 mouseup 1 pause 0.6 move 688 457 pause 0.6 mousedown 1 pause 0.2 mouseup 1 pause 0.6 move 688 477 pause 0.6 mousedown 1 pause 0.2 mouseup 1 pause 0.6 move 688 488 pause 0.6 mousedown 1 pause 0.2 mouseup 1 pause 0.6 move 688 518 pause 0.6 mousedown 1 pause 0.2 mouseup 1 pause 1; cp lab-$n.jpg lab-$n-dl$k.jpg
  VM=et-$n bash g.sh $u 'for i in 1 2 3 4; do [ -d ~/Downloads/E.T..app ] && { perl -e "select undef,undef,undef,2"; open -R ~/Downloads/E.T..app; echo downloaded; break; }; perl -e "select undef,undef,undef,1"; done' | grep downloaded && got=1 && break
done
[ -n "$got" ] || fin "VOID no download"
bash s.sh $n pause 2
bash s.sh $n move 293 185 pause 0.5 mousedown 1 pause 0.6 drag 240 215 pause 0.3 drag 160 250 pause 0.3 drag 143 254 pause 1 mouseup 1 pause 3
VM=et-$n bash g.sh $u 'xattr -p com.apple.quarantine /Applications/E.T..app && open /Applications/E.T..app && echo opened' | grep opened || fin "VOID not installed"
bash s.sh $n pause 4 move 571 364 pause 0.4 mousedown 1 pause 0.2 mouseup 1 pause 1
VM=et-$n bash g.sh $u 'for i in $(seq 60); do [ -e ~/.local/bin/mm ] && break; perl -e "select undef,undef,undef,1"; done; cut -c1-130 ~/Library/Logs/et-mac.log; ps axo etime,command | grep -E "[M]acOS/etd|[m]m daemon" | cut -c1-90; echo "RESULT etd running: $(pgrep -f "MacOS/etd$" | wc -l), mm: $(ls ~/.local/bin 2>/dev/null)"'
bash s.sh $n pause 2
fin done
