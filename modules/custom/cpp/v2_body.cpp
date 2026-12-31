//
// XI: Forever Offline, Squadmates V2 step 3 (2026-12-11, design "Squadmates V2", section 3.3): what a perk gives a
// squad mate's body is LAID OVER its own and never written to the character.
//
// "Nothing a perk gives is written to the character" (design 3.3). The recruits wrote two such things: the level limit
// borrowed from the owner (player:setLevelCap, which updates char_jobs.genkai) and the world's "max skills"
// (player:setSkillLevel, which updates char_skills), so a released bot kept both. These set the same values in the
// map server's memory only; the character's own values stay in the database and come back at its next log in or
// change of area, and squad_recruits.lua lays the perk over again while it serves (R.sync, R.maxSkills).
//
//   Lua:
//     V2BodyLevelCap(charid, cap) -> bool      the highest level it may reach, in memory (jobs.genkai)
//     V2BodySkill(charid, skill, amount) -> bool
//         one combat or magic skill (amount in tenths, as setSkillLevel), in memory: the skill tables are built again
//         as setSkillLevel does, but nothing is saved. A skill-up of that skill is not possible at the cap, so the
//         game does not save it either (charutils::TrySkillUP saves only a skill that went up).
//     V2BodyEngine() -> 1                      marker: this map server lays the perks over in memory
// Both answer false for a character that is not in this map server's memory.
//
// (step 5b, design 3.4 "Merits: yours replace its own")
//     V2BodyMerits(bodyId, ownerId) -> bool
//         the merits that count for this body are its owner's (ownerId), or its own again (0): merit.cpp's
//         meritoverlay, read by GetMeritValue and the merit traits and abilities while both are in one area. Nothing is
//         copied and nothing is written: its own merits stay as they are, in memory and in the database. Its stats,
//         traits, abilities and weapon skills are built again when that changes, or when the body is a new one in
//         memory (a change of area or a log in builds a character again). -> true when they were built again
//
// (2026-12-11, Discord: players want squad mates that monsters ignore, as trusts were) the perk "Monsters don't notice it"
//     V2BodyUnseen(charid, on) -> bool
//         monsters never aggro this character while on (mob_controller.h, unseen): kept by id, so a change of area keeps
//         it. squad_recruits.lua sets it for a called body with the perk and clears it otherwise. -> true
//
// (2026-12-15, Discord Syfin: a New mate's body won drops nobody lotted while it had not passed yet) "Gil and drops"
//     V2BodyNoShare(charid, on) -> bool
//         this character never gets a treasure pool drop while on (treasure_pool.h, noshare): its lots count as passes,
//         the draw skips it and the pool does not wait for it. Kept by id, so a change of area keeps it.
//         squad_recruits.lua sets it for a called body with the perk and clears it otherwise. -> true
//
// (2026-12-16, Discord mark devlin: "I really wish I could see the cool down timers") "/p <mate> recast"
//     V2BodyRecasts(charid) -> { [recast id] = seconds, ... }
//         the job ability recasts running on that character now, in whole seconds until it can use one again (an ability
//         with charges: until the next charge). Empty for a character not in memory. custom/v2/requests.lua Q.recasts
//

#include "map/utils/moduleutils.h"

#include "common/lua.h"
#include "map/ai/controllers/mob_controller.h"
#include "map/entities/char_entity.h"
#include "map/job_points.h"
#include "map/merit.h"
#include "map/treasure_pool.h"
#include "map/recast_container.h"
#include "map/utils/charutils.h"
#include "map/utils/zoneutils.h"

#include <unordered_map>

namespace
{

// body id -> the body in memory whose stats were last built with its owner's merits (only compared, never used)
std::unordered_map<uint32, const CCharEntity*> meritsBuiltFor;

auto merits(uint32 bodyId, uint32 ownerId) -> bool
{
    const uint32 before = meritoverlay::OwnerOf(bodyId);
    meritoverlay::Set(bodyId, ownerId);

    CCharEntity* PChar = zoneutils::GetChar(bodyId);
    if (PChar == nullptr)
    {
        meritsBuiltFor.erase(bodyId);
        return false; // (offline: its own merits are loaded at its next log in, and the next pass decides again)
    }

    const auto built = meritsBuiltFor.find(bodyId);
    const bool fresh = ownerId != 0 && (built == meritsBuiltFor.end() || built->second != PChar);
    if (before == ownerId && !fresh)
    {
        return false;
    }

    // as the merit menu does after an upgrade (lua_base_entity.cpp raiseMerit), without saving and without taking gear off
    charutils::BuildingCharSkillsTable(PChar);
    charutils::CalculateStats(PChar);
    charutils::BuildingCharAbilityTable(PChar);
    charutils::BuildingCharTraitsTable(PChar);
    charutils::BuildingCharWeaponSkills(PChar);

    // (2026-12-14, Discord tealeah) the new Max HP and Max MP count at once, not at the next buff or change of gear. One that
    // was full stays full: a Monk's first MP would otherwise read as 0 percent, and its party's rules look at that.
    const bool fullHP = PChar->health.hp > 0 && PChar->health.hp >= PChar->GetMaxHP();
    const bool fullMP = PChar->health.hp > 0 && PChar->health.mp >= PChar->GetMaxMP();
    PChar->UpdateHealth();
    if (fullHP)
    {
        PChar->addHP(PChar->GetMaxHP());
    }

    if (fullMP)
    {
        PChar->addMP(PChar->GetMaxMP());
    }

    PChar->updatemask |= UPDATE_HP;

    if (ownerId != 0)
    {
        meritsBuiltFor[bodyId] = PChar;
    }
    else
    {
        meritsBuiltFor.erase(bodyId);
    }

    return true;
}

auto levelCap(uint32 charId, uint8 cap) -> bool
{
    CCharEntity* PChar = zoneutils::GetChar(charId);
    if (PChar == nullptr || cap == 0)
    {
        return false;
    }

    PChar->jobs.genkai = cap;
    return true;
}

auto skill(uint32 charId, uint8 skillId, uint16 amount) -> bool
{
    CCharEntity* PChar = zoneutils::GetChar(charId);
    if (PChar == nullptr || skillId >= MAX_SKILLTYPE)
    {
        return false;
    }

    PChar->RealSkills.skill[skillId]    = amount;
    PChar->WorkingSkills.skill[skillId] = (amount / 10) * 0x20 + PChar->WorkingSkills.rank[skillId];

    jobpointutils::RefreshGiftMods(PChar);
    charutils::BuildingCharSkillsTable(PChar);
    charutils::CheckWeaponSkill(PChar, skillId);
    return true;
}

// the job ability recasts running now: recast id -> whole seconds until it can be used again (with charges: the next charge)
auto recasts(const uint32 charId) -> sol::table
{
    sol::table out = ::lua.create_table();
    CCharEntity* PChar = zoneutils::GetChar(charId);
    if (PChar == nullptr || PChar->PRecastContainer == nullptr)
    {
        return out;
    }

    const auto* list = PChar->PRecastContainer->GetRecastList(xi::RecastType::Ability);
    if (list == nullptr)
    {
        return out;
    }

    const auto now = timer::now();
    for (const auto& recast : *list)
    {
        if (recast.RecastTime <= 0s)
        {
            continue;
        }

        auto left = recast.TimeStamp + recast.RecastTime - now;
        if (recast.chargeTime > 0s && recast.maxCharges > 0)
        {
            left -= recast.chargeTime * (recast.maxCharges - 1); // (a charge is back when what is left fits in the others)
        }

        const auto seconds = timer::count_seconds(left + 999ms); // (rounded up: "1 s" until it is really ready)
        if (seconds > 0)
        {
            out[static_cast<uint32>(recast.ID)] = static_cast<uint32>(seconds);
        }
    }

    return out;
}

} // namespace

class V2BodyModule : public CPPModule
{
    void OnInit() override
    {
        TracyZoneScoped;

        ::lua.set_function("V2BodyLevelCap", levelCap);
        ::lua.set_function("V2BodySkill", skill);
        ::lua.set_function("V2BodyMerits", merits);
        ::lua.set_function("V2BodyUnseen", [](const uint32 charId, const bool on) -> bool
                           {
                               unseen::Set(charId, on);
                               return true;
                           });
        ::lua.set_function("V2BodyNoShare", [](const uint32 charId, const bool on) -> bool
                           {
                               noshare::Set(charId, on);
                               return true;
                           });
        ::lua.set_function("V2BodyEngine", []() -> int32 { return 1; });
        ::lua.set_function("V2BodyRecasts", recasts);
    }
};

REGISTER_CPP_MODULE(V2BodyModule);
