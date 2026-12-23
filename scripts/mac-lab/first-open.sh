# first-open.sh <vm> <user>: Finder shows the app in Downloads → dragged to Applications, opened, etd polled (max 35 s)
vm=$1 u=$2
bash s.sh $vm move 293 185 pause 0.5 mousedown 1 pause 0.6 drag 240 215 pause 0.3 drag 160 250 pause 0.3 drag 143 254 pause 1 mouseup 1 pause 3
VM=et-$vm bash g.sh $u 'xattr -p com.apple.quarantine /Applications/E.T..app; open /Applications/E.T..app && echo opened' | tee opened-$vm; grep -q ^opened opened-$vm || { echo VOID not installed; exit 1; }
bash s.sh $vm pause 4; cp lab-$vm.jpg lab-$vm-gate.jpg
bash s.sh $vm move 571 364 pause 0.3 click 1 pause 1
VM=et-$vm bash g.sh $u 'for i in $(seq 35); do pgrep -f "MacOS/etd$" >/dev/null && break; perl -e "select undef,undef,undef,1"; done; echo "waited $i s"; ps axo pid,etime,command | grep -E "[M]acOS/(etd|E.T)|[m]m daemon"; launchctl print gui/$(id -u)/xyz.ericsharma.et.etd 2>&1 | grep -E "state = [sr]|runs|last exit|job state"; cat ~/Library/Logs/et-mac.log; ls ~/.local/bin'
bash s.sh $vm pause 1
