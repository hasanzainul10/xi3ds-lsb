#!/bin/bash
# Makes the card folder of xiserver.3dsx in $1 (sdmc:/3ds/xiserver):
# scripts, settings, modules, res, data, the navmeshes in $2 of the zones $3
# names ("Bastok_Markets,Port_Bastok", or "all"; the .nav files
# are named by zone), and xi.sqlite from the MariaDB database $4
# on host "database". With $5 "release", the database keeps no accounts,
# characters, sessions or IP records. MODULES_INIT names the module list
# under modules/ that the server was built with (CMake's XI_MODULES_INIT,
# init.txt if unset): the global scripts its modules patch run at start.
#
#   make_card.sh /w/card/xiserver /nav North_Gustaberg,Bastok_Markets xi3ds
set -e
out=$1
nav=$2
zones=$3
db=$4
release=$5
src=/w/src

rm -rf "$out"
mkdir -p "$out/navmeshes" "$out/log"
cp -r "$src/scripts" "$src/settings" "$src/modules" "$src/res" "$out/"
# The servers read zone and game data from data/*.yaml. The schemas and
# enum lists are only for the build.
cp -r "$src/data" "$out/"
rm -rf "$out/data/schemas" "$out/data/enums"
if [ "$zones" = all ]; then
	cp "$nav"/*.nav "$out/navmeshes/"
else
	for z in ${zones//,/ }; do
		cp "$nav/$z.nav" "$out/navmeshes/" 2> /dev/null || echo "no navmesh for zone $z"
	done
fi

python3 "$src/3ds/make_sqlite.py" --host database --db "$db" --out "$out/xi.sqlite"
# One map server on the 3DS serves every zone, on the client's loopback.
sql() { python3 -c 'import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); [print(r) for q in sys.argv[2].split(";") if q.strip() for r in c.execute(q)]; c.commit()' "$out/xi.sqlite" "$1"; }
sql "UPDATE zone_settings SET zoneip = '127.0.0.1', zoneport = 57240; DELETE FROM accounts_sessions;"
if [ "$release" = release ]; then
	# The chars trigger takes each character's rows in other tables with it.
	sql "DELETE FROM chars; DELETE FROM accounts; DELETE FROM account_ip_record"
	python3 -c 'import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute("VACUUM")' "$out/xi.sqlite"
	sql "SELECT 'accounts', COUNT(*) FROM accounts; SELECT 'chars', COUNT(*) FROM chars"
fi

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
python3 "$src/3ds/make_container_index.py" "$out"
python3 "$src/3ds/make_enchanted_gear.py" "$out"
python3 "$src/3ds/make_defer_list.py" "$out" "${MODULES_INIT:-init.txt}"
python3 "$src/3ds/make_squad_dialogue.py" "$out" "${MODULES_INIT:-init.txt}"
python3 "$src/3ds/make_bundle.py" "$out"
"$src/3ds/make_bytecode.sh" "$out"
python3 "$src/3ds/make_data_stamp.py" "$out"
# Built beforehand with make_zone_bake.sh. It needs the stamp.
"/w/3ds-deps/zone_bake-${BUILD:-build-fo}" "$out"
grep -n "SQL_DATABASE" "$out/settings/default/network.lua"
du -sh "$out"
find "$out" -type f | wc -l
