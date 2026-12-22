# s.sh <vm> [vncdo actions]: act, then fetch the screen to lab-<vm>.jpg
vm=$1; shift; q=$(printf '%q ' "$@")
timeout 100 etd-ssh mac-mini -- "bash ~/.local/state/lab/shot.sh $vm /tmp/lab-$vm.jpg $q >/dev/null 2>&1; base64 < /tmp/lab-$vm.jpg" 2>lab-err | base64 -d > lab-$vm.jpg; cat lab-err | head -3
