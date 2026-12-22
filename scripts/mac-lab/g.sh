# g.sh <user> <command>: run in the VM over ssh (IP in guest-ip on the Mac)
u=$1; shift; b=$(printf '%s' "$*" | base64 -w0)
timeout 100 etd-ssh mac-mini -- "S=~/.local/state/lab; echo $b | base64 -d > /tmp/lab-g.sh; ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o IdentitiesOnly=yes -o ConnectTimeout=6 -i \$S/id_lab $u@\$(\$S/tart/bin/tart ip ${VM:-et-bash}) 'bash -s' < /tmp/lab-g.sh" 2>&1
