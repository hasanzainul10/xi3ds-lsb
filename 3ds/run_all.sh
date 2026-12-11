#!/bin/bash
# Runs world, connect, search and map (lazy zones) from /w/src until the
# container stops. Logs and map memory (seconds, VmRSS kB, VmData kB) go to
# /w/out/$1.
out=/w/out/$1
shift
mkdir -p "$out"
cd /w/src
./xi_world > "$out/world.log" 2>&1 &
sleep 2
./xi_connect > "$out/connect.log" 2>&1 &
./xi_search > "$out/search.log" 2>&1 &
./xi_map "$@" > "$out/map.log" 2>&1 &
pid=$!
: > "$out/mem.txt"
t=0
while [ -d /proc/$pid ]; do
	rss=$(awk '/VmRSS/ {print $2}' /proc/$pid/status)
	data=$(awk '/VmData/ {print $2}' /proc/$pid/status)
	echo "$t $rss $data" >> "$out/mem.txt"
	sleep 1
	t=$((t + 1))
done
echo "xi_map exited" >> "$out/mem.txt"
