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

#include "coop_passport.h"

#include "common/database.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <cstdio>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <regex>

namespace coop
{
namespace
{

using json = nlohmann::json;

constexpr int      FORMAT           = 2;
constexpr unsigned BOT_ACCOUNT_BASE = 21000000;
const char* const  AWAY_LOGIN       = "coopaway";

// Each table a character travels with, and how to read its rows. The
// columns come from the table itself, so the queries take them all.
struct Table
{
    const char* name;
    db::Query   select;
};

constexpr std::array<Table, 22> PASSPORT_TABLES = { {
    { "chars", "SELECT * FROM chars WHERE charid = ?" },
    { "char_stats", "SELECT * FROM char_stats WHERE charid = ?" },
    { "char_jobs", "SELECT * FROM char_jobs WHERE charid = ?" },
    { "char_exp", "SELECT * FROM char_exp WHERE charid = ?" },
    { "char_look", "SELECT * FROM char_look WHERE charid = ?" },
    { "char_profile", "SELECT * FROM char_profile WHERE charid = ?" },
    { "char_points", "SELECT * FROM char_points WHERE charid = ?" },
    { "char_storage", "SELECT * FROM char_storage WHERE charid = ?" },
    { "char_style", "SELECT * FROM char_style WHERE charid = ?" },
    { "char_unlocks", "SELECT * FROM char_unlocks WHERE charid = ?" },
    { "char_pet", "SELECT * FROM char_pet WHERE charid = ?" },
    { "char_history", "SELECT * FROM char_history WHERE charid = ?" },
    { "char_inventory", "SELECT * FROM char_inventory WHERE charid = ?" },
    { "char_equip", "SELECT * FROM char_equip WHERE charid = ?" },
    { "char_equip_saved", "SELECT * FROM char_equip_saved WHERE charid = ?" },
    { "char_skills", "SELECT * FROM char_skills WHERE charid = ?" },
    { "char_spells", "SELECT * FROM char_spells WHERE charid = ?" },
    { "char_merit", "SELECT * FROM char_merit WHERE charid = ?" },
    { "char_vars", "SELECT * FROM char_vars WHERE charid = ?" },
    { "char_effects", "SELECT * FROM char_effects WHERE charid = ?" },
    { "char_recast", "SELECT * FROM char_recast WHERE charid = ?" },
    { "char_job_points", "SELECT * FROM char_job_points WHERE charid = ?" },
} };

constexpr std::array<Table, 4> SQUAD_TABLES = { {
    { "squad_mate", "SELECT * FROM squad_mate WHERE charid = ?" },
    { "squad_job", "SELECT * FROM squad_job WHERE squad_id IN (SELECT id FROM squad_mate WHERE charid = ?)" },
    { "squad_equip", "SELECT * FROM squad_equip WHERE squad_id IN (SELECT id FROM squad_mate WHERE charid = ?)" },
    { "squad_unlock", "SELECT * FROM squad_unlock WHERE charid = ?" },
} };

constexpr std::array<const char*, 4> CHARS_SKIP = { "charid", "accid", "original_accid", "gmlevel" };

// Rows that belong to one world and stay at home (pp._read).
constexpr std::array<int, 3>         LS_ITEMS           = { 513, 514, 515 };
constexpr std::array<int, 2>         LINK_SLOTS         = { 16, 17 };
constexpr std::array<const char*, 4> WORLD_VAR_PREFIXES = { "[Bots]", "[Bot]", "COOP_", "[YELL]" };

constexpr std::array<const char*, 23> JOBS = { "", "WAR", "MNK", "WHM", "BLM", "RDM", "THF", "PLD", "DRK", "BST", "BRD", "RNG", "SAM", "NIN", "DRG", "SMN", "BLU", "COR", "PUP", "DNC", "SCH", "GEO", "RUN" };

struct Column
{
    std::string name;
    std::string type;
};

auto columns(const char* table) -> std::vector<Column>
{
    std::vector<Column> cols;
    const auto          rset = db::preparedStmt("SELECT name, type FROM pragma_table_info(?) ORDER BY cid", std::string(table));
    while (rset && rset->next())
    {
        auto type = rset->get<std::string>("type");
        std::transform(type.begin(), type.end(), type.begin(), [](unsigned char c)
                       {
                           return static_cast<char>(std::tolower(c));
                       });
        cols.push_back({ rset->get<std::string>("name"), type });
    }
    return cols;
}

auto travels(const char* table, const std::string& col) -> bool
{
    if (std::string(table) == "chars")
    {
        return std::find(CHARS_SKIP.begin(), CHARS_SKIP.end(), col) == CHARS_SKIP.end();
    }
    return col != "charid";
}

auto base64(const std::string& data) -> std::string
{
    static const char* digits = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    std::string        out;
    size_t             i = 0;
    for (; i + 2 < data.size(); i += 3)
    {
        const unsigned n = (uint8_t)data[i] << 16 | (uint8_t)data[i + 1] << 8 | (uint8_t)data[i + 2];
        out += { digits[n >> 18], digits[n >> 12 & 63], digits[n >> 6 & 63], digits[n & 63] };
    }
    if (i + 1 == data.size())
    {
        const unsigned n = (uint8_t)data[i] << 16;
        out += { digits[n >> 18], digits[n >> 12 & 63], '=', '=' };
    }
    else if (i + 2 == data.size())
    {
        const unsigned n = (uint8_t)data[i] << 16 | (uint8_t)data[i + 1] << 8;
        out += { digits[n >> 18], digits[n >> 12 & 63], digits[n >> 6 & 63], '=' };
    }
    return out;
}

// pp._enc. SQLite keeps dates as text, where MariaDB has a kind of its own
// for them, so text in that shape travels as a date.
auto encode(const db::ResultSet& rset, const Column& col) -> json
{
    static const std::regex dateTime(R"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)");
    static const std::regex date(R"(\d{4}-\d\d-\d\d)");

    if (rset.isNull(col.name))
    {
        return nullptr;
    }
    if (col.type.find("blob") != std::string::npos)
    {
        return { { "b", base64(rset.getBlobBytes(col.name)) } };
    }
    if (col.type.find("int") != std::string::npos)
    {
        return rset.get<int64>(col.name);
    }
    if (col.type.find("real") != std::string::npos || col.type.find("floa") != std::string::npos ||
        col.type.find("doub") != std::string::npos)
    {
        return rset.get<double>(col.name);
    }
    auto text = rset.get<std::string>(col.name);
    if (std::regex_match(text, dateTime))
    {
        return { { "t", text } };
    }
    if (std::regex_match(text, date))
    {
        return { { "d", text } };
    }
    return text;
}

// A row stays at home when it belongs to this world only.
auto stays(const char* table, const json& cols, const json& row) -> bool
{
    const auto at = [&](const char* name) -> const json*
    {
        const auto it = std::find(cols.begin(), cols.end(), name);
        return it == cols.end() ? nullptr : &row[it - cols.begin()];
    };
    const std::string name = table;
    if (name == "char_inventory")
    {
        const auto* item = at("itemId");
        return item && item->is_number() && std::find(LS_ITEMS.begin(), LS_ITEMS.end(), item->get<int>()) != LS_ITEMS.end();
    }
    if (name == "char_equip")
    {
        const auto* slot = at("equipslotid");
        return slot && slot->is_number() && std::find(LINK_SLOTS.begin(), LINK_SLOTS.end(), slot->get<int>()) != LINK_SLOTS.end();
    }
    if (name == "char_vars")
    {
        const auto* var = at("varname");
        if (!var || !var->is_string())
        {
            return false;
        }
        const auto text = var->get<std::string>();
        return std::any_of(WORLD_VAR_PREFIXES.begin(), WORLD_VAR_PREFIXES.end(), [&](const char* prefix)
                           {
                               return text.rfind(prefix, 0) == 0;
                           });
    }
    return false;
}

auto readTable(const Table& table, unsigned charid, bool squad) -> json
{
    std::vector<Column> cols;
    json                names = json::array();
    for (const auto& col : columns(table.name))
    {
        if (squad ? col.name != "charid" : travels(table.name, col.name))
        {
            cols.push_back(col);
            names.push_back(col.name);
        }
    }
    json       rows = json::array();
    const auto rset = db::preparedStmt(db::selected(table.select), charid);
    if (!rset)
    {
        throw Error("The character could not be read.", "check");
    }
    while (rset->next())
    {
        json row = json::array();
        for (const auto& col : cols)
        {
            row.push_back(encode(*rset, col));
        }
        if (squad || !stays(table.name, names, row))
        {
            rows.push_back(std::move(row));
        }
    }
    return { { "cols", names }, { "rows", rows } };
}

// The squad's tables, or null when this world has none (pp.squad_layout).
auto squadLayout() -> json
{
    json squad = json::object();
    for (const auto& table : SQUAD_TABLES)
    {
        json cols = json::array();
        for (const auto& col : columns(table.name))
        {
            if (col.name != "charid")
            {
                cols.push_back(col.name);
            }
        }
        if (cols.empty())
        {
            return json::object();
        }
        squad[table.name] = cols;
    }
    const auto has = [&](const char* table, const char* col)
    {
        const auto& cols = squad[table];
        return std::find(cols.begin(), cols.end(), col) != cols.end();
    };
    if (!has("squad_mate", "id") || !has("squad_mate", "slot") || !has("squad_mate", "name") ||
        !has("squad_job", "squad_id") || !has("squad_equip", "squad_id"))
    {
        return json::object();
    }
    return squad;
}

auto cell(const json& tables, const char* table, const char* col) -> json
{
    if (!tables.contains(table))
    {
        return nullptr;
    }
    const auto& block = tables[table];
    const auto& cols  = block["cols"];
    const auto  it    = std::find(cols.begin(), cols.end(), col);
    if (block["rows"].empty() || it == cols.end())
    {
        return nullptr;
    }
    return block["rows"][0][it - cols.begin()];
}

auto number(const json& value) -> int64
{
    return value.is_number() ? value.get<int64>() : 0;
}

auto jobName(const json& value) -> std::string
{
    const auto job = number(value);
    return job >= 0 && job < static_cast<int64>(JOBS.size()) ? JOBS[job] : "?";
}

// pp.summary and pp.squad_summary: what the host shows of a visitor.
auto summary(const json& tables, const json& squad) -> json
{
    int64       gil   = 0;
    int64       items = 0;
    const auto& inv   = tables["char_inventory"];
    const auto  item  = std::find(inv["cols"].begin(), inv["cols"].end(), "itemId") - inv["cols"].begin();
    const auto  qty   = std::find(inv["cols"].begin(), inv["cols"].end(), "quantity") - inv["cols"].begin();
    for (const auto& row : inv["rows"])
    {
        if (item >= static_cast<long>(row.size()) || qty >= static_cast<long>(row.size()))
        {
            break;
        }
        if (number(row[item]) == 65535)
        {
            gil += number(row[qty]);
        }
        else
        {
            ++items;
        }
    }
    json mates = json::array();
    if (squad.is_object() && squad.contains("squad_mate"))
    {
        const auto index = [](const json& block, const char* col) -> long
        {
            const auto& cols = block["cols"];
            const auto  it   = std::find(cols.begin(), cols.end(), col);
            return it == cols.end() ? -1 : it - cols.begin();
        };
        const auto&       mate = squad["squad_mate"];
        const auto&       job  = squad["squad_job"];
        const long        slot = index(mate, "slot");
        const long        name = index(mate, "name");
        const long        id   = index(mate, "id");
        const long        mjob = index(mate, "mjob");
        const long        jid  = index(job, "squad_id");
        const long        jjob = index(job, "job");
        const long        jlvl = index(job, "level");
        std::vector<json> rows(mate["rows"].begin(), mate["rows"].end());
        std::sort(rows.begin(), rows.end(), [&](const json& a, const json& b)
                  {
                      return number(a[slot]) < number(b[slot]);
                  });
        for (const auto& row : rows)
        {
            const auto main  = mjob >= 0 ? number(row[mjob]) : 0;
            int64      level = 1;
            if (jid >= 0 && jjob >= 0 && jlvl >= 0)
            {
                for (const auto& j : job["rows"])
                {
                    if (j[jid] == row[id] && number(j[jjob]) == main && number(j[jlvl]) > 0)
                    {
                        level = number(j[jlvl]);
                    }
                }
            }
            mates.push_back({ { "slot", number(row[slot]) }, { "name", row[name] }, { "job", jobName(main) }, { "level", level } });
        }
    }
    return { { "job", jobName(cell(tables, "char_stats", "mjob")) },
             { "level", number(cell(tables, "char_stats", "mlvl")) },
             { "gil", gil },
             { "items", items },
             { "playtime", number(cell(tables, "chars", "playtime")) },
             { "squad", mates } };
}

auto crc32(const std::string& data) -> uint32_t
{
    uint32_t crc = 0xFFFFFFFF;
    for (const unsigned char c : data)
    {
        crc ^= c;
        for (int k = 0; k < 8; ++k)
        {
            crc = crc & 1 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
        }
    }
    return ~crc;
}

void put16(Bytes& out, uint32_t v)
{
    out.push_back(v & 0xFF);
    out.push_back(v >> 8 & 0xFF);
}

void put32(Bytes& out, uint32_t v)
{
    put16(out, v & 0xFFFF);
    put16(out, v >> 16);
}

// pp.pack: a zip with passport.json in it. Stored, not deflated: the 3DS
// has no deflate, and any zip reader takes both.
auto pack(const std::string& text) -> Bytes
{
    const std::string name = "passport.json";
    const auto        crc  = crc32(text);
    const auto        size = static_cast<uint32_t>(text.size());
    Bytes             out;
    const auto        header = [&](bool central)
    {
        put32(out, central ? 0x02014B50 : 0x04034B50);
        if (central)
        {
            put16(out, 20);
        }
        put16(out, 20);
        put16(out, 0x0800); // UTF-8 name
        put16(out, 0);      // stored
        put16(out, 0);
        put16(out, 0x21); // 1980-01-01
        put32(out, crc);
        put32(out, size);
        put32(out, size);
        put16(out, static_cast<uint32_t>(name.size()));
        put16(out, 0);
        if (central)
        {
            put16(out, 0);
            put16(out, 0);
            put16(out, 0);
            put32(out, 0);
            put32(out, 0); // the local header's offset
        }
        out.insert(out.end(), name.begin(), name.end());
    };
    header(false);
    out.insert(out.end(), text.begin(), text.end());
    const auto central = static_cast<uint32_t>(out.size());
    header(true);
    const auto centralSize = static_cast<uint32_t>(out.size()) - central;
    put32(out, 0x06054B50);
    put16(out, 0);
    put16(out, 0);
    put16(out, 1);
    put16(out, 1);
    put32(out, centralSize);
    put32(out, central);
    put16(out, 0);
    return out;
}

void ensureTables()
{
    db::preparedStmt("CREATE TABLE IF NOT EXISTS coop_meta (k TEXT NOT NULL PRIMARY KEY, v TEXT NOT NULL)");
    db::preparedStmt("CREATE TABLE IF NOT EXISTS coop_away (charid INTEGER NOT NULL PRIMARY KEY, accid INTEGER NOT NULL, "
                     "nonce TEXT NOT NULL, generation INTEGER NOT NULL DEFAULT 1, state TEXT NOT NULL DEFAULT 'away', "
                     "host TEXT NOT NULL, since TEXT NOT NULL, updated TEXT NOT NULL, squad INTEGER NOT NULL DEFAULT 0)");
}

// pp.away_account: the locked account that holds characters while they
// are away.
auto awayAccount() -> unsigned
{
    const auto rset = db::preparedStmt("SELECT id FROM accounts WHERE login = ? LIMIT 1", std::string(AWAY_LOGIN));
    if (rset && rset->next())
    {
        return rset->get<unsigned>("id");
    }
    unsigned accid = 900;
    while (true)
    {
        const auto used = db::preparedStmt("SELECT 1 FROM accounts WHERE id = ?", accid);
        if (!used || used->rowsCount() == 0)
        {
            break;
        }
        if (++accid >= 1000)
        {
            throw Error("Could not make the account that keeps travelling characters safe.", "check");
        }
    }
    if (!db::preparedStmt("INSERT INTO accounts (id, login, password, timecreate, timelastmodify, status, priv) "
                          "VALUES (?, ?, ?, NOW(), NOW(), 0, 1)",
                          accid,
                          std::string(AWAY_LOGIN),
                          "!" + randomHex(24)))
    {
        throw Error("Could not make the account that keeps travelling characters safe.", "check");
    }
    return accid;
}

} // namespace

auto randomHex(size_t bytes) -> std::string
{
    Bytes data(bytes);
    xi_local_random(data.data(), data.size());
    return hex(data.data(), data.size());
}

auto fromHex(const std::string& text) -> Bytes
{
    Bytes out;
    for (size_t i = 0; i + 1 < text.size(); i += 2)
    {
        out.push_back(static_cast<uint8_t>(std::stoi(text.substr(i, 2), nullptr, 16)));
    }
    return out;
}

auto guestKey(const std::string& secret, const std::string& guestId) -> std::string
{
    const std::string text = "guest|" + guestId;
    const auto        mac  = hmacSha256(fromHex(secret), Bytes(text.begin(), text.end()));
    return hex(mac.data(), mac.size());
}

auto guestPassword(const std::string& gkey) -> std::string
{
    static const char* digits = "abcdefghijklmnopqrstuvwxyz234567";
    const std::string  text   = "game-password";
    const auto         mac    = hmacSha256(fromHex(gkey), Bytes(text.begin(), text.end()));
    std::string        out;
    unsigned           bits = 0;
    int                have = 0;
    for (const auto b : mac)
    {
        bits = bits << 8 | b;
        have += 8;
        while (have >= 5 && out.size() < 16)
        {
            out.push_back(digits[bits >> (have - 5) & 31]);
            have -= 5;
        }
    }
    return out;
}

namespace
{

auto isHex(const std::string& text, size_t size) -> bool
{
    return text.size() == size && std::all_of(text.begin(), text.end(), [](char ch)
                                              {
                                                  return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f');
                                              });
}

} // namespace

auto identity() -> std::string
{
    const std::string path = "coop/identity";
    std::string       found;
    {
        std::ifstream file(path);
        std::getline(file, found);
    }
    while (!found.empty() && std::isspace((unsigned char)found.back()))
    {
        found.pop_back();
    }
    if (isHex(found, 64))
    {
        return found;
    }
    std::error_code ec;
    std::filesystem::create_directories("coop", ec);
    if (std::filesystem::exists(path, ec))
    {
        // An unreadable one is kept beside the new one, never thrown away.
        std::filesystem::rename(path, path + ".damaged-" + std::to_string(std::time(nullptr)), ec);
    }
    const auto made = randomHex(32);
    {
        std::ofstream file(path + ".part", std::ios::trunc);
        file << made << "\n";
        file.flush();
        if (!file)
        {
            throw Error("This card could not keep its identity (coop/identity).");
        }
    }
    std::filesystem::rename(path + ".part", path, ec);
    if (ec)
    {
        throw Error("This card could not keep its identity (coop/identity).");
    }
    return made;
}

auto worldKeys(const std::string& secret, const std::string& pin) -> VisitorKeys
{
    if (!isHex(secret, 64) || pin.empty())
    {
        throw Error("This card has no identity for that world.");
    }
    const auto who = fromHex(secret);
    const auto mac = [&](const std::string& what)
    {
        const std::string text = what + pin;
        const auto        d    = hmacSha256(who, Bytes(text.begin(), text.end()));
        return hex(d.data(), d.size());
    };
    return { mac("xifo-visitor-id|").substr(0, 32), mac("xifo-visitor-key|") };
}

auto schemaSignature() -> std::string
{
    json layout = json::object();
    for (const auto& table : PASSPORT_TABLES)
    {
        json cols = json::array();
        for (const auto& col : columns(table.name))
        {
            if (travels(table.name, col.name))
            {
                cols.push_back(col.name);
            }
        }
        if (!cols.empty())
        {
            layout[table.name] = cols;
        }
    }
    const auto text   = json::array({ layout, squadLayout() }).dump(-1, ' ', true);
    const auto digest = sha256(reinterpret_cast<const uint8_t*>(text.data()), text.size());
    return hex(digest.data(), digest.size()).substr(0, 24);
}

auto worldIdentity() -> World
{
    ensureTables();
    auto rset = db::preparedStmt("SELECT v FROM coop_meta WHERE k = 'world_id'");
    if (!rset || !rset->next())
    {
        db::preparedStmt("INSERT INTO coop_meta (k, v) VALUES ('world_id', ?)", randomHex(12));
        rset = db::preparedStmt("SELECT v FROM coop_meta WHERE k = 'world_id'");
        if (!rset || !rset->next())
        {
            throw Error("This world could not keep its name.", "check");
        }
    }
    World      world{ rset->get<std::string>("v"), "A 3DS world" };
    const auto name = db::preparedStmt("SELECT v FROM coop_meta WHERE k = 'world_name'");
    if (name && name->next())
    {
        world.name = name->get<std::string>("v");
    }
    return world;
}

auto depart(unsigned charid, const json& host, const json& versions) -> Bytes
{
    const auto world = worldIdentity();
    const auto who   = db::preparedStmt("SELECT accid, charname FROM chars WHERE charid = ?", charid);
    if (!who || !who->next())
    {
        throw Error("That character does not exist here.", "check");
    }
    const auto accid = who->get<unsigned>("accid");
    const auto name  = who->get<std::string>("charname");
    if (accid >= BOT_ACCOUNT_BASE)
    {
        throw Error("Bot players cannot travel.", "check");
    }
    const auto away = db::preparedStmt("SELECT 1 FROM coop_away WHERE charid = ? AND state = 'away'", charid);
    if (away && away->rowsCount() != 0)
    {
        throw Error(name + " is already visiting another world.", "check");
    }
    const auto playing = db::preparedStmt("SELECT 1 FROM accounts_sessions WHERE charid = ? LIMIT 1", charid);
    if (playing && playing->rowsCount() != 0)
    {
        throw Error(name + " is in the game right now. Log out first.", "check");
    }

    json tables = json::object();
    for (const auto& table : PASSPORT_TABLES)
    {
        tables[table.name] = readTable(table, charid, false);
    }
    if (tables["chars"]["rows"].size() != 1)
    {
        throw Error("That character does not exist here.", "check");
    }
    json squad = nullptr;
    if (!squadLayout().empty())
    {
        squad = json::object();
        for (const auto& table : SQUAD_TABLES)
        {
            squad[table.name] = readTable(table, charid, true);
        }
    }
    const auto nonce    = randomHex(16);
    json       passport = {
        { "format", FORMAT },
        { "kind", "visit" },
        { "name", name },
        { "world", { { "id", world.id }, { "name", world.name } } },
        { "home", { { "world", world.id }, { "charid", charid } } },
        { "nonce", nonce },
        { "generation", 1 },
        { "schema", schemaSignature() },
        { "made", static_cast<int64>(std::time(nullptr)) },
        { "versions", versions },
        { "stamps", json::array() },
        { "summary", summary(tables, squad) },
        { "tables", std::move(tables) },
        { "squad", std::move(squad) },
    };
    auto zip = pack(passport.dump(-1, ' ', false, json::error_handler_t::replace));
    passport = nullptr;

    const bool hasSquad = !squadLayout().empty();
    const bool ok       = db::transaction([&]()
                                          {
                                        if (!db::preparedStmt("REPLACE INTO coop_away (charid, accid, nonce, generation, state, host, since, updated, squad) "
                                                              "VALUES (?, ?, ?, 1, 'away', ?, NOW(), NOW(), ?)",
                                                              charid,
                                                              accid,
                                                              nonce,
                                                              host.dump(),
                                                              hasSquad ? 1 : 0))
                                        {
                                            throw Error("The character could not be locked for the trip.", "check");
                                        }
                                        if (!db::preparedStmt("UPDATE chars SET accid = ? WHERE charid = ?", awayAccount(), charid))
                                        {
                                            throw Error("The character could not be locked for the trip.", "check");
                                        }
                                          });
    if (!ok)
    {
        throw Error("The character could not be locked for the trip.", "check");
    }
    return zip;
}

void updateAway(unsigned charid, const json& host)
{
    db::preparedStmt("UPDATE coop_away SET host = ?, updated = NOW() WHERE charid = ? AND state = 'away'", host.dump(), charid);
}

auto takeBack(unsigned charid) -> std::string
{
    ensureTables();
    const auto away = db::preparedStmt("SELECT accid, state FROM coop_away WHERE charid = ?", charid);
    const auto who  = db::preparedStmt("SELECT charname FROM chars WHERE charid = ?", charid);
    if (!away || !away->next() || !who || !who->next())
    {
        throw Error("That character is not away.", "check");
    }
    if (away->get<std::string>("state") == "away")
    {
        const auto accid = away->get<unsigned>("accid");
        const bool ok    = db::transaction([&]()
                                           {
                                            if (!db::preparedStmt("UPDATE chars SET accid = ? WHERE charid = ?", accid, charid) ||
                                                !db::preparedStmt("UPDATE coop_away SET state = 'home', updated = NOW() WHERE charid = ?", charid))
                                            {
                                                throw Error("The character could not be unlocked.", "check");
                                            }
                                           });
        if (!ok)
        {
            throw Error("The character could not be unlocked.", "check");
        }
    }
    return who->get<std::string>("charname");
}

auto awayList(unsigned accid) -> std::vector<Away>
{
    ensureTables();
    std::vector<Away> out;
    const auto        rset = db::preparedStmt("SELECT a.charid, c.charname, a.host FROM coop_away a JOIN chars c ON c.charid = a.charid "
                                              "WHERE a.state = 'away' AND a.accid = ? ORDER BY a.since",
                                              accid);
    while (rset && rset->next())
    {
        auto host = json::parse(rset->get<std::string>("host"), nullptr, false);
        out.push_back({ rset->get<unsigned>("charid"), rset->get<std::string>("charname"), host.is_object() ? host : json::object() });
    }
    return out;
}

auto ownCharacterIds() -> json
{
    json       ids  = json::array();
    const auto rset = db::preparedStmt("SELECT charid FROM chars WHERE accid < ? ORDER BY charid LIMIT 200", BOT_ACCOUNT_BASE);
    while (rset && rset->next())
    {
        ids.push_back(rset->get<unsigned>("charid"));
    }
    return ids;
}

} // namespace coop
