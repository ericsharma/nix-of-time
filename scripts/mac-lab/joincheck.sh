# joincheck.sh <vm> <user>: join the lab from the app's Join form, a session from the app, attach to it from a1
n=$1 u=$2 M=Manageds-Virtual-Machine
for m in a2 a3; do bash a1.sh $m 'systemctl --user stop manymux' 2>/dev/null; done
bash a1.sh a1 "etd revoke $M; etd revoke '$M app'; systemctl --user restart manymux" >/dev/null 2>&1
bash a1.sh a1 'etd invite --machine --url' 2>/dev/null | grep -o 'et://.*' > link.txt
VM=et-$n timeout 15 bash g.sh $u "printf %s '$(tr -d '\n' < link.txt)' | pbcopy"
bash s.sh $n move 814 450 pause 0.3 click 1 pause 2 move 941 455 pause 0.3 click 1 pause 1.5 move 418 527 pause 0.3 click 1 pause 10 move 108 14 pause 0.3 click 1 pause 1.2 move 144 73 click 1 pause 2.5 move 668 573 pause 0.3 click 1 pause 4 type "echo from-the-app" key enter pause 1.5
bash a1.sh a1 "etd members | cut -c1-36; S=\$(timeout 12 mm ls 2>/dev/null | grep -o '$M/[^ ]*' | head -1); echo session=\$S; (sleep 3; printf 'echo mark-\$((40+2))\r'; sleep 3) | timeout 10 script -qc \"mm attach \$S\" /dev/null | grep -aoE 'mark-42|from-the-app|not found' | sort | uniq -c" 2>&1 | grep -v "job control\|process group\|tcsetattr"
echo joined
