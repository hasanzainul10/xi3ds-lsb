/*
===========================================================================

  XI: Forever Offline (2026-11-23): hardcore modes (Iron / Steel / Silver) and Randomized.

  A hardcore character carries the char var "[HC]Mode" (1 = Iron, 2 = Steel, 3 = Silver). Its rates come from the
  mode's profile, which modules/custom/late/hardcore.lua keeps in xi.hardcore.rates[mode]["map.EXP_RATE"] and so on.
  Any key the profile does not list (and every character without a mode) uses the world's own setting, so this
  header changes nothing at all until hardcore.lua is loaded and a character has a mode.

  Header only on purpose: the core does not depend on the hardcore module being in modules/init.txt.

===========================================================================
*/

#pragma once

#include "common/database.h"
#include "common/earth_time.h"
#include "common/lua.h"
#include "common/settings.h"
#include "entities/char_entity.h"
#include "utils/charutils.h"

#include <string>

namespace hardcoreutils
{
    inline const std::string ModeVar = "[HC]Mode";
    inline const std::string ModdedVar = "[HC]Modded"; // (2026-12-14, Hurami) played with launcher mods on: no shield, for good
    inline const std::string PermaVar = "[HC]Perma"; // (2026-11-25) a Randomized character made with permadeath
    inline const std::string PlusVar = "[HC]Plus"; // (2026-12-18) an Era+ character: an Era character at its own rates (row 7)

    // (2026-12-14, Era mode step P1) Era = 6; 5 is the rates row of a Randomized permadeath character (see rate below).
    // Not hardcore: normal deaths. Parties only with Era characters and bot players (canGroup). Its own rules: 1x rates
    // (xi.hardcore.rates[6]), and noTrading below. (2026-12-17, the team) a mode like Iron, Steel and Silver: its shield
    // and title are kept on this PC like theirs, and lost the same way (the character editor, mods).
    inline constexpr int32 EraMode = 6;

    inline auto isEra(int32 mode) -> bool
    {
        return mode == EraMode;
    }

    inline auto cleanMode(int32 value) -> int32
    {
        if ((value >= 1 && value <= 4) || value == EraMode)
        {
            return value;
        }

        return 0;
    }

    // Iron, Steel and Silver are hardcore (no auction house or trades); 4 = Randomized is not
    inline auto isHardcore(int32 mode) -> bool
    {
        return mode >= 1 && mode <= 3;
    }

    // no auction house, bazaars, trades or delivery box: Iron, Steel, Silver and Era
    // (2026-12-18, the user: for Era and Era+ the auction house is open, and they trade with each other: hardcore.cpp
    // asks isHardcore for the auction house and its own eraTrade for trades. Bazaars and the delivery box are as here.)
    inline auto noTrading(int32 mode) -> bool
    {
        return isHardcore(mode) || isEra(mode);
    }

    // 0 = a normal character, 1 = Iron, 2 = Steel, 3 = Silver, 4 = Randomized, 6 = Era
    inline auto mode(const CCharEntity* PChar) -> int32
    {
        if (PChar == nullptr)
        {
            return 0;
        }

        return cleanMode(PChar->getCharVar(ModeVar));
    }

    // the same for a character that may not be loaded in this zone (reads the database)
    inline auto modeOf(uint32 charId) -> int32
    {
        if (charId == 0)
        {
            return 0;
        }

        return cleanMode(charutils::FetchCharVar(charId, ModeVar).first);
    }

    // (2026-12-10, Hurami: "for hardcore we will just allow them to party with bots now") A bot player, and so a
    // recruit, parties with anyone, Steel and Silver included: the callers of canGroup leave bot players out. Bot
    // ACCOUNTS start at 21000000 and bot CHARACTERS use 16000000-16777215 (modules/custom/cpp/bots.cpp BotAccBase,
    // BotCharBase, BotCharEnd).
    inline auto isBotPlayer(const CCharEntity* PChar) -> bool
    {
        return PChar != nullptr && PChar->accid >= 21000000;
    }

    // the same for a character that may not be loaded in this zone
    inline auto isBotPlayerId(uint32 charId) -> bool
    {
        return charId >= 16000000 && charId < 0x01000000;
    }

    // (2026-12-18) The player a New squad mate (a bot player of its own) belongs to, 0 = nobody's: a bot player of the
    // world, or a real character. Lua knows (modules/custom/v2/items.lua SquadBodyOwnerId); without it, nobody's.
    inline auto squadMateOwnerId(const CCharEntity* PChar) -> uint32
    {
        if (!isBotPlayer(PChar))
        {
            return 0;
        }

        sol::object fn = ::lua["SquadBodyOwnerId"];
        if (fn.get_type() != sol::type::function)
        {
            return 0;
        }

        auto result = fn.as<sol::protected_function>()(PChar->id);
        return result.valid() && result.get_type() == sol::type::number ? result.get<uint32>() : 0;
    }

    // Iron parties with anyone; Steel and Silver only with other hardcore characters (Iron, Steel, Silver) and with
    // Randomized characters, who may join anyone but Era characters. Era characters party only with each other.
    // Bot players have no mode: they are left out before this is asked (isBotPlayer above), so they join everyone.
    inline auto canGroup(int32 a, int32 b) -> bool
    {
        // (2026-12-17, the user: an Era character "could only group with other real Era mode users", everywhere) so
        // no character played at other rates can carry one. Asked first: it also holds against Randomized below.
        if (isEra(a) || isEra(b))
        {
            return a == b;
        }

        // (2026-12-10, Hurami: "a bug, Randomized can party with anyone") 4 = Randomized is not a hardcore mode. The
        // Steel and Silver rule below caught it too (4 >= 2) and kept it away from normal characters.
        if (a == 4 || b == 4)
        {
            return true;
        }

        if (a >= 2 || b >= 2)
        {
            return a > 0 && b > 0;
        }

        return true;
    }

    // (2026-11-25, the user) On the hub a visitor plays at the rates of its home world: the visiting launcher puts them in
    // the passport as char vars "[HR]<key>" (for example "[HR]map.EXP_RATE"), stored as rate x 1000 + 1 so that a rate
    // of 0 can travel too (a var of 0 = not set). Only exp, drops, gil, skill-ups, crafting and the like travel, never
    // combat settings. Read anywhere else, these vars do nothing.
    inline const std::string HubRatePrefix = "[HR]";

    // The rate for this character, first match wins:
    //   1. Iron / Steel / Silver / Randomized: the mode's own profile (xi.hardcore.rates[mode]; since 2026-12-04 every
    //      mode is locked to it in every world, and a Randomized character made with permadeath reads row 5)
    //   2. on The Hub (xi.hardcore.visitorRates, hardcore_world.lua visitor_rates): the rates the visitor brought from home ("[HR]" vars)
    //   3. the world's own setting
    inline auto rate(const CCharEntity* PChar, const std::string& key) -> double
    {
        const double base = settings::get<double>(key);
        if (PChar == nullptr)
        {
            return base;
        }

        const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
        if (!xiTable)
        {
            return base;
        }

        const sol::optional<sol::table> hcTable = (*xiTable)["hardcore"].get<sol::optional<sol::table>>();
        if (!hcTable)
        {
            return base;
        }

        const int32 m = mode(PChar);
        if (m != 0)
        {
            const sol::optional<sol::table> rates = (*hcTable)["rates"].get<sol::optional<sol::table>>();
            if (rates)
            {
                sol::optional<sol::table> row = sol::nullopt;
                if (m == 4 && PChar->getCharVar(PermaVar) == 1)
                {
                    row = (*rates)[5].get<sol::optional<sol::table>>();
                }
                // (2026-12-18, the user) Era+: an Era character with [HC]Plus reads row 7 (late/hardcore.lua)
                if (m == EraMode && PChar->getCharVar(PlusVar) == 1)
                {
                    row = (*rates)[7].get<sol::optional<sol::table>>();
                }
                if (!row)
                {
                    row = (*rates)[m].get<sol::optional<sol::table>>();
                }
                if (row)
                {
                    const sol::optional<double> value = (*row)[key].get<sol::optional<double>>();
                    if (value)
                    {
                        return *value;
                    }
                }
            }
        }

        const sol::optional<bool> visitorRates = (*hcTable)["visitorRates"].get<sol::optional<bool>>();
        if (visitorRates && *visitorRates)
        {
            const int32 stored = PChar->getCharVar(HubRatePrefix + key);
            if (stored > 0)
            {
                return static_cast<double>(stored - 1) / 1000.0;
            }
        }

        return base;
    }

    // The mode's own title (the client's title list has empty slots 1078 - 1115; the launcher writes these four
    // names into the game's title file, see launcher_client.py). A character with a mode always wears its title.
    inline auto modeTitle(int32 m) -> uint16
    {
        switch (m)
        {
            case 1:
                return 1078; // Iron: Forged in Solitude
            case 2:
                return 1079; // Steel: Tempered by Ruin
            case 3:
                return 1080; // Silver: Bearer of a Single Flame
            case 4:
                return 1081; // Randomized: Altana's Wild Card
            case EraMode:
                return 1082; // (2026-12-15) Era: Keeper of the Bygone Age
            default:
                return 0;
        }
    }

    // The mode's mark beside the name. From 2026-11-23 to 2026-12-18 the shields were lent six of the game's own marks
    // (trial, PlayOnline, mentor, accepting party requests, away, link-dead), because the game only drew its own
    // fixed marks there. (2026-12-18, Hurami: "i want all the marks we've made to have their own place so the marks
    // they took up are back") The shields are letters of the name font of their own now: the launcher adds the letters
    // and paints the shields in empty cells of the game's icon sheet (launcher_client.py, section 8b), and the hcicons
    // add-on has the game draw them from the list hardcore.lua sends it ("[HC-ICONS] !~own~Name=1,..."). So the
    // server leaves the game's marks alone: they mean what they say again, and /away works again
    // (CCharEntity::isAway, 0x0dc_config).
    // What stays: a character with a mode doesn't show the new-player mark (char_update.cpp, char_status.cpp).
    struct ModeMarks
    {
        int32 mode = 0;
    };

    inline auto modeMarks(const CCharEntity* PChar) -> ModeMarks
    {
        ModeMarks marks;
        marks.mode = mode(PChar);
        return marks;
    }

    inline auto isModeTitle(uint16 title) -> bool
    {
        return title >= 1078 && title <= 1082;
    }

    // The search server shows a Randomized character its own auction house (common/hardcore_market.h), but it only
    // sees the address a request comes from. So whoever uses the auction house writes when it did ("[HC]AHSeen");
    // with two characters on one address, the newest one is taken. At most one write in 15 seconds a character.
    inline const std::string SeenVar = "[HC]AHSeen";

    inline void noteAuctionViewer(CCharEntity* PChar)
    {
        if (PChar == nullptr)
        {
            return;
        }

        const auto now = static_cast<int32>(earth_time::timestamp());
        if (now - PChar->getCharVar(SeenVar) < 15)
        {
            return;
        }

        PChar->updateCharVarCache(SeenVar, now);
        db::preparedStmt("INSERT INTO char_vars (charid, varname, value) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE value = VALUES(value)",
                         PChar->id,
                         SeenVar,
                         now);
    }

    // xi.hardcore.<name> from custom/late/hardcore.lua, or an empty function when it is not loaded
    inline auto hardcoreFunction(const char* name) -> sol::protected_function
    {
        const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
        if (!xiTable)
        {
            return sol::protected_function();
        }

        const sol::optional<sol::table> hcTable = (*xiTable)["hardcore"].get<sol::optional<sol::table>>();
        if (!hcTable)
        {
            return sol::protected_function();
        }

        const sol::optional<sol::protected_function> fn = (*hcTable)[name].get<sol::optional<sol::protected_function>>();
        return fn ? *fn : sol::protected_function();
    }

    // Randomized: xi.hardcore.randomLoot(player, mob, itemId) -> the item that drops instead (custom/late/hardcore.lua)
    inline auto randomLootFunction() -> sol::protected_function
    {
        const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
        if (!xiTable)
        {
            return sol::protected_function();
        }

        const sol::optional<sol::table> hcTable = (*xiTable)["hardcore"].get<sol::optional<sol::table>>();
        if (!hcTable)
        {
            return sol::protected_function();
        }

        const sol::optional<sol::protected_function> fn = (*hcTable)["randomLoot"].get<sol::optional<sol::protected_function>>();
        return fn ? *fn : sol::protected_function();
    }
} // namespace hardcoreutils
