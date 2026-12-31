/*
===========================================================================

  Copyright (c) 2026 Project Crystal Dev Team
  Copyright (c) 2026 XI: Forever Offline (accounts kept; see lobby_api.h)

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

// The 3DS serves no PlayOnline lobby, and has no HTTP server.
#ifndef XI_3DS
#include "lobby_api.h"

#include "common/database.h"
#include "common/earth_time.h"
#include "common/ipp.h"
#include "common/logging.h"
#include "common/mmo.h"
#include "common/settings.h"
#include "common/utils.h"
#include "common/xi.h"

// xi_connect's own rules for names, new characters and the player cap (src/login)
#include "login_errors.h"
#include "login_helpers.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <chrono>
#include <future>
#include <memory>
#include <optional>
#include <stdexcept>
#include <string>
#include <utility>

#include <nlohmann/json.hpp>

namespace lobby_api
{

namespace
{

// Lobby error codes the 2010 client shows (FFXI-3NNN)
constexpr uint32 ErrAlreadyLoggedIn = 201; // "Same character already logged in."
constexpr uint32 ErrWorldFull       = 208; // "Unable to log on to world server. Server currently congested."
constexpr uint32 ErrWorldServer     = 305; // "Unable to connect to the world server. Specified operation failed."
constexpr uint32 ErrNameUnavailable = 313; // "The character name you entered is unavailable."
constexpr uint32 ErrNameServer      = 314; // "Failed to register with the name server."
constexpr uint32 ErrLobbyServer     = 332; // "Could not connect to lobby server. Please check this title's news for announcements."

// The charid is the low 16 bits of the sub id the lobby keeps for a character
constexpr uint32 MaxCharId = 0xFFFF;

constexpr size_t MaxBodyBytes = 4096;

// How long an HTTP worker waits for the main thread. The lobby gives a call 10 seconds.
constexpr auto MainThreadPatience = std::chrono::seconds(8);

// accounts.status (xi_connect's ACCOUNT_STATUS_CODE)
constexpr uint32 AccountNormal = 0x01;

// XI: Forever Offline's bot players own every account id from here up (BotAccBase in modules/custom/cpp/bots.cpp:
// "that is what marks a bot"). A player's account is numbered below it, as xi_connect does since 2026-11-18.
constexpr uint32 BotAccountBase = 21000000;

// A bcrypt hash no password produces: xi_connect reads it as a hash, checks it, and turns every sign-in away
constexpr auto NoPassword = "$2b$12$.....................................................";

// What a handler answers instead of 200
struct Refusal
{
    int         status;
    uint32      error;
    std::string message;
};

[[noreturn]] void refuse(int status, std::string message, uint32 error = 0)
{
    throw Refusal{ status, error, std::move(message) };
}

void reply(httplib::Response& res, int status, const json& body)
{
    res.status = status;
    res.set_content(body.dump(), "application/json");
}

// Both strings, in time that does not depend on where they differ
auto sameKey(const std::string& given, const std::string& expected) -> bool
{
    if (given.size() != expected.size())
    {
        return false;
    }
    unsigned char diff = 0;
    for (size_t i = 0; i < given.size(); ++i)
    {
        diff |= static_cast<unsigned char>(given[i]) ^ static_cast<unsigned char>(expected[i]);
    }
    return diff == 0;
}

auto authorized(const httplib::Request& req, const std::string& key) -> bool
{
    constexpr std::string_view prefix = "Bearer ";
    const auto                 header = req.get_header_value("Authorization");
    return header.starts_with(prefix) && sameKey(header.substr(prefix.size()), key);
}

// A statement that must succeed; the database logs why not
auto must(std::unique_ptr<db::ResultSet> rset) -> std::unique_ptr<db::ResultSet>
{
    if (!rset)
    {
        throw std::runtime_error("a database statement failed");
    }
    return rset;
}

// The eight characters of a PlayOnline ID, from the number the lobby sends for it
auto polIdText(uint64 polId) -> std::string
{
    constexpr std::string_view digits = "EFKAOYMJVNGTDSWBQLPCIRHZXU6328401795";

    std::string text(8, digits[0]);
    for (auto it = text.rbegin(); it != text.rend(); ++it)
    {
        *it = digits[polId % digits.size()];
        polId /= digits.size();
    }
    return text;
}

// The account a PlayOnline account is on this world (accounts_pol); 0 if it has none yet
auto accountOf(const uint64 polId) -> uint32
{
    const auto rset = must(db::preparedStmt("SELECT accid FROM accounts_pol WHERE pol_id = ? LIMIT 1", polId));
    return rset->next() ? rset->get<uint32>("accid") : 0;
}

// The same, made on first use: an ordinary account nobody can sign in to through xi_connect
auto accountFor(const uint64 polId) -> uint32
{
    if (const auto accid = accountOf(polId))
    {
        return accid;
    }

    // As xi_connect numbers a new account: the next id below the bot accounts. An account numbered among them
    // would be taken for a bot (see BotAccountBase).
    uint32 accid = 0;
    {
        const auto rset = must(db::preparedStmt("SELECT COALESCE(MAX(id), 0) + 1 AS `id` FROM accounts WHERE id < ?", BotAccountBase));
        accid           = rset->next() ? std::max<uint32>(rset->get<uint32>("id"), 1000) : 1000;
    }
    if (accid >= BotAccountBase)
    {
        ShowErrorFmt("lobby_api: PlayOnline ID {}: no free account id below the bot accounts ({})", polIdText(polId), BotAccountBase);
        refuse(507, "no free account id", ErrNameServer);
    }

    // "ps2-" and the PlayOnline ID. Should somebody have taken that login, a number is added.
    auto login = fmt::format("ps2-{}", polIdText(polId));
    for (uint32 n = 2; n < 100; ++n)
    {
        const auto rset = must(db::preparedStmt("SELECT COUNT(*) AS `n` FROM accounts WHERE login = ?", login));
        if (!rset->next() || rset->get<uint32>("n") == 0)
        {
            break;
        }
        login = fmt::format("ps2-{}-{}", polIdText(polId), n);
    }

    const auto created = db::transaction(
        [&]()
        {
            must(db::preparedStmt("INSERT INTO accounts(id, login, password, timecreate, timelastmodify, status, priv) VALUES(?, ?, ?, NOW(), NULL, ?, 1)",
                                  accid,
                                  login,
                                  std::string(NoPassword),
                                  AccountNormal));
            must(db::preparedStmt("INSERT INTO accounts_pol(pol_id, accid) VALUES(?, ?)", polId, accid));
        });
    if (!created)
    {
        refuse(500, "could not make an account for the PlayOnline account", ErrNameServer);
    }

    ShowInfoFmt("lobby_api: PlayOnline ID {} is account {} ({}) on this world from now on", polIdText(polId), accid, login);
    return accid;
}

// Banned, or otherwise not in good standing (accounts.status, as xi_connect reads it)
auto accountBarred(const uint32 accid) -> bool
{
    const auto rset = must(db::preparedStmt("SELECT status FROM accounts WHERE id = ? LIMIT 1", accid));
    return !rset->next() || (rset->get<uint32>("status") & AccountNormal) == 0;
}

constexpr std::array<const char*, 22> JobColumns = {
    "war", "mnk", "whm", "blm", "rdm", "thf", "pld", "drk", "bst", "brd", "rng", "sam", "nin", "drg", "smn", "blu", "cor", "pup", "dnc", "sch", "geo", "run"
};

// The character as the lobby shows it in the list, if it is on this content id. Charid 0 asks for whichever
// character the content id holds, which is how the lobby finishes a create it lost the answer to.
auto characterInfo(const uint32 contentId, const uint32 charId) -> json
{
    if (contentId == 0)
    {
        return { { "found", false } };
    }

    const auto rset = must(db::preparedStmt("SELECT chars.charid, charname, COALESCE(char_flags.`rename`, 0) AS `rename`, pos_zone, mjob, sjob, "
                                            "race, face, head, body, hands, legs, feet, main, sub, nation, size, "
                                            "war, mnk, whm, blm, rdm, thf, pld, drk, bst, brd, rng, sam, nin, drg, smn, blu, cor, pup, dnc, sch, geo, run "
                                            "FROM chars "
                                            "INNER JOIN chars_pol ON chars_pol.charid = chars.charid "
                                            "INNER JOIN char_stats ON char_stats.charid = chars.charid "
                                            "INNER JOIN char_look ON char_look.charid = chars.charid "
                                            "INNER JOIN char_jobs ON char_jobs.charid = chars.charid "
                                            "LEFT JOIN char_flags ON char_flags.charid = chars.charid "
                                            "WHERE (chars.charid = ? OR ? = 0) AND chars_pol.content_id = ? AND chars.accid <> 0 LIMIT 1",
                                            charId,
                                            charId,
                                            contentId));
    if (!rset->next())
    {
        return { { "found", false } };
    }

    const auto mainJob = rset->get<uint8>("mjob");
    return {
        { "found", true },
        { "contentId", contentId },
        { "charId", rset->get<uint32>("charid") },
        { "name", rset->get<std::string>("charname") },
        { "rename", rset->get<uint8>("rename") != 0 },
        { "zone", rset->get<uint16>("pos_zone") },
        { "mainJob", mainJob },
        { "mainJobLevel", mainJob >= 1 && mainJob <= JobColumns.size() ? rset->get<uint8>(JobColumns[mainJob - 1]) : 0 },
        { "subJob", rset->get<uint8>("sjob") },
        { "race", rset->get<uint16>("race") },
        { "face", rset->get<uint16>("face") },
        { "head", rset->get<uint16>("head") },
        { "body", rset->get<uint16>("body") },
        { "hands", rset->get<uint16>("hands") },
        { "legs", rset->get<uint16>("legs") },
        { "feet", rset->get<uint16>("feet") },
        { "main", rset->get<uint16>("main") },
        { "sub", rset->get<uint16>("sub") },
        { "nation", rset->get<uint8>("nation") },
        { "size", rset->get<uint8>("size") },
    };
}

auto sameName(const std::string& a, const std::string& b) -> bool
{
    return std::ranges::equal(a, b, [](unsigned char x, unsigned char y)
                              {
                                  return std::tolower(x) == std::tolower(y);
                              });
}

// The account a living character on this content id belongs to; 0: no such character there
auto ownerOf(const uint32 contentId, const uint32 charId) -> uint32
{
    const auto rset = must(db::preparedStmt("SELECT chars.accid FROM chars INNER JOIN chars_pol ON chars_pol.charid = chars.charid "
                                            "WHERE chars.charid = ? AND chars_pol.content_id = ? AND chars.accid <> 0 LIMIT 1",
                                            charId,
                                            contentId));
    return rset->next() ? rset->get<uint32>("accid") : 0;
}

// The next free charid that fits 16 bits; past 0xFFFF, the first gap. 0: none.
auto nextCharId() -> uint32
{
    const auto rset   = must(db::preparedStmt("SELECT COALESCE(MAX(charid), 0) + 1 AS `id` FROM chars WHERE charid <= ?", MaxCharId));
    uint32     charId = rset->next() ? rset->get<uint32>("id") : 1;
    if (charId <= MaxCharId)
    {
        return charId;
    }

    const auto gap = must(db::preparedStmt("SELECT MIN(c.charid) + 1 AS `id` FROM chars c "
                                           "WHERE c.charid < ? AND NOT EXISTS (SELECT 1 FROM chars n WHERE n.charid = c.charid + 1)",
                                           MaxCharId));
    if (gap->next() && !gap->isNull("id"))
    {
        return gap->get<uint32>("id");
    }
    return 0;
}

auto startZoneAllowed(const uint8 nation, const uint32 zone) -> bool
{
    static constexpr std::array<std::array<uint32, 3>, 3> zones = { {
        { 0xE6, 0xE7, 0xE8 }, // San d'Oria
        { 0xEA, 0xEB, 0xEC }, // Bastok
        { 0xEE, 0xF0, 0xF1 }, // Windurst
    } };
    return nation < zones.size() && std::ranges::find(zones[nation], zone) != zones[nation].end();
}

auto fromHex(const std::string& hex) -> std::optional<std::array<uint8, 20>>
{
    if (hex.size() != 40)
    {
        return std::nullopt;
    }
    std::array<uint8, 20> out{};
    for (size_t i = 0; i < out.size(); ++i)
    {
        const auto pair = hex.substr(i * 2, 2);
        if (!std::isxdigit(static_cast<unsigned char>(pair[0])) || !std::isxdigit(static_cast<unsigned char>(pair[1])))
        {
            return std::nullopt;
        }
        out[i] = static_cast<uint8>(std::stoul(pair, nullptr, 16));
    }
    return out;
}

auto listCharacters(const Hooks& /*hooks*/, const json& j) -> json
{
    const auto& requested = j.at("characters");
    if (!requested.is_array() || requested.size() > 64)
    {
        refuse(400, "characters must be a list of at most 64");
    }

    json characters = json::array();
    for (const auto& entry : requested)
    {
        characters.push_back(characterInfo(entry.at("contentId").get<uint32>(), entry.at("charId").get<uint32>()));
    }
    return { { "characters", characters } };
}

auto checkName(const Hooks& /*hooks*/, const json& j) -> json
{
    const auto name = j.at("name").get<std::string>();
    if (const auto reason = loginHelpers::validateCharacterName(name))
    {
        ShowWarningFmt("lobby_api: name <{}> refused: {}", name, *reason);
        return { { "error", ErrNameUnavailable } };
    }
    return { { "error", 0 } };
}

auto createCharacter(const Hooks& /*hooks*/, const json& j) -> json
{
    const auto contentId = j.at("contentId").get<uint32>();
    const auto polId     = j.at("polId").get<uint64>();
    const auto name      = j.at("name").get<std::string>();
    const auto race      = j.at("race").get<uint8>();
    const auto face      = j.at("face").get<uint8>();
    const auto size      = j.at("size").get<uint8>();
    const auto job       = j.at("job").get<uint8>();
    const auto nation    = j.at("nation").get<uint8>();
    const auto zone      = j.at("startZone").get<uint32>();

    if (contentId == 0 || polId == 0 || race < 1 || race > 8 || size > 2 || face > 15 || job < 1 || job > 6 || !startZoneAllowed(nation, zone))
    {
        refuse(400, fmt::format("invalid character for content id {}", contentId));
    }

    const auto accid = accountFor(polId);
    if (accountBarred(accid))
    {
        ShowWarningFmt("lobby_api: refused a character for content id {}: account {} (PlayOnline ID {}) is banned", contentId, accid, polIdText(polId));
        refuse(403, "the account is banned from this world", ErrLobbyServer);
    }

    // A content id holds one character. The lobby sends a create again when it never got the answer, and gets the
    // character it already made back.
    {
        const auto rset = must(db::preparedStmt("SELECT chars.charid, charname, accid FROM chars INNER JOIN chars_pol ON chars_pol.charid = chars.charid "
                                                "WHERE chars_pol.content_id = ? AND chars.accid <> 0 LIMIT 1",
                                                contentId));
        if (rset->next())
        {
            if (rset->get<uint32>("accid") == accid && sameName(rset->get<std::string>("charname"), name))
            {
                ShowInfoFmt("lobby_api: create of {} on content id {} repeated; it is character {}", name, contentId, rset->get<uint32>("charid"));
                return { { "charId", rset->get<uint32>("charid") } };
            }
            refuse(409, "content id already has a character");
        }
    }

    // Maintenance mode, character creation switched off, the name rules and the account's character limit
    if (const auto error = loginHelpers::characterCreationError(accid, name))
    {
        refuse(409, "this character cannot be made now", *error);
    }

    const auto charId = nextCharId();
    if (charId == 0)
    {
        ShowErrorFmt("lobby_api: content id {}: no free character id below 0x10000", contentId);
        refuse(507, "no free character id", ErrNameServer);
    }

    char_mini created{};
    name.copy(reinterpret_cast<char*>(created.m_name), sizeof(created.m_name) - 1);
    created.m_look.race = race;
    created.m_look.size = size;
    created.m_look.face = face;
    created.m_mjob      = job;
    created.m_nation    = static_cast<xi::Nation>(nation);
    created.m_zone      = static_cast<xi::ZoneId>(zone);

    const auto saved = db::transaction(
        [&]()
        {
            // A character that was deleted some other way may have left its content id behind
            must(db::preparedStmt("DELETE FROM chars_pol WHERE content_id = ?", contentId));

            if (loginHelpers::saveCharacter(accid, charId, &created) == -1)
            {
                throw std::runtime_error("could not save the character");
            }
            must(db::preparedStmt("INSERT INTO chars_pol(charid, content_id) VALUES(?, ?)", charId, contentId));
        });
    if (!saved)
    {
        refuse(500, "could not create the character", ErrNameServer);
    }

    ShowInfoFmt("lobby_api: created {} ({}) on content id {} of account {} (PlayOnline ID {})", name, charId, contentId, accid, polIdText(polId));
    return { { "charId", charId } };
}

auto renameCharacter(const Hooks& /*hooks*/, const json& j) -> json
{
    const auto contentId = j.at("contentId").get<uint32>();
    const auto charId    = j.at("charId").get<uint32>();
    const auto name      = j.at("name").get<std::string>();

    if (ownerOf(contentId, charId) == 0)
    {
        refuse(404, "no such character on that content id", ErrNameServer);
    }

    // Only a character flagged for a rename can take a new name
    {
        const auto rset = must(db::preparedStmt("SELECT COALESCE(`rename`, 0) AS `rename` FROM char_flags WHERE charid = ? LIMIT 1", charId));
        if (!rset->next() || rset->get<uint8>("rename") == 0)
        {
            refuse(409, "character is not flagged for a rename", ErrNameServer);
        }
    }

    if (const auto reason = loginHelpers::validateCharacterName(name))
    {
        ShowWarningFmt("lobby_api: rename of character {} to <{}> refused: {}", charId, name, *reason);
        refuse(409, "name unavailable", ErrNameUnavailable);
    }

    must(db::preparedStmt("UPDATE chars SET charname = ? WHERE charid = ?", name, charId));
    must(db::preparedStmt("UPDATE char_flags SET `rename` = 0 WHERE charid = ?", charId));
    ShowInfoFmt("lobby_api: renamed character {} to {}", charId, name);
    return json::object();
}

auto deleteCharacter(const Hooks& /*hooks*/, const json& j) -> json
{
    const auto contentId = j.at("contentId").get<uint32>();
    const auto charId    = j.at("charId").get<uint32>();

    if (!settings::get<bool>("login.CHARACTER_DELETION"))
    {
        refuse(403, "character deletion is switched off on this world", ErrLobbyServer);
    }

    const auto accid = ownerOf(contentId, charId);
    if (accid == 0)
    {
        refuse(404, "no such character on that content id");
    }

    // As xi_connect deletes: the row, and every char_* row, stay. accid 0 marks a deleted character,
    // original_accid the account it was on, so it can be given back.
    must(db::preparedStmt("UPDATE chars SET accid = 0, original_accid = ? WHERE charid = ? AND accid = ?", accid, charId, accid));
    must(db::preparedStmt("DELETE FROM chars_pol WHERE charid = ?", charId));
    must(db::preparedStmt("DELETE FROM accounts_sessions WHERE charid = ?", charId));
    ShowInfoFmt("lobby_api: deleted character {} of content id {} (account {})", charId, contentId, accid);
    return json::object();
}

// A session row means the character is in the world, once a zone-out the other map server never saw (client_port 0
// for over 2 minutes) has been cleared away.
auto isOnline(const uint32 charId) -> bool
{
    must(db::preparedStmt("DELETE FROM accounts_sessions WHERE charid = ? AND client_port = 0 AND last_zoneout_time <= SUBTIME(NOW(), '00:02:00')", charId));
    const auto rset = must(db::preparedStmt("SELECT COUNT(*) AS `n` FROM accounts_sessions WHERE charid = ?", charId));
    return !rset->next() || rset->get<uint32>("n") != 0;
}

auto online(const Hooks& /*hooks*/, const json& j) -> json
{
    const auto& charIds = j.at("charIds");
    if (!charIds.is_array() || charIds.size() > 64)
    {
        refuse(400, "charIds must be a list of at most 64");
    }

    bool any = false;
    for (const auto& charId : charIds)
    {
        any = isOnline(charId.get<uint32>()) || any;
    }
    return { { "online", any } };
}

auto enterWorld(const Hooks& hooks, const json& j) -> json
{
    const auto contentId  = j.at("contentId").get<uint32>();
    const auto charId     = j.at("charId").get<uint32>();
    const auto key        = fromHex(j.at("key").get<std::string>());
    const auto lobbyAddr  = j.at("serverAddr").get<uint32>();
    const auto lobbyPort  = j.at("serverPort").get<uint16>();
    const auto clientAddr = j.at("clientAddr").get<uint32>();
    const auto version    = j.at("clientVersion").get<std::string>();
    const auto expansions = j.at("clientExpansions").get<uint32>();
    const auto polId      = j.at("account").at("polId").get<uint64>();

    if (!key || contentId == 0 || polId == 0 || version.empty() || version.size() > 16)
    {
        refuse(400, "invalid session");
    }

    const auto accid = ownerOf(contentId, charId);
    if (accid == 0)
    {
        refuse(404, "character is not on that content id (deleted?)");
    }
    if (accid != accountOf(polId))
    {
        ShowWarningFmt("lobby_api: refused character {}: it is on account {}, not on PlayOnline ID {}'s", charId, accid, polIdText(polId));
        refuse(403, "character belongs to another account", ErrWorldServer);
    }
    if (accountBarred(accid))
    {
        ShowWarningFmt("lobby_api: refused character {}: account {} (PlayOnline ID {}) is banned", charId, accid, polIdText(polId));
        refuse(403, "the account is banned from this world", ErrLobbyServer);
    }

    // The map server of the character's zone, as xi_connect finds it
    uint32 zoneAddr = 0;
    uint16 zonePort = 0;
    auto   zoneId   = xi::ZoneId::Unknown;
    uint16 prevZone = 0;
    bool   isGM     = false;
    {
        const auto rset = must(db::preparedStmt("SELECT zoneip, zoneport, zoneid, pos_prevzone, gmlevel "
                                                "FROM zone_settings, chars "
                                                "WHERE IF(pos_zone = 0, zoneid = pos_prevzone, zoneid = pos_zone) AND charid = ? AND accid = ?",
                                                charId,
                                                accid));
        if (!rset->next())
        {
            ShowWarningFmt("lobby_api: no map server for character {}'s zone; check zone_settings", charId);
            refuse(503, "no map server for the character's zone", ErrWorldServer);
        }
        zoneAddr = str2ip(rset->get<std::string>("zoneip"));
        zonePort = rset->get<uint16>("zoneport");
        zoneId   = rset->get<xi::ZoneId>("zoneid");
        prevZone = rset->get<uint16>("pos_prevzone");
        isGM     = rset->get<uint16>("gmlevel") > 0;
    }
    if (zoneAddr == 0)
    {
        refuse(503, "no map server for the character's zone", ErrWorldServer);
    }

    // A zone-out the next map server never saw, over two minutes old, is a session nobody has
    must(db::preparedStmt("DELETE FROM accounts_sessions WHERE accid = ? AND client_port = 0 AND last_zoneout_time <= SUBTIME(NOW(), '00:02:00')", accid));

    // One character of an account in the world at a time. The lobby checks its other worlds itself.
    {
        const auto rset = must(db::preparedStmt("SELECT charid FROM accounts_sessions WHERE accid = ? LIMIT 1", accid));
        if (rset->next())
        {
            refuse(409, fmt::format("character {} of the account is still logged in", rset->get<uint32>("charid")), ErrAlreadyLoggedIn);
        }
    }

    // Maintenance mode and the login limit, with their exceptions, as xi_connect applies them
    {
        uint32 sessionCount = 0;
        if (const auto rset = must(db::preparedStmt("SELECT COUNT(client_addr) AS `n` FROM accounts_sessions WHERE client_addr = ?", clientAddr)); rset->next())
        {
            sessionCount = rset->get<uint32>("n");
        }

        bool excepted = false;
        if (const auto rset = must(db::preparedStmt("SELECT COUNT(*) AS `n` FROM ip_exceptions WHERE accid = ? AND exception > NOW()", accid)); rset->next())
        {
            excepted = rset->get<uint32>("n") != 0;
        }

        const auto loginLimit = settings::get<uint8>("login.LOGIN_LIMIT");
        if (loginLimit != 0 && sessionCount >= loginLimit && !excepted && !isGM)
        {
            ShowWarningFmt("lobby_api: account {} refused: {} already has {} session(s), the limit is {}", accid, ip2str(clientAddr), sessionCount, loginLimit);
            refuse(403, "too many sessions from this address", ErrLobbyServer);
        }
        if (settings::get<uint8>("login.MAINT_MODE") > 0 && !isGM)
        {
            refuse(503, "the world is in maintenance mode", ErrLobbyServer);
        }
    }

    if (loginHelpers::isZoneAtPlayerCap(zoneId, isGM))
    {
        ShowWarningFmt("lobby_api: zone {} at player cap, denying character {}", zoneId, charId);
        refuse(503, "the zone is full", ErrWorldFull);
    }

    // The session is for the map server of the character's zone, and the answer names it. A lobby that sends the
    // client to the address in its own settings instead (Project Crystal's does) has to have this one there.
    if (lobbyAddr != zoneAddr || lobbyPort != zonePort)
    {
        ShowInfoFmt("lobby_api: character {}'s zone is served at {}:{} (zone_settings); the lobby's settings name {}:{} for this world",
                    charId,
                    ip2str(zoneAddr),
                    zonePort,
                    ip2str(lobbyAddr),
                    lobbyPort);
    }

    if (prevZone == 0)
    {
        must(db::preparedStmt("UPDATE chars SET pos_prevzone = ? WHERE charid = ?", zoneId, charId));
    }

    uint8 sessionKey[20] = {};
    std::copy(key->begin(), key->end(), sessionKey);
    must(db::preparedStmt("INSERT INTO accounts_sessions(accid, charid, session_key, server_addr, server_port, client_addr, version_mismatch, client_version, client_expansions) "
                          "VALUES(?, ?, ?, ?, ?, ?, 0, ?, ?)",
                          accid,
                          charId,
                          sessionKey,
                          zoneAddr,
                          zonePort,
                          clientAddr,
                          version,
                          expansions));

    must(db::preparedStmt("UPDATE char_flags SET disconnecting = 0 WHERE charid = ?", charId));
    must(db::preparedStmt("UPDATE char_stats SET zoning = 2 WHERE charid = ?", charId));

    // The map server opens a pending session for the character, as it does for one xi_connect sends
    if (hooks.announceArrival)
    {
        hooks.announceArrival(charId, zoneId);
    }

    if (settings::get<bool>("login.LOG_USER_IP"))
    {
        db::preparedStmt("INSERT INTO account_ip_record(login_time, accid, charid, client_ip) VALUES(NOW(), ?, ?, ?)", accid, charId, ip2str(clientAddr));
    }

    ShowInfoFmt("lobby_api: character {} of account {} (PlayOnline ID {}) enters zone {} at {}:{} from {} with client {}",
                charId,
                accid,
                polIdText(polId),
                zoneId,
                ip2str(zoneAddr),
                zonePort,
                ip2str(clientAddr),
                version);
    return { { "serverAddr", zoneAddr }, { "serverPort", zonePort } };
}

// What the main thread hands back to the HTTP worker
struct Answer
{
    int  status = 500;
    json body   = json::object();
};

// Runs a handler for an authorized caller, on the main thread: a refusal becomes its status and JSON, a bad body
// a 400, anything else a 500
template <typename Fn>
auto handle(const std::shared_ptr<const Hooks>& hooks, Fn fn)
{
    return [hooks, fn](const httplib::Request& req, httplib::Response& res)
    {
        const auto key = settings::get<std::string>("network.LOBBY_API_KEY");
        if (key.empty())
        {
            res.status = 404;
            return;
        }
        if (!authorized(req, key))
        {
            ShowWarningFmt("lobby_api: {} sent no valid lobby key to {}", req.remote_addr, req.path);
            reply(res, 401, { { "error", 0 }, { "message", "unauthorized" } });
            return;
        }
        if (req.body.size() > MaxBodyBytes)
        {
            reply(res, 413, { { "error", 0 }, { "message", "body too large" } });
            return;
        }

        auto promise = std::make_shared<std::promise<Answer>>();
        auto future  = promise->get_future();
        hooks->postToMainThread(
            [promise, hooks, fn, body = req.body, path = req.path]()
            {
                Answer answer;
                try
                {
                    const auto j = json::parse(body);
                    if (!j.is_object())
                    {
                        refuse(400, "body is not an object");
                    }
                    answer.body   = fn(*hooks, j);
                    answer.status = 200;
                }
                catch (const Refusal& r)
                {
                    answer.status = r.status;
                    answer.body   = { { "error", r.error }, { "message", r.message } };
                }
                catch (const json::exception& e)
                {
                    answer.status = 400;
                    answer.body   = { { "error", 0 }, { "message", fmt::format("bad request: {}", e.what()) } };
                }
                catch (const std::exception& e)
                {
                    ShowErrorFmt("lobby_api: {} failed: {}", path, e.what());
                    answer.status = 500;
                    answer.body   = { { "error", ErrNameServer }, { "message", "database error" } };
                }
                promise->set_value(std::move(answer));
            });

        if (future.wait_for(MainThreadPatience) != std::future_status::ready)
        {
            ShowErrorFmt("lobby_api: {} got no answer from the main thread in time", req.path);
            reply(res, 503, { { "error", ErrWorldServer }, { "message", "the world is busy" } });
            return;
        }

        const auto answer = future.get();
        reply(res, answer.status, answer.body);
    };
}

} // namespace

void registerRoutes(httplib::Server& server, Hooks hooks)
{
    const auto shared = std::make_shared<const Hooks>(std::move(hooks));

    server.Post("/api/lobby/characters/list", handle(shared, listCharacters));
    server.Post("/api/lobby/characters/check-name", handle(shared, checkName));
    server.Post("/api/lobby/characters/create", handle(shared, createCharacter));
    server.Post("/api/lobby/characters/rename", handle(shared, renameCharacter));
    server.Post("/api/lobby/characters/delete", handle(shared, deleteCharacter));
    server.Post("/api/lobby/characters/online", handle(shared, online));
    server.Post("/api/lobby/sessions/enter", handle(shared, enterWorld));
}

} // namespace lobby_api
#endif
