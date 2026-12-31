/*
===========================================================================

  Copyright (c) 2021 LandSandBoat Dev Teams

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

#include "moduleutils.h"

#include "common/cbasetypes.h"
#include "common/ipp.h"
#include "common/utils.h"
#include "lua/luautils.h"
#include "zoneutils.h"

#include <common/types/hash_map.h>

#include <chrono>
#include <filesystem>
#include <fstream>
#include <set>
#include <string>
#include <string_view>

#include <fmt/ranges.h>

namespace
{

auto cppModules() -> std::vector<CPPModule*>&
{
    static std::vector<CPPModule*> cppModules{};
    return cppModules;
}

} // namespace

namespace moduleutils
{

namespace
{

struct Override
{
    std::string              filename;
    std::string              moduleName;
    std::string              overrideName;
    std::vector<std::string> nameParts;
    sol::object              func;
    bool                     enabled{ true };
    bool                     applied{ false };
};

// Keyed by the override's parent path. Per-key order is declaration order,
// which the apply step relies on for super chaining.
HashMap<std::string, std::vector<Override>> overrides;

auto applyOverride(sol::state& lua, sol::table table, Override& override, bool silent = false) -> bool
{
    if (override.nameParts.empty())
    {
        return false;
    }

    for (size_t i = 0; i < override.nameParts.size(); ++i)
    {
        const auto& part = override.nameParts[i];

        if (i == override.nameParts.size() - 1)
        {
#ifdef XI_LITE
            // Reading the path can run a deferred script, whose load applies
            // this same override. Applying it again would make it its own
            // super, and a call through it would never end.
            if (override.applied)
            {
                return true;
            }
#endif
            DebugModulesFmt("Applying override: {}", override.overrideName);

            if (table[part] == sol::lua_nil)
            {
                DebugModulesFmt("Inserting empty function to override for: {} ({})", override.overrideName, override.filename);
                table[part] = []()
                {
                };
            }
            else
            {
                DebugModulesFmt("Override target exists for: {} ({})", override.overrideName, override.filename);
            }

            const auto result = lua["applyOverride"](table, part, override.func, override.overrideName, override.filename);
            if (!result.valid())
            {
                const sol::error err = result;
                ShowError("applyOverride failed for %s: %s", override.overrideName, err.what());
                return false;
            }

            override.applied = true;
            return true;
        }

        table = table[part].get_or<sol::table>(sol::lua_nil);
        if (table == sol::lua_nil)
        {
            if (!silent)
            {
                ShowError("Cannot navigate to override path: %s (missing %s)", override.overrideName, part);
            }
            return false;
        }
    }
    return false;
}

void registerModule(const sol::table& moduleTable, const std::string& filename, const HashMap<std::string, uint16>& zoneSettingsPorts, uint16 currentPort)
{
    const auto moduleName = moduleTable.get_or("name", std::string{});

    // A non-boolean must not silently leave the module enabled.
    const auto enabledField = moduleTable.get<sol::optional<bool>>("enabled");
    if (!enabledField.has_value())
    {
        ShowErrorFmt("Module {} has a non-boolean 'enabled' field, skipping module ({})", moduleName, filename);
        return;
    }

    const auto moduleEnabled = enabledField.value();

    const auto stateSuffix = [&]() -> std::string_view
    {
        if (moduleEnabled)
        {
            return "";
        }

        return " (disabled)";
    }();

    ShowInfoFmt("=== Module: {}{} ===", moduleName, stateSuffix);

    auto declaredCount = size_t{ 0 };
    auto enabledCount  = size_t{ 0 };

    for (const auto& overrideTable : moduleTable.get_or("overrides", std::vector<sol::table>{}))
    {
        const auto nameField = overrideTable.get<sol::optional<std::string>>("name");
        if (!nameField.has_value() || nameField.value().empty())
        {
            ShowErrorFmt("Module {} declared an override with no target ({})", moduleName, filename);
            continue;
        }

        const auto&       name        = nameField.value();
        const sol::object func        = overrideTable["func"];
        const auto        caseEnabled = overrideTable.get_or("enabled", true);
        const auto        parts       = split(name, ".");

        ++declaredCount;

        auto enabled = moduleEnabled && caseEnabled;

        if (!moduleEnabled)
        {
            DebugModulesFmt("Declared override (skipped, module condition not met): {}", name);
        }
        else if (!caseEnabled)
        {
            // Lua supplies the reason; it is logged, not kept.
            const auto reason = overrideTable.get_or("reason", std::string{ "condition not met" });
            DebugModulesFmt("Declared override (skipped, {}): {}", reason, name);
        }

        // Multi-process: skip overrides targeting zones on a different port
        if (enabled && parts.size() >= 3 && parts[0] == "xi" && parts[1] == "zones")
        {
            const auto& zoneName = parts[2];
            const auto  portIt   = zoneSettingsPorts.find(zoneName);
            if (portIt != zoneSettingsPorts.end() && portIt->second != currentPort)
            {
                DebugModulesFmt("Declared override (skipped, {} runs on port {}): {}", zoneName, portIt->second, name);
                enabled = false;
            }
        }

        if (enabled)
        {
            DebugModulesFmt("Declared override: {}", name);
            ++enabledCount;
        }

        overrides[name.substr(0, name.rfind('.'))].emplace_back(Override{
            .filename     = filename,
            .moduleName   = moduleName,
            .overrideName = name,
            .nameParts    = parts,
            .func         = func,
            .enabled      = enabled,
        });
    }

    // Declaring no overrides is malformed whatever the condition evaluated to.
    // Declaring some and applying none is a normal configuration.
    if (declaredCount == 0)
    {
        ShowErrorFmt("No overrides declared in module: {} ({})", moduleName, filename);
    }
    else if (enabledCount == 0)
    {
        ShowInfoFmt("Module {}: {} overrides declared, none applied for this configuration", moduleName, declaredCount);
    }
}

} // namespace

void RegisterCPPModule(CPPModule* ptr)
{
    cppModules().emplace_back(ptr);
}

void OnInit()
{
    TracyZoneScoped;

    for (auto* module : cppModules())
    {
        module->OnInit();
    }
}

void OnZoneTick(CZone* PZone)
{
    TracyZoneScoped;

    for (auto* module : cppModules())
    {
        module->OnZoneTick(PZone);
    }
}

void OnTimeServerTick()
{
    TracyZoneScoped;

    for (auto* module : cppModules())
    {
        module->OnTimeServerTick();
    }
}

void OnCharZoneIn(CCharEntity* PChar)
{
    TracyZoneScoped;

    for (auto* module : cppModules())
    {
        module->OnCharZoneIn(PChar);
    }
}

void OnCharZoneOut(CCharEntity* PChar)
{
    TracyZoneScoped;

    for (auto* module : cppModules())
    {
        module->OnCharZoneOut(PChar);
    }
}

void OnPushPacket(CCharEntity* PChar, const std::unique_ptr<CBasicPacket>& packet)
{
    for (auto* module : cppModules())
    {
        module->OnPushPacket(PChar, packet);
    }
}

auto OnIncomingPacket(MapSession* PSession, CCharEntity* PChar, CBasicPacket& packet) -> bool
{
    TracyZoneScoped;

    for (auto* module : cppModules())
    {
        if (module->OnIncomingPacket(PSession, PChar, packet))
        {
            return true;
        }
    }

    return false;
}

void LoadLuaModules(IPP mapIPP)
{
    lua.safe_script_file("./modules/module_utils.lua");

    // Read module list from init.txt
    std::vector<std::string> list;
    {
        std::ifstream file(XI_MODULES_INIT, std::ios_base::in);
        std::string   line;
        while (std::getline(file, line))
        {
            if (!line.empty() && line[0] != '#' && line != "\n" && line != "\r" && line != "\r\n")
            {
                list.emplace_back(trim("./modules/" + line, " \t\r\n"));
            }
        }
    }

    // Expand directories into individual file paths
    std::vector<std::string> expandedList = list;
#ifdef XI_LITE
    // On the 3DS each folder walk and each stat goes to the SD card. The
    // card's init lists data folders with over a thousand files in them,
    // which cost a minute and a half to look at. The bundle already lists
    // every Lua file there is, and nothing else is loaded.
    const auto expandStart = std::chrono::steady_clock::now();
    const auto bundled     = luautils::bundleList();
    if (!bundled.empty())
    {
        for (const auto& entry : list)
        {
            if (entry.ends_with(".lua"))
            {
                continue;
            }
            for (const auto& file : luautils::scriptFiles(bundled, entry))
            {
                expandedList.emplace_back(file.relative_path().generic_string());
            }
        }
    }
    for (const auto& entry : bundled.empty() ? list : std::vector<std::string>{})
#else
    for (const auto& entry : list)
#endif
    {
        if (std::filesystem::is_directory(entry))
        {
            for (const auto& innerEntry : sorted_directory_iterator<std::filesystem::recursive_directory_iterator>(entry))
            {
                expandedList.emplace_back(innerEntry.relative_path().generic_string());
            }

            continue;
        }

        // A stale init.txt line used to load silently as if it asked for nothing.
        if (!std::filesystem::exists(entry))
        {
            ShowErrorFmt("init.txt entry does not exist: {}", entry);
        }
    }

    // Cache zone -> port mapping for multi-process override filtering
    HashMap<std::string, uint16> zoneSettingsPorts;

#ifdef XI_LITE
    const auto queryStart = std::chrono::steady_clock::now();
#endif
    const auto rset = db::preparedStmt("SELECT name, zoneport FROM zone_settings");
    while (rset && rset->next())
    {
        zoneSettingsPorts[rset->get<std::string>("name")] = rset->get<uint16>("zoneport");
    }
#ifdef XI_LITE
    const auto msSince = [](auto start)
    {
        const auto taken = std::chrono::steady_clock::now() - start;
        return static_cast<int>(std::chrono::duration_cast<std::chrono::milliseconds>(taken).count());
    };
    ShowInfo("moduleutils: %zu files from %zu lines took %d ms, zone ports %d ms", expandedList.size(), list.size(), msSince(expandStart), msSince(queryStart));
#endif

    const auto currentPort = [&]() -> uint16
    {
        if (mapIPP.getPort() == 0)
        {
            return settings::get<uint16>("network.MAP_PORT");
        }

        return mapIPP.getPort();
    }();

    // Module files self-register; their return values are ignored.
    for (const auto& entry : expandedList)
    {
        const auto path = std::filesystem::path(entry).relative_path();

#ifdef XI_LITE
        // The extension first: the stat goes to the SD card.
        if (path.filename() == "module_utils.lua" || path.extension() != ".lua" || (bundled.empty() && std::filesystem::is_directory(path)))
#else
        if (path.filename() == "module_utils.lua" || std::filesystem::is_directory(path) || path.extension() != ".lua")
#endif
        {
            continue;
        }

        const auto filename = path.filename().generic_string();

        // Per file, so a file that errors cannot leak state into the next one.
        ClearLuaModuleRegistries();

        const auto res = lua.safe_script_file(path.generic_string());
        if (!res.valid())
        {
            const sol::error err = res;
            ShowError("Failed to load module: %s", filename);
            ShowError(err.what());
            continue;
        }

        const sol::table moduleRegistry  = lua["xi"]["module"]["registry"];
        const sol::table commandRegistry = lua["xi"]["module"]["commandRegistry"];

        if (moduleRegistry.empty() && commandRegistry.empty())
        {
            // The old interface returned the command table instead of
            // registering it, and would otherwise vanish silently.
            if (res.get_type() == sol::type::table)
            {
                const sol::table returned = res;
                if (returned["cmdprops"].valid() && returned["onTrigger"].valid())
                {
                    ShowError("Command module returns a table instead of calling xi.module.registerCommand: %s", filename);
                    continue;
                }
            }

            // Anything else registering nothing is a data or helper file.
            DebugModulesFmt("File registered no modules or commands (library/data file): {}", filename);
            continue;
        }

        for (auto i = size_t{ 1 }; i <= commandRegistry.size(); ++i)
        {
            const auto entryTable = commandRegistry[i].get<sol::optional<sol::table>>();
            if (!entryTable.has_value())
            {
                ShowError("Malformed entry in command registry: %s", filename);
                continue;
            }

            const auto commandName = entryTable.value().get<sol::optional<std::string>>("name");
            if (!commandName.has_value())
            {
                ShowError("Command registered with no name: %s", filename);
                continue;
            }

            ShowInfoFmt("Registering module command: !{}", commandName.value());
            lua[sol::create_if_nil]["xi"]["commands"][commandName.value()] = entryTable.value()["command"];
        }

        for (auto i = size_t{ 1 }; i <= moduleRegistry.size(); ++i)
        {
            const auto moduleTable = moduleRegistry[i].get<sol::optional<sol::table>>();
            if (!moduleTable.has_value())
            {
                ShowError("Malformed entry in module registry: %s", filename);
                continue;
            }

            registerModule(moduleTable.value(), filename, zoneSettingsPorts, currentPort);
        }
    }

    ClearLuaModuleRegistries();
}

void ClearLuaModuleRegistries()
{
    // Emptied in place, so any handle held elsewhere stays valid.
    const auto result = lua.safe_script("for i = #xi.module.registry, 1, -1 do xi.module.registry[i] = nil end "
                                        "for i = #xi.module.commandRegistry, 1, -1 do xi.module.commandRegistry[i] = nil end");
    if (!result.valid())
    {
        const sol::error err = result;
        ShowError("Failed to clear module registries: %s", err.what());
    }
}

void CleanupLuaModules()
{
    overrides.clear();
}

auto HasLuaOverrides(const std::string& path) -> bool
{
    return overrides.contains(path);
}

void TryApplyLuaModules(const std::vector<std::string>& parts, bool isReload)
{
    if (parts.empty())
    {
        return;
    }

    const auto start = [&]() -> size_t
    {
        if (parts[0] == "globals")
        {
            return 1;
        }

        return 0;
    }();

    const auto lookupKey = fmt::format("xi.{}", fmt::join(parts.cbegin() + start, parts.cend(), "."));

    // Also try the bare filename stem for non-xi globals (e.g. utils, npcUtil convention files)
    const auto& bareKey = parts.back();

    const auto applyRange = [&](const std::string& key)
    {
        const auto it = overrides.find(key);
        if (it == overrides.end())
        {
            return;
        }

        for (auto& override : it->second)
        {
            if (!override.enabled)
            {
                continue;
            }

            if (isReload)
            {
                override.applied = false;
            }

            if (!override.applied)
            {
                auto table = lua["_G"];
                applyOverride(lua, table, override);
            }
        }
    };

    applyRange(lookupKey);
    if (bareKey != lookupKey)
    {
        applyRange(bareKey);
    }
}

void TryApplyRemainingLuaModules()
{
    auto table = lua["_G"];
    for (auto& [_, keyOverrides] : overrides)
    {
        for (auto& override : keyOverrides)
        {
            if (override.enabled && !override.applied)
            {
                applyOverride(lua, table, override, true);
            }
        }
    }
}

void ReportLuaModuleUsage()
{
    // XI: Forever Offline: a zone that waits until somebody enters it gets its overrides then (zoneutils::LoadZones)
    std::set<std::string> waiting;
    for (const auto& [zoneId, zoneName] : zoneutils::GetManagedZones())
    {
        if (zoneutils::GetZone(zoneId) == nullptr)
        {
            waiting.insert(zoneName);
        }
    }

    const auto isWaiting = [&](const std::string& name)
    {
        constexpr std::string_view prefix = "xi.zones.";
        return name.starts_with(prefix) && waiting.contains(name.substr(prefix.size(), name.find('.', prefix.size()) - prefix.size()));
    };

    for (const auto& [_, keyOverrides] : overrides)
    {
        for (const auto& override : keyOverrides)
        {
            if (override.enabled && !override.applied && !isWaiting(override.overrideName))
            {
                ShowErrorFmt("Override not applied: {} (module {}, {})", override.overrideName, override.moduleName, override.filename);
            }
        }
    }
}

}; // namespace moduleutils
