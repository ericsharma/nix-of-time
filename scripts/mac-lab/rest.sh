# rest.sh <vm> <user>: Safari asks to allow the download → app installed, opened, etd polled
n=$1 u=$2
for k in 1 2 3 4 5; do
  bash s.sh $n move 600 420 pause 0.4 move 688 488 pause 0.4 click 1 pause 2
  VM=et-$n bash g.sh $u 'for i in 1 2 3 4 5 6; do [ -d ~/Downloads/E.T..app ] && { perl -e "select undef,undef,undef,2"; open -R ~/Downloads/E.T..app; echo downloaded; break; }; perl -e "select undef,undef,undef,1"; done' | grep downloaded && break
done
bash s.sh $n pause 2; cp lab-$n.jpg lab-$n-dl.jpg
bash first-open.sh $n $u
echo finished
