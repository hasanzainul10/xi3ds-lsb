/*
 * Copies the lite server keeps on the card between starts, by a 64-bit
 * key, in one pack file and its index. Writes only append: a key added
 * again points at its newest copy, and a start cut short leaves bytes
 * nothing points to, never an entry without its copy.
 */
#pragma once

#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <mutex>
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

struct Store;
inline void commit(Store& s);

// The files stay open: on the 3DS each open searches its folder. New
// entries wait in pending and are written in batches, as each write to the
// card takes tens of ms.
struct Store
{
    Store(const char* packPath, const char* indexPath)
    : pack(packPath)
    , index(indexPath)
    {
    }

    ~Store()
    {
        std::lock_guard lock(mutex);
        commit(*this);
    }

    const char*                                                 pack;
    const char*                                                 index;
    std::mutex                                                  mutex;
    bool                                                        loaded   = false;
    long                                                        packSize = 0;
    FILE*                                                       reader   = nullptr;
    FILE*                                                       packOut  = nullptr;
    FILE*                                                       indexOut = nullptr;
    std::unordered_map<uint64_t, std::pair<uint32_t, uint32_t>> entries;
    std::vector<Entry>                                          pending;
};

// Writes the pending entries, after the pack bytes they point to, so the
// index never names bytes the pack lacks. Needs the store's lock.
inline void commit(Store& s)
{
    if (s.pending.empty() || std::fflush(s.packOut) != 0)
    {
        return;
    }
    if (std::fwrite(s.pending.data(), sizeof(Entry), s.pending.size(), s.indexOut) == s.pending.size() &&
        std::fflush(s.indexOut) == 0)
    {
        for (const Entry& entry : s.pending)
        {
            s.entries[entry.key] = { entry.offset, entry.size };
        }
    }
    s.pending.clear();
}

// Needs the store's lock.
inline void load(Store& s)
{
    s.loaded = true;
    if (FILE* f = std::fopen(s.pack, "rb"))
    {
        std::fseek(f, 0, SEEK_END);
        s.packSize = std::ftell(f);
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
        if (static_cast<long>(entry.offset) + static_cast<long>(entry.size) <= s.packSize)
        {
            s.entries[entry.key] = { entry.offset, entry.size };
        }
    }
    std::fclose(f);
}

inline auto find(Store& s, const uint64_t key, std::string& bytes) -> bool
{
    std::lock_guard lock(s.mutex);
    if (!s.loaded)
    {
        load(s);
    }
    const auto it = s.entries.find(key);
    if (it == s.entries.end())
    {
        return false;
    }
    if (s.reader == nullptr)
    {
        s.reader = std::fopen(s.pack, "rb");
        if (s.reader == nullptr)
        {
            return false;
        }
    }
    bytes.resize(it->second.second);
    return std::fseek(s.reader, static_cast<long>(it->second.first), SEEK_SET) == 0 &&
           std::fread(bytes.data(), 1, bytes.size(), s.reader) == bytes.size();
}

inline void add(Store& s, const uint64_t key, const std::string_view bytes)
{
    std::lock_guard lock(s.mutex);
    if (!s.loaded)
    {
        load(s);
    }
    if (s.packOut == nullptr || s.indexOut == nullptr)
    {
        std::error_code error;
        std::filesystem::create_directories("cache", error);
        s.packOut  = s.packOut ? s.packOut : std::fopen(s.pack, "ab");
        s.indexOut = s.indexOut ? s.indexOut : std::fopen(s.index, "ab");
        if (s.packOut == nullptr || s.indexOut == nullptr)
        {
            return;
        }
    }

    const long offset = s.packSize;
    if (std::fwrite(bytes.data(), 1, bytes.size(), s.packOut) != bytes.size())
    {
        return;
    }
    s.packSize = offset + static_cast<long>(bytes.size());
    s.pending.push_back({ key, static_cast<uint32_t>(offset), static_cast<uint32_t>(bytes.size()) });
    if (s.pending.size() >= 32)
    {
        commit(s);
    }
}

} // namespace litepack
