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
sqlite3 "$out/xi.sqlite" "UPDATE zone_settings SET zoneip = '127.0.0.1', zoneport = 54240; DELETE FROM accounts_sessions;"

# The servers find the database by SQL_DATABASE.
sed -i "s/SQL_DATABASE = '[^']*'/SQL_DATABASE = 'xi.sqlite'/" "$out/settings/default/network.lua"
python3 "$src/3ds/make_bundle.py" "$out"
grep -n "SQL_DATABASE" "$out/settings/default/network.lua"
du -sh "$out"
find "$out" -type f | wc -l
