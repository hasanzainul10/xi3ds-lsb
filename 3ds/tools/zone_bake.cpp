// Reads every zone's data files when a card is made, so the 3DS never parses their YAML. The 3DS shares one small
// heap between the game and the server, and after a while of play it has no free block as large as those texts.
//
// It runs in the card's folder, after make_bytecode.sh and make_data_stamp.py. The NPC, monster and settings files go into
// cache/server.pack through the server's own loader, and the roam regions into regions.pack
// (src/map/region_pack.h). 3ds/make_zone_bake.sh builds it as 32-bit code, so that the loader's keys are those
// of the 3DS.
#include "common/enum_traits.h"
#include "common/lite_pack.h"
#include "data/datasets/zones/mobs/dataset.h"
#include "data/datasets/zones/npcs/dataset.h"
#include "data/datasets/zones/regions/dataset.h"
#include "data/datasets/zones/settings/dataset.h"
#include "data/enums/zone.h"
#include "data/loader.h"
#include "region_pack.h"

#include <cstdio>
#include <cstring>
#include <exception>
#include <filesystem>
#include <string>
#include <vector>

// The loader's error line asks for it.
extern "C" long xi3ds_heap_free_kb()
{
    return 0;
}

// The loader logs through these. Here its lines go to the terminal, without the servers' settings and log files.
namespace logging
{

auto loggerFor(std::string_view) -> spdlog::logger*
{
    return spdlog::default_logger_raw();
}

void AddBacktrace(const char*, int, std::string_view)
{
}

void tapWarningOrError()
{
}

void detail::renderJsonLine(fmt::memory_buffer&, const LogRecord&)
{
}

} // namespace logging

namespace
{

namespace zones = xi::data::datasets::zones;

int failed = 0;

// The loader logs a file it cannot read and goes on. A card must not be made from one.
template <class Dataset>
auto load(const xi::ZoneId zoneId)
{
    auto records = xi::data::loadZoneFile<Dataset>(zoneId);
    if (!records && std::filesystem::exists(xi::data::zoneFilePath(zoneId, Dataset::kDataPath)))
    {
        std::fprintf(stderr, "%s: not read\n", xi::data::zoneFilePath(zoneId, Dataset::kDataPath).c_str());
        ++failed;
    }
    return records;
}

auto toRing(const xi::data::RegionRing& corners) -> RoamRegion::Ring
{
    RoamRegion::Ring ring;
    for (const auto& [x, y, z] : corners)
    {
        ring.push_back({ .x = x, .y = y, .z = z });
    }
    return ring;
}

} // namespace

int main(const int argc, char** argv)
try
{
    if (argc != 2)
    {
        std::fprintf(stderr, "usage: %s <card folder>\n", argv[0]);
        return 2;
    }
    std::filesystem::current_path(argv[1]);

    const auto stamp = regionpack::readStamp();
    if (stamp.empty())
    {
        std::fprintf(stderr, "%s has no data stamp\n", argv[1]);
        return 1;
    }
    // The server empties a pack without this note (3ds/xilocal/bytecode.cpp).
    if (!std::filesystem::exists("cache/lua.stamp"))
    {
        std::fprintf(stderr, "%s has no cache/lua.stamp: run make_bytecode.sh first\n", argv[1]);
        return 1;
    }

    std::vector<xi::ZoneId> withRegions;
    for (const auto& [name, zoneId] : xi::data::EnumTraits<xi::ZoneId>::kEntries)
    {
        load<zones::settings::Dataset>(zoneId);
        load<zones::npcs::Dataset>(zoneId);
        load<zones::mobs::Dataset>(zoneId);
        if (std::filesystem::exists(xi::data::zoneFilePath(zoneId, zones::regions::Dataset::kDataPath)))
        {
            withRegions.push_back(zoneId);
        }
    }
    litepack::settle();

    // Decoding a file also keeps a copy of it, and nothing would read the regions' copies: they go to a pack that
    // is thrown away.
    auto& store = litepack::server();
    store.pack  = "cache/unused.pack";
    store.index = "cache/unused.idx";

    std::FILE* out = std::fopen(regionpack::kPath, "wb");
    if (out == nullptr)
    {
        std::perror(regionpack::kPath);
        return 1;
    }

    regionpack::Header header{};
    std::memcpy(header.magic, regionpack::kMagic, sizeof(header.magic));
    std::memcpy(header.stamp, stamp.data(), sizeof(header.stamp));
    header.zones = static_cast<uint32_t>(withRegions.size());
    std::vector<regionpack::ZoneEntry> entries(withRegions.size());

    // The sizes are only known once the regions are written, so the entries are written again at the end.
    std::fwrite(&header, sizeof(header), 1, out);
    std::fwrite(entries.data(), sizeof(entries[0]), entries.size(), out);

    size_t regions = 0;
    for (size_t i = 0; i < withRegions.size(); ++i)
    {
        entries[i].zone   = static_cast<uint32_t>(withRegions[i]);
        entries[i].offset = static_cast<uint32_t>(std::ftell(out));

        const auto name    = xi::data::zoneDataName(withRegions[i], zones::regions::Dataset::kDataPath);
        const auto text    = xi::data::loadMergedYaml(fmt::format("data/{}.yaml", name), xi::data::getDataModulePaths(name, ".yaml"));
        const auto records = zones::regions::Dataset::decode(text);
        for (const auto& record : records)
        {
            std::vector<RoamRegion::Ring> holes;
            for (const auto& hole : record.Holes)
            {
                holes.push_back(toRing(hole));
            }
            const RoamRegion region(toRing(record.Outer), holes);

            regionpack::RegionEntry entry{ static_cast<uint32_t>(record.Name.size()), 0 };
            const long              start = std::ftell(out);
            std::fwrite(&entry, sizeof(entry), 1, out);
            std::fwrite(record.Name.data(), 1, record.Name.size(), out);
            const long body = std::ftell(out);
            region.write(out);
            const long end = std::ftell(out);

            entry.bodySize = static_cast<uint32_t>(end - body);
            std::fseek(out, start, SEEK_SET);
            std::fwrite(&entry, sizeof(entry), 1, out);
            std::fseek(out, end, SEEK_SET);
            ++entries[i].regions;
            ++regions;
        }
    }
    litepack::settle();
    std::filesystem::remove(store.pack);
    std::filesystem::remove(store.index);

    const long size = std::ftell(out);
    std::fseek(out, sizeof(header), SEEK_SET);
    std::fwrite(entries.data(), sizeof(entries[0]), entries.size(), out);
    const bool bad = std::ferror(out) != 0;
    if (std::fclose(out) != 0 || bad)
    {
        std::perror(regionpack::kPath);
        return 1;
    }

    std::printf("%zu zones, %zu regions, %ld bytes in %s\n", withRegions.size(), regions, size, regionpack::kPath);
    return failed == 0 ? 0 : 1;
}
catch (const std::exception& error)
{
    std::fprintf(stderr, "zone_bake: %s\n", error.what());
    return 1;
}
