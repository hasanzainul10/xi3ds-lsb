/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

#pragma once

#include <glaze/yaml.hpp>

#include <stdexcept>
#include <string_view>

#ifdef XI_LITE
#include <glaze/beve.hpp>

#include "common/lite_pack.h"

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <mutex>
#include <new>
#include <optional>
#include <string>
#include <unordered_map>
#include <utility>
#endif

namespace xi::data::yaml
{

inline constexpr glz::opts kStrictYaml{
    .error_on_unknown_keys = true,
    .error_on_missing_keys = true,
};

// Decode one YAML document with strict field checks.
template <class T>
auto readYaml(const std::string_view yaml) -> T
{
    T          value{};
    const auto error = glz::read_yaml<kStrictYaml>(value, yaml);
    if (error)
    {
        throw std::runtime_error(glz::format_error(error, yaml));
    }

    return value;
}

#ifdef XI_LITE
// Reading YAML takes the 3DS seconds at each start and at each zone's first
// load. The first read of a document keeps it in Glaze's binary form, keyed
// by the text, the type and the build, and later reads take that. Changed
// data, or a new build, goes back to the YAML.
//
// The copies sit one after another in cache/server.pack (lite_pack.h). One
// file per copy would put hundreds of files in a folder, and FAT reads the
// whole folder to open any of them.
inline auto cacheHash(const std::string_view text, uint64_t hash = 14695981039346656037ull) -> uint64_t
{
    for (const char c : text)
    {
        hash = (hash ^ static_cast<unsigned char>(c)) * 1099511628211ull;
    }
    return hash;
}

template <class T>
auto typeName() -> std::string_view
{
    return __PRETTY_FUNCTION__;
}

namespace pack
{

inline auto find(const uint64_t key, std::string& bytes) -> bool
{
    return litepack::find(litepack::server(), key, bytes);
}

inline void add(const uint64_t key, const std::string_view bytes)
{
    litepack::add(litepack::server(), key, bytes);
}

} // namespace pack

// With a data stamp on the card, a load also notes which text each data
// file held, so later starts skip the YAML files. Opening a file costs the
// 3DS tens of milliseconds, and a start reads hundreds.
//
// 3ds/make_data_stamp.py writes data/stamp.txt from every data and module
// file the card has. Data changed on the card by hand needs a new stamp, or
// no stamp: without one, every load reads its files.
namespace snapshot
{

// What a data file held: no file, or the hash of its text.
struct Note
{
    bool     present;
    uint64_t text;
};

// Set while a dataset decodes a noted text: read() takes the copy by this
// hash, and gets no text.
inline thread_local const uint64_t* knownText = nullptr;

// read() found no copy for a noted text.
struct NotKept : std::runtime_error
{
    NotKept()
    : std::runtime_error("no kept copy")
    {
    }
};

inline auto stamp() -> const std::optional<uint64_t>&
{
    static const std::optional<uint64_t> value = []() -> std::optional<uint64_t>
    {
        FILE* f = std::fopen("data/stamp.txt", "rb");
        if (f == nullptr)
        {
            return std::nullopt;
        }
        std::string text(128, '\0');
        text.resize(std::fread(text.data(), 1, text.size(), f));
        std::fclose(f);
        if (text.empty())
        {
            return std::nullopt;
        }
        return cacheHash(text, cacheHash("data stamp"));
    }();
    return value;
}

inline auto noteKey(const std::string_view path) -> uint64_t
{
    return cacheHash(path, *stamp());
}

inline auto lookup(const std::string_view path) -> std::optional<Note>
{
    if (!stamp())
    {
        return std::nullopt;
    }
    std::string bytes;
    if (!pack::find(noteKey(path), bytes))
    {
        return std::nullopt;
    }
    if (bytes.empty())
    {
        return Note{ false, 0 };
    }
    if (bytes.size() != sizeof(uint64_t))
    {
        return std::nullopt;
    }
    Note note{ true, 0 };
    std::memcpy(&note.text, bytes.data(), sizeof(note.text));
    return note;
}

inline void noteAbsent(const std::string_view path)
{
    if (stamp())
    {
        pack::add(noteKey(path), {});
    }
}

inline void notePresent(const std::string_view path, const std::string_view text)
{
    if (stamp())
    {
        const uint64_t hash = cacheHash(text);
        pack::add(noteKey(path), std::string_view(reinterpret_cast<const char*>(&hash), sizeof(hash)));
    }
}

// Decodes the noted text from its kept copy, or nothing if there is none.
template <class Dataset>
auto decode(const Note& note) -> std::optional<typename Dataset::Records>
{
    knownText = &note.text;
    try
    {
        auto records = Dataset::decode(std::string_view{});
        knownText    = nullptr;
        return records;
    }
    catch (const NotKept&)
    {
        knownText = nullptr;
        return std::nullopt;
    }
}

} // namespace snapshot

template <class T>
auto read(const std::string_view yaml) -> T
{
    // Not keyed on the build, so a card's copies serve any build that reads
    // the same data: the 3DS rebuilt them for minutes after each new
    // build. BEVE keeps each field's name and type, and a copy that no
    // longer reads back is made again below. T's size catches most other
    // layout changes.
    static const uint64_t typeKey = cacheHash(std::to_string(sizeof(T)), cacheHash(typeName<T>()));

    const uint64_t* known = snapshot::knownText;
    snapshot::knownText   = nullptr;
    const auto key        = cacheHash(typeName<T>(), known ? *known : cacheHash(yaml)) ^ typeKey;

    T           value{};
    std::string bytes;
    if (pack::find(key, bytes))
    {
        if (!glz::read_beve(value, bytes))
        {
            return value;
        }
        value = T{};
    }
    if (known)
    {
        throw snapshot::NotKept{};
    }

    value = readYaml<T>(yaml);
    // The value stands without its copy, which a later read can make.
    try
    {
        bytes.clear();
        if (!glz::write_beve(value, bytes))
        {
            pack::add(key, bytes);
        }
    }
    catch (const std::bad_alloc&)
    {
    }
    return value;
}
#else
template <class T>
auto read(const std::string_view yaml) -> T
{
    return readYaml<T>(yaml);
}
#endif

} // namespace xi::data::yaml
