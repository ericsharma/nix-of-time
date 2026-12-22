# usage: shot.sh <vm-log-name> <out> [vncdo actions…]
L=~/.local/state/lab/$1.log; out=$2; shift 2
url=$(grep -o 'vnc://[^ ]*' $L | tail -1 | sed 's/\.\.\.$//'); pw=$(echo "$url" | sed -E 's#vnc://:([^@]*)@.*#\1#'); port=$(echo "$url" | sed -E 's#.*:([0-9]+).*#\1#')
export PATH=/run/current-system/sw/bin:$PATH
perl -e 'alarm 80; exec @ARGV' uvx --from vncdotool vncdo -s 127.0.0.1::$port -p "$pw" "$@" capture /tmp/lab-shot.png 2>&1 | tail -3
/usr/bin/sips -s format jpeg -Z 1400 /tmp/lab-shot.png --out $out >/dev/null 2>&1; ls -l $out | cut -c20-
