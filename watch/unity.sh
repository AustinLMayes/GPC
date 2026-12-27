pi=0; po=0
while echo; do
  l=$(nettop -P -L 1 -J bytes_in,bytes_out -p "$(pgrep -x 'Unity Server')" 2>/dev/null | tail -1)
  i=$(echo "$l" | cut -d, -f2); o=$(echo "$l" | cut -d, -f3)
  [ "$pi" -gt 0 ] && echo "$(date +%H:%M:%S) in $(( (i-pi)/5 )) B/s out $(( (o-po)/5 )) B/s"
  pi=$i; po=$o; sleep 5
done
