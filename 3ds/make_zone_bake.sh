#!/bin/sh
# Builds zone_bake (3ds/tools/zone_bake.cpp), which make_card.sh runs. It
# is 32-bit code, like the 3DS, so it needs the i386 image, and it is
# static, so make_card.sh can run it in the devkitARM one. Run it once
# before make_card.sh, and again after a change to the data loader.
#
#   docker run --rm -v xi3ds-build:/w -v <this tree>:/w/src xi3ds-i386 \
#       /w/src/3ds/make_zone_bake.sh /w/build-fo
#
# $1 is the 3DS build: its generated headers, options and libraries are used.
set -e
build=$1
src=/w/src
out=/w/3ds-deps/zone_bake-$(basename "$build")
work=$(mktemp -d)

# The include folders and definitions of the map server, without the 3DS's
# own headers. The -m options lay structures out as on the 3DS.
python3 - "$build" > "$work/flags" << 'PY'
import json
import shlex
import sys

with open(sys.argv[1] + '/compile_commands.json', encoding='utf-8') as f:
    command = next(c['command'] for c in json.load(f)
                   if c['file'].endswith('/src/map/utils/zoneutils.cpp'))
words = shlex.split(command)
keep = []
for at, word in enumerate(words):
    path = words[at + 1] if word == '-isystem' else word[2:]
    if any(x in path for x in ('compat3ds', 'inproc', 'devkitpro',
                               '3ds-deps')):
        continue
    if word == '-isystem':
        keep += [word, path]
    elif word.startswith(('-I', '-D')) and not word.startswith('-D__'):
        keep.append(word)
print('\n'.join('"' + w.replace('\\', '\\\\').replace('"', '\\"') + '"'
                for w in keep))
PY

cd "$src"
data=src/map/data
for f in 3ds/tools/zone_bake.cpp src/map/roam_region.cpp \
	 src/map/region_pack.cpp $data/yaml/merge.cpp \
	 $data/shared_types/*/dataset.cpp \
	 $data/datasets/zones/*/dataset.cpp \
	 $(sed -n 's/^"\(.*spdlog.*\)\/include"$/\1\/src\/*.cpp/p; s/^"\(.*\/fmt\/.*\)\/include"$/\1\/src\/format.cc/p' "$work/flags"); do
	echo "$f"
done > "$work/files"
xargs -P 6 -I{} sh -c 'g++ -std=c++23 -O1 -malign-double -mlong-double-64 -ffunction-sections \
	-fdata-sections -w @"$1/flags" -c "$2" \
	-o "$1/$(echo "$2" | tr / _).o"' sh "$work" {} < "$work/files"
g++ -static -Wl,--gc-sections "$work"/*.o -o "$out"
rm -rf "$work"
echo "$out"
