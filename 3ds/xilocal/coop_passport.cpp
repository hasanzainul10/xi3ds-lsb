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
#include <map>
#include <optional>
#include <regex>
#include <set>

#include <zlib.h>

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

// full: the rows that stay at home too, for a backup.
auto readTable(const Table& table, unsigned charid, bool squad, bool full = false) -> json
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
        if (squad || full || !stays(table.name, names, row))
        {
            rows.push_back(std::move(row));
        }
    }
    return { { "cols", names }, { "rows", rows } };
}

// pp.local_layout: the columns of each table a character travels with.
auto localLayout() -> json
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
    return layout;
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

namespace
{

auto signature(const json& layout, const json& squad) -> std::string
{
    const auto text   = json::array({ layout, squad }).dump(-1, ' ', true);
    const auto digest = sha256(reinterpret_cast<const uint8_t*>(text.data()), text.size());
    return hex(digest.data(), digest.size()).substr(0, 24);
}

} // namespace

auto schemaSignature() -> std::string
{
    return signature(localLayout(), squadLayout());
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

// ----- coming home (pp.come_home, for a visit to an open world) -----

namespace
{

constexpr size_t OPEN_PASSPORT_BYTES = 8 << 20;
constexpr size_t MAX_ROWS            = 20000;
constexpr size_t MAX_MATES           = 24;
constexpr int64  GAOL                = 131;

constexpr std::array<std::pair<int64, const char*>, 5> CONTAINERS = {
    { { 0, "inventory" }, { 1, "safe" }, { 5, "satchel" }, { 6, "sack" }, { 7, "case" } }
};
constexpr std::array<const char*, 4> NOT_MATE_VARS = { "SQUAD_FOODU_", "SQUAD_FOODX_", "SQUAD_FOODD_", "SQUAD_BLUB_" };

auto damaged() -> Error
{
    return Error("That passport is damaged.", "check");
}

auto get16(const Bytes& b, size_t at) -> uint32_t
{
    if (at + 2 > b.size())
    {
        throw damaged();
    }
    return b[at] | b[at + 1] << 8;
}

auto get32(const Bytes& b, size_t at) -> uint32_t
{
    return get16(b, at) | get16(b, at + 2) << 16;
}

auto inflateRaw(const uint8_t* in, size_t packed, size_t size) -> std::string
{
    std::string out(size, '\0');
    z_stream    zs{};
    if (inflateInit2(&zs, -MAX_WBITS) != Z_OK)
    {
        throw damaged();
    }
    zs.next_in       = const_cast<Bytef*>(in);
    zs.avail_in      = static_cast<uInt>(packed);
    zs.next_out      = reinterpret_cast<Bytef*>(out.data());
    zs.avail_out     = static_cast<uInt>(size);
    const bool whole = inflate(&zs, Z_FINISH) == Z_STREAM_END && zs.total_out == size;
    inflateEnd(&zs);
    if (!whole)
    {
        throw damaged();
    }
    return out;
}

// passport.json out of a zip, stored or deflated, as Python's zipfile makes
// it.
auto unzip(const Bytes& zip, size_t limit) -> std::string
{
    if (zip.size() < 22)
    {
        throw damaged();
    }
    size_t       end  = zip.size() - 22;
    const size_t stop = end > 65535 ? end - 65535 : 0;
    while (get32(zip, end) != 0x06054B50)
    {
        if (end == stop)
        {
            throw damaged();
        }
        --end;
    }
    size_t at = get32(zip, end + 16);
    for (auto count = get16(zip, end + 10); count > 0; --count)
    {
        if (get32(zip, at) != 0x02014B50)
        {
            throw damaged();
        }
        const auto   method = get16(zip, at + 10);
        const auto   crc    = get32(zip, at + 16);
        const size_t packed = get32(zip, at + 20);
        const size_t size   = get32(zip, at + 24);
        const size_t length = get16(zip, at + 28);
        const size_t local  = get32(zip, at + 42);
        if (at + 46 + length > zip.size())
        {
            throw damaged();
        }
        const std::string name(zip.begin() + at + 46, zip.begin() + at + 46 + length);
        at += 46 + length + get16(zip, at + 30) + get16(zip, at + 32);
        if (name != "passport.json")
        {
            continue;
        }
        if (size > limit)
        {
            throw Error("That passport is too big.", "check");
        }
        if (get32(zip, local) != 0x04034B50)
        {
            throw damaged();
        }
        const size_t data = local + 30 + get16(zip, local + 26) + get16(zip, local + 28);
        if (data + packed > zip.size())
        {
            throw damaged();
        }
        std::string text;
        if (method == 0 && packed == size)
        {
            text.assign(zip.begin() + data, zip.begin() + data + packed);
        }
        else if (method == 8)
        {
            text = inflateRaw(zip.data() + data, packed, size);
        }
        else
        {
            throw damaged();
        }
        if (crc32(text) != crc)
        {
            throw damaged();
        }
        return text;
    }
    throw damaged();
}

auto unbase64(const std::string& text) -> std::optional<std::string>
{
    if (text.size() % 4 != 0)
    {
        return std::nullopt;
    }
    std::string out;
    unsigned    bits = 0;
    int         have = 0;
    for (size_t i = 0; i < text.size(); ++i)
    {
        const char c = text[i];
        if (c == '=')
        {
            // Padding only ends the text.
            if (i + 2 < text.size() || (i + 1 < text.size() && text[i + 1] != '='))
            {
                return std::nullopt;
            }
            break;
        }
        int v = -1;
        if (c >= 'A' && c <= 'Z')
        {
            v = c - 'A';
        }
        else if (c >= 'a' && c <= 'z')
        {
            v = c - 'a' + 26;
        }
        else if (c >= '0' && c <= '9')
        {
            v = c - '0' + 52;
        }
        else if (c == '+')
        {
            v = 62;
        }
        else if (c == '/')
        {
            v = 63;
        }
        else
        {
            return std::nullopt;
        }
        bits = (bits << 6 | v) & 0xFFFFFF;
        have += 6;
        if (have >= 8)
        {
            have -= 8;
            out.push_back(static_cast<char>(bits >> have & 0xFF));
        }
    }
    return out;
}

// pp._dec: a passport's value as the database takes it.
auto dec(const json& v) -> db::BoundValue
{
    if (v.is_null())
    {
        return std::monostate{};
    }
    if (v.is_number_unsigned())
    {
        const auto u = v.get<uint64>();
        if (u > static_cast<uint64>(INT64_MAX))
        {
            return u;
        }
        return static_cast<int64>(u);
    }
    if (v.is_number_integer())
    {
        return v.get<int64>();
    }
    if (v.is_number_float())
    {
        return v.get<double>();
    }
    if (v.is_string())
    {
        return v.get<std::string>();
    }
    if (v.is_object() && v.size() == 1)
    {
        if (v.contains("b") && v["b"].is_string())
        {
            if (const auto data = unbase64(v["b"].get<std::string>()))
            {
                return std::make_shared<db::BlobWrapper>(data->data(), data->size());
            }
        }
        for (const char* key : { "t", "d", "n" })
        {
            if (v.contains(key) && v[key].is_string())
            {
                return v[key].get<std::string>();
            }
        }
        if (v.contains("s") && v["s"].is_number())
        {
            return v["s"].get<double>();
        }
    }
    throw Error("That passport is damaged.", "bad");
}

auto run(const std::string& sql, const std::vector<db::BoundValue>& params) -> std::unique_ptr<db::ResultSet>
{
    auto rset = db::getDatabase().execute(db::Query::runtime(sql), params);
    if (!rset)
    {
        throw Error("The character could not be put back.", "check");
    }
    return rset;
}

auto quote(const std::string& name) -> std::string
{
    return "`" + name + "`";
}

// A row into a table: with the character's id first, unless charid is 0.
void insertRow(const std::string& table, const json& cols, const json& row, int64 charid, const char* verb = "INSERT")
{
    std::string                 names;
    std::string                 marks;
    std::vector<db::BoundValue> params;
    if (charid)
    {
        names = "`charid`";
        marks = "?";
        params.emplace_back(charid);
    }
    for (size_t i = 0; i < cols.size(); ++i)
    {
        names += (names.empty() ? "" : ", ") + quote(cols[i].get<std::string>());
        marks += marks.empty() ? "?" : ", ?";
        params.push_back(dec(row[i]));
    }
    run(std::string(verb) + " INTO " + quote(table) + " (" + names + ") VALUES (" + marks + ")", params);
}

auto at(const json& cols, const char* name) -> long
{
    const auto it = std::find(cols.begin(), cols.end(), name);
    return it == cols.end() ? -1 : it - cols.begin();
}

auto isWorldVar(const std::string& name) -> bool
{
    return std::any_of(WORLD_VAR_PREFIXES.begin(), WORLD_VAR_PREFIXES.end(), [&](const char* prefix)
                       {
                           return name.rfind(prefix, 0) == 0;
                       });
}

// pp._mate_var: a setting of one mate follows its mate's number here, and
// goes when that mate is gone.
auto mateVar(const std::string& name, const std::map<int64, int64>& mates) -> std::optional<std::string>
{
    static const std::regex mateVar(R"(^(SQUAD_[A-Z_]*_|\[HC\]RS(?:Jobs|First|Look|Grants|Prev))(\d+)((?:_\d+)?)$)");
    std::smatch             found;
    const bool              notMate = std::any_of(NOT_MATE_VARS.begin(), NOT_MATE_VARS.end(), [&](const char* prefix)
                                                  {
                                         return name.rfind(prefix, 0) == 0;
                                                  });
    if (notMate || !std::regex_match(name, found, mateVar))
    {
        return name;
    }
    const auto it = mates.find(std::stoll(found[2].str()));
    if (it == mates.end())
    {
        return std::nullopt;
    }
    return found[1].str() + std::to_string(it->second) + found[3].str();
}

// pp._travel_rows: a table's rows less what never comes from another world.
auto travelRows(const std::string& table, const json& block, const std::map<int64, int64>& mates) -> json
{
    const auto&           cols = block["cols"];
    json                  rows = json::array();
    std::set<std::string> seen;
    const long            var = at(cols, "varname");
    for (const auto& row : block["rows"])
    {
        if (table == "char_vars" && var >= 0)
        {
            if (!row[var].is_string() || isWorldVar(row[var].get<std::string>()))
            {
                continue;
            }
            const auto name = mateVar(row[var].get<std::string>(), mates);
            if (!name || !seen.insert(*name).second)
            {
                continue;
            }
            auto renamed = row;
            renamed[var] = *name;
            rows.push_back(std::move(renamed));
        }
        else if (!stays(table.c_str(), cols, row))
        {
            rows.push_back(row);
        }
    }
    return rows;
}

void checkBlock(const json& block, const json& cols)
{
    if (!block.is_object() || block.value("cols", json()) != cols || !block.contains("rows") || !block["rows"].is_array() ||
        block["rows"].size() > MAX_ROWS)
    {
        throw Error("That passport was made by another version of XI: Forever Offline.", "check");
    }
    for (const auto& row : block["rows"])
    {
        if (!row.is_array() || row.size() != cols.size())
        {
            throw damaged();
        }
    }
}

// pp._check_tables and _check_squad: the passport has this world's tables
// and columns, in a shape the rest can trust.
void checkTables(const json& passport, const json& layout, const json& squad)
{
    if (!passport.contains("schema") || passport["schema"] != signature(layout, squad))
    {
        throw Error("That passport was made by another version of XI: Forever Offline.", "check");
    }
    const auto& tables = passport["tables"];
    if (tables.size() != layout.size())
    {
        throw Error("That passport was made by another version of XI: Forever Offline.", "check");
    }
    for (const auto& [name, cols] : layout.items())
    {
        if (!tables.contains(name))
        {
            throw Error("That passport was made by another version of XI: Forever Offline.", "check");
        }
        checkBlock(tables[name], cols);
    }
    if (tables["chars"]["rows"].size() != 1)
    {
        throw damaged();
    }
    const auto& theirs = passport.contains("squad") ? passport["squad"] : json();
    if (!theirs.is_object() || theirs.size() != squad.size())
    {
        throw Error("That passport was made by another version of XI: Forever Offline.", "check");
    }
    for (const auto& [name, cols] : squad.items())
    {
        if (!theirs.contains(name))
        {
            throw Error("That passport was made by another version of XI: Forever Offline.", "check");
        }
        checkBlock(theirs[name], cols);
    }
    const auto& mates = theirs["squad_mate"];
    const long  id    = at(mates["cols"], "id");
    const long  slot  = at(mates["cols"], "slot");
    const long  name  = at(mates["cols"], "name");
    if (mates["rows"].size() > MAX_MATES)
    {
        throw damaged();
    }
    std::set<int64>         ids;
    std::set<int64>         slots;
    static const std::regex letters("[A-Za-z]{1,15}");
    for (const auto& row : mates["rows"])
    {
        if (!row[id].is_number_integer() || !row[slot].is_number_integer() || !row[name].is_string() ||
            row[id].get<int64>() < 1 || row[slot].get<int64>() < 1 || row[slot].get<int64>() > 255 ||
            !ids.insert(row[id].get<int64>()).second || !slots.insert(row[slot].get<int64>()).second ||
            !std::regex_match(row[name].get<std::string>(), letters))
        {
            throw damaged();
        }
    }
}

auto isInteger(const json& v) -> bool
{
    return v.is_number_integer() || v.is_number_unsigned();
}

// One value against its column on the card, which keeps only SQLite's
// kinds. The kit's MariaDB sizes are kept here for the columns that need
// them.
auto fits(const std::string& table, const Column& col, const json& v) -> bool
{
    static const std::regex dateTime(R"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)");
    static const std::regex date(R"(\d{4}-\d\d-\d\d)");
    if (v.is_null())
    {
        return true;
    }
    if (col.type.find("int") != std::string::npos)
    {
        if (!isInteger(v))
        {
            return false;
        }
        const bool wide = table == "chars" && (col.name == "settings" || col.name == "chatfilters_1" || col.name == "chatfilters_2");
        if (v.is_number_unsigned())
        {
            return wide || v.get<uint64>() <= 0xFFFFFFFFULL;
        }
        const auto n = v.get<int64>();
        return wide ? n >= 0 : n >= -2147483648LL && n <= 0xFFFFFFFFLL;
    }
    if (col.type.find("blob") != std::string::npos)
    {
        if (!v.is_object() || v.size() != 1 || !v.contains("b") || !v["b"].is_string())
        {
            return false;
        }
        const auto data = unbase64(v["b"].get<std::string>());
        return data && data->size() <= 65535;
    }
    if (col.type.find("real") != std::string::npos || col.type.find("floa") != std::string::npos ||
        col.type.find("doub") != std::string::npos)
    {
        return v.is_number() && std::isfinite(v.get<double>()) && std::fabs(v.get<double>()) < 1e30;
    }
    if (v.is_object() && v.size() == 1)
    {
        if (v.contains("t") && v["t"].is_string())
        {
            return std::regex_match(v["t"].get<std::string>(), dateTime);
        }
        if (v.contains("d") && v["d"].is_string())
        {
            return std::regex_match(v["d"].get<std::string>(), date);
        }
        return false;
    }
    if (!v.is_string())
    {
        return false;
    }
    const auto   text = v.get<std::string>();
    const size_t most = col.name == "charname" ? 15 : col.name == "signature" ? 20
                                                  : col.name == "varname"     ? 64
                                                                              : 255;
    return text.size() <= most && std::none_of(text.begin(), text.end(), [](unsigned char c)
                                               {
                                                   return c < 0x20 || c == 0x7F;
                                               });
}

auto rowLimit(const std::string& table) -> size_t
{
    if (table == "char_inventory" || table == "char_spells")
    {
        return 1500;
    }
    if (table == "char_vars")
    {
        return 5000;
    }
    if (table == "char_effects")
    {
        return 200;
    }
    return MAX_ROWS;
}

// pp.inspect_passport: every value of a stranger's passport is one this
// world can take.
void inspect(const json& passport, const std::string& who)
{
    const auto bad = [&](const std::string& why)
    {
        return Error(who + " cannot be taken in: " + why + ".", "bad");
    };
    const auto blocks = [&](const json& group, bool squad)
    {
        for (const auto& [table, block] : group.items())
        {
            if (block["rows"].size() > rowLimit(table))
            {
                throw bad("it carries too much in " + table);
            }
            std::map<std::string, Column> local;
            for (auto& col : columns(table.c_str()))
            {
                local[col.name] = col;
            }
            const auto& cols = block["cols"];
            for (const auto& row : block["rows"])
            {
                for (size_t i = 0; i < cols.size(); ++i)
                {
                    const auto name = cols[i].get<std::string>();
                    if (!fits(squad ? std::string() : table, local[name], row[i]))
                    {
                        throw bad("a value in " + table + "." + name + " does not fit");
                    }
                }
            }
        }
    };
    const auto& tables = passport["tables"];
    blocks(tables, false);
    blocks(passport["squad"], true);

    const auto range = [&](const json& value, int64 low, int64 high, const char* what)
    {
        const auto n = number(value);
        if (!value.is_number() || n < low || n > high)
        {
            throw bad(std::string("its ") + what + " is out of range");
        }
    };

    std::set<int64> zones;
    const auto      zs = db::preparedStmt("SELECT zoneid FROM zone_settings");
    while (zs && zs->next())
    {
        zones.insert(zs->get<int64>("zoneid"));
    }
    for (const char* col : { "pos_zone", "pos_prevzone", "home_zone" })
    {
        const auto zone = cell(tables, "chars", col);
        if (!zone.is_null() && (!zone.is_number() || (number(zone) != 0 && !zones.count(number(zone)))))
        {
            throw bad("it stands in a zone this world does not have");
        }
    }
    if (!cell(tables, "chars", "nation").is_null())
    {
        range(cell(tables, "chars", "nation"), 0, 2, "nation");
    }
    range(cell(tables, "char_stats", "mjob"), 1, 22, "job");
    range(cell(tables, "char_stats", "sjob"), 0, 22, "support job");
    range(cell(tables, "char_stats", "mlvl"), 1, 99, "level");
    range(cell(tables, "char_stats", "slvl"), 0, 99, "support level");
    for (const auto& col : tables["char_jobs"]["cols"])
    {
        auto upper = col.get<std::string>();
        std::transform(upper.begin(), upper.end(), upper.begin(), [](unsigned char c)
                       {
                           return static_cast<char>(std::toupper(c));
                       });
        if (!upper.empty() && std::find(JOBS.begin(), JOBS.end(), upper) != JOBS.end())
        {
            range(cell(tables, "char_jobs", col.get<std::string>().c_str()), 0, 99, "job level");
        }
    }
    range(cell(tables, "char_look", "race"), 1, 8, "race");
    range(cell(tables, "char_look", "face"), 0, 15, "face");
    range(cell(tables, "char_look", "size"), 0, 2, "size");
    for (const auto& row : tables["char_storage"]["rows"])
    {
        for (const auto& value : row)
        {
            if (value.is_number())
            {
                range(value, 0, 80, "bag size");
            }
        }
    }

    const auto&                       inv  = tables["char_inventory"];
    const long                        loc  = at(inv["cols"], "location");
    const long                        slot = at(inv["cols"], "slot");
    const long                        item = at(inv["cols"], "itemId");
    std::set<std::pair<int64, int64>> places;
    std::set<int64>                   items;
    for (const auto& row : inv["rows"])
    {
        range(row[loc], 0, 17, "bag");
        range(row[slot], 0, 80, "bag slot");
        if (!places.insert({ number(row[loc]), number(row[slot]) }).second)
        {
            throw bad("two of its things share a bag slot");
        }
        if (!isInteger(row[item]))
        {
            throw bad("one of its things is not an item");
        }
        items.insert(number(row[item]));
    }
    for (const auto id : items)
    {
        const auto known = db::preparedStmt("SELECT 1 FROM item_basic WHERE itemid = ?", id);
        if (!known || known->rowsCount() == 0)
        {
            throw bad("it carries an item this world does not know (item " + std::to_string(id) + "); leave it at home");
        }
    }
    const auto&     equip = tables["char_equip"];
    std::set<int64> worn;
    for (const auto& row : equip["rows"])
    {
        range(row[at(equip["cols"], "equipslotid")], 0, 17, "equipment slot");
        range(row[at(equip["cols"], "containerid")], 0, 17, "equipment bag");
        range(row[at(equip["cols"], "slotid")], 0, 80, "equipment bag slot");
        if (!worn.insert(number(row[at(equip["cols"], "equipslotid")])).second)
        {
            throw bad("it wears two things in one slot");
        }
    }
    std::set<std::string> vars;
    const auto&           cv = tables["char_vars"];
    for (const auto& row : cv["rows"])
    {
        const auto& name = row[at(cv["cols"], "varname")];
        if (!name.is_string() || !vars.insert(name.get<std::string>()).second)
        {
            throw bad("its settings are damaged");
        }
    }

    const auto& mate = passport["squad"]["squad_mate"];
    for (const auto& row : mate["rows"])
    {
        for (const char* col : { "mjob", "sjob" })
        {
            if (at(mate["cols"], col) >= 0)
            {
                range(row[at(mate["cols"], col)], 0, 22, "squad member's job");
            }
        }
        if (at(mate["cols"], "race") >= 0)
        {
            range(row[at(mate["cols"], "race")], 0, 8, "squad member's race");
        }
        if (at(mate["cols"], "face") >= 0)
        {
            range(row[at(mate["cols"], "face")], 0, 15, "squad member's face");
        }
    }
    const auto& job = passport["squad"]["squad_job"];
    if (at(job["cols"], "level") >= 0)
    {
        for (const auto& row : job["rows"])
        {
            range(row[at(job["cols"], "level")], 0, 99, "squad member's level");
        }
    }
}

// pp._out_of_gaol: a character handed back in jail is put at its home
// point. Returns true when it was moved.
auto outOfGaol(json& passport, const std::string& who) -> bool
{
    auto&       block = passport["tables"]["chars"];
    const auto& cols  = block["cols"];
    auto&       row   = block["rows"][0];
    const long  zone  = at(cols, "pos_zone");
    const long  prev  = at(cols, "pos_prevzone");
    const long  home  = at(cols, "home_zone");
    if (zone < 0)
    {
        return false;
    }
    const bool inHouse = number(row[zone]) == 0 && prev >= 0;
    if (number(row[zone]) != GAOL && !(inHouse && number(row[prev]) == GAOL))
    {
        return false;
    }
    if (home < 0 || row[home].is_null() || number(row[home]) == 0 || number(row[home]) == GAOL)
    {
        throw Error(who + " cannot be taken in: it is in jail and has no home point to go to.", "bad");
    }
    row[zone]                                                         = row[home];
    constexpr std::array<std::pair<const char*, const char*>, 4> HOME = {
        { { "pos_rot", "home_rot" }, { "pos_x", "home_x" }, { "pos_y", "home_y" }, { "pos_z", "home_z" } }
    };
    for (const auto& [here, there] : HOME)
    {
        if (at(cols, here) >= 0 && at(cols, there) >= 0)
        {
            row[at(cols, here)] = row[at(cols, there)];
        }
    }
    if (prev >= 0)
    {
        row[prev] = row[home];
    }
    return true;
}

// pp._put_squad with keep_ids: a mate in a slot it has here keeps its
// number here, so what knows it by number is unchanged. Returns
// {a mate's number in the passport: its number here}.
auto putSquad(int64 charid, const json& theirs) -> std::map<int64, int64>
{
    const auto& mates = theirs["squad_mate"];
    const auto& mcols = mates["cols"];
    const long  idi   = at(mcols, "id");
    const long  sloti = at(mcols, "slot");

    std::map<int64, int64> here;
    const auto             rset = db::preparedStmt("SELECT id, slot FROM squad_mate WHERE charid = ?", charid);
    while (rset && rset->next())
    {
        here[rset->get<int64>("slot")] = rset->get<int64>("id");
    }
    std::set<int64> coming;
    for (const auto& row : mates["rows"])
    {
        coming.insert(number(row[sloti]));
    }
    for (const auto& [slot, id] : here)
    {
        if (!coming.count(slot))
        {
            run("DELETE FROM squad_equip WHERE squad_id = ?", { id });
            run("DELETE FROM squad_job WHERE squad_id = ?", { id });
            run("DELETE FROM squad_mate WHERE id = ?", { id });
        }
    }
    std::set<std::string> mine;
    for (const auto& col : columns("squad_mate"))
    {
        mine.insert(col.name);
    }
    std::vector<json> rows(mates["rows"].begin(), mates["rows"].end());
    std::sort(rows.begin(), rows.end(), [&](const json& a, const json& b)
              {
                  return number(a[sloti]) < number(b[sloti]);
              });
    std::map<int64, int64> mapping;
    for (const auto& row : rows)
    {
        const auto slot = number(row[sloti]);
        json       cols = json::array();
        json       vals = json::array();
        for (size_t i = 0; i < mcols.size(); ++i)
        {
            const auto  name  = mcols[i].get<std::string>();
            const auto& v     = row[i];
            const bool  noUid = name == "uid" && (v.is_null() || v == "" || v == 0);
            if (name != "id" && mine.count(name) && !noUid)
            {
                cols.push_back(name);
                vals.push_back(v);
            }
        }
        const auto found = here.find(slot);
        if (found != here.end() && coming.count(slot))
        {
            std::string                 sets;
            std::vector<db::BoundValue> params;
            for (size_t i = 0; i < cols.size(); ++i)
            {
                if (cols[i] != "slot")
                {
                    sets += (sets.empty() ? "" : ", ") + quote(cols[i].get<std::string>()) + " = ?";
                    params.push_back(dec(vals[i]));
                }
            }
            params.emplace_back(found->second);
            run("UPDATE squad_mate SET " + sets + " WHERE id = ?", params);
            mapping[number(row[idi])] = found->second;
        }
        else
        {
            insertRow("squad_mate", cols, vals, charid);
            const auto made = db::preparedStmt("SELECT id FROM squad_mate WHERE charid = ? AND slot = ?", charid, slot);
            if (!made || !made->next())
            {
                throw Error("The character could not be put back.", "check");
            }
            mapping[number(row[idi])] = made->get<int64>("id");
        }
    }
    for (const char* table : { "squad_job", "squad_equip" })
    {
        const auto& block = theirs[table];
        const long  si    = at(block["cols"], "squad_id");
        for (const auto& mate : mapping)
        {
            run(std::string("DELETE FROM ") + table + " WHERE squad_id = ?", { mate.second });
        }
        for (auto row : block["rows"])
        {
            const auto to = mapping.find(number(row[si]));
            if (row[si].is_number() && to != mapping.end())
            {
                row[si] = to->second;
                insertRow(table, block["cols"], row, 0);
            }
        }
    }
    run("DELETE FROM squad_unlock WHERE charid = ?", { charid });
    const auto& unlock = theirs["squad_unlock"];
    for (const auto& row : unlock["rows"])
    {
        insertRow("squad_unlock", unlock["cols"], row, charid, "INSERT IGNORE");
    }
    return mapping;
}

// The rows of a table that stay at home, read in the passport's shape.
auto keptRows(const char* table, const json& cols, db::Query query, const std::vector<int>& values, int64 charid) -> json
{
    std::map<std::string, Column> local;
    for (auto& col : columns(table))
    {
        local[col.name] = col;
    }
    json       rows = json::array();
    const auto rset = db::preparedStmt(db::selected(query), charid, values[0], values[1], values[2]);
    while (rset && rset->next())
    {
        json row = json::array();
        for (const auto& col : cols)
        {
            row.push_back(encode(*rset, local[col.get<std::string>()]));
        }
        rows.push_back(std::move(row));
    }
    return rows;
}

// pp._put_back_kept: linkshell items stayed home. Each goes back to its own
// slot when that is free, else to the first free slot of a bag. Returns how
// many found no room.
auto putBackKept(int64 charid, const json& layout, const json& items, const json& links, const json& tables) -> int
{
    std::set<std::pair<int64, int64>> used;
    const auto                        rset = db::preparedStmt("SELECT location, slot FROM char_inventory WHERE charid = ?", charid);
    while (rset && rset->next())
    {
        used.insert({ rset->get<int64>("location"), rset->get<int64>("slot") });
    }
    std::map<int64, int64> sizes;
    for (const auto& [location, column] : CONTAINERS)
    {
        sizes[location] = std::clamp<int64>(number(cell(tables, "char_storage", column)), 0, 80);
    }
    const auto& icols    = layout["char_inventory"];
    const auto& ecols    = layout["char_equip"];
    const long  loci     = at(icols, "location");
    const long  sloti    = at(icols, "slot");
    int         homeless = 0;
    for (auto row : items)
    {
        const auto                             location = number(row[loci]);
        const auto                             slot     = number(row[sloti]);
        std::optional<std::pair<int64, int64>> target;
        if (!used.count({ location, slot }))
        {
            target = { location, slot };
        }
        else
        {
            std::vector<int64> order{ location };
            for (const auto& [where, column] : CONTAINERS)
            {
                if (where != location)
                {
                    order.push_back(where);
                }
            }
            for (const auto where : order)
            {
                for (int64 candidate = 1; !target && candidate <= sizes[where]; ++candidate)
                {
                    if (!used.count({ where, candidate }))
                    {
                        target = { where, candidate };
                    }
                }
                if (target)
                {
                    break;
                }
            }
        }
        if (!target)
        {
            ++homeless;
            continue;
        }
        used.insert(*target);
        row[loci]  = target->first;
        row[sloti] = target->second;
        insertRow("char_inventory", icols, row, charid);
        if (*target != std::pair{ location, slot })
        {
            continue;
        }
        for (const auto& link : links)
        {
            if (number(link[at(ecols, "slotid")]) == slot && number(link[at(ecols, "containerid")]) == location)
            {
                insertRow("char_equip", ecols, link, charid);
            }
        }
    }
    return homeless;
}

// pp._replace_rows: the passport's rows in place of the character's here,
// keeping what belongs to this world. Returns notes for the player.
auto replaceRows(int64 charid, const json& layout, const json& tables, int64 accid, const std::map<int64, int64>& mates) -> json
{
    json       notes = json::array();
    const auto items = keptRows("char_inventory", layout["char_inventory"], "SELECT * FROM char_inventory WHERE charid = ? AND itemId IN (?, ?, ?)", { LS_ITEMS[0], LS_ITEMS[1], LS_ITEMS[2] }, charid);
    const auto links = keptRows("char_equip", layout["char_equip"], "SELECT * FROM char_equip WHERE charid = ? AND equipslotid IN (?, ?, ?)", { LINK_SLOTS[0], LINK_SLOTS[1], LINK_SLOTS[1] }, charid);
    for (const auto& [table, cols] : layout.items())
    {
        if (table == "chars")
        {
            continue;
        }
        if (table == "char_vars")
        {
            std::vector<std::string> gone;
            const auto               rset = db::preparedStmt("SELECT varname FROM char_vars WHERE charid = ?", charid);
            while (rset && rset->next())
            {
                const auto name = rset->get<std::string>("varname");
                if (!isWorldVar(name))
                {
                    gone.push_back(name);
                }
            }
            for (const auto& name : gone)
            {
                run("DELETE FROM char_vars WHERE charid = ? AND varname = ?", { charid, name });
            }
        }
        else
        {
            run("DELETE FROM " + quote(table) + " WHERE charid = ?", { charid });
        }
        for (const auto& row : travelRows(table, tables[table], mates))
        {
            insertRow(table, cols, row, charid);
        }
    }
    const auto&                 cols = layout["chars"];
    const auto&                 row  = tables["chars"]["rows"][0];
    std::string                 sets;
    std::vector<db::BoundValue> params;
    for (size_t i = 0; i < cols.size(); ++i)
    {
        if (cols[i] != "charname")
        {
            sets += quote(cols[i].get<std::string>()) + " = ?, ";
            params.push_back(dec(row[i]));
        }
    }
    params.emplace_back(accid);
    params.emplace_back(charid);
    run("UPDATE chars SET " + sets + "`accid` = ? WHERE charid = ?", params);
    if (at(layout["char_stats"], "zoning") >= 0)
    {
        run("UPDATE char_stats SET zoning = 0 WHERE charid = ?", { charid });
    }
    const auto homeless = putBackKept(charid, layout, items, links, tables);
    if (homeless)
    {
        notes.push_back(std::to_string(homeless) + " linkshell item(s) had no free bag slot to go back to and were left out.");
    }
    return notes;
}

auto field(const json& obj, const char* key) -> json
{
    return obj.is_object() && obj.contains(key) ? obj[key] : json();
}

// pp.difference: what the visit changed, for the welcome home.
auto difference(const json& before, const json& after) -> json
{
    const bool            same = field(after, "job") == field(before, "job");
    json                  out  = { { "job", field(after, "job") },
                                   { "level", field(after, "level") },
                                   { "levels", same ? number(field(after, "level")) - number(field(before, "level")) : 0 },
                                   { "gil", number(field(after, "gil")) - number(field(before, "gil")) },
                                   { "items", number(field(after, "items")) - number(field(before, "items")) },
                                   { "mates", json::array() } };
    std::map<int64, json> was;
    for (const auto& mate : field(before, "squad"))
    {
        was[number(field(mate, "slot"))] = mate;
    }
    const auto squad = field(after, "squad");
    if (!squad.is_array())
    {
        return out;
    }
    for (auto mate : squad)
    {
        if (!mate.is_object())
        {
            continue;
        }
        const auto old = was.find(number(field(mate, "slot")));
        if (old == was.end())
        {
            mate["gained"] = 0;
            mate["new"]    = true;
            out["mates"].push_back(mate);
        }
        else if (field(old->second, "job") == field(mate, "job") && number(field(mate, "level")) > number(field(old->second, "level")))
        {
            mate["gained"] = number(field(mate, "level")) - number(field(old->second, "level"));
            mate["new"]    = false;
            out["mates"].push_back(mate);
        }
    }
    return out;
}

void backup(const std::string& name, const World& world, int64 charid, const json& tables, const json& squad, const std::string& schema)
{
    char       when[32];
    const auto now = std::time(nullptr);
    std::strftime(when, sizeof(when), "%Y%m%d-%H%M%S", std::localtime(&now));
    const json      passport = { { "format", FORMAT },
                                 { "kind", "backup" },
                                 { "name", name },
                                 { "world", { { "id", world.id }, { "name", world.name } } },
                                 { "home", { { "world", world.id }, { "charid", charid } } },
                                 { "schema", schema },
                                 { "made", static_cast<int64>(now) },
                                 { "tables", tables },
                                 { "squad", squad } };
    const auto      zip      = pack(passport.dump(-1, ' ', false, json::error_handler_t::replace));
    std::error_code ec;
    std::filesystem::create_directories("coop/backups", ec);
    const auto    path = "coop/backups/home-" + name + "-" + when + ".zip";
    std::ofstream file(path, std::ios::binary | std::ios::trunc);
    file.write(reinterpret_cast<const char*>(zip.data()), static_cast<std::streamsize>(zip.size()));
    file.flush();
    if (!file)
    {
        throw Error("The character could not be backed up before coming home.", "check");
    }
}

} // namespace

auto comeHome(const Bytes& zip) -> json
{
    auto                    passport = json::parse(unzip(zip, OPEN_PASSPORT_BYTES), nullptr, false);
    static const std::regex letters("[A-Za-z]{3,15}");
    if (!passport.is_object() || !passport.contains("tables") || !passport["tables"].is_object() ||
        !passport.contains("name") || !passport["name"].is_string() ||
        !std::regex_match(passport["name"].get<std::string>(), letters))
    {
        throw damaged();
    }
    const auto world = worldIdentity();
    const auto home  = field(passport, "home");
    const auto kind  = field(passport, "kind");
    if ((kind != "return" && kind != "checkpoint") || field(home, "world") != world.id || !isInteger(field(home, "charid")))
    {
        throw Error("That passport does not belong to a character of this world.", "check");
    }
    const auto charid = number(field(home, "charid"));
    const auto away   = db::preparedStmt("SELECT accid, nonce, state, squad FROM coop_away WHERE charid = ?", charid);
    if (!away || !away->next() || field(passport, "nonce") != away->get<std::string>("nonce"))
    {
        throw Error("That passport is from an older visit and cannot be used any more.", "check");
    }
    const auto who = db::preparedStmt("SELECT charname FROM chars WHERE charid = ?", charid);
    if (!who || !who->next())
    {
        throw Error("That character does not exist here any more.", "check");
    }
    const auto name = who->get<std::string>("charname");
    if (away->get<std::string>("state") != "away")
    {
        return { { "name", name }, { "already", true }, { "changes", json::object() }, { "notes", json::array() }, { "summary", field(passport, "summary") } };
    }
    // Every visit from the card took the squad along.
    if (!away->get<int64>("squad") || field(passport, "format") != FORMAT)
    {
        throw Error("That passport was made by another version of XI: Forever Offline.", "check");
    }
    const auto accid  = away->get<int64>("accid");
    const auto layout = localLayout();
    const auto squad  = squadLayout();
    bool       freed  = false;
    try
    {
        checkTables(passport, layout, squad);
        inspect(passport, passport["name"].get<std::string>());
        freed = outOfGaol(passport, passport["name"].get<std::string>());
    }
    catch (const json::exception&)
    {
        throw Error(passport["name"].get<std::string>() + " cannot be taken in: its passport is damaged.", "bad");
    }

    json beforeTables = json::object();
    for (const auto& table : PASSPORT_TABLES)
    {
        if (layout.contains(table.name))
        {
            beforeTables[table.name] = readTable(table, static_cast<unsigned>(charid), false, true);
        }
    }
    json beforeSquad = json::object();
    for (const auto& table : SQUAD_TABLES)
    {
        beforeSquad[table.name] = readTable(table, static_cast<unsigned>(charid), true);
    }
    const auto before = summary(beforeTables, beforeSquad);
    backup(name, world, charid, beforeTables, beforeSquad, signature(layout, squad));
    beforeTables = nullptr;
    beforeSquad  = nullptr;

    json       notes;
    const auto generation = number(field(passport, "generation"));
    const bool ok         = db::transaction([&]()
                                            {
                                        const auto mates = putSquad(charid, passport["squad"]);
                                        notes            = replaceRows(charid, layout, passport["tables"], accid, mates);
                                        run("UPDATE coop_away SET state = 'home', generation = ?, updated = NOW() WHERE charid = ?",
                                            { generation, charid });
                                            });
    if (!ok)
    {
        throw Error("The character could not be put back. Nothing was changed.", "check");
    }
    if (freed)
    {
        notes.push_back(name + " came back from that world's jail and was put at its home point.");
    }
    return { { "name", name },
             { "already", false },
             { "changes", difference(before, field(passport, "summary")) },
             { "notes", notes },
             { "summary", field(passport, "summary") },
             { "stamps", field(passport, "stamps") } };
}

} // namespace coop
