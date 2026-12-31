//
// Squad Mates (v1.9)
//
//   Persistent, customizable Trust-style party members.
//
//   - Each squad mate (squad_mate) has a level and exp for every job (squad_job).
//   - Spawns a squad mate as a Trust: the trust that matches the chosen main job is used as the
//     template for AI, spells and weaponskills, while job, subjob and level come from the record.
//   - Optionally gives the mate a player race and face.
//   - Equipment (squad_equip): item modifiers, main hand weapon stats and armor appearance.
//   - Needs trustutils.patch applied (adds trustutils::SquadSpec).
//
//   Lua:
//   - SpawnSquadMate(player, { id, mjob, sjob, mlevel, slevel, template, race, face, equip }) -> trust entity or nil
//   - GetSquad(charId)                       -> array of squad mates, each with a .jobs[jobId] = { level, exp }
//   - SaveSquadMate(charId, slot, record)    -> creates or updates a squad mate, returns its id
//   - SetSquadJob(squadId, job, level, exp)
//   - AddSquadExp(squadId, job, exp, cap)    -> { level, exp, gained }
//   - GetSquadExpNeeded(level)               -> exp needed for the next level
//   - DeleteSquadMate(charId, slot)
//   - SetSquadEquip(squadId, job, slot, itemId)   (itemId 0 removes the item)
//   - FindSquadItem(text)                         -> item id from a numeric id or an item name, 0 if not found
//   - GetSquadItemInfo(itemId)                    -> { valid, name, level, jobs, slot, skill, shield, dmg, delay, mods } for equipment
//   - Trading: when a player trades items to one of their squad mates, the offered items are handed to the Lua function
//              xi.squad.onTrade(player, trust, items), where items = array of { itemId, slot, quantity }.
//   - BuildStarterGear(job)                       -> { [slot] = itemId } basic level 1 gear for that job
//   - SquadSpawnPet(mate, petId) -> bool     summons a pet (needs trust-squad-pets.patch)
//   - SquadHasPet(mate) -> bool
//   - SquadPetAttack(mate, target)           sends the pet at the enemy, if it is not already fighting
//   - Party chat: typing a spell name casts it. Results go to xi.squad.onSpellCommand(player, mate, spellName, result).
//   - Party chat: typing a job ability name (or "2hr") uses it. Results go to
//     xi.squad.onAbilityCommand(player, mate, abilityName, result, abilityId).
//   - SquadUseAbility(player, mate, abilityId) -> result ("cast", "unknown", "notready", "notarget", "busy")
//   - SquadNewSpells(job, oldLevel, newLevel) -> names of spells that job learns between those levels
//   - UnlockSquadItem(charId, itemId)             -> adds an item to the shared squad collection
//   - GetSquadUnlocks(charId)                     -> table with [itemId] = true for each unlocked item
//   - GetSquadWeaponSkillIds(mate)                -> { { id, name } ... } every weapon skill a called mate can use now
//   - SquadApplyWeaponSkills(mate, wsId) -> bool  rebuilds a called mate's weapon skills now, narrowed to wsId (0 = all)
//

#include "common/database.h"
#include "common/lite_prof.h"
#include <algorithm>
#include "map/ability.h"
#include "map/recast_container.h"
#include "map/ai/ai_container.h"
#include "map/autotranslate.h"
#include "common/lua.h"
#include "map/entities/char_entity.h"
#include "map/merit.h" // Gambits v2 U13: the owner's merit unlocks (CMeritPoints::GetMerit)
#include "map/entities/mob_entity.h"
#include "map/entities/trust_entity.h"
#include "map/item_container.h"
#include "map/items/item.h"
#include "map/items/item_equipment.h"
#include "map/items/item_weapon.h"
#include "map/lua/lua_base_entity.h"
#include "map/utils/blueutils.h"
#include "map/utils/charutils.h"
#include "map/utils/hardcoreutils.h"
#include "map/utils/itemutils.h"
#include "map/map_session.h"
#include "map/party.h"
#include "map/enums/chat_message_type.h"
#include "map/enums/msg_std.h"
#include "map/packets/c2s/0x077_group_change2.h"
#include "map/mob_spell_container.h"
#include "map/spell.h"
#include "map/blue_spell.h"
#include "map/packets/basic.h"
#include "map/packets/s2c/0x017_chat_std.h"
#include "map/packets/entity_update.h" // MODEL_EQUIPPED (squadRefreshLook)
#include "map/ai/controllers/trust_controller.h"
#include "map/ai/helpers/gambits_container.h"
#include "map/ai/helpers/gambits_host.h" // (ContainerOf)
#include "map/ai/helpers/squad_cast_approach.h"
#include "map/ai/helpers/squad_gear_rules.h" // (2026-12-02) the look of a covering piece
#include "map/ai/helpers/squad_spell_kind.h"
#include "map/ai/helpers/pathfind/path_builder.h" // (SquadPathLength)
#include "map/zone.h"
#include "map/ai/states/magic_state.h"
#include "map/ai/states/attack_state.h" // (trySquadCast: free to act while engaged)
#include "map/lua/luautils.h"           // (trySquadCast: why a cast is refused)
#include "map/packets/c2s/0x032_trade_req.h"
#include "map/packets/c2s/0x0b5_chat_std.h"
#include "map/packets/c2s/0x036_item_transfer.h"
#include "map/utils/moduleutils.h"
#include "map/utils/petutils.h"
#include "map/utils/trustutils.h"
#include "map/utils/battleutils.h"
#include "map/utils/dataset_loader.h"
#include "map/data/datasets/spells/dataset.h"
#include "map/weapon_skill.h"
#include "map/mobskill.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <set>
#include <sstream>
#include <map>
#include <optional>
#include <string>
#include <tuple>

#ifdef XI_3DS
extern "C" long xi3ds_heap_free_kb(void);
#endif

namespace
{

// Main job id -> trust spell id used as the template for that job
std::map<int, uint32> jobTemplates;

// Entity id -> squad id for squad mates we have spawned, so they are recognised even if their SQUAD_ID tag is lost
std::map<uint32, uint32> squadEntities;

bool isPassiveTemplate(std::string name)
{
    std::transform(name.begin(), name.end(), name.begin(), [](unsigned char c)
                   { return static_cast<char>(std::tolower(c)); });

    // Walking GEO bubbles are untargetable, so they make poor squad mates
    for (const char* bad : { "sakura", "moogle", "star_sibyl", "star sibyl", "kuyin" })
    {
        if (name.find(bad) != std::string::npos)
        {
            return true;
        }
    }

    return false;
}

// What a squad mate wears, as the appearance values sent to the game client. Characters that are not players are sent these values
// as they are stored, so each armor piece carries its slot (head 0x1000, body 0x2000, hands 0x3000, legs 0x4000, feet 0x5000,
// main 0x6000, sub 0x7000, ranged 0x8000). 0 means nothing is shown in that slot.
struct OutfitLook
{
    uint16 head{ 0 }, body{ 0 }, hands{ 0 }, legs{ 0 }, feet{ 0 }, main{ 0 }, sub{ 0 }, ranged{ 0 };
    uint16 covered{ 0 }; // (2026-12-02) the look slots (bits 4 .. 8) a covering piece of this set fills
};

// `equip` maps equipment slot index -> item id (0 main, 1 sub, 2 ranged, 3 ammo, 4 head, 5 body, 6 hands, 7 legs, 8 feet, ...)
auto outfitLook(const sol::table& equip) -> OutfitLook
{
    OutfitLook look{};

    for (const auto& entry : equip)
    {
        const int    slot   = entry.first.as<int>();
        const uint16 itemId = static_cast<uint16>(entry.second.as<uint32>());

        const auto* item = xi::items::lookup<CItemEquipment>(itemId);
        if (item == nullptr)
        {
            continue;
        }

        const uint16 model    = item->getModelId();
        const auto   withSlot = [model](const uint16 slotBase) -> uint16
        {
            return model != 0 ? static_cast<uint16>(slotBase + model) : static_cast<uint16>(0);
        };

        switch (slot)
        {
            case 0:
                look.main = withSlot(0x6000);
                // (2026-11-18, Rysan) hand-to-hand weapons are worn on both hands: a player's sub look carries the
                // same model, so without it the mate showed the weapon on one hand only
                if (const auto* h2h = dynamic_cast<const CItemWeapon*>(item); h2h != nullptr && h2h->isHandToHand())
                {
                    look.sub = withSlot(0x7000);
                }
                break;
            case 1: look.sub = withSlot(0x7000); break;
            case 2: look.ranged = withSlot(0x8000); break;
            case 3:
                // (2026-11-28, Discord "Ranger squadmate sings when throwing ammo") throwing ammo (shuriken, darts, pebbles) with
                // nothing in the ranged slot is drawn there, as charutils does for a player (look.ranged = the ammo's model when
                // the ranged slot is empty). Without it the client had no throwing weapon to animate and fell back to the song pose.
                if (const auto* thrown = dynamic_cast<const CItemWeapon*>(item); look.ranged == 0 && thrown != nullptr && thrown->isThrowing())
                {
                    look.ranged = withSlot(0x8000);
                }
                break;
            case 4: look.head = withSlot(0x1000); break;
            case 5: look.body = withSlot(0x2000); break;
            case 6: look.hands = withSlot(0x3000); break;
            case 7: look.legs = withSlot(0x4000); break;
            case 8: look.feet = withSlot(0x5000); break;
            default: break;
        }
    }

    // (2026-12-02, Discord Tetsu) a piece that covers other slots (a cloak the head, a suit the hands and feet) is drawn there
    // too, as charutils does for a player: the covered slot shows the covering piece's model. Without it a mate in a cloak
    // showed a bare head, and one that also had a hat saved showed the hat.
    for (const auto& entry : equip)
    {
        const auto* item = xi::items::lookup<CItemEquipment>(static_cast<uint16>(entry.second.as<uint32>()));
        if (item == nullptr || item->getModelId() == 0)
        {
            continue;
        }

        const uint16 covers = squad::gear::CoverLookSlots(item->getRemoveSlotLookId(), item->getRemoveSlotId());
        const uint16 model  = item->getModelId();
        if (covers & (1u << 4)) { look.head = static_cast<uint16>(0x1000 + model); }
        if (covers & (1u << 5)) { look.body = static_cast<uint16>(0x2000 + model); }
        if (covers & (1u << 6)) { look.hands = static_cast<uint16>(0x3000 + model); }
        if (covers & (1u << 7)) { look.legs = static_cast<uint16>(0x4000 + model); }
        if (covers & (1u << 8)) { look.feet = static_cast<uint16>(0x5000 + model); }
        look.covered = static_cast<uint16>(look.covered | covers);
    }

    return look;
}

// squad mates spawned with nothing in the main hand (barehanded MNK/PUP: hand-to-hand weapon skills)
std::set<uint32> squadMainEmpty;

// the most hits a weapon can make in one swing (item_weapon.hit; 1 for most weapons)
auto weaponMaxHit(const uint16 itemId) -> uint8
{
    const auto rset = db::preparedStmt("SELECT hit FROM item_weapon WHERE itemId = ? LIMIT 1", itemId);
    FOR_DB_SINGLE_RESULT(rset)
    {
        return static_cast<uint8>(std::clamp<int>(rset->get<int>("hit"), 1, 8));
    }

    return 1;
}

// V1 BEGIN: spawning a squad mate as a Trust: its outfit, its stats, its weapon skills (closed: serious fixes only, see modules/custom/v1_closed.txt)
// Applies a squad mate's outfit stats: item modifiers and the main hand weapon.
// (How the mate looks is set before spawning, see spawnSquadMate.)
void applyEquipment(CTrustEntity* PTrust, const sol::table& equip)
{
    bool any = false;

    for (const auto& entry : equip)
    {
        const int    slot   = entry.first.as<int>();
        const uint16 itemId = static_cast<uint16>(entry.second.as<uint32>());

        const auto* item = xi::items::lookup<CItemEquipment>(itemId);
        if (item == nullptr)
        {
            continue;
        }

        any = true;

        // (squad audit N2) remember what is worn in each slot: player combat code that reads the equipped item (shield
        // blocking, parry, guard) looks it up for a squad mate through this
        if (slot >= 0 && slot < 16)
        {
            PTrust->setSquadEquip(static_cast<uint8>(slot), itemId);
        }

        // Item modifiers (stats). Copy the list because addModifiers takes a non-const pointer.
        auto mods = item->modList;
        PTrust->addModifiers(&mods);

        // Main hand weapon: use the real damage, delay and weapon type
        if (slot == 0)
        {
            const auto* weapon     = dynamic_cast<const CItemWeapon*>(item);
            auto*       mainWeapon = dynamic_cast<CItemWeapon*>(PTrust->m_Weapons[SLOT_MAIN]);
            if (weapon != nullptr && mainWeapon != nullptr)
            {
                mainWeapon->setSkillType(weapon->getSkillType());
                mainWeapon->setDamage(weapon->getDamage());
                // setDelay takes the item's delay (1/60 s) and converts it to ms itself; getDelay() is already
                // in ms, so passing it converted twice: 4000 ms became 65 s, and the mate swung once a fight
                mainWeapon->setDelay(weapon->getBaseDelay());
                mainWeapon->setBaseDelay(weapon->getBaseDelay());
                // the most hits it can make (Mercurial Kris & co.): from the item data. getHitCount() is one random roll
                // of it, so copying that usually made every multi-hit weapon a single-hit one (sparkiie, 2026-11-18)
                mainWeapon->setMaxHit(weaponMaxHit(itemId));
                // (2026-11-19, sparkiie: Kraken Club and Mercurial Kris still single-hit) the attack round only uses a
                // weapon's hit count when the weapon's required level is not above the wielder's, and the trust's stand-in
                // weapon keeps the item default of 255, so the count set above was never read
                mainWeapon->setReqLvl(0);
                mainWeapon->setDmgType(const_cast<CItemWeapon*>(weapon)->getDmgType()); // (getDmgType isn't const)

                if (mainWeapon->getDelay() > 0)
                {
                    mainWeapon->setDPS(static_cast<double>(mainWeapon->getDamage()) / (static_cast<double>(mainWeapon->getDelay()) / 1000.0));
                }
            }
        }

        // (2026-11-18, Egon/ChazDingle) a bow, gun, boomerang or throwing ammo: the mate's own ranged "weapon" only ever
        // had the trust stand-in (no skill), so a camp puller never saw a ranged weapon and ran in to melee.
        if (slot == 2 || slot == 3)
        {
            const auto* weapon = dynamic_cast<const CItemWeapon*>(item);
            auto*       target = dynamic_cast<CItemWeapon*>(PTrust->m_Weapons[slot == 2 ? SLOT_RANGED : SLOT_AMMO]);
            // (2026-11-19, Yache) only real shooting or throwing weapons: a bard's instrument sits in the ranged slot
            // too, and with its skill copied here the bard "shot" with it (see squad.lua, the BRD profile)
            const auto  skillType = weapon != nullptr ? weapon->getSkillType() : xi::SkillType::None;
            const bool  shoots    = skillType == xi::SkillType::Archery || skillType == xi::SkillType::Marksmanship || skillType == xi::SkillType::Throwing;
            if (weapon != nullptr && target != nullptr && shoots)
            {
                target->setSkillType(weapon->getSkillType());
                // (squad audit N1) the player ranged formulas (RATT, RACC) skip a weapon without a damage type
                target->setDmgType(const_cast<CItemWeapon*>(weapon)->getDmgType()); // (getDmgType isn't const)
                if (weapon->getDamage() > 0)
                {
                    target->setDamage(weapon->getDamage());
                }
                if (weapon->getBaseDelay() > 0)
                {
                    target->setDelay(weapon->getBaseDelay());
                    target->setBaseDelay(weapon->getBaseDelay());
                }
            }
        }
    }

    // (2026-11-18) a second weapon in the sub slot: dual wield, as a player with the trait (NIN 10+ and the like:
    // the DUAL_WIELD mod the job traits give). Before this only the main hand ever swung (sparkiie).
    PTrust->m_dualWield = false;
    for (const auto& entry : equip)
    {
        if (entry.first.as<int>() != 1)
        {
            continue;
        }

        const uint16 subId     = static_cast<uint16>(entry.second.as<uint32>());
        const auto*  subItem   = dynamic_cast<const CItemWeapon*>(xi::items::lookup<CItemEquipment>(subId));
        auto*        subWeapon = dynamic_cast<CItemWeapon*>(PTrust->m_Weapons[SLOT_SUB]);
        // (2026-12-01, Discord Syfin) a grip or strap has damage 1 and delay 999 in the item data, but no weapon skill: like a
        // player's (battleutils::GetBaseDelay "isnt a grip"), only a sub item with a weapon skill is a second weapon. Before, a
        // mate with Dual Wield "wielded" the grip: 999 more delay per swing, half TP per hit, the grip hitting as an off-hand.
        if (subItem == nullptr || subWeapon == nullptr || subItem->getDamage() == 0 || subItem->getSkillType() == xi::SkillType::None ||
            PTrust->getMod(xi::Mod::DUAL_WIELD) <= 0)
        {
            continue; // (a shield, a grip, or no Dual Wield)
        }

        subWeapon->setSkillType(subItem->getSkillType());
        subWeapon->setDamage(subItem->getDamage());
        subWeapon->setDelay(subItem->getBaseDelay());
        subWeapon->setBaseDelay(subItem->getBaseDelay());
        subWeapon->setMaxHit(weaponMaxHit(subId));
        subWeapon->setReqLvl(0); // (as for the main hand: else its hit count is ignored)
        subWeapon->setDmgType(const_cast<CItemWeapon*>(subItem)->getDmgType());
        PTrust->m_dualWield = true;
    }

    // (squad audit N1) "+skill" gear counts, as for a player: the skills are worked out again with the outfit's mods
    // (and with the trait mods added after the first pass in trustutils)
    trustutils::BuildSquadSkills(PTrust);

    if (!any)
    {
        return;
    }

    // Item bonuses can change max HP/MP, so refresh and top up. No look update is flagged: a renamed character's later
    // update packets would garble the armor, and the appearance is already part of the spawn packet.
    PTrust->UpdateHealth();
    PTrust->health.hp = PTrust->GetMaxHP();
    PTrust->health.mp = PTrust->GetMaxMP();
    PTrust->updatemask |= UPDATE_HP;
}

#ifdef XI_3DS
// The server and the game share one heap, and running out of it ends the
// server. It ends with about 900 KB still free, in pieces too small to use.
// A mate and what the game draws of it take up to about 1 MB.
constexpr long kCollectBelowKb = 3072;
constexpr long kRefuseBelowKb  = 2048;

auto hasRoomForMate() -> bool
{
    liteprof::note("squad call with " + std::to_string(xi3ds_heap_free_kb()) + " KB free");
    if (xi3ds_heap_free_kb() < kCollectBelowKb)
    {
        ::lua.collect_garbage();
    }

    return xi3ds_heap_free_kb() >= kRefuseBelowKb;
}
#endif

void limitWeaponSkills(CTrustEntity* PTrust, uint16 onlyWs = 0); // below: weapon skills like a player's

// Every weapon skill each squad mate could use when it was called (before a chosen one narrows the list), for the menu
std::map<uint32, std::vector<uint16>> squadWeaponSkills;

auto spawnSquadMate(CLuaBaseEntity* master, const sol::table& spec) -> std::optional<CLuaBaseEntity>
{
    if (master == nullptr || master->GetBaseEntity() == nullptr || master->GetBaseEntity()->objtype != TYPE_PC)
    {
        return std::nullopt;
    }

    auto* PChar = static_cast<CCharEntity*>(master->GetBaseEntity());

#ifdef XI_3DS
    if (!hasRoomForMate())
    {
        ShowWarning("[SQUAD] SpawnSquadMate: %ld KB of memory left, not called", xi3ds_heap_free_kb());
        PChar->pushPacket<GP_SERV_COMMAND_CHAT_STD>(PChar, MESSAGE_SYSTEM_3, "The 3DS is low on memory here. Change zones, then call your squad again.");
        return std::nullopt;
    }
#endif

    const int mJob   = spec.get_or("mjob", 0);
    const int sJob   = spec.get_or("sjob", 0);
    const int mLevel = spec.get_or("mlevel", 0);
    const int sLevel = spec.get_or("slevel", 0);
    const int id     = spec.get_or("id", 0);
    const int race   = spec.get_or("race", 0);
    const int face   = spec.get_or("face", 0);
    const int size   = spec.get_or("size", 0); // body size 1-3 (small / medium / large), 0 = not chosen
    int       templ  = spec.get_or("template", 0);

    if (mJob < 1 || mJob > 22 || mLevel < 1 || mLevel > 99)
    {
        ShowWarning("[SQUAD] SpawnSquadMate: invalid job (%i) or level (%i)", mJob, mLevel);
        return std::nullopt;
    }

    if (templ == 0)
    {
        const auto it = jobTemplates.find(mJob);
        if (it == jobTemplates.end())
        {
            ShowWarning("[SQUAD] SpawnSquadMate: no trust template found for job %i", mJob);
            return std::nullopt;
        }
        templ = static_cast<int>(it->second);
    }

    trustutils::SquadSpec squadSpec{};
    squadSpec.mJob    = static_cast<uint8>(mJob);
    squadSpec.sJob    = static_cast<uint8>(std::clamp(sJob, 0, 22));
    squadSpec.mLevel  = static_cast<uint8>(mLevel);
    squadSpec.sLevel  = static_cast<uint8>(std::clamp(sLevel, 0, 99));
    squadSpec.squadId = static_cast<uint32>(std::max(id, 0));
    squadSpec.race    = static_cast<uint8>((race >= 1 && race <= 8) ? race : 0);

    // (squad option "spells from scrolls") what the squad has learned: squad_unlock rows 60000 + spell id
    if (spec.get_or("scrolls", false))
    {
        squadSpec.spellScrolls = true;
        const auto lrset = db::preparedStmt("SELECT itemid FROM squad_unlock WHERE charid = ? AND itemid >= 60000", PChar->id);
        FOR_DB_MULTIPLE_RESULTS(lrset)
        {
            squadSpec.learnedSpells.push_back(static_cast<uint16>(lrset->get<uint16>("itemid") - 60000));
        }
    }

    // (2026-11-17) a Blue Mage's set: blueSet = the spells the player chose (empty = automatic), bluePrefer = the job
    // rules' spells, tried first by the automatic set (trustutils.cpp works out slots, points and traits)
    for (const char* key : { "blueSet", "bluePrefer" })
    {
        if (const auto list = spec.get<sol::optional<sol::table>>(key))
        {
            auto& out = std::string_view(key) == "blueSet" ? squadSpec.blueSet : squadSpec.bluePrefer;
            for (const auto& kv : *list)
            {
                if (kv.second.is<int>())
                {
                    out.push_back(static_cast<uint16>(kv.second.as<int>()));
                }
            }
        }
    }

    // The appearance is handed to the spawn itself, so the very first message the game receives already shows the right race,
    // face and armor. (Changing it afterwards does not work: a renamed character's update packets garble the armor.)
    const sol::optional<sol::table> equip = spec.get<sol::optional<sol::table>>("equip");
    OutfitLook                      outfit = equip ? outfitLook(*equip) : OutfitLook{};

    // (2026-11-18) lockstyle: the look the player chose for this mate replaces what its gear shows, slot by slot.
    // Only the look: stats still come from `equip` (applyEquipment below).
    if (const auto lockstyle = spec.get<sol::optional<sol::table>>("lockstyle"); lockstyle && !lockstyle->empty())
    {
        const OutfitLook locked = outfitLook(*lockstyle);
        bool             has[9] = {};
        for (const auto& kv : *lockstyle)
        {
            if (kv.first.is<int>())
            {
                if (const int slot = kv.first.as<int>(); slot >= 0 && slot <= 8)
                {
                    has[slot] = true;
                }
            }
        }
        outfit.main   = has[0] ? locked.main : outfit.main;
        outfit.sub    = has[1] ? locked.sub : ((has[0] && locked.sub != 0) ? locked.sub : outfit.sub); // (a locked hand-to-hand look fills both hands)
        outfit.ranged = has[2] ? locked.ranged : outfit.ranged;
        // (2026-12-02) a slot a locked covering piece fills (a cloak's hood) counts as locked too
        const auto lockedLook = [&](const int slot) { return has[slot] || (locked.covered & (1u << slot)) != 0; };
        outfit.head   = lockedLook(4) ? locked.head : outfit.head;
        outfit.body   = lockedLook(5) ? locked.body : outfit.body;
        outfit.hands  = lockedLook(6) ? locked.hands : outfit.hands;
        outfit.legs   = lockedLook(7) ? locked.legs : outfit.legs;
        outfit.feet   = lockedLook(8) ? locked.feet : outfit.feet;
    }
    if (race >= 1 && race <= 8)
    {
        squadSpec.hasLook    = true;
        squadSpec.face       = static_cast<uint8>(std::clamp(face, 0, 15));
        squadSpec.bodySize   = static_cast<uint8>(std::clamp(size, 0, 3));
        squadSpec.lookHead   = outfit.head;
        squadSpec.lookBody   = outfit.body;
        squadSpec.lookHands  = outfit.hands;
        squadSpec.lookLegs   = outfit.legs;
        squadSpec.lookFeet   = outfit.feet;
        squadSpec.lookMain   = outfit.main;
        squadSpec.lookSub    = outfit.sub;
        squadSpec.lookRanged = outfit.ranged;
    }

    // (2026-12-03) a Cipher look (modules/custom/lua/squad_ciphers.lua): the mate is drawn as a story character, one whole
    // model like the Trust it comes from, instead of its own race, face, gear and lockstyle. Only the look: the race
    // tables and the gear's stats are unchanged. The Trusts' models are 3000 and up (sql/mob_pools.sql); any other
    // number is ignored.
    const int cipher = spec.get_or("cipher", 0);
    if (cipher >= 3000 && cipher < 3200)
    {
        squadSpec.cipherModel = static_cast<uint16>(cipher);
    }

    auto* PTrust = trustutils::SpawnTrust(PChar, static_cast<uint32>(templ), &squadSpec);
    if (PTrust == nullptr)
    {
        return std::nullopt;
    }

    // Remember this squad mate, and make sure the SQUAD_ID tag is still on it after spawning
    ShowInfo("[SQUAD] spawned squad mate %s (entity %u, squad id %u): SQUAD_ID reads back as %u",
             PTrust->getName(), static_cast<unsigned>(PTrust->id), static_cast<unsigned>(squadSpec.squadId), static_cast<unsigned>(PTrust->GetLocalVar("SQUAD_ID")));
    squadEntities[PTrust->id] = squadSpec.squadId;
    PTrust->SetLocalVar("SQUAD_ID", squadSpec.squadId);

    if (squadSpec.cipherModel != 0)
    {
        ShowInfo("[SQUAD] %s wears a Cipher look: model %u", PTrust->getName(), static_cast<unsigned>(squadSpec.cipherModel));
    }
    else if (squadSpec.hasLook)
    {
        ShowInfo("[SQUAD] outfit for %s: head %04X body %04X hands %04X legs %04X feet %04X main %04X sub %04X ranged %04X (0000 = nothing shown)",
                 PTrust->getName(), outfit.head, outfit.body, outfit.hands, outfit.legs, outfit.feet, outfit.main, outfit.sub, outfit.ranged);
    }

    {
        bool mainHeld = false;
        if (equip)
        {
            for (const auto& entry : *equip)
            {
                mainHeld = mainHeld || (entry.first.as<int>() == 0 && entry.second.as<uint32>() != 0);
            }
        }
        if (mainHeld) { squadMainEmpty.erase(PTrust->id); } else { squadMainEmpty.insert(PTrust->id); }
        if (!mainHeld && (PTrust->GetMJob() == xi::Job::MNK || PTrust->GetMJob() == xi::Job::PUP))
        {
            if (auto* fists = dynamic_cast<CItemWeapon*>(PTrust->m_Weapons[SLOT_MAIN]))
            {
                fists->setSkillType(xi::SkillType::HandToHand); // barehanded: hand-to-hand skill and weapon skills
                // (2026-11-22, Altair: an unarmed squad Monk swung far too fast) the barehanded delay is a player's
                // (xi::items::unarmedH2H, 480), not the trust template's stand-in delay (240). Martial Arts, the two
                // fists per round and haste are still worked out in CBattleEntity::GetWeaponDelay.
                const uint16 unarmedDelay = xi::items::unarmedH2H()->getBaseDelay();
                fists->setDelay(unarmedDelay);
                fists->setBaseDelay(unarmedDelay);
                if (fists->getDelay() > 0)
                {
                    fists->setDPS(static_cast<double>(fists->getDamage()) / (static_cast<double>(fists->getDelay()) / 1000.0));
                }
            }
        }
    }

    if (equip)
    {
        applyEquipment(PTrust, *equip);
    }

    // "ws" = a weapon skill the player chose for this mate (!squad ws): it then uses only that one, when it can
    limitWeaponSkills(PTrust, static_cast<uint16>(std::clamp(spec.get_or("ws", 0), 0, 0xFFFF)));

    return CLuaBaseEntity(PTrust);
}

// Weapon skills like a player's (squad 1.16): a Trust gets every move on its template's list from level 1, including
// Trust-only moves. A squad mate instead gets exactly the player weapon skills for the weapon in its main hand that its
// job may use, that need no quest (or whose quest its player has done), and that its skill in that weapon has reached (its skills are the max for job and level).
void limitWeaponSkills(CTrustEntity* PTrust, const uint16 onlyWs)
{
    auto* controller = dynamic_cast<CTrustController*>(PTrust->PAI->GetController());
    if (controller == nullptr || controller->m_GambitsContainer == nullptr)
    {
        return;
    }

    const auto* weapon     = dynamic_cast<CItemWeapon*>(PTrust->m_Weapons[SLOT_MAIN]);
    const auto  job        = PTrust->GetMJob();
    auto        weaponType = weapon != nullptr ? static_cast<uint8>(weapon->getSkillType()) : static_cast<uint8>(0);
    // (2026-11-18) a MNK or PUP mate with nothing in the main hand fights barehanded, like a player: hand-to-hand
    // weapon skills. Before this an empty hand meant no weapon skills at all (Rysan).
    if ((job == xi::Job::MNK || job == xi::Job::PUP) && squadMainEmpty.count(PTrust->id) != 0)
    {
        weaponType = static_cast<uint8>(xi::SkillType::HandToHand);
    }

    // (squad audit N1) a ranged weapon's weapon skills too, as for a player (Hot Shot, Sidewinder, Slug Shot...): the
    // bow, gun or throwing weapon applyEquipment put in the ranged (or ammo) slot. Before this a squad Ranger or Corsair
    // only ever had its main hand's weapon skills.
    uint8 rangedType = 0;
    for (const SLOTTYPE slot : { SLOT_RANGED, SLOT_AMMO })
    {
        const auto* shooter = dynamic_cast<CItemWeapon*>(PTrust->m_Weapons[slot]);
        const auto  type    = shooter != nullptr ? shooter->getSkillType() : xi::SkillType::None;
        if (rangedType == 0 && (type == xi::SkillType::Archery || type == xi::SkillType::Marksmanship || type == xi::SkillType::Throwing) &&
            (slot == SLOT_RANGED || type == xi::SkillType::Throwing))
        {
            rangedType = static_cast<uint8>(type);
        }
    }

    // (2026-12-01, Discord Garrett: Mandau without Mercy Stroke) a weapon that brings its own weapon skill (item mod
    // ADDS_WEAPONSKILL: the relics, the mythics, the weapon skill quest weapons ...): the mate gets it as a player does
    // (charutils::BuildingCharWeaponSkills), whatever its job, skill level or quests. A weapon that must first be unlocked
    // with weapon skill points does not give it: a squad mate's copy of an item has no points (a player's new one neither).
    auto grantedBy = [PTrust](const uint8 slot) -> uint16
    {
        const auto* item = dynamic_cast<const CItemWeapon*>(xi::items::lookup<CItemEquipment>(PTrust->squadEquip(slot)));
        if (item == nullptr || item->isUnlockable())
        {
            return 0;
        }

        return static_cast<uint16>(std::max<int16>(item->getModifier(xi::Mod::ADDS_WEAPONSKILL), 0));
    };
    const uint16 mainGranted   = grantedBy(SLOT_MAIN);
    const uint16 rangedGranted = grantedBy(SLOT_RANGED);

    // Exactly the weapon skills a player of this job could use with this weapon right now: no Trust-only moves
    // (Peacebreaker and the like), none for another weapon, none above the skill level, none whose quest the player has not done.
    auto* owner = dynamic_cast<CCharEntity*>(PTrust->PMaster);
    auto& skills = controller->m_GambitsContainer->tp_skills;
    skills.clear();
    std::string kept;
    for (uint16 id = 1; id < MAX_WEAPONSKILL_ID; ++id)
    {
        auto* ws = battleutils::GetWeaponSkill(id);
        if (ws == nullptr)
        {
            continue;
        }

        const bool meleeMatch  = weaponType != 0 && ws->getType() == weaponType;
        const bool rangedMatch = rangedType != 0 && ws->getType() == rangedType;
        if (!meleeMatch && !rangedMatch)
        {
            continue;
        }

        // (2026-12-01) the weapon's own weapon skill (above): kept with no other check, as for a player
        const bool granted = (meleeMatch && id == mainGranted) || (rangedMatch && id == rangedGranted);
        if (!granted && ws->getJob(job) == 0)
        {
            continue;
        }

        // (2026-11-20, sparkiie) weapon skills that need a quest (Asuran Fists, Evisceration, Rampage...): the mate gets
        // the ones its player has unlocked. Ones with no skill level of their own need level 75, as for a player
        // (battleutils::CanUseWeaponskill). Before this they were always left out.
        if (!granted && ws->getUnlockId() != 0)
        {
            if (owner == nullptr || !charutils::hasLearnedWeaponskill(owner, ws->getUnlockId()) ||
                (ws->getSkillLevel() == 0 && PTrust->GetMLevel() < 75))
            {
                continue;
            }
        }

        if (!granted && PTrust->GetSkill(static_cast<xi::SkillType>(ws->getType())) < ws->getSkillLevel())
        {
            continue;
        }

        gambits::TrustSkill_t skill;
        skill.skill_type    = gambits::G_REACTION::WS;
        skill.skill_id      = id;
        skill.primary       = ws->getPrimarySkillchain();
        skill.secondary     = ws->getSecondarySkillchain();
        skill.tertiary      = ws->getTertiarySkillchain();
        skill.valid_targets = battleutils::isValidSelfTargetWeaponskill(id) ? xi::TargetType::Self : xi::TargetType::Enemy;
        skills.push_back(skill);
        kept += (kept.empty() ? "" : ", ") + ws->getName();
    }

    {
        auto& usable = squadWeaponSkills[PTrust->id];
        usable.clear();
        for (const auto& s : skills)
        {
            usable.push_back(s.skill_id);
        }
    }

    // (2026-12-24) a rule that names a weapon skill finds it among all of them, whatever narrows the list below
    controller->m_GambitsContainer->usable_skills = skills;

    // (2026-11-28, Discord: "a Ranger should only use ranged weapon skills") a Ranger with a bow, gun or throwing weapon uses
    // only that weapon's weapon skills, wherever it stands; its dagger or axe ones stay choosable with !squad ws (the list
    // above is kept for that). Only when it has at least one ranged weapon skill now; other jobs are unchanged.
    if (job == xi::Job::RNG && rangedType != 0 && onlyWs == 0)
    {
        const auto isRanged = [rangedType](const gambits::TrustSkill_t& s)
        {
            const auto* ws = battleutils::GetWeaponSkill(s.skill_id);
            return ws != nullptr && ws->getType() == rangedType;
        };

        if (std::any_of(skills.begin(), skills.end(), isRanged))
        {
            std::erase_if(skills, [&isRanged](const gambits::TrustSkill_t& s) { return !isRanged(s); });
            kept += " (Ranger: only the ranged ones are used)";
        }
    }

    // The player chose one weapon skill for this mate: keep only it, if the mate can use it now (else keep them all)
    if (onlyWs != 0)
    {
        const auto chosen = std::find_if(skills.begin(), skills.end(), [onlyWs](const gambits::TrustSkill_t& s)
                                         { return s.skill_id == onlyWs; });
        if (chosen != skills.end())
        {
            const gambits::TrustSkill_t only = *chosen;
            skills.clear();
            skills.push_back(only);
            controller->m_GambitsContainer->usable_skills = skills; // (this setting is for every rule, as before)
            kept = "only " + battleutils::GetWeaponSkill(onlyWs)->getName() + " (chosen)";
        }
        else
        {
            kept += " (the chosen weapon skill is not usable yet: weapon or skill level)";
        }
    }

    ShowInfo("[SQUAD] %s: weapon skills like a player's (skill type %u, ranged %u): %s", PTrust->getName(), static_cast<unsigned>(weaponType), static_cast<unsigned>(rangedType), kept.empty() ? "none yet" : kept.c_str());
}
// V1 END: spawning a squad mate as a Trust: its outfit, its stats, its weapon skills

// (2026-12-09, Discord blitz: Weapon Skill Priority List) SquadPreferWeaponSkills(mate, { id, id, ... }) -> used
// The called squad mate's weapon skills are built again for the weapon it holds now (as a call does), then cut down to the
// listed ones it can use, the MOST preferred LAST: the engine's pick among equal skillchains takes the later one
// (TryRuleWeaponSkill: >=) and its opening pick is the last of the list, so both fall on the highest listed one.
// Returns how many of the listed ones it can use; 0 = none (or an empty list): the mate keeps all its weapon skills.
// The editor's list of usable weapon skills (GetSquadWeaponSkillIds) stays the full one.
auto squadPreferWeaponSkills(CLuaBaseEntity* mate, const sol::table& ids) -> int32
{
    // (2026-12-10, Discord blitz: "Preferred List is not available for player gambits") a character the gambit engine runs
    // (you with !gambits on, a bot): its list is kept on the character as SQUAD_WSP_1..6 (the most preferred first) and
    // SQUAD_WSP_REV is counted up, which makes gambit_char_controller.cpp build its weapon skills again and narrow them
    // (RefreshWeaponSkills). Returns how many of the listed ones it can use with the weapons it holds now.
    if (auto* PChar = mate != nullptr ? dynamic_cast<CCharEntity*>(mate->GetBaseEntity()) : nullptr; PChar != nullptr)
    {
        static constexpr std::array<const char*, 6> kPlaces = { "SQUAD_WSP_1", "SQUAD_WSP_2", "SQUAD_WSP_3", "SQUAD_WSP_4", "SQUAD_WSP_5", "SQUAD_WSP_6" };
        int32       usableCount = 0;
        std::size_t place       = 0;
        for (std::size_t i = 1; i <= ids.size() && place < kPlaces.size(); ++i)
        {
            const int id = ids.get_or(i, 0);
            if (id <= 0 || id > 0xFFFF)
            {
                continue;
            }

            PChar->SetLocalVar(kPlaces[place++], static_cast<uint32>(id));
            if (battleutils::GetWeaponSkill(static_cast<uint16>(id)) != nullptr && charutils::hasWeaponSkill(PChar, static_cast<uint16>(id)) &&
                charutils::canUseWeaponSkill(PChar, static_cast<uint16>(id)))
            {
                ++usableCount;
            }
        }

        for (; place < kPlaces.size(); ++place)
        {
            PChar->SetLocalVar(kPlaces[place], 0);
        }

        PChar->SetLocalVar("SQUAD_WSP_REV", PChar->GetLocalVar("SQUAD_WSP_REV") + 1);
        return usableCount;
    }

    auto* PTrust = mate != nullptr ? dynamic_cast<CTrustEntity*>(mate->GetBaseEntity()) : nullptr;
    if (PTrust == nullptr || PTrust->GetLocalVar("SQUAD_ID") == 0 || PTrust->PAI == nullptr)
    {
        return 0;
    }

    auto* controller = dynamic_cast<CTrustController*>(PTrust->PAI->GetController());
    if (controller == nullptr || controller->m_GambitsContainer == nullptr)
    {
        return 0;
    }

    limitWeaponSkills(PTrust, 0);

    std::vector<uint16> wanted;
    for (std::size_t i = 1; i <= ids.size() && wanted.size() < 16; ++i)
    {
        const int id = ids.get_or(i, 0);
        if (id > 0 && id <= 0xFFFF && std::find(wanted.begin(), wanted.end(), static_cast<uint16>(id)) == wanted.end())
        {
            wanted.push_back(static_cast<uint16>(id));
        }
    }

    // (the editor lists every weapon skill of the weapon it holds; limitWeaponSkills above may have cut a Ranger's list
    //  to its ranged ones, so the listed ones are looked up among everything it can use)
    const auto& usable = squadWeaponSkills[PTrust->id];
    auto&       skills = controller->m_GambitsContainer->tp_skills;
    std::vector<gambits::TrustSkill_t> listed;
    std::string                        kept;
    for (auto it = wanted.rbegin(); it != wanted.rend(); ++it)
    {
        const uint16 id = *it;
        auto*        ws = battleutils::GetWeaponSkill(id);
        if (ws == nullptr || std::find(usable.begin(), usable.end(), id) == usable.end())
        {
            continue;
        }

        gambits::TrustSkill_t skill;
        skill.skill_type    = gambits::G_REACTION::WS;
        skill.skill_id      = id;
        skill.primary       = ws->getPrimarySkillchain();
        skill.secondary     = ws->getSecondarySkillchain();
        skill.tertiary      = ws->getTertiarySkillchain();
        skill.valid_targets = battleutils::isValidSelfTargetWeaponskill(id) ? xi::TargetType::Self : xi::TargetType::Enemy;
        listed.push_back(skill);
        kept = ws->getName() + (kept.empty() ? "" : ", ") + kept;
    }

    if (listed.empty())
    {
        if (!wanted.empty())
        {
            ShowInfo("[SQUAD] %s: none of its %u preferred weapon skills is usable now: it chooses among all", PTrust->getName(), static_cast<unsigned>(wanted.size()));
        }

        return 0;
    }

    skills = listed;
    ShowInfo("[SQUAD] %s: preferred weapon skills, in order: %s", PTrust->getName(), kept.c_str());
    return static_cast<int32>(listed.size());
}

// GetSquadWeaponSkills(mate) -> names of the weapon skills this called mate can use, like "Raging_Axe" (for the menu)
auto getSquadWeaponSkills(CLuaBaseEntity* mate) -> sol::table
{
    auto out = ::lua.create_table();
    if (mate == nullptr || mate->GetBaseEntity() == nullptr)
    {
        return out;
    }

    const auto found = squadWeaponSkills.find(mate->GetBaseEntity()->id);
    if (found == squadWeaponSkills.end())
    {
        return out;
    }

    int index = 1;
    for (const auto id : found->second)
    {
        if (auto* ws = battleutils::GetWeaponSkill(id))
        {
            std::string name = ws->getName();
            std::replace(name.begin(), name.end(), ' ', '_');
            out[index++] = name;
        }
    }

    return out;
}

// (Gambits weapon skill settings) GetSquadWeaponSkillIds(mate) -> { { id = n, name = "Raging_Axe" }, ... }: the complete list
// this called mate can use now, the same list as GetSquadWeaponSkills (taken before a chosen weapon skill narrows the skills
// it uses), with the ids the settings store. Empty for anything that is not a called squad mate.
auto getSquadWeaponSkillIds(CLuaBaseEntity* mate) -> sol::table
{
    auto out = ::lua.create_table();
    if (mate == nullptr || mate->GetBaseEntity() == nullptr)
    {
        return out;
    }

    // (2026-12-08, Discord Jaymz: "player WS's not in gambit ws list") a character the gambit engine runs (you with !gambits
    // on, a bot): the weapon skills it has and can use with the weapons it holds now, the lowest skill first - the same test
    // the engine makes when it picks one for it (gambit_char_controller.cpp RefreshWeaponSkills). Before, only a called squad
    // mate was known here, so the editor's list stayed empty for a character.
    if (auto* PChar = dynamic_cast<CCharEntity*>(mate->GetBaseEntity()); PChar != nullptr)
    {
        std::vector<CWeaponSkill*> usable;
        for (uint16 id = 1; id < MAX_WEAPONSKILL_ID; ++id)
        {
            CWeaponSkill* PWeaponSkill = battleutils::GetWeaponSkill(id);
            if (PWeaponSkill != nullptr && charutils::hasWeaponSkill(PChar, id) && charutils::canUseWeaponSkill(PChar, id))
            {
                usable.push_back(PWeaponSkill);
            }
        }

        std::ranges::stable_sort(usable, [](const CWeaponSkill* a, const CWeaponSkill* b)
                                 {
                                     return a->getSkillLevel() < b->getSkillLevel();
                                 });

        int charIndex = 1;
        for (auto* PWeaponSkill : usable)
        {
            std::string name = PWeaponSkill->getName(); // (getName is not const in weapon_skill.h)
            std::replace(name.begin(), name.end(), ' ', '_');
            auto entry       = ::lua.create_table();
            entry["id"]      = PWeaponSkill->getID();
            entry["name"]    = name;
            out[charIndex++] = entry;
        }

        return out;
    }

    const auto found = squadWeaponSkills.find(mate->GetBaseEntity()->id);
    if (found == squadWeaponSkills.end())
    {
        return out;
    }

    int index = 1;
    for (const auto id : found->second)
    {
        if (auto* ws = battleutils::GetWeaponSkill(id))
        {
            std::string name = ws->getName();
            std::replace(name.begin(), name.end(), ' ', '_');
            auto entry    = ::lua.create_table();
            entry["id"]   = id;
            entry["name"] = name;
            out[index++]  = entry;
        }
    }

    return out;
}

// (Gambits weapon skill settings, live apply) SquadApplyWeaponSkills(mate, wsId) -> usable
// Builds the called squad mate's weapon skills again for the weapon it holds now (as a call does) and narrows them to
// wsId (0 = all it can use). Returns true when wsId is 0 or usable; false when the chosen one is not usable now (then the
// mate keeps all its weapon skills, exactly as at a call) or when this is not a called squad mate (nothing changed).
auto squadApplyWeaponSkills(CLuaBaseEntity* mate, const uint16 wsId) -> bool
{
    auto* PTrust = mate != nullptr ? dynamic_cast<CTrustEntity*>(mate->GetBaseEntity()) : nullptr;
    if (PTrust == nullptr || PTrust->GetLocalVar("SQUAD_ID") == 0 || PTrust->PAI == nullptr)
    {
        return false;
    }

    limitWeaponSkills(PTrust, wsId);
    if (wsId == 0)
    {
        return true;
    }

    const auto& usable = squadWeaponSkills[PTrust->id];
    return std::find(usable.begin(), usable.end(), wsId) != usable.end();
}

auto getSquad(const uint32 charId) -> sol::table
{
    auto squad = ::lua.create_table();

    std::map<uint32, sol::table> jobTables;
    std::map<uint32, sol::table> equipTables;

    const auto rset = db::preparedStmt("SELECT id, slot, name, race, face, nation, mjob, sjob, template "
                                       "FROM squad_mate WHERE charid = ? ORDER BY slot",
                                       charId);

    auto index = 1;
    FOR_DB_MULTIPLE_RESULTS(rset)
    {
        const auto id = rset->get<uint32>("id");

        auto jobs = ::lua.create_table();
        jobTables.insert_or_assign(id, jobs);

        auto equip = ::lua.create_table();
        equipTables.insert_or_assign(id, equip);

        auto entry        = ::lua.create_table();
        entry["id"]       = id;
        entry["slot"]     = rset->get<uint8>("slot");
        entry["name"]     = rset->get<std::string>("name");
        entry["race"]     = rset->get<uint8>("race");
        entry["face"]     = rset->get<uint8>("face");
        entry["nation"]   = rset->get<uint8>("nation");
        entry["mjob"]     = rset->get<uint8>("mjob");
        entry["sjob"]     = rset->get<uint8>("sjob");
        entry["template"] = rset->get<uint16>("template");
        entry["jobs"]     = jobs;
        entry["equip"]    = equip;
        squad[index++]    = entry;
    }

    const auto jrset = db::preparedStmt("SELECT squad_id, job, level, exp FROM squad_job "
                                        "WHERE squad_id IN (SELECT id FROM squad_mate WHERE charid = ?)",
                                        charId);

    FOR_DB_MULTIPLE_RESULTS(jrset)
    {
        const auto it = jobTables.find(jrset->get<uint32>("squad_id"));
        if (it != jobTables.end())
        {
            auto info     = ::lua.create_table();
            info["level"] = jrset->get<uint8>("level");
            info["exp"]   = jrset->get<uint32>("exp");

            const int job = static_cast<int>(jrset->get<uint8>("job"));
            it->second[job] = info;
        }
    }

    const auto erset = db::preparedStmt("SELECT squad_id, job, slot, itemid FROM squad_equip "
                                        "WHERE squad_id IN (SELECT id FROM squad_mate WHERE charid = ?)",
                                        charId);

    FOR_DB_MULTIPLE_RESULTS(erset)
    {
        const auto it = equipTables.find(erset->get<uint32>("squad_id"));
        if (it != equipTables.end())
        {
            const int job = static_cast<int>(erset->get<uint8>("job"));

            const sol::optional<sol::table> existing = it->second[job].get<sol::optional<sol::table>>();
            sol::table                      jobEquip = existing ? *existing : ::lua.create_table();

            jobEquip[static_cast<int>(erset->get<uint8>("slot"))] = erset->get<uint16>("itemid");
            it->second[job]                                       = jobEquip;
        }
    }

    return squad;
}

auto saveSquadMate(const uint32 charId, const uint32 slot, const sol::table& record) -> uint32
{
    const std::string name   = record.get_or<std::string>("name", "Squad");
    const uint32      race   = record.get_or("race", 0);
    const uint32      face   = record.get_or("face", 0);
    const uint32      nation = record.get_or("nation", 0);
    const uint32      mJob   = record.get_or("mjob", 1);
    const uint32      sJob   = record.get_or("sjob", 0);
    const uint32      templ  = record.get_or("template", 0);

    db::preparedStmt("INSERT INTO squad_mate (charid, slot, name, race, face, nation, mjob, sjob, template) "
                     "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) "
                     "ON DUPLICATE KEY UPDATE name = VALUES(name), race = VALUES(race), face = VALUES(face), "
                     "nation = VALUES(nation), mjob = VALUES(mjob), sjob = VALUES(sjob), template = VALUES(template)",
                     charId,
                     slot,
                     name,
                     race,
                     face,
                     nation,
                     mJob,
                     sJob,
                     templ);

    const auto rset = db::preparedStmt("SELECT id FROM squad_mate WHERE charid = ? AND slot = ?", charId, slot);
    FOR_DB_SINGLE_RESULT(rset)
    {
        return rset->get<uint32>("id");
    }

    return 0;
}

void setSquadJob(const uint32 squadId, const uint32 job, const uint32 level, const uint32 exp)
{
    db::preparedStmt("INSERT INTO squad_job (squad_id, job, level, exp) VALUES (?, ?, ?, ?) "
                     "ON DUPLICATE KEY UPDATE level = VALUES(level), exp = VALUES(exp)",
                     squadId,
                     job,
                     level,
                     exp);
}

auto addSquadExp(const uint32 squadId, const uint32 job, const uint32 gain, const uint32 cap) -> sol::table
{
    uint32 level = 1;
    uint32 exp   = 0;

    const auto rset = db::preparedStmt("SELECT level, exp FROM squad_job WHERE squad_id = ? AND job = ?", squadId, job);
    FOR_DB_SINGLE_RESULT(rset)
    {
        level = rset->get<uint8>("level");
        exp   = rset->get<uint32>("exp");
    }

    const uint32 startLevel = level;
    // (2026-12-05, Discord Jaymz "Squad Genkai") the cap may be the master's limit break (below 75): a mate already above
    // it keeps its level, it only stops gaining levels there
    const uint32 maxLevel = std::max<uint32>(std::clamp<uint32>(cap, 1, 99), startLevel);

    exp += gain;
    while (level < maxLevel)
    {
        const uint32 needed = charutils::GetExpNEXTLevel(static_cast<uint8>(level));
        if (needed == 0 || exp < needed)
        {
            break;
        }

        exp -= needed;
        level++;
    }

    if (level >= maxLevel)
    {
        level = maxLevel;
        // (2026-12-05) held at a limit break the exp is kept up to one short of the next level (as a player's), so it levels
        // as soon as the limit is lifted; at 75 and above it stays 0, as before
        const uint32 needed = level < 75 ? charutils::GetExpNEXTLevel(static_cast<uint8>(level)) : 0;
        exp                 = needed > 0 ? std::min<uint32>(exp, needed - 1) : 0;
    }

    setSquadJob(squadId, job, level, exp);

    auto result      = ::lua.create_table();
    result["level"]  = level;
    result["exp"]    = exp;
    result["gained"] = level - startLevel;
    return result;
}

auto getSquadExpNeeded(const uint32 level) -> uint32
{
    return charutils::GetExpNEXTLevel(static_cast<uint8>(std::clamp<uint32>(level, 0, 255)));
}

void setSquadEquip(const uint32 squadId, const uint32 job, const uint32 slot, const uint32 itemId)
{
    if (itemId == 0)
    {
        db::preparedStmt("DELETE FROM squad_equip WHERE squad_id = ? AND job = ? AND slot = ?", squadId, job, slot);
        return;
    }

    db::preparedStmt("INSERT INTO squad_equip (squad_id, job, slot, itemid) VALUES (?, ?, ?, ?) "
                     "ON DUPLICATE KEY UPDATE itemid = VALUES(itemid)",
                     squadId,
                     job,
                     slot,
                     itemId);
}

// Accepts a numeric item id or an item name ("Bronze Harness" and "bronze_harness" both work)
auto findSquadItem(std::string text) -> uint32
{
    if (!text.empty() && std::all_of(text.begin(), text.end(), [](unsigned char c)
                                     { return std::isdigit(c) != 0; }))
    {
        return static_cast<uint32>(std::stoul(text));
    }

    std::transform(text.begin(), text.end(), text.begin(), [](unsigned char c)
                   { return static_cast<char>(c == ' ' ? '_' : std::tolower(c)); });

    const auto rset = db::preparedStmt("SELECT itemId FROM item_equipment WHERE name = ? LIMIT 1", text);
    FOR_DB_SINGLE_RESULT(rset)
    {
        return rset->get<uint32>("itemId");
    }

    // (squad option "spells from scrolls") spell scrolls by name too, e.g. scroll_of_cure_iii
    if (text.rfind("scroll", 0) == 0)
    {
        const auto srset = db::preparedStmt("SELECT itemid FROM item_basic WHERE name = ? LIMIT 1", text);
        FOR_DB_SINGLE_RESULT(srset)
        {
            return srset->get<uint32>("itemid");
        }
    }

    return 0;
}

// (squad option "spells from scrolls") a spell scroll: { spell, name, level = the lowest level any job learns it,
// highest = the highest } or nil. (2026-11-30, mark devlin) A mate learns per job: Fire comes by itself to a Black
// Mage (13) but a Red Mage gets it at 19, so it needs the scroll; only a spell every job learns below 18 is automatic.
// Scrolls are items 4609-5631, item id = 4608 + spell id.
auto squadScrollSpell(const uint32 itemId) -> sol::object
{
    if (itemId < 4609 || itemId > 5631)
    {
        return sol::lua_nil;
    }

    // (2026-12-09, Discord Jaymz "smn elementals unlearnable by squad") the spirit pacts (fire_spirit_pact ... dark_spirit_pact,
    // items 4896-4903 = spells 288-295) are the Summoner's scrolls but have no "scroll" in their name, so a trade was not
    // even recognised. They count too now; squad.lua squadLearnScroll answers for them.
    const CItem* PItem = xi::items::lookup(static_cast<uint16>(itemId));
    if (PItem == nullptr ||
        (PItem->getName().find("scroll") == std::string::npos && PItem->getName().find("spirit_pact") == std::string::npos))
    {
        return sol::lua_nil;
    }

    CSpell* PSpell = spell::GetSpell(static_cast<xi::Spell>(itemId - 4608));
    if (PSpell == nullptr)
    {
        return sol::lua_nil;
    }

    uint8 lowest  = 255;
    uint8 highest = 0;
    for (uint8 job = 1; job < MAX_JOBTYPE; ++job)
    {
        const uint8 at = PSpell->getJob(static_cast<xi::Job>(job));
        if (at > 0 && at < lowest)
        {
            lowest = at;
        }

        if (at > 0 && at != 255 && at > highest)
        {
            highest = at;
        }
    }

    auto t     = ::lua.create_table();
    t["spell"] = itemId - 4608;
    t["name"]  = PSpell->getName();
    t["level"]   = lowest;
    t["highest"] = highest;
    return sol::make_object(::lua, t);
}

// (2026-12-26) which blue spells each monster skill teaches, from data/spells.yaml (blue_magic, learned_from). The
// blue_spell_list table held this until blue magic moved into the spell data. Read once, on the first question, and
// whatever content the server has switched on (as the table was read): a squad Blue Mage does not depend on it.
auto blueSpellsByMobSkill() -> const std::multimap<xi::MobSkill, xi::Spell>&
{
    static const std::multimap<xi::MobSkill, xi::Spell> taught = []
    {
        std::multimap<xi::MobSkill, xi::Spell> pairs;
        for (const auto& entry : xi::data::loadDataset<xi::data::datasets::spells::Dataset>())
        {
            if (!entry.BlueMagic)
            {
                continue;
            }

            for (const auto mobSkill : entry.BlueMagic->LearnedFrom)
            {
                pairs.emplace(mobSkill, entry.Id);
            }
        }

        return pairs;
    }();

    return taught;
}

// (squad option "spells from scrolls") the blue magic a monster can teach (its skill list x the spells' learned_from):
// { { spell, name, level }, ... } with level = the Blue Mage level of the spell
auto squadBlueSpellsOf(CLuaBaseEntity* mob) -> sol::table
{
    auto out = ::lua.create_table();
    auto* PMob = mob ? dynamic_cast<CMobEntity*>(mob->GetBaseEntity()) : nullptr;
    if (PMob == nullptr || PMob->m_MobSkillList == 0)
    {
        return out;
    }

    // (2026-12-17) the skill lists are data/mob_skill_lists.yaml since v0.4.30, no table any more
    // (2026-12-26) the spells in id order, each once, as the table gave them
    const auto&          skills = battleutils::GetMobSkillList(PMob->m_MobSkillList);
    std::set<xi::Spell> spells;
    for (const auto& [mobSkill, spellId] : blueSpellsByMobSkill())
    {
        if (std::ranges::find(skills, mobSkill) != skills.end())
        {
            spells.insert(spellId);
        }
    }

    int index = 1;
    for (const auto spellId : spells)
    {
        CSpell* PSpell = spell::GetSpell(spellId);
        if (PSpell == nullptr)
        {
            continue;
        }

        auto e       = ::lua.create_table();
        e["spell"]   = std::to_underlying(spellId);
        e["name"]    = PSpell->getName();
        e["level"]   = PSpell->getJob(xi::Job::BLU);
        out[index++] = e;
    }

    return out;
}

// (2026-11-17) the blue magic a squad Blue Mage could set, for the Squad window and !squad blu: every blue spell the
// mate is high enough for (and, with "spells from scrolls", has learned when it is 18+), with its level and set
// points, and whether it is set now (the mate's SQUAD_BLU_* local vars, from trustutils.cpp)
// (2026-12-12, Discord blitz) a mate that is out as a character: the blue magic it has learned and is high enough for, what it has
// set itself, and its slots and points as fields of the list
auto squadKnownBlue(CLuaBaseEntity* mate, bool scrolls) -> sol::table
{
    auto out = ::lua.create_table();
    if (auto* PChar = mate ? dynamic_cast<CCharEntity*>(mate->GetBaseEntity()) : nullptr)
    {
        if (PChar->GetMJob() != xi::Job::BLU && PChar->GetSJob() != xi::Job::BLU)
        {
            return out;
        }

        const uint8 level = PChar->GetMJob() == xi::Job::BLU ? PChar->GetMLevel() : PChar->GetSLevel();
        int         index = 1;
        for (uint16 id = 0x200; id < 0x300; ++id)
        {
            auto* PBlue = dynamic_cast<CBlueSpell*>(spell::GetSpell(static_cast<xi::Spell>(id)));
            if (PBlue == nullptr || PBlue->getJob(xi::Job::BLU) == 0 || PBlue->getJob(xi::Job::BLU) > level || !charutils::hasSpell(PChar, id))
            {
                continue;
            }

            auto e       = ::lua.create_table();
            e["spell"]   = id;
            e["name"]    = PBlue->getName();
            e["level"]   = PBlue->getJob(xi::Job::BLU);
            e["points"]  = PBlue->getSetPoints();
            e["set"]     = blueutils::IsSpellSet(PChar, PBlue);
            out[index++] = e;
        }

        out["slots"]  = blueutils::GetTotalSlots(PChar);
        out["points"] = blueutils::GetTotalBlueMagicPoints(PChar);
        return out;
    }

    auto* PTrust = mate ? dynamic_cast<CTrustEntity*>(mate->GetBaseEntity()) : nullptr;
    if (PTrust == nullptr || (PTrust->GetMJob() != xi::Job::BLU && PTrust->GetSJob() != xi::Job::BLU))
    {
        return out;
    }

    const uint8 bluLevel = PTrust->GetMJob() == xi::Job::BLU ? PTrust->GetMLevel() : PTrust->GetSLevel();
    std::set<uint16> learned;
    if (scrolls)
    {
        if (auto* PMaster = dynamic_cast<CCharEntity*>(PTrust->PMaster))
        {
            const auto rset = db::preparedStmt("SELECT itemid FROM squad_unlock WHERE charid = ? AND itemid >= 60000", PMaster->id);
            FOR_DB_MULTIPLE_RESULTS(rset)
            {
                learned.insert(static_cast<uint16>(rset->get<uint16>("itemid") - 60000));
            }
        }
    }

    std::set<uint16> isSet;
    const uint32     count = PTrust->GetLocalVar("SQUAD_BLU_COUNT");
    for (uint32 i = 1; i <= count && i <= 20; ++i)
    {
        isSet.insert(static_cast<uint16>(PTrust->GetLocalVar(fmt::format("SQUAD_BLU_{}", i))));
    }

    int index = 1;
    for (uint16 id = 0x200; id < 0x300; ++id)
    {
        auto* PBlue = dynamic_cast<CBlueSpell*>(spell::GetSpell(static_cast<xi::Spell>(id)));
        if (PBlue == nullptr)
        {
            continue;
        }

        const uint8 level = PBlue->getJob(xi::Job::BLU);
        if (level == 0 || level > bluLevel || (scrolls && level >= 18 && !learned.contains(id)))
        {
            continue;
        }

        auto e       = ::lua.create_table();
        e["spell"]   = id;
        e["name"]    = PBlue->getName();
        e["level"]   = level;
        e["points"]  = PBlue->getSetPoints();
        e["set"]     = isSet.contains(id);
        out[index++] = e;
    }

    return out;
}

// (2026-12-12, Discord thecursedcometh: "V2 squad not using lockstyle") SquadBodyLook(bot, { [slot] = itemId } or nil): a squad
// mate out as a character shows these pieces over what it wears, as the spec's `lockstyle` does for a Trust mate (slots 0-2 and
// 4-8, the same overlay). Only the look: its gear and stats stay. nil or an empty table: it shows what it wears. Called every few
// seconds (bots_party.lua P.setLook): other players are told only when the look really changed. Returns true when it did.
auto squadBodyLook(CLuaBaseEntity* member, const sol::object& looks) -> bool
{
    auto* PChar = member != nullptr ? dynamic_cast<CCharEntity*>(member->GetBaseEntity()) : nullptr;
    if (PChar == nullptr || !hardcoreutils::isBotPlayer(PChar))
    {
        return false;
    }

    // A confirmed card look can differ from char_look after the first call. Keep the
    // overlay on this bot only. An invited or released bot passes nil and clears it.
    const auto model = PChar->GetLocalVar("SQUAD_CARD_MODEL");
    const bool card  = model >= 0x0100 && model <= 0x080F && (model & 0xFF) <= 15 && model != PChar->look.modelid;
    if (!looks.is<sol::table>() || (looks.as<sol::table>().empty() && !card))
    {
        if (!PChar->getStyleLocked())
        {
            return false;
        }

        PChar->setStyleLocked(false);
        PChar->updatemask |= UPDATE_LOOK;
        return true;
    }

    const auto       chosen = looks.as<sol::table>();
    const OutfitLook locked = outfitLook(chosen);
    const auto       has    = [&](const int slot)
    {
        return chosen[slot].valid();
    };
    const auto covered = [&](const int slot)
    {
        return has(slot) || (locked.covered & (1u << slot)) != 0;
    };
    // (a player's look holds the bare model: char_update.cpp adds the slot. Hand-to-hand fills both hands, as charutils does.)
    const auto bare = [](const uint16 value, const uint16 slotBase) -> uint16
    {
        return value != 0 ? static_cast<uint16>(value - slotBase) : static_cast<uint16>(0);
    };

    look_t want = PChar->look;
    if (card)
    {
        want.modelid = static_cast<uint16>(model);
    }

    want.main   = has(0) ? bare(locked.main, 0x6000) : want.main;
    if (has(1))
    {
        want.sub = bare(locked.sub, 0x7000);
    }
    else if (has(0) && locked.sub != 0)
    {
        want.sub = static_cast<uint16>(bare(locked.sub, 0x7000) + 0x1000);
    }
    want.ranged = has(2) ? bare(locked.ranged, 0x8000) : want.ranged;
    want.head   = covered(4) ? bare(locked.head, 0x1000) : want.head;
    want.body   = covered(5) ? bare(locked.body, 0x2000) : want.body;
    want.hands  = covered(6) ? bare(locked.hands, 0x3000) : want.hands;
    want.legs   = covered(7) ? bare(locked.legs, 0x4000) : want.legs;
    want.feet   = covered(8) ? bare(locked.feet, 0x5000) : want.feet;

    const look_t& now  = PChar->mainlook;
    const bool    same = PChar->getStyleLocked() && now.modelid == want.modelid && now.head == want.head && now.body == want.body &&
                      now.hands == want.hands && now.legs == want.legs && now.feet == want.feet && now.main == want.main &&
                      now.sub == want.sub && now.ranged == want.ranged;
    if (same)
    {
        return false;
    }

    PChar->mainlook = want;
    PChar->setStyleLocked(true);
    PChar->updatemask |= UPDATE_LOOK;
    return true;
}

// The avatar's accuracy belongs to the pet. Keep it separate from the wearer's stats.
void includeAvatarAccuracy(sol::table& info, const uint32 itemId)
{
    if (itemId == 0 || itemId > 0xFFFF)
    {
        return;
    }

    const auto* item = xi::items::lookup<CItemEquipment>(static_cast<uint16>(itemId));
    if (item == nullptr)
    {
        return;
    }

    int32 accuracy = 0;
    for (const auto& modifier : item->petModList)
    {
        const auto type = modifier.getPetModType();
        if ((type == PetModType::Avatar || type == PetModType::All) && modifier.getModID() == xi::Mod::ACC)
        {
            accuracy += modifier.getModAmount();
        }
    }

    if (accuracy != 0)
    {
        info["avatarAccuracy"] = accuracy;
    }
}

auto getSquadItemInfo(const uint32 itemId) -> sol::table
{
    auto info     = ::lua.create_table();
    info["valid"] = false;

    info["skill"]  = 0; // weapon skill (item_weapon: 1 hand-to-hand, 4 great sword, ... 25 archery, 26 marksmanship, 27 throwing)
    info["shield"] = 0; // shield size (0 = not a shield)

    // (2026-11-27, R1PFake: auto-equip put a hat on a mate in a robe that covers the head) rslot: the slots this piece
    // takes away (a robe's head, Track Pants' feet), as a slot mask like slot
    const auto rset = db::preparedStmt("SELECT name, level, jobs, slot, rslot, shieldSize FROM item_equipment WHERE itemId = ?", itemId);
    FOR_DB_SINGLE_RESULT(rset)
    {
        info["valid"]  = true;
        info["name"]   = rset->get<std::string>("name");
        info["level"]  = rset->get<uint8>("level");
        info["jobs"]   = rset->get<uint32>("jobs");
        info["slot"]   = rset->get<uint32>("slot");
        info["rslot"]  = rset->get<uint32>("rslot");
        info["shield"] = rset->get<uint8>("shieldSize");
    }

    // (for the squad's auto-equip: two-handed weapons, grips and shields, ammo that fits the ranged weapon;
    //  2026-11-22, lilibun: damage and delay too, so a weapon can be rated for a job)
    info["dmg"]      = 0;
    info["delay"]    = 0;
    info["subskill"] = 0; // (2026-12-03, squad bags step 4) a jug's subskill is the pet it calls (beastmaster.lua getValidJugPetID)
    const auto rsetW = db::preparedStmt("SELECT skill, subskill, dmg, delay FROM item_weapon WHERE itemId = ?", itemId);
    FOR_DB_SINGLE_RESULT(rsetW)
    {
        info["skill"]    = rsetW->get<uint8>("skill");
        info["subskill"] = rsetW->get<uint8>("subskill");
        info["dmg"]      = rsetW->get<uint32>("dmg");
        info["delay"]    = rsetW->get<int32>("delay");
    }

    // (2026-11-22, lilibun: "a Warrior equips a Silver Hairpin") what the piece adds: mods[modId] = value, for
    // SQUAD_GEAR_SCORE.rate (modules/custom/late/squad_gear_score.lua). Lua's auto-equip keeps what it read.
    auto       mods  = ::lua.create_table();
    const auto rsetM = db::preparedStmt("SELECT modId, value FROM item_mods WHERE itemId = ?", itemId);
    FOR_DB_MULTIPLE_RESULTS(rsetM)
    {
        mods[rsetM->get<uint16>("modId")] = rsetM->get<int16>("value");
    }

    info["mods"] = mods;
    includeAvatarAccuracy(info, itemId);

    return info;
}

// (2026-11-21, Tasou/Yache: "Squad gets all gear" showed only the given gear in the gear picker) every piece of gear a
// job can wear in one equipment slot up to a level, best first: { { id, level, name } ... } (at most `limit`)
auto getSquadGearChoices(const uint32 equipSlot, const uint32 job, const uint32 level, const uint32 limit) -> sol::table
{
    auto list = ::lua.create_table();
    if (equipSlot > 15 || job < 1 || job > 22)
    {
        return list;
    }

    const uint32 count = std::clamp<uint32>(limit, 1, 200);
    const auto   rset  = db::preparedStmt("SELECT itemId, level, name FROM item_equipment "
                                          "WHERE (slot & ?) <> 0 AND (jobs & ?) <> 0 AND level <= ? AND ilevel = 0 "
                                          "ORDER BY level DESC, name ASC LIMIT 200",
                                          1u << equipSlot, 1u << (job - 1), level);
    int index = 1;
    FOR_DB_MULTIPLE_RESULTS(rset)
    {
        if (index > static_cast<int>(count))
        {
            break;
        }

        auto e     = ::lua.create_table();
        e["id"]    = rset->get<uint32>("itemId");
        e["level"] = rset->get<uint8>("level");
        e["name"]  = rset->get<std::string>("name");
        list[index++] = e;
    }

    return list;
}

// (2026-11-22, the user: with "Squad gets all gear" on, auto-equip did nothing: it only looked at gear that was given)
// Everything a job can wear up to a level, with what getSquadItemInfo tells about each piece, in three queries instead
// of three per piece: pool[itemId] = { valid, name, level, jobs, slot, shield, skill, dmg, delay, mods = { [modId] = value } }.
// squad.lua (squadGearPool) asks once per job and keeps the answer while the server runs.
auto getSquadGearPool(const uint32 job, const uint32 level) -> sol::table
{
    auto pool = ::lua.create_table();
    if (job < 1 || job > 22)
    {
        return pool;
    }

    const uint32                 jobBit = 1u << (job - 1);
    std::map<uint32, sol::table> pieces;

    const auto rset = db::preparedStmt("SELECT itemId, name, level, jobs, slot, rslot, shieldSize FROM item_equipment "
                                       "WHERE (jobs & ?) <> 0 AND level <= ? AND ilevel = 0",
                                       jobBit, level);
    FOR_DB_MULTIPLE_RESULTS(rset)
    {
        const auto itemId = rset->get<uint32>("itemId");
        auto       info   = ::lua.create_table();
        info["valid"]     = true;
        info["name"]      = rset->get<std::string>("name");
        info["level"]     = rset->get<uint8>("level");
        info["jobs"]      = rset->get<uint32>("jobs");
        info["slot"]      = rset->get<uint32>("slot");
        info["rslot"]     = rset->get<uint32>("rslot"); // (2026-11-27) the slots it takes away
        info["shield"]    = rset->get<uint8>("shieldSize");
        info["skill"]     = 0;
        info["dmg"]       = 0;
        info["delay"]     = 0;
        info["mods"]      = ::lua.create_table();
        includeAvatarAccuracy(info, itemId);
        pieces.emplace(itemId, info);
        pool[itemId] = info;
    }

    const auto rsetW = db::preparedStmt("SELECT w.itemId, w.skill, w.dmg, w.delay FROM item_weapon w "
                                        "JOIN item_equipment e ON e.itemId = w.itemId "
                                        "WHERE (e.jobs & ?) <> 0 AND e.level <= ? AND e.ilevel = 0",
                                        jobBit, level);
    FOR_DB_MULTIPLE_RESULTS(rsetW)
    {
        if (const auto it = pieces.find(rsetW->get<uint32>("itemId")); it != pieces.end())
        {
            it->second["skill"] = rsetW->get<uint8>("skill");
            it->second["dmg"]   = rsetW->get<uint32>("dmg");
            it->second["delay"] = rsetW->get<int32>("delay");
        }
    }

    const auto rsetM = db::preparedStmt("SELECT m.itemId, m.modId, m.value FROM item_mods m "
                                        "JOIN item_equipment e ON e.itemId = m.itemId "
                                        "WHERE (e.jobs & ?) <> 0 AND e.level <= ? AND e.ilevel = 0",
                                        jobBit, level);
    FOR_DB_MULTIPLE_RESULTS(rsetM)
    {
        if (const auto it = pieces.find(rsetM->get<uint32>("itemId")); it != pieces.end())
        {
            sol::table mods                   = it->second["mods"];
            mods[rsetM->get<uint16>("modId")] = rsetM->get<int16>("value");
        }
    }

    return pool;
}

// Basic level 1 gear a job can wear: main hand, head, body, hands, legs and feet.
// For each slot we take the lowest-numbered plain (no script, no item level) level 1 item that the job can equip.
auto buildStarterGear(const uint32 job) -> sol::table
{
    auto gear = ::lua.create_table();

    if (job < 1 || job > 22)
    {
        return gear;
    }

    for (const uint32 slot : { 0u, 4u, 5u, 6u, 7u, 8u })
    {
        const auto rset = db::preparedStmt("SELECT itemId FROM item_equipment "
                                           "WHERE level = 1 AND ilevel = 0 AND scriptType = 0 "
                                           "AND ((jobs >> ?) & 1) = 1 AND (slot & ?) <> 0 "
                                           "ORDER BY itemId LIMIT 1",
                                           job - 1,
                                           1u << slot);
        FOR_DB_SINGLE_RESULT(rset)
        {
            gear[static_cast<int>(slot)] = rset->get<uint16>("itemId");
        }
    }

    return gear;
}

// V1 BEGIN: a squad Trust's pet, dismissal, look, weapon skill set and level sync (closed: serious fixes only, see modules/custom/v1_closed.txt)
// ---- Pets: a squad mate's wyvern or avatar (the game's pet code is used as it is) ----

auto toSquadMate(CLuaBaseEntity* mate) -> CTrustEntity*
{
    if (mate == nullptr || mate->GetBaseEntity() == nullptr)
    {
        return nullptr;
    }

    return dynamic_cast<CTrustEntity*>(mate->GetBaseEntity());
}

bool squadSpawnPet(CLuaBaseEntity* mate, const int petId)
{
    auto* PTrust = toSquadMate(mate);
    if (PTrust == nullptr || PTrust->PPet != nullptr || petId < 0 || petId > 255)
    {
        return false;
    }

    // (2026-12-26) pet ids are xi::PetId now, and the pets are data/pets.yaml: an id it does not have is refused here
    const auto id = static_cast<xi::PetId>(petId);
    if (petutils::GetPetInfo(id) == nullptr)
    {
        return false;
    }

    petutils::SpawnPet(PTrust, id, false);
    return PTrust->PPet != nullptr;
}

// One squad mate leaves (the Squad window's per-mate Dismiss, !squad dismiss <slot>): the same as releasing a Trust
// by talking to it, without the 2 s wait. The others stay out.
bool squadDismissMate(CLuaBaseEntity* mate)
{
    auto* PTrust = toSquadMate(mate);
    if (PTrust == nullptr || PTrust->released())
    {
        return false;
    }

    auto* PChar = dynamic_cast<CCharEntity*>(PTrust->PMaster);
    if (PChar == nullptr)
    {
        return false;
    }

    PTrust->setReleased(true);
    PTrust->animation = xi::Animation::Death; // (the Trust's own leaving effect)
    PTrust->updatemask |= UPDATE_HP;
    PChar->RemoveTrust(PTrust);
    return true;
}

// (2026-11-23, Jker_s81, Rysan, Meli, krazy: the first mate out after zoning or a warp showed no armor, or the template's
// outfit) the look goes out once, in the spawn packet; a client still loading the area drops it and draws the mate from
// the later partial updates. squad.lua calls this a few seconds after a mate comes out: the look is sent again (the
// renamed look layout in entity_update.cpp keeps it whole), so a lost spawn look is redrawn. Harmless when it was fine.
bool squadRefreshLook(CLuaBaseEntity* mate)
{
    auto* PTrust = toSquadMate(mate);
    if (PTrust == nullptr || PTrust->released() || PTrust->look.size != MODEL_EQUIPPED)
    {
        return false;
    }

    // (2026-11-24, Ricc: mates standing at a camp vanished a few seconds after they were called) for a renamed entity with an equipped
    // look, the update that carries the look is always sent as position + claim + general + look (CEntityUpdatePacket::updateWith
    // sets its flags to 0x57), but the packet only fills the parts its own mask asks for. With the look alone, a mate that stood
    // still (nothing else pending) went out with a position of 0, 0, 0 and no HP, and the client put it there. Ask for those parts
    // too, so what the flags announce is in the packet: the same parts the spawn packet carries.
    PTrust->updatemask |= UPDATE_COMBAT | UPDATE_LOOK;
    return true;
}

// (F12, 2026-11-25) SquadSetWsSet(mate, { [slot] = itemId, ... }): the mate's weapon skill gear set (armor slots 4-15
// only; anything else is ignored). squad_wsset.lua has already checked it (unlocks, job, level, slot, Rare, the
// outfit); the map server checks level and job again each time the set goes on (Level Sync). An empty table clears it.
// Returns the number of pieces kept (-1: not a squad mate). A set that is on right now is taken off first, so a change
// never leaks modifiers.
auto squadSetWsSet(CLuaBaseEntity* mate, const sol::table& set) -> int32
{
    auto* PTrust = toSquadMate(mate);
    if (PTrust == nullptr)
    {
        return -1;
    }

    PTrust->RestoreSquadWsSet();

    squad::wsset::Gear gear{};
    int32              kept = 0;
    for (const auto& kv : set)
    {
        if (!kv.first.is<int>() || !kv.second.is<int>())
        {
            continue;
        }

        const int slot   = kv.first.as<int>();
        const int itemId = kv.second.as<int>();
        if (squad::wsset::IsSetSlot(slot) && itemId > 0 && itemId <= 0xFFFF &&
            xi::items::lookup<CItemEquipment>(static_cast<uint16>(itemId)) != nullptr)
        {
            gear[slot] = static_cast<uint16>(itemId);
            ++kept;
        }
    }

    PTrust->setSquadWsSet(gear);
    return kept;
}

// (F12) SquadWsSetInfo(mate) -> { active = bool, [slot] = itemId ... }: what the map server holds for the mate
auto squadWsSetInfo(CLuaBaseEntity* mate) -> sol::table
{
    auto  out    = ::lua.create_table();
    auto* PTrust = toSquadMate(mate);
    if (PTrust == nullptr)
    {
        return out;
    }

    out["active"]   = PTrust->squadWsSetActive();
    const auto& set = PTrust->squadWsSet();
    for (int slot = squad::wsset::FirstSlot; slot <= squad::wsset::LastSlot; ++slot)
    {
        if (set[slot] != 0)
        {
            out[slot] = set[slot];
        }
    }

    return out;
}

// !squad sync <name> | off: the party menu's Level Sync, by name (a player, a bot or a squad mate in your party).
// The same call the menu's packet makes, so the same rules apply (you lead the party, the target is 10+ and here).
// Returns: 1 done (the server's own messages tell the result), 0 no party, -1 not the leader.
int squadLevelSync(CLuaBaseEntity* player, const std::string& name)
{
    auto* PChar = player ? dynamic_cast<CCharEntity*>(player->GetBaseEntity()) : nullptr;
    if (PChar == nullptr || PChar->PParty == nullptr)
    {
        return 0;
    }

    if (PChar->PParty->GetLeader() != PChar)
    {
        return -1;
    }

    if (name.empty())
    {
        PChar->PParty->SetSyncTarget("", MsgStd::LevelSyncRemoveLeftParty);
    }
    else
    {
        PChar->PParty->AssignPartyRole(name, GP_CLI_COMMAND_GROUP_CHANGE2_CHANGEKIND::SetLevelSync);
    }

    return 1;
}

// a squad mate levelled up: a party synced to it follows its new level
void squadSyncLevelled(CLuaBaseEntity* player, const std::string& name, const int level)
{
    auto* PChar = player ? dynamic_cast<CCharEntity*>(player->GetBaseEntity()) : nullptr;
    if (PChar != nullptr && PChar->PParty != nullptr)
    {
        PChar->PParty->SquadMateLevelled(name, static_cast<uint8>(std::clamp(level, 0, 99)));
    }
}

bool squadHasPet(CLuaBaseEntity* mate)
{
    const auto* PTrust = toSquadMate(mate);
    return PTrust != nullptr && PTrust->PPet != nullptr && !PTrust->PPet->isDead();
}

void squadPetAttack(CLuaBaseEntity* mate, CLuaBaseEntity* target)
{
    auto* PTrust = toSquadMate(mate);
    if (PTrust == nullptr || PTrust->PPet == nullptr || PTrust->PPet->isDead() || target == nullptr)
    {
        return;
    }

    auto* PTarget = dynamic_cast<CBattleEntity*>(target->GetBaseEntity());
    if (PTarget == nullptr || PTarget->isDead() || PTrust->PPet->PAI->IsEngaged())
    {
        return;
    }

    petutils::AttackTarget(PTrust, PTarget);
}
// V1 END: a squad Trust's pet, dismissal, look, weapon skill set and level sync

// ---- Spells ----

bool isLearnableGroup(const xi::SpellGroup group)
{
    return group != xi::SpellGroup::Trust && group != xi::SpellGroup::Blue && group != xi::SpellGroup::Summoning && group != xi::SpellGroup::Geomancy;
}

// Names of the spells a job learns when going from oldLevel to newLevel
auto squadNewSpells(const int job, const int oldLevel, const int newLevel) -> sol::table
{
    auto names = ::lua.create_table();
    if (job < 1 || job > 22)
    {
        return names;
    }

    int count = 1;
    for (uint16 id = 1; id < MAX_SPELL_ID; ++id)
    {
        CSpell* PSpell = spell::GetSpell(static_cast<xi::Spell>(id));
        if (PSpell == nullptr || !isLearnableGroup(PSpell->getSpellGroup()))
        {
            continue;
        }

        // (2026-11-18) the level-up line only names spells a player could learn: no Trust-only ones without a scroll
        // (Diaga II), like the known-spell list itself (trustutils)
        if (PSpell->getSpellGroup() != xi::SpellGroup::Blue && xi::items::lookup(static_cast<uint16>(0x1200 + id)) == nullptr)
        {
            continue;
        }

        const int needed = PSpell->getJob(static_cast<xi::Job>(job));
        if (needed > oldLevel && needed <= newLevel)
        {
            names[count++] = PSpell->getName();
        }
    }

    return names;
}

enum class SpellCastResult
{
    Cast,
    Unknown,
    NotReady,
    NoTarget,
    Busy,
    Far,      // (B9, 2026-11-27) a valid target out of the spell's reach, and no walking in now (a fight, a camp, too far)
    Approach, // (B9) out of reach: the mate walks in and casts; the outcome comes on its local vars (squad_cast_approach.h)
    StepIn,   // (B11) an area spell waits for its caster to step in; the outcome comes the same way
    Refused,  // (2026-11-28) the mate is free to act, yet the cast was refused: the target does not take it (a Raise
              // already waiting on it, ...). Before, this was answered "busy" and asked again for 12 s.
};

auto spellResultName(const SpellCastResult result) -> const char*
{
    switch (result)
    {
        case SpellCastResult::Cast: return "cast";
        case SpellCastResult::Unknown: return "unknown";
        case SpellCastResult::NotReady: return "notready";
        case SpellCastResult::NoTarget: return "notarget";
        case SpellCastResult::Far: return "far";
        case SpellCastResult::Approach: return "approach";
        case SpellCastResult::StepIn: return "stepin";
        case SpellCastResult::Refused: return "refused";
        default: return "busy";
    }
}

// V1 BEGIN: a squad Trust casting a spell asked for in party chat (closed: serious fixes only, see modules/custom/v1_closed.txt)
// Asks one squad mate to cast a spell: beneficial spells go on the player (or on the party member named in the chat,
// e.g. "Kasumi cure Momo"), attack and debuff spells on their enemy
auto trySquadCast(CCharEntity* PChar, CTrustEntity* PTrust, const xi::Spell spellId, CBattleEntity* PNamed = nullptr) -> SpellCastResult
{
    CSpell* PSpell = spell::GetSpell(spellId);
    if (PSpell == nullptr || !spell::CanUseSpell(PTrust, PSpell))
    {
        return SpellCastResult::Unknown;
    }

    CBattleEntity* PTarget = nullptr;
    if (PSpell->canTargetEnemy())
    {
        PTarget = PChar->GetBattleTarget();
        if (PTarget == nullptr)
        {
            PTarget = PTrust->GetBattleTarget();
        }

        // (2026-11-21, sparkiie: "/p sleepga ii" did nothing before a fight) nobody engaged yet: the monster you have
        // targeted (the one the game's own <t> means), if it is a monster in this area
        if (PTarget == nullptr && PChar->m_TargID != 0)
        {
            auto* PSeen = dynamic_cast<CBattleEntity*>(PChar->GetEntity(PChar->m_TargID, TYPE_MOB));
            if (PSeen != nullptr && PSeen->objtype == TYPE_MOB && !PSeen->isDead())
            {
                PTarget = PSeen;
            }
        }
    }
    else if (PNamed != nullptr)
    {
        // someone else than the caster needs a spell that may go on party members (not a self-only spell like Utsusemi)
        const bool partySpell = (PSpell->getValidTarget() & (xi::TargetType::PlayerParty | xi::TargetType::PlayerAlliance | xi::TargetType::PlayerDead)) != xi::TargetType::None; // (Raise: dead only)
        if (PNamed != PTrust && !partySpell)
        {
            return SpellCastResult::NoTarget;
        }

        PTarget = PNamed;
    }
    else
    {
        PTarget = PChar;
    }

    // (2026-11-21, Tasou in co-op: "/p raise tasou" did nothing) a Raise goes on someone who is knocked out; every other
    // spell needs a target that is still standing
    const bool forTheDead = (PSpell->getValidTarget() & xi::TargetType::PlayerDead) != xi::TargetType::None;
    if (PTarget == nullptr || PTarget->isDead() != forTheDead || PTarget->getZone() != PTrust->getZone())
    {
        return SpellCastResult::NoTarget;
    }

    if (!PTrust->SpellContainer->GetAvailable(spellId).has_value())
    {
        return SpellCastResult::NotReady; // not enough MP, or the spell is still recasting
    }

    // (2026-11-28, Discord "Telling a Squad member to raise is not working") a fallen character with a Raise or Tractor already
    // offered takes no other (raise.lua): said so, not "busy" for 12 s. SQUAD_REFUSED_WHY 1 = a Raise is already waiting.
    if (forTheDead)
    {
        if (const auto* PDeadChar = dynamic_cast<const CCharEntity*>(PTarget); PDeadChar != nullptr && (PDeadChar->m_hasRaise != 0 || PDeadChar->m_hasTractor != 0))
        {
            PTrust->SetLocalVar("SQUAD_REFUSED_WHY", 1);
            return SpellCastResult::Refused;
        }
    }

    auto* controller = dynamic_cast<CTrustController*>(PTrust->PAI->GetController());
    if (controller == nullptr)
    {
        return SpellCastResult::Busy;
    }

    // (B9, 2026-11-27) a single-target spell on someone else, out of its reach: before, the cast was refused at its start and
    // the answer was "busy" for 12 s. Out of a fight the mate walks in (bounded, squad_cast_approach.h); otherwise "far",
    // with the distance and the reach (tenths of a yalm) on the mate for the answer.
    if (PTarget != PTrust && !PSpell->canTargetEnemy() && PSpell->getAOE() != xi::SpellAoe::Radial)
    {
        namespace ca      = squad::castapproach;
        const float dist  = distance(PTrust->loc.p, PTarget->loc.p);
        const float reach = ca::Reach(PSpell->getRange(), PTarget->modelHitboxSize, PTrust->modelHitboxSize);
        if (dist > reach)
        {
            const bool fighting  = PTrust->PAI->IsEngaged() || PChar->PAI->IsEngaged();
            const bool holdsCamp = PTrust->GetLocalVar("SQUAD_CAMP") != 0;
            const auto start     = ca::Decide(dist, reach, fighting, holdsCamp);
            if (start == ca::Start::Approach && !controller->IsApproaching() && !PTrust->PAI->IsCurrentState<CMagicState>() &&
                controller->StartApproach(PTarget->entityId(), spellId))
            {
                return SpellCastResult::Approach;
            }

            if (start == ca::Start::Approach)
            {
                return SpellCastResult::Busy; // (another walk-in or a cast under way: asked again in a second)
            }

            PTrust->SetLocalVar("SQUAD_FAR_DIST", static_cast<uint32>(dist * 10.0f));
            PTrust->SetLocalVar("SQUAD_FAR_REACH", static_cast<uint32>(reach * 10.0f));
            return SpellCastResult::Far;
        }
    }

    if (controller->Cast(PTarget->entityId(), spellId))
    {
        return SpellCastResult::Cast;
    }

    // (2026-11-22) an area spell that waits for its caster to step within reach of you is on its way: not "busy".
    // (B11) told apart from a cast that started, so the answer can wait for the outcome
    if (controller->IsSteppingIn())
    {
        controller->DeferResult(spellId, static_cast<uint8>(squad::castapproach::State::Waiting), 0);
        return SpellCastResult::StepIn;
    }

    // (2026-11-28) "busy" only when something does hold the mate: an action under way (or asleep, stunned ...), or another mate
    // casting (the buff and cure gate of CTrustController::Cast). Free to act and still refused: the target does not take the
    // spell (SQUAD_REFUSED_WHY 0 = no reason known), answered once instead of "busy" for 12 s.
    const auto* PState  = PTrust->PAI->GetCurrentState();
    const bool  occupied = PState != nullptr && !PTrust->PAI->IsCurrentState<CAttackState>();
    bool        mateCasting = false;
    // clang-format off
    PChar->ForPartyWithTrusts([&](const CBattleEntity* PMember)
    {
        mateCasting = mateCasting || (PMember != PTrust && PMember->objtype == TYPE_TRUST && PMember->PAI->IsCurrentState<CMagicState>());
    });
    // clang-format on
    if (!occupied && !mateCasting)
    {
        // (2026-11-28, Rysan: "Liro raise Tyraravenlocke" on a fallen squad mate, "busy" every time) which of the cast's own
        // checks refuses it, asked the same way CMagicState::init does, said by the mate and written to the server log:
        // SQUAD_REFUSED_WHY 2 = not a valid target for the spell, 3 = out of the spell's reach, 4 = the spell's script refuses
        // it (its message id in SQUAD_REFUSED_MSG), 0 = none of these (the state change itself was refused)
        uint32 why = 0;
        int32  scriptMsg = 0;
        if (PTrust->PAI->TargetFind->getValidTarget(PTarget, PSpell->getValidTarget()) == nullptr)
        {
            why = 2;
        }
        else if (distance(PTrust->loc.p, PTarget->loc.p) > PSpell->getRange() + PTarget->modelHitboxSize + PTrust->modelHitboxSize)
        {
            why = 3;
        }
        else if (scriptMsg = luautils::OnMagicCastingCheck(PTrust, PTarget, PSpell); scriptMsg != 0)
        {
            why = 4;
        }

        PTrust->SetLocalVar("SQUAD_REFUSED_WHY", why);
        PTrust->SetLocalVar("SQUAD_REFUSED_MSG", static_cast<uint32>(scriptMsg));
        ShowInfo("[SQUAD] %s: %s on %s refused (why %u: 2 target, 3 reach, 4 script msg %d, 0 state; target dead %d, behaviour %u, %.1f yalms)",
                 PTrust->getName().c_str(), PSpell->getName().c_str(), PTarget->getName().c_str(), why, scriptMsg, PTarget->isDead() ? 1 : 0,
                 dynamic_cast<const CMobEntity*>(PTarget) != nullptr ? static_cast<unsigned>(static_cast<const CMobEntity*>(PTarget)->m_Behavior) : 0u,
                 distance(PTrust->loc.p, PTarget->loc.p));
        return SpellCastResult::Refused;
    }

    return SpellCastResult::Busy;
}
// V1 END: a squad Trust casting a spell asked for in party chat

// Party chat is also handed to Lua (xi.squad.onPartyChat), where it goes to the squad-chat sidecar and comes back
// as in-character lines in party chat. The message itself is never blocked or changed.
void forwardPartyChat(CCharEntity* PChar, CBasicPacket& packet)
{
    if (PChar == nullptr)
    {
        return;
    }

    const auto* chat = packet.as<GP_CLI_COMMAND_CHAT_STD>();
    if (chat->Kind != static_cast<uint8_t>(GP_CLI_COMMAND_CHAT_STD_KIND::Party))
    {
        return;
    }

    const std::size_t total = static_cast<std::size_t>(chat->header.size) * 4;
    if (total <= 6)
    {
        return;
    }

    const std::size_t length = std::min<std::size_t>(total - 6, sizeof(chat->Str));
    std::string       text(reinterpret_cast<const char*>(chat->Str), length);
    text = text.substr(0, text.find('\0'));

    // Commands stay out of the AI chat, except /p !note, which the sidecar turns into a journal entry.
    const bool noteCommand = text == "!note" || text.rfind("!note ", 0) == 0;
    if (text.empty() || text[0] == '/' || (text[0] == '!' && !noteCommand))
    {
        return;
    }

    // Auto-translate phrases arrive as raw bytes (FD 02 02 xx xx FD); decode them the same way the spell commands do.
    if (text.find('\xFD') != std::string::npos)
    {
        text = autotranslate::replaceBytes(text);
    }

    const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
    if (!xiTable)
    {
        return;
    }

    const sol::optional<sol::table> squadTable = (*xiTable)["squad"].get<sol::optional<sol::table>>();
    if (!squadTable)
    {
        return;
    }

    sol::protected_function handler = (*squadTable)["onPartyChat"];
    if (!handler.valid())
    {
        return;
    }

    const auto outcome = handler(CLuaBaseEntity(PChar), text);
    if (!outcome.valid())
    {
        const sol::error err = outcome;
        ShowError("[SQUAD] party chat handler failed: %s", err.what());
    }
}

// ---- Job abilities ----

auto findAbilityByName(const std::string& name) -> CAbility*
{
    // (Phoenix 2026-12) abilities come from data/abilities.yaml: no MAX_ABILITY_ID, and the names use "_" where the
    // old table had "-" (double-up is now double_up), so both spellings are found
    std::string alt = name;
    std::ranges::replace(alt, '-', '_');
    for (uint16 id = 0; id < 1024; ++id)
    {
        CAbility* PAbility = ability::GetAbility(static_cast<xi::JobAbility>(id));
        if (PAbility != nullptr && !PAbility->isPetAbility() && (PAbility->getName() == name || PAbility->getName() == alt))
        {
            return PAbility;
        }
    }

    return nullptr;
}

// (Gambits v2 U13) How many upgrades a player has in a merit, whatever job they have on now: the count the server's own
// check uses (charutils::CheckAbilityAddtype), not CMeritPoints::GetMeritValue (that one is 0 unless the merit's job is
// the current main job at 75+). 0 for no player, no merit data or an unknown merit id (GetMerit returns nullptr then).
auto ownerMeritCount(CCharEntity* PChar, const uint16 meritId) -> uint8
{
    if (PChar == nullptr || PChar->PMeritPoints == nullptr || meritId == 0)
    {
        return 0;
    }

    const Merit_t* PMerit = PChar->PMeritPoints->GetMerit(static_cast<xi::Merit>(meritId));
    return PMerit != nullptr ? PMerit->count : 0;
}

// Lua: SquadOwnerMerit(player, meritId) -> upgrades (squad_ability_rules.lua: merit abilities of the player's squad mates)
// (int32, not uint8: sol2 must hand Lua a number, never a one-character string)
auto squadOwnerMerit(CLuaBaseEntity* player, const uint16 meritId) -> int32
{
    auto* PChar = player != nullptr ? dynamic_cast<CCharEntity*>(player->GetBaseEntity()) : nullptr;
    return static_cast<int32>(ownerMeritCount(PChar, meritId));
}

// V1 BEGIN: a squad Trust using a job ability asked for in party chat (closed: serious fixes only, see modules/custom/v1_closed.txt)
// Asks one squad mate to use a job ability: self abilities on themselves, enemy abilities on your enemy, the rest on you
auto trySquadAbility(CCharEntity* PChar, CTrustEntity* PTrust, CAbility* PAbility) -> SpellCastResult
{
    if (PAbility == nullptr || !ability::CanLearnAbility(PTrust, std::to_underlying(PAbility->getID())))
    {
        return SpellCastResult::Unknown;
    }

    // Thin C++ step 2: the player rules (main job and level, sub job, never a pet or two hour ability as the sub job, the owner's merits)
    // are SQ_LOGIC.mayUse in sq_logic.lua, checked in Lua before this function is reached (SquadTryAbility and SquadUseAbility there).

    const uint16   valid   = static_cast<uint16>(PAbility->getValidTarget());
    CBattleEntity* PTarget = nullptr;
    if (valid & static_cast<uint16>(xi::TargetType::Enemy))
    {
        PTarget = PChar->GetBattleTarget();
        if (PTarget == nullptr)
        {
            PTarget = PTrust->GetBattleTarget();
        }
    }
    else if (valid & static_cast<uint16>(xi::TargetType::Self))
    {
        PTarget = PTrust;
    }
    else
    {
        PTarget = PChar;
    }

    if (PTarget == nullptr || PTarget->isDead())
    {
        return SpellCastResult::NoTarget;
    }

    // (squad audit N5) the ability's own recast and the player's shared recast group / charges
    if (PTrust->IsAbilityOnRecast(PAbility))
    {
        return SpellCastResult::NotReady;
    }

    auto* controller = dynamic_cast<CTrustController*>(PTrust->PAI->GetController());
    if (controller == nullptr)
    {
        return SpellCastResult::Busy;
    }

    return controller->Ability(PTarget->entityId(), std::to_underlying(PAbility->getID())) ? SpellCastResult::Cast : SpellCastResult::Busy;
}
// V1 END: a squad Trust using a job ability asked for in party chat

// Lua: SquadUseAbility(player, mate, abilityId) -> result name (used to try again while the mate is busy)
auto squadUseAbility(CLuaBaseEntity* player, CLuaBaseEntity* mate, const uint16 abilityId) -> std::string
{
    auto* PChar  = player != nullptr ? dynamic_cast<CCharEntity*>(player->GetBaseEntity()) : nullptr;
    auto* PTrust = toSquadMate(mate);
    if (PChar == nullptr || PTrust == nullptr || PTrust->isDead())
    {
        return "busy";
    }

    return spellResultName(trySquadAbility(PChar, PTrust, ability::GetAbility(static_cast<xi::JobAbility>(abilityId))));
}

// (2026-11-23, Frost: "a way to know which spells they can even cast") the spells and job abilities a called mate can use
// right now, for the profile window's Spells and abilities list: { spells = { {name, mp}, ... }, abilities = { {name, level}, ... } }.
// Spells: what its spell lists hold (they follow its jobs, levels and, with the scroll rule on, the scrolls it was given).
// Abilities: its main and support jobs' abilities it has the level for (squad.lua then applies SQ_LOGIC.mayUse).
auto squadKnownActions(CLuaBaseEntity* mate) -> sol::table
{
    auto out       = ::lua.create_table();
    auto spells    = ::lua.create_table();
    auto abilities = ::lua.create_table();
    out["spells"]    = spells;
    out["abilities"] = abilities;

    auto* PTrust = toSquadMate(mate);
    if (PTrust == nullptr)
    {
        return out;
    }

    if (PTrust->SpellContainer != nullptr)
    {
        std::set<uint16> seen;
        int              n    = 0;
        auto*            cont = PTrust->SpellContainer;
        for (const auto* list : { &cont->m_healList, &cont->m_naList, &cont->m_raiseList, &cont->m_buffList, &cont->m_debuffList,
                                  &cont->m_damageList, &cont->m_gaList, &cont->m_severeList })
        {
            for (const auto spellId : *list)
            {
                auto* PSpell = spell::GetSpell(spellId);
                if (PSpell == nullptr || !seen.insert(static_cast<uint16>(spellId)).second)
                {
                    continue;
                }

                auto row  = ::lua.create_table();
                row["id"]   = static_cast<uint16>(spellId);
                row["name"] = PSpell->getName();
                row["mp"]   = PSpell->getMPCost();
                spells[++n] = row;
            }
        }
    }

    std::set<uint16> seenAbility;
    int              n = 0;
    for (const auto job : { PTrust->GetMJob(), PTrust->GetSJob() })
    {
        if (job == xi::Job::NONE)
        {
            continue;
        }

        for (auto* PAbility : ability::GetAbilities(job))
        {
            // (the player rules - main job only, two hour, pets, merits - are SQ_LOGIC.mayUse in sq_logic.lua: squad.lua filters this list)
            if (PAbility == nullptr || !seenAbility.insert(std::to_underlying(PAbility->getID())).second || !ability::CanLearnAbility(PTrust, std::to_underlying(PAbility->getID())))
            {
                continue;
            }

            auto row     = ::lua.create_table();
            row["id"]    = PAbility->getID();
            row["name"]  = PAbility->getName();
            row["level"] = PAbility->getLevel();
            abilities[++n] = row;
        }
    }

    return out;
}

// (2026-12-05, servermenu 1.58 "Opener spell") the spells a squad mate can open a camp pull with: what trust_controller.cpp
// campPullSpell accepts as a chosen spell (in its debuff, damage or -ga list, and it can go on a monster). { { id, name }, ... }
auto squadPullSpellChoices(CLuaBaseEntity* mate) -> sol::table
{
    auto  out    = ::lua.create_table();
    auto* PTrust = toSquadMate(mate);
    if (PTrust == nullptr || PTrust->SpellContainer == nullptr)
    {
        return out;
    }

    std::set<uint16> seen;
    int              n    = 0;
    auto*            cont = PTrust->SpellContainer;
    for (const auto* list : { &cont->m_debuffList, &cont->m_damageList, &cont->m_gaList })
    {
        for (const auto spellId : *list)
        {
            auto* PSpell = spell::GetSpell(spellId);
            if (PSpell == nullptr || !PSpell->canTargetEnemy() || !seen.insert(static_cast<uint16>(spellId)).second)
            {
                continue;
            }

            auto row    = ::lua.create_table();
            row["id"]   = static_cast<uint16>(spellId);
            row["name"] = PSpell->getName();
            out[++n]    = row;
        }
    }

    return out;
}

// ---- Thin C++ step 1: the engine calls squad_logic.lua needs (stable signatures, no decisions) ----

// Lua: SquadSpellIdByName(name) -> spell id | nil (the server's spell name table)
auto squadSpellIdByName(const std::string& name) -> std::optional<uint16>
{
    // (Phoenix 2026-12: spell::lookupIdByName is gone) the spell list, searched by name
    for (uint16 i = 0; i < MAX_SPELL_ID; ++i)
    {
        if (CSpell* PSpell = spell::GetSpell(static_cast<xi::Spell>(i)); PSpell != nullptr && PSpell->getName() == name)
        {
            return i;
        }
    }
    return std::nullopt;
}

// Lua: SquadAbilityIdByName(name) -> job ability id | nil (never a pet ability)
auto squadAbilityIdByName(const std::string& name) -> std::optional<uint16>
{
    CAbility* PAbility = findAbilityByName(name);
    return PAbility != nullptr ? std::optional<uint16>(std::to_underlying(PAbility->getID())) : std::nullopt;
}

// Lua: SquadAbilityName(abilityId) -> the ability's name | nil
auto squadAbilityName(const uint16 abilityId) -> std::optional<std::string>
{
    CAbility* PAbility = ability::GetAbility(static_cast<xi::JobAbility>(abilityId));
    return PAbility != nullptr ? std::optional<std::string>(PAbility->getName()) : std::nullopt;
}

// Lua: SquadTwoHourAbilityId(mate) -> the two-hour ability of the mate's main job | nil
auto squadTwoHourAbilityId(CLuaBaseEntity* mate) -> std::optional<uint16>
{
    auto* PTrust = toSquadMate(mate);
    if (PTrust == nullptr)
    {
        return std::nullopt;
    }

    CAbility* PAbility = ability::GetTwoHourAbility(PTrust->GetMJob());
    return PAbility != nullptr ? std::optional<uint16>(std::to_underlying(PAbility->getID())) : std::nullopt;
}

// Lua: SquadCastSpell(player, mate, spellId, target | nil) -> result name (cast, unknown, notready, notarget, busy)
// The check and the cast of a spell typed in party chat: beneficial spells go on the player (or on `target`), attack and
// debuff spells on the enemy.
auto squadCastSpell(CLuaBaseEntity* player, CLuaBaseEntity* mate, const uint16 spellId, CLuaBaseEntity* target) -> std::string
{
    auto* PChar  = player != nullptr ? dynamic_cast<CCharEntity*>(player->GetBaseEntity()) : nullptr;
    auto* PTrust = toSquadMate(mate);
    if (PChar == nullptr || PTrust == nullptr || PTrust->isDead())
    {
        return "busy";
    }

    auto* PNamed = target != nullptr ? dynamic_cast<CBattleEntity*>(target->GetBaseEntity()) : nullptr;
    return spellResultName(trySquadCast(PChar, PTrust, static_cast<xi::Spell>(spellId), PNamed));
}

// Lua: SquadSpellKind(spellId) -> "enemy" | "dead" | "party" | "self" | "" (unknown spell)
// What a spell can be cast on, read from the server's spell table with the same flags trySquadCast uses: an attack or debuff spell goes on an
// enemy, a Raise on a fallen party member, a buff or heal on a party member, and anything else (Warp, Utsusemi, Reraise) only on its caster.
// (2026-11-24) A spell cast on the caster that reaches the party around it (Protectra, Shellra, the Bar-ra spells, a Teleport, a song) is
// "party" too: the rule is in map/ai/helpers/squad_spell_kind.h.
static_assert(squad::spellkind::TargetSelf == static_cast<uint16_t>(xi::TargetType::Self) &&
              squad::spellkind::TargetParty == static_cast<uint16_t>(xi::TargetType::PlayerParty) &&
              squad::spellkind::TargetAlliance == static_cast<uint16_t>(xi::TargetType::PlayerAlliance) &&
              squad::spellkind::TargetDead == static_cast<uint16_t>(xi::TargetType::PlayerDead));
static_assert(squad::spellkind::AoeRadial == static_cast<uint8_t>(xi::SpellAoe::Radial) && squad::spellkind::AoePianissimo == static_cast<uint8_t>(xi::SpellAoe::Pianissimo));

auto squadSpellKind(const uint16 spellId) -> std::string
{
    CSpell* PSpell = spell::GetSpell(static_cast<xi::Spell>(spellId));
    if (PSpell == nullptr)
    {
        return "";
    }

    const squad::spellkind::Facts facts{
        .canTargetEnemy = PSpell->canTargetEnemy(),
        .validTargets   = static_cast<uint16_t>(PSpell->getValidTarget()),
        .aoe            = static_cast<uint8_t>(PSpell->getAOE()),
        .radius         = PSpell->getRadius(),
        .song           = PSpell->getSpellGroup() == xi::SpellGroup::Song,
    };

    return squad::spellkind::Name(squad::spellkind::Classify(facts));
}

// Lua: SquadSpellOnCaster(spellId) -> true when the spell can only be cast on its caster: its valid target is the caster alone
// (Protectra, Shellra, Blink, Stoneskin, Reraise, Warp), or it is a song (sung on the singer; Pianissimo aside).
// (2026-11-28) bots_party.lua aims such a spell at the bot itself instead of the party member its rule names.
auto squadSpellOnCaster(const uint16 spellId) -> bool
{
    const CSpell* PSpell = spell::GetSpell(static_cast<xi::Spell>(spellId));
    if (PSpell == nullptr || PSpell->canTargetEnemy())
    {
        return false;
    }

    return PSpell->getSpellGroup() == xi::SpellGroup::Song || PSpell->getValidTarget() == xi::TargetType::Self;
}

// Lua: SquadPathLength(player, x1, y1, z1, x2, y2, z2) -> yalms walked along the navmesh from the first point to the second;
// -1 when there is no path at all, -2 when it could not be told (no navmesh in the zone, or a partial path of a long walk).
// (2026-11-28, Discord "Squad Members pulling from below ground", Beadeaux) the camp's pull pick skips a monster with no
// walkable way to it, or one whose way is far longer than the straight line (a room under the floor).
auto squadPathLength(CLuaBaseEntity* player, const float x1, const float y1, const float z1, const float x2, const float y2, const float z2) -> float
{
    auto* PEntity = player != nullptr ? player->GetBaseEntity() : nullptr;
    auto* PZone   = PEntity != nullptr ? PEntity->loc.zone : nullptr;
    auto* PMesh   = PZone != nullptr ? PZone->navMesh() : nullptr;
    if (PMesh == nullptr)
    {
        return -2.0f;
    }

    const position_t from{ x1, y1, z1, 0, 0 };
    const position_t to{ x2, y2, z2, 0, 0 };
    const pathfind::NavPathBuilder builder{ *PMesh };
    const auto                     built = builder.findPath(from, to, 0.5f, AvoidLinks{ false });
    if (!built.has_value())
    {
        return -1.0f;
    }

    if (built->isPartial)
    {
        return -2.0f;
    }

    float      length = 0.0f;
    position_t last   = from;
    for (const auto& point : built->points)
    {
        length += distance(last, point.position);
        last = point.position;
    }

    return length;
}

// Lua: SquadPathPoints(player, x1, y1, z1, x2, y2, z2) -> the way walked along the navmesh from the first point to the second, as a
// list of { x, y, z } about three yalms apart, both ends included; nil when there is no whole way or it cannot be told.
// (2026-12-26, Discord Dragus, Crawlers' Nest) the camp's pull pick looks for links along the real way home, round the bends.
auto squadPathPoints(CLuaBaseEntity* player, const float x1, const float y1, const float z1, const float x2, const float y2, const float z2) -> sol::object
{
    constexpr float  Step      = 3.0f;
    constexpr size_t MaxPoints = 200;

    auto* PEntity = player != nullptr ? player->GetBaseEntity() : nullptr;
    auto* PZone   = PEntity != nullptr ? PEntity->loc.zone : nullptr;
    auto* PMesh   = PZone != nullptr ? PZone->navMesh() : nullptr;
    if (PMesh == nullptr)
    {
        return sol::lua_nil;
    }

    const position_t from{ x1, y1, z1, 0, 0 };
    const position_t to{ x2, y2, z2, 0, 0 };
    const pathfind::NavPathBuilder builder{ *PMesh };
    const auto                     built = builder.findPath(from, to, 0.5f, AvoidLinks{ false });
    if (!built.has_value() || built->isPartial)
    {
        return sol::lua_nil;
    }

    std::vector<position_t> points{ from };
    for (const auto& point : built->points)
    {
        const position_t last  = points.back();
        const float      leg   = distance(last, point.position);
        const int        parts = std::max(1, static_cast<int>(std::ceil(leg / Step)));
        for (int i = 1; i <= parts && points.size() < MaxPoints; ++i)
        {
            const float t = static_cast<float>(i) / static_cast<float>(parts);
            points.push_back(position_t{ last.x + (point.position.x - last.x) * t, last.y + (point.position.y - last.y) * t,
                                         last.z + (point.position.z - last.z) * t, 0, 0 });
        }
    }

    if (points.size() >= MaxPoints)
    {
        return sol::lua_nil;
    }

    auto list = ::lua.create_table();
    for (size_t i = 0; i < points.size(); ++i)
    {
        auto one = ::lua.create_table();
        one["x"] = points[i].x;
        one["y"] = points[i].y;
        one["z"] = points[i].z;

        list[i + 1] = one;
    }

    return list;
}

// Lua: SquadPartyFoes(player, x, y, z, radius) -> count, name of the nearest ("" when none), its targid (0 when none)
// (B1, 2026-11-25) the monsters fighting the player's party within `radius` of the point: a link or a monster's pet still on the
// party at camp keeps the next pull back (squad.lua campTick). The rule is CTrustController::PartyFoes / squad_threat.h.
auto squadPartyFoes(CLuaBaseEntity* player, const float x, const float y, const float z, const float radius) -> std::tuple<int32, std::string, int32>
{
    auto* PChar = player != nullptr ? dynamic_cast<CCharEntity*>(player->GetBaseEntity()) : nullptr;
    if (PChar == nullptr)
    {
        return { 0, "", 0 };
    }

    position_t anchor = PChar->loc.p;
    anchor.x          = x;
    anchor.y          = y;
    anchor.z          = z;
    const auto foes   = CTrustController::PartyFoes(PChar, anchor, radius > 0.0f ? radius : CTrustController::CampFightReach);
    if (foes.empty())
    {
        return { 0, "", 0 };
    }

    return { static_cast<int32>(foes.size()), std::string(foes.front()->getName()), static_cast<int32>(foes.front()->targid) };
}

// Lua: SquadRaiseComing(member) -> is somebody of its party or alliance (a player too) casting a Raise on this fallen member now?
// (2026-12-17, bots.lua xi.bots.raiseNear: it does not go to its Home Point then)
auto squadRaiseComing(CLuaBaseEntity* member) -> bool
{
    auto* PFallen = member != nullptr ? dynamic_cast<CCharEntity*>(member->GetBaseEntity()) : nullptr;
    if (PFallen == nullptr)
    {
        return false;
    }

    bool coming = false;
    PFallen->ForAlliance([&](CBattleEntity* PMember)
                         {
                             if (coming || PMember == nullptr || PMember == PFallen || PMember->PAI == nullptr || !PMember->PAI->IsCurrentState<CMagicState>())
                             {
                                 return;
                             }

                             auto* PState = static_cast<CMagicState*>(PMember->PAI->GetCurrentState());
                             auto* PSpell = PState->GetSpell();
                             coming       = PSpell != nullptr && (PSpell->getValidTarget() & xi::TargetType::PlayerDead) != xi::TargetType::None &&
                                      PState->target().resolve() == PFallen;
                         });
    return coming;
}

// Lua: SquadFoesOn(mate) -> how many monsters fighting the party within 30 yalms of the mate have the mate as their target
// (F18, 2026-11-27: a mate only rests in a fight with nothing on it)
auto squadFoesOn(CLuaBaseEntity* mate) -> int32
{
    auto* PTrust = toSquadMate(mate);
    auto* PChar  = PTrust != nullptr ? dynamic_cast<CCharEntity*>(PTrust->PMaster) : nullptr;
    if (PChar == nullptr)
    {
        return 0;
    }

    int32 count = 0;
    for (auto* PFoe : CTrustController::PartyFoes(PChar, PTrust->loc.p, 30.0f))
    {
        if (PFoe != nullptr && !PFoe->isDead() && PFoe->GetBattleTarget() == PTrust)
        {
            ++count;
        }
    }

    return count;
}

// Lua: SquadRequestAdds(mate, spellId) -> { ids of the adds a request of yours may go on, nearest first } (2026-12-26, Discord blitz:
// "sleepga add"): the choice of the Gambits target Enemy add (AddsForRequest). spellId 0: an ability or a weapon skill
auto squadRequestAdds(CLuaBaseEntity* mate, const uint32 spellId) -> sol::table
{
    constexpr float RequestReach = 50.0f; // (custom/v2/requests.lua Q.REACH: it walks there)

    auto  out        = ::lua.create_table();
    auto* PEntity    = mate != nullptr ? mate->GetBaseEntity() : nullptr;
    auto* PContainer = PEntity != nullptr ? gambits::ContainerOf(PEntity) : nullptr;
    if (PContainer == nullptr)
    {
        return out;
    }

    CSpell* PSpell = spellId > 0 && spellId < MAX_SPELL_ID ? spell::GetSpell(static_cast<xi::Spell>(spellId)) : nullptr;
    for (const auto* PAdd : PContainer->AddsForRequest(PSpell, RequestReach))
    {
        out.add(PAdd->id);
    }

    return out;
}

// Lua: SquadTryAbility(player, mate, abilityId) -> result name (cast, unknown, notready, notarget, busy)
auto squadTryAbility(CLuaBaseEntity* player, CLuaBaseEntity* mate, const uint16 abilityId) -> std::string
{
    auto* PChar  = player != nullptr ? dynamic_cast<CCharEntity*>(player->GetBaseEntity()) : nullptr;
    auto* PTrust = toSquadMate(mate);
    if (PChar == nullptr || PTrust == nullptr || PTrust->isDead())
    {
        return "busy";
    }

    return spellResultName(trySquadAbility(PChar, PTrust, ability::GetAbility(static_cast<xi::JobAbility>(abilityId))));
}

// Typing a spell or job ability in party chat (optionally "all" or a squad mate's name first) makes squad mates use it.
// The chat message itself is never blocked. Thin layer: the packet is decoded here, everything else (clean-up, who is
// asked, spell or ability, the order, the failure ranking, the reply lines) is xi.squad.onChatCommand in squad_logic.lua.
void handleSpellChat(CCharEntity* PChar, CBasicPacket& packet)
{
    if (PChar->PTrusts.empty())
    {
        return;
    }

    const auto* chat = packet.as<GP_CLI_COMMAND_CHAT_STD>();
    if (chat->Kind != static_cast<uint8_t>(GP_CLI_COMMAND_CHAT_STD_KIND::Party))
    {
        return;
    }

    const std::size_t total = static_cast<std::size_t>(chat->header.size) * 4;
    if (total <= 6)
    {
        return;
    }

    const std::size_t length = std::min<std::size_t>(total - 6, sizeof(chat->Str));
    std::string       text(reinterpret_cast<const char*>(chat->Str), length);
    text = text.substr(0, text.find('\0'));

    if (text.empty() || text[0] == '!' || text[0] == '/')
    {
        return;
    }

    // Auto-translate phrases arrive as raw bytes (FD 02 02 xx xx FD). The game's own decoder turns them into plain English text,
    // so {Cure IV} works exactly like typing Cure IV.
    const bool hadAutoTranslate = text.find('\xFD') != std::string::npos;
    if (hadAutoTranslate)
    {
        text = autotranslate::replaceBytes(text);
    }

    const sol::optional<sol::table> xiTable    = ::lua["xi"].get<sol::optional<sol::table>>();
    const sol::optional<sol::table> squadTable = xiTable ? (*xiTable)["squad"].get<sol::optional<sol::table>>() : sol::nullopt;
    if (!squadTable)
    {
        return;
    }

    sol::protected_function handler = (*squadTable)["onChatCommand"];
    if (!handler.valid())
    {
        return;
    }

    const auto outcome = handler(CLuaBaseEntity(PChar), text, hadAutoTranslate);
    if (!outcome.valid())
    {
        const sol::error err = outcome;
        ShowError("[SQUAD] chat command handler failed: %s", err.what());
    }
}

void unlockSquadItem(const uint32 charId, const uint32 itemId)
{
    db::preparedStmt("INSERT IGNORE INTO squad_unlock (charid, itemid) VALUES (?, ?)", charId, itemId);
}

auto getSquadUnlocks(const uint32 charId) -> sol::table
{
    auto result = ::lua.create_table();

    const auto rset = db::preparedStmt("SELECT itemid FROM squad_unlock WHERE charid = ?", charId);
    FOR_DB_MULTIPLE_RESULTS(rset)
    {
        result[static_cast<int>(rset->get<uint16>("itemid"))] = true;
    }

    return result;
}

void deleteSquadMate(const uint32 charId, const uint32 slot)
{
    db::preparedStmt("DELETE FROM squad_equip WHERE squad_id IN (SELECT id FROM squad_mate WHERE charid = ? AND slot = ?)", charId, slot);
    db::preparedStmt("DELETE FROM squad_job WHERE squad_id IN (SELECT id FROM squad_mate WHERE charid = ? AND slot = ?)", charId, slot);
    db::preparedStmt("DELETE FROM squad_mate WHERE charid = ? AND slot = ?", charId, slot);
}

} // namespace

class SquadModule : public CPPModule
{
    // The game only lets you trade with NPCs and monsters, so a trade to a squad mate would be ignored.
    // We catch it here and hand the offered items to Lua (xi.squad.onTrade), which decides what to do with them.
    auto OnIncomingPacket(MapSession* session, CCharEntity* PChar, CBasicPacket& packet) -> bool override
    {
        const auto type = static_cast<unsigned>(packet.getType());

        if (type == 0x0B5)
        {
            // (v0.3.3, G19) the mates read the line first: a request they take is marked in Lua, and the chat sidecar (xi.squad.onPartyChat)
            // then leaves it alone instead of answering it as conversation
            handleSpellChat(PChar, packet);
            forwardPartyChat(PChar, packet);
            return false; // the chat message always goes through
        }

        // Trade packets are rare, so log them: it shows which kind of trade the client starts with a squad mate
        if (type == 0x032 || type == 0x033 || type == 0x034 || type == 0x036)
        {
            ShowInfo("[SQUAD] trade packet 0x%03X from %s", type, PChar->getName());
        }

        if (type == 0x032)
        {
            // A player-style trade request. The game only answers these for real players.
            const auto* request = packet.as<GP_CLI_COMMAND_TRADE_REQ>();
            const auto* PTarget = PChar->GetEntity(request->ActIndex, TYPE_TRUST);
            ShowInfo("[SQUAD] player-style trade request to index %u: %s", static_cast<unsigned>(request->ActIndex), PTarget != nullptr ? "that is a trust" : "not a trust");
            return false;
        }

        if (type != 0x036)
        {
            return false;
        }

        const auto* transfer = packet.as<GP_CLI_COMMAND_ITEM_TRANSFER>();

        auto* PTrust = dynamic_cast<CTrustEntity*>(PChar->GetEntity(transfer->ActIndex, TYPE_TRUST));
        if (PTrust == nullptr)
        {
            ShowInfo("[SQUAD] 0x036 trade to index %u (id %u): no trust found there, passing it on", static_cast<unsigned>(transfer->ActIndex), static_cast<unsigned>(transfer->UniqueNo));
            return false;
        }

        const auto   known   = squadEntities.find(PTrust->id);
        const uint32 squadId = known != squadEntities.end() ? known->second : PTrust->GetLocalVar("SQUAD_ID");

        // Your own squad mates, or those of someone in your party (the dualbox character trading to the main
        // character's squad); the gear then joins the owner's collection (xi.squad.onTrade uses the trust's master).
        const bool partyMateOwner = PTrust->PMaster != nullptr && PTrust->PMaster != PChar && PChar->PParty != nullptr &&
                                    PTrust->PMaster->objtype == TYPE_PC && PTrust->PMaster->PParty == PChar->PParty;
        if (PTrust->id != transfer->UniqueNo || (PTrust->PMaster != PChar && !partyMateOwner) || squadId == 0)
        {
            ShowInfo("[SQUAD] 0x036 trade to trust %s (shown as '%s'): not one of your squad mates (id match %i, yours %i, squad id %u, in squad list %i), passing it on",
                     PTrust->getName(), PTrust->packetName.c_str(), PTrust->id == transfer->UniqueNo ? 1 : 0, PTrust->PMaster == PChar ? 1 : 0,
                     static_cast<unsigned>(squadId), known != squadEntities.end() ? 1 : 0);
            return false; // not one of our squad mates: let the game handle it
        }

        PTrust->SetLocalVar("SQUAD_ID", squadId);

        const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
        if (!xiTable)
        {
            return false;
        }

        const sol::optional<sol::table> squadTable = (*xiTable)["squad"].get<sol::optional<sol::table>>();
        if (!squadTable)
        {
            return false;
        }

        sol::protected_function handler = (*squadTable)["onTrade"];
        if (!handler.valid())
        {
            ShowInfo("[SQUAD] trade to a squad mate, but xi.squad.onTrade is not defined");
            return false;
        }

        auto  items   = ::lua.create_table();
        int   count   = 1;
        auto* storage = PChar->getStorage(xi::Container::Inventory);

        for (uint8 i = 0; i < transfer->ItemNum && i < 10; ++i)
        {
            const uint8  invSlot  = transfer->PropertyItemIndexTbl[i];
            const uint32 quantity = transfer->ItemNumTbl[i];

            const CItem* PItem = storage->GetItem(invSlot);
            if (PItem == nullptr || quantity == 0 || PItem->isBusy())
            {
                continue;
            }

            auto offer        = ::lua.create_table();
            offer["itemId"]   = static_cast<int>(PItem->getID());
            offer["slot"]     = static_cast<int>(invSlot);
            offer["quantity"] = std::min<uint32>(quantity, PItem->getQuantity());
            items[count++]    = offer;
        }

        ShowInfo("[SQUAD] trade to squad mate %s: %i item(s) offered, calling xi.squad.onTrade", PTrust->getName(), count - 1);

        const auto result = handler(CLuaBaseEntity(PChar), CLuaBaseEntity(PTrust), items);
        if (!result.valid())
        {
            const sol::error err = result;
            ShowError("[SQUAD] trade handler failed: %s", err.what());
        }

        return true;
    }

    void OnInit() override
    {
        TracyZoneScoped;

        // The first non-passive trust of each main job becomes that job's template. Prefer a trust that
        // actually has usable weapon skills: Lhu Mhakaracca (the first BST trust) points at a skill list
        // with no rows, while Aamr has axe weapon skills, so without this a squad BST would get TP settings
        // with no skills behind them. The real length is taken because a non-zero list id can be empty.
        // (2026-12-17) from data/mob_skill_lists.yaml: the table went with v0.4.30, the query failed, and no Classic squad
        // mate but a Summoner, Blue Mage, Corsair or Puppetmaster could be called.
        // (XI: Forever Offline, 2026-12-10) LandSandBoat dropped the spell_list table (spells come from data/spells.yaml
        // now): a trust's pool is its spell id + 5000, and the trust pools are 5896-6019 (the 122 trust spells 896-1019;
        // 6040 is the Luopan), so mob_pools alone gives the same rows the spell_list join did, before and after.
        // (2026-12-26) the trusts left mob_pools too (data/trusts.yaml): the trusts the server loaded (trustutils, before
        // any module starts), lowest spell id first, give the same ids, jobs, names and skill counts the rows did.
        std::map<int, uint16> templateSkillCounts;

        for (const auto& trust : trustutils::ListTrustTemplates())
        {
            if (trust.trustID < 896 || trust.trustID > 1039)
            {
                continue;
            }

            const auto  spellId    = trust.trustID;
            const auto  job        = static_cast<int>(trust.mJob);
            const auto& name       = trust.name;
            const auto  skillCount = trust.skillCount;

            if (!isPassiveTemplate(name))
            {
                const auto existing = jobTemplates.find(job);
                if (existing == jobTemplates.end() || (templateSkillCounts[job] == 0 && skillCount != 0))
                {
                    jobTemplates[job]         = spellId;
                    templateSkillCounts[job]  = skillCount;
                }
            }
        }

        // There is no Summoner trust in the data at all (no trust pool with mJob 15), so a squad SMN would
        // normally fail with "no trust template found". Cornelia (trust 1002) has no spell list and no
        // weapon-skill list, so it is a clean body template: the squad record supplies the SMN job, level
        // and equipment, and the avatar comes from the normal pet data. A caster trust here would also leak
        // its own spell list onto the Summoner.
        if (jobTemplates.find(15) == jobTemplates.end())
        {
            jobTemplates.emplace(15, 1002); // Cornelia
        }

        // Blue Mage (16) has no trust either; Corsair (17) and Puppetmaster (18) normally do (Luzaf / Qultada,
        // Nashmeira), but an era database may not carry them. The same clean body template covers all three.
        for (const int toauJob : { 16, 17, 18 })
        {
            if (jobTemplates.find(toauJob) == jobTemplates.end())
            {
                jobTemplates.emplace(toauJob, 1002); // Cornelia
            }
        }

        ShowInfo("[SQUAD] Loaded trust templates for %zu jobs", jobTemplates.size());

        ::lua.set_function("SpawnSquadMate", spawnSquadMate);
        ::lua.set_function("SquadUseAbilityRaw", squadUseAbility);
        ::lua.set_function("SquadSpellIdByName", squadSpellIdByName);       // thin C++ step 1 (squad_logic.lua)
        ::lua.set_function("SquadAbilityIdByName", squadAbilityIdByName);
        ::lua.set_function("SquadAbilityName", squadAbilityName);
        ::lua.set_function("SquadTwoHourAbilityId", squadTwoHourAbilityId);
        ::lua.set_function("SquadCastSpell", squadCastSpell);
        ::lua.set_function("SquadSpellKind", squadSpellKind);
        ::lua.set_function("SquadSpellOnCaster", squadSpellOnCaster); // (2026-11-28) bots: self-only spells on themselves
        ::lua.set_function("SquadPathPoints", squadPathPoints);       // (2026-12-26) the pull pick: links along the way home
        ::lua.set_function("SquadPathLength", squadPathLength);       // (2026-11-28) the pull pick: a walkable way to it
        ::lua.set_function("SquadRaiseComing", squadRaiseComing); // (2026-12-17) a Raise is being cast on this fallen member
        ::lua.set_function("SquadPartyFoes", squadPartyFoes); // (B1) links and pets still on the party at camp
        ::lua.set_function("SquadFoesOn", squadFoesOn);       // (F18) monsters on one mate
        ::lua.set_function("SquadRequestAdds", squadRequestAdds); // (2026-12-26) "sleepga add" in party chat
        // (2026-11-27, feedback batch B7-F24) marker: this xi_map has condition subjects (F22), ERASABLE (F20), the ENEMY_ADD target
        // (F21), the burst tier cap (F10), WAKE / rest in fights (F18) and the chat cast results far / approach / stepin (B9, B11)
        ::lua.set_function("SquadCondSubjectEngine", []() -> int32 { return 1; });
        // (2026-11-29, Discord batches 3-4) markers: PARTY_COUNT "below N% HP" (0xF000 + N); ENEMY_ECOSYSTEM, OUT_OF_COMBAT and the -ga
        // nuke against the enemy's weakness (G_SELECT::BEST_AOE_WEAKNESS)
        ::lua.set_function("SquadPartyCountHp", []() -> int32 { return 1; });
        ::lua.set_function("SquadEcosystemEngine", []() -> int32 { return 1; });
        // (2026-11-30) marker: this xi_map runs Blood Pact rule actions (G_REACTION::PACT, squad_pact_rule.h); squad_rulesets.lua
        // refuses pact rules on an older one
        ::lua.set_function("SquadPactEngine", []() -> int32 { return 1; });
        // (2026-12-03, squad bags step 5) marker: this xi_map runs "Use item" rule actions (G_REACTION::ITEM); squad_rulesets.lua
        // refuses item rules on an older one
        ::lua.set_function("SquadItemEngine", []() -> int32 { return 1; });
        // (Squadmates V2, 2026-12-12) marker: this xi_map has free supplies for squad mates' bodies (battleutils::HasFreeSupplies,
        // local var SQUAD_FREE_SUPPLIES) and ranged attack rules that name their ammunition (RequestRuleAmmo)
        ::lua.set_function("SquadAmmoEngine", []() -> int32 { return 1; });
        // (2026-11-30, squad Corsair Gambits) marker: this xi_map has the roll conditions (ROLL_BELOW, ROLL_BELOW_LUCKY,
        // ROLL_UNLUCKY: squad_roll_pick.h), a player's checks for a squad Corsair's abilities, rolls for party roles
        // (SQUAD_ROLL_ROLES, xi.squad.rollRecipient) and Wild Card / Random Deal for squad mates
        ::lua.set_function("SquadCorEngine", []() -> int32 { return 1; });
        // (2026-12-01, Discord Syfin / Neet / Jaymz) marker: this xi_map has ROLL_LUCKY / ROLL_NOT_LUCKY, the role conditions
        // (IN_ROLE_*) and the condition subject "its enemy's target" (squad_cond_subject.h EnemyTarget)
        ::lua.set_function("SquadRoleCondEngine", []() -> int32 { return 1; });
        // (2026-12-01) marker: one party role per main job, several roles per member (SQUAD_ROLE 16 + mask,
        // squad_party_role.h) and the conditions NOT_IN_ROLE_*
        ::lua.set_function("SquadRoleNotEngine", []() -> int32 { return 1; });
        // (2026-12-01) marker: DISPELLABLE, and an "or" group added once by addGambit (Rule Set conditions joined by Or)
        ::lua.set_function("SquadLogicEngine", []() -> int32 { return 1; });
        // (2026-12-03) marker: the party role Healer (G_TARGET::HEALER, IN_ROLE_HEALER / NOT_IN_ROLE_HEALER, SQUAD_ROLE 5 or the
        // 16 bit of 16 + mask), the immunity conditions (IMMUNE_TO, NOT_IMMUNE_TO, PHYSICAL_IMMUNE, MAGIC_IMMUNE), a wake rule's
        // enemy target, a squad wyvern's breath rules, adds only inside a camp, area buffs to the highest tier
        ::lua.set_function("SquadHealerEngine", []() -> int32 { return 1; });
        // (2026-12-05) marker: the conditions PHYSICAL_TAKES / MAGIC_TAKES (the subject takes physical / magic damage)
        ::lua.set_function("SquadDmgTakeEngine", []() -> int32 { return 1; });
        // (2026-12-05) marker: ALSO_OUT_OF_COMBAT, the mark of an "Also out of combat" rule (Rule Set ooc = true)
        ::lua.set_function("SquadAlsoOocEngine", []() -> int32 { return 1; });
        // (2026-12-06) marker: NOT_ENEMY_ECOSYSTEM (the enemy is not of an ecosystem) and the role HEALER in a role target's
        // include / exclude (role_include / role_exclude bit 16, the target argument's bits 16-17)
        ::lua.set_function("SquadNotEcoEngine", []() -> int32 { return 1; });
        // (Gambits-only plan, phase 2c) marker: pet rows - the subject PET (a condition about the mate's own pet), the conditions
        // HAS_PET / NOT_HAS_PET / PET_FIGHTS_ENEMY / NOT_PET_FIGHTS_ENEMY and the pet command action (G_REACTION::PET)
        ::lua.set_function("SquadPetRuleEngine", []() -> int32 { return 1; });
        // (Gambits-only plan, phase 2b) marker: weapon skill rows (G_REACTION::WS as a rule action) and SC_PARTNER_READY
        ::lua.set_function("SquadWsRuleEngine", []() -> int32 { return 1; });
        // (owner, 2026-12-07) marker: weapon skills only by rules (local var SQUAD_WS_BYRULES: no automatic weapon skill for a
        // member whose Rule Set holds no weapon skill row) and the conditions NOT_IN_MELEE_REACH / IN_MELEE_REACH
        ::lua.set_function("SquadWsOnlyRulesEngine", []() -> int32 { return 1; });
        // (2026-12-08) markers: the camp's fight radius is the player's own (char var SQUAD_CAMP_FIGHT, trust_controller.cpp);
        // the rule mark REFRESH_EARLY ("Refresh early": a buff rule also fires when the buff is about to run out)
        ::lua.set_function("SquadCampFightEngine", []() -> int32 { return 1; });
        ::lua.set_function("SquadRefreshEarlyEngine", []() -> int32 { return 1; });
        // (2026-12-08) Sneak Attack + Trick Attack before one weapon skill, normal attacks paused meanwhile (gambits_sata.h MayStack)
        ::lua.set_function("SquadSataStackEngine", []() -> int32 { return 1; });
        // (2026-12-13) the target PARTY_FALLEN (a knocked out member for a Raise rule, squad_fallen_target.h)
        ::lua.set_function("SquadFallenEngine", []() -> int32 { return 1; });
        // (2026-12-13) getGambitReports: what each rule did the last time the engine looked at it (gambits_rule_note.h)
        ::lua.set_function("SquadRuleNoteEngine", []() -> int32 { return 1; });
        // (2026-12-13) the conditions HATE_LT / HATE_GTE, ENEMY_NAMED / NOT_ENEMY_NAMED and ENEMY_MOVE (squad_enemy_name.h)
        ::lua.set_function("SquadHateNameEngine", []() -> int32 { return 1; });
        // (2026-12-16, Discord mark devlin) the condition JA_READY: an ability whose recast is not running (gambits_container.h)
        ::lua.set_function("SquadJaReadyEngine", []() -> int32 { return 1; });
        // (2026-12-27, the optional jobs) the conditions PET_FAR_FROM_ENEMY (a luopan left behind) and NO_RUNE_FOR_CAST
        // (gambits_container.h)
        ::lua.set_function("SquadOptionalJobsEngine", []() -> int32 { return 1; });
        // (2026-12-17) a member that rests runs its rules too (gambit_char_controller.cpp; bots.lua xi.bots.restRules)
        ::lua.set_function("SquadRestRulesEngine", []() -> int32 { return 1; });
        // (alliances, 2026-12-13) marker: this xi_map reads a rule's scope, tactics gate, "in turn" and "fires on its own", the
        // targets MAIN_TANK / OFF_TANK, the conditions ENEMY_WATCH, ENEMY_EFFECTS, ENEMY_KILL_NEXT and the
        // members' ALLY_* local vars (map/ai/helpers/squad_alliance.h)
        ::lua.set_function("SquadAllianceEngine", []() -> int32
                           {
                               return 1;
                           });
        // (alliances, 2026-12-14) marker: the conditions NOT_FOUGHT, READYING_MS_AOE and CASTING_MA_AOE, the "keep asleep <t>"
        // target of a sleep rule on adds, and add rules that run out of combat (the Stock sets' alliance rows; squad_alliance.h)
        ::lua.set_function("SquadAllianceStockEngine", []() -> int32
                           {
                               return 1;
                           });
        // (alliances, 2026-12-14, the owner: the player gets the tool) marker: the condition HATE_LT_TANK, "my hate below N% of
        // the tank's" (squad_alliance.h HateBelowTank)
        ::lua.set_function("SquadAllianceHateTankEngine", []() -> int32
                           {
                               return 1;
                           });
        // (2026-12-17) marker: the condition MAIN_TANK_NOT_ON ("the main tank is not on this monster"), and no hidden block on the hate
        // rules of a member of a player with plans
        ::lua.set_function("SquadMainTankNotOnEngine", []() -> int32
                           {
                               return 1;
                           });
        // ... and what the game data lets an action reach (the bits of xi::TargetType: 8 = the alliance, 32 = the dead), so the
        // Gambits editor can grey out a scope the engine would ignore. kind 0: a spell id, 1: an ability id, 2: a spell
        // family (any spell of it: a family shares its targets). 0 = not known.
        ::lua.set_function("SquadActionTargets", [](const uint8 kind, const uint16 id) -> uint16
                           {
                               if (kind == 1)
                               {
                                   if (const auto* PAbility = ability::GetAbility(static_cast<xi::JobAbility>(id)); PAbility != nullptr)
                                   {
                                       return static_cast<uint16>(PAbility->getValidTarget());
                                   }

                                   return 0;
                               }

                               if (kind == 0)
                               {
                                   if (const auto* PSpell = spell::GetSpell(static_cast<xi::Spell>(id)); PSpell != nullptr)
                                   {
                                       return static_cast<uint16>(PSpell->getValidTarget());
                                   }

                                   return 0;
                               }

                               for (uint16 spellId = 1; spellId < MAX_SPELL_ID; ++spellId)
                               {
                                   auto* PSpell = spell::GetSpell(static_cast<xi::Spell>(spellId));
                                   if (PSpell != nullptr && static_cast<uint16>(PSpell->getSpellFamily()) == id)
                                   {
                                       return static_cast<uint16>(PSpell->getValidTarget());
                                   }
                               }

                               return 0;
                           });
        // (2026-12-09) the selection SQUAD_PICK: "Cure to fit" and "Remove ailment" (gambits_container.cpp SquadPickSpell)
        ::lua.set_function("SquadSmartPickEngine", []() -> int32 { return 1; });
        // (2026-12-26) ... and "Keep buffs up" and "Weaken enemy": this map server knows their kinds
        ::lua.set_function("SquadSmartKeepEngine", []() -> int32 { return 1; });
        // (2026-12-26) ... and "Regen to fit" and "Curaga to fit"
        ::lua.set_function("SquadSmartFitEngine", []() -> int32 { return 1; });
        // (2026-12-10, Discord #suggestions) the conditions UNDER_TWO_HOUR, WEAK_TO / RESISTS_TO (squad_weakness.h), out of combat
        // rules quiet in towns (CGambitsContainer::InTown) and the position "Behind the tank" (squad_position.h BehindTank)
        ::lua.set_function("SquadSuggest1210Engine", []() -> int32 { return 1; });
        // (2026-12-03) marker: this xi_map draws a Cipher look (SpawnSquadMate's cipher = model, trustutils.cpp);
        // squad_ciphers.lua keeps a chosen look for later on an older one
        ::lua.set_function("SquadCipherEngine", []() -> int32 { return 1; });
        ::lua.set_function("SquadTryAbilityRaw", squadTryAbility);
        ::lua.set_function("GetSquad", getSquad);
        ::lua.set_function("SaveSquadMate", saveSquadMate);
        ::lua.set_function("SetSquadJob", setSquadJob);
        ::lua.set_function("AddSquadExp", addSquadExp);
        ::lua.set_function("GetSquadExpNeeded", getSquadExpNeeded);
        ::lua.set_function("GetSquadWeaponSkills", getSquadWeaponSkills);
    ::lua.set_function("GetSquadWeaponSkillIds", getSquadWeaponSkillIds);     // Gambits weapon skill settings
    ::lua.set_function("SquadPreferWeaponSkills", squadPreferWeaponSkills); // (2026-12-09) preferred weapon skills (squad_ws_pref.lua)
    // (2026-12-10) marker: SquadPreferWeaponSkills also takes a character the engine runs (you, a bot); the editor's cap wspref2
    ::lua.set_function("SquadPreferWeaponSkillsChar", []() -> int32 { return 1; });
    ::lua.set_function("SquadApplyWeaponSkills", squadApplyWeaponSkills);     // Gambits weapon skill settings (live apply)
    // (Gambits job expansion) this xi_map has MOD_LT, the magic burst timing, managed Sneak/Trick Attack, the weapon skill
    // hold and squad song recipients: the Lua side offers those only when this answers
    ::lua.set_function("SquadJobExpansionEngine", []() -> int32 { return 1; });
    // (Gambits Bard song tiers) this xi_map's STATUS / NOT_STATUS read a song tier in the argument's high 16 bits
    // (gambits_container.cpp HasStatusEffectTier): squad_rulesets.lua accepts { effect = NAME, tier = n } only then
    ::lua.set_function("SquadStatusTierEngine", []() -> int32 { return 1; });
    // (Gambits 0.3.3, Bard role targeting) role targets read include / exclude role bits from the target argument's high
    // byte (gambits_container.cpp AddGambit): squad_rulesets.lua accepts a rule's include / exclude only then
    ::lua.set_function("SquadRoleFilterEngine", []() -> int32 { return 1; });
    // (2026-11-25, community feedback milestone) marker: this xi_map has ENEMY_FAMILY, PARTY_COUNT, ENEMY_COUNT, the out of combat
    // support rules and SquadPartyFoes (squad_rulesets.lua R.engine3Ready)
    ::lua.set_function("SquadFeedbackEngine", []() -> int32 { return 1; });
    // (2026-11-25) marker: this xi_map places a mate by its local var SQUAD_POSITION (trust_controller.cpp PositionTick,
    // squad_position.h); squad.lua offers !squad position to the menu (cap matepos) only then
    ::lua.set_function("SquadPositionEngine", []() -> int32 { return 1; });
        ::lua.set_function("DeleteSquadMate", deleteSquadMate);
        ::lua.set_function("SetSquadEquip", setSquadEquip);
        ::lua.set_function("FindSquadItem", findSquadItem);
        ::lua.set_function("GetSquadItemInfo", getSquadItemInfo);
        ::lua.set_function("GetSquadGearChoices", getSquadGearChoices); // "Squad gets all gear" in the gear picker
        ::lua.set_function("GetSquadGearPool", getSquadGearPool);       // ...and for auto-equip: everything a job can wear
        ::lua.set_function("SquadScrollSpell", squadScrollSpell);
        ::lua.set_function("SquadBlueSpellsOf", squadBlueSpellsOf);
        ::lua.set_function("SquadKnownBlue", squadKnownBlue);
        ::lua.set_function("BuildStarterGear", buildStarterGear);
        ::lua.set_function("SquadSpawnPet", squadSpawnPet);
        ::lua.set_function("SquadHasPet", squadHasPet);
        ::lua.set_function("SquadDismissMate", squadDismissMate);
        ::lua.set_function("SquadKnownActions", squadKnownActions); // the profile window's spells and abilities
        ::lua.set_function("SquadPullSpellChoices", squadPullSpellChoices); // (2026-12-05) the menu's Opener spell list
        ::lua.set_function("SquadBodyLook", squadBodyLook); // (2026-12-12) a character mate's lockstyle
        ::lua.set_function("SquadRefreshLook", squadRefreshLook); // re-send a mate's look after zoning (see above)
        ::lua.set_function("SquadLevelSync", squadLevelSync);
        ::lua.set_function("SquadSyncLevelled", squadSyncLevelled);
        ::lua.set_function("SquadPetAttack", squadPetAttack);
        ::lua.set_function("SquadNewSpells", squadNewSpells);
        ::lua.set_function("UnlockSquadItem", unlockSquadItem);
        ::lua.set_function("GetSquadUnlocks", getSquadUnlocks);
        ::lua.set_function("SquadOwnerMerit", squadOwnerMerit); // Gambits v2 U13
        // (F12) the weapon skill gear set (squad_wsset.lua) and what the map server holds for it
        ::lua.set_function("SquadSetWsSet", squadSetWsSet);
        ::lua.set_function("SquadWsSetInfo", squadWsSetInfo);
        // (F13) this map server charges a squad Summoner's avatar perpetuation, gives its avatar no monster TP moves and
        // has the WS gear set: squad_summoner.lua / squad_wsset.lua check these markers (an older xi_map has none)
        ::lua.set_function("SquadSmnEngine", []() -> int32 { return 1; });
        ::lua.set_function("SquadWsSetEngine", []() -> int32 { return 1; });
    }
};

REGISTER_CPP_MODULE(SquadModule);
