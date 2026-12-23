# batch.sh <prefix> <zip on mac-mini>: four fresh Macs, one after another
p=$1 Z=$2
bash fresh.sh ${p}1 tbash 555 "$Z" > fresh-${p}1.log 2>&1
bash fresh.sh ${p}2 tzsh 503 "$Z" > fresh-${p}2.log 2>&1
bash fresh.sh ${p}3 tbash 555 "$Z" > fresh-${p}3.log 2>&1
bash fresh.sh ${p}4 tzsh 503 "$Z" > fresh-${p}4.log 2>&1
echo batch-done
