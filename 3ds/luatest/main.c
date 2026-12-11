/*
 * Runs LuaJIT on the 3DS and writes what the server's scripts need from it
 * (bit, goto, ffi, errors through pcall, a long loop's time) to
 * sdmc:/3ds/luatest.txt.
 */
#include <3ds.h>
#include <stdio.h>

#include <lauxlib.h>
#include <lua.h>
#include <lualib.h>

static const char *script =
	"local out = {}\n"
	"out[#out + 1] = 'version ' .. jit.version .. ' jit ' .. tostring(jit.status())\n"
	"out[#out + 1] = 'bit ' .. bit.band(0xF0F0, 0x0FF0) .. ' ' .. bit.lshift(1, 20)\n"
	"for i = 1, 3 do\n"
	"  if i == 2 then goto continue end\n"
	"  out[#out + 1] = 'goto ' .. i\n"
	"  ::continue::\n"
	"end\n"
	"local ffi = require('ffi')\n"
	"ffi.cdef('typedef struct { int a; double b; } pair;')\n"
	"local p = ffi.new('pair', 7, 2.5)\n"
	"out[#out + 1] = 'ffi ' .. p.a .. ' ' .. p.b\n"
	"local ok, err = pcall(function() error('boom') end)\n"
	"out[#out + 1] = 'pcall ' .. tostring(ok) .. ' ' .. tostring(err)\n"
	"local t0 = os.clock()\n"
	"local s, tbl = 0, {}\n"
	"for i = 1, 1000000 do s = s + i % 7; tbl[i % 1000] = s end\n"
	"out[#out + 1] = string.format('loop %d in %.0f ms', s, (os.clock() - t0) * 1000)\n"
	"return table.concat(out, '\\n')\n";

int main(void)
{
	FILE *f;
	lua_State *L;
	const char *text;

	gfxInitDefault();
	consoleInit(GFX_TOP, NULL);
	f = fopen("sdmc:/3ds/luatest.txt", "w");

	L = luaL_newstate();
	luaL_openlibs(L);
	if (luaL_dostring(L, script) == 0)
		text = lua_tostring(L, -1);
	else
		text = lua_tostring(L, -1);
	printf("%s\n\ndone\n", text);
	if (f) {
		fprintf(f, "%s\ndone\n", text);
		fclose(f);
	}
	lua_close(L);

	while (aptMainLoop()) {
		gspWaitForVBlank();
		gfxSwapBuffers();
	}
	gfxExit();
	return 0;
}
