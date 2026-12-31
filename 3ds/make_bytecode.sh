#!/bin/bash
# Fills the bytecode pack of the card folder $1, after make_bundle.py
# (3ds/tools/bytecode_bake.c). The tool is built 32-bit, like the 3DS, from
# a clone of the 3DS's own LuaJIT commit (build_luajit.sh), so the 3DS
# loads its bytecode. The clone and the tool are kept for the next card.
# LUA_DEBUG=1 keeps line numbers in the bytecode, for errors that name them.
#
#   make_bytecode.sh /w/card/xiserver
set -e
out=$1
src=/w/src
target=/w/3ds-deps/luajit
host=/w/3ds-deps/luajit-host
tool=/w/3ds-deps/bytecode_bake

commit=$(git -C "$target" rev-parse HEAD)
if [ ! -d "$host" ]; then
	git clone -q "$target" "$host"
fi
if [ "$(git -C "$host" rev-parse HEAD)" != "$commit" ] ||
   [ ! -f "$host/src/libluajit.a" ]; then
	git -C "$host" fetch -q origin
	git -C "$host" checkout -q "$commit"
	make -C "$host" clean > /dev/null
	make -C "$host/src" -j8 libluajit.a CC="gcc -m32" BUILDMODE=static \
		XCFLAGS="-DLUAJIT_DISABLE_JIT -DLUAJIT_USE_SYSMALLOC -DLUAJIT_SECURITY_PRNG=0" \
		> /dev/null
	rm -f "$tool"
fi
# The version names the bytecode's form. The 3DS build's header must agree.
want=$(grep -h "define LUAJIT_VERSION\b" /w/3ds-deps/out/include/luajit.h)
have=$(grep -h "define LUAJIT_VERSION\b" "$host/src/luajit.h")
if [ "$want" != "$have" ]; then
	echo "LuaJIT differs from the 3DS build's: $have, not $want" >&2
	exit 1
fi
if [ ! -x "$tool" ] || [ "$src/3ds/tools/bytecode_bake.c" -nt "$tool" ]; then
	gcc -m32 -O2 -I"$host/src" "$src/3ds/tools/bytecode_bake.c" \
		"$host/src/libluajit.a" -lm -ldl -o "$tool"
fi
"$tool" ${LUA_DEBUG:+--full} "$out"
