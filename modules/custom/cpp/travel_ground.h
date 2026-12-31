#pragma once

// Where the walking map lets a body go on and the game lets no player: a bank too steep, a step too high, a gap too narrow.
// The walking map is made for monsters (steps of a yalm, slopes of 46 degrees); a player steps up half a yalm and walks up 45
// degrees. Worked out offline on the zone's own surfaces, one list per area in data/travel_ground.bin:
//   "XTG1", the number of areas, per area { zone id, print of its walking map, offset, packed size, borders, ways }, then the
//   lists (zlib): per border { polygon, next polygon }, per jump link or fix { polygon, next polygon, x y z, x y z }. The top
//   bit of the second polygon: no way at all, else a way round. Little endian; positions in twentieths of a yalm.
// An area whose walking map is not the one it was made for goes without.

#include "travel_path.h"

#include "common/logging.h"

#include <cstdint>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>
#include <zlib.h>

namespace travelground
{

constexpr auto     File     = "modules/custom/data/travel_ground.bin";
constexpr uint32_t NoWay    = 0x80000000U;
constexpr float    PerYalm  = 20.0f;
constexpr size_t   EdgeSize = 8;
constexpr size_t   WaySize  = 20;
constexpr uint32_t MaxCount = 1U << 20; // more areas, borders or bytes than any area has: a damaged file

struct Area
{
    uint32_t zone   = 0;
    uint32_t print  = 0;
    uint32_t offset = 0;
    uint32_t packed = 0;
    uint32_t edges  = 0;
    uint32_t ways   = 0;
};

template <typename T>
auto readAt(const std::vector<uint8_t>& data, const size_t at) -> T
{
    T value{};
    std::memcpy(&value, data.data() + at, sizeof(T));
    return value;
}

inline auto lengthOf(const uint32_t to) -> float
{
    if (to & NoWay)
    {
        return travelpath::SteepLength;
    }

    return travelpath::RoundLength;
}

inline void bar(const std::vector<uint8_t>& list, const Area& area, travelpath::Ways& ways)
{
    size_t at = 0;
    for (uint32_t i = 0; i < area.edges; ++i, at += EdgeSize)
    {
        const auto to = readAt<uint32_t>(list, at + 4);
        ways.bar(readAt<uint32_t>(list, at), to & ~NoWay, lengthOf(to));
    }

    const auto point = [&](const size_t from) -> travelpath::Point
    {
        travelpath::Point out{};
        for (size_t axis = 0; axis < 3; ++axis)
        {
            out[axis] = static_cast<float>(readAt<int16_t>(list, from + axis * 2)) / PerYalm;
        }

        return out;
    };
    for (uint32_t i = 0; i < area.ways; ++i, at += WaySize)
    {
        const auto to = readAt<uint32_t>(list, at + 4);
        ways.barWay(readAt<uint32_t>(list, at), to & ~NoWay, point(at + 8), point(at + 14), lengthOf(to));
    }
}

// The bars of this area onto its ways. -> how many; 0: none are known for this walking map
inline auto read(const uint32_t zone, const dtNavMesh& mesh, travelpath::Ways& ways) -> uint32_t
{
    std::ifstream file(File, std::ios::binary);
    char          magic[4]{};
    uint32_t      count = 0;
    file.read(magic, sizeof(magic));
    file.read(reinterpret_cast<char*>(&count), sizeof(count));
    if (!file || std::memcmp(magic, "XTG1", sizeof(magic)) != 0)
    {
        ShowErrorFmt("[bots-travel] {} cannot be read: travellers climb where no player can", File);
        return 0;
    }

    Area area{};
    for (uint32_t i = 0; i < count && file && area.zone != zone; ++i)
    {
        file.read(reinterpret_cast<char*>(&area), sizeof(area));
    }

    if (!file || area.zone != zone)
    {
        return 0;
    }

    if (area.print != travelpath::printOf(mesh))
    {
        ShowWarningFmt("[bots-travel] zone {}: {} was made for another walking map: travellers climb there where no player can", zone, File);
        return 0;
    }

    if (area.packed > MaxCount || area.edges > MaxCount || area.ways > MaxCount)
    {
        ShowErrorFmt("[bots-travel] zone {}: {} is damaged", zone, File);
        return 0;
    }

    std::vector<uint8_t> packed(area.packed);
    file.seekg(area.offset);
    file.read(reinterpret_cast<char*>(packed.data()), static_cast<std::streamsize>(packed.size()));
    std::vector<uint8_t> list(area.edges * EdgeSize + area.ways * WaySize);
    auto                 size = static_cast<uLongf>(list.size());
    if (!file || uncompress(list.data(), &size, packed.data(), area.packed) != Z_OK || size != list.size())
    {
        ShowErrorFmt("[bots-travel] zone {}: {} is damaged", zone, File);
        return 0;
    }

    bar(list, area, ways);
    return area.edges + area.ways;
}

} // namespace travelground
