typeset -A last
say() {
  [ "${last[$1]}" = "$2" ] || print -r -- "$(date +%H:%M:%S) $1 $2"
  last[$1]=$2
}
while print; do
  for h in cg1=$CG1:50981 cg2=127.0.0.1:52961; do
    for ep in presentation/slide_index status/layers status/slide look/current timers/current announcement/slide_index; do
      say "${h%%=*} $ep" "$(curl -s -m1 "http://${h#*=}/v1/$ep" | tr -d '\n' | sed -E 's/"uuid":"[^"]*",?//g; s/"time":"[^"]*",?//g' | cut -c1-400)"
    done
  done
  pgrep -x Companion >/dev/null && say "cg2 companion" up || say "cg2 companion" down
  sleep 0.5
done
