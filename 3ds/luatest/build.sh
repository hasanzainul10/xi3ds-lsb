#!/bin/bash
# Builds luatest.3dsx against the LuaJIT in $1.
set -e
deps=$1
cd "$(dirname "$0")"
arch="-march=armv6k -mtune=mpcore -mfloat-abi=hard -mfpu=vfp -mtp=soft"
arm-none-eabi-gcc $arch -O2 -D__3DS__ -specs=3dsx.specs \
	-I"$DEVKITPRO/libctru/include" -I"$deps/include" main.c \
	-L"$deps/lib" -L"$DEVKITPRO/libctru/lib" -lluajit-5.1 -lctru -lm \
	-o luatest.elf
3dsxtool luatest.elf luatest.3dsx
ls -la luatest.3dsx
