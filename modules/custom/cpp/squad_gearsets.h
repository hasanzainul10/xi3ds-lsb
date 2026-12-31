//
// XI: Forever Offline, gear swaps for squads (2026-12-14, design "Gear swaps för squads", stage 3): the named gear sets.
//
// A gear set belongs to a player and a job: every squad mate of that player with that main job sees the same list
// (the owner's decision: sets are shared between mates of one job). A set has a number (1-16, its place in the list),
// a name the player gives it, and pieces. Rule Sets point at a set by its NAME (the owner's decision), so the name is
// unique per player and job.
//
//   squad_gear_set       (charid, job, set_no) -> name
//   squad_gear_set_item  (charid, job, set_no, slot, prio) -> itemid
//       prio is always 0 for now: the column is there so that several pieces per slot ("the first one that fits the
//       level") can come later without another table.
//
//   Lua:
//     GetSquadGearSets(charid, job) -> { [set_no] = { name = "...", items = { [slot] = itemid } } } | nil
//         nil when the tables could not be read (never an empty table then: a caller must not take "unreadable" for
//         "this player has no sets" and write over them).
//     SaveSquadGearSet(charid, job, set_no, name, { [slot] = itemid }) -> bool
//         Makes or replaces one set: its name and every piece, in one transaction.
//     DeleteSquadGearSet(charid, job, set_no) -> bool
//     SquadGearSetEngine() -> 1     marker: this map server keeps gear sets
//
// The checks (the name, the number, what may be in a set) are Lua's: modules/custom/lua/squad_gearsets.lua.
// Included by squad_body.cpp, whose module makes the tables at start and registers the functions (no init.txt line of
// its own: DEV's init.txt is the launcher's). custom/sql/squad_gear_sets.sql makes the same tables for a new world.
//

#pragma once

#include "common/database.h"
#include "common/lua.h"

#include "map/ai/ai_container.h"
#include "map/ai/helpers/gambits_container.h"
#include "map/ai/helpers/gambits_host.h"
#include "map/ai/states/ability_state.h"
#include "map/ai/states/magic_state.h"
#include "map/ai/states/range_state.h"
#include "map/ai/states/weaponskill_state.h"
#include "map/entities/battle_entity.h"
#include "map/lua/lua_base_entity.h"

#include <stdexcept>
#include <string>

namespace squadgearsets
{

inline auto makeTables() -> bool
{
    const bool sets = db::preparedStmt("CREATE TABLE IF NOT EXISTS `squad_gear_set` ("
                                       "  `charid` int(10) unsigned NOT NULL,"
                                       "  `job`    tinyint(3) unsigned NOT NULL,"
                                       "  `set_no` tinyint(3) unsigned NOT NULL,"
                                       "  `name`   varchar(24) NOT NULL DEFAULT '',"
                                       "  PRIMARY KEY (`charid`, `job`, `set_no`)"
                                       ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci") != nullptr;

    const bool items = db::preparedStmt("CREATE TABLE IF NOT EXISTS `squad_gear_set_item` ("
                                        "  `charid` int(10) unsigned NOT NULL,"
                                        "  `job`    tinyint(3) unsigned NOT NULL,"
                                        "  `set_no` tinyint(3) unsigned NOT NULL,"
                                        "  `slot`   tinyint(3) unsigned NOT NULL,"
                                        "  `prio`   tinyint(3) unsigned NOT NULL DEFAULT 0,"
                                        "  `itemid` int(10) unsigned NOT NULL DEFAULT 0,"
                                        "  PRIMARY KEY (`charid`, `job`, `set_no`, `slot`, `prio`)"
                                        ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci") != nullptr;

    return sets && items;
}

inline auto getSets(uint32 charId, uint32 job) -> sol::object
{
    const auto sets = db::preparedStmt("SELECT set_no, name FROM squad_gear_set WHERE charid = ? AND job = ?", charId, job);
    if (!sets)
    {
        ShowError("[squad_gearsets] the table squad_gear_set could not be read");
        return sol::make_object(::lua, sol::lua_nil);
    }

    auto result = ::lua.create_table();
    while (sets->next())
    {
        auto e                                = ::lua.create_table();
        e["name"]                             = sets->get<std::string>("name");
        e["items"]                            = ::lua.create_table();
        result[sets->get<uint32>("set_no")]   = e;
    }

    const auto items = db::preparedStmt("SELECT set_no, slot, itemid FROM squad_gear_set_item "
                                        "WHERE charid = ? AND job = ? AND prio = 0",
                                        charId, job);
    if (!items)
    {
        ShowError("[squad_gearsets] the table squad_gear_set_item could not be read");
        return sol::make_object(::lua, sol::lua_nil);
    }

    while (items->next())
    {
        const sol::optional<sol::table> e = result[items->get<uint32>("set_no")].get<sol::optional<sol::table>>();
        if (e)
        {
            sol::table pieces                   = (*e)["items"];
            pieces[items->get<uint32>("slot")] = items->get<uint32>("itemid");
        }
    }

    return sol::make_object(::lua, result);
}

inline auto saveSet(uint32 charId, uint32 job, uint32 setNo, const std::string& name, const sol::table& pieces) -> bool
{
    if (charId == 0 || job == 0 || job > 255 || setNo == 0 || setNo > 255)
    {
        return false;
    }

    return db::transaction(
        [&]()
        {
            if (!db::preparedStmt("REPLACE INTO squad_gear_set (charid, job, set_no, name) VALUES (?, ?, ?, ?)", charId, job, setNo, name))
            {
                throw std::runtime_error("squad_gear_set: the set could not be written");
            }

            if (!db::preparedStmt("DELETE FROM squad_gear_set_item WHERE charid = ? AND job = ? AND set_no = ?", charId, job, setNo))
            {
                throw std::runtime_error("squad_gear_set_item: the old pieces could not be removed");
            }

            for (const auto& [key, value] : pieces)
            {
                const sol::optional<double> slot = key.as<sol::optional<double>>();
                const sol::optional<double> item = value.as<sol::optional<double>>();
                if (!slot || !item || *slot < 0 || *slot > 15 || *item <= 0)
                {
                    continue;
                }

                if (!db::preparedStmt("INSERT INTO squad_gear_set_item (charid, job, set_no, slot, prio, itemid) VALUES (?, ?, ?, ?, 0, ?)",
                                      charId, job, setNo, static_cast<uint32>(*slot), static_cast<uint32>(*item)))
                {
                    throw std::runtime_error("squad_gear_set_item: a piece could not be written");
                }
            }
        });
}

inline auto deleteSet(uint32 charId, uint32 job, uint32 setNo) -> bool
{
    return db::transaction(
        [&]()
        {
            if (!db::preparedStmt("DELETE FROM squad_gear_set_item WHERE charid = ? AND job = ? AND set_no = ?", charId, job, setNo) ||
                !db::preparedStmt("DELETE FROM squad_gear_set WHERE charid = ? AND job = ? AND set_no = ?", charId, job, setNo))
            {
                throw std::runtime_error("squad_gear_set: the set could not be removed");
            }
        });
}

// SetGambitGearSet(entity, gambit id, n) -> bool
//     The rule with that id (what addGambit answered) wears gear set number n for its action (Gambit_t::gear_set;
//     0 = none). The numbers are Lua's: modules/custom/v2/gearswap.lua S.rule.
inline auto setGambitGearSet(CLuaBaseEntity* entity, const std::string& gambitId, const uint32 gearSet) -> bool
{
    if (entity == nullptr || entity->GetBaseEntity() == nullptr || gearSet > 0xFFFF)
    {
        return false;
    }

    auto* PContainer = gambits::ContainerOf(entity->GetBaseEntity());
    return PContainer != nullptr && PContainer->SetGearSet(gambitId, static_cast<uint16>(gearSet));
}

// SquadActionBusy(entity) -> bool
//     Is it in the middle of a spell, a job ability, a weapon skill or a ranged attack right now? What gearswap.lua asks
//     before it takes a rule's gear set off: the state itself, not a signal that may never come (an interrupted cast
//     fires no MAGIC_INTERRUPTED when its caster moved or was paralysed).
inline auto squadActionBusy(CLuaBaseEntity* entity) -> bool
{
    if (entity == nullptr)
    {
        return false;
    }

    auto* PEntity = dynamic_cast<CBattleEntity*>(entity->GetBaseEntity());
    if (PEntity == nullptr || PEntity->PAI == nullptr)
    {
        return false;
    }

    return PEntity->PAI->IsCurrentState<CMagicState>() || PEntity->PAI->IsCurrentState<CAbilityState>() ||
           PEntity->PAI->IsCurrentState<CWeaponSkillState>() || PEntity->PAI->IsCurrentState<CRangeState>();
}

inline void registerFunctions()
{
    ::lua.set_function("SetGambitGearSet", setGambitGearSet);
    ::lua.set_function("SquadActionBusy", squadActionBusy);
    ::lua.set_function("GetSquadGearSets", getSets);
    ::lua.set_function("SaveSquadGearSet", saveSet);
    ::lua.set_function("DeleteSquadGearSet", deleteSet);
    ::lua.set_function("SquadGearSetEngine", []() -> int32 { return 1; });
}

} // namespace squadgearsets
