#!/bin/bash
# Makes the card folder of xiserver.3dsx in $1 (sdmc:/3ds/xiserver):
# scripts, settings, modules, res, the navmeshes of the zones named after
# $2, and xi.sqlite from the MariaDB database $3 on host "database".
#
#   make_card.sh /w/card/xiserver /nav 106,235 xi3ds
set -e
out=$1
nav=$2
zones=$3
db=$4
src=/w/src

rm -rf "$out"
mkdir -p "$out/navmeshes" "$out/log"
cp -r "$src/scripts" "$src/settings" "$src/modules" "$src/res" "$out/"
for z in ${zones//,/ }; do
	cp "$nav/$z.nav" "$out/navmeshes/" 2> /dev/null || echo "no navmesh for zone $z"
done

python3 "$src/3ds/make_sqlite.py" --host database --db "$db" --out "$out/xi.sqlite"
# One map server on the 3DS serves every zone, on the client's loopback.
sqlite3 "$out/xi.sqlite" "UPDATE zone_settings SET zoneip = '127.0.0.1', zoneport = 57240; DELETE FROM accounts_sessions;"

# The servers find the database by SQL_DATABASE. The ports are the 57xxx
# ones of the client's offline mode: in Azahar the 3DS's ports are the PC's.
net="$out/settings/default/network.lua"
sed -i "s/SQL_DATABASE = '[^']*'/SQL_DATABASE = 'xi.sqlite'/" "$net"
sed -i -E "s/(LOGIN_AUTH_PORT *=) *[0-9]+/\1 57231/; s/(LOGIN_DATA_PORT *=) *[0-9]+/\1 57230/; s/(LOGIN_VIEW_PORT *=) *[0-9]+/\1 57001/; s/(SEARCH_PORT *=) *[0-9]+/\1 57002/" "$net"
grep -nE "_PORT *=" "$net"
# Any client version may sign in, as the 3DS client's data sets differ.
sed -i -E "s/(VER_LOCK *=) *[0-9]+/\1 0/" "$out/settings/default/login.lua"
grep -n "VER_LOCK" "$out/settings/default/login.lua"
# A zone loads in seconds on the 3DS, not milliseconds: the map server's
# watchdog, which stops the program, waits two minutes.
sed -i -E "s/(INACTIVITY_WATCHDOG_PERIOD *=) *[0-9]+/\1 120000/" "$out/settings/default/main.lua"
grep -n "INACTIVITY_WATCHDOG_PERIOD" "$out/settings/default/main.lua"
python3 "$src/3ds/make_bundle.py" "$out"
grep -n "SQL_DATABASE" "$out/settings/default/network.lua"
du -sh "$out"
find "$out" -type f | wc -l
