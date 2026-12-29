/*
 * Copies the lite server keeps on the card between starts, by a 64-bit
 * key, in one pack file, cache/server.pack, and its index: bytecode
 * (3ds/xilocal/bytecode.cpp), data files (src/map/data/yaml/read.h) and
 * what zones ask of them (src/map/lua/luautils.cpp). Writes only append: a
 * key added again points at its newest copy, and a start cut short leaves
 * bytes nothing points to, never an entry without its copy.
 */
#pragma once

#include "common/lite_prof.h"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <iterator>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <system_error>
#include <unordered_map>
#include <utility>
#include <vector>

namespace litepack
{

// An index entry: the key, then where the copy starts and its size.
struct Entry
{
    uint64_t key;
    uint32_t offset;
    uint32_t size;
};

// New copies wait in memory and are written in batches, as each write to
// the card takes tens of ms.
constexpr size_t kPendingCount = 256;
constexpr size_t kPendingBytes = 256 * 1024;

constexpr const char* kServerPack  = "cache/server.pack";
constexpr const char* kServerIndex = "cache/server.idx";

struct Store
{
    Store(const char* packPath, const char* indexPath);
    ~Store();

    const char*                                                 pack;
    const char*                                                 index;
    bool                                                        loaded       = false;
    size_t                                                      pendingBytes = 0;
    std::vector<Entry>                                          entries; // by key, as the index had them
    std::unordered_map<uint64_t, Entry>                         added;   // written since
    std::unordered_map<uint64_t, std::string>                   pending;
};

// What the stores share. The 3DS refuses an open past a few dozen files,
// the game's included, so at most one pack is open at a time, and none
// once nothing has been read for a while. It is not closed after each read:
// an open costs tens of ms.
struct Shared
{
    std::mutex          mutex;
    std::vector<Store*> stores;
    const Store*        readerOf = nullptr;
    FILE*               reader   = nullptr;
    bool                used     = false;
};

inline auto shared() -> Shared&
{
    static Shared instance;
    return instance;
}

// The functions below, up to locate(), need the shared lock.
inline void closeReader()
{
    auto& all = shared();
    if (all.reader != nullptr)
    {
        std::fclose(all.reader);
    }
    all.reader   = nullptr;
    all.readerOf = nullptr;
}

// Writes the waiting copies, then the entries that point to them, so the
// index never names bytes the pack lacks. A failed write drops them: a
// later start makes them again.
inline void commit(Store& s)
{
    if (s.pending.empty())
    {
        return;
    }
    const auto pending = std::exchange(s.pending, {});
    s.pendingBytes     = 0;
    closeReader();

    std::error_code error;
    std::filesystem::create_directories("cache", error);
    FILE* f = std::fopen(s.pack, "ab");
    if (f == nullptr)
    {
        return;
    }
    std::fseek(f, 0, SEEK_END);
    auto               offset = static_cast<uint32_t>(std::ftell(f));
    bool               good   = true;
    std::vector<Entry> written;
    for (const auto& [key, bytes] : pending)
    {
        good = good && std::fwrite(bytes.data(), 1, bytes.size(), f) == bytes.size();
        written.push_back({ key, offset, static_cast<uint32_t>(bytes.size()) });
        offset += static_cast<uint32_t>(bytes.size());
    }
    if (std::fclose(f) != 0 || !good)
    {
        return;
    }

    f = std::fopen(s.index, "ab");
    if (f == nullptr)
    {
        return;
    }
    good = std::fwrite(written.data(), sizeof(Entry), written.size(), f) == written.size();
    if (std::fclose(f) != 0 || !good)
    {
        return;
    }
    for (const Entry& entry : written)
    {
        s.added[entry.key] = entry;
    }
}

inline void load(Store& s)
{
    s.loaded      = true;
    long packSize = 0;
    if (FILE* f = std::fopen(s.pack, "rb"))
    {
        std::fseek(f, 0, SEEK_END);
        packSize = std::ftell(f);
        std::fclose(f);
    }
    FILE* f = std::fopen(s.index, "rb");
    if (f == nullptr)
    {
        return;
    }
    // An entry cut short at the end, or one past the pack's end, is left out.
    Entry entry{};
    while (std::fread(&entry, sizeof(entry), 1, f) == 1)
    {
        if (static_cast<long>(entry.offset) + static_cast<long>(entry.size) <= packSize)
        {
            s.entries.push_back(entry);
        }
    }
    std::fclose(f);
    std::ranges::stable_sort(s.entries, {}, &Entry::key);
}

// Where the newest written copy of key is, or null.
inline auto locate(const Store& s, const uint64_t key) -> const Entry*
{
    if (const auto it = s.added.find(key); it != s.added.end())
    {
        return &it->second;
    }
    // The last of equal keys is the newest.
    const auto after = std::ranges::upper_bound(s.entries, key, {}, &Entry::key);
    if (after == s.entries.begin() || std::prev(after)->key != key)
    {
        return nullptr;
    }
    return &*std::prev(after);
}

inline Store::Store(const char* packPath, const char* indexPath)
: pack(packPath)
, index(indexPath)
{
    auto&           all = shared();
    std::lock_guard lock(all.mutex);
    all.stores.push_back(this);
}

inline Store::~Store()
{
    auto&           all = shared();
    std::lock_guard lock(all.mutex);
    commit(*this);
    closeReader();
    std::erase(all.stores, this);
}

inline auto find(Store& s, const uint64_t key, std::string& bytes) -> bool
{
    auto&           all = shared();
    std::lock_guard lock(all.mutex);
    if (!s.loaded)
    {
        load(s);
    }
    if (const auto it = s.pending.find(key); it != s.pending.end())
    {
        bytes = it->second;
        return true;
    }
    const Entry* entry = locate(s, key);
    if (entry == nullptr)
    {
        return false;
    }
    if (all.readerOf != &s)
    {
        closeReader();
        all.reader = std::fopen(s.pack, "rb");
        if (all.reader == nullptr)
        {
            return false;
        }
        all.readerOf = &s;
    }
    all.used = true;
    bytes.resize(entry->size);
    const auto start = std::chrono::steady_clock::now();
    const bool good  = std::fseek(all.reader, static_cast<long>(entry->offset), SEEK_SET) == 0 &&
                       std::fread(bytes.data(), 1, bytes.size(), all.reader) == bytes.size();
    liteprof::packCount++;
    liteprof::packMicros += std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - start).count();
    return good;
}

inline void add(Store& s, const uint64_t key, const std::string_view bytes)
{
    auto&           all = shared();
    std::lock_guard lock(all.mutex);
    if (!s.loaded)
    {
        load(s);
    }
    // A copy only saves time later, so one with no room in memory is left out. The string is made first: a failure
    // must not leave an empty copy under the key.
    try
    {
        std::string copy(bytes);
        s.pending.insert_or_assign(key, std::move(copy));
    }
    catch (const std::bad_alloc&)
    {
        return;
    }
    s.pendingBytes += bytes.size();
    if (s.pending.size() >= kPendingCount || s.pendingBytes >= kPendingBytes)
    {
        commit(s);
    }
}

// Writes what waits, and closes a pack not read since the last call. The
// map server calls it every few seconds: the game ends its process without
// the stores' destructors.
inline void settle()
{
    auto&           all = shared();
    std::lock_guard lock(all.mutex);
    for (Store* s : all.stores)
    {
        commit(*s);
    }
    if (!std::exchange(all.used, false))
    {
        closeReader();
    }
}

// The server's one pack. A zone's load takes bytecode and data in turns, so
// two packs would mean an open for nearly every read.
inline auto server() -> Store&
{
    static Store instance(kServerPack, kServerIndex);
    return instance;
}

} // namespace litepack
