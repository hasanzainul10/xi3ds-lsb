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

// Finds each zone's text numbers in the player's own dialogue file.
//
// scripts/zones/*/IDs.lua numbers lines of one game version's dialogue, and
// its comments quote those lines. The quotes find the same lines in another
// version, where their numbers differ. Uses only the standard library, so
// 3ds/test/textmap_test.cpp builds it on its own.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace textmap
{

struct Entry
{
    std::string key;
    uint32_t    number{};
    std::string comment;
};

// The "NAME = number, -- quote" lines of an IDs.lua.
auto readEntries(std::string_view source) -> std::vector<Entry>;

// The number of each entry's line in the dialogue file image, in the order
// of entries. Empty when the image is not a dialogue file.
auto mapNumbers(std::string_view image, const std::vector<Entry>& entries) -> std::vector<uint32_t>;

// A whole file, or "" when it cannot be read.
auto readFile(const std::string& path) -> std::string;

// Mapped numbers kept in a file, so a zone's dialogue is read once and not
// at every start. A record holds as long as the dialogue file's size and the
// IDs.lua stay the same.
class Cache
{
public:
    explicit Cache(std::string path);

    // The zone's numbers, or empty when none fit.
    auto find(uint16_t zone, uint32_t dialogueSize, std::string_view source) const -> std::vector<uint32_t>;
    void store(uint16_t zone, uint32_t dialogueSize, std::string_view source, const std::vector<uint32_t>& numbers);

private:
    struct Record
    {
        uint32_t              dialogueSize{};
        uint32_t              sourceHash{};
        std::vector<uint32_t> numbers;
    };

    std::string                          path_;
    std::unordered_map<uint16_t, Record> records_;
};

// Writes the path of a zone's dialogue file to out. Returns 0 for none.
using PathFn = int (*)(int zone, char* out, std::size_t n);

void setDialoguePaths(PathFn paths);
auto dialoguePaths() -> PathFn;

} // namespace textmap
