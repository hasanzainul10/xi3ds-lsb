#!/bin/bash
# Builds LuaJIT for the 3DS (ARM11, hard float) into $1, interpreter only:
# the 3DS gives a homebrew no executable memory to JIT into. A single-player
# server needs no hardened hash seed, hence LUAJIT_SECURITY_PRNG=0.
set -e
out=$1
src=/w/3ds-deps/luajit
if [ ! -d "$src" ]; then
	git clone -q https://github.com/LuaJIT/LuaJIT.git "$src"
fi
git -C "$src" checkout -q v2.1
git -C "$src" log -1 --format='LuaJIT %h %cd'
make -C "$src" clean > /dev/null
make -C "$src/src" -j8 libluajit.a \
	HOST_CC="gcc -m32" CROSS=arm-none-eabi- TARGET_SYS=Other \
	TARGET_CFLAGS="-march=armv6k -mtune=mpcore -mfloat-abi=hard -mfpu=vfp -mtp=soft -ffunction-sections -O2" \
	XCFLAGS="-DLUAJIT_DISABLE_JIT -DLUAJIT_USE_SYSMALLOC -DLUAJIT_SECURITY_PRNG=0" \
	BUILDMODE=static
mkdir -p "$out/lib" "$out/include"
cp "$src/src/libluajit.a" "$out/lib/libluajit-5.1.a"
cp "$src/src/"{lua.h,lualib.h,lauxlib.h,luaconf.h,lua.hpp,luajit.h} "$out/include/"
ls -la "$out/lib"
