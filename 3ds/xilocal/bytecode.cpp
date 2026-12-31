/*
 * Keeps the bytecode LuaJIT makes of each bundled script, so later starts
 * skip parsing the text. The server's start parses megabytes of Lua, and
 * the 3DS takes most of a second on the largest files.
 *
 * The link wraps luaL_loadfile and luaL_loadfilex (-Wl,--wrap), which take
 * the scripts loaded by require, dofile and loadfile, and lua_load, which
 * takes those sol2 loads by path: sol2 keeps its own copy of
 * luaL_loadfilex, which reads the file through lua_load. A
 * script that xi.bundle serves is looked up in cache/server.pack under its
 * path and the bundle's stamp (3ds/make_bundle.py). Without a copy the text
 * is parsed as before, and the bytecode LuaJIT dumps of it is kept. A new
 * bundle has a new stamp: the pack is emptied, and its scripts are parsed
 * once again. Files the bundle lacks are always read from the card.
 *
 * Parsing takes the 3DS minutes in all, so a card gets its pack filled
 * beforehand: a start that finds the file cache/fill, made by hand in an
 * emulator, parses every bundled script and then removes the file.
 */
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <functional>
#include <optional>
#include <string>

#include <lua.hpp>

#include "common/lite_pack.h"

extern "C" int  xi_bundle_has(const char* path);
extern "C" uint64_t xi_bundle_key(const char* path);
extern "C" void xi_bytecode_open(void);
extern "C" int  __real_luaL_loadfilex(lua_State* L, const char* filename, const char* mode);
extern "C" int  __wrap_luaL_loadfilex(lua_State* L, const char* filename, const char* mode);
extern "C" int  __wrap_luaL_loadfile(lua_State* L, const char* filename);
extern "C" int  __real_lua_load(lua_State* L, lua_Reader reader, void* data, const char* name);
extern "C" int  __wrap_lua_load(lua_State* L, lua_Reader reader, void* data, const char* name);

namespace
{

auto hash(const char* text, uint64_t h = 14695981039346656037ull) -> uint64_t
{
    for (; *text; ++text)
    {
        h = (h ^ static_cast<unsigned char>(*text)) * 1099511628211ull;
    }
    return h;
}

// The bundle's stamp, mixed with the LuaJIT version, which sets the
// bytecode's form. None while the card has no bundle, or one made before
// bundles had stamps. A pack kept for another stamp is removed.
auto stamp() -> const std::optional<uint64_t>&
{
    static const std::optional<uint64_t> value = []() -> std::optional<uint64_t>
    {
        if (!xi_bundle_has("xi.bundle.stamp"))
        {
            return std::nullopt;
        }
        FILE* f = std::fopen("xi.bundle.stamp", "rb");
        if (f == nullptr)
        {
            return std::nullopt;
        }
        char         text[129] = {};
        const size_t n         = std::fread(text, 1, sizeof(text) - 1, f);
        std::fclose(f);
        if (n == 0)
        {
            return std::nullopt;
        }
        const std::string value = std::to_string(hash(text, hash(LUAJIT_VERSION)));

        char  kept[32] = {};
        FILE* note     = std::fopen("cache/lua.stamp", "rb");
        if (note != nullptr)
        {
            std::fread(kept, 1, sizeof(kept) - 1, note);
            std::fclose(note);
        }
        if (value != kept)
        {
            std::remove(litepack::kServerPack);
            std::remove(litepack::kServerIndex);
            std::error_code error;
            std::filesystem::create_directories("cache", error);
            if ((note = std::fopen("cache/lua.stamp", "wb")) != nullptr)
            {
                std::fwrite(value.data(), 1, value.size(), note);
                std::fclose(note);
            }
        }
        return std::stoull(value);
    }();
    return value;
}

auto collect(lua_State*, const void* bytes, size_t size, void* out) -> int
{
    static_cast<std::string*>(out)->append(static_cast<const char*>(bytes), size);
    return 0;
}

} // namespace

namespace
{

// Loads the bundled script at path from its kept bytecode, or by parse,
// whose result is kept.
auto cached(lua_State* L, const char* path, const std::function<int()>& parse) -> int
{
    const uint64_t key = xi_bundle_key(path) ^ *stamp();
    std::string    bytes;
    if (litepack::find(litepack::server(), key, bytes))
    {
        // Bytecode with debug info keeps the name it was parsed under.
        // Stripped bytecode (3ds/tools/bytecode_bake.c) takes this one.
        const std::string name = std::string("@") + path;
        if (luaL_loadbuffer(L, bytes.data(), bytes.size(), name.c_str()) == 0)
        {
            return 0;
        }
        lua_pop(L, 1);
    }

    const int status = parse();
    if (status == 0)
    {
        bytes.clear();
        if (lua_dump(L, collect, &bytes) == 0 && !bytes.empty())
        {
            litepack::add(litepack::server(), key, bytes);
        }
    }
    return status;
}

} // namespace

extern "C" int __wrap_luaL_loadfilex(lua_State* L, const char* filename, const char* mode)
{
    // A stdin load, or one that refuses bytecode, goes on as asked.
    if (filename == nullptr || (mode != nullptr && std::strchr(mode, 'b') == nullptr) ||
        !stamp() || !xi_bundle_has(filename))
    {
        return __real_luaL_loadfilex(L, filename, mode);
    }
    return cached(L, filename, [&]
                  {
                      return __real_luaL_loadfilex(L, filename, mode);
                  });
}

// A chunk named "@path" is the file at path. The reader has opened it, and
// its caller closes it whether the reader ran or not.
extern "C" int __wrap_lua_load(lua_State* L, lua_Reader reader, void* data, const char* name)
{
    if (name == nullptr || name[0] != '@' || !stamp() || !xi_bundle_has(name + 1))
    {
        return __real_lua_load(L, reader, data, name);
    }
    return cached(L, name + 1, [&]
                  {
                      return __real_lua_load(L, reader, data, name);
                  });
}

// LuaJIT's own luaL_loadfile calls luaL_loadfilex inside its object file,
// where the link does not wrap it.
extern "C" int __wrap_luaL_loadfile(lua_State* L, const char* filename)
{
    return __wrap_luaL_loadfilex(L, filename, nullptr);
}

namespace
{

// Parses every bundled script that has no copy yet, and runs none.
void fill()
{
    FILE* list = std::fopen("xi.bundle.files", "rb");
    if (list == nullptr)
    {
        return;
    }
    char line[512];
    while (std::fgets(line, sizeof(line), list) != nullptr)
    {
        line[std::strcspn(line, "\r\n")] = '\0';
        const std::string path           = std::string("./") + line;
        if (!xi_bundle_has(path.c_str()))
        {
            continue;
        }
        lua_State* L = luaL_newstate();
        if (L == nullptr)
        {
            break;
        }
        __wrap_luaL_loadfilex(L, path.c_str(), nullptr);
        lua_close(L);
    }
    std::fclose(list);
    litepack::settle();
}

} // namespace

// Reads the stamp in the card folder, before the servers load a script.
// The call also links this file in: the link takes it from its archive
// only for a name that something before LuaJIT asks for.
extern "C" void xi_bytecode_open(void)
{
    if (!stamp())
    {
        return;
    }
    if (FILE* f = std::fopen("cache/fill", "rb"))
    {
        std::fclose(f);
        fill();
        std::remove("cache/fill");
    }
}
