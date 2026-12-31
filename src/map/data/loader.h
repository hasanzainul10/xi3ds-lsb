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

#include "common/enum_traits.h"
#include "common/logging.h"
#include "data/enums/zone.h"
#include "data/enums/zone_overlay.h"
#include "data/yaml/merge.h"
#include "data/yaml/read.h"

#include <cstdlib>
#include <exception>
#include <filesystem>
#include <fmt/format.h>
#ifdef XI_LITE
#include <mutex>
#include <unordered_map>
#endif
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#ifdef XI_3DS
extern "C" long xi3ds_heap_free_kb(void);
#endif

namespace xi::data
{

inline auto zoneDataName(const xi::ZoneId zoneId, const std::string_view name, const xi::ZoneOverlay overlay = xi::ZoneOverlay::None) -> std::string
{
    if (overlay != xi::ZoneOverlay::None)
    {
        return fmt::format("zones/{}/overlays/{}/{}", EnumTraits<xi::ZoneId>::toName(zoneId), EnumTraits<xi::ZoneOverlay>::toName(overlay), name);
    }

    return fmt::format("zones/{}/{}", EnumTraits<xi::ZoneId>::toName(zoneId), name);
}

inline auto zoneFilePath(const xi::ZoneId zoneId, const std::string_view name, const xi::ZoneOverlay overlay = xi::ZoneOverlay::None) -> std::string
{
    return fmt::format("data/{}.yaml", zoneDataName(zoneId, name, overlay));
}

// An overlay has ids and templates of its own, kept under its number instead of the zone's.
inline auto entityZone(const xi::ZoneId zoneId, const xi::ZoneOverlay overlay) -> xi::ZoneId
{
    if (overlay != xi::ZoneOverlay::None)
    {
        return static_cast<xi::ZoneId>(overlay);
    }

    return zoneId;
}

// The overlays a zone has files for.
inline auto zoneOverlays(const xi::ZoneId zoneId) -> std::vector<xi::ZoneOverlay>
{
    std::vector<xi::ZoneOverlay> overlays;

    const auto directory = fmt::format("data/zones/{}/overlays", EnumTraits<xi::ZoneId>::toName(zoneId));
    if (std::filesystem::is_directory(directory))
    {
        for (const auto& entry : std::filesystem::directory_iterator(directory))
        {
            if (!entry.is_directory())
            {
                continue;
            }

            overlays.emplace_back(EnumTraits<xi::ZoneOverlay>::fromName(entry.path().filename().string()));
        }
    }

    return overlays;
}

// Per-zone data file. No core file means the zone declares none of this kind.
template <class Dataset>
auto decodeZoneFile(const xi::ZoneId zoneId, const xi::ZoneOverlay overlay) -> std::optional<typename Dataset::Records>
{
    const auto path = zoneFilePath(zoneId, Dataset::kDataPath, overlay);
#ifdef XI_LITE
    const auto noted = yaml::snapshot::lookup(path);
    if (noted && !noted->present)
    {
        return std::nullopt;
    }
#endif
    try
    {
#ifdef XI_LITE
        if (noted)
        {
            if (auto records = yaml::snapshot::decode<Dataset>(*noted))
            {
                if constexpr (requires { Dataset::verifyZone(*records, zoneId); })
                {
                    Dataset::verifyZone(*records, entityZone(zoneId, overlay));
                }
                return records;
            }
        }
#endif
        if (!std::filesystem::exists(path))
        {
#ifdef XI_LITE
            yaml::snapshot::noteAbsent(path);
#endif
            return std::nullopt;
        }

        const auto modules = getDataModulePaths(zoneDataName(zoneId, Dataset::kDataPath, overlay), ".yaml");
        const auto text    = loadMergedYaml(path, modules);
        auto       records = Dataset::decode(text);
#ifdef XI_LITE
        yaml::snapshot::notePresent(path, text);
#endif
        if constexpr (requires { Dataset::verifyZone(records, zoneId); })
        {
            Dataset::verifyZone(records, entityZone(zoneId, overlay));
        }

        return records;
    }
    catch (const std::exception& error)
    {
#ifdef XI_LITE
        // On the 3DS std::exit hangs the whole app, game included. The
        // zone goes on without this file's data instead.
#ifdef XI_3DS
        ShowErrorFmt("{} is not valid, the zone goes on without it ({} KB heap free): {}", path, xi3ds_heap_free_kb(), error.what());
#else
        ShowErrorFmt("{} is not valid, the zone goes on without it: {}", path, error.what());
#endif
        return std::nullopt;
#else
        // Catch exceptions from workers, report the file and stop deliberately.
        ShowCriticalFmt("{} is not valid: {}", path, error.what());
        std::exit(-1);
#endif
    }
}

template <class Dataset>
auto loadZoneFile(const xi::ZoneId zoneId, const xi::ZoneOverlay overlay = xi::ZoneOverlay::None) -> std::optional<typename Dataset::Records>
{
#ifdef XI_LITE
    // On the 3DS the map, world and connect servers share one process, and
    // each reads every zone's settings at its start. The map reads them
    // again in play. Each file is decoded once and kept, as they are small.
    if constexpr (Dataset::kDataPath == std::string_view{ "zone" })
    {
        if (overlay != xi::ZoneOverlay::None)
        {
            return decodeZoneFile<Dataset>(zoneId, overlay);
        }

        static std::mutex                                                               mutex;
        static std::unordered_map<xi::ZoneId, std::optional<typename Dataset::Records>> kept;

        const std::lock_guard lock(mutex);
        if (const auto found = kept.find(zoneId); found != kept.end())
        {
            return found->second;
        }
        return kept.emplace(zoneId, decodeZoneFile<Dataset>(zoneId, overlay)).first->second;
    }
#endif
    return decodeZoneFile<Dataset>(zoneId, overlay);
}

} // namespace xi::data
