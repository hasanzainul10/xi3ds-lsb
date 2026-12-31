//
// XI: Forever Offline, Squadmates V2 (2026-12-11, design "Squadmates V2", section 5.1): who is whose, in the database.
//
// A squad mate's character body (a bot player you recruited, or a squad mate enlisted as a character) belonged to its
// owner through a text file of the world (modules/custom/lua/squad_recruits_state.lua). Backups missed that file, and a
// database restore could make an unrelated bot the squad mate. This module keeps the same entries in the table
// squad_body, one row per body, so they go wherever the database goes.
//
//   Lua:
//     GetSquadBodies() -> { [body charid] = { owner, at, out, name, mj, ml, sj, sl, ws, mate, built, off, snap, g, seen,
//                                            lk, on, mn, strip, bag, give, gto } } | nil
//         Every row. nil when the table could not be read (never an empty table then: an empty answer would make every
//         recruit a free bot player again). ws is the text "id,id,...", as squad_recruits.lua writes it.
//     SaveSquadBodies(entries) -> bool
//         Replaces every row with the entries given (the same shape), in one transaction: all of them or none.
//     SquadBodyEngine() -> 1
//         Marker: this map server keeps the bodies in the database.
//     GetSquadOrder(charid) -> { [slot] = rank } | nil      SetSquadOrder(charid, { slot, ... }) -> bool
//         (18 squad slots) the "call all" order, column squad_mate.call_order (added here when missing).
//
// The table is made here at start if it is missing (and by custom/sql/squad_body.sql for a new world).
// squad_recruits.lua reads the old file once, puts it in the table and renames it *.imported.
//

#include "map/utils/moduleutils.h"

#include "common/database.h"
#include "common/lua.h"

#include "squad_body_row.h"
#include "squad_gearsets.h" // (2026-12-14, gear swaps stage 3) the named gear sets; made and registered in OnInit below

#include <stdexcept>
#include <string>

namespace
{

// the table, made at start when it is missing (db::preparedStmt checks its query at compile time: the text is written in the call)
auto makeTable() -> bool
{
    return db::preparedStmt("CREATE TABLE IF NOT EXISTS `squad_body` ("
                            "  `body_charid`  int(10) unsigned NOT NULL,"
                            "  `owner_charid` int(10) unsigned NOT NULL DEFAULT 0,"
                            "  `recruited_at` int(10) unsigned NOT NULL DEFAULT 0,"
                            "  `called`       tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `name`         varchar(15) NOT NULL DEFAULT '',"
                            "  `mjob`         tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `mlvl`         tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `sjob`         tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `slvl`         tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `weaponskills` varchar(255) NOT NULL DEFAULT '',"
                            "  `mate_id`      int(10) unsigned NOT NULL DEFAULT 0,"
                            "  `built`        tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `set_aside`    tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `snapshot`     varchar(1024) NOT NULL DEFAULT '',"
                            "  `guest`        tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `owner_seen`   int(10) unsigned NOT NULL DEFAULT 0,"
                            "  `mate_look`    int(10) unsigned NOT NULL DEFAULT 0,"
                            "  `owner_name`   varchar(15) NOT NULL DEFAULT '',"
                            "  `mate_name`    varchar(15) NOT NULL DEFAULT '',"
                            "  `strip`        tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `bag`          tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `give_back`    tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  `give_to`      int(10) unsigned NOT NULL DEFAULT 0,"
                            "  `recruited`    tinyint(3) unsigned NOT NULL DEFAULT 0,"
                            "  PRIMARY KEY (`body_charid`),"
                            "  KEY `owner` (`owner_charid`),"
                            "  KEY `mate` (`mate_id`)"
                            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci") != nullptr;
}

// Leave the bindings present on a bad schema. A nil read blocks conversion
// instead of making the Lua loader fall back to old file-based ownership.
bool ownershipReady = false;

auto getSquadBodies() -> sol::object
{
    if (!ownershipReady)
    {
        return sol::make_object(::lua, sol::lua_nil);
    }

    const auto rset = db::preparedStmt("SELECT body_charid, owner_charid, recruited_at, called, name, mjob, mlvl, sjob, slvl, "
                                       "weaponskills, mate_id, built, set_aside, snapshot, guest, owner_seen, mate_look, owner_name, "
                                       "mate_name, strip, bag, give_back, give_to, recruited FROM squad_body");
    if (!rset)
    {
        ShowError("[squad_body] the table squad_body could not be read");
        return sol::make_object(::lua, sol::lua_nil);
    }

    auto result = ::lua.create_table();
    while (rset->next())
    {
        auto e     = ::lua.create_table();
        e["owner"] = rset->get<uint32>("owner_charid");
        e["at"]    = rset->get<uint32>("recruited_at");
        e["out"]   = rset->get<uint32>("called");
        e["name"]  = rset->get<std::string>("name");
        e["mj"]    = rset->get<uint32>("mjob");
        e["ml"]    = rset->get<uint32>("mlvl");
        e["sj"]    = rset->get<uint32>("sjob");
        e["sl"]    = rset->get<uint32>("slvl");
        e["ws"]    = rset->get<std::string>("weaponskills");
        e["mate"]  = rset->get<uint32>("mate_id");
        e["built"] = rset->get<uint32>("built");
        e["off"]   = rset->get<uint32>("set_aside");
        e["snap"]  = rset->get<std::string>("snapshot");
        e["g"]     = rset->get<uint32>("guest");
        e["seen"]  = rset->get<uint32>("owner_seen");
        e["lk"]    = rset->get<uint32>("mate_look");
        e["on"]    = rset->get<std::string>("owner_name");
        e["mn"]    = rset->get<std::string>("mate_name");
        e["strip"] = rset->get<uint32>("strip");
        e["bag"]   = rset->get<uint32>("bag");
        e["give"]  = rset->get<uint32>("give_back");
        e["gto"]   = rset->get<uint32>("give_to");
        e["rec"]   = rset->get<uint32>("recruited");

        result[rset->get<uint32>("body_charid")] = e;
    }

    return sol::make_object(::lua, result);
}

auto saveSquadBodies(const sol::table& entries) -> bool
{
    if (!ownershipReady)
    {
        return false;
    }

    return db::transaction(
        [&]()
        {
            if (!db::preparedStmt("DELETE FROM squad_body"))
            {
                throw std::runtime_error("squad_body: the old rows could not be removed");
            }

            for (const auto& [key, value] : entries)
            {
                const sol::optional<double> id = key.as<sol::optional<double>>();
                if (!id || *id <= 0 || value.get_type() != sol::type::table)
                {
                    continue;
                }

                const sol::table e = value.as<sol::table>();
                squadbody::insert(static_cast<uint32>(*id), e);
            }
        });
}

// (2026-12-11, Squadmates V2 piece 2) a recruited bot player's squad row is made from its character. While it is
// offline its look and jobs are read here (online, squad_recruits.lua asks the character itself).
// SquadBodyCharacter(charid) -> { race, face, nation, mjob, sjob, jobs = { [job] = { level, exp } } } | nil
// (jobs: the unlocked ones with a level, char_jobs / char_exp, job 1-22)
auto squadBodyCharacter(uint32 charId) -> sol::object
{
    static const char* const names[] = { "war", "mnk", "whm", "blm", "rdm", "thf", "pld", "drk", "bst", "brd", "rng",
                                         "sam", "nin", "drg", "smn", "blu", "cor", "pup", "dnc", "sch", "geo", "run" };

    const auto rset = db::preparedStmt("SELECT c.nation, l.race, l.face, s.mjob, s.sjob, j.unlocked, "
                                       "j.war, j.mnk, j.whm, j.blm, j.rdm, j.thf, j.pld, j.drk, j.bst, j.brd, j.rng, j.sam, "
                                       "j.nin, j.drg, j.smn, j.blu, j.cor, j.pup, j.dnc, j.sch, j.geo, j.run, "
                                       "e.war AS ewar, e.mnk AS emnk, e.whm AS ewhm, e.blm AS eblm, e.rdm AS erdm, e.thf AS ethf, "
                                       "e.pld AS epld, e.drk AS edrk, e.bst AS ebst, e.brd AS ebrd, e.rng AS erng, e.sam AS esam, "
                                       "e.nin AS enin, e.drg AS edrg, e.smn AS esmn, e.blu AS eblu, e.cor AS ecor, e.pup AS epup, "
                                       "e.dnc AS ednc, e.sch AS esch, e.geo AS egeo, e.run AS erun "
                                       "FROM chars c JOIN char_look l ON l.charid = c.charid JOIN char_stats s ON s.charid = c.charid "
                                       "JOIN char_jobs j ON j.charid = c.charid LEFT JOIN char_exp e ON e.charid = c.charid "
                                       "WHERE c.charid = ?",
                                       charId);
    if (!rset || !rset->next())
    {
        return sol::make_object(::lua, sol::lua_nil);
    }

    auto result      = ::lua.create_table();
    result["nation"] = rset->get<uint32>("nation");
    result["race"]   = rset->get<uint32>("race");
    result["face"]   = rset->get<uint32>("face");
    result["mjob"]   = rset->get<uint32>("mjob");
    result["sjob"]   = rset->get<uint32>("sjob");

    const uint32 unlocked = rset->get<uint32>("unlocked");
    auto         jobs     = ::lua.create_table();
    for (uint32 job = 1; job <= 22; ++job)
    {
        const uint32 level = rset->get<uint32>(names[job - 1]);
        if (level > 0 && (unlocked & (1u << job)) != 0)
        {
            auto info     = ::lua.create_table();
            info["level"] = level;
            info["exp"]   = rset->isNull(std::string("e") + names[job - 1]) ? 0 : rset->get<uint32>(std::string("e") + names[job - 1]);
            jobs[job]     = info;
        }
    }

    result["jobs"] = jobs;
    return sol::make_object(::lua, result);
}

// (2026-12-11, 18 squad slots) the "call all" order is a column of the record: squad_mate.call_order, 0 = not listed,
// 1 = first. It was the char var SQUAD_ORDER, one digit per slot, which cannot hold slots 10-18.
auto addOrderColumn() -> bool
{
    return db::preparedStmt("ALTER TABLE `squad_mate` ADD COLUMN IF NOT EXISTS "
                            "`call_order` tinyint(3) unsigned NOT NULL DEFAULT 0") != nullptr;
}

// GetSquadOrder(charid) -> { [slot] = rank } (only the slots listed) | nil when it could not be read
auto getSquadOrder(uint32 charId) -> sol::object
{
    const auto rset = db::preparedStmt("SELECT slot, call_order FROM squad_mate WHERE charid = ? AND call_order > 0", charId);
    if (!rset)
    {
        return sol::make_object(::lua, sol::lua_nil);
    }

    auto result = ::lua.create_table();
    while (rset->next())
    {
        result[rset->get<uint32>("slot")] = rset->get<uint32>("call_order");
    }

    return sol::make_object(::lua, result);
}

// SetSquadOrder(charid, { slot, slot, ... }) -> bool: the slots in "call all" order; every other slot is unlisted.
// An empty list clears the order. One transaction.
auto setSquadOrder(uint32 charId, const sol::table& slots) -> bool
{
    return db::transaction(
        [&]()
        {
            if (!db::preparedStmt("UPDATE squad_mate SET call_order = 0 WHERE charid = ?", charId))
            {
                throw std::runtime_error("squad_mate: the call order could not be cleared");
            }

            const std::size_t count = slots.size();
            for (std::size_t i = 1; i <= count && i <= 255; ++i)
            {
                const sol::optional<double> slot = slots[i].get<sol::optional<double>>();
                if (!slot || *slot < 1 || *slot > 255)
                {
                    continue;
                }

                if (!db::preparedStmt("UPDATE squad_mate SET call_order = ? WHERE charid = ? AND slot = ?",
                                      static_cast<uint32>(i), charId, static_cast<uint32>(*slot)))
                {
                    throw std::runtime_error("squad_mate: the call order could not be written");
                }
            }
        });
}

// (2026-12-11, Squadmates V2 piece 4) the permanent id: squad_mate.uid, 32 hex characters, made once and never changed.
// squad_mate.id stays the in-world key (settings, bags, the passport renumbers it); uid is for what lives outside this
// database (personality files, a recruit's link across worlds) and travels with the row (passport and backup copy the
// world's own columns). A row without one (made by squad.cpp's insert, an older world, a backup from before) gets one at
// the start of the map server, or the first time it is asked for (SquadMateUid).
auto addUidColumn() -> bool
{
    return db::preparedStmt("ALTER TABLE `squad_mate` ADD COLUMN IF NOT EXISTS "
                            "`uid` char(32) NOT NULL DEFAULT ''") != nullptr;
}

auto fillUids() -> bool
{
    return db::preparedStmt("UPDATE squad_mate SET uid = REPLACE(UUID(), '-', '') WHERE uid = ''") != nullptr;
}

// SquadMateUid(mate id) -> its uid | nil (no such row, or the database could not be read)
auto squadMateUid(uint32 mateId) -> sol::object
{
    if (!db::preparedStmt("UPDATE squad_mate SET uid = REPLACE(UUID(), '-', '') WHERE id = ? AND uid = ''", mateId))
    {
        return sol::make_object(::lua, sol::lua_nil);
    }

    const auto rset = db::preparedStmt("SELECT uid FROM squad_mate WHERE id = ?", mateId);
    if (!rset || !rset->next())
    {
        return sol::make_object(::lua, sol::lua_nil);
    }

    return sol::make_object(::lua, rset->get<std::string>("uid"));
}

} // namespace

class SquadBodyModule : public CPPModule
{
    void OnInit() override
    {
        TracyZoneScoped;

        if (makeTable())
        {
            const auto table = db::preparedStmt("SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() "
                                                "AND table_name = 'squad_body' AND engine = 'InnoDB'");
            ownershipReady = table && table->next();
        }

        if (!ownershipReady)
        {
            ShowError("[squad_body] InnoDB squad_body storage is required. Check the table and restart the map server.");
        }

        // (squad_mate comes from custom/sql/squad.sql; a world without it has no squads to order)
        if (!addOrderColumn())
        {
            ShowWarning("[squad_body] squad_mate.call_order could not be added");
        }

        if (!addUidColumn() || !fillUids())
        {
            ShowWarning("[squad_body] squad_mate.uid could not be added or filled");
        }

        ::lua.set_function("SquadMateUid", squadMateUid);
        ::lua.set_function("SquadBodyCharacter", squadBodyCharacter);
        ::lua.set_function("GetSquadOrder", getSquadOrder);
        ::lua.set_function("SetSquadOrder", setSquadOrder);
        ::lua.set_function("GetSquadBodies", getSquadBodies);
        ::lua.set_function("SaveSquadBodies", saveSquadBodies);
        ::lua.set_function("SquadBodyEngine", []() -> int32 { return 1; });

        // (2026-12-14, gear swaps stage 3) the named gear sets of a player and job: squad_gearsets.h
        if (!squadgearsets::makeTables())
        {
            ShowError("[squad_gearsets] the tables squad_gear_set and squad_gear_set_item could not be made");
        }

        squadgearsets::registerFunctions();
    }
};

REGISTER_CPP_MODULE(SquadBodyModule);
