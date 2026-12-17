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

#include <cstdint>
#include <filesystem>
#include <fmt/format.h>
#include <fstream>
#include <iterator>
#include <string>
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
// load. The first read of a document keeps it in Glaze's binary form, in a
// file named for the text and the type, and later reads take that. Changed
// data, or a type that no longer reads it, goes back to the YAML.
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

template <class T>
auto read(const std::string_view yaml) -> T
{
    const auto path = fmt::format("cache/data/{:016x}.beve", cacheHash(yaml, cacheHash(typeName<T>())));

    T value{};
    if (std::ifstream file{ path, std::ios::binary })
    {
        const std::string bytes{ std::istreambuf_iterator<char>(file), {} };
        if (!glz::read_beve(value, bytes))
        {
            return value;
        }
        value = T{};
    }

    value = readYaml<T>(yaml);
    std::string bytes;
    if (!glz::write_beve(value, bytes))
    {
        std::error_code error;
        std::filesystem::create_directories("cache/data", error);
        // Written whole under another name first: a start cut short leaves
        // no half file to read.
        const auto part = path + ".part";
        if (std::ofstream out{ part, std::ios::binary }; out.write(bytes.data(), static_cast<std::streamsize>(bytes.size())))
        {
            out.close();
            std::filesystem::rename(part, path, error);
        }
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
