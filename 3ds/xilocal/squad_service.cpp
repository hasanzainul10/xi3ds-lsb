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

// The Forever Offline service of the 3DS's offline server: the Squad and
// Hardcore pages the client shows. On a PC, the kit's launcher does this
// work, and xi-on-anything's tools/forever_offline_menu.py serves it to the
// 3DS. Here the server in the 3DS answers on the same port, so the client
// asks it the same way.
//
// One JSON object a line in, one JSON line back. Every request but "hello"
// carries the account's name and password. The rules are the launcher's
// (launcher_squad.py and launcher_hardcore.py in the kit). Co-op and world
// bots are not on the 3DS, so neither are their requests.
//
// It runs on the map's main thread, so a request and the map never touch
// the database at the same time.

#include "squad_service.h"

#include "coop_net.h"
#include "coop_passport.h"

#include "common/database.h"
#include "common/logging.h"
#include "common/scheduler/scheduler.h"
#include "common/scheduler/task_utils.h"
#include "common/settings.h"

#include <asio/as_tuple.hpp>
#include <asio/steady_timer.hpp>
#include <asio/ts/internet.hpp>
#include <asio/use_awaitable.hpp>
#include <asio/write.hpp>
#include <bcrypt/BCrypt.hpp>
#include <nlohmann/json.hpp>

#include <pthread.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cctype>
#include <chrono>
#include <cstdio>
#include <ctime>
#include <exception>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iterator>
#include <map>
#include <random>
#include <regex>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace
{

using json = nlohmann::json;
using namespace std::chrono_literals;

constexpr unsigned short PORT = 54290;
constexpr int            VERSION = 1;
// The oldest client this service serves (xifo.h's XIFO_VERSION).
constexpr int    MIN_APP  = 1;
constexpr size_t MAX_LINE = 4096;

constexpr std::array<const char*, 22> JOBS = { "WAR", "MNK", "WHM", "BLM", "RDM", "THF", "PLD", "DRK",
                                               "BST", "BRD", "RNG", "SAM", "NIN", "DRG", "SMN", "BLU",
                                               "COR", "PUP", "DNC", "SCH", "GEO", "RUN" };
// The optional jobs, each pair open only while its switch in main.lua is on.
constexpr int FIRST_OPTIONAL_JOB = 19;
// char_jobs' columns, in job order.
constexpr std::array<const char*, 22> JOB_COLUMNS = { "war", "mnk", "whm", "blm", "rdm", "thf", "pld", "drk",
                                                      "bst", "brd", "rng", "sam", "nin", "drg", "smn", "blu",
                                                      "cor", "pup", "dnc", "sch", "geo", "run" };
constexpr std::array<const char*, 5> ROLES = { "auto", "tank", "damage", "healer", "support" };
constexpr std::array<const char*, 3> MODES = { "balanced", "aggressive", "conserve" };
// By [HC]Mode: 5 is not a mode, 6 is Era.
constexpr std::array<const char*, 7> HC_MODES = { "", "Iron", "Steel", "Silver", "Randomized", "", "Era" };
constexpr int                        HC_ERA   = 6;
constexpr std::array<const char*, 9> RACES = { "", "Hume", "Hume", "Elvaan", "Elvaan", "Tarutaru", "Tarutaru", "Mithra", "Galka" };
constexpr std::array<const char*, 3> NATIONS = { "San d'Oria", "Bastok", "Windurst" };
constexpr std::array<std::array<int, 3>, 3> START_ZONES = { { { 230, 231, 232 }, { 234, 235, 236 }, { 238, 240, 241 } } };

// squad.lua's numbers.
constexpr int MAX_SLOTS          = 18;
constexpr int MAX_LEVEL          = 75;
constexpr int NEW_MATE_MAX_LEVEL = 12;
constexpr int SUB_UNLOCK_LEVEL   = 18;
// Characters from here up are bots (login_helpers.cpp).
constexpr unsigned CHAR_ID_LIMIT = 16000000;
constexpr unsigned BOT_ACCOUNT_BASE = 21000000;
// A fallen Silver character is deleted after this many days.
constexpr long LOCK_DAYS = 7;

// The pending list hardcore.lua reads at each sign-in.
const char* const PENDING_FILE = "modules/custom/lua/hardcore_pending.lua";

struct Refused : std::runtime_error
{
    using std::runtime_error::runtime_error;
};

auto jobName(int job) -> std::string
{
    return job >= 1 && job <= static_cast<int>(JOBS.size()) ? JOBS[job - 1] : "";
}

auto intOf(const json& req, const char* key, int fallback = 0) -> int
{
    const auto it = req.find(key);
    if (it == req.end())
    {
        return fallback;
    }
    if (it->is_number_integer())
    {
        return it->get<int>();
    }
    if (it->is_string())
    {
        try
        {
            return std::stoi(it->get<std::string>());
        }
        catch (const std::exception&)
        {
            return fallback;
        }
    }
    return fallback;
}

auto stringOf(const json& req, const char* key) -> std::string
{
    const auto it = req.find(key);
    return it != req.end() && it->is_string() ? it->get<std::string>() : "";
}

auto trimmed(std::string text) -> std::string
{
    const auto first = text.find_first_not_of(" \t\r\n");
    if (first == std::string::npos)
    {
        return "";
    }
    return text.substr(first, text.find_last_not_of(" \t\r\n") - first + 1);
}

// "aBC" -> "Abc", as the launcher spells names.
auto capitalized(std::string name) -> std::string
{
    for (size_t i = 0; i < name.size(); ++i)
    {
        name[i] = static_cast<char>(i ? std::tolower(static_cast<unsigned char>(name[i]))
                                      : std::toupper(static_cast<unsigned char>(name[i])));
    }
    return name;
}

auto lowered(std::string text) -> std::string
{
    for (auto& c : text)
    {
        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    }
    return text;
}

// 3 to 15 letters A-Z.
auto nameOk(const std::string& name) -> bool
{
    if (name.size() < 3 || name.size() > 15)
    {
        return false;
    }
    for (const auto c : name)
    {
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')))
        {
            return false;
        }
    }
    return true;
}

auto hasRow(const std::unique_ptr<db::ResultSet>& rset) -> bool
{
    return rset && rset->rowsCount() != 0;
}

// ----- the account and its characters -----

auto passwordOk(const std::string& given, const std::string& stored) -> bool
{
    if (stored.rfind("$2", 0) == 0)
    {
        return BCrypt::validatePassword(given, stored);
    }
    // MariaDB's PASSWORD(), until the login server turns it into bcrypt.
    const auto rset = db::preparedStmt("SELECT PASSWORD(?)", given);
    return rset && rset->next() && rset->get<std::string>(0) == stored;
}

struct Account
{
    unsigned    id = 0;
    std::string login;
};

auto account(const json& req) -> Account
{
    const auto user  = stringOf(req, "user");
    const auto rset  = db::preparedStmt("SELECT id, password, status FROM accounts WHERE login = ?", user);
    if (!rset || !rset->next() || !passwordOk(stringOf(req, "password"), rset->get<std::string>("password")))
    {
        throw Refused("Wrong name or password.");
    }
    if (rset->getOrDefault<unsigned>("status", 1) != 1)
    {
        throw Refused("This account is not active.");
    }
    return { rset->get<unsigned>("id"), user };
}

// The account's own characters, by name.
auto characters(unsigned accid) -> std::vector<std::pair<unsigned, std::string>>
{
    std::vector<std::pair<unsigned, std::string>> out;
    const auto rset = db::preparedStmt("SELECT charid, charname FROM chars WHERE accid = ? AND accid < ? ORDER BY charname",
                                       accid, BOT_ACCOUNT_BASE);
    while (rset && rset->next())
    {
        out.emplace_back(rset->get<unsigned>("charid"), rset->get<std::string>("charname"));
    }
    return out;
}

auto ownChar(unsigned accid, const json& req) -> unsigned
{
    const auto charid = static_cast<unsigned>(intOf(req, "char"));
    if (!hasRow(db::preparedStmt("SELECT 1 FROM chars WHERE charid = ? AND accid = ? AND accid < ?",
                                 charid, accid, BOT_ACCOUNT_BASE)))
    {
        throw Refused("That character is not one of yours here.");
    }
    return charid;
}

auto online(unsigned charid) -> bool
{
    return hasRow(db::preparedStmt("SELECT 1 FROM accounts_sessions WHERE charid = ? LIMIT 1", charid));
}

// The map keeps a squad in memory while its owner plays.
void signedOut(unsigned charid)
{
    if (online(charid))
    {
        throw Refused("Log this character out first: the world keeps its squad while it plays.");
    }
}

auto charVar(unsigned charid, const std::string& name, int fallback = 0) -> int
{
    const auto rset = db::preparedStmt("SELECT value FROM char_vars WHERE charid = ? AND varname = ?", charid, name);
    return rset && rset->next() ? rset->get<int>("value") : fallback;
}

auto charLevel(unsigned charid) -> int
{
    const auto rset = db::preparedStmt("SELECT mlvl FROM char_stats WHERE charid = ?", charid);
    return rset && rset->next() ? rset->getOrDefault<int>("mlvl", 1) : 1;
}

auto unlockedMask(unsigned charid) -> unsigned
{
    const auto rset = db::preparedStmt("SELECT unlocked FROM char_jobs WHERE charid = ?", charid);
    return rset && rset->next() ? rset->getOrDefault<unsigned>("unlocked", 0) : 0;
}

auto optionalJobOpen(int job) -> bool
{
    if (job < FIRST_OPTIONAL_JOB)
    {
        return true;
    }
    return settings::get<bool>(job <= 20 ? "main.ENABLE_SCH_DNC" : "main.ENABLE_GEO_RUN");
}

// WAR to THF from the start; the rest once unlocked on the character.
auto unlockedJobs(unsigned charid) -> std::set<int>
{
    std::set<int>  jobs = { 1, 2, 3, 4, 5, 6 };
    const unsigned mask = unlockedMask(charid);
    for (int job = 7; job <= static_cast<int>(JOBS.size()); ++job)
    {
        if (mask >> job & 1 && optionalJobOpen(job))
        {
            jobs.insert(job);
        }
    }
    return jobs;
}

// ----- the squad -----

struct Mate
{
    unsigned                     id = 0;
    int                          slot = 0, race = 0, face = 0, mjob = 0, sjob = 0;
    std::string                  name;
    std::map<int, int>           levels;
};

auto jobLevel(const Mate& mate, int job) -> int
{
    const auto it = mate.levels.find(job);
    return it == mate.levels.end() ? 1 : it->second;
}

auto mates(unsigned charid) -> std::vector<Mate>
{
    std::vector<Mate> out;
    const auto rset = db::preparedStmt("SELECT id, slot, name, race, face, mjob, sjob FROM squad_mate WHERE charid = ? ORDER BY slot",
                                       charid);
    while (rset && rset->next())
    {
        Mate m;
        m.id   = rset->get<unsigned>("id");
        m.slot = rset->get<int>("slot");
        m.name = rset->get<std::string>("name");
        m.race = rset->get<int>("race");
        m.face = rset->get<int>("face");
        m.mjob = rset->get<int>("mjob");
        m.sjob = rset->get<int>("sjob");
        out.push_back(std::move(m));
    }
    const auto jobs = db::preparedStmt("SELECT squad_id, job, level FROM squad_job "
                                       "WHERE squad_id IN (SELECT id FROM squad_mate WHERE charid = ?)",
                                       charid);
    while (jobs && jobs->next())
    {
        const auto id = jobs->get<unsigned>("squad_id");
        for (auto& m : out)
        {
            if (m.id == id)
            {
                m.levels[jobs->get<int>("job")] = jobs->get<int>("level");
            }
        }
    }
    return out;
}

// squad.lua's levelsFor: main level, sub job and sub level.
struct Levels
{
    int main = 1, sub = 0, subLevel = 0;
};

auto effectiveLevels(const Mate& mate, bool ownerSub) -> Levels
{
    Levels     out;
    const auto ratio = settings::get<uint8>("map.SUBJOB_RATIO");
    out.main         = jobLevel(mate, mate.mjob);
    int cap          = ratio == 3 ? out.main : ratio == 2 ? out.main * 2 / 3 : ratio == 0 ? 0 : out.main / 2;
    if (ratio != 0 && cap < 1)
    {
        cap = 1;
    }
    bool unlocked = out.main >= SUB_UNLOCK_LEVEL || ownerSub;
    for (const auto& [job, level] : mate.levels)
    {
        unlocked = unlocked || level >= SUB_UNLOCK_LEVEL;
    }
    if (mate.sjob && mate.sjob != mate.mjob && unlocked && cap > 0)
    {
        out.sub      = mate.sjob;
        out.subLevel = std::max(1, std::min(jobLevel(mate, mate.sjob), cap));
    }
    return out;
}

auto lookVar(unsigned mate) -> std::string
{
    return "SQUAD_LOOK_" + std::to_string(mate);
}

auto behaviorVar(unsigned mate) -> std::string
{
    return "SQUAD_AI_" + std::to_string(mate);
}

auto randomized(unsigned charid) -> bool
{
    return charVar(charid, "[HC]Mode") == 4;
}

// The look Fate rolled for a Randomized character's mate, as race * 1000 +
// face * 10 + size; 0 when there is none.
auto randomLook(unsigned charid, unsigned mate) -> int
{
    if (!randomized(charid))
    {
        return 0;
    }
    const int look = charVar(charid, "[HC]RSLook" + std::to_string(mate));
    const int race = look / 1000;
    return race >= 1 && race <= 8 ? look : 0;
}

// The jobs Fate gave a Randomized character's mate, a bit per job.
auto randomJobs(unsigned charid, unsigned mate) -> unsigned
{
    return randomized(charid) ? static_cast<unsigned>(charVar(charid, "[HC]RSJobs" + std::to_string(mate))) : 0;
}

auto newMateMaxLevel(unsigned charid) -> int
{
    return std::max(1, std::min(NEW_MATE_MAX_LEVEL, charLevel(charid)));
}

auto squad(unsigned charid) -> json
{
    const bool ownerSub = (unlockedMask(charid) & 1) || charLevel(charid) >= SUB_UNLOCK_LEVEL;
    json       list     = json::array();
    for (const auto& m : mates(charid))
    {
        const auto levels = effectiveLevels(m, ownerSub);
        const int  code   = charVar(charid, behaviorVar(m.id));
        const int  role   = code / 10 < static_cast<int>(ROLES.size()) ? code / 10 : 0;
        const int  mode   = code % 10 < static_cast<int>(MODES.size()) ? code % 10 : 0;
        const bool fixed  = randomLook(charid, m.id) != 0 || charVar(charid, lookVar(m.id)) == 1;
        json       fated  = nullptr;
        if (const auto mask = randomJobs(charid, m.id))
        {
            fated = json::array();
            for (int job = 1; job <= static_cast<int>(JOBS.size()); ++job)
            {
                if (mask >> job & 1)
                {
                    fated.push_back(job);
                }
            }
        }
        list.push_back({ { "mate", m.id }, { "slot", m.slot }, { "name", m.name }, { "race", m.race },
                         { "face", m.face }, { "mjob", m.mjob }, { "sjob", m.sjob }, { "level", levels.main },
                         { "sub", levels.sub }, { "sub_level", levels.subLevel }, { "role", ROLES[role] },
                         { "mode", MODES[mode] }, { "look_fixed", fixed }, { "fated", fated } });
    }
    json unlocked = json::array();
    for (const int job : unlockedJobs(charid))
    {
        unlocked.push_back(job);
    }
    return { { "mates", list }, { "max_mates", MAX_SLOTS }, { "new_level", newMateMaxLevel(charid) },
             { "unlocked", unlocked }, { "roles", ROLES }, { "modes", MODES }, { "online", online(charid) } };
}

void requireUnlocked(unsigned charid, std::initializer_list<int> jobs, std::set<int> already = {})
{
    auto allowed = unlockedJobs(charid);
    allowed.insert(already.begin(), already.end());
    for (const int job : jobs)
    {
        if (job && !allowed.count(job))
        {
            throw Refused(jobName(job) + " is an advanced job that has not been unlocked on this character yet.");
        }
    }
}

auto ownMate(unsigned charid, const json& req) -> unsigned
{
    const auto mate = static_cast<unsigned>(intOf(req, "mate"));
    if (!hasRow(db::preparedStmt("SELECT 1 FROM squad_mate WHERE id = ? AND charid = ?", mate, charid)))
    {
        throw Refused("That squad mate is not in this squad.");
    }
    return mate;
}

auto mateName(const json& req) -> std::string
{
    const auto name = trimmed(stringOf(req, "name"));
    if (!nameOk(name))
    {
        throw Refused("A name is 3 to 15 letters, no spaces or numbers.");
    }
    return capitalized(name);
}

auto jobOf(const json& req, const char* key) -> int
{
    const int job = intOf(req, key);
    if (job < 0 || job > static_cast<int>(JOBS.size()))
    {
        throw Refused("No such job.");
    }
    return job;
}

// No two of a character's mates share a name, whatever its case.
void requireFreeName(unsigned charid, const std::string& name, unsigned besides = 0)
{
    const auto fold = [](std::string text) {
        std::transform(text.begin(), text.end(), text.begin(), [](unsigned char c) { return std::tolower(c); });
        return text;
    };
    const auto rset = db::preparedStmt("SELECT id, name FROM squad_mate WHERE charid = ?", charid);
    while (rset && rset->next())
    {
        const auto other = rset->get<std::string>("name");
        if (fold(other) == fold(name) && rset->get<unsigned>("id") != besides)
        {
            throw Refused("You already have a squadmate named " + other + ". Pick another name.");
        }
    }
}

void setJobLevel(unsigned mate, int job, int level)
{
    db::preparedStmt("REPLACE INTO squad_job (squad_id, job, level, exp) VALUES (?, ?, ?, 0)",
                     mate, job, std::max(1, std::min(MAX_LEVEL, level)));
}

void newMate(unsigned charid, const json& req)
{
    const int top   = newMateMaxLevel(charid);
    const int level = intOf(req, "level", top);
    if (level < 1 || level > top)
    {
        throw Refused("A new mate starts at level 1 to " + std::to_string(top) + ".");
    }
    const int job = jobOf(req, "job");
    if (!job)
    {
        throw Refused("Pick a job.");
    }
    const auto name = mateName(req);
    requireUnlocked(charid, { job });
    requireFreeName(charid, name);

    std::set<int> taken;
    const auto    rset = db::preparedStmt("SELECT slot FROM squad_mate WHERE charid = ?", charid);
    while (rset && rset->next())
    {
        taken.insert(rset->get<int>("slot"));
    }
    int slot = 1;
    while (slot <= MAX_SLOTS && taken.count(slot))
    {
        ++slot;
    }
    if (slot > MAX_SLOTS)
    {
        throw Refused("Your squad is full (" + std::to_string(MAX_SLOTS) + "). Delete one first.");
    }
    // A new mate is of its player's nation.
    const auto nation = db::preparedStmt("SELECT nation FROM chars WHERE charid = ?", charid);
    db::preparedStmt("INSERT INTO squad_mate (charid, slot, name, race, face, nation, mjob, sjob, template) "
                     "VALUES (?, ?, ?, 1, 0, ?, ?, 0, 0)",
                     charid, slot, name, nation && nation->next() ? nation->getOrDefault<int>("nation", 0) : 0, job);
    const auto made = db::preparedStmt("SELECT id FROM squad_mate WHERE charid = ? AND slot = ?", charid, slot);
    if (!made || !made->next())
    {
        throw Refused("The new mate could not be saved.");
    }
    setJobLevel(made->get<unsigned>("id"), job, level);
}

void deleteMate(unsigned charid, unsigned mate)
{
    db::preparedStmt("DELETE FROM char_vars WHERE charid = ? AND varname = ?", charid, lookVar(mate));
    db::preparedStmt("DELETE FROM char_vars WHERE charid = ? AND varname = ?", charid, behaviorVar(mate));
    db::preparedStmt("DELETE FROM squad_equip WHERE squad_id = ?", mate);
    db::preparedStmt("DELETE FROM squad_job WHERE squad_id = ?", mate);
    db::preparedStmt("DELETE FROM squad_mate WHERE id = ?", mate);
}

void setJobs(unsigned charid, unsigned mate, int mjob, int sjob)
{
    if (sjob == mjob)
    {
        sjob = 0;
    }
    std::set<int> already;
    const auto    rset = db::preparedStmt("SELECT mjob, sjob FROM squad_mate WHERE id = ?", mate);
    if (rset && rset->next())
    {
        already = { rset->get<int>("mjob"), rset->get<int>("sjob") };
    }
    // A Randomized character's mate may be any job Fate gave it.
    const auto fated = randomJobs(charid, mate);
    for (int job = 1; job <= static_cast<int>(JOBS.size()); ++job)
    {
        if (fated >> job & 1)
        {
            already.insert(job);
        }
    }
    requireUnlocked(charid, { mjob, sjob }, already);
    db::preparedStmt("UPDATE squad_mate SET mjob = ?, sjob = ? WHERE id = ?", mjob, sjob, mate);
}

// A look is set once.
void setLook(unsigned charid, unsigned mate, const json& req)
{
    if (randomLook(charid, mate))
    {
        throw Refused("Fate picked this mate's look.");
    }
    if (charVar(charid, lookVar(mate)) == 1)
    {
        throw Refused("This mate's look is already set for good.");
    }
    const int race = intOf(req, "race");
    const int face = intOf(req, "face", -1);
    if (race < 1 || race > 8 || face < 0 || face > 15)
    {
        throw Refused("No such race or face.");
    }
    db::preparedStmt("UPDATE squad_mate SET race = ?, face = ? WHERE id = ?", race, face, mate);
    db::preparedStmt("REPLACE INTO char_vars (charid, varname, value) VALUES (?, ?, 1)", charid, lookVar(mate));
}

// auto + balanced is the default, kept as no variable.
void setBehavior(unsigned charid, unsigned mate, const json& req)
{
    const auto role = stringOf(req, "role");
    const auto mode = stringOf(req, "mode");
    int        r = -1, m = -1;
    for (size_t i = 0; i < ROLES.size(); ++i)
    {
        r = role == ROLES[i] ? static_cast<int>(i) : r;
    }
    for (size_t i = 0; i < MODES.size(); ++i)
    {
        m = mode == MODES[i] ? static_cast<int>(i) : m;
    }
    if (r < 0 || m < 0)
    {
        throw Refused("No such role or mode.");
    }
    if (r * 10 + m == 0)
    {
        db::preparedStmt("DELETE FROM char_vars WHERE charid = ? AND varname = ?", charid, behaviorVar(mate));
        return;
    }
    db::preparedStmt("REPLACE INTO char_vars (charid, varname, value) VALUES (?, ?, ?)", charid, behaviorVar(mate), r * 10 + m);
}

auto doMate(unsigned charid, const std::string& what, const json& req) -> json
{
    signedOut(charid);
    if (what == "mate_new")
    {
        newMate(charid, req);
        return squad(charid);
    }
    const auto mate = ownMate(charid, req);
    if (what == "mate_delete")
    {
        deleteMate(charid, mate);
    }
    else if (what == "mate_rename")
    {
        const auto name = mateName(req);
        requireFreeName(charid, name, mate);
        db::preparedStmt("UPDATE squad_mate SET name = ? WHERE id = ?", name, mate);
    }
    else if (what == "mate_jobs")
    {
        const int mjob = jobOf(req, "mjob");
        setJobs(charid, mate, mjob ? mjob : 1, jobOf(req, "sjob"));
    }
    else if (what == "mate_look")
    {
        setLook(charid, mate, req);
    }
    else
    {
        setBehavior(charid, mate, req);
    }
    return squad(charid);
}

// ----- hardcore -----

struct Pending
{
    std::string name;
    int         mode  = 0;
    bool        perma = false;
    bool        plus  = false;
};

// The pending list, from the file hardcore.lua reads.
auto readPending() -> std::vector<Pending>
{
    static const std::regex entry(
        R"re(\{\s*name\s*=\s*"([A-Za-z]+)"\s*,\s*mode\s*=\s*(\d)(\s*,\s*perma\s*=\s*1)?(\s*,\s*plus\s*=\s*1)?)re");

    std::vector<Pending> out;
    std::ifstream        file(PENDING_FILE);
    std::stringstream    text;
    text << file.rdbuf();
    const auto body = text.str();
    for (auto it = std::sregex_iterator(body.begin(), body.end(), entry); it != std::sregex_iterator(); ++it)
    {
        out.push_back({ (*it)[1].str(), std::stoi((*it)[2].str()), (*it)[3].matched, (*it)[4].matched });
    }
    return out;
}

void writePending(const std::vector<Pending>& list)
{
    std::ofstream file(PENDING_FILE, std::ios::trunc);
    file << "-- Written by the offline server's Hardcore page. These characters become hardcore the first time they\n"
            "-- log in, if they have not gained a level yet. Do not edit.\n"
            "return { ";
    for (size_t i = 0; i < list.size(); ++i)
    {
        file << (i ? ", " : "") << "{ name = \"" << list[i].name << "\", mode = " << list[i].mode
             << (list[i].perma ? ", perma = 1" : "") << (list[i].plus ? ", plus = 1" : "") << " }";
    }
    file << " }\n";
}

void addPending(const std::string& name, int mode, bool perma, bool plus = false)
{
    auto list = readPending();
    std::erase_if(list, [&](const Pending& p)
                  { return lowered(p.name) == lowered(name); });
    list.push_back({ name, mode, perma && mode == 4, plus && mode == HC_ERA });
    writePending(list);
}

struct Hardcore
{
    unsigned                   charid = 0;
    std::string                name;
    std::map<std::string, int> vars;
};

auto hardcoreChars(unsigned accid) -> std::vector<Hardcore>
{
    std::vector<Hardcore> out;
    const auto            rset = db::preparedStmt("SELECT c.charid, c.charname, v.varname, v.value FROM chars c "
                                                  "JOIN char_vars v ON v.charid = c.charid "
                                                  "WHERE v.varname LIKE '[HC]%' AND c.accid = ?",
                                                  accid);
    while (rset && rset->next())
    {
        const auto charid = rset->get<unsigned>("charid");
        auto       it     = std::find_if(out.begin(), out.end(), [&](const Hardcore& h)
                                         { return h.charid == charid; });
        if (it == out.end())
        {
            out.push_back({ charid, rset->get<std::string>("charname"), {} });
            it = out.end() - 1;
        }
        it->vars[rset->get<std::string>("varname")] = rset->get<int>("value");
    }
    std::erase_if(out, [](const Hardcore& h)
                  {
                      const auto mode = h.vars.find("[HC]Mode");
                      return mode == h.vars.end() || mode->second < 1 || mode->second > 4; });
    return out;
}

auto doChars(unsigned accid) -> json
{
    std::map<unsigned, int> modes;
    for (const auto& h : hardcoreChars(accid))
    {
        modes[h.charid] = h.vars.at("[HC]Mode");
    }
    const auto pending = readPending();
    json       list    = json::array();
    for (const auto& [charid, name] : characters(accid))
    {
        int pendingMode = 0;
        for (const auto& p : pending)
        {
            pendingMode = lowered(p.name) == lowered(name) ? p.mode : pendingMode;
        }
        const int mode = modes.count(charid) ? modes[charid] : 0;
        list.push_back({ { "char", charid }, { "name", name }, { "mode", mode ? mode : pendingMode },
                         { "pending", !mode && pendingMode } });
    }
    return { { "chars", list } };
}

auto survivalText(long seconds) -> std::string
{
    seconds           = std::max(0L, seconds);
    const long days    = seconds / 86400;
    const long hours   = seconds % 86400 / 3600;
    const long minutes = seconds % 3600 / 60;
    char       text[32];
    if (days)
    {
        std::snprintf(text, sizeof(text), "%ldd %ldh", days, hours);
    }
    else if (hours)
    {
        std::snprintf(text, sizeof(text), "%ldh %02ldm", hours, minutes);
    }
    else
    {
        std::snprintf(text, sizeof(text), "%ldm", minutes);
    }
    return text;
}

auto doHardcoreList(unsigned accid) -> json
{
    json       list = json::array();
    const long now  = static_cast<long>(std::time(nullptr));
    for (const auto& h : hardcoreChars(accid))
    {
        const auto var = [&](const char* name)
        {
            const auto it = h.vars.find(name);
            return it == h.vars.end() ? 0 : it->second;
        };
        const int mode  = var("[HC]Mode");
        int       mjob  = 0;
        int       level = 1;
        const auto stats = db::preparedStmt("SELECT mjob FROM char_stats WHERE charid = ?", h.charid);
        if (stats && stats->next())
        {
            mjob = stats->getOrDefault<int>("mjob", 0);
        }
        const auto jobs = db::preparedStmt("SELECT * FROM char_jobs WHERE charid = ?", h.charid);
        if (mjob >= 1 && mjob <= static_cast<int>(JOB_COLUMNS.size()) && jobs && jobs->next())
        {
            level = jobs->getOrDefault<int>(JOB_COLUMNS[mjob - 1], 1);
        }
        const long start = var("[HC]Start");
        const long dead  = var("[HC]Dead");
        const bool plus = mode == HC_ERA && var("[HC]Plus");
        const auto name = plus ? std::string("Era+")
                               : std::string(mode >= 0 && mode < static_cast<int>(HC_MODES.size()) ? HC_MODES[mode] : "");
        list.push_back({ { "char", h.charid }, { "name", h.name }, { "mode", name }, { "job", jobName(mjob) },
                         { "level", level }, { "dead", dead != 0 }, { "deaths", var("[HC]Deaths") },
                         { "perma", mode == 3 || (mode == 4 && var("[HC]Perma")) },
                         { "survived", start ? survivalText((dead ? dead : now) - start) : "" } });
    }
    std::sort(list.begin(), list.end(), [](const json& a, const json& b)
              { return a["char"].get<unsigned>() > b["char"].get<unsigned>(); });
    return { { "hardcore", list } };
}

// Characters that may still become hardcore: no job above level 1 and
// not hardcore already.
auto eligible(unsigned accid) -> std::map<std::string, unsigned>
{
    std::map<std::string, unsigned> out;
    for (const auto& [charid, name] : characters(accid))
    {
        if (charVar(charid, "[HC]Mode") > 0)
        {
            continue;
        }
        const auto jobs = db::preparedStmt("SELECT * FROM char_jobs WHERE charid = ?", charid);
        if (!jobs || !jobs->next())
        {
            continue;
        }
        bool fresh = true;
        for (const auto* column : JOB_COLUMNS)
        {
            fresh = fresh && jobs->getOrDefault<int>(column, 1) <= 1;
        }
        if (fresh)
        {
            out[lowered(name)] = charid;
        }
    }
    return out;
}

// A Randomized character is made here, as the login server makes one, with
// its looks and nation rolled. It takes its job at its first sign-in.
auto createRandomized(const Account& acc, const std::string& name) -> json
{
    for (const auto& row : [&]
         {
             std::vector<unsigned> ids;
             const auto rset = db::preparedStmt("SELECT charid FROM chars WHERE charname LIKE ? AND accid = 0", name);
             while (rset && rset->next())
             {
                 ids.push_back(rset->get<unsigned>("charid"));
             }
             return ids; }())
    {
        // A character deleted in the game keeps its name until this frees it.
        db::preparedStmt("UPDATE chars SET charname = ? WHERE charid = ? AND accid = 0",
                         ("Del" + std::to_string(row) + name).substr(0, 15), row);
    }
    if (hasRow(db::preparedStmt("SELECT 1 FROM chars WHERE charname LIKE ? LIMIT 1", name)))
    {
        throw Refused("The name " + name + " is already taken in this world.");
    }
    const auto slots = db::preparedStmt("SELECT content_ids FROM accounts WHERE id = ?", acc.id);
    const int  limit = slots && slots->next() ? slots->getOrDefault<int>("content_ids", 16) : 16;
    const auto count = db::preparedStmt("SELECT COUNT(*) FROM chars WHERE accid = ?", acc.id);
    const int  have  = count && count->next() ? count->get<int>(0) : 0;
    if (have >= limit)
    {
        throw Refused("Your account already has " + std::to_string(have) + " characters, the most it can hold.");
    }
    const auto top    = db::preparedStmt("SELECT COALESCE(MAX(charid), 0) FROM chars WHERE charid < ?", CHAR_ID_LIMIT);
    const auto charid = (top && top->next() ? top->get<unsigned>(0) : 0) + 1;

    uint32_t seed = 0;
    xi_local_random(&seed, sizeof(seed));
    std::mt19937 rng(seed);
    const auto roll = [&](int lo, int hi)
    {
        return std::uniform_int_distribution<int>(lo, hi)(rng);
    };
    const int nation = roll(0, 2);
    const int race   = roll(1, 8);
    const int face   = roll(0, 15);
    const int size   = roll(0, 2);
    const int zone   = START_ZONES[nation][roll(0, 2)];

    const bool ok = db::transaction([&]()
    {
        db::preparedStmt("INSERT INTO chars(charid, accid, charname, pos_zone, nation) VALUES(?, ?, ?, ?, ?)",
                         charid, acc.id, name, zone, nation);
        db::preparedStmt("INSERT INTO char_look(charid, face, race, size) VALUES(?, ?, ?, ?)", charid, face, race, size);
        db::preparedStmt("INSERT INTO char_stats(charid, mjob) VALUES(?, 1)", charid);
        db::preparedStmt("INSERT IGNORE INTO char_exp(charid) VALUES(?)", charid);
        db::preparedStmt("INSERT IGNORE INTO char_flags(charid) VALUES(?)", charid);
        db::preparedStmt("INSERT IGNORE INTO char_jobs(charid) VALUES(?)", charid);
        db::preparedStmt("INSERT IGNORE INTO char_points(charid) VALUES(?)", charid);
        db::preparedStmt("INSERT IGNORE INTO char_unlocks(charid) VALUES(?)", charid);
        db::preparedStmt("INSERT IGNORE INTO char_profile(charid) VALUES(?)", charid);
        db::preparedStmt("INSERT IGNORE INTO char_storage(charid) VALUES(?)", charid);
        db::preparedStmt("DELETE FROM char_inventory WHERE charid = ?", charid);
        db::preparedStmt("INSERT INTO char_inventory(charid) VALUES(?)", charid);
        if (settings::get<bool>("main.NEW_CHARACTER_CUTSCENE"))
        {
            db::preparedStmt("INSERT INTO char_vars(charid, varname, value) VALUES(?, 'HQuest[newCharacterCS]notSeen', 1)",
                             charid);
        }
        db::preparedStmt("REPLACE INTO char_vars(charid, varname, value) VALUES(?, '[HC]Looks', 1)", charid);
    });
    if (!ok)
    {
        throw Refused("The character could not be saved.");
    }
    return { { "made", true }, { "char", charid }, { "name", name }, { "race", RACES[race] }, { "race_id", race },
             { "face", face }, { "size", size }, { "nation", NATIONS[nation] } };
}

// Randomized: the character is made now. Iron, Steel and Silver: the name
// is marked, and the character takes the mode at its first sign-in.
auto doHardcoreCreate(const Account& acc, const json& req) -> json
{
    const int mode = intOf(req, "mode");
    if ((mode < 1 || mode > 4) && mode != HC_ERA)
    {
        throw Refused("No such mode.");
    }
    auto name = trimmed(stringOf(req, "name"));
    if (!nameOk(name))
    {
        throw Refused("A character name is 3 to 15 letters (A-Z), no spaces.");
    }
    name             = capitalized(name);
    const auto ready = eligible(acc.id);
    const auto taken = db::preparedStmt("SELECT charid, accid FROM chars WHERE charname LIKE ? AND accid > 0", name);
    const bool exists = taken && taken->next();
    if (exists && (!ready.count(lowered(name)) || taken->get<unsigned>("accid") != acc.id))
    {
        throw Refused(name + " is taken, or has already gained a level.");
    }
    const bool perma = req.value("perma", false) && mode == 4;
    if (mode == 4 && !exists)
    {
        auto made = createRandomized(acc, name);
        addPending(name, 4, perma);
        return made;
    }
    const auto it = ready.find(lowered(name));
    addPending(name, mode, perma, req.value("plus", false));
    return { { "made", false }, { "char", it == ready.end() ? 0 : it->second }, { "name", name } };
}

// ----- visits (launcher_coop.py in the kit) -----

// The host must be out of reach this long before "take back" is offered.
constexpr int TAKE_BACK_HOURS = 24;

// The server's VERSION.txt, as launcher_coop.versions reads it.
auto serverVersion() -> std::string
{
    std::ifstream file("VERSION.txt");
    std::string   line;
    std::getline(file, line);
    std::smatch found;
    if (std::regex_search(line, found, std::regex(R"(\bv\d[\w.\-]*)")))
    {
        return found.str();
    }
    return "dev";
}

auto versions() -> json
{
    return { { "kit", "dev" }, { "server", serverVersion() } };
}

auto failure(const std::string& error, const std::string& code) -> std::string
{
    json out = { { "ok", false }, { "error", error } };
    if (!code.empty())
    {
        out["code"] = code;
    }
    return out.dump(-1, ' ', false, json::error_handler_t::replace) + "\n";
}

auto textIn(const json& obj, const char* key, const char* fallback) -> std::string
{
    return obj.is_object() && obj.contains(key) && obj[key].is_string() ? obj[key].get<std::string>() : fallback;
}

// launcher_coop.can_take_back
auto canTakeBack(const json& host) -> std::pair<bool, std::string>
{
    if (!host.value("arrived", false))
    {
        return { true, "The character never arrived there." };
    }
    if (host.value("gone", false))
    {
        return { true, "That world no longer has the character." };
    }
    if (host.value("bad_return", false))
    {
        return { true, "That world sent back a character this version cannot accept." };
    }
    const auto since = host.value("unreachable_since", 0.0);
    if (since > 0)
    {
        const auto hours = (static_cast<double>(std::time(nullptr)) - since) / 3600;
        if (hours >= TAKE_BACK_HOURS)
        {
            return { true, "Your friend's world has been out of reach for over 24 hours." };
        }
        const int left = std::max(1, static_cast<int>(TAKE_BACK_HOURS - hours + 0.5));
        return { false, "Out of reach for now. Take back opens in about " + std::to_string(left) + " hour(s)." };
    }
    return { false, "Your friend's world can be reached: use Come home." };
}

// tools/forever_offline_menu.py's visit_row: one visit, with the guest
// sign-in once the character has arrived.
auto visitRow(unsigned charid, const std::string& name, const json& host) -> json
{
    const auto [can, why] = canTakeBack(host);
    json out              = { { "char", charid },
                              { "name", name },
                              { "world", host.contains("world") ? textIn(host["world"], "name", "") : std::string() },
                              { "arrived", host.value("arrived", false) },
                              { "take_back", can },
                              { "why", why } };
    if (host.value("arrived", false))
    {
        const auto game    = textIn(host, "game_address", "");
        out["address"]     = game.empty() ? textIn(host, "address", "") : game;
        out["login"]       = textIn(host, "login", "");
        out["password"]    = coop::guestPassword(textIn(host, "gkey", ""));
        out["fingerprint"] = textIn(host, "fingerprint", "");
    }
    return out;
}

auto awayChar(unsigned accid, const json& req) -> coop::Away
{
    const auto charid = static_cast<unsigned>(intOf(req, "char"));
    for (auto& away : coop::awayList(accid))
    {
        if (away.charid == charid)
        {
            return away;
        }
    }
    throw Refused("That character is not away on a visit.");
}

struct ListedWorld
{
    std::string  name;
    bool         official = false;
    coop::Invite invite;
};

// launcher_coop.read_worlds: the open worlds in a worlds.json, the official
// ones first. An entry that is not an open world's link is left out, and so
// is a second entry for the same world.
auto readWorlds(std::istream& in) -> std::vector<ListedWorld>
{
    const json found = json::parse(in, nullptr, false);
    if (!found.is_object() || !found.contains("worlds") || !found["worlds"].is_array())
    {
        return {};
    }
    std::vector<ListedWorld> out;
    std::set<std::string>    seen;
    for (const auto& world : found["worlds"])
    {
        auto link = textIn(world, "link", "");
        link.erase(std::remove_if(link.begin(), link.end(), [](unsigned char c)
                                  {
                                      return std::isspace(c);
                                  }),
                   link.end());
        ListedWorld listed;
        try
        {
            listed.invite = coop::readInvite(link);
        }
        catch (const coop::Error&)
        {
            continue;
        }
        if (!listed.invite.open || !seen.insert(link).second)
        {
            continue;
        }
        listed.name     = textIn(world, "name", listed.invite.world.c_str());
        listed.official = world.is_object() && world.value("official", false) == true;
        out.push_back(listed);
        if (out.size() >= 50)
        {
            break;
        }
    }
    std::stable_sort(out.begin(), out.end(), [](const ListedWorld& a, const ListedWorld& b)
                     {
                         return a.official && !b.official;
                     });
    return out;
}

// launcher_coop.listed_worlds: the list last kept in coop/, else the one the
// card came with. The card does not fetch the website's list.
auto listedWorlds() -> std::vector<ListedWorld>
{
    for (const char* path : { "coop/worlds.json", "worlds.json" })
    {
        std::ifstream file(path);
        if (!file)
        {
            continue;
        }
        auto found = readWorlds(file);
        if (!found.empty())
        {
            return found;
        }
    }
    return {};
}

auto doVisits(unsigned accid) -> json
{
    json rows = json::array();
    for (const auto& away : coop::awayList(accid))
    {
        rows.push_back(visitRow(away.charid, away.name, away.host));
    }
    json worlds = json::array();
    for (const auto& world : listedWorlds())
    {
        worlds.push_back(
            { { "name", world.name }, { "state", world.official ? "official" : "open world" }, { "up", true } });
    }
    return { { "visits", rows }, { "friends", json::array() }, { "worlds", worlds } };
}

// The packed character waits here until the host has it, as the kit keeps
// it in coop/outgoing.
auto outgoing(unsigned charid) -> std::string
{
    return "coop/outgoing/" + std::to_string(charid) + ".zip";
}

void keep(unsigned charid, const coop::Bytes& zip)
{
    std::error_code ec;
    std::filesystem::create_directories("coop/outgoing", ec);
    std::ofstream file(outgoing(charid), std::ios::binary | std::ios::trunc);
    file.write(reinterpret_cast<const char*>(zip.data()), static_cast<std::streamsize>(zip.size()));
}

void unkeep(unsigned charid)
{
    std::error_code ec;
    std::filesystem::remove(outgoing(charid), ec);
}

// visit_take_back and visit_cancel. Come home is visitHome.
auto doVisit(unsigned accid, const std::string& what, const json& req) -> json
{
    const auto away = awayChar(accid, req);
    if (what == "visit_take_back")
    {
        const auto [can, why] = canTakeBack(away.host);
        if (!can)
        {
            throw Refused(why);
        }
    }
    else if (what == "visit_cancel" && away.host.value("arrived", false))
    {
        throw Refused("That character has arrived. Use Come home instead.");
    }
    try
    {
        const auto name = coop::takeBack(away.charid);
        unkeep(away.charid);
        ShowInfoFmt("visit: {} is home again", name);
        return { { "name", name } };
    }
    catch (const coop::Error& e)
    {
        throw Refused(e.what());
    }
}

// A blocking step of a trip, on a thread of its own, so the map goes on
// meanwhile. The work owns what it uses: the trip may end first.
struct Job
{
    std::function<json()> work;
    json                  out;
    std::exception_ptr    failed;
    std::atomic<bool>     done{ false };
};

auto jobMain(void* arg) -> void*
{
    auto* held = static_cast<std::shared_ptr<Job>*>(arg);
    auto  job  = *held;
    delete held;
    try
    {
        job->out = job->work();
    }
    catch (...)
    {
        job->failed = std::current_exception();
    }
    job->work = nullptr;
    job->done = true;
    return nullptr;
}

auto offMain(asio::any_io_executor executor, std::function<json()> work) -> Task<json>
{
    auto job  = std::make_shared<Job>();
    job->work = std::move(work);

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 64 * 1024);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_t thread;
    auto*     held = new std::shared_ptr<Job>(job);
    const int made = pthread_create(&thread, &attr, jobMain, held);
    pthread_attr_destroy(&attr);
    if (made != 0)
    {
        delete held;
        throw Refused("The 3DS could not start the trip just now.");
    }
    asio::steady_timer timer(executor);
    while (!job->done)
    {
        timer.expires_after(50ms);
        co_await timer.async_wait(asio::use_awaitable);
    }
    if (job->failed)
    {
        std::rethrow_exception(job->failed);
    }
    co_return std::move(job->out);
}

// The world a request names: one of the listed worlds, or a typed or scanned
// code. The card keeps no friends yet.
auto inviteOf(const json& req) -> coop::Invite
{
    if (req.contains("world"))
    {
        const auto worlds = listedWorlds();
        const auto at     = intOf(req, "world");
        if (at < 0 || static_cast<size_t>(at) >= worlds.size())
        {
            throw Refused("That world is no longer on the list. Look at the list again.");
        }
        return worlds[at].invite;
    }
    if (req.contains("friend"))
    {
        throw Refused("That world is not kept here. Type or scan its invite code.");
    }
    try
    {
        return coop::readInvite(stringOf(req, "code"));
    }
    catch (const coop::Error& e)
    {
        throw Refused(e.what());
    }
}

// launcher_coop.start_visit and finish_arrival: the host answers and takes
// visitors like this one, the character is packed and locked here, and the
// host takes it in. A trip is these steps. Inside the server the network
// steps run off the main thread, and the database is used only between
// them, on the main thread.
struct Trip
{
    unsigned     charid = 0;
    std::string  name;
    coop::Invite invite;
    std::string  schema;
    coop::World  world;
    json         mine;
    json         there;
    json         host;
    json         request;

    coop::VisitorKeys            keys;
    int64                        keepDays = 0;
    json                         alias;
    std::string                  password;
    bool                         resume = false;
    std::shared_ptr<coop::Bytes> zip;
};

// A visiting name and an open world's password, as the viewer asks for
// them after a "name" or "password" refusal.
void tripTyped(Trip& trip, const json& req)
{
    if (req.contains("alias") && req["alias"].is_string() && !req["alias"].get<std::string>().empty())
    {
        trip.alias = req["alias"];
    }
    trip.password = textIn(req, "world_password", "");
}

// launcher_coop.finish_arrival: an open world refused the character's name
// or password, so it is still packed. It is handed over again.
auto tripResume(const coop::Away& away, const json& req) -> Trip
{
    if (!away.host.value("open", false) || away.host.value("arrived", false))
    {
        throw Refused("That character is already away on a visit.");
    }
    Trip trip;
    trip.charid = away.charid;
    trip.name   = away.name;
    trip.host   = away.host;
    trip.there  = away.host.contains("world") ? away.host["world"] : json::object();
    trip.mine   = versions();
    trip.resume = true;
    std::ifstream file(outgoing(trip.charid), std::ios::binary);
    if (!file)
    {
        throw Refused("The packed character is missing. Use Cancel visit to unpack it as it was.");
    }
    trip.zip            = std::make_shared<coop::Bytes>(std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>());
    trip.invite.address = textIn(trip.host, "address", "");
    trip.invite.port    = trip.host.value("port", 0);
    trip.invite.world   = textIn(trip.there, "name", "");
    trip.invite.open    = true;
    trip.invite.pin     = textIn(trip.host, "pin", "");
    trip.alias          = trip.host.contains("alias") ? trip.host["alias"] : json(nullptr);
    trip.password       = textIn(trip.host, "password", "");
    tripTyped(trip, req);
    try
    {
        trip.keys = coop::worldKeys(coop::identity(), trip.invite.pin);
    }
    catch (const coop::Error& e)
    {
        throw Refused(e.what());
    }
    trip.host["alias"]    = trip.alias;
    trip.host["password"] = trip.password;
    trip.request          = { { "op", "arrive" },
                              { "guest_id", textIn(trip.host, "guest_id", "") },
                              { "versions", trip.mine },
                              { "avoid", coop::ownCharacterIds() },
                              { "alias", trip.alias },
                              { "password", trip.password } };
    return trip;
}

auto tripBegin(const json& req) -> Trip
{
    const auto acc    = account(req);
    const auto wanted = static_cast<unsigned>(intOf(req, "char"));
    for (const auto& away : coop::awayList(acc.id))
    {
        if (away.charid == wanted)
        {
            return tripResume(away, req);
        }
    }
    Trip trip;
    trip.charid    = ownChar(acc.id, req);
    const auto who = db::preparedStmt("SELECT charname FROM chars WHERE charid = ?", trip.charid);
    trip.name      = who && who->next() ? who->get<std::string>("charname") : std::string();
    trip.invite    = inviteOf(req);
    trip.schema    = coop::schemaSignature();
    trip.world     = coop::worldIdentity();
    trip.mine      = versions();
    tripTyped(trip, req);
    return trip;
}

// After the hello: checks that the host can take the character.
void tripCheck(Trip& trip, const json& g)
{
    trip.there        = g.contains("world") ? g["world"] : json::object();
    const auto theirs = g.contains("versions") ? textIn(g["versions"], "server", "dev") : std::string("dev");
    const auto here   = trip.mine["server"].get<std::string>();
    const auto where  = textIn(trip.there, "name", "A world");
    ShowInfoFmt("visit: {} is {}, server {}, schema {} (here {}, {})", trip.invite.address, where, theirs, textIn(g, "schema", ""), here, trip.schema);
    if (!g.value("open", false))
    {
        throw coop::Error("That world is not taking visitors right now.", "closed");
    }
    // For open worlds the same character format (schema) is enough.
    if (!trip.invite.open && here != "dev" && theirs != "dev" && here != theirs)
    {
        throw coop::Error("The two worlds are on different versions (" + theirs + " there, " + here +
                              " here). Update both to the newest version first.",
                          "version");
    }
    if (textIn(g, "schema", "") != trip.schema)
    {
        throw coop::Error("The two worlds are on different versions. Update both to the newest version first.", "version");
    }
    if (textIn(trip.there, "id", "") == trip.world.id)
    {
        throw coop::Error("That invite is for your own world.", "self");
    }
    if (trip.invite.open)
    {
        if (g.contains("password") && g["password"].is_boolean() && g["password"].get<bool>() && trip.password.empty())
        {
            throw coop::Error("That world asks for a password.", "password");
        }
        trip.keepDays = g.contains("keep_days") && g["keep_days"].is_number_integer()
                            ? std::clamp<int64>(g["keep_days"].get<int64>(), 0, 3650)
                            : 0;
        trip.keys     = coop::worldKeys(coop::identity(), trip.invite.pin);
    }
}

// An open world remembers this card's id and key for it.
auto registerCall(const Trip& trip) -> std::function<json()>
{
    return [invite = trip.invite, keys = trip.keys]()
    {
        return coop::call(invite, "open", coop::inviteKey(invite), { { "op", "register" }, { "vid", keys.vid }, { "vkey", keys.vkey } });
    };
}

void tripRegistered(const Trip& trip, const json& reply)
{
    ShowInfoFmt("visit: {} {} this card ({})", textIn(trip.there, "name", "A world"), reply.value("known", false) ? "knew" : "met", trip.keys.vid);
}

// After the checks: packs the character.
void tripPack(Trip& trip)
{
    const auto where   = textIn(trip.there, "name", "A world");
    const auto guestId = coop::randomHex(12);
    if (trip.invite.open)
    {
        // The visitor's own key opens its place there. With no visiting
        // name the host uses the character's own.
        trip.host = { { "address", trip.invite.address },
                      { "port", trip.invite.port },
                      { "guest_id", guestId },
                      { "gkey", coop::guestKey(trip.keys.vkey, guestId) },
                      { "open", true },
                      { "pin", trip.invite.pin },
                      { "vid", trip.keys.vid },
                      { "world", trip.there },
                      { "arrived", false },
                      { "started", static_cast<int64>(std::time(nullptr)) },
                      { "alias", trip.alias },
                      { "password", trip.password },
                      { "keep_days", trip.keepDays } };
    }
    else
    {
        trip.host = { { "address", trip.invite.address },
                      { "port", trip.invite.port },
                      { "guest_id", guestId },
                      { "gkey", coop::guestKey(trip.invite.secret, guestId) },
                      { "secret", trip.invite.secret },
                      { "world", trip.there },
                      { "arrived", false },
                      { "started", static_cast<int64>(std::time(nullptr)) } };
    }
    trip.zip           = std::make_shared<coop::Bytes>(coop::depart(trip.charid, trip.host, trip.mine));
    keep(trip.charid, *trip.zip);
    ShowInfoFmt("visit: packed character {} for {} ({} bytes)", trip.charid, where, trip.zip->size());
    trip.request = { { "op", "arrive" }, { "guest_id", guestId }, { "versions", trip.mine }, { "avoid", coop::ownCharacterIds() } };
    if (trip.invite.open)
    {
        trip.request["alias"]    = trip.alias;
        trip.request["password"] = trip.password;
    }
}

// The host did not take the character. Without an answer it may have it,
// so the character stays packed. An open world's name, password and pin
// refusals keep it packed too, as the kit does, for another try.
[[noreturn]] void tripRefused(const Trip& trip, const coop::Error& e)
{
    const bool again = e.code == "key" || e.code == "busy" || e.code == "unreachable" ||
                       (trip.invite.open && (e.code == "name" || e.code == "password" || e.code == "pin"));
    if (again && trip.invite.open)
    {
        // What was typed is kept for the next try.
        coop::updateAway(trip.charid, trip.host);
    }
    if (!again)
    {
        coop::takeBack(trip.charid);
        unkeep(trip.charid);
        ShowInfoFmt("visit: refused ({}), character {} unpacked", e.code, trip.charid);
        throw e;
    }
    ShowInfoFmt("visit: no answer ({}), character {} stays packed", e.code, trip.charid);
    throw coop::Error(std::string(e.what()) + " The character stays packed: Cancel the visit to unpack it.", e.code);
}

auto tripArrived(Trip& trip, const json& got) -> json
{
    const auto game           = textIn(got, "address", "");
    trip.host["arrived"]      = true;
    trip.host["login"]        = textIn(got, "login", "");
    trip.host["host_charid"]  = got.value("charid", 0);
    trip.host["fingerprint"]  = got.contains("fingerprint") ? got["fingerprint"] : json(nullptr);
    trip.host["game_address"] = game.empty() ? trip.invite.address : game;
    trip.host["last_ok"]      = static_cast<int64>(std::time(nullptr));
    trip.host.erase("secret");
    trip.host.erase("password");
    if (trip.invite.open)
    {
        const auto local   = textIn(got, "local", "");
        trip.host["local"] = local.empty() ? trip.name : local;
        trip.host["shelf"] = got.contains("shelf") && got["shelf"].is_boolean() && got["shelf"].get<bool>();
    }
    coop::updateAway(trip.charid, trip.host);
    unkeep(trip.charid);
    ShowInfoFmt("visit: character {} arrived in {} as {}", trip.charid, textIn(trip.there, "name", "A world"), trip.host["login"].get<std::string>());
    return { { "visit", visitRow(trip.charid, trip.name, trip.host) } };
}

auto arriveCall(const Trip& trip) -> std::function<json()>
{
    if (trip.invite.open)
    {
        return [invite = trip.invite, request = trip.request, zip = trip.zip, keys = trip.keys]()
        {
            return coop::call(invite, "visitor:" + keys.vid, coop::fromHex(keys.vkey), request, *zip, 60000);
        };
    }
    return [invite = trip.invite, request = trip.request, zip = trip.zip]()
    {
        return coop::call(invite, "invite", coop::inviteKey(invite), request, *zip, 60000);
    };
}

auto visitStart(asio::any_io_executor executor, json req) -> Task<json>
{
    auto trip = tripBegin(req);
    if (!trip.resume)
    {
        const auto invite = trip.invite;
        const auto g      = co_await offMain(executor, [invite]()
                                             {
                                            return coop::hello(invite);
                                             });
        tripCheck(trip, g);
        if (trip.invite.open)
        {
            tripRegistered(trip, co_await offMain(executor, registerCall(trip)));
        }
        tripPack(trip);
    }
    json got;
    try
    {
        got = co_await offMain(executor, arriveCall(trip));
    }
    catch (const coop::Error& e)
    {
        tripRefused(trip, e);
    }
    co_return tripArrived(trip, got);
}

// The same trip with no server running: nothing else uses the database.
auto visitStartNow(const json& req) -> json
{
    auto trip = tripBegin(req);
    if (!trip.resume)
    {
        tripCheck(trip, coop::hello(trip.invite));
        if (trip.invite.open)
        {
            tripRegistered(trip, registerCall(trip)());
        }
        tripPack(trip);
    }
    json got;
    try
    {
        got = arriveCall(trip)();
    }
    catch (const coop::Error& e)
    {
        tripRefused(trip, e);
    }
    return tripArrived(trip, got);
}

// launcher_coop.come_home: the host hands the character back, it is put
// in place here, and the host is told so. Like a trip, the network steps run
// off the main thread.
struct Return
{
    unsigned                     charid = 0;
    json                         host;
    coop::Invite                 invite;
    std::string                  guest;
    coop::Bytes                  key;
    bool                         force = false;
    std::shared_ptr<coop::Bytes> zip   = std::make_shared<coop::Bytes>();
};

auto homeBegin(const json& req) -> Return
{
    const auto away = awayChar(account(req).id, req);
    if (!away.host.value("arrived", false))
    {
        throw Refused("That character has not arrived there. Use Cancel visit instead.");
    }
    Return back;
    back.charid         = away.charid;
    back.host           = away.host;
    back.invite.address = textIn(back.host, "address", "");
    back.invite.port    = back.host.value("port", 0);
    back.invite.world   = back.host.contains("world") ? textIn(back.host["world"], "name", "") : std::string();
    back.invite.open    = back.host.value("open", false);
    back.invite.pin     = textIn(back.host, "pin", "");
    back.guest          = "guest:" + textIn(back.host, "guest_id", "");
    back.key            = coop::fromHex(textIn(back.host, "gkey", ""));
    back.force          = req.contains("force") && req["force"].is_boolean() && req["force"].get<bool>();
    if (!back.invite.open)
    {
        throw Refused("Only a visit to an open world comes home from the 3DS.");
    }
    return back;
}

auto goHomeCall(const Return& back) -> std::function<json()>
{
    return [invite = back.invite, guest = back.guest, key = back.key, force = back.force, zip = back.zip]()
    {
        return coop::call(invite, guest, key, { { "op", "go_home" }, { "force", force } }, {}, 90000, zip.get());
    };
}

auto homeTakeIn(Return& back) -> json
{
    try
    {
        return coop::comeHome(*back.zip);
    }
    catch (const coop::Error& e)
    {
        if (e.code != "bad")
        {
            throw;
        }
        back.host["bad_return"] = true;
        coop::updateAway(back.charid, back.host);
        throw coop::Error(std::string(e.what()) + " Take back brings the character home as it last was.", "bad");
    }
}

auto confirmCall(const Return& back, const json& reply) -> std::function<json()>
{
    const json request = { { "op", "confirm_home" }, { "generation", reply.contains("generation") ? reply["generation"] : json() } };
    return [invite = back.invite, guest = back.guest, key = back.key, request]()
    {
        return coop::call(invite, guest, key, request, {}, 30000);
    };
}

// The host keeps its spent copy until it hears: nothing is lost either way.
void homeUnconfirmed(json& result)
{
    result["notes"].push_back("Your friend's world has not been told yet that the trip home is done.");
}

void homeDone(const Return& back, const json& result)
{
    back.zip->clear();
    unkeep(back.charid);
    ShowInfoFmt("visit: {} is home from {}", result.value("name", ""), back.invite.world);
}

auto visitHome(asio::any_io_executor executor, json req) -> Task<json>
{
    auto       back   = homeBegin(req);
    const auto reply  = co_await offMain(executor, goHomeCall(back));
    auto       result = homeTakeIn(back);
    try
    {
        co_await offMain(executor, confirmCall(back, reply));
    }
    catch (const coop::Error&)
    {
        homeUnconfirmed(result);
    }
    homeDone(back, result);
    co_return result;
}

// The same with no server running.
auto visitHomeNow(const json& req) -> json
{
    auto       back   = homeBegin(req);
    const auto reply  = goHomeCall(back)();
    auto       result = homeTakeIn(back);
    try
    {
        confirmCall(back, reply)();
    }
    catch (const coop::Error&)
    {
        homeUnconfirmed(result);
    }
    homeDone(back, result);
    return result;
}

auto isTrip(const json& req) -> bool
{
    const auto what = req.is_object() ? stringOf(req, "do") : std::string();
    return what == "visit_start" || what == "visit_home";
}

// visit_start and visit_home answered, as reply() answers the rest.
auto visitFailure(std::exception_ptr failed) -> std::string
{
    try
    {
        std::rethrow_exception(failed);
    }
    catch (const coop::Error& e)
    {
        return failure(e.what(), e.code == "check" ? "" : e.code);
    }
    catch (const Refused& e)
    {
        return failure(e.what(), "");
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("visit: {}", e.what());
        return failure("The server could not do that.", "");
    }
}

auto visitReply(json got) -> std::string
{
    got["ok"] = true;
    return got.dump(-1, ' ', false, json::error_handler_t::replace) + "\n";
}

auto startVisit(asio::any_io_executor executor, json req) -> Task<std::string>
{
    std::exception_ptr failed;
    try
    {
        if (stringOf(req, "do") == "visit_home")
        {
            co_return visitReply(co_await visitHome(executor, std::move(req)));
        }
        co_return visitReply(co_await visitStart(executor, std::move(req)));
    }
    catch (...)
    {
        failed = std::current_exception();
    }
    co_return visitFailure(failed);
}

// ----- requests -----

auto answer(const json& req) -> json
{
    const auto what = stringOf(req, "do");
    if (what == "hello")
    {
        return { { "v", VERSION }, { "min", MIN_APP }, { "name", "XI Forever Offline" },
                 { "features", json::array({ "squad", "hardcore" }) } };
    }
    const auto acc = account(req);
    if (what == "chars")
    {
        return doChars(acc.id);
    }
    if (what == "hc_list")
    {
        return doHardcoreList(acc.id);
    }
    if (what == "hc_create")
    {
        return doHardcoreCreate(acc, req);
    }
    if (what == "visits")
    {
        return doVisits(acc.id);
    }
    if (what == "visit_take_back" || what == "visit_cancel")
    {
        return doVisit(acc.id, what, req);
    }
    const auto charid = ownChar(acc.id, req);
    if (what == "squad")
    {
        return squad(charid);
    }
    if (what == "mate_new" || what == "mate_delete" || what == "mate_rename" || what == "mate_jobs" ||
        what == "mate_look" || what == "mate_behavior")
    {
        return doMate(charid, what, req);
    }
    throw Refused("Unknown request '" + what + "'.");
}

auto reply(const std::string& line) -> std::string
{
    json out;
    try
    {
        const auto req = json::parse(line);
        if (!req.is_object())
        {
            throw Refused("Not a request.");
        }
        out       = answer(req);
        out["ok"] = true;
    }
    catch (const Refused& e)
    {
        out = { { "ok", false }, { "error", e.what() } };
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("squad service: {}", e.what());
        out = { { "ok", false }, { "error", "The server could not do that." } };
    }
    return out.dump(-1, ' ', false, json::error_handler_t::replace) + "\n";
}

auto serve(Scheduler& scheduler, asio::ip::tcp::socket socket) -> Task<void>
{
    std::string           pending;
    std::array<char, 512> buffer{};
    try
    {
        while (socket.is_open() && !scheduler.closeRequested())
        {
            const auto got = co_await withTimeout(socket.async_read_some(asio::buffer(buffer), asio::use_awaitable), 30s);
            if (!got.has_value())
            {
                break;
            }
            pending.append(buffer.data(), got.value());
            for (auto end = pending.find('\n'); end != std::string::npos; end = pending.find('\n'))
            {
                const auto line = pending.substr(0, end);
                pending.erase(0, end + 1);
                auto        req = json::parse(line, nullptr, false);
                std::string out;
                if (isTrip(req))
                {
                    out = co_await startVisit(socket.get_executor(), std::move(req));
                }
                else
                {
                    out = reply(line);
                }
                co_await asio::async_write(socket, asio::buffer(out), asio::use_awaitable);
            }
            if (pending.size() > MAX_LINE)
            {
                break;
            }
        }
    }
    catch (const std::exception&)
    {
        // The client closes the connection once it has its answer.
    }
    asio::error_code ec;
    socket.close(ec);
}

auto listen(Scheduler& scheduler, std::shared_ptr<asio::ip::tcp::acceptor> acceptor) -> Task<void>
{
    while (!scheduler.closeRequested())
    {
        auto [ec, socket] = co_await acceptor->async_accept(asio::as_tuple(asio::use_awaitable));
        if (ec)
        {
            ShowErrorFmt("squad service: {}", ec.message());
            continue;
        }
        scheduler.postToMainThread(serve(scheduler, std::move(socket)));
    }
}

} // namespace

auto squadAsk(const std::string& line) -> std::string
{
    const auto req = json::parse(line, nullptr, false);
    if (!isTrip(req))
    {
        return reply(line);
    }
    try
    {
        return visitReply(stringOf(req, "do") == "visit_home" ? visitHomeNow(req) : visitStartNow(req));
    }
    catch (...)
    {
        return visitFailure(std::current_exception());
    }
}

void startSquadService(Scheduler& scheduler)
{
    const asio::ip::tcp::endpoint endpoint(asio::ip::make_address_v4("127.0.0.1"), PORT);

    auto acceptor = std::make_shared<asio::ip::tcp::acceptor>(scheduler.mainContext());
    acceptor->open(endpoint.protocol());
    acceptor->set_option(asio::socket_base::reuse_address(true));
    acceptor->bind(endpoint);
    acceptor->listen();
    scheduler.postToMainThread(listen(scheduler, acceptor));
}
