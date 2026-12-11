#!/bin/bash
# Runs xi_map from /w/src for $1 seconds and samples its memory each second.
# Output: /w/out/<tag>/map.log and mem.txt (seconds, VmRSS kB, VmData kB).
secs=$1
tag=$2
shift 2
out=/w/out/$tag
mkdir -p "$out"
cd /w/src
./xi_map "$@" > "$out/map.log" 2>&1 &
pid=$!
: > "$out/mem.txt"
for ((t = 0; t < secs; t++)); do
	[ -d /proc/$pid ] || break
	rss=$(awk '/VmRSS/ {print $2}' /proc/$pid/status)
	data=$(awk '/VmData/ {print $2}' /proc/$pid/status)
	echo "$t $rss $data" >> "$out/mem.txt"
	sleep 1
done
kill $pid 2> /dev/null
wait $pid 2> /dev/null
tail -1 "$out/mem.txt"
grep -E 'ready to work|Total Memory' "$out/map.log" | tail -3
