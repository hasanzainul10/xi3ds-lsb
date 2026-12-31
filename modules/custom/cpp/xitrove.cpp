/*
===========================================================================

  XITrove (XI: Forever Offline) - M1 server backend
  Account-wide virtual item storage, shared by the characters of one account.

  Tables: modules/custom/sql/xitrove.sql (warehouse_account, warehouse_item, warehouse_char, warehouse_log, and
  warehouse_merge for Merge Stacks).
  Off unless main.XITROVE_ENABLED is true (the launcher switch, M3).

  Transfer design ("design R", ffxiwarehouse-safety-followup-2026-11-21.md section 5):
    1. Every check runs before the SQL transaction: account eligibility (bots, test, away, co-op visitors, account
       status), owner binding, an earlier result for the same request id, the warehouse lock, the player's own
       combat and action state, the item itself (claimed so nothing else can touch it) and the item policy.
    2. One explicit InnoDB transaction changes database rows only: the account row is locked first, the request id is
       looked up again, the restore fence is checked, then char_inventory (conditional, affected rows checked),
       warehouse_item, warehouse_char + the character's '[WH]gen' char var, the account revision and last the request
       log row - the commit witness.
    3. Memory (the character's inventory, the char var cache) changes only once the commit is known. No generic
       Transaction take/give/split is used, so no SQL-writing undo and no onItemDrop script can run.
    4. When COMMIT does not answer cleanly the outcome is read back from the witness, under a lock, in a new explicit
       transaction (on a new connection if the old one died). If even that fails the server stops (fail closed):
       memory is never changed on a guess and nothing is ever undone with a compensating write.

  Lua API (globals, every one takes the player first; the account always comes from the server's own character):
    XiTroveInfo(player)                                -> used / capacity / rev / lock / whether a transfer is allowed now
    XiTrovePage(player, afterId, count)                -> one page of stored stacks (keyset paging, this account only)
    XiTroveItem(player, rowId)                         -> one stored stack with its full instance data
    XiTroveInvSlot(player, slot)                       -> an inventory slot as the server sees it, with its fingerprint
    XiTroveScope(player)                               -> 16 hex characters: world epoch + place + character + its creation time
    XiTrovePut(player, scope, reqid, slot, itemId, qty, fp) -> deposit (fp: XiTroveInvSlot's fingerprint of that instance)
    XiTroveTake(player, scope, reqid, rowId, itemId, qty)   -> withdraw into a free inventory slot
    XiTroveStatus(player, scope, reqid)                -> what became of a request id (read only)
    XiTroveVoid(player, scope, reqid)                  -> cancel a request id that was never carried out, for good
    XiTroveMerge(player, scope, reqid)                 -> join the account's plain partial stacks (see "Merge stacks")
    XiTroveAhPrice(player, itemId)                     -> suggested auction prices (see "Auction house from the trove")
    XiTroveList(player, scope, reqid, row, item, qty, p1, ps [, craft]) -> one whole trove row put up on the auction house
    XiTroveWorldPlace()                                -> 16 hex characters naming where this database runs
    XiTroveRecipe / XiTroveStock / XiTroveSynth        (2026-12-19) one craft out of storage (see "Crafting straight out of storage")
    XiTroveRecruit*(player, botId, ...)                (2026-12-11) a recruit's own bags: its character's inventory and
                                                       Mog Wardrobes, while it is offline (see "Recruits' own bags")
  M3: the four requests above are refused ("epoch") unless `scope` is the value XiTroveScope computes at that moment;
  put, take and void compare it inside their transaction, under the account lock, before the request id is looked up.
  The launcher replaces the world epoch when it restores a whole world, which ends the validity of every earlier scope.
  A generation ('[WH]gen' / warehouse_char.gen) is a random token, not a counter (see nextToken).
  The test-only API (XiTroveTest*) exists only in the xi_test binary (XITROVE_TEST_HOOKS, src/test/CMakeLists.txt).

===========================================================================
*/

#include "map/utils/moduleutils.h"

#include "common/database.h"
#include "common/earth_time.h"
#include "common/logging.h"
#include "common/lua.h"
#include "common/settings.h"
#include "common/timer.h"
#include "common/tracy.h"
#include "common/xi.h"

#include "map/ai/ai_container.h"
#include "map/ai/controllers/player_controller.h"
#include "map/ai/states/item_state.h"
#include "map/conflict_entry.h"
#include "map/conflict_instance.h"
#include "map/entities/char_entity.h"
#include "map/enums/chat_message_type.h"
#include "map/item_container.h"
#include "map/items/exdata.h"
#include "map/items/item.h"
#include "map/items/item_equipment.h"
#include "map/items/item_furnishing.h"
#include "map/items/item_usable.h"
#include "map/items/transaction.h"
#include "map/items/transactions/item_claim.h"
#include "map/lua/lua_base_entity.h"
#include "map/lua/lua_item.h"
#include "map/lua/luautils.h"
#include "map/notoriety_container.h"
#include "map/packets/c2s/validation.h"
#include "map/packets/s2c/0x01d_item_same.h"
#include "map/packets/s2c/0x01e_item_num.h"
#include "map/packets/s2c/0x020_item_attr.h"
#include "map/status_effect_container.h"
#include "map/treasure_pool.h"
#include "map/utils/charutils.h"
#include "map/utils/itemutils.h"
#include "map/utils/zoneutils.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstring>
#include <functional>
#include <map>
#include <optional>
#include <random>
#include <stdexcept>
#include <string>
#include <thread>
#include <tuple>
#include <unordered_set>
#include <vector>

#ifdef XITROVE_TEST_HOOKS
#include <atomic>
#include <cstdlib>
#include <deque>
#include <mutex>
#include <filesystem>
#include <system_error>
#endif

namespace
{

constexpr uint32 BotAccountBase  = 21000000; // bots.cpp / launcher_passport.py BOT_ACCOUNT_BASE
constexpr uint32 TestAccountBase = 20000000; // src/test/test_char.cpp MinTestAccId
constexpr uint32 ExtraSize       = 24;
constexpr uint32 MaxPageRows     = 50;
constexpr uint32 DefaultCapacity = 1000;
constexpr uint32 MaxCapacity     = 65535; // warehouse_account.capacity is a smallint unsigned
constexpr int32  MaxGeneration   = 2000000000; // generation tokens are drawn from 1..MaxGeneration (fits the int char var)
constexpr int32  MaxEpochPart    = 2147483646; // each of the two world-epoch numbers is 1..MaxEpochPart

const std::string GenVar = "[WH]gen";

// Hardcore characters (late/hardcore.lua: [HC]Mode 1 Iron, 2 Steel, 3 Silver, 4 Randomized, 6 Era) do not share the account's
// trove: "no trades or deliveries from other characters". Each one has its own trove instead: the warehouse_item rows
// whose `owner` is that character ("<charid>:<creation time as a unix time>", so a later character that gets the same
// id does not inherit them). '' = the account's shared trove. Everything else - the account row, its lock, revision,
// request log, the restore fence and the generation tokens - stays per account, so the safety rules are unchanged.
const std::string HardcoreVar = "[HC]Mode";
// the same owner text in SQL, for a character `c` (squad bag rescue): '' unless that character is hardcore
// (a macro: the database layer checks its queries at compile time, so they must stay string literals)
#define XITROVE_OWNER_OF_W                                                                                                 \
    "COALESCE((SELECT CONCAT(c.charid, ':', CAST(UNIX_TIMESTAMP(c.timecreated) AS UNSIGNED)) FROM chars c "                \
    "JOIN char_vars hv ON hv.charid = c.charid AND hv.varname = '[HC]Mode' AND hv.value IN (1, 2, 3, 4, 6) "               \
    "WHERE c.charid = w.owner_charid), '')"

// The world epoch: two numbers in server_variables. Made by this module when missing (ensureEpoch), replaced only by
// the launcher as part of a verified whole-world restore (launcher_trove.py writes the same two names).
const std::string EpochVarA = "[XITrove]WorldA";
const std::string EpochVarB = "[XITrove]WorldB";

using Extra = std::array<uint8, ExtraSize>;

// ---------------------------------------------------------------------------------------------------------------------
// Module state
// ---------------------------------------------------------------------------------------------------------------------

bool        moduleEnabled = false; // main.XITROVE_ENABLED and the OnInit checks passed
bool        mergeAvailable = false; // ...and warehouse_merge is there and InnoDB (Merge Stacks; without it everything else works)
bool        bagsAvailable  = false; // ...and warehouse_squad_item is there and InnoDB (squad bags; without it everything else works)
bool        recruitsAvailable = false; // (2026-12-11) ...and the bags too, and the character tables recruits' bags write are InnoDB
bool        craftAvailable = false; // (2026-12-18) ...and warehouse_craft is there and InnoDB (craft storage and drops to the trove)
std::string disabledReason;

#ifdef XITROVE_TEST_HOOKS
// Test-only switches. They exist only in the xi_test binary, never in xi_map.
struct TestHooks
{
    bool        allowTestAccounts = true;  // test characters live on accounts >= 20,000,000
    std::string fault;                     // see XiTroveTestSetFault
    int         faultStep = 0;
    bool        halted    = false;         // set by failClosed instead of terminating the test process
    std::string haltReason;
    int         memoryApplies  = 0;        // memory changes applied after a known commit
    int         resolves       = 0;        // ambiguous outcomes that were read back from the witness
    std::string lastResolution;            // "committed" / "not-committed"
    std::string placeSalt;                 // stands for "the same database running somewhere else" in the scope
    std::vector<int32> nextTokens;         // generation tokens to hand out next, in order (to stage a collision)
    std::vector<std::string> events;
    bool        rankCapacity = false;      // (2026-12-16) sizes by nation rank: off after reset() so the older tests keep 1000 / 150
};

TestHooks testHooks;

// faults can be combined with '+', e.g. "commit-acklost+resolve-fail"
auto faultIs(const char* name) -> bool
{
    const std::string wanted(name);
    std::size_t       start = 0;
    while (start <= testHooks.fault.size())
    {
        const auto end = testHooks.fault.find('+', start);
        if (testHooks.fault.compare(start, end == std::string::npos ? std::string::npos : end - start, wanted) == 0)
        {
            return true;
        }
        if (end == std::string::npos)
        {
            break;
        }
        start = end + 1;
    }
    return false;
}

// Make the calling thread's own database connection die: the server closes a connection idle for wait_timeout seconds.
void testKillOwnConnection()
{
    db::preparedStmt("SET SESSION wait_timeout = 1");
    std::this_thread::sleep_for(std::chrono::milliseconds(2500));
}
#endif

// A refusal decided while the transfer transaction is open (the transaction is rolled back).
struct Refusal : std::runtime_error
{
    explicit Refusal(std::string refusalCode)
    : std::runtime_error("refused: " + refusalCode)
    , code(std::move(refusalCode))
    {
    }

    std::string code;
};

// The request id turned out to be completed already (found under the account lock).
struct ReplayFound : std::runtime_error
{
    ReplayFound()
    : std::runtime_error("request already completed")
    {
    }
};

// A statement failed or changed an unexpected number of rows.
struct StatementFailed : std::runtime_error
{
    explicit StatementFailed(const std::string& what)
    : std::runtime_error(what)
    {
    }
};

// ---------------------------------------------------------------------------------------------------------------------
// Fail closed
// ---------------------------------------------------------------------------------------------------------------------

// The database outcome of a transfer could not be established, or memory could not be made to match a known commit.
// The server stops, like the database layer itself does when the database can no longer be used
// (caching_database.cpp runWithRetry): the database is consistent, and every character's memory is rebuilt from it
// at the next login. In the test binary the module halts instead and the character is logged out, so a test can look.
// (terminateProcess is only called outside the test binary: defined there only, or gcc and clang stop the test build
// on an unused function)
#ifndef XITROVE_TEST_HOOKS
[[noreturn]] void terminateProcess(const std::string& reason)
{
    ShowCriticalFmt("[XITrove] FAIL CLOSED: {}. Stopping the map server; the database holds the truth.", reason);
    std::this_thread::sleep_for(std::chrono::seconds(1));
    std::terminate();
}
#endif

void failClosed(CCharEntity* PChar, const std::string& reason)
{
#ifdef XITROVE_TEST_HOOKS
    ShowCriticalFmt("[XITrove] FAIL CLOSED (test build: module halted, character logged out): {}", reason);
    testHooks.halted     = true;
    testHooks.haltReason = reason;
    testHooks.events.push_back("halt:" + reason);
    if (PChar)
    {
        charutils::ForceLogout(PChar);
    }
#else
    std::ignore = PChar;
    terminateProcess(reason);
#endif
}

auto halted() -> bool
{
#ifdef XITROVE_TEST_HOOKS
    return testHooks.halted;
#else
    return false;
#endif
}

// ---------------------------------------------------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------------------------------------------------

auto toHex(const uint8* data, std::size_t size) -> std::string
{
    static constexpr char digits[] = "0123456789abcdef";
    std::string           out;
    out.reserve(size * 2);
    for (std::size_t i = 0; i < size; ++i)
    {
        out.push_back(digits[data[i] >> 4]);
        out.push_back(digits[data[i] & 0x0F]);
    }
    return out;
}

// 64-bit FNV-1a over everything that persists an item instance: id, quantity, signature and the 24 extra bytes.
// Two stacks with the same fingerprint are the same thing in every respect the database keeps.
auto fingerprint(uint16 itemId, uint32 quantity, const std::string& signature, const uint8* extra) -> std::string
{
    uint64 hash = 1469598103934665603ULL;
    auto   mix  = [&hash](uint8 byte)
    {
        hash ^= byte;
        hash *= 1099511628211ULL;
    };

    mix(static_cast<uint8>(itemId & 0xFF));
    mix(static_cast<uint8>(itemId >> 8));
    for (int shift = 0; shift < 32; shift += 8)
    {
        mix(static_cast<uint8>((quantity >> shift) & 0xFF));
    }
    for (const char c : signature)
    {
        mix(static_cast<uint8>(c));
    }
    mix(0);
    for (uint32 i = 0; i < ExtraSize; ++i)
    {
        mix(extra[i]);
    }

    std::array<uint8, 8> bytes{};
    for (std::size_t i = 0; i < bytes.size(); ++i)
    {
        bytes[i] = static_cast<uint8>((hash >> (56 - 8 * i)) & 0xFF);
    }
    return toHex(bytes.data(), bytes.size());
}

// A stored instance's extra bytes: exactly 24, as every deposit writes them. Anything else (NULL, short, long) is a
// damaged row: it is never padded or cut into "some" instance, the caller refuses it ("corrupt") and leaves it alone.
auto blobToExtra(const std::string& bytes) -> std::optional<Extra>;

// The raw bytes of a row's extra column; SQL NULL reads as no bytes at all.
template <typename R>
auto rawExtraOf(const R& rset) -> std::string
{
    return rset->isNull("extra") ? std::string() : rset->getBlobBytes("extra");
}

auto blobToExtra(const std::string& bytes) -> std::optional<Extra>
{
    if (bytes.size() != ExtraSize)
    {
        return std::nullopt;
    }
    Extra extra{};
    std::memcpy(extra.data(), bytes.data(), ExtraSize);
    return extra;
}

auto validReqId(const std::string& reqid) -> bool
{
    if (reqid.empty() || reqid.size() > 32)
    {
        return false;
    }
    for (const char c : reqid)
    {
        const bool ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '-' || c == '_';
        if (!ok)
        {
            return false;
        }
    }
    return true;
}

auto validFingerprint(const std::string& fp) -> bool
{
    if (fp.size() != 16)
    {
        return false;
    }
    for (const char c : fp)
    {
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')))
        {
            return false;
        }
    }
    return true;
}

// A Lua number that is a whole number within [min, max].
auto toUInt(const sol::object& value, uint32 minValue, uint32 maxValue) -> std::optional<uint32>
{
    // (a missing argument is an object without a Lua state: asking for its type would crash)
    if (!value.valid() || value.get_type() != sol::type::number)
    {
        return std::nullopt;
    }
    const double number = value.as<double>();
    if (number != number || number < static_cast<double>(minValue) || number > static_cast<double>(maxValue) ||
        static_cast<double>(static_cast<uint32>(number)) != number)
    {
        return std::nullopt;
    }
    return static_cast<uint32>(number);
}

auto toText(const sol::object& value) -> std::optional<std::string>
{
    if (!value.valid() || value.get_type() != sol::type::string)
    {
        return std::nullopt;
    }
    return value.as<std::string>();
}

auto toChar(CLuaBaseEntity* player) -> CCharEntity*
{
    if (player == nullptr || player->GetBaseEntity() == nullptr || player->GetBaseEntity()->objtype != TYPE_PC)
    {
        return nullptr;
    }
    return static_cast<CCharEntity*>(player->GetBaseEntity());
}

// A refusal: ok = false, a short code for the client and, after a colon, which rule refused ("account:bot" ...).
auto refuse(const std::string& code) -> sol::table
{
    sol::table out   = ::lua.create_table();
    const auto colon = code.find(':');
    out["ok"]        = false;
    out["code"]      = code.substr(0, colon);
    if (colon != std::string::npos)
    {
        out["detail"] = code.substr(colon + 1);
    }
    return out;
}

// Runs a statement inside the transfer transaction; a failure becomes an exception (and so a ROLLBACK).
template <typename R>
auto must(R&& rset, const char* step) -> R
{
    if (!rset)
    {
        throw StatementFailed(std::string("statement failed: ") + step);
    }
    return std::forward<R>(rset);
}

template <typename R>
void mustAffect(const R& rset, uint32 rows, const char* step)
{
    if (!rset)
    {
        throw StatementFailed(std::string("statement failed: ") + step);
    }
    if (rset->rowsAffected() != rows)
    {
        throw Refusal("sync"); // the database did not hold what memory said: nothing is changed
    }
}

// An upsert: 1 (inserted) or 2 (updated) rows; 0 means the SELECT feeding it found nothing (the character is gone).
template <typename R>
void mustAffectAny(const R& rset, const char* step)
{
    if (!rset)
    {
        throw StatementFailed(std::string("statement failed: ") + step);
    }
    if (rset->rowsAffected() == 0)
    {
        throw Refusal("sync");
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Explicit transaction runner
// ---------------------------------------------------------------------------------------------------------------------
//
// db::transaction() reports only true/false and, after a failed COMMIT, sends a ROLLBACK and reports false - the
// caller cannot tell "rolled back" from "committed, acknowledgement lost". This runner tells the three outcomes apart:
//   Committed     - COMMIT answered success.
//   NotCommitted  - the work threw before COMMIT was sent; a ROLLBACK was sent (a dead session is rolled back by the
//                   server), so this transaction can never commit.
//   Unknown       - COMMIT was sent and did not answer success: the caller must read the witness back (resolve).
// It runs on the calling thread's one connection, like db::transaction, and marks that connection as in a transaction
// so a lost connection is never silently retried in autocommit mode (caching_database.cpp runWithRetry).

enum class TxOutcome
{
    Committed,
    NotCommitted,
    Unknown,
    Unsafe, // START TRANSACTION failed and the session could not be rolled back: its state is unknown
};

// Leaves the connection with no open transaction. Outside a transaction a lost connection is rebuilt by the database
// layer (the old session, and with it any open transaction, is rolled back by the server). If a session that is still
// alive cannot roll back, an implicit COMMIT by the next START TRANSACTION could persist a partial transfer: stop.
void ensureNoOpenTransaction(CCharEntity* PChar)
{
    if (!db::preparedStmt("ROLLBACK"))
    {
        failClosed(PChar, "could not make sure the connection has no open transaction");
    }
}

// `transfer`: the transaction of a deposit or withdrawal (the only one the test build's COMMIT faults apply to).
auto runTransaction(const std::function<void()>& work, bool transfer = false) -> TxOutcome
{
#ifndef XITROVE_TEST_HOOKS
    std::ignore = transfer;
#endif
    auto& database = db::getDatabase();
    if (database.isInTransaction())
    {
        // Never nest: START TRANSACTION would commit the outer transaction. XITrove is always called outside one.
        throw StatementFailed("XITrove transfer called inside another transaction");
    }

    // START TRANSACTION runs outside the in-transaction mark, so the database layer handles a lost connection itself:
    // it reconnects (the old session, and anything it opened, is dropped and rolled back by the server) and retries,
    // or terminates when it cannot (caching_database.cpp runWithRetry). A null answer therefore comes from a session
    // that is still alive, and may or may not have opened a transaction (an error after the server started it, an
    // answer lost). Left open, it would silently swallow every later autocommit statement of this thread. So the
    // session is rolled back here; if even that fails its state is unknown and the caller must fail closed.
    bool started = db::preparedStmt("START TRANSACTION") != nullptr;
#ifdef XITROVE_TEST_HOOKS
    if (started && transfer && faultIs("start-acklost"))
    {
        started = false; // the server opened the transaction; the caller is told it failed
    }
#endif
    if (!started)
    {
        bool rolledBack = db::preparedStmt("ROLLBACK") != nullptr;
#ifdef XITROVE_TEST_HOOKS
        if (transfer && faultIs("start-rollback-fail"))
        {
            rolledBack = false;
        }
#endif
        return rolledBack ? TxOutcome::NotCommitted : TxOutcome::Unsafe;
    }

    database.setInTransaction(true);
    const auto scope = xi::finally(
        [&database]
        {
            database.setInTransaction(false);
        });

    try
    {
        work();
    }
    catch (...)
    {
        db::preparedStmt("ROLLBACK");
        throw;
    }

#ifdef XITROVE_TEST_HOOKS
    if (transfer && faultIs("commit-rollback"))
    {
        // COMMIT "failed" and the server rolled back, but the caller is told nothing more than "no clean answer".
        db::preparedStmt("ROLLBACK");
        return TxOutcome::Unknown;
    }
    if (transfer && faultIs("commit-acklost"))
    {
        // COMMIT succeeded on the server, the acknowledgement never arrived.
        db::preparedStmt("COMMIT");
        return TxOutcome::Unknown;
    }
    if (transfer && faultIs("kill-before-commit"))
    {
        testKillOwnConnection(); // the server drops the session (and rolls back) before COMMIT arrives
    }
#endif

    if (!db::preparedStmt("COMMIT"))
    {
        db::preparedStmt("ROLLBACK"); // a live session must not keep a transaction open; a dead one is gone already
        return TxOutcome::Unknown;
    }

#ifdef XITROVE_TEST_HOOKS
    if (transfer && faultIs("kill-after-commit"))
    {
        testKillOwnConnection(); // committed; the connection then dies before the answer is used
        return TxOutcome::Unknown;
    }
#endif

    return TxOutcome::Committed;
}

#ifdef XITROVE_TEST_HOOKS
void testRaceVoidAt(int step); // (with the cancellation code) a second connection cancels while a transfer is open

void faultAt(int step, const char* name)
{
    testRaceVoidAt(step);
    if (testHooks.faultStep == step && faultIs("throw"))
    {
        throw StatementFailed(std::string("injected fault at step ") + std::to_string(step) + " (" + name + ")");
    }
    if (testHooks.faultStep == step && faultIs("kill"))
    {
        testKillOwnConnection(); // the next statement finds the connection gone (no retry inside a transaction)
    }
}
#define XITROVE_FAULT(step, name) faultAt(step, name)
#else
#define XITROVE_FAULT(step, name) ((void)0)
#endif

// ---------------------------------------------------------------------------------------------------------------------
// Account eligibility, owner binding, lock and restore fence
// ---------------------------------------------------------------------------------------------------------------------

struct AccountView
{
    uint32      accid = 0;
    uint32      capacity = DefaultCapacity;
    uint64      rev       = 0;
    std::string lockState;
    std::string lockDetail;
    std::string owner; // '' = the account's shared trove; a hardcore character's own trove otherwise (see HardcoreVar)
    uint32      rank = 0; // (2026-12-16) the nation rank the sizes follow (rankReached); 0 = not read
};

auto configuredCapacity() -> uint32
{
    const auto value = settings::get<uint32>("main.XITROVE_CAPACITY");
    if (value == 0 || value > MaxCapacity)
    {
        return DefaultCapacity;
    }
    return value;
}

// (2026-12-16, owner: "more room in the trove and the squad bags, unlocked by rank ups in the city missions")
// With main.XITROVE_RANK_CAPACITY the sizes grow with nation rank: the trove 1000 + 200 per rank (1200 at rank 1, 3000
// at rank 10), a squad mate's bag 100 + 40 per rank (500 at rank 10). Never below the configured sizes, so nobody gets
// less room than before. The rank is the highest the ACCOUNT ever reached in any nation (rankReached): changing
// nation or starting a character over keeps the room. Stacks above a smaller size stay; only new ones wait.
constexpr uint32 RankTroveBase = 1000;
constexpr uint32 RankTroveStep = 200;
constexpr uint32 RankBagBase   = 100;
constexpr uint32 RankBagStep   = 40;
constexpr uint32 RankMax       = 10;

auto rankCapacityOn() -> bool
{
#ifdef XITROVE_TEST_HOOKS
    return testHooks.rankCapacity; // (the test binary: XiTroveTest.setRankCapacity)
#else
    return settings::get<bool>("main.XITROVE_RANK_CAPACITY");
#endif
}

auto byRank(uint32 configured, uint32 base, uint32 step, uint32 rank) -> uint32
{
    if (!rankCapacityOn())
    {
        return configured;
    }
    const uint32 r = std::clamp<uint32>(rank, 1, RankMax);
    return std::min(MaxCapacity, std::max(configured, base + step * r));
}

auto troveCapacityFor(uint32 rank) -> uint32
{
    return byRank(configuredCapacity(), RankTroveBase, RankTroveStep, rank);
}

// the character's own highest rank as it plays now (all three nations: a nation change keeps the old rank)
auto liveRank(CCharEntity* PChar) -> uint32
{
    return std::max({ static_cast<uint32>(PChar->profile.rank[0]), static_cast<uint32>(PChar->profile.rank[1]), static_cast<uint32>(PChar->profile.rank[2]) });
}

// Who may use XITrove at all. Runs first, before any XITrove row is read, made or changed. "" = eligible.
auto eligibility(CCharEntity* PChar) -> std::string
{
    if (!moduleEnabled)
    {
        return "disabled";
    }
    if (halted())
    {
        return "halted";
    }
    if (PChar == nullptr || PChar->accid == 0)
    {
        return "account:none";
    }

#ifdef XITROVE_TEST_HOOKS
    // Test build only: the test engine makes its accounts as MAX(id) + 1 with the login TEST_<id>, which lands above
    // the bot accounts once bots exist. Those accounts (and only while allowed) skip the two id-range rules below.
    bool testEngineAccount = false;
    if (testHooks.allowTestAccounts)
    {
        const auto login   = db::preparedStmt("SELECT login FROM accounts WHERE id = ?", PChar->accid);
        testEngineAccount  = login && login->next() && login->get<std::string>("login") == fmt::format("TEST_{}", PChar->accid);
    }
    if (!testEngineAccount)
#endif
    {
        if (PChar->accid >= BotAccountBase)
        {
            return "account:bot"; // bot players
        }
        if (PChar->accid >= TestAccountBase)
        {
            return "account:test"; // the test engine's accounts
        }
    }

    // Co-op visitor, signal 1: the launcher sets COOP_GUEST = 1 on a visitor (launcher_passport.py import_guest).
    if (PChar->getCharVar("COOP_GUEST") == 1)
    {
        return "visitor";
    }

    // The account itself: it must exist, be in normal standing and not be the co-op away account.
    const auto account = db::preparedStmt("SELECT login, status FROM accounts WHERE id = ?", PChar->accid);
    if (!account)
    {
        return "busy";
    }
    if (!account->next())
    {
        return "account:missing";
    }
    if (account->get<std::string>("login") == "coopaway")
    {
        return "account:away";
    }
    if ((account->get<uint32>("status") & 0x01) == 0)
    {
        return "account:status";
    }

    // Co-op visitor, signal 2: an active coop_guest row for this character AND account. A world that never used co-op
    // has no coop_guest table: that is not an error. A query that fails is (refused, never allowed).
    const auto table = db::preparedStmt("SELECT COUNT(*) AS n FROM information_schema.TABLES "
                                        "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'coop_guest'");
    if (!table || !table->next())
    {
        return "busy";
    }
    if (table->get<uint32>("n") > 0)
    {
        const auto guest = db::preparedStmt("SELECT COUNT(*) AS n FROM coop_guest WHERE charid = ? AND accid = ? AND state <> 'gone'",
                                            PChar->id,
                                            PChar->accid);
        if (!guest || !guest->next())
        {
            return "busy";
        }
        if (guest->get<uint32>("n") > 0)
        {
            return "visitor";
        }
    }

    return "";
}

void persistLock(uint32 accid, const std::string& state, const std::string& detail)
{
    ShowCriticalFmt("[XITrove] account {} locked ({}): {}", accid, state, detail);
    // only the first reason is kept; a lock is never lifted by the module
    db::preparedStmt("UPDATE warehouse_account SET lock_state = ?, lock_detail = ?, locked_at = NOW() WHERE accid = ? AND lock_state = ''",
                     state,
                     detail.substr(0, 250),
                     accid);
}

auto isHardcore(CCharEntity* PChar) -> bool
{
    const auto mode = PChar->getCharVar(HardcoreVar);
    return (mode >= 1 && mode <= 4) || mode == 6; // 6 = Era (2026-12-14, src/map/utils/hardcoreutils.h EraMode)
}

// '' for a normal character; a hardcore character's own owner text (the same text XITROVE_OWNER_OF_W makes); nullopt: unreadable
auto ownerOf(CCharEntity* PChar) -> std::optional<std::string>
{
    if (!isHardcore(PChar))
    {
        return std::string();
    }
    const auto rset = db::preparedStmt("SELECT CONCAT(charid, ':', CAST(UNIX_TIMESTAMP(timecreated) AS UNSIGNED)) AS owner FROM chars WHERE charid = ?", PChar->id);
    if (!rset || !rset->next())
    {
        return std::nullopt;
    }
    return rset->get<std::string>("owner");
}

// warehouse_item.owner (2026-12-04): added by the server itself when a database from before it is used, so a world
// never runs XITrove without it (every trove query reads it).
auto ensureOwnerColumn(std::string& problem) -> bool
{
    db::preparedStmt("ALTER TABLE warehouse_item ADD COLUMN IF NOT EXISTS `owner` varchar(24) NOT NULL DEFAULT '' AFTER `accid`");
    db::preparedStmt("ALTER TABLE warehouse_item ADD INDEX IF NOT EXISTS `accid_owner_id` (`accid`, `owner`, `id`)");
    const auto rset = db::preparedStmt("SELECT COUNT(*) AS n FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() "
                                       "AND TABLE_NAME = 'warehouse_item' AND COLUMN_NAME = 'owner'");
    if (!rset || !rset->next() || rset->get<uint32>("n") != 1)
    {
        problem = "warehouse_item has no owner column and it could not be added (hardcore characters' own troves)";
        return false;
    }
    return true;
}

// warehouse_craft (2026-12-18): made by the server itself in a world from before it, as xitrove.sql does.
auto ensureCraftTable() -> bool
{
    return db::preparedStmt("CREATE TABLE IF NOT EXISTS `warehouse_craft` ("
                            "`accid` int(10) unsigned NOT NULL, "
                            "`owner` varchar(24) NOT NULL DEFAULT '', "
                            "`itemid` smallint(5) unsigned NOT NULL, "
                            "`quantity` int(10) unsigned NOT NULL, "
                            "`stored_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP, "
                            "PRIMARY KEY (`accid`, `owner`, `itemid`)"
                            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci") != nullptr;
}

// warehouse_account.rank_reached (2026-12-16): the highest nation rank the account ever reached, kept so that a nation
// change or a character started over (its profile is new) never takes room away. Added like the owner column.
auto ensureRankColumn(std::string& problem) -> bool
{
    db::preparedStmt("ALTER TABLE warehouse_account ADD COLUMN IF NOT EXISTS `rank_reached` tinyint(3) unsigned NOT NULL DEFAULT 0 AFTER `capacity`");
    const auto rset = db::preparedStmt("SELECT COUNT(*) AS n FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() "
                                       "AND TABLE_NAME = 'warehouse_account' AND COLUMN_NAME = 'rank_reached'");
    if (!rset || !rset->next() || rset->get<uint32>("n") != 1)
    {
        problem = "warehouse_account has no rank_reached column and it could not be added (sizes by nation rank)";
        return false;
    }
    return true;
}

// The rank the sizes follow. A hardcore character's own trove: that character's own rank only. The account's trove:
// the highest of what the account reached before, this character now, and the account's other characters (a rank-up
// made while XITrove was off counts too); a higher one is written back, never a lower one.
auto rankReached(CCharEntity* PChar, uint32 accid, const std::string& owner, uint32 stored) -> uint32
{
    const uint32 live = liveRank(PChar);
    if (!owner.empty())
    {
        return live;
    }
    uint32     reached = std::max(stored, live);
    const auto others  = db::preparedStmt("SELECT COALESCE(MAX(GREATEST(p.rank_sandoria, p.rank_bastok, p.rank_windurst)), 0) AS r "
                                          "FROM chars c JOIN char_profile p ON p.charid = c.charid WHERE c.accid = ?",
                                          accid);
    if (others && others->next())
    {
        reached = std::max(reached, others->get<uint32>("r"));
    }
    reached = std::min(reached, RankMax);
    if (reached > stored)
    {
        db::preparedStmt("UPDATE warehouse_account SET rank_reached = GREATEST(rank_reached, ?) WHERE accid = ?", reached, accid);
    }
    return reached;
}

// Reads (and on first use makes) the account's row, and checks that the row belongs to this account and not to an
// earlier account that had the same id (account ids are handed out as MAX(id) + 1, and co-op visitor accounts are
// deleted). Call only after eligibility(). Returns "" or a refusal code.
// (2026-12-04) view.owner: which trove of the account this character uses (see HardcoreVar).
auto loadAccount(CCharEntity* PChar, AccountView& view) -> std::string
{
    view.accid = PChar->accid;
    if (const auto owner = ownerOf(PChar))
    {
        view.owner = *owner;
    }
    else
    {
        return "busy";
    }

    for (int attempt = 0; attempt < 2; ++attempt)
    {
        const auto rset = db::preparedStmt("SELECT wa.capacity, wa.rank_reached, wa.rev, wa.lock_state, wa.lock_detail, "
                                           "(a.id IS NOT NULL AND wa.owner_login = a.login AND wa.owner_created <=> a.timecreate) AS bound "
                                           "FROM warehouse_account wa LEFT JOIN accounts a ON a.id = wa.accid WHERE wa.accid = ?",
                                           view.accid);
        if (!rset)
        {
            return "busy";
        }

        if (rset->next())
        {
            const auto capacity = rset->get<uint32>("capacity");
            view.rank           = rankReached(PChar, view.accid, view.owner, rset->get<uint32>("rank_reached"));
            view.capacity       = capacity == 0 ? troveCapacityFor(view.rank) : capacity; // (an account's own size still wins)
            view.rev            = rset->get<uint64>("rev");
            view.lockState      = rset->get<std::string>("lock_state");
            view.lockDetail     = rset->get<std::string>("lock_detail");

            if (rset->get<uint32>("bound") != 1)
            {
                if (view.lockState.empty())
                {
                    persistLock(view.accid, "owner", "the account's login or creation time differs from the trove's owner (reused account id?)");
                }
                view.lockState = "owner";
                return "owner";
            }
            return "";
        }

        // First use by an eligible account: bind the row to this account's login and creation time.
        if (!db::preparedStmt("INSERT IGNORE INTO warehouse_account (accid, owner_login, owner_created) "
                              "SELECT id, login, timecreate FROM accounts WHERE id = ?",
                              view.accid))
        {
            return "busy";
        }
    }

    return "busy";
}

struct FenceIssue
{
    std::string state;  // "restored" or "foreign"
    std::string detail;
};

// The restore fence, for the whole account. Every character that ever transferred has warehouse_char.gen equal to
// its '[WH]gen' char var. A character restored from an older snapshot (its char vars travel with it) differs, and so
// does a warehouse restored on its own. Deleted characters drop out, and so does a row whose character id now belongs
// to a newer character (another chars.timecreated). A character away on a co-op visit keeps its row and its frozen
// char vars, so it still matches.
// (2026-12-09, Discord: "Your trove is closed" after a character was deleted) "Deleted" includes a character that is
// still in chars with accid 0: the launcher's delete (launcher_charcards.delete_character, the co-op guest removal)
// keeps the row, renamed, and deletes its char vars, '[WH]gen' with them, so it matched the join and locked the whole
// account. It can never log in again; the launcher's preflight (launcher_trove.fence_issues) leaves it out the same way.
auto checkFence(uint32 accid) -> std::optional<FenceIssue>
{
    const auto known = db::preparedStmt("SELECT wc.charid AS charid, wc.gen AS gen, cv.value AS value, "
                                        "(cv.charid IS NULL) AS novar "
                                        "FROM warehouse_char wc "
                                        "JOIN chars c ON c.charid = wc.charid AND c.timecreated <=> wc.char_created AND c.accid <> 0 "
                                        "LEFT JOIN char_vars cv ON cv.charid = wc.charid AND cv.varname = '[WH]gen' "
                                        "WHERE wc.accid = ?",
                                        accid);
    if (!known)
    {
        throw StatementFailed("restore fence read failed");
    }
    while (known->next())
    {
        const auto charid = known->get<uint32>("charid");
        const auto gen    = known->get<uint32>("gen");
        if (known->get<uint32>("novar") == 1)
        {
            return FenceIssue{ "restored", fmt::format("character {} has no [WH]gen but the trove expects {}", charid, gen) };
        }
        const auto value = known->get<int32>("value");
        if (value < 0 || static_cast<uint32>(value) != gen)
        {
            return FenceIssue{ "restored", fmt::format("character {} has [WH]gen {} but the trove expects {}", charid, value, gen) };
        }
    }

    const auto unknown = db::preparedStmt("SELECT c.charid AS charid, cv.value AS value FROM chars c "
                                          "JOIN char_vars cv ON cv.charid = c.charid AND cv.varname = '[WH]gen' "
                                          "LEFT JOIN warehouse_char wc ON wc.accid = c.accid AND wc.charid = c.charid AND wc.char_created <=> c.timecreated "
                                          "WHERE c.accid = ? AND wc.charid IS NULL",
                                          accid);
    if (!unknown)
    {
        throw StatementFailed("restore fence read failed");
    }
    if (unknown->next())
    {
        return FenceIssue{ "foreign",
                           fmt::format("character {} has [WH]gen {} but this trove has no record of it (loaded from another world, or an older trove restored)",
                                       unknown->get<uint32>("charid"),
                                       unknown->get<int32>("value")) };
    }

    return std::nullopt;
}

// Is the player in a fight: its own engagement, or a monster that goes for it now.
auto inCombat(CCharEntity* PChar) -> bool
{
    // Combat: the player's own engagement, or monsters that hold enmity on the player (its notoriety list). A squad
    // mate's or trust's fight is not the player's.
    // (2026-12-15, Discord Jaymz: the trove refused while the party fought) a monster's hate list holds a party member who
    // only stood near a fight; it is combat for the player when one of them is going for the player now.
    if (PChar->PAI->IsEngaged())
    {
        return true;
    }

    for (auto* PEnemy : *PChar->PNotorietyContainer)
    {
        if (PEnemy != nullptr && PEnemy->isAlive() && PEnemy->GetBattleTarget() == PChar)
        {
            return true;
        }
    }

    return false;
}

// The player's own state, for transfers only (reading is allowed in combat). "" = a transfer may run now.
// toUse (2026-12-28): an item is used straight from the trove, which a fight does not stop.
auto transferBlock(CCharEntity* PChar, bool toUse = false) -> std::string
{
    if (!toUse && inCombat(PChar))
    {
        return "combat";
    }

    // The native packet guards: jailed, dead, crafting, fishing, sitting, mounted, charmed,
    // prevented from acting, in an event, engaged, any non-normal status (zoning, shutdown...), Monstrosity.
    PacketValidator      validator(PChar);
    PacketValidationResult result = validator.blockedBy({ BlockedState::Jailed,
                                                          BlockedState::Dead,
                                                          BlockedState::Crafting,
                                                          // (2026-12-15, Discord Jaymz) resting (/heal) does not stop a transfer
                                                          BlockedState::Fishing,
                                                          BlockedState::Sitting,
                                                          BlockedState::Mounted,
                                                          BlockedState::Charmed,
                                                          BlockedState::PreventAction,
                                                          BlockedState::InEvent,
                                                          BlockedState::AbnormalStatus,
                                                          BlockedState::Monstrosity });
    if (!result.valid())
    {
        return "state";
    }
    if (!toUse)
    {
        PacketValidator engaged(PChar);
        if (const PacketValidationResult free = engaged.blockedBy({ BlockedState::Engaged }); !free.valid())
        {
            return "state";
        }
    }

    if (PChar->loc.zone == nullptr)
    {
        return "state";
    }

    // Any action in progress (casting, using an item, a weapon skill...), an open item transaction of any kind
    // (trade, synthesis, item use, bazaar purchase...) or a pending trade request.
    // (toUse: fighting is a state too; it may be left for the item exactly when the game itself would allow that)
    if ((toUse ? !PChar->PAI->CanChangeState() : !PChar->PAI->IsStateStackEmpty()) || PChar->activeTransaction<Transaction>() != nullptr || PChar->TradePending.entity.isSet())
    {
        return "busy";
    }

    return "";
}

// ---------------------------------------------------------------------------------------------------------------------
// Item policy
// ---------------------------------------------------------------------------------------------------------------------

// Is the item's exdata (Exdata::getType, which goes by WHAT the item is) only about the item itself?
// (2026-12-10) Besides plain items, augments and charges also:
//   - Fish: everything on the fishing list (fishingutils::IsFish), also rings, swords and shells that can be fished
//     up. A fish's data is its size and weight; one entered in a fishing contest (IsRanked) stays refused. Equipment
//     on the list is equipment like any other (its bytes are its augments / signature).
//   - WeaponUnlock: the weapon's own weapon skill points.
//   - Furniture / FlowerPot: see the furnishing rule in itemPolicy.
auto ownExdata(const CItem* PItem, Exdata::Type kind) -> bool
{
    switch (kind)
    {
        case Exdata::Type::None:
        case Exdata::Type::Augment:
        case Exdata::Type::Usable:
        case Exdata::Type::WeaponUnlock:
        case Exdata::Type::Furniture:
        case Exdata::Type::FlowerPot:
            return true;
        case Exdata::Type::Fish:
            return PItem->isType(ITEM_EQUIPMENT) || PItem->exdata<Exdata::Fish>().IsRanked == 0;
        default:
            return false;
    }
}

// Conservative MVP policy (MVP specification section 6). "" = may be stored / taken out. `partial` = a part of a stack.
auto itemPolicy(const CItem* PItem, bool partial) -> std::string
{
    if (PItem->isType(ITEM_CURRENCY) || PItem->getID() == 0xFFFF)
    {
        return "gil";
    }
    if (PItem->isType(ITEM_LINKSHELL))
    {
        return "linkshell"; // points at a linkshell of this world
    }
    // (2026-12-10, owner decision) Furnishings ARE stored: their own data (Exdata::Furniture / FlowerPot: where it
    // stood, the plant in a pot) belongs to the item. Not stored: a mannequin (its data names gear kept in the Mog
    // House) and anything that stands in a Mog House (a deposit only comes from the inventory and the mog bags, so
    // that is a guard). Until then every furnishing was refused.
    if (PItem->isType(ITEM_FURNISHING) && (PItem->isMannequin() || static_cast<const CItemFurnishing*>(PItem)->isInstalled()))
    {
        return "furnishing";
    }
    if (PItem->isStorageSlip())
    {
        return "slip";
    }

    // Leaving a character's inventory must never run a script: onItemDrop starts mission timers, resets quest
    // counters, ejects from Dynamis/Einherjar or hands out items. Every item with one is refused (checked before the
    // Ex/NoDelivery rules so the reason given is the strongest one; the non-Ex Perpetual Hourglass is one of them).
    const auto script = luautils::getCachedFileFunction(fmt::format("./scripts/items/{}.lua", PItem->getName()), "onItemDrop");
    if (script.valid())
    {
        return "script";
    }

    // (2026-12-03, owner decision) Exclusive and undeliverable items ARE stored: the trove and the squad bags hand them
    // to the account's other characters and to squad mates, and whether a player limits himself is up to him. Until
    // then the delivery box's same-account rule applied here ("ex", "nodelivery"). What stays: a character still
    // cannot take out a Rare item it already holds (apiTake, "rare" - the game's own rule for an inventory), and Merge
    // Stacks still leaves Rare and Exclusive stacks alone (mergeableItem).

    // Only exdata whose meaning is the item's own: plain items, augments, charged items. Everything that points at
    // a world, zone, event, instance, serial number or somebody's progress is refused.
    const auto kind = Exdata::getType(PItem);
    if (!ownExdata(PItem, kind))
    {
        return "exdata";
    }

    if (const auto* PEquip = dynamic_cast<const CItemEquipment*>(PItem); PEquip != nullptr && PEquip->getTrialNumber() != 0)
    {
        return "trial"; // an active Magian trial: its progress lives in the depositor's char vars
    }

    // A part of a stack only for ordinary stackables: then both halves are the same thing. An item with metadata of
    // its own cannot be meaningfully split.
    if (partial && (PItem->getStackSize() <= 1 || kind != Exdata::Type::None))
    {
        return "split";
    }

    return "";
}

// Rebuilds an item the way charutils::LoadInventory does for a row of char_inventory (charutils.cpp, LoadInventory):
// quantity, the 24 extra bytes, the signature for inscribable items, the last-use time of usable items from extra
// 0x04, and the stat mods of augments on equipment that is not charged. Kept in the module (with an equivalence test)
// rather than as a new core helper, so login loading is untouched.
auto hydrate(uint16 itemId, uint32 quantity, const std::string& signature, const Extra& extra) -> std::unique_ptr<CItem>
{
    auto PItem = xi::items::spawn(itemId);
    if (PItem == nullptr)
    {
        return nullptr;
    }

    PItem->setQuantity(quantity);
    std::memcpy(PItem->m_extra, extra.data(), ExtraSize);

    if (PItem->hasFlag(xi::ItemFlag::Inscribable))
    {
        PItem->setSignature(signature);
    }

    if (auto* PUsable = dynamic_cast<CItemUsable*>(PItem.get()))
    {
        uint32 useTime = 0;
        std::memcpy(&useTime, PUsable->m_extra + 0x04, sizeof(useTime));
        if (useTime != 0)
        {
            PUsable->setLastUseTime(timer::now() - std::chrono::seconds(earth_time::vanadiel_timestamp() - useTime));
        }
    }

    if ((PItem->isType(ITEM_EQUIPMENT) || PItem->isType(ITEM_WEAPON)) && !PItem->isSubType(ITEM_CHARGED))
    {
        auto* PEquip = static_cast<CItemEquipment*>(PItem.get());
        for (uint8 j = 0; j < 4; ++j)
        {
            if (PEquip->getAugment(j) != 0)
            {
                PEquip->ApplyAugment(j);
            }
        }
    }

    return PItem;
}

// The item the player is using right now (an ItemState), if any.
auto itemInUse(CCharEntity* PChar, const CItem* PItem) -> bool
{
    auto* PState = dynamic_cast<CItemState*>(PChar->PAI->GetCurrentState());
    if (PState == nullptr)
    {
        return false;
    }
    const CItem* used = PState->GetItem();
    return used != nullptr && used->getSlotID() == PItem->getSlotID() && used->getLocationID() == PItem->getLocationID();
}

// ---------------------------------------------------------------------------------------------------------------------
// Request log
// ---------------------------------------------------------------------------------------------------------------------

struct LoggedRequest
{
    bool        found = false;
    std::string op;
    std::string params;
    std::string result;
};

auto findRequest(uint32 accid, const std::string& reqid) -> std::optional<LoggedRequest>
{
    const auto rset = db::preparedStmt("SELECT op, params, result FROM warehouse_log WHERE accid = ? AND reqid = ?", accid, reqid);
    if (!rset)
    {
        return std::nullopt;
    }
    LoggedRequest out;
    if (rset->next())
    {
        out.found  = true;
        out.op     = rset->get<std::string>("op");
        out.params = rset->get<std::string>("params");
        out.result = rset->get<std::string>("result");
    }
    return out;
}

// "key=value|key=value" -> a Lua table (numbers as numbers)
auto resultTable(const std::string& encoded) -> sol::table
{
    sol::table  out = ::lua.create_table();
    std::size_t start = 0;
    while (start < encoded.size())
    {
        const auto end   = encoded.find('|', start);
        const auto part  = encoded.substr(start, end == std::string::npos ? std::string::npos : end - start);
        const auto equal = part.find('=');
        if (equal != std::string::npos)
        {
            const auto key   = part.substr(0, equal);
            const auto value = part.substr(equal + 1);
            bool       digits = !value.empty() && value.size() < 19;
            for (const char c : value)
            {
                digits = digits && c >= '0' && c <= '9';
            }
            if (digits)
            {
                out[key] = static_cast<double>(std::stoull(value));
            }
            else
            {
                out[key] = value;
            }
        }
        if (end == std::string::npos)
        {
            break;
        }
        start = end + 1;
    }
    return out;
}

auto replayAnswer(const LoggedRequest& logged) -> sol::table
{
    sol::table out = resultTable(logged.result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = logged.op;
    out["replay"]  = true;
    return out;
}

// What an earlier row of this request id means for a transfer that arrives with it. A cancellation (op 'void') holds
// the id for good: the transfer is refused, whatever its parameters. Otherwise the completed transfer is replayed, or
// refused when the parameters differ.
auto answerEarlier(const LoggedRequest& logged, const std::string& params) -> sol::table
{
    if (logged.op == "void")
    {
        return refuse("cancelled");
    }
    return logged.params == params ? replayAnswer(logged) : refuse("reqid");
}

// Reads the witness back after COMMIT gave no clean answer. The read runs in a NEW explicit transaction: first the
// account row with FOR UPDATE, which waits until any transaction still holding it (the one in doubt, if the server is
// still working on it) has finished, then the request row with FOR UPDATE, which returns the latest committed version.
// A standalone autocommit "SELECT ... FOR UPDATE" is not relied on. Returns true = committed, false = not committed;
// when it cannot tell, it fails closed and returns nothing.
// witnessOp (only a cancellation passes it): any row of the id answers the question, and its op is returned.
auto resolveOutcome(CCharEntity* PChar, uint32 accid, const std::string& reqid, const std::string& params, std::string* witnessOp = nullptr)
    -> std::optional<bool>
{
#ifdef XITROVE_TEST_HOOKS
    ++testHooks.resolves;
#endif

    // the session in doubt must be gone or have nothing open, before a new transaction starts on this thread
    ensureNoOpenTransaction(PChar);
    if (halted())
    {
        return std::nullopt;
    }

    bool found    = false;
    bool mismatch = false;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
#ifdef XITROVE_TEST_HOOKS
                if (faultIs("resolve-fail"))
                {
                    throw StatementFailed("injected: the witness cannot be read");
                }
#endif
                const auto lock = must(db::preparedStmt("SELECT accid FROM warehouse_account WHERE accid = ? FOR UPDATE", accid), "resolve lock");
                if (!lock->next())
                {
                    throw StatementFailed("resolve: the account row is missing");
                }
                const auto witness = must(db::preparedStmt("SELECT op, params FROM warehouse_log WHERE accid = ? AND reqid = ? FOR UPDATE", accid, reqid),
                                          "resolve witness");
                if (witness->next())
                {
                    const auto op = witness->get<std::string>("op");
                    if (witnessOp != nullptr)
                    {
                        // asked by a cancellation: its own row, or the transfer that got there first
                        found      = true;
                        *witnessOp = op;
                    }
                    else if (op == "void")
                    {
                        // a cancellation holds the id (one row per id): the transfer in doubt did not commit
                        found = false;
                    }
                    else
                    {
                        found    = true;
                        mismatch = witness->get<std::string>("params") != params;
                    }
                }
            });
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] resolve for request {} failed: {}", reqid, e.what());
        ensureNoOpenTransaction(PChar);
        failClosed(PChar, fmt::format("the outcome of request {} (account {}) cannot be established", reqid, accid));
        return std::nullopt;
    }

    if (outcome != TxOutcome::Committed || mismatch)
    {
        failClosed(PChar, fmt::format("the outcome of request {} (account {}) cannot be established{}", reqid, accid, mismatch ? " (a different request holds the id)" : ""));
        return std::nullopt;
    }

#ifdef XITROVE_TEST_HOOKS
    testHooks.lastResolution = found ? "committed" : "not-committed";
    testHooks.events.push_back("resolve:" + testHooks.lastResolution);
#endif
    ShowWarningFmt("[XITrove] request {} of account {} had no clean COMMIT answer; the witness says it {}", reqid, accid, found ? "committed" : "did not commit");
    return found;
}

// ---------------------------------------------------------------------------------------------------------------------
// Scope: the world epoch, where the database runs, the character and its creation time, as 16 hex characters.
// ---------------------------------------------------------------------------------------------------------------------
//
// "info" hands it to the client; put, take, void and stat must bring it back and are refused ("epoch") unless it is
// the value this function computes at that moment from the database. It is never cached: the launcher replaces the
// epoch when it restores a whole world, and from then on every scope handed out before is refused - whoever sends it.
// It is a consistency check, not a secret: 64 bits of FNV-1a over values the player's own database holds.

auto validScope(const std::string& scope) -> bool
{
    if (scope.size() != 16)
    {
        return false;
    }
    for (const char c : scope)
    {
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')))
        {
            return false;
        }
    }
    return true;
}

// "" when it cannot be established (no epoch, no such character, the read failed): the caller fails closed.
auto scopeFor(uint32 charid) -> std::string
{
    const auto rset = db::preparedStmt("SELECT COALESCE((SELECT value FROM server_variables WHERE name = '[XITrove]WorldA'), 0) AS a, "
                                       "COALESCE((SELECT value FROM server_variables WHERE name = '[XITrove]WorldB'), 0) AS b, "
                                       "@@hostname AS h, @@datadir AS d, @@port AS p, DATABASE() AS n, "
                                       "(SELECT COUNT(*) FROM chars WHERE charid = ?) AS here, "
                                       "COALESCE((SELECT CAST(timecreated AS CHAR) FROM chars WHERE charid = ?), '-') AS born",
                                       charid,
                                       charid);
    if (!rset || !rset->next())
    {
        return "";
    }
    const auto a = rset->get<int32>("a");
    const auto b = rset->get<int32>("b");
    if (a <= 0 || b <= 0 || rset->get<uint32>("here") != 1)
    {
        return "";
    }
    auto text = fmt::format("XT2|{}|{}|{}|{}|{}|{}|{}|{}",
                            a,
                            b,
                            rset->get<std::string>("h"),
                            rset->get<std::string>("d"),
                            rset->get<uint32>("p"),
                            rset->get<std::string>("n"),
                            charid,
                            rset->get<std::string>("born"));
#ifdef XITROVE_TEST_HOOKS
    if (!testHooks.placeSalt.empty())
    {
        text += "|" + testHooks.placeSalt;
    }
#endif
    uint64 hash = 14695981039346656037ULL; // FNV-1a 64
    for (const unsigned char c : text)
    {
        hash ^= c;
        hash *= 1099511628211ULL;
    }
    return fmt::format("{:016x}", hash);
}

auto scopeMatches(uint32 charid, const std::string& supplied) -> bool
{
    if (!validScope(supplied))
    {
        return false;
    }
    const auto now = scopeFor(charid);
    return !now.empty() && now == supplied;
}

// Makes the world epoch when this database has none. Each name is one statement: a second map server that starts at
// the same moment waits for the first one's row and then keeps it, so every process reads the same committed pair
// (nothing here is kept in memory; scopeFor reads the database every time).
auto ensureEpoch() -> bool
{
    std::random_device                   device;
    std::uniform_int_distribution<int32> draw(1, MaxEpochPart);
    for (const auto& name : { EpochVarA, EpochVarB })
    {
        const auto written = db::preparedStmt("INSERT INTO server_variables (name, value) VALUES (?, ?) "
                                              "ON DUPLICATE KEY UPDATE value = IF(value > 0, value, VALUES(value))",
                                              name,
                                              draw(device));
        if (!written)
        {
            return false;
        }
    }
    const auto rset = db::preparedStmt("SELECT COUNT(*) AS n FROM server_variables WHERE name IN ('[XITrove]WorldA', '[XITrove]WorldB') AND value > 0");
    return rset && rset->next() && rset->get<uint32>("n") == 2;
}

// A generation token: a random number, not a counter. Two troves (two PCs, a copied world) therefore do not arrive at
// the same value by making the same number of transfers; equal values mean "the same state of the same trove" except
// for a chance of 1 in MaxGeneration per comparison. Never the value it replaces. Its size says nothing about time:
// the order of transfers is the order of warehouse_log.id.
auto nextToken(uint32 current) -> uint32
{
#ifdef XITROVE_TEST_HOOKS
    if (!testHooks.nextTokens.empty())
    {
        const auto staged = static_cast<uint32>(testHooks.nextTokens.front());
        testHooks.nextTokens.erase(testHooks.nextTokens.begin());
        return staged;
    }
#endif
    std::random_device                    device;
    std::uniform_int_distribution<uint32> draw(1, static_cast<uint32>(MaxGeneration));
    for (;;)
    {
        const auto token = draw(device);
        if (token != current)
        {
            return token;
        }
    }
}

// Gives the actor its next generation token inside the transfer transaction (warehouse_char and the char var together).
auto bumpGeneration(uint32 accid, uint32 charid) -> uint32
{
    // a row of an earlier character that had this id (another creation time) starts over
    const auto current = must(db::preparedStmt("SELECT wc.gen AS gen FROM warehouse_char wc JOIN chars c ON c.charid = wc.charid AND c.timecreated <=> wc.char_created "
                                               "WHERE wc.accid = ? AND wc.charid = ? FOR UPDATE",
                                               accid,
                                               charid),
                              "gen read");
    uint32 gen = 0;
    if (current->next())
    {
        gen = current->get<uint32>("gen");
    }
    const uint32 next = nextToken(gen);

    mustAffectAny(db::preparedStmt("INSERT INTO warehouse_char (accid, charid, char_created, gen) SELECT ?, charid, timecreated, ? FROM chars WHERE charid = ? "
                                   "ON DUPLICATE KEY UPDATE char_created = VALUES(char_created), gen = VALUES(gen)",
                                   accid,
                                   next,
                                   charid),
                  "gen write");
    must(db::preparedStmt("INSERT INTO char_vars (charid, varname, value, expiry) VALUES (?, '[WH]gen', ?, 0) "
                          "ON DUPLICATE KEY UPDATE value = ?, expiry = 0",
                          charid,
                          static_cast<int32>(next),
                          static_cast<int32>(next)),
         "gen var");
    return next;
}

// Shared by put and take inside the transaction: lock the account (lock order: warehouse_account, then everything
// else), refuse if it is locked, find an earlier completion of this request id, check the restore fence.
void openAccount(uint32 accid, uint32 charid, const std::string& scope, const std::string& reqid, std::optional<FenceIssue>& fenceIssue)
{
    const auto lock = must(db::preparedStmt("SELECT lock_state FROM warehouse_account WHERE accid = ? FOR UPDATE", accid), "account lock");
    if (!lock->next())
    {
        throw Refusal("busy");
    }
#ifdef XITROVE_TEST_HOOKS
    // fault "epoch-rotate": the epoch changes after the check made before the transaction and before this one (the
    // change is part of this transaction, so the refusal's rollback puts the test database's epoch back)
    if (faultIs("epoch-rotate"))
    {
        must(db::preparedStmt("UPDATE server_variables SET value = IF(value > 1, value - 1, value + 1) WHERE name = '[XITrove]WorldA'"), "test epoch rotate");
    }
#endif
    // the request must name this world timeline and this character as they are now - before its id is looked up
    if (!scopeMatches(charid, scope))
    {
        throw Refusal("epoch");
    }
    const auto state = lock->get<std::string>("lock_state");
    if (!state.empty())
    {
        throw Refusal(state);
    }

    const auto again = must(db::preparedStmt("SELECT id FROM warehouse_log WHERE accid = ? AND reqid = ?", accid, reqid), "request check");
    if (again->next())
    {
        throw ReplayFound();
    }

    fenceIssue = checkFence(accid);
    if (fenceIssue)
    {
        throw Refusal(fenceIssue->state);
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Squad bags: where a stack is stored (squad-bags-design-2026-12-03.md)
// ---------------------------------------------------------------------------------------------------------------------
//
// A stack is stored either in the account's trove (warehouse_item, as always) or in the bag of ONE squad mate of the
// character (warehouse_squad_item: the same columns plus the owning character and squad_mate.id). The bags are their
// own table so that the trove's rows, its count and Merge Stacks are exactly what they were. Without the table
// everything else works and every bag request is refused ("nobags"), like Merge Stacks without warehouse_merge.
// A bag is reached only by the character the mate belongs to ("nomate" otherwise); the account's other characters
// reach those items through the trove.

constexpr uint32 DefaultBagCapacity = 150;

struct Store
{
    uint32 mate     = 0; // 0 = the trove; otherwise squad_mate.id
    uint32 owner    = 0; // the character the mate belongs to (a bag only)
    uint32 capacity = 0; // stacks it may hold
    bool   craft    = false; // (2026-12-18) the account's craft storage (mate 0, no capacity): warehouse_craft
};

// ---------------------------------------------------------------------------------------------------------------------
// Craft storage (2026-12-18, owner: "a tab for crafting materials, with no limit")
// ---------------------------------------------------------------------------------------------------------------------
//
// The third place: crafting materials and crystals, one row per item with its total (warehouse_craft), shared by the
// account like the trove (a hardcore character has its own, the same `owner`). The operations are those of a bag, with
// CraftMate in the place of the mate's id; a row's id is its item id. Only plain items: such a stack is nothing but its
// item and its quantity, so adding it to a total loses nothing.

constexpr uint32 CraftMate = 0xFFFFFFFF; // never a squad_mate.id

// what a synthesis uses (filled at start): the ingredients, and the crystals apart
std::unordered_set<uint16> craftMaterials;
std::unordered_set<uint16> craftCrystals;

void loadCraftItems()
{
    craftMaterials.clear();
    craftCrystals.clear();
    const auto rset = db::preparedStmt("SELECT Crystal, HQCrystal, Ingredient1, Ingredient2, Ingredient3, Ingredient4, Ingredient5, Ingredient6, Ingredient7, Ingredient8 "
                                       "FROM synth_recipes WHERE Desynth = 0");
    while (rset && rset->next())
    {
        for (const auto* column : { "Crystal", "HQCrystal" })
        {
            craftCrystals.insert(rset->get<uint16>(column));
        }
        for (const auto* column : { "Ingredient1", "Ingredient2", "Ingredient3", "Ingredient4", "Ingredient5", "Ingredient6", "Ingredient7", "Ingredient8" })
        {
            craftMaterials.insert(rset->get<uint16>(column));
        }
    }
    craftMaterials.erase(0);
    craftCrystals.erase(0);

    // The recipes make these arrowheads but omit the arrows that use them.
    // Keep them with the other arrowheads in Craft (also in make_xitrove_craftlist.py).
    constexpr uint16 GargouilleArrowheads = 3505;
    craftMaterials.insert(GargouilleArrowheads);
}

auto plainBytes(const uint8* bytes) -> bool
{
    return std::all_of(bytes, bytes + ExtraSize, [](const uint8 b)
                       { return b == 0; });
}

// May this very stack be kept as a number? A material or crystal, not equipment, unsigned, with no data of its own.
auto craftable(CItem* PItem) -> bool
{
    if (PItem == nullptr || (!craftMaterials.contains(PItem->getID()) && !craftCrystals.contains(PItem->getID())))
    {
        return false;
    }
    if (PItem->isType(ITEM_EQUIPMENT) || PItem->isType(ITEM_WEAPON) || PItem->isType(ITEM_FURNISHING))
    {
        return false;
    }
    return itemPolicy(PItem, false).empty() && PItem->getSignature().empty() && plainBytes(PItem->m_extra);
}

auto configuredBagCapacity() -> uint32
{
    const auto value = settings::get<uint32>("main.XITROVE_SQUAD_BAG_CAPACITY");
    if (value == 0 || value > MaxCapacity)
    {
        return DefaultBagCapacity;
    }
    return value;
}

auto bagCapacityFor(uint32 rank) -> uint32
{
    return byRank(configuredBagCapacity(), RankBagBase, RankBagStep, rank);
}

// What mates carry is asked for every few seconds while they fight (medicines, drinks, food). It is kept here per
// mate until something changes that bag: every change goes through this file and calls forgetStock.
struct StockEntry
{
    std::vector<std::pair<uint16, uint32>> items; // item, quantity - in the order of each item's first row
    std::chrono::steady_clock::time_point  until;
};
std::map<uint32, StockEntry> stockCache;

void forgetStock(uint32 mate)
{
    if (mate != 0)
    {
        stockCache.erase(mate);
    }
}

// The bag of one of this character's own squad mates. "" = fine.
auto bagStore(CCharEntity* PChar, const AccountView& view, uint32 mate, Store& store) -> std::string
{
    if (!bagsAvailable)
    {
        return "nobags"; // warehouse_squad_item is missing or not InnoDB
    }
    const auto rset = db::preparedStmt("SELECT id FROM squad_mate WHERE id = ? AND charid = ?", mate, PChar->id);
    if (!rset)
    {
        return "busy";
    }
    if (!rset->next())
    {
        return "nomate"; // no such mate, or another character's: the same answer
    }
    store.mate     = mate;
    store.owner    = PChar->id;
    store.capacity = bagCapacityFor(view.rank);
    return "";
}

// nil or 0 = the trove (capacity as loadAccount read it); a number = that mate's bag.
auto resolveStore(CCharEntity* PChar, const AccountView& view, const sol::object& mateArg, Store& store) -> std::string
{
    store          = Store{};
    store.capacity = view.capacity;
    if (!mateArg.valid() || mateArg.get_type() == sol::type::lua_nil)
    {
        return "";
    }
    const auto mate = toUInt(mateArg, 0, 0xFFFFFFFF);
    if (!mate)
    {
        return "badreq";
    }
    if (*mate == 0)
    {
        return "";
    }
    if (*mate == CraftMate)
    {
        store.craft = true;
        return craftAvailable ? "" : "nocraft";
    }
    return bagStore(PChar, view, *mate, store);
}

// Inside a transaction: `qty` more of a material in the account's craft storage.
void addCraft(const AccountView& view, uint16 itemId, uint32 qty)
{
    mustAffectAny(db::preparedStmt("INSERT INTO warehouse_craft (accid, owner, itemid, quantity) VALUES (?, ?, ?, ?) ON DUPLICATE KEY UPDATE quantity = quantity + VALUES(quantity)",
                                   view.accid,
                                   view.owner,
                                   itemId,
                                   qty),
                  "craft add");
}

// ---------------------------------------------------------------------------------------------------------------------
// Read operations
// ---------------------------------------------------------------------------------------------------------------------

auto apiInfo(CLuaBaseEntity* player) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }

    AccountView view;
    const auto  accountCode = loadAccount(PChar, view);
    if (!accountCode.empty() && accountCode != "owner")
    {
        return refuse(accountCode);
    }

    // a restore shows here too, without waiting for a transfer to find it
    if (view.lockState.empty())
    {
        try
        {
            if (const auto issue = checkFence(view.accid))
            {
                persistLock(view.accid, issue->state, issue->detail);
                view.lockState  = issue->state;
                view.lockDetail = issue->detail;
            }
        }
        catch (const std::exception&)
        {
            return refuse("busy");
        }
    }

    const auto used = db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_item WHERE accid = ? AND owner = ?", view.accid, view.owner);
    if (!used || !used->next())
    {
        return refuse("busy");
    }

    const auto block = view.lockState.empty() ? transferBlock(PChar) : view.lockState;

    sol::table out    = ::lua.create_table();
    out["ok"]         = true;
    out["code"]       = "ok";
    out["used"]       = used->get<uint32>("n");
    out["capacity"]   = view.capacity;
    out["rev"]        = static_cast<double>(view.rev);
    out["locked"]     = view.lockState;
    out["lockDetail"] = view.lockDetail;
    out["canTransfer"] = block.empty();
    out["own"]        = !view.owner.empty(); // a hardcore character's own trove
    out["block"]      = block;
    return out;
}

auto apiPage(CLuaBaseEntity* player, sol::object afterIdArg, sol::object countArg, sol::object mateArg = sol::lua_nil) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto afterId = toUInt(afterIdArg, 0, 0xFFFFFFFF);
    const auto count   = toUInt(countArg, 1, MaxPageRows);
    if (!afterId || !count)
    {
        return refuse("badreq");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }

    Store store;
    if (const auto code = resolveStore(PChar, view, mateArg, store); !code.empty())
    {
        return refuse(code);
    }

    // keyset paging on (accid, id): only this account's rows, one more than asked to tell whether more follow
    // (a squad bag: only that mate's rows; "? = 0" takes the trove's mate number, 0, so both forms bind the same values)
    const auto rset = db::preparedStmt(db::selected(store.mate != 0
                                                        ? db::Query("SELECT id, itemid, quantity, signature, extra FROM warehouse_squad_item "
                                                                    "WHERE accid = ? AND mate_id = ? AND ? IS NOT NULL AND id > ? ORDER BY id LIMIT ?")
                                                    : store.craft
                                                        ? db::Query("SELECT itemid AS id, itemid, quantity, '' AS signature, UNHEX(REPEAT('00', 24)) AS extra FROM warehouse_craft "
                                                                    "WHERE accid = ? AND ? = 0 AND owner = ? AND itemid > ? ORDER BY itemid LIMIT ?")
                                                        : db::Query("SELECT id, itemid, quantity, signature, extra FROM warehouse_item "
                                                                    "WHERE accid = ? AND ? = 0 AND owner = ? AND id > ? ORDER BY id LIMIT ?")),
                                       view.accid,
                                       store.mate,
                                       view.owner,
                                       *afterId,
                                       *count + 1);
    if (!rset)
    {
        return refuse("busy");
    }

    sol::table rows = ::lua.create_table();
    uint32     n    = 0;
    bool       more = false;
    while (rset->next())
    {
        if (n == *count)
        {
            more = true;
            break;
        }
        const auto  itemId    = rset->get<uint16>("itemid");
        const auto  extra     = blobToExtra(rawExtraOf(rset));
        const auto* PTemplate = xi::items::lookup(itemId);

        sol::table row  = ::lua.create_table();
        row["id"]       = rset->get<uint32>("id");
        row["itemId"]   = itemId;
        row["qty"]      = rset->get<uint32>("quantity");
        row["unknown"]  = PTemplate == nullptr;
        row["signed"]   = !rset->get<std::string>("signature").empty();
        bool hasExtra   = false;
        if (extra)
        {
            for (const auto byte : *extra)
            {
                hasExtra = hasExtra || byte != 0;
            }
        }
        row["extra"]   = hasExtra;
        row["corrupt"] = !extra.has_value();
        rows[++n]    = row;
    }

    sol::table out = ::lua.create_table();
    out["ok"]      = true;
    out["code"]    = "ok";
    out["rows"]    = rows;
    out["count"]   = n;
    out["more"]    = more;
    out["rev"]     = static_cast<double>(view.rev);
    return out;
}

auto apiItem(CLuaBaseEntity* player, sol::object rowIdArg, sol::object mateArg = sol::lua_nil) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto rowId = toUInt(rowIdArg, 1, 0xFFFFFFFF);
    if (!rowId)
    {
        return refuse("badreq");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }

    Store store;
    if (const auto code = resolveStore(PChar, view, mateArg, store); !code.empty())
    {
        return refuse(code);
    }

    const auto rset = db::preparedStmt(db::selected(store.mate != 0
                                                        ? db::Query("SELECT id, itemid, quantity, signature, extra, from_charid, stored_at FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? AND ? IS NOT NULL")
                                                    : store.craft
                                                        ? db::Query("SELECT itemid AS id, itemid, quantity, '' AS signature, UNHEX(REPEAT('00', 24)) AS extra, 0 AS from_charid, stored_at FROM warehouse_craft WHERE itemid = ? AND accid = ? AND ? = 0 AND owner = ?")
                                                        : db::Query("SELECT id, itemid, quantity, signature, extra, from_charid, stored_at FROM warehouse_item WHERE id = ? AND accid = ? AND ? = 0 AND owner = ?")),
                                       *rowId,
                                       view.accid,
                                       store.mate,
                                       view.owner);
    if (!rset)
    {
        return refuse("busy");
    }
    if (!rset->next())
    {
        return refuse("gone"); // not there, or another account's (or another bag's): the same answer
    }

    const auto itemId    = rset->get<uint16>("itemid");
    const auto quantity  = rset->get<uint32>("quantity");
    const auto signature = rset->get<std::string>("signature");
    const auto rawExtra  = rawExtraOf(rset);
    const auto extra     = blobToExtra(rawExtra);

    sol::table out   = ::lua.create_table();
    out["ok"]        = true;
    out["code"]      = "ok";
    out["id"]        = rset->get<uint32>("id");
    out["itemId"]    = itemId;
    out["qty"]       = quantity;
    out["signature"] = signature;
    out["extra"]     = toHex(reinterpret_cast<const uint8*>(rawExtra.data()), rawExtra.size());
    out["fromChar"]  = rset->get<uint32>("from_charid");
    out["rev"]       = static_cast<double>(view.rev);
    out["corrupt"]   = !extra.has_value();

    if (!extra)
    {
        out["unknown"] = false;
        out["policy"]  = "corrupt"; // a withdrawal refuses it
        return out;
    }
    out["fp"] = fingerprint(itemId, quantity, signature, extra->data());

    // what a withdrawal would say about it now
    // (a craft row is a total, more than one stack can hold: the item itself is judged)
    if (auto PItem = hydrate(itemId, store.craft ? 1 : std::max<uint32>(quantity, 1), signature, *extra))
    {
        out["unknown"]     = false;
        out["stackSize"]   = PItem->getStackSize();
        out["policy"]      = itemPolicy(PItem.get(), false);
        out["rare"]        = PItem->hasFlag(xi::ItemFlag::Rare);
        out["ex"]          = PItem->hasFlag(xi::ItemFlag::Exclusive);
    }
    else
    {
        out["unknown"] = true;
        out["policy"]  = "unknown";
    }
    return out;
}

// (2026-12-10, Minx on Discord: "allow trove to see other bags") The places a deposit may come from: the inventory,
// as always, and the Mog Satchel, Sack and Case - the bags a player carries everywhere. Never the Mog Safe, Storage or
// Locker (only in the Mog House) and never a Wardrobe (it holds worn gear; owner 2026-12-10: not needed).
// sourceArg: nil = the inventory (every request from before this, and every addon that does not know it).
// Returns the container, or the refusal code: badreq (not one of these numbers), closed (that bag is not open for
// this character: size 0).
auto sourceNumbered(CCharEntity* PChar, uint32 number, xi::Container& out) -> std::string
{
    out = xi::Container::Inventory;
    switch (number)
    {
        case 0:
            out = xi::Container::Inventory;
            break;
        case 5:
            out = xi::Container::MogSatchel;
            break;
        case 6:
            out = xi::Container::MogSack;
            break;
        case 7:
            out = xi::Container::MogCase;
            break;
        default:
            return "badreq";
    }
    const auto* PContainer = PChar->getStorage(out);
    if (PContainer == nullptr || PContainer->GetSize() == 0)
    {
        return "closed";
    }
    return "";
}

auto depositSource(CCharEntity* PChar, const sol::object& sourceArg, xi::Container& out) -> std::string
{
    out = xi::Container::Inventory;
    // (a missing argument is an object without a Lua state: valid() first, as in toUInt)
    if (!sourceArg.valid() || sourceArg.get_type() == sol::type::lua_nil)
    {
        return "";
    }
    const auto number = toUInt(sourceArg, 0, 255);
    if (!number)
    {
        return "badreq";
    }
    return sourceNumbered(PChar, *number, out);
}

// the open places a deposit may come from, besides the inventory (the addon's bag picker): { 5, 6, ... }
auto apiSources(CLuaBaseEntity* player) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    sol::table out  = ::lua.create_table();
    sol::table list = ::lua.create_table();
    int        n    = 0;
    for (const uint32 c : { 5u, 6u, 7u })
    {
        xi::Container container{};
        if (sourceNumbered(PChar, c, container).empty())
        {
            list[++n] = c;
        }
    }
    out["ok"]      = true;
    out["code"]    = "ok";
    out["sources"] = list;
    return out;
}

auto apiInvSlot(CLuaBaseEntity* player, sol::object slotArg, sol::object sourceArg = sol::lua_nil) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    xi::Container source{};
    if (const auto code = depositSource(PChar, sourceArg, source); !code.empty())
    {
        return refuse(code);
    }
    auto*      PInventory = PChar->getStorage(source);
    const auto slot       = toUInt(slotArg, 1, PInventory->GetSize());
    if (!slot)
    {
        return refuse("badreq");
    }

    CItem* PItem = PInventory->GetItem(static_cast<uint8>(*slot));
    if (PItem == nullptr)
    {
        return refuse("empty");
    }

    std::string policy = itemPolicy(PItem, false);
    if (policy.empty() && (PItem->isBusy() || itemInUse(PChar, PItem)))
    {
        policy = "busy";
    }

    sol::table out    = ::lua.create_table();
    out["ok"]         = true;
    out["code"]       = "ok";
    out["slot"]       = *slot;
    out["itemId"]     = PItem->getID();
    out["qty"]        = PItem->getQuantity();
    out["stackSize"]  = PItem->getStackSize();
    out["fp"]         = fingerprint(PItem->getID(), PItem->getQuantity(), PItem->getSignature(), PItem->m_extra);
    out["policy"]     = policy;
    out["canSplit"]   = itemPolicy(PItem, true).empty();
    return out;
}

auto apiStatus(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto scope = toText(scopeArg);
    const auto reqid = toText(reqidArg);
    if (!reqid || !validReqId(*reqid))
    {
        return refuse("badreq");
    }
    // a question about another world timeline or another character is not answered from this one's history
    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty() && code != "owner")
    {
        return refuse(code);
    }
    if (view.lockState == "owner")
    {
        return refuse("owner");
    }

    const auto logged = findRequest(view.accid, *reqid);
    if (!logged)
    {
        return refuse("busy");
    }
    if (!logged->found || logged->op == "void")
    {
        // no transfer was carried out under this id; "cancelled": and none ever will be
        sol::table out   = ::lua.create_table();
        out["ok"]        = true;
        out["code"]      = "ok";
        out["found"]     = false;
        out["cancelled"] = logged->found;
        return out;
    }

    sol::table out = replayAnswer(*logged);
    out["found"]   = true;
    out["replay"]  = sol::lua_nil;
    return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// Cancellation
// ---------------------------------------------------------------------------------------------------------------------
//
// A cancelled request id is a row of warehouse_log with op 'void'. That makes it exactly as durable as a completed
// transfer (the table is never purged) and puts it under the same two guards:
//   * it is written in a transaction that first takes the account row FOR UPDATE - the lock every deposit and
//     withdrawal takes first (openAccount) - and looks for a row of the id only after that. So a cancellation and a
//     transfer of one account never overlap: the second one starts after the first has committed or rolled back, and
//     then finds the first one's row;
//   * UNIQUE (accid, reqid): the database itself holds at most one row per id, transfer or cancellation.
// Whichever commits first decides. A transfer that finds a cancellation is refused ("cancelled") before it touches
// anything; a cancellation that finds a transfer writes nothing and reports the transfer. Nothing is ever changed or
// removed afterwards, so a completed transfer cannot become "cancelled" and a cancelled id cannot be carried out.

struct VoidOutcome
{
    TxOutcome   tx = TxOutcome::NotCommitted;
    std::string existingOp; // the op of a row that was already there ('' = none: this call wrote the cancellation)
};

// Touches no character and no Lua state: only the calling thread's database connection (the tests run it on a second
// connection). beforeCommit: test only, runs after the row is written while the account lock is still held.
// faults: the test build's COMMIT faults apply to this transaction too (as they do to a transfer's).
// scope: what the client sent (XiTroveVoid always passes it). nullptr only from the test build's own second-connection
// callers, which stand for the server itself and have no client.
auto voidCore(uint32 accid, uint32 charid, const std::string& reqid, const std::string* scope, const std::function<void()>& beforeCommit = {}, bool faults = false) -> VoidOutcome
{
    VoidOutcome out;
    out.tx = runTransaction(
        [&]
        {
            const auto lock = must(db::preparedStmt("SELECT lock_state, rev FROM warehouse_account WHERE accid = ? FOR UPDATE", accid), "void lock");
            if (!lock->next())
            {
                throw Refusal("busy");
            }
            if (scope != nullptr && !scopeMatches(charid, *scope))
            {
                throw Refusal("epoch");
            }
            const auto state = lock->get<std::string>("lock_state");
            if (!state.empty())
            {
                throw Refusal(state);
            }
            const auto rev = lock->get<uint64>("rev");

            const auto row = must(db::preparedStmt("SELECT op FROM warehouse_log WHERE accid = ? AND reqid = ?", accid, reqid), "void check");
            if (row->next())
            {
                out.existingOp = row->get<std::string>("op");
                return; // a transfer (reported as such) or an earlier cancellation (the same answer again): nothing to write
            }

            // no item moves: the revision is not changed (it is stored as it stands), the generation is not touched
            mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                        "VALUES (?, ?, ?, 'void', ?, 'voided=1', 0, 0, 0, 0, '', NULL, 0, ?)",
                                        accid,
                                        charid,
                                        reqid,
                                        fmt::format("void|actor={}", charid),
                                        rev),
                       1,
                       "void witness");
            if (beforeCommit)
            {
                beforeCommit();
            }
        },
        faults);
    return out;
}

auto apiVoid(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto scope = toText(scopeArg);
    const auto reqid = toText(reqidArg);
    if (!reqid || !validReqId(*reqid))
    {
        return refuse("badreq");
    }
    if (!scope || !validScope(*scope))
    {
        return refuse("epoch"); // absent or malformed; a well-formed one is compared in the transaction (voidCore)
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    if (!view.lockState.empty())
    {
        return refuse(view.lockState); // a locked trove is not written to, not even with a cancellation
    }

    VoidOutcome done;
    try
    {
        done = voidCore(view.accid, PChar->id, *reqid, &*scope, {}, true);
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        // the work threw, so COMMIT was never sent: nothing was written
        ShowErrorFmt("[XITrove] cancellation of {} by {} failed: {}", *reqid, PChar->getName(), e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (done.tx == TxOutcome::Unsafe)
    {
        failClosed(PChar, fmt::format("cancellation {}: the connection's transaction state is unknown after a failed START TRANSACTION", *reqid));
        return refuse("halted");
    }
    if (done.tx == TxOutcome::NotCommitted)
    {
        return refuse("db");
    }

    std::string op = done.existingOp;
    if (op.empty())
    {
        if (done.tx == TxOutcome::Unknown)
        {
            // the cancellation was written but COMMIT gave no clean answer: read the row back (under the account lock)
            const auto found = resolveOutcome(PChar, view.accid, *reqid, "", &op);
            if (!found)
            {
                return refuse("halted");
            }
            if (!*found)
            {
                return refuse("db"); // not written: nothing is cancelled, the caller may ask again
            }
        }
        else
        {
            op = "void";
        }
    }
    else if (done.tx == TxOutcome::Unknown)
    {
        ensureNoOpenTransaction(PChar); // nothing was written in it; the row it read stands
    }

    sol::table out = ::lua.create_table();
    out["ok"]      = true;
    out["code"]    = "ok";
    out["voided"]  = op == "void"; // false: a transfer holds the id (it was carried out; XiTroveStatus has its answer)
    out["op"]      = op;
    return out;
}

// Where this database runs: the database server's host name, data directory, port and the database's name, hashed.
// A copy of the database that runs on another computer, from another folder or on another port answers differently.
// It names a place; it is not a secret and grants nothing. '' when it cannot be read.
auto apiWorldPlace() -> std::string
{
    try
    {
        const auto rset = db::preparedStmt("SELECT @@hostname AS h, @@datadir AS d, @@port AS p, DATABASE() AS n");
        if (!rset || !rset->next())
        {
            return "";
        }
        const auto text = fmt::format("{}|{}|{}|{}", rset->get<std::string>("h"), rset->get<std::string>("d"), rset->get<uint32>("p"), rset->get<std::string>("n"));
        uint64     hash = 14695981039346656037ULL; // FNV-1a 64
        for (const unsigned char c : text)
        {
            hash ^= c;
            hash *= 1099511628211ULL;
        }
        return fmt::format("{:016x}", hash);
    }
    catch (const std::exception&)
    {
        return "";
    }
}

// The scope of the caller's character, for the "info" answer. '' when XITrove is not for this character or the scope
// cannot be established; the adapter then sends no info at all.
auto apiScope(CLuaBaseEntity* player) -> std::string
{
    try
    {
        auto* PChar = toChar(player);
        if (PChar == nullptr || !eligibility(PChar).empty())
        {
            return "";
        }
        return scopeFor(PChar->id);
    }
    catch (const std::exception&)
    {
        return "";
    }
}

#ifdef XITROVE_TEST_HOOKS
// A cancellation on a second connection (its own thread), racing a transfer of the main thread.
struct RaceVoid
{
    uint32            accid  = 0;
    uint32            charid = 0;
    std::string       reqid;
    std::thread       thread;
    std::atomic<bool> finished{ false };
    std::atomic<bool> written{ false };
    bool              blocked = false; // it had not finished while the transfer's transaction was open
    std::string       result;
};
RaceVoid raceVoid;

void startRaceVoid(uint32 accid, uint32 charid, const std::string& reqid, uint32 holdMs)
{
    if (raceVoid.thread.joinable())
    {
        raceVoid.thread.join();
    }
    raceVoid.finished = false;
    raceVoid.written  = false;
    raceVoid.blocked  = false;
    raceVoid.result.clear();
    raceVoid.thread = std::thread(
        [accid, charid, reqid, holdMs]
        {
            try
            {
                const auto done = voidCore(accid, charid, reqid, nullptr,
                                           [holdMs]
                                           {
                                               raceVoid.written = true;
                                               std::this_thread::sleep_for(std::chrono::milliseconds(holdMs));
                                           });
                raceVoid.result = done.tx != TxOutcome::Committed ? "not-committed" : (done.existingOp.empty() ? "voided" : "exists:" + done.existingOp);
            }
            catch (const Refusal& refusal)
            {
                db::preparedStmt("ROLLBACK");
                raceVoid.result = "refused:" + refusal.code;
            }
            catch (const std::exception& e)
            {
                db::preparedStmt("ROLLBACK");
                raceVoid.result = std::string("error:") + e.what();
            }
            db::clearStatementCache();
            raceVoid.finished = true;
        });
}

// fault "race-void" at a step of a transfer: the cancellation starts now, while the transfer holds the account lock
void testRaceVoidAt(int step)
{
    if (testHooks.faultStep != step || !faultIs("race-void"))
    {
        return;
    }
    startRaceVoid(raceVoid.accid, raceVoid.charid, raceVoid.reqid, 0);
    std::this_thread::sleep_for(std::chrono::milliseconds(400));
    raceVoid.blocked = !raceVoid.finished;
}
#endif

// ---------------------------------------------------------------------------------------------------------------------
// Deposit
// ---------------------------------------------------------------------------------------------------------------------

// (squad bags) mateArg: nil / 0 = the account's trove, as always; a squad mate's id = that mate's bag. The transfer is
// the same in every step; only the table the stack goes into, its limit, and the name in the log ("bput") differ.
// (2026-12-10) sourceArg: where the stack comes from (depositSource): nil = the inventory, else the Mog Satchel (5),
// Sack (6) or Case (7). Every step is the same for each; the slot is a slot of that container. A deposit from the
// inventory is logged exactly as before; one from a bag adds "|from=<n>" to its parameters, so a repeated request id
// with another source is refused ("reqid") instead of being replayed.
auto apiPut(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg, sol::object slotArg, sol::object itemIdArg, sol::object qtyArg, sol::object fpArg,
            sol::object mateArg = sol::lua_nil, sol::object sourceArg = sol::lua_nil) -> sol::table
{
    auto* PChar = toChar(player);

    // 1. who
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }

    xi::Container source{};
    if (const auto code = depositSource(PChar, sourceArg, source); !code.empty())
    {
        return refuse(code);
    }
    const auto location   = static_cast<uint8>(source);
    auto*      PInventory = PChar->getStorage(source);
    const auto scope      = toText(scopeArg);
    const auto reqid      = toText(reqidArg);
    const auto slot       = toUInt(slotArg, 1, PInventory->GetSize());
    const auto itemId     = toUInt(itemIdArg, 1, 0xFFFE);
    const auto qty        = toUInt(qtyArg, 1, 0xFFFFFFFF);
    const auto fp         = toText(fpArg);
    if (!reqid || !validReqId(*reqid) || !slot || !itemId || !qty || !fp || !validFingerprint(*fp))
    {
        return refuse("badreq");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }

    Store store;
    if (const auto code = resolveStore(PChar, view, mateArg, store); !code.empty())
    {
        return refuse(code);
    }
    const std::string op = store.mate != 0 || store.craft ? "bput" : "put";

    const auto params = (store.craft
                             ? fmt::format("bput|actor={}|bag=craft|slot={}|item={}|qty={}|fp={}", PChar->id, *slot, *itemId, *qty, *fp)
                         : store.mate != 0
                             ? fmt::format("bput|actor={}|bag={}|slot={}|item={}|qty={}|fp={}", PChar->id, store.mate, *slot, *itemId, *qty, *fp)
                             : fmt::format("put|actor={}|slot={}|item={}|qty={}|fp={}", PChar->id, *slot, *itemId, *qty, *fp)) +
                        (location != 0 ? fmt::format("|from={}", location) : std::string());

    // 1b. the scope, before this account's request history is read at all (and again in the transaction, under the
    //     account lock: openAccount)
    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }

    // 2. an earlier answer to the same request id comes before any check of the slot, which that request changed
    const auto earlier = findRequest(view.accid, *reqid);
    if (!earlier)
    {
        return refuse("busy");
    }
    if (earlier->found)
    {
        return answerEarlier(*earlier, params);
    }

    // 3. the warehouse and the player
    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    if (const auto code = transferBlock(PChar); !code.empty())
    {
        return refuse(code);
    }

    // 4. the item: the very instance the client was shown (fingerprint), not merely an item with the same id
    CItem* PItem = PInventory->GetItem(static_cast<uint8>(*slot));
    if (PItem == nullptr || PItem->getID() != *itemId)
    {
        return refuse("stale");
    }
    const uint32 before = PItem->getQuantity();
    const auto   signature = PItem->getSignature();
    if (fingerprint(PItem->getID(), before, signature, PItem->m_extra) != *fp)
    {
        return refuse("stale");
    }
    if (*qty > before)
    {
        return refuse("qty");
    }
    const bool partial = *qty < before;
    // (a craft material is plain - craftable looks at this very stack - so a part of it is the same thing as the rest,
    // also for a fish, whose kind could carry a size)
    if (const auto code = itemPolicy(PItem, partial && !store.craft); !code.empty())
    {
        return refuse(code);
    }
    if (store.craft && !craftable(PItem))
    {
        return refuse("notcraft");
    }
    if (PItem->isBusy() || itemInUse(PChar, PItem))
    {
        return refuse("busy");
    }

    // claim it: from here nothing else (trade, equip, bazaar, sort, use) can change this stack
    auto claim = ItemClaimTransaction::start(PChar);
    if (!claim || claim->claimSlot(source, static_cast<uint8>(*slot)) != PItem)
    {
        if (claim)
        {
            claim->rollback();
        }
        return refuse("busy");
    }

    // the instance as it is in memory now (newer than its row if its extra bytes are still to be flushed)
    Extra extra{};
    std::memcpy(extra.data(), PItem->m_extra, ExtraSize);
    const uint32 remaining = before - *qty;

    uint32                    rowId = 0;
    uint32                    gen   = 0;
    uint64                    rev   = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;
    bool                      witnessSent = false;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, *scope, *reqid, fenceIssue);

                XITROVE_FAULT(2, "capacity");
                const auto used = must(db::preparedStmt(db::selected(store.mate != 0
                                                                         ? db::Query("SELECT COUNT(*) AS n FROM warehouse_squad_item WHERE accid = ? AND mate_id = ? AND ? IS NOT NULL")
                                                                         : db::Query("SELECT COUNT(*) AS n FROM warehouse_item WHERE accid = ? AND ? = 0 AND owner = ?")),
                                                        view.accid,
                                                        store.mate,
                                                        view.owner),
                                       "capacity");
                if (!used->next() || (used->get<uint32>("n") >= store.capacity && !store.craft))
                {
                    throw Refusal("full");
                }

                // the inventory row must be exactly the stack memory holds, or nothing happens ("sync")
                XITROVE_FAULT(3, "inventory");
                if (!partial)
                {
                    mustAffect(db::preparedStmt("DELETE FROM char_inventory WHERE charid = ? AND location = ? AND slot = ? AND itemId = ? AND quantity = ?",
                                                PChar->id,
                                                location,
                                                *slot,
                                                *itemId,
                                                before),
                               1,
                               "inventory delete");
                }
                else
                {
                    // The stack left behind keeps the current in-memory instance, so a stale row is corrected in the
                    // same step. That includes the signature: it lives in m_extra (CItem::getSignature decodes it), and
                    // Lua item:setExData/setExDataRaw change m_extra with only a dirty flag, whose flush writes `extra`
                    // but never the `signature` column - which LoadInventory then re-applies over the bytes. The
                    // deposited half stores getSignature() too, so both halves stay the same signed stack.
                    mustAffect(db::preparedStmt("UPDATE char_inventory SET quantity = ?, extra = ?, signature = ? "
                                                "WHERE charid = ? AND location = ? AND slot = ? AND itemId = ? AND quantity = ?",
                                                remaining,
                                                PItem->m_extra,
                                                signature,
                                                PChar->id,
                                                location,
                                                *slot,
                                                *itemId,
                                                before),
                               1,
                               "inventory update");
                }

                XITROVE_FAULT(4, "item row");
                if (store.craft)
                {
                    addCraft(view, static_cast<uint16>(*itemId), *qty);
                }
                else if (store.mate != 0)
                {
                    mustAffect(db::preparedStmt("INSERT INTO warehouse_squad_item (accid, owner_charid, mate_id, itemid, quantity, signature, extra, from_charid) "
                                                "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                                view.accid,
                                                store.owner,
                                                store.mate,
                                                static_cast<uint16>(*itemId),
                                                *qty,
                                                signature,
                                                PItem->m_extra,
                                                PChar->id),
                               1,
                               "item insert");
                }
                else
                {
                    mustAffect(db::preparedStmt("INSERT INTO warehouse_item (accid, owner, itemid, quantity, signature, extra, from_charid) VALUES (?, ?, ?, ?, ?, ?, ?)",
                                                view.accid,
                                                view.owner,
                                                static_cast<uint16>(*itemId),
                                                *qty,
                                                signature,
                                                PItem->m_extra,
                                                PChar->id),
                               1,
                               "item insert");
                }
                const auto id = must(db::preparedStmt("SELECT LAST_INSERT_ID() AS id"), "item id");
                if (!id->next())
                {
                    throw StatementFailed("no item id");
                }
                rowId = store.craft ? *itemId : id->get<uint32>("id"); // (a craft row is named by its item)

                XITROVE_FAULT(5, "generation");
                gen = bumpGeneration(view.accid, PChar->id);

                XITROVE_FAULT(6, "revision");
                mustAffect(db::preparedStmt("UPDATE warehouse_account SET rev = rev + 1 WHERE accid = ?", view.accid), 1, "revision");
                const auto revRow = must(db::preparedStmt("SELECT rev FROM warehouse_account WHERE accid = ?", view.accid), "revision read");
                if (!revRow->next())
                {
                    throw StatementFailed("no revision");
                }
                rev = revRow->get<uint64>("rev");

                result = fmt::format("row={}|slot={}|qty={}|left={}|rev={}", rowId, *slot, *qty, remaining, rev);

                // the commit witness, last
                XITROVE_FAULT(7, "witness");
                witnessSent = true;
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                                            view.accid,
                                            PChar->id,
                                            *reqid,
                                            op,
                                            params,
                                            result,
                                            rowId,
                                            static_cast<uint8>(*slot),
                                            static_cast<uint16>(*itemId),
                                            *qty,
                                            signature,
                                            PItem->m_extra,
                                            gen,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        claim->rollback();
        ensureNoOpenTransaction(PChar);
        const auto logged = findRequest(view.accid, *reqid);
        if (logged && logged->found)
        {
            return answerEarlier(*logged, params);
        }
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        claim->rollback();
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        // the work threw, so COMMIT was never sent (even when the witness INSERT itself was the failing statement):
        // certainly not committed, and the ROLLBACK (or the server, for a dead session) undid every statement
        ShowErrorFmt("[XITrove] deposit {} by {} failed{}: {}", *reqid, PChar->getName(), witnessSent ? " at the witness" : "", e.what());
        claim->rollback();
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (outcome == TxOutcome::Unsafe)
    {
        claim->rollback();
        failClosed(PChar, fmt::format("deposit {}: the connection's transaction state is unknown after a failed START TRANSACTION", *reqid));
        return refuse("halted");
    }
    if (outcome == TxOutcome::NotCommitted)
    {
        claim->rollback();
        return refuse("db");
    }

    if (outcome == TxOutcome::Unknown)
    {
        const auto committed = resolveOutcome(PChar, view.accid, *reqid, params);
        if (!committed)
        {
            claim->rollback();
            return refuse("halted");
        }
        if (!*committed)
        {
            claim->rollback();
            return refuse("db");
        }
    }

    // 5. known committed: memory follows, with no further database write
#ifdef XITROVE_TEST_HOOKS
    if (faultIs("memory-fail"))
    {
        claim->rollback();
        failClosed(PChar, fmt::format("deposit {} committed but memory could not follow (injected)", *reqid));
        return refuse("halted");
    }
#endif
    if (PInventory->GetItem(static_cast<uint8>(*slot)) != PItem)
    {
        claim->rollback();
        failClosed(PChar, fmt::format("deposit {} committed but slot {} no longer holds the claimed stack", *reqid, *slot));
        return refuse("halted");
    }

    // Releases the claim. Transaction::commit() is false only when the transaction is no longer Open or doCommit()
    // refuses (transaction.cpp); ItemClaimTransaction::doCommit() always returns true and this claim is still Open
    // (opened above, closed nowhere else), so it cannot fail here. Should that contract ever change, stop before memory
    // is touched: the database already holds the committed transfer.
    if (!claim->commit())
    {
        failClosed(PChar, fmt::format("deposit {} committed but its item claim could not be released", *reqid));
        return refuse("halted");
    }

    if (partial)
    {
        PItem->setQuantity(remaining);
        PChar->pushPacket<GP_SERV_COMMAND_ITEM_NUM>(source, static_cast<uint8>(*slot), remaining);
    }
    else
    {
        auto removed = PInventory->RemoveItem(static_cast<uint8>(*slot));
        PChar->pushPacket<GP_SERV_COMMAND_ITEM_ATTR>(nullptr, source, static_cast<uint8>(*slot));
        PChar->pushPacket<GP_SERV_COMMAND_ITEM_SAME>(PChar);
        // no luautils::OnItemDrop: the item did not drop, it went into storage (and items with one are refused)
    }
    PChar->updateCharVarCache(GenVar, static_cast<int32>(gen));
    forgetStock(store.mate);

#ifdef XITROVE_TEST_HOOKS
    ++testHooks.memoryApplies;
#endif

    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = op;
    out["replay"]  = false;
    return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// Withdrawal
// ---------------------------------------------------------------------------------------------------------------------

// ---- Rare items in a fight (2026-12-28, owner: "as long as you cannot do anything in a fight you could not have done
// otherwise"). A character can carry one of a Rare item, so a fight has room for one: the trove gives no second one while
// the fight lasts, whether the first came from the trove or from the bags. Everything else is free: it could have been
// carried. The fight is over when nothing has gone for the character for FightEnds (leaving a fight for a moment does not
// make a new one), or when it changes area.
constexpr auto FightEnds = 10s;

struct Fight
{
    std::unordered_set<uint16> rares;
    timer::time_point          last;
};

std::map<uint32, Fight> fights; // by character; only those that used a Rare item in one

auto fightOf(CCharEntity* PChar) -> Fight*
{
    const auto found = fights.find(PChar->id);
    if (found == fights.end())
    {
        return nullptr;
    }
    if (inCombat(PChar))
    {
        found->second.last = timer::now();
    }
    else if (timer::now() - found->second.last > FightEnds)
    {
        fights.erase(found);
        return nullptr;
    }
    return &found->second;
}

void noteRareUse(CCharEntity* PChar, const CItem* PItem)
{
    if (PChar == nullptr || PItem == nullptr || PItem->isType(ITEM_EQUIPMENT) || !PItem->hasFlag(xi::ItemFlag::Rare))
    {
        return;
    }
    if (auto* fight = fightOf(PChar); fight != nullptr)
    {
        fight->rares.insert(PItem->getID());
    }
    else if (inCombat(PChar))
    {
        fights[PChar->id] = Fight{ { PItem->getID() }, timer::now() };
    }
}

enum class TakeFor : uint8
{
    Inventory, // an ordinary withdrawal
    Use,       // (2026-12-28) one of it into the inventory, and used at once: "use" in params, op 'take'
    Discard,   // (2026-12-28) thrown away: nothing reaches the inventory, op 'toss'
};

// May this character use the item on itself now? "" = yes. The game's own checks, before anything leaves the trove (and
// again by the game when the use begins).
auto useBlock(CCharEntity* PChar, CItem* PItem) -> std::string
{
    auto* PUsable = dynamic_cast<CItemUsable*>(PItem);
    if (PUsable == nullptr || !PItem->isType(ITEM_USABLE) || PItem->isType(ITEM_EQUIPMENT) || (PUsable->getValidTarget() & xi::TargetType::Self) != xi::TargetType::Self)
    {
        return "nouse";
    }
    if (PChar->inMogHouse() || PChar->PAI->IsUntargetable())
    {
        return "state";
    }
    // a match may bar a player's own items (as the game's item use packet, 0x037, does)
    if (PChar->conflictEntry != nullptr)
    {
        const auto* instance = PChar->conflictEntry->GetInstance();
        if (instance->GetSettings().restrictNormalItems && instance->IsActive())
        {
            return "noeffect";
        }
    }
    auto* PController = dynamic_cast<CPlayerController*>(PChar->PAI->GetController());
    if (PController == nullptr || !PController->canAct())
    {
        return "busy";
    }
    if (PItem->hasFlag(xi::ItemFlag::Rare))
    {
        if (const auto* fight = fightOf(PChar); fight != nullptr && fight->rares.contains(PItem->getID()))
        {
            return "rareused";
        }
    }
    if (std::get<0>(luautils::OnItemCheck(PChar, PItem, PChar)) != 0)
    {
        return "noeffect"; // (full HP, medicated, ...)
    }
    return "";
}

// (squad bags) mateArg as in apiPut: nil / 0 = the trove; a squad mate's id = out of that mate's bag ("btake").
auto apiTake(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg, sol::object rowIdArg, sol::object itemIdArg, sol::object qtyArg,
             sol::object mateArg = sol::lua_nil, TakeFor purpose = TakeFor::Inventory) -> sol::table
{
    auto*      PChar   = toChar(player);
    const bool toUse   = purpose == TakeFor::Use;
    const bool discard = purpose == TakeFor::Discard;

    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }

    const auto scope  = toText(scopeArg);
    const auto reqid  = toText(reqidArg);
    const auto rowId  = toUInt(rowIdArg, 1, 0xFFFFFFFF);
    const auto itemId = toUInt(itemIdArg, 1, 0xFFFE);
    const auto qty    = toUInt(qtyArg, 1, 0xFFFFFFFF);
    if (!reqid || !validReqId(*reqid) || !rowId || !itemId || !qty || (toUse && *qty != 1))
    {
        return refuse("badreq");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }

    Store store;
    if (const auto code = resolveStore(PChar, view, mateArg, store); !code.empty())
    {
        return refuse(code);
    }
    if (purpose != TakeFor::Inventory && (store.mate != 0 || (toUse && store.craft)))
    {
        return refuse("badreq"); // (a mate's bag is the mate's; materials are not used)
    }
    const std::string op = discard ? "toss" : store.mate != 0 || store.craft ? "btake" : "take";

    const auto params = purpose != TakeFor::Inventory
                            ? fmt::format("{}|actor={}|bag={}|row={}|item={}|qty={}", toUse ? "use" : "toss", PChar->id, store.craft ? "craft" : "0", *rowId, *itemId, *qty)
                        : store.craft
                            ? fmt::format("btake|actor={}|bag=craft|row={}|item={}|qty={}", PChar->id, *rowId, *itemId, *qty)
                        : store.mate != 0
                            ? fmt::format("btake|actor={}|bag={}|row={}|item={}|qty={}", PChar->id, store.mate, *rowId, *itemId, *qty)
                            : fmt::format("take|actor={}|row={}|item={}|qty={}", PChar->id, *rowId, *itemId, *qty);

    // the scope, before this account's request history is read (and again in the transaction: openAccount)
    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }

    const auto earlier = findRequest(view.accid, *reqid);
    if (!earlier)
    {
        return refuse("busy");
    }
    if (earlier->found)
    {
        return answerEarlier(*earlier, params);
    }

    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    if (const auto code = transferBlock(PChar, toUse); !code.empty())
    {
        return refuse(code);
    }

    // the stored stack, owned by this account (another account's row id answers like a missing one)
    const auto stored = db::preparedStmt(db::selected(store.mate != 0
                                                          ? db::Query("SELECT itemid, quantity, signature, extra FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? AND ? IS NOT NULL")
                                                      : store.craft
                                                          ? db::Query("SELECT itemid, quantity, '' AS signature, UNHEX(REPEAT('00', 24)) AS extra FROM warehouse_craft WHERE itemid = ? AND accid = ? AND ? = 0 AND owner = ?")
                                                          : db::Query("SELECT itemid, quantity, signature, extra FROM warehouse_item WHERE id = ? AND accid = ? AND ? = 0 AND owner = ?")),
                                         *rowId,
                                         view.accid,
                                         store.mate,
                                         view.owner);
    if (!stored)
    {
        return refuse("busy");
    }
    if (!stored->next())
    {
        return refuse("gone");
    }
    const auto storedItem = stored->get<uint16>("itemid");
    const auto storedQty  = stored->get<uint32>("quantity");
    const auto signature  = stored->get<std::string>("signature");
    const auto extraBytes = rawExtraOf(stored);
    const auto extraValid = blobToExtra(extraBytes);
    if (storedItem != *itemId)
    {
        return refuse("stale");
    }
    if (!extraValid)
    {
        return refuse("corrupt"); // not 24 bytes: never rebuilt into a guessed instance; the row stays as it is
    }
    const Extra& extra = *extraValid;
    if (*qty > storedQty)
    {
        return refuse("qty");
    }

    auto PItem = hydrate(storedItem, *qty, signature, extra);
    if (PItem == nullptr)
    {
        return refuse("unknown"); // no template any more: the row stays as it is
    }
    const bool partial = *qty < storedQty;
    if (const auto code = itemPolicy(PItem.get(), partial && !store.craft); !code.empty()) // (craft: only plain pieces, as in apiPut)
    {
        return refuse(code); // refused now (a server update changed the item?): the row stays as it is
    }
    if (!discard && *qty > PItem->getStackSize())
    {
        return refuse("stack"); // never a stack above the current template's size (stack switch)
    }
    if (!discard && PItem->hasFlag(xi::ItemFlag::Rare) && charutils::HasItem(PChar, storedItem))
    {
        return refuse("rare");
    }
    if (toUse)
    {
        if (const auto code = useBlock(PChar, PItem.get()); !code.empty())
        {
            return refuse(code);
        }
    }

    auto* PInventory = PChar->getStorage(xi::Container::Inventory);
    uint8 target     = 0;
    for (uint8 i = 1; i <= PInventory->GetSize() && !discard; ++i)
    {
        if (PInventory->GetItem(i) == nullptr)
        {
            target = i;
            break;
        }
    }
    if (target == 0 && !discard)
    {
        return refuse("invfull");
    }

    uint32                    gen = 0;
    uint64                    rev = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;
    bool                      witnessSent = false;
    const uint32              left        = storedQty - *qty;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, *scope, *reqid, fenceIssue);

                // the row again, locked: it must still be what the item was built from
                XITROVE_FAULT(2, "item row lock");
                const auto row = must(db::preparedStmt(db::selected(store.mate != 0
                                                                        ? db::Query("SELECT itemid, quantity, signature, extra FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? AND ? IS NOT NULL FOR UPDATE")
                                                                    : store.craft
                                                                        ? db::Query("SELECT itemid, quantity, '' AS signature, UNHEX(REPEAT('00', 24)) AS extra FROM warehouse_craft WHERE itemid = ? AND accid = ? AND ? = 0 AND owner = ? FOR UPDATE")
                                                                        : db::Query("SELECT itemid, quantity, signature, extra FROM warehouse_item WHERE id = ? AND accid = ? AND ? = 0 AND owner = ? FOR UPDATE")),
                                                       *rowId,
                                                       view.accid,
                                                       store.mate,
                                                       view.owner),
                                      "item row lock");
                if (!row->next())
                {
                    throw Refusal("gone");
                }
                if (row->get<uint16>("itemid") != storedItem || row->get<uint32>("quantity") != storedQty ||
                    row->get<std::string>("signature") != signature || rawExtraOf(row) != extraBytes)
                {
                    throw Refusal("stale");
                }

                XITROVE_FAULT(3, "item row");
                if (!partial)
                {
                    mustAffect(db::preparedStmt(db::selected(store.craft
                                                                 ? db::Query("DELETE FROM warehouse_craft WHERE itemid = ? AND accid = ? AND ? = 0 AND owner = ? AND quantity = ?")
                                                             : store.mate != 0
                                                                 ? db::Query("DELETE FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? AND ? IS NOT NULL AND quantity = ?")
                                                                 : db::Query("DELETE FROM warehouse_item WHERE id = ? AND accid = ? AND ? = 0 AND owner = ? AND quantity = ?")),
                                                *rowId,
                                                view.accid,
                                                store.mate,
                                                view.owner,
                                                storedQty),
                               1,
                               "item delete");
                }
                else
                {
                    mustAffect(db::preparedStmt(db::selected(store.craft
                                                                 ? db::Query("UPDATE warehouse_craft SET quantity = ? WHERE itemid = ? AND accid = ? AND ? = 0 AND owner = ? AND quantity = ?")
                                                             : store.mate != 0
                                                                 ? db::Query("UPDATE warehouse_squad_item SET quantity = ? WHERE id = ? AND accid = ? AND mate_id = ? AND ? IS NOT NULL AND quantity = ?")
                                                                 : db::Query("UPDATE warehouse_item SET quantity = ? WHERE id = ? AND accid = ? AND ? = 0 AND owner = ? AND quantity = ?")),
                                                left,
                                                *rowId,
                                                view.accid,
                                                store.mate,
                                                view.owner,
                                                storedQty),
                               1,
                               "item update");
                }

                // a row already in that slot means the database and memory disagree: duplicate key, nothing happens
                XITROVE_FAULT(4, "inventory");
                if (!discard) // (thrown away: no inventory changes, so no token either, as for an auction listing)
                {
                    const auto inserted = db::preparedStmt("INSERT INTO char_inventory (charid, location, slot, itemId, quantity, signature, extra) VALUES (?, 0, ?, ?, ?, ?, ?)",
                                                           PChar->id,
                                                           target,
                                                           storedItem,
                                                           *qty,
                                                           signature,
                                                           extra);
                    if (!inserted || inserted->rowsAffected() != 1)
                    {
                        throw Refusal("sync");
                    }

                    XITROVE_FAULT(5, "generation");
                    gen = bumpGeneration(view.accid, PChar->id);
                }

                XITROVE_FAULT(6, "revision");
                mustAffect(db::preparedStmt("UPDATE warehouse_account SET rev = rev + 1 WHERE accid = ?", view.accid), 1, "revision");
                const auto revRow = must(db::preparedStmt("SELECT rev FROM warehouse_account WHERE accid = ?", view.accid), "revision read");
                if (!revRow->next())
                {
                    throw StatementFailed("no revision");
                }
                rev = revRow->get<uint64>("rev");

                result = fmt::format("row={}|slot={}|qty={}|left={}|rev={}", *rowId, target, *qty, left, rev);

                XITROVE_FAULT(7, "witness");
                witnessSent = true;
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                                            view.accid,
                                            PChar->id,
                                            *reqid,
                                            op,
                                            params,
                                            result,
                                            *rowId,
                                            target,
                                            storedItem,
                                            *qty,
                                            signature,
                                            extra,
                                            gen,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        const auto logged = findRequest(view.accid, *reqid);
        if (logged && logged->found)
        {
            return answerEarlier(*logged, params);
        }
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        // the work threw, so COMMIT was never sent: certainly not committed
        ShowErrorFmt("[XITrove] withdrawal {} by {} failed{}: {}", *reqid, PChar->getName(), witnessSent ? " at the witness" : "", e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (outcome == TxOutcome::Unsafe)
    {
        failClosed(PChar, fmt::format("withdrawal {}: the connection's transaction state is unknown after a failed START TRANSACTION", *reqid));
        return refuse("halted");
    }
    if (outcome == TxOutcome::NotCommitted)
    {
        return refuse("db");
    }

    if (outcome == TxOutcome::Unknown)
    {
        const auto committed = resolveOutcome(PChar, view.accid, *reqid, params);
        if (!committed)
        {
            return refuse("halted");
        }
        if (!*committed)
        {
            return refuse("db");
        }
    }

#ifdef XITROVE_TEST_HOOKS
    if (faultIs("memory-fail"))
    {
        failClosed(PChar, fmt::format("withdrawal {} committed but memory could not follow (injected)", *reqid));
        return refuse("halted");
    }
#endif

    if (discard)
    {
        forgetStock(store.mate);
        ShowInfoFmt("[XITrove] {} discarded {} x item {} from the {}", PChar->getName(), *qty, storedItem, store.craft ? "craft storage" : "trove");
        sol::table out = resultTable(result);
        out["ok"]      = true;
        out["code"]    = "ok";
        out["op"]      = op;
        out["replay"]  = false;
        return out;
    }

    // known committed: the item goes into the slot its row was written to
    if (PInventory->GetItem(target) != nullptr || PInventory->InsertItem(std::move(PItem), target) != target)
    {
        failClosed(PChar, fmt::format("withdrawal {} committed but inventory slot {} could not take the item", *reqid, target));
        return refuse("halted");
    }
    PChar->pushPacket<GP_SERV_COMMAND_ITEM_ATTR>(PInventory->GetItem(target), xi::Container::Inventory, target);
    PChar->pushPacket<GP_SERV_COMMAND_ITEM_SAME>(PChar);
    PChar->updateCharVarCache(GenVar, static_cast<int32>(gen));
    forgetStock(store.mate);

#ifdef XITROVE_TEST_HOOKS
    ++testHooks.memoryApplies;
#endif

    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = op;
    out["replay"]  = false;
    if (toUse)
    {
        // the game's own use, as if the player had picked it in the inventory: its cast time, its interruption, its
        // checks. Should it not begin, the item simply stays in the inventory.
        out["started"] = PChar->PAI->UseItem(EntityId(PChar), std::to_underlying(xi::Container::Inventory), target);
    }
    return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// Auction house from the trove (2026-12-14, silenthill27 "sell en masse from xitrove"; Hurami: "auction house listing,
// cover any item"; wildthing gave permission)
// ---------------------------------------------------------------------------------------------------------------------
//
// XiTroveAhPrice(player, itemId) -> the prices the window suggests: the median of the item's last ten sales on this
// world's auction house (single and stack apart), less a tenth so the market picks them up quickly. 0 = no sale known.
// Nothing is written.
//
// XiTroveList(player, scope, reqid, rowId, itemId, qty, priceSingle, priceStack) -> puts ONE whole trove row up on the
// auction house as this character: full stacks as stack listings (priceStack), the rest as single listings
// (priceSingle). Only rows of the account's own trove (never a squad bag), plain (no signature, 24 zero bytes: the
// auction house keeps no data of an item), of an item the auction house takes (a category, not NoAuction), whole rows
// only, at most MaxListings listings. Conventions as take: every check before, then in one transaction the account
// lock (openAccount), the row again FOR UPDATE, its delete, the auction rows, the revision, and the witness last.
// Nothing in the server's memory changes (no character, no inventory), so no generation token is drawn (gen 0, like
// a merge). The gil comes as for any listing of the player's: when it sells.
// (2026-12-18) With CraftMate as the last argument the pieces come out of the craft storage: the row is the item id, and
// any part of the total may go up, at most MaxListings listings a request.
constexpr uint32 MaxListings  = 99;
constexpr uint32 MaxListPrice = 999999999;

auto apiAhPrice(CLuaBaseEntity* player, sol::object itemIdArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }

    const auto itemId = toUInt(itemIdArg, 1, 0xFFFE);
    if (!itemId)
    {
        return refuse("badreq");
    }

    const Extra noExtra{};
    const auto PItem = hydrate(static_cast<uint16>(*itemId), 1, "", noExtra);
    if (PItem == nullptr)
    {
        return refuse("unknown");
    }

    auto suggest = [&](int stack) -> std::optional<uint32>
    {
        const auto rset = db::preparedStmt("SELECT sale FROM auction_house WHERE itemid = ? AND stack = ? AND sale > 0 ORDER BY sell_date DESC LIMIT 10",
                                           *itemId,
                                           stack);
        if (!rset)
        {
            return std::nullopt;
        }
        std::vector<uint32> sales;
        while (rset->next())
        {
            sales.push_back(rset->get<uint32>("sale"));
        }
        if (sales.empty())
        {
            return 0u;
        }
        std::sort(sales.begin(), sales.end());
        const uint64 median = sales[sales.size() / 2];
        return static_cast<uint32>(std::max<uint64>(1, median * 9 / 10));
    };

    const auto single = suggest(0);
    const auto stack  = suggest(1);
    if (!single || !stack)
    {
        return refuse("busy");
    }

    sol::table out  = ::lua.create_table();
    out["ok"]       = true;
    out["code"]     = "ok";
    out["single"]   = *single;
    out["stack"]    = PItem->getStackSize() > 1 ? *stack : 0;
    out["size"]     = PItem->getStackSize();
    out["listable"] = PItem->getAHCat() != 0 && !PItem->hasFlag(xi::ItemFlag::NoAuction);
    return out;
}

auto apiList(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg, sol::object rowIdArg, sol::object itemIdArg, sol::object qtyArg,
             sol::object priceSingleArg, sol::object priceStackArg, sol::object placeArg) -> sol::table
{
    auto* PChar = toChar(player);

    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }

    // (2026-12-14, Discord Zerikferil: "HC players can post things on the AH straight from the trove") Iron, Steel and
    // Silver have no auction house: not from the trove either. Randomized (4) is not hardcore and keeps it.
    if (const auto mode = PChar->getCharVar(HardcoreVar); mode >= 1 && mode <= 3)
    {
        return refuse("hardcore");
    }

    const auto scope       = toText(scopeArg);
    const auto reqid       = toText(reqidArg);
    const auto rowId       = toUInt(rowIdArg, 1, 0xFFFFFFFF);
    const auto itemId      = toUInt(itemIdArg, 1, 0xFFFE);
    const auto qty         = toUInt(qtyArg, 1, 0xFFFFFFFF);
    const auto priceSingle = toUInt(priceSingleArg, 0, MaxListPrice);
    const auto priceStack  = toUInt(priceStackArg, 0, MaxListPrice);
    if (!reqid || !validReqId(*reqid) || !rowId || !itemId || !qty || !priceSingle || !priceStack)
    {
        return refuse("badreq");
    }

    // (2026-12-18, Discord Miraglyth) the craft storage: its row is the item id, and a part of the total may go up
    const bool craft = placeArg.valid() && placeArg.get_type() != sol::type::lua_nil;
    if (craft && toUInt(placeArg, 0, 0xFFFFFFFF) != std::optional<uint32>(CraftMate))
    {
        return refuse("badreq");
    }
    if (craft && !craftAvailable)
    {
        return refuse("nocraft");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }

    const auto params = fmt::format("list|actor={}|row={}|item={}|qty={}|p1={}|ps={}", PChar->id, *rowId, *itemId, *qty, *priceSingle, *priceStack) + (craft ? "|bag=craft|" : "");

    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }

    const auto earlier = findRequest(view.accid, *reqid);
    if (!earlier)
    {
        return refuse("busy");
    }
    if (earlier->found)
    {
        return answerEarlier(*earlier, params);
    }

    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    if (const auto code = transferBlock(PChar); !code.empty())
    {
        return refuse(code);
    }

    const auto stored = db::preparedStmt(db::selected(craft ? db::Query("SELECT itemid, quantity, '' AS signature, UNHEX(REPEAT('00', 24)) AS extra FROM warehouse_craft WHERE itemid = ? AND accid = ? AND owner = ?")
                                                           : db::Query("SELECT itemid, quantity, signature, extra FROM warehouse_item WHERE id = ? AND accid = ? AND owner = ?")),
                                         *rowId,
                                         view.accid,
                                         view.owner);
    if (!stored)
    {
        return refuse("busy");
    }
    if (!stored->next())
    {
        return refuse("gone");
    }
    const auto storedItem = stored->get<uint16>("itemid");
    const auto storedQty  = stored->get<uint32>("quantity");
    const auto signature  = stored->get<std::string>("signature");
    const auto extraBytes = rawExtraOf(stored);
    if (storedItem != *itemId)
    {
        return refuse("stale");
    }
    if (craft ? *qty > storedQty : *qty != storedQty)
    {
        return refuse("qty"); // whole rows only (of the trove)
    }
    const uint32 left = storedQty - *qty;
    bool plain = signature.empty() && extraBytes.size() == ExtraSize &&
                 std::all_of(extraBytes.begin(), extraBytes.end(), [](char c)
                             { return c == 0; });
    // (2026-12-15, Discord Jaymz: a Mighty Ring at 50/50 charges could not be put up) a charged item's own data holds its
    // charges, so it is never all zero. As at the auction counter (auctionutils isPartiallyUsed), one with every charge
    // left may go up: the buyer gets a full one, which is what the auction house hands out anyway.
    if (!plain && signature.empty() && extraBytes.size() == ExtraSize)
    {
        Extra stored{};
        std::memcpy(stored.data(), extraBytes.data(), ExtraSize);
        if (auto PCharged = hydrate(storedItem, 1, "", stored); PCharged != nullptr && PCharged->isSubType(ITEM_CHARGED))
        {
            const auto* PUsable = dynamic_cast<CItemUsable*>(PCharged.get());
            plain = PUsable != nullptr && PUsable->getCurrentCharges() >= PUsable->getMaxCharges();
        }
    }
    if (!plain)
    {
        return refuse("noauction"); // the auction house keeps no signature and no data of an item
    }

    const Extra noExtra{};
    auto PItem = hydrate(storedItem, 1, "", noExtra);
    if (PItem == nullptr)
    {
        return refuse("unknown");
    }
    if (const auto code = itemPolicy(PItem.get(), false); !code.empty())
    {
        return refuse(code);
    }
    if (PItem->getAHCat() == 0 || PItem->hasFlag(xi::ItemFlag::NoAuction) || PItem->hasFlag(xi::ItemFlag::Exclusive))
    {
        return refuse("noauction");
    }

    const uint32 size    = std::max<uint32>(1, PItem->getStackSize());
    const uint32 stacks  = (size > 1 && *priceStack > 0) ? *qty / size : 0;
    const uint32 singles = *qty - stacks * size;
    if ((stacks > 0 && *priceStack == 0) || (singles > 0 && *priceSingle == 0))
    {
        return refuse("price");
    }
    if (stacks + singles > MaxListings)
    {
        return refuse("toomany");
    }

    uint64                    rev = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;
    bool                      witnessSent = false;
    const uint32              now         = earth_time::timestamp();
    const auto                sellerName  = PChar->getName();

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                openAccount(view.accid, PChar->id, *scope, *reqid, fenceIssue);

                const auto row = must(db::preparedStmt(db::selected(craft ? db::Query("SELECT itemid, quantity, '' AS signature, UNHEX(REPEAT('00', 24)) AS extra FROM warehouse_craft WHERE itemid = ? AND accid = ? AND owner = ? FOR UPDATE")
                                                                         : db::Query("SELECT itemid, quantity, signature, extra FROM warehouse_item WHERE id = ? AND accid = ? AND owner = ? FOR UPDATE")),
                                                       *rowId,
                                                       view.accid,
                                                       view.owner),
                                      "item row lock");
                if (!row->next())
                {
                    throw Refusal("gone");
                }
                if (row->get<uint16>("itemid") != storedItem || row->get<uint32>("quantity") != storedQty ||
                    row->get<std::string>("signature") != signature || rawExtraOf(row) != extraBytes)
                {
                    throw Refusal("stale");
                }

                if (left > 0)
                {
                    mustAffect(db::preparedStmt("UPDATE warehouse_craft SET quantity = ? WHERE itemid = ? AND accid = ? AND owner = ? AND quantity = ?", left, *rowId, view.accid, view.owner, storedQty), 1, "craft update");
                }
                else
                {
                    mustAffect(db::preparedStmt(db::selected(craft ? db::Query("DELETE FROM warehouse_craft WHERE itemid = ? AND accid = ? AND owner = ? AND quantity = ?")
                                                                   : db::Query("DELETE FROM warehouse_item WHERE id = ? AND accid = ? AND owner = ? AND quantity = ?")),
                                                *rowId,
                                                view.accid,
                                                view.owner,
                                                storedQty),
                               1,
                               "item delete");
                }

                for (uint32 i = 0; i < stacks + singles; ++i)
                {
                    const bool isStack = i < stacks;
                    mustAffect(db::preparedStmt("INSERT INTO auction_house (itemid, stack, seller, seller_name, date, price) VALUES (?, ?, ?, ?, ?, ?)",
                                                storedItem,
                                                isStack ? 1 : 0,
                                                PChar->id,
                                                sellerName,
                                                now,
                                                isStack ? *priceStack : *priceSingle),
                               1,
                               "auction listing");
                }

                mustAffect(db::preparedStmt("UPDATE warehouse_account SET rev = rev + 1 WHERE accid = ?", view.accid), 1, "revision");
                const auto revRow = must(db::preparedStmt("SELECT rev FROM warehouse_account WHERE accid = ?", view.accid), "revision read");
                if (!revRow->next())
                {
                    throw StatementFailed("no revision");
                }
                rev = revRow->get<uint64>("rev");

                result = fmt::format("row={}|slot=0|qty={}|left={}|rev={}|stacks={}|singles={}", *rowId, *qty, left, rev, stacks, singles);

                witnessSent = true;
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                                            view.accid,
                                            PChar->id,
                                            *reqid,
                                            "list",
                                            params,
                                            result,
                                            *rowId,
                                            0,
                                            storedItem,
                                            *qty,
                                            signature,
                                            noExtra,
                                            0,
                                            rev),
                           1,
                           "witness");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        const auto logged = findRequest(view.accid, *reqid);
        if (logged && logged->found)
        {
            return answerEarlier(*logged, params);
        }
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] auction listing {} by {} failed{}: {}", *reqid, PChar->getName(), witnessSent ? " at the witness" : "", e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (outcome == TxOutcome::Unsafe)
    {
        failClosed(PChar, fmt::format("auction listing {}: the connection's transaction state is unknown after a failed START TRANSACTION", *reqid));
        return refuse("halted");
    }
    if (outcome == TxOutcome::NotCommitted)
    {
        return refuse("db");
    }
    if (outcome == TxOutcome::Unknown)
    {
        const auto committed = resolveOutcome(PChar, view.accid, *reqid, params);
        if (!committed)
        {
            return refuse("halted");
        }
        if (!*committed)
        {
            return refuse("db");
        }
    }

    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = "list";
    out["replay"]  = false;
    return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// Merge stacks (xitrove-merge-stacks-design-2026-12-02.md)
// ---------------------------------------------------------------------------------------------------------------------
//
// One manual request joins the stored stacks of the whole account that are the same plain thing, so that they take as
// few slots as their quantity needs. It changes rows of warehouse_item only: no character, no inventory, no character
// variable and nothing in this server's memory - so there is no "memory follows the commit" step, and the caller's
// generation token is not drawn anew (the log row says gen 0, like a cancellation).
//
// What takes part: rows of this account with an EMPTY signature and exactly 24 ZERO bytes of own data, of an item this
// server knows and whose plain stacks may be joined (mergeableItem: it stacks, the trove stores it, it is not Rare or
// Exclusive - ordinary stackables and ammunition), with a quantity of at least 1 and below the item's current stack
// size. Everything else - signed, augmented, charged, damaged, unknown, full or over-full rows - is neither read into
// a sum nor written.
//
// Per item, with its rows in rising id: the first rows are filled to the stack size, the next one takes the rest, the
// others are deleted. An item is only touched when that frees at least one row. The sum of every item is checked
// against the database again before COMMIT.
//
// Conventions as put and take: every check before the transaction; inside it the account lock first (openAccount:
// scope, lock state, request id, restore fence), conditional writes with the affected rows checked, the revision, and
// last the request log row - the commit witness. The before/after of every changed row goes to warehouse_merge in the
// same transaction, under (accid, reqid): written before the witness, so the witness stays the last, deciding write.
// Nothing to join is a refusal ("nothing"): no row written, the revision unchanged.

// May plain stacks of this item be joined? The item must stack, must be one the trove stores at all (the item policy
// for a whole stack: no script, no Exclusive or undeliverable item, no linkshell, furnishing, slip, gil), must not be
// Rare or Exclusive, and its own data must be of a kind a plain stack can have none of: none at all, or the augment
// kind that every piece of equipment has - which is what ammunition is (arrows, bolts, bullets, throwing weapons).
//
// This is deliberately NOT the rule for moving a PART of a stack (itemPolicy with partial = true). That rule refuses
// every equipment-type item because such a stack MAY carry data of its own (augments, a signature) that a division
// would have to copy or drop; it judges by the kind of item, not by the stack. A merge judges every row itself: only
// rows whose signature is empty and whose 24 data bytes are all zero take part (see apiMerge), so there is no data to
// copy or drop. Deposits and withdrawals keep their rule unchanged.
auto mergeableItem(const CItem* PItem) -> bool
{
    if (PItem == nullptr || PItem->getStackSize() <= 1 || PItem->hasFlag(xi::ItemFlag::Rare) || PItem->hasFlag(xi::ItemFlag::Exclusive))
    {
        return false;
    }
    if (!itemPolicy(PItem, false).empty())
    {
        return false;
    }
    const auto kind = Exdata::getType(PItem);
    return kind == Exdata::Type::None || kind == Exdata::Type::Augment;
}

struct MergeRow
{
    uint32      id       = 0;
    uint16      itemId   = 0;
    uint32      qty      = 0;
    uint32      fromChar = 0;
    std::string storedAt;
    bool        plain = false;
    uint32      after = 0; // the quantity after the merge (0 = the row goes)
    bool        touch = false;
};

auto apiMerge(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg) -> sol::table
{
    auto* PChar = toChar(player);

    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }

    const auto scope = toText(scopeArg);
    const auto reqid = toText(reqidArg);
    if (!reqid || !validReqId(*reqid))
    {
        return refuse("badreq");
    }
    if (!mergeAvailable)
    {
        return refuse("nomerge"); // warehouse_merge is missing or not InnoDB: no merge without its audit rows
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }

    const auto params = fmt::format("merge|actor={}", PChar->id);

    // the scope, before this account's request history is read (and again in the transaction: openAccount)
    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }

    const auto earlier = findRequest(view.accid, *reqid);
    if (!earlier)
    {
        return refuse("busy");
    }
    if (earlier->found)
    {
        return answerEarlier(*earlier, params);
    }

    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    if (const auto code = transferBlock(PChar); !code.empty())
    {
        return refuse(code); // the same gate as a deposit or withdrawal
    }

    uint64                    rev    = 0;
    uint32                    freed  = 0;
    uint32                    items  = 0;
    uint32                    before = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;
    bool                      witnessSent = false;
    const Extra               noExtra{};

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, *scope, *reqid, fenceIssue);

                // every row of the account, locked, in the order the merge works in
                XITROVE_FAULT(2, "rows lock");
                std::vector<MergeRow>    rows;
                std::map<uint16, uint64> sumBefore;
                {
                    const auto all = must(db::preparedStmt("SELECT id, itemid, quantity, signature, extra, from_charid, CAST(stored_at AS CHAR) AS stored_text "
                                                           "FROM warehouse_item WHERE accid = ? AND owner = ? ORDER BY itemid, id FOR UPDATE",
                                                           view.accid,
                                                           view.owner),
                                          "rows lock");
                    while (all->next())
                    {
                        MergeRow row;
                        row.id       = all->get<uint32>("id");
                        row.itemId   = all->get<uint16>("itemid");
                        row.qty      = all->get<uint32>("quantity");
                        row.fromChar = all->get<uint32>("from_charid");
                        row.storedAt = all->get<std::string>("stored_text");
                        row.after    = row.qty;
                        const auto signature = all->get<std::string>("signature");
                        const auto bytes     = rawExtraOf(all);
                        row.plain            = signature.empty() && bytes.size() == ExtraSize &&
                                    std::all_of(bytes.begin(), bytes.end(), [](char c)
                                                { return c == 0; });
                        sumBefore[row.itemId] += row.qty;
                        rows.push_back(std::move(row));
                    }
                }
                before = static_cast<uint32>(rows.size());

                // which rows change: item by item
                for (std::size_t first = 0; first < rows.size();)
                {
                    std::size_t last = first;
                    while (last < rows.size() && rows[last].itemId == rows[first].itemId)
                    {
                        ++last;
                    }

                    const uint16 itemId = rows[first].itemId;
                    const auto   PItem  = hydrate(itemId, 1, "", noExtra);
                    uint32       stack  = 0;
                    if (mergeableItem(PItem.get()))
                    {
                        stack = PItem->getStackSize();
                    }

                    std::vector<MergeRow*> part;
                    uint64                 total = 0;
                    if (stack > 1)
                    {
                        for (std::size_t i = first; i < last; ++i)
                        {
                            if (rows[i].plain && rows[i].qty >= 1 && rows[i].qty < stack)
                            {
                                part.push_back(&rows[i]);
                                total += rows[i].qty;
                            }
                        }
                    }

                    const uint64 full   = stack > 1 ? total / stack : 0;
                    const uint32 rest   = stack > 1 ? static_cast<uint32>(total % stack) : 0;
                    const uint64 needed = full + (rest > 0 ? 1 : 0);
                    if (part.size() >= 2 && needed < part.size())
                    {
                        ++items;
                        for (std::size_t i = 0; i < part.size(); ++i)
                        {
                            const uint32 target = i < full ? stack : (i == full ? rest : 0);
                            part[i]->after      = target;
                            part[i]->touch      = target != part[i]->qty;
                            if (target == 0)
                            {
                                ++freed;
                            }
                        }
                    }

                    first = last;
                }

                if (freed == 0)
                {
                    throw Refusal("nothing");
                }

                // the changes, each conditional on what was read, and their record
                XITROVE_FAULT(3, "rows change");
                for (const auto& row : rows)
                {
                    if (!row.touch)
                    {
                        continue;
                    }

                    if (row.after == 0)
                    {
                        mustAffect(db::preparedStmt("DELETE FROM warehouse_item WHERE id = ? AND accid = ? AND owner = ? AND quantity = ?", row.id, view.accid, view.owner, row.qty), 1, "merge delete");
                    }
                    else
                    {
                        mustAffect(db::preparedStmt("UPDATE warehouse_item SET quantity = ? WHERE id = ? AND accid = ? AND owner = ? AND quantity = ?", row.after, row.id, view.accid, view.owner, row.qty),
                                   1,
                                   "merge update");
                    }
                }

                XITROVE_FAULT(4, "merge record");
                for (const auto& row : rows)
                {
                    if (!row.touch)
                    {
                        continue;
                    }

                    mustAffect(db::preparedStmt("INSERT INTO warehouse_merge (accid, reqid, item_row, itemid, qty_before, qty_after, from_charid_before, stored_at_before) "
                                                "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                                view.accid,
                                                *reqid,
                                                row.id,
                                                row.itemId,
                                                row.qty,
                                                row.after,
                                                row.fromChar,
                                                row.storedAt),
                               1,
                               "merge record");
                }

                // the proof, from the database itself: every item still has its sum, and exactly `freed` rows are gone
                XITROVE_FAULT(5, "merge check");
                {
                    const auto sums = must(db::preparedStmt("SELECT itemid, CAST(SUM(quantity) AS UNSIGNED) AS q, COUNT(*) AS n FROM warehouse_item WHERE accid = ? AND owner = ? GROUP BY itemid",
                                                            view.accid,
                                                            view.owner),
                                           "merge check");
                    uint64      rowsNow  = 0;
                    std::size_t itemsNow = 0;
                    while (sums->next())
                    {
                        const auto found = sumBefore.find(sums->get<uint16>("itemid"));
                        if (found == sumBefore.end() || found->second != sums->get<uint64>("q"))
                        {
                            throw StatementFailed("merge check: the quantity of an item changed");
                        }
                        rowsNow += sums->get<uint64>("n");
                        ++itemsNow;
                    }
                    if (itemsNow != sumBefore.size() || rowsNow + freed != before)
                    {
                        throw StatementFailed("merge check: the rows do not add up");
                    }
                }

                XITROVE_FAULT(6, "revision");
                mustAffect(db::preparedStmt("UPDATE warehouse_account SET rev = rev + 1 WHERE accid = ?", view.accid), 1, "revision");
                const auto revRow = must(db::preparedStmt("SELECT rev FROM warehouse_account WHERE accid = ?", view.accid), "revision read");
                if (!revRow->next())
                {
                    throw StatementFailed("no revision");
                }
                rev = revRow->get<uint64>("rev");

                // (row, slot, qty and left are the fields every transfer result has - "stat" reports them: for a merge
                // they are 0, 0, the slots freed and the stacks left)
                result = fmt::format("row=0|slot=0|qty={}|left={}|rev={}|freed={}|items={}|before={}|after={}", freed, before - freed, rev, freed, items, before, before - freed);

                XITROVE_FAULT(7, "witness");
                witnessSent = true;
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'merge', ?, ?, 0, 0, 0, ?, '', ?, 0, ?)",
                                            view.accid,
                                            PChar->id,
                                            *reqid,
                                            params,
                                            result,
                                            freed,
                                            noExtra,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        const auto logged = findRequest(view.accid, *reqid);
        if (logged && logged->found)
        {
            return answerEarlier(*logged, params);
        }
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        // the work threw, so COMMIT was never sent: certainly not committed
        ShowErrorFmt("[XITrove] merge {} by {} failed{}: {}", *reqid, PChar->getName(), witnessSent ? " at the witness" : "", e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (outcome == TxOutcome::Unsafe)
    {
        failClosed(PChar, fmt::format("merge {}: the connection's transaction state is unknown after a failed START TRANSACTION", *reqid));
        return refuse("halted");
    }
    if (outcome == TxOutcome::NotCommitted)
    {
        return refuse("db");
    }

    if (outcome == TxOutcome::Unknown)
    {
        const auto committed = resolveOutcome(PChar, view.accid, *reqid, params);
        if (!committed)
        {
            return refuse("halted");
        }
        if (!*committed)
        {
            return refuse("db");
        }
    }

    // known committed. Nothing in memory depends on it: stored stacks are read from the database every time.
    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = "merge";
    out["replay"]  = false;
    return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// Squad bags: operations that change stored rows only (no character inventory)
// ---------------------------------------------------------------------------------------------------------------------
//
// bmove  the player moves a stored stack between the trove and a bag, or between two bags
// use    the SERVER takes one item out of a bag (a mate eats, drinks or takes a medicine)
// badd   the SERVER puts plain items into a bag (a trade to the mate; what a mate carried before bag mode)
//
// Like Merge Stacks they touch no inventory, no character variable (badd's one exception is named there) and nothing
// in this server's memory, so there is no "memory follows the commit" step and the generation token is not drawn
// anew (gen 0 in the log). Conventions as put and take: the account lock first (openAccount), conditional writes with
// the affected rows checked, the revision, and last the request log row - the commit witness.

// The revision, +1, inside a transaction.
auto bumpRevision(uint32 accid) -> uint64
{
    mustAffect(db::preparedStmt("UPDATE warehouse_account SET rev = rev + 1 WHERE accid = ?", accid), 1, "revision");
    const auto revRow = must(db::preparedStmt("SELECT rev FROM warehouse_account WHERE accid = ?", accid), "revision read");
    if (!revRow->next())
    {
        throw StatementFailed("no revision");
    }
    return revRow->get<uint64>("rev");
}

// After runTransaction, for an operation without a memory step: "" = known committed, otherwise the refusal.
auto settleStored(CCharEntity* PChar, TxOutcome outcome, uint32 accid, const std::string& reqid, const std::string& params, const char* what) -> std::string
{
    if (outcome == TxOutcome::Unsafe)
    {
        failClosed(PChar, fmt::format("{} {}: the connection's transaction state is unknown after a failed START TRANSACTION", what, reqid));
        return "halted";
    }
    if (outcome == TxOutcome::NotCommitted)
    {
        return "db";
    }
    if (outcome == TxOutcome::Unknown)
    {
        const auto committed = resolveOutcome(PChar, accid, reqid, params);
        if (!committed)
        {
            return "halted";
        }
        if (!*committed)
        {
            return "db";
        }
    }
    return "";
}

// A request id for an operation the server itself starts (never sent by a client, so it cannot come twice).
auto serverReqId(const char* prefix) -> std::string
{
    static uint64 counter = 0;
    const auto    now     = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::system_clock::now().time_since_epoch()).count();
    return fmt::format("{}{:x}-{:x}", prefix, static_cast<uint64>(now), ++counter);
}

auto apiBagMove(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg, sol::object fromArg, sol::object toArg, sol::object rowIdArg, sol::object itemIdArg,
                sol::object qtyArg) -> sol::table
{
    auto* PChar = toChar(player);

    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }

    const auto scope  = toText(scopeArg);
    const auto reqid  = toText(reqidArg);
    const auto fromId = toUInt(fromArg, 0, 0xFFFFFFFF);
    const auto toId   = toUInt(toArg, 0, 0xFFFFFFFF);
    const auto rowId  = toUInt(rowIdArg, 1, 0xFFFFFFFF);
    const auto itemId = toUInt(itemIdArg, 1, 0xFFFE);
    const auto qty    = toUInt(qtyArg, 1, 0xFFFFFFFF);
    if (!reqid || !validReqId(*reqid) || !fromId || !toId || *fromId == *toId || !rowId || !itemId || !qty)
    {
        return refuse("badreq");
    }
    if (!bagsAvailable)
    {
        return refuse("nobags");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }

    Store from;
    Store to;
    from.capacity = to.capacity = view.capacity;
    if (*fromId != 0)
    {
        if (const auto code = bagStore(PChar, view, *fromId, from); !code.empty())
        {
            return refuse(code);
        }
    }
    if (*toId != 0)
    {
        if (const auto code = bagStore(PChar, view, *toId, to); !code.empty())
        {
            return refuse(code);
        }
    }

    const auto params = fmt::format("bmove|actor={}|from={}|to={}|row={}|item={}|qty={}", PChar->id, from.mate, to.mate, *rowId, *itemId, *qty);

    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }

    const auto earlier = findRequest(view.accid, *reqid);
    if (!earlier)
    {
        return refuse("busy");
    }
    if (earlier->found)
    {
        return answerEarlier(*earlier, params);
    }

    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    if (const auto code = transferBlock(PChar); !code.empty())
    {
        return refuse(code); // the same gate as a deposit or withdrawal
    }

    // the stored stack, in the place it is said to be
    const auto stored = db::preparedStmt(db::selected(from.mate != 0
                                                          ? db::Query("SELECT itemid, quantity, signature, extra, from_charid FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? AND ? IS NOT NULL")
                                                          : db::Query("SELECT itemid, quantity, signature, extra, from_charid FROM warehouse_item WHERE id = ? AND accid = ? AND ? = 0 AND owner = ?")),
                                         *rowId,
                                         view.accid,
                                         from.mate,
                                         view.owner);
    if (!stored)
    {
        return refuse("busy");
    }
    if (!stored->next())
    {
        return refuse("gone");
    }
    const auto storedItem = stored->get<uint16>("itemid");
    const auto storedQty  = stored->get<uint32>("quantity");
    const auto signature  = stored->get<std::string>("signature");
    const auto fromChar   = stored->get<uint32>("from_charid");
    const auto extraBytes = rawExtraOf(stored);
    const auto extraValid = blobToExtra(extraBytes);
    if (storedItem != *itemId)
    {
        return refuse("stale");
    }
    if (!extraValid)
    {
        return refuse("corrupt");
    }
    const Extra& extra = *extraValid;
    if (*qty > storedQty)
    {
        return refuse("qty");
    }
    const auto PItem = hydrate(storedItem, *qty, signature, extra);
    if (PItem == nullptr)
    {
        return refuse("unknown");
    }
    const bool partial = *qty < storedQty;
    if (const auto code = itemPolicy(PItem.get(), partial); !code.empty())
    {
        return refuse(code);
    }

    uint32                    newRow = 0;
    uint64                    rev    = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;
    bool                      witnessSent = false;
    const uint32              left        = storedQty - *qty;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, *scope, *reqid, fenceIssue);

                XITROVE_FAULT(2, "item row lock");
                const auto row = must(db::preparedStmt(db::selected(from.mate != 0
                                                                        ? db::Query("SELECT itemid, quantity, signature, extra FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? AND ? IS NOT NULL FOR UPDATE")
                                                                        : db::Query("SELECT itemid, quantity, signature, extra FROM warehouse_item WHERE id = ? AND accid = ? AND ? = 0 AND owner = ? FOR UPDATE")),
                                                       *rowId,
                                                       view.accid,
                                                       from.mate,
                                                       view.owner),
                                      "item row lock");
                if (!row->next())
                {
                    throw Refusal("gone");
                }
                if (row->get<uint16>("itemid") != storedItem || row->get<uint32>("quantity") != storedQty || row->get<std::string>("signature") != signature ||
                    rawExtraOf(row) != extraBytes)
                {
                    throw Refusal("stale");
                }

                XITROVE_FAULT(3, "capacity");
                const auto used = must(db::preparedStmt(db::selected(to.mate != 0
                                                                         ? db::Query("SELECT COUNT(*) AS n FROM warehouse_squad_item WHERE accid = ? AND mate_id = ? AND ? IS NOT NULL")
                                                                         : db::Query("SELECT COUNT(*) AS n FROM warehouse_item WHERE accid = ? AND ? = 0 AND owner = ?")),
                                                        view.accid,
                                                        to.mate,
                                                        view.owner),
                                       "capacity");
                if (!used->next() || used->get<uint32>("n") >= to.capacity)
                {
                    throw Refusal("full");
                }

                XITROVE_FAULT(4, "item row");
                if (!partial)
                {
                    mustAffect(db::preparedStmt(db::selected(from.mate != 0
                                                                 ? db::Query("DELETE FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? AND ? IS NOT NULL AND quantity = ?")
                                                                 : db::Query("DELETE FROM warehouse_item WHERE id = ? AND accid = ? AND ? = 0 AND owner = ? AND quantity = ?")),
                                                *rowId,
                                                view.accid,
                                                from.mate,
                                                view.owner,
                                                storedQty),
                               1,
                               "item delete");
                }
                else
                {
                    mustAffect(db::preparedStmt(db::selected(from.mate != 0
                                                                 ? db::Query("UPDATE warehouse_squad_item SET quantity = ? WHERE id = ? AND accid = ? AND mate_id = ? AND ? IS NOT NULL AND quantity = ?")
                                                                 : db::Query("UPDATE warehouse_item SET quantity = ? WHERE id = ? AND accid = ? AND ? = 0 AND owner = ? AND quantity = ?")),
                                                left,
                                                *rowId,
                                                view.accid,
                                                from.mate,
                                                view.owner,
                                                storedQty),
                               1,
                               "item update");
                }

                XITROVE_FAULT(5, "item insert");
                if (to.mate != 0)
                {
                    mustAffect(db::preparedStmt("INSERT INTO warehouse_squad_item (accid, owner_charid, mate_id, itemid, quantity, signature, extra, from_charid) "
                                                "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                                view.accid,
                                                to.owner,
                                                to.mate,
                                                storedItem,
                                                *qty,
                                                signature,
                                                extra,
                                                fromChar),
                               1,
                               "item insert");
                }
                else
                {
                    mustAffect(db::preparedStmt("INSERT INTO warehouse_item (accid, owner, itemid, quantity, signature, extra, from_charid) VALUES (?, ?, ?, ?, ?, ?, ?)",
                                                view.accid,
                                                view.owner,
                                                storedItem,
                                                *qty,
                                                signature,
                                                extra,
                                                fromChar),
                               1,
                               "item insert");
                }
                const auto id = must(db::preparedStmt("SELECT LAST_INSERT_ID() AS id"), "item id");
                if (!id->next())
                {
                    throw StatementFailed("no item id");
                }
                newRow = id->get<uint32>("id");

                XITROVE_FAULT(6, "revision");
                rev = bumpRevision(view.accid);

                result = fmt::format("row={}|slot=0|qty={}|left={}|rev={}", newRow, *qty, left, rev);

                XITROVE_FAULT(7, "witness");
                witnessSent = true;
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'bmove', ?, ?, ?, 0, ?, ?, ?, ?, 0, ?)",
                                            view.accid,
                                            PChar->id,
                                            *reqid,
                                            params,
                                            result,
                                            newRow,
                                            storedItem,
                                            *qty,
                                            signature,
                                            extra,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        const auto logged = findRequest(view.accid, *reqid);
        if (logged && logged->found)
        {
            return answerEarlier(*logged, params);
        }
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] move {} by {} failed{}: {}", *reqid, PChar->getName(), witnessSent ? " at the witness" : "", e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (const auto code = settleStored(PChar, outcome, view.accid, *reqid, params, "move"); !code.empty())
    {
        return refuse(code);
    }

    forgetStock(from.mate);
    forgetStock(to.mate);

    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = "bmove";
    out["replay"]  = false;
    return out;
}

// The server takes ONE of an item out of a mate's bag: the mate eats, drinks or takes a medicine. Called by the squad
// scripts for the mate's owner; no client asks for it, so the request id and the scope are made here. The row with the
// lowest id that holds the item gives one up. Answers ok + left (how many of that item the bag still holds), or a
// refusal - then the mate did NOT get the item and must not act as if it had.
auto apiBagUse(CLuaBaseEntity* player, sol::object mateArg, sol::object itemIdArg) -> sol::table
{
    auto* PChar = toChar(player);

    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto mate   = toUInt(mateArg, 1, 0xFFFFFFFF);
    const auto itemId = toUInt(itemIdArg, 1, 0xFFFE);
    if (!mate || !itemId)
    {
        return refuse("badreq");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    Store store;
    if (const auto code = bagStore(PChar, view, *mate, store); !code.empty())
    {
        return refuse(code);
    }

    const auto reqid  = serverReqId("u");
    const auto scope  = scopeFor(PChar->id);
    const auto params = fmt::format("use|actor={}|bag={}|item={}", PChar->id, store.mate, *itemId);

    uint64                    rev  = 0;
    uint32                    left = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, scope, reqid, fenceIssue);

                XITROVE_FAULT(2, "item row lock");
                const auto row = must(db::preparedStmt("SELECT id, quantity, signature, extra FROM warehouse_squad_item "
                                                       "WHERE accid = ? AND mate_id = ? AND itemid = ? AND quantity >= 1 ORDER BY id LIMIT 1 FOR UPDATE",
                                                       view.accid,
                                                       store.mate,
                                                       static_cast<uint16>(*itemId)),
                                      "item row lock");
                if (!row->next())
                {
                    throw Refusal("gone");
                }
                const auto rowId      = row->get<uint32>("id");
                const auto rowQty     = row->get<uint32>("quantity");
                const auto signature  = row->get<std::string>("signature");
                const auto extraBytes = rawExtraOf(row);
                const auto extraValid = blobToExtra(extraBytes);
                if (!extraValid)
                {
                    throw Refusal("corrupt");
                }

                XITROVE_FAULT(3, "item row");
                if (rowQty == 1)
                {
                    mustAffect(db::preparedStmt("DELETE FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? AND quantity = 1", rowId, view.accid, store.mate),
                               1,
                               "item delete");
                }
                else
                {
                    mustAffect(db::preparedStmt("UPDATE warehouse_squad_item SET quantity = quantity - 1 WHERE id = ? AND accid = ? AND mate_id = ? AND quantity = ?",
                                                rowId,
                                                view.accid,
                                                store.mate,
                                                rowQty),
                               1,
                               "item update");
                }

                const auto sum = must(db::preparedStmt("SELECT CAST(COALESCE(SUM(quantity), 0) AS UNSIGNED) AS q FROM warehouse_squad_item WHERE accid = ? AND mate_id = ? AND itemid = ?",
                                                       view.accid,
                                                       store.mate,
                                                       static_cast<uint16>(*itemId)),
                                      "item sum");
                if (!sum->next())
                {
                    throw StatementFailed("no item sum");
                }
                left = sum->get<uint32>("q");

                XITROVE_FAULT(6, "revision");
                rev = bumpRevision(view.accid);

                result = fmt::format("row={}|slot=0|qty=1|left={}|rev={}", rowId, left, rev);

                XITROVE_FAULT(7, "witness");
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'use', ?, ?, ?, 0, ?, 1, ?, ?, 0, ?)",
                                            view.accid,
                                            PChar->id,
                                            reqid,
                                            params,
                                            result,
                                            rowId,
                                            static_cast<uint16>(*itemId),
                                            signature,
                                            *extraValid,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] use of item {} from bag {} of {} failed: {}", *itemId, store.mate, PChar->getName(), e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    forgetStock(store.mate); // also when the outcome is not known: the next question reads the database
    if (const auto code = settleStored(PChar, outcome, view.accid, reqid, params, "use"); !code.empty())
    {
        return refuse(code);
    }

    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = "use";
    out["replay"]  = false;
    return out;
}

// The server puts `qty` PLAIN pieces of an item into a mate's bag, as full stacks and a rest. Two callers, both in the
// squad scripts: a medicine, drink or food traded to the mate (the script removes the traded stack right after an ok),
// and - once, when bag mode is switched on - what the mate carried in the old counters. For the second, `varArg` names
// the character variable that holds that count: it must hold exactly `qty` and is deleted in the same transaction, so
// the count is turned into items exactly once ("sync" when it does not match; nothing changes then).
auto apiBagAdd(CLuaBaseEntity* player, sol::object mateArg, sol::object itemIdArg, sol::object qtyArg, sol::object whyArg, sol::object varArg) -> sol::table
{
    auto* PChar = toChar(player);

    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto mate   = toUInt(mateArg, 1, 0xFFFFFFFF);
    const auto itemId = toUInt(itemIdArg, 1, 0xFFFE);
    const auto qty    = toUInt(qtyArg, 1, 99999);
    const auto why    = toText(whyArg);
    const auto var    = toText(varArg); // nil = no character variable is involved
    if (!mate || !itemId || !qty || !why || !validReqId(*why) || (var && (var->empty() || var->size() > 60)))
    {
        return refuse("badreq");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    Store store;
    if (const auto code = bagStore(PChar, view, *mate, store); !code.empty())
    {
        return refuse(code);
    }

    const Extra noExtra{};
    const auto  PItem = hydrate(static_cast<uint16>(*itemId), 1, "", noExtra);
    if (PItem == nullptr)
    {
        return refuse("unknown");
    }
    if (const auto code = itemPolicy(PItem.get(), false); !code.empty())
    {
        return refuse(code);
    }
    const uint32 stack = std::max<uint32>(PItem->getStackSize(), 1);
    const uint32 rows  = (*qty + stack - 1) / stack;

    const auto reqid  = serverReqId("a");
    const auto scope  = scopeFor(PChar->id);
    const auto params = fmt::format("badd|actor={}|bag={}|item={}|qty={}|why={}", PChar->id, store.mate, *itemId, *qty, *why);

    uint32                    firstRow = 0;
    uint64                    rev      = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, scope, reqid, fenceIssue);

                XITROVE_FAULT(2, "capacity");
                const auto used = must(db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_squad_item WHERE accid = ? AND mate_id = ?", view.accid, store.mate), "capacity");
                if (!used->next() || used->get<uint32>("n") + rows > store.capacity)
                {
                    throw Refusal("full");
                }

                if (var)
                {
                    XITROVE_FAULT(3, "counter");
                    const auto gone = must(db::preparedStmt("DELETE FROM char_vars WHERE charid = ? AND varname = ? AND value = ?", PChar->id, *var, *qty), "counter");
                    if (gone->rowsAffected() != 1)
                    {
                        throw Refusal("sync"); // the count in the database is not the one that was asked to be turned into items
                    }
                }

                XITROVE_FAULT(4, "item row");
                uint32 rest = *qty;
                while (rest > 0)
                {
                    const uint32 part = std::min(rest, stack);
                    mustAffect(db::preparedStmt("INSERT INTO warehouse_squad_item (accid, owner_charid, mate_id, itemid, quantity, signature, extra, from_charid) "
                                                "VALUES (?, ?, ?, ?, ?, '', ?, ?)",
                                                view.accid,
                                                store.owner,
                                                store.mate,
                                                static_cast<uint16>(*itemId),
                                                part,
                                                noExtra,
                                                PChar->id),
                               1,
                               "item insert");
                    if (firstRow == 0)
                    {
                        const auto id = must(db::preparedStmt("SELECT LAST_INSERT_ID() AS id"), "item id");
                        if (!id->next())
                        {
                            throw StatementFailed("no item id");
                        }
                        firstRow = id->get<uint32>("id");
                    }
                    rest -= part;
                }

                XITROVE_FAULT(6, "revision");
                rev = bumpRevision(view.accid);

                result = fmt::format("row={}|slot=0|qty={}|left={}|rev={}|rows={}", firstRow, *qty, 0, rev, rows);

                XITROVE_FAULT(7, "witness");
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'badd', ?, ?, ?, 0, ?, ?, '', ?, 0, ?)",
                                            view.accid,
                                            PChar->id,
                                            reqid,
                                            params,
                                            result,
                                            firstRow,
                                            static_cast<uint16>(*itemId),
                                            *qty,
                                            noExtra,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] adding item {} x{} to bag {} of {} failed: {}", *itemId, *qty, store.mate, PChar->getName(), e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    forgetStock(store.mate);
    if (const auto code = settleStored(PChar, outcome, view.accid, reqid, params, "add"); !code.empty())
    {
        return refuse(code);
    }

    if (var)
    {
        PChar->updateCharVarCache(*var, 0); // the row is gone: memory follows
    }

    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = "badd";
    out["replay"]  = false;
    return out;
}

// How full a mate's bag is.
auto apiBagInfo(CLuaBaseEntity* player, sol::object mateArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto mate = toUInt(mateArg, 1, 0xFFFFFFFF);
    if (!mate)
    {
        return refuse("badreq");
    }
    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    Store store;
    if (const auto code = bagStore(PChar, view, *mate, store); !code.empty())
    {
        return refuse(code);
    }
    const auto used = db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_squad_item WHERE accid = ? AND mate_id = ?", view.accid, store.mate);
    if (!used || !used->next())
    {
        return refuse("busy");
    }
    sol::table out  = ::lua.create_table();
    out["ok"]       = true;
    out["code"]     = "ok";
    out["used"]     = used->get<uint32>("n");
    out["capacity"] = store.capacity;
    out["rev"]      = static_cast<double>(view.rev);
    out["locked"]   = view.lockState;
    return out;
}

// What a mate's bag holds, summed per item, in the order of each item's first stack: { { item = id, qty = n }, ... }.
// For the squad scripts, which ask every few seconds: answered from memory until that bag changes (at most a minute).
auto apiBagStock(CLuaBaseEntity* player, sol::object mateArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto mate = toUInt(mateArg, 1, 0xFFFFFFFF);
    if (!mate)
    {
        return refuse("badreq");
    }
    if (!bagsAvailable)
    {
        return refuse("nobags");
    }

    const auto now   = std::chrono::steady_clock::now();
    auto       found = stockCache.find(*mate);
    if (found == stockCache.end() || found->second.until < now)
    {
        // (the mate must be this character's: the join says so, and another character's mate answers as an empty bag)
        const auto rset = db::preparedStmt("SELECT w.itemid, CAST(SUM(w.quantity) AS UNSIGNED) AS q, MIN(w.id) AS first_row FROM warehouse_squad_item w "
                                           "JOIN squad_mate m ON m.id = w.mate_id AND m.charid = ? "
                                           "WHERE w.accid = ? AND w.mate_id = ? GROUP BY w.itemid ORDER BY first_row",
                                           PChar->id,
                                           PChar->accid,
                                           *mate);
        if (!rset)
        {
            return refuse("busy");
        }
        StockEntry entry;
        while (rset->next())
        {
            entry.items.emplace_back(rset->get<uint16>("itemid"), rset->get<uint32>("q"));
        }
        entry.until = now + std::chrono::seconds(60);
        found       = stockCache.insert_or_assign(*mate, std::move(entry)).first;
    }

    sol::table items = ::lua.create_table();
    int        n     = 0;
    for (const auto& [itemId, quantity] : found->second.items)
    {
        sol::table one = ::lua.create_table();
        one["item"]    = itemId;
        one["qty"]     = quantity;
        items[++n]     = one;
    }
    sol::table out = ::lua.create_table();
    out["ok"]      = true;
    out["code"]    = "ok";
    out["items"]   = items;
    return out;
}

// Stacks in the bag of a mate that no longer exists - deleted by a tool that does not know about bags (the launcher's
// Squads page, a restored or returning character whose squad was replaced), or the whole character was deleted - have
// no owner any more. They are never lost: this moves every such stack of the ACCOUNT into its trove, in one transaction
// (the trove's limit does not hold them back: they are the player's items), and writes one log row ("brescue").
// Asked whenever the character's bags are listed. Answers ok + stacks (0: there were none, nothing was written).
auto apiBagRescue(CLuaBaseEntity* player) -> sol::table
{
    auto* PChar = toChar(player);

    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    if (!bagsAvailable)
    {
        return refuse("nobags");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }

    const auto found = db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_squad_item w WHERE w.accid = ? "
                                        "AND NOT EXISTS (SELECT 1 FROM squad_mate m WHERE m.id = w.mate_id AND m.charid = w.owner_charid)",
                                        view.accid);
    if (!found || !found->next())
    {
        return refuse("busy");
    }
    if (found->get<uint32>("n") == 0)
    {
        sol::table out = ::lua.create_table();
        out["ok"]      = true;
        out["code"]    = "ok";
        out["stacks"]  = 0;
        return out;
    }
    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }

    const auto reqid  = serverReqId("r");
    const auto scope  = scopeFor(PChar->id);
    const auto params = fmt::format("brescue|actor={}", PChar->id);
    const Extra noExtra{};

    uint32                    stacks = 0;
    uint64                    rev    = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, scope, reqid, fenceIssue);

                // the rows, locked, and counted again under the lock
                XITROVE_FAULT(2, "rows lock");
                const auto rows = must(db::preparedStmt("SELECT w.id FROM warehouse_squad_item w WHERE w.accid = ? "
                                                        "AND NOT EXISTS (SELECT 1 FROM squad_mate m WHERE m.id = w.mate_id AND m.charid = w.owner_charid) FOR UPDATE",
                                                        view.accid),
                                       "rows lock");
                while (rows->next())
                {
                    ++stacks;
                }
                if (stacks == 0)
                {
                    throw Refusal("nothing");
                }

                XITROVE_FAULT(3, "item insert");
                mustAffect(db::preparedStmt("INSERT INTO warehouse_item (accid, owner, itemid, quantity, signature, extra, from_charid) "
                                            "SELECT w.accid, " XITROVE_OWNER_OF_W ", w.itemid, w.quantity, w.signature, w.extra, w.from_charid FROM warehouse_squad_item w WHERE w.accid = ? "
                                            "AND NOT EXISTS (SELECT 1 FROM squad_mate m WHERE m.id = w.mate_id AND m.charid = w.owner_charid) ORDER BY w.id",
                                            view.accid),
                           stacks,
                           "item insert");

                XITROVE_FAULT(4, "item delete");
                mustAffect(db::preparedStmt("DELETE w FROM warehouse_squad_item w WHERE w.accid = ? "
                                            "AND NOT EXISTS (SELECT 1 FROM squad_mate m WHERE m.id = w.mate_id AND m.charid = w.owner_charid)",
                                            view.accid),
                           stacks,
                           "item delete");

                XITROVE_FAULT(6, "revision");
                rev = bumpRevision(view.accid);

                result = fmt::format("row=0|slot=0|qty={}|left=0|rev={}|stacks={}", stacks, rev, stacks);

                XITROVE_FAULT(7, "witness");
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'brescue', ?, ?, 0, 0, 0, ?, '', ?, 0, ?)",
                                            view.accid,
                                            PChar->id,
                                            reqid,
                                            params,
                                            result,
                                            stacks,
                                            noExtra,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] moving the stacks of removed squad mates of {} to the trove failed: {}", PChar->getName(), e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    stockCache.clear();
    if (const auto code = settleStored(PChar, outcome, view.accid, reqid, params, "rescue"); !code.empty())
    {
        return refuse(code);
    }

    ShowInfoFmt("[XITrove] {} stack(s) of removed squad mates of account {} were moved to its trove", stacks, view.accid);
    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = "brescue";
    out["replay"]  = false;
    return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// Recruits' own bags (2026-12-11, recruit-bags-s1-plan-2026-12-11.md)
// ---------------------------------------------------------------------------------------------------------------------
//
// At world level 3 an enlisted squad mate (a recruit: a bot player's character made from the mate, squad_recruits.lua)
// carries its things in its own character's containers: consumables in its inventory, gear in its Mog Wardrobes 1-7.
// The game equips, eats and uses from those itself, so nothing is copied between two places. These requests move items
// between the player (its inventory, its trove, its squad bags) and such a character:
//   rput   the player's inventory -> the recruit          rtake  the recruit -> the player's inventory
//   rmove  the trove or a squad bag <-> the recruit       rfill / rempty  (the server) a mate's bag -> its recruit, back
// Only while the recruit is OFFLINE (no session row, in no zone): its items are then rows of char_inventory and nothing
// else, and the rules of every transfer here apply unchanged - the account lock first, conditional writes with the
// affected rows checked, the revision, the request log row last as the commit witness, replays by request id. While it
// is logged in its items live in memory: every change is refused ("out"); reading shows its rows as last saved.
// Whose recruit a character is lives in the recruits' state file (Lua): xitrove.lua passes only a recruit of this
// player. Here: it is a bot player's character, it is not this player, and it is offline.
// A recruit's stack is named location * 256 + slot (its inventory 0, Mog Wardrobes 8 and 10-15).
// Taking out a piece it wears takes it off too (its char_equip row goes with the item).

constexpr uint32 RecruitInventorySize = 80; // (owner, 2026-12-11, D4b) its inventory, from the first time its bag reaches it
constexpr uint32 RecruitMaxSlot       = 80;

struct RecruitBag
{
    uint8  location = 0;
    uint32 size     = 0;
};

struct RecruitView
{
    uint32                    charid = 0;
    std::string               name;
    bool                      out = false; // logged in
    std::array<RecruitBag, 8> bags{};      // its inventory, then Mog Wardrobes 1-7
};

// Is the character logged in (or on its way in or out)? nullopt: unreadable.
auto recruitOnline(uint32 charid) -> std::optional<bool>
{
    if (zoneutils::GetChar(charid) != nullptr)
    {
        return true;
    }
    const auto rset = db::preparedStmt("SELECT COUNT(*) AS n FROM accounts_sessions WHERE charid = ?", charid);
    if (!rset || !rset->next())
    {
        return std::nullopt;
    }
    return rset->get<uint32>("n") > 0;
}

// The recruit's character and its containers. "" = fine. forTransfer: it must be offline as well ("out").
auto loadRecruit(CCharEntity* PChar, const sol::object& botArg, RecruitView& r, bool forTransfer) -> std::string
{
    if (!recruitsAvailable)
    {
        return "norecruit";
    }
    const auto id = toUInt(botArg, 1, 0xFFFFFFFF);
    if (!id)
    {
        return "badreq";
    }
    if (*id == PChar->id)
    {
        return "norecruit";
    }

    const auto rset = db::preparedStmt("SELECT c.accid, c.charname, cs.inventory, cs.wardrobe, cs.wardrobe2, cs.wardrobe3, cs.wardrobe4, cs.wardrobe5, "
                                       "cs.wardrobe6, cs.wardrobe7 FROM chars c JOIN char_storage cs ON cs.charid = c.charid WHERE c.charid = ?",
                                       *id);
    if (!rset)
    {
        return "busy";
    }
    if (!rset->next() || rset->get<uint32>("accid") < BotAccountBase)
    {
        return "norecruit"; // no such character, or not a bot player's: the same answer
    }

    static constexpr std::array<uint8, 7>  wardrobes = { 8, 10, 11, 12, 13, 14, 15 };
    static const std::array<std::string, 7> columns  = { "wardrobe", "wardrobe2", "wardrobe3", "wardrobe4", "wardrobe5", "wardrobe6", "wardrobe7" };
    r.charid  = *id;
    r.name    = rset->get<std::string>("charname");
    r.bags[0] = { 0, std::min(rset->get<uint32>("inventory"), RecruitMaxSlot) };
    for (std::size_t i = 0; i < wardrobes.size(); ++i)
    {
        r.bags[i + 1] = { wardrobes[i], std::min(rset->get<uint32>(columns[i]), RecruitMaxSlot) };
    }

    const auto online = recruitOnline(*id);
    if (!online)
    {
        return "busy";
    }
    r.out = *online;
    if (forTransfer && r.out)
    {
        return "out";
    }
    return "";
}

// Inside a transfer: the character must still be offline (the map server runs Lua and this module on one thread, so a
// log in cannot start in between; this is the last look before the rows are changed).
void recruitStillOffline(const RecruitView& r)
{
    const auto online = recruitOnline(r.charid);
    if (!online)
    {
        throw StatementFailed("recruit session read failed");
    }
    if (*online)
    {
        throw Refusal("out");
    }
}

// (2026-12-21, owner: "the squad bag should be the mate's own inventory") A CALLED recruit. While it is logged in its
// items live in memory, as the player's own do, and a transfer goes the way a deposit or a withdrawal goes for the
// player: the rows change in the transaction, and once it is known committed memory follows. Its own state must allow
// it (as transferBlock for the player): never while it fights ("rcombat") or is busy ("rbusy": casting, using an item,
// trading, dead, in an event...). A piece it wears is taken off before it leaves. Nothing reaches it by packet: a bot
// player has no client; its own code reads its containers.
// -> the recruit's character in memory, or nullptr while it is not logged in (or on its way in or out)
auto liveRecruit(const RecruitView& r) -> CCharEntity*
{
    if (!r.out)
    {
        return nullptr;
    }
    return zoneutils::GetChar(r.charid);
}

// "" = a called recruit may have its things changed now
auto liveBlock(CCharEntity* PBot) -> std::string
{
    const auto code = transferBlock(PBot);
    if (code.empty())
    {
        return "";
    }
    return code == "combat" ? "rcombat" : "rbusy";
}

// The recruit, offline or called, at the start of a transfer: "" = go on; PBot is set when it is called.
auto recruitReady(const RecruitView& r, CCharEntity*& PBot) -> std::string
{
    PBot = nullptr;
    if (!r.out)
    {
        return "";
    }
    PBot = liveRecruit(r);
    if (PBot == nullptr)
    {
        return "out"; // a session row but no character in a zone: on its way in or out
    }
    return liveBlock(PBot);
}

// Inside a transfer: still the same as at its start (offline, or the same character in memory).
void recruitStillSame(const RecruitView& r, CCharEntity* PBot)
{
    if (PBot == nullptr)
    {
        recruitStillOffline(r);
        return;
    }
    if (zoneutils::GetChar(r.charid) != PBot)
    {
        throw Refusal("out");
    }
}

// The equipment slot a called recruit wears this very item in, or -1.
auto liveWornSlot(CCharEntity* PBot, const CItem* PItem) -> int
{
    for (uint8 s = 0; s < 16; ++s)
    {
        if (PBot->getEquip(static_cast<SLOTTYPE>(s)) == PItem)
        {
            return s;
        }
    }
    return -1;
}

// A row id's container and slot; false when it does not name one of the recruit's eight containers.
auto recruitSlotOf(uint32 rowId, uint8& location, uint8& slot) -> bool
{
    if (rowId > 0xFFFF)
    {
        return false;
    }
    location = static_cast<uint8>(rowId >> 8);
    slot     = static_cast<uint8>(rowId & 0xFF);
    const bool known = location == 0 || location == 8 || (location >= 10 && location <= 15);
    return known && slot >= 1 && slot <= RecruitMaxSlot;
}

auto recruitRowId(uint32 location, uint32 slot) -> uint32
{
    return location * 256 + slot;
}

// A character's extra bytes: NULL reads as 24 zero bytes (as LoadInventory treats it), else exactly 24 bytes.
auto charExtraOf(const std::string& raw) -> std::optional<Extra>
{
    if (raw.empty())
    {
        return Extra{};
    }
    return blobToExtra(raw);
}

// Inside the transaction: the first free slot of one of its containers (its rows locked); 0 = full. A called recruit's
// slot must be free in memory as well (and within its container there).
auto recruitFreeSlot(uint32 charid, const RecruitBag& bag, CCharEntity* PBot = nullptr) -> uint8
{
    if (bag.size == 0)
    {
        return 0;
    }
    const auto rset = must(db::preparedStmt("SELECT slot FROM char_inventory WHERE charid = ? AND location = ? FOR UPDATE", charid, bag.location), "recruit slots");
    std::array<bool, 256> used{};
    while (rset->next())
    {
        used[rset->get<uint32>("slot") & 0xFF] = true;
    }
    CItemContainer* PLive = PBot != nullptr ? PBot->getStorage(static_cast<xi::Container>(bag.location)) : nullptr;
    if (PBot != nullptr && PLive == nullptr)
    {
        return 0;
    }
    for (uint32 s = 1; s <= bag.size; ++s)
    {
        if (used[s])
        {
            continue;
        }
        if (PLive != nullptr && (s > PLive->GetSize() || PLive->GetItem(static_cast<uint8>(s)) != nullptr))
        {
            continue;
        }
        return static_cast<uint8>(s);
    }
    return 0;
}

// Where an item goes in a recruit: a piece of gear that does not stack into the first wardrobe with room, else (and
// everything else: food, medicines, ammunition, tools) into its inventory. Slot 0 = no room.
auto recruitPlace(const RecruitView& r, const CItem* PItem, CCharEntity* PBot = nullptr) -> std::pair<uint8, uint8>
{
    const bool gear = (PItem->isType(ITEM_EQUIPMENT) || PItem->isType(ITEM_WEAPON)) && PItem->getStackSize() <= 1;
    if (gear)
    {
        for (std::size_t i = 1; i < r.bags.size(); ++i)
        {
            if (const auto slot = recruitFreeSlot(r.charid, r.bags[i], PBot); slot != 0)
            {
                return { r.bags[i].location, slot };
            }
        }
    }
    return { r.bags[0].location, recruitFreeSlot(r.charid, r.bags[0], PBot) };
}

// Inside the transaction: a Rare item the recruit holds already (any of its containers) cannot be given again.
auto recruitHas(uint32 charid, uint16 itemId, CCharEntity* PBot = nullptr) -> bool
{
    if (PBot != nullptr && charutils::HasItem(PBot, itemId))
    {
        return true;
    }
    const auto rset = must(db::preparedStmt("SELECT COUNT(*) AS n FROM char_inventory WHERE charid = ? AND itemId = ?", charid, itemId), "recruit has");
    return rset->next() && rset->get<uint32>("n") > 0;
}

// After a known commit: a called recruit's container takes the item into the slot the transaction gave it.
auto liveInsert(CCharEntity* PBot, uint8 location, uint8 slot, std::unique_ptr<CItem> PItem) -> bool
{
    auto* PCont = PBot->getStorage(static_cast<xi::Container>(location));
    if (PCont == nullptr || PItem == nullptr || PCont->GetItem(slot) != nullptr)
    {
        return false;
    }
    return PCont->InsertItem(std::move(PItem), slot) == slot;
}

// After a known commit: `qty` of the stack in a called recruit's slot leave it (all of it: the item itself).
auto liveRemove(CCharEntity* PBot, uint8 location, uint8 slot, const CItem* PItem, uint32 had, uint32 qty) -> bool
{
    auto* PCont = PBot->getStorage(static_cast<xi::Container>(location));
    if (PCont == nullptr || PCont->GetItem(slot) != PItem || PItem->getQuantity() != had)
    {
        return false;
    }
    if (qty < had)
    {
        PCont->GetItem(slot)->setQuantity(had - qty);
        return true;
    }
    return PCont->RemoveItem(slot) != nullptr;
}

// Before the claim: a piece the called recruit wears comes off (its equipment, look and stats as the game takes it off).
void liveTakeOff(CCharEntity* PBot, const CItem* PItem)
{
    const auto worn = liveWornSlot(PBot, PItem);
    if (worn >= 0)
    {
        charutils::UnequipItem(PBot, static_cast<uint8>(worn));
        charutils::SaveCharEquip(PBot);
    }
}

// Inside the transaction: one stack into a free slot of the recruit (a stale equipment row for that slot goes first).
void recruitInsert(uint32 charid, uint8 location, uint8 slot, uint16 itemId, uint32 qty, const std::string& signature, const Extra& extra)
{
    must(db::preparedStmt("DELETE FROM char_equip WHERE charid = ? AND containerid = ? AND slotid = ?", charid, location, slot), "recruit equip clear");
    const auto inserted = db::preparedStmt("INSERT INTO char_inventory (charid, location, slot, itemId, quantity, signature, extra) VALUES (?, ?, ?, ?, ?, ?, ?)",
                                           charid,
                                           location,
                                           slot,
                                           itemId,
                                           qty,
                                           signature,
                                           extra);
    if (!inserted || inserted->rowsAffected() != 1)
    {
        throw Refusal("sync");
    }
}

// Inside the transaction: `qty` of the stack in a recruit's slot leave it (all of it: the row and its equipment row).
void recruitRemove(uint32 charid, uint8 location, uint8 slot, uint16 itemId, uint32 had, uint32 qty)
{
    if (qty == had)
    {
        mustAffect(db::preparedStmt("DELETE FROM char_inventory WHERE charid = ? AND location = ? AND slot = ? AND itemId = ? AND quantity = ? AND bazaar = 0",
                                    charid,
                                    location,
                                    slot,
                                    itemId,
                                    had),
                   1,
                   "recruit delete");
        must(db::preparedStmt("DELETE FROM char_equip WHERE charid = ? AND containerid = ? AND slotid = ?", charid, location, slot), "recruit equip");
    }
    else
    {
        mustAffect(db::preparedStmt("UPDATE char_inventory SET quantity = ? WHERE charid = ? AND location = ? AND slot = ? AND itemId = ? AND quantity = ? AND bazaar = 0",
                                    had - qty,
                                    charid,
                                    location,
                                    slot,
                                    itemId,
                                    had),
                   1,
                   "recruit update");
    }
}

// The rows of the recruit that hold items (gil and empty slots aside), in its containers' order.
#define XITROVE_RECRUIT_ROWS                                                                                               \
    "ci.charid = ? AND ci.location IN (0, 8, 10, 11, 12, 13, 14, 15) AND ci.slot >= 1 AND ci.slot <= 80 AND ci.itemId <> 65535"

auto apiRecruitInfo(CLuaBaseEntity* player, sol::object botArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    RecruitView r;
    if (const auto code = loadRecruit(PChar, botArg, r, false); !code.empty())
    {
        return refuse(code);
    }

    const auto rset = db::preparedStmt("SELECT ci.location AS location, COUNT(*) AS n FROM char_inventory ci WHERE " XITROVE_RECRUIT_ROWS " GROUP BY ci.location", r.charid);
    if (!rset)
    {
        return refuse("busy");
    }
    uint32 used = 0;
    uint32 inv  = 0;
    while (rset->next())
    {
        const auto n = rset->get<uint32>("n");
        used += n;
        if (rset->get<uint32>("location") == 0)
        {
            inv = n;
        }
    }
    uint32 capacity = 0;
    for (const auto& bag : r.bags)
    {
        capacity += bag.size;
    }

    // (2026-12-21) a called recruit's bags may change too, unless its own state stops it (rcombat, rbusy)
    CCharEntity* PBot      = nullptr;
    const auto   botBlock  = recruitReady(r, PBot);
    const auto   block     = !view.lockState.empty() ? view.lockState : (!botBlock.empty() ? botBlock : transferBlock(PChar));

    sol::table out     = ::lua.create_table();
    out["ok"]          = true;
    out["code"]        = "ok";
    out["used"]        = used;
    out["capacity"]    = capacity;
    out["invUsed"]     = inv;
    out["invSize"]     = r.bags[0].size;
    out["rev"]         = static_cast<double>(view.rev);
    out["out"]         = r.out;
    out["canTransfer"] = block.empty();
    out["block"]       = block;
    out["name"]        = r.name;
    return out;
}

auto apiRecruitPage(CLuaBaseEntity* player, sol::object botArg, sol::object afterIdArg, sol::object countArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto afterId = toUInt(afterIdArg, 0, 0xFFFFFFFF);
    const auto count   = toUInt(countArg, 1, MaxPageRows);
    if (!afterId || !count)
    {
        return refuse("badreq");
    }
    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    RecruitView r;
    if (const auto code = loadRecruit(PChar, botArg, r, false); !code.empty())
    {
        return refuse(code);
    }

    const auto rset = db::preparedStmt("SELECT ci.location AS location, ci.slot AS slot, ci.itemId AS itemId, ci.quantity AS quantity, ci.signature AS signature, ci.extra AS extra, "
                                       "EXISTS (SELECT 1 FROM char_equip ce WHERE ce.charid = ci.charid AND ce.containerid = ci.location AND ce.slotid = ci.slot) AS worn "
                                       "FROM char_inventory ci WHERE " XITROVE_RECRUIT_ROWS " AND ci.location * 256 + ci.slot > ? ORDER BY ci.location, ci.slot LIMIT ?",
                                       r.charid,
                                       *afterId,
                                       *count + 1);
    if (!rset)
    {
        return refuse("busy");
    }

    sol::table rows = ::lua.create_table();
    uint32     n    = 0;
    bool       more = false;
    while (rset->next())
    {
        if (n == *count)
        {
            more = true;
            break;
        }
        const auto itemId = rset->get<uint16>("itemId");
        const auto extra  = charExtraOf(rawExtraOf(rset));
        bool       hasExtra = false;
        if (extra)
        {
            for (const auto byte : *extra)
            {
                hasExtra = hasExtra || byte != 0;
            }
        }
        sol::table row = ::lua.create_table();
        row["id"]      = recruitRowId(rset->get<uint32>("location"), rset->get<uint32>("slot"));
        row["itemId"]  = itemId;
        row["qty"]     = rset->get<uint32>("quantity");
        row["unknown"] = xi::items::lookup(itemId) == nullptr;
        row["signed"]  = !rset->get<std::string>("signature").empty();
        row["extra"]   = hasExtra;
        row["corrupt"] = !extra.has_value();
        row["worn"]    = rset->get<uint32>("worn") != 0;
        rows[++n]      = row;
    }

    sol::table out = ::lua.create_table();
    out["ok"]      = true;
    out["code"]    = "ok";
    out["rows"]    = rows;
    out["count"]   = n;
    out["more"]    = more;
    out["rev"]     = static_cast<double>(view.rev);
    return out;
}

auto apiRecruitItem(CLuaBaseEntity* player, sol::object botArg, sol::object rowIdArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto rowId = toUInt(rowIdArg, 1, 0xFFFFFFFF);
    uint8      location = 0;
    uint8      slot     = 0;
    if (!rowId || !recruitSlotOf(*rowId, location, slot))
    {
        return refuse("badreq");
    }
    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    RecruitView r;
    if (const auto code = loadRecruit(PChar, botArg, r, false); !code.empty())
    {
        return refuse(code);
    }

    const auto rset = db::preparedStmt("SELECT itemId, quantity, bazaar, signature, extra FROM char_inventory WHERE charid = ? AND location = ? AND slot = ? AND itemId <> 65535",
                                       r.charid,
                                       location,
                                       slot);
    if (!rset)
    {
        return refuse("busy");
    }
    if (!rset->next())
    {
        return refuse("gone");
    }

    const auto itemId    = rset->get<uint16>("itemId");
    const auto quantity  = rset->get<uint32>("quantity");
    const auto signature = rset->get<std::string>("signature");
    const auto rawExtra  = rawExtraOf(rset);
    const auto extra     = charExtraOf(rawExtra);

    sol::table out   = ::lua.create_table();
    out["ok"]        = true;
    out["code"]      = "ok";
    out["id"]        = *rowId;
    out["itemId"]    = itemId;
    out["qty"]       = quantity;
    out["signature"] = signature;
    out["extra"]     = extra ? toHex(extra->data(), extra->size()) : toHex(reinterpret_cast<const uint8*>(rawExtra.data()), rawExtra.size());
    out["fromChar"]  = r.charid;
    out["rev"]       = static_cast<double>(view.rev);
    out["corrupt"]   = !extra.has_value();
    if (!extra)
    {
        out["unknown"] = false;
        out["policy"]  = "corrupt";
        return out;
    }
    out["fp"] = fingerprint(itemId, quantity, signature, extra->data());
    if (auto PItem = hydrate(itemId, std::max<uint32>(quantity, 1), signature, *extra))
    {
        out["unknown"]   = false;
        out["stackSize"] = PItem->getStackSize();
        out["policy"]    = rset->get<uint32>("bazaar") != 0 ? std::string("busy") : itemPolicy(PItem.get(), false);
        out["rare"]      = PItem->hasFlag(xi::ItemFlag::Rare);
        out["ex"]        = PItem->hasFlag(xi::ItemFlag::Exclusive);
    }
    else
    {
        out["unknown"] = true;
        out["policy"]  = "unknown";
    }
    return out;
}

// What a recruit carries, item by item (the Gear view's choices at level 3; read as last saved while it is out).
auto apiRecruitStock(CLuaBaseEntity* player, sol::object botArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    RecruitView r;
    if (const auto code = loadRecruit(PChar, botArg, r, false); !code.empty())
    {
        return refuse(code);
    }
    const auto rset = db::preparedStmt("SELECT ci.itemId AS itemId, CAST(SUM(ci.quantity) AS UNSIGNED) AS q, MIN(ci.location * 256 + ci.slot) AS first "
                                       "FROM char_inventory ci WHERE " XITROVE_RECRUIT_ROWS " GROUP BY ci.itemId ORDER BY first",
                                       r.charid);
    if (!rset)
    {
        return refuse("busy");
    }
    sol::table items = ::lua.create_table();
    int        n     = 0;
    while (rset->next())
    {
        sol::table one = ::lua.create_table();
        one["item"]    = rset->get<uint16>("itemId");
        one["qty"]     = rset->get<uint32>("q");
        items[++n]     = one;
    }
    sol::table out = ::lua.create_table();
    out["ok"]      = true;
    out["code"]    = "ok";
    out["items"]   = items;
    out["out"]     = r.out;
    return out;
}

// The player's inventory -> the recruit. As a deposit (apiPut) in every step; the stack goes into one of its slots.
// sourceArg: where the stack comes from, as in apiPut (nil = the inventory, else the Mog Satchel, Sack or Case).
auto apiRecruitPut(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg, sol::object botArg, sol::object slotArg, sol::object itemIdArg, sol::object qtyArg,
                   sol::object fpArg, sol::object sourceArg = sol::lua_nil) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }

    xi::Container source{};
    if (const auto code = depositSource(PChar, sourceArg, source); !code.empty())
    {
        return refuse(code);
    }
    const auto from       = static_cast<uint8>(source);
    auto*      PInventory = PChar->getStorage(source);
    const auto scope      = toText(scopeArg);
    const auto reqid      = toText(reqidArg);
    const auto slot       = toUInt(slotArg, 1, PInventory->GetSize());
    const auto itemId     = toUInt(itemIdArg, 1, 0xFFFE);
    const auto qty        = toUInt(qtyArg, 1, 0xFFFFFFFF);
    const auto fp         = toText(fpArg);
    if (!reqid || !validReqId(*reqid) || !slot || !itemId || !qty || !fp || !validFingerprint(*fp))
    {
        return refuse("badreq");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    RecruitView r;
    if (const auto code = loadRecruit(PChar, botArg, r, false); !code.empty())
    {
        return refuse(code);
    }

    const auto params = fmt::format("rput|actor={}|bot={}|slot={}|item={}|qty={}|fp={}", PChar->id, r.charid, *slot, *itemId, *qty, *fp) +
                        (from != 0 ? fmt::format("|from={}", from) : std::string());
    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }
    const auto earlier = findRequest(view.accid, *reqid);
    if (!earlier)
    {
        return refuse("busy");
    }
    if (earlier->found)
    {
        return answerEarlier(*earlier, params);
    }
    CCharEntity* PBot = nullptr;
    if (const auto code = recruitReady(r, PBot); !code.empty())
    {
        return refuse(code);
    }

    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    if (const auto code = transferBlock(PChar); !code.empty())
    {
        return refuse(code);
    }

    CItem* PItem = PInventory->GetItem(static_cast<uint8>(*slot));
    if (PItem == nullptr || PItem->getID() != *itemId)
    {
        return refuse("stale");
    }
    const uint32 before    = PItem->getQuantity();
    const auto   signature = PItem->getSignature();
    if (fingerprint(PItem->getID(), before, signature, PItem->m_extra) != *fp)
    {
        return refuse("stale");
    }
    if (*qty > before)
    {
        return refuse("qty");
    }
    const bool partial = *qty < before;
    if (const auto code = itemPolicy(PItem, partial); !code.empty())
    {
        return refuse(code);
    }
    if (PItem->isBusy() || itemInUse(PChar, PItem))
    {
        return refuse("busy");
    }

    auto claim = ItemClaimTransaction::start(PChar);
    if (!claim || claim->claimSlot(source, static_cast<uint8>(*slot)) != PItem)
    {
        if (claim)
        {
            claim->rollback();
        }
        return refuse("busy");
    }

    Extra extra{};
    std::memcpy(extra.data(), PItem->m_extra, ExtraSize);
    const uint32 remaining = before - *qty;
    const bool   rare      = PItem->hasFlag(xi::ItemFlag::Rare);

    // (2026-12-21) a called recruit: the item it gets in memory, built as a login builds it from the row written below
    std::unique_ptr<CItem> liveItem;
    if (PBot != nullptr)
    {
        liveItem = hydrate(static_cast<uint16>(*itemId), *qty, signature, extra);
        if (liveItem == nullptr)
        {
            claim->rollback();
            return refuse("unknown");
        }
    }

    uint32                    gen = 0;
    uint64                    rev = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;
    bool                      witnessSent = false;
    uint8                     location    = 0;
    uint8                     target      = 0;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, *scope, *reqid, fenceIssue);
                recruitStillSame(r, PBot);

                XITROVE_FAULT(2, "capacity");
                if (rare && recruitHas(r.charid, static_cast<uint16>(*itemId), PBot))
                {
                    throw Refusal("rare");
                }
                std::tie(location, target) = recruitPlace(r, PItem, PBot);
                if (target == 0)
                {
                    throw Refusal("full");
                }

                XITROVE_FAULT(3, "inventory");
                if (!partial)
                {
                    mustAffect(db::preparedStmt("DELETE FROM char_inventory WHERE charid = ? AND location = ? AND slot = ? AND itemId = ? AND quantity = ?",
                                                PChar->id,
                                                from,
                                                *slot,
                                                *itemId,
                                                before),
                               1,
                               "inventory delete");
                }
                else
                {
                    mustAffect(db::preparedStmt("UPDATE char_inventory SET quantity = ?, extra = ?, signature = ? "
                                                "WHERE charid = ? AND location = ? AND slot = ? AND itemId = ? AND quantity = ?",
                                                remaining,
                                                PItem->m_extra,
                                                signature,
                                                PChar->id,
                                                from,
                                                *slot,
                                                *itemId,
                                                before),
                               1,
                               "inventory update");
                }

                XITROVE_FAULT(4, "item row");
                recruitInsert(r.charid, location, target, static_cast<uint16>(*itemId), *qty, signature, extra);
                const auto rowId = recruitRowId(location, target);

                XITROVE_FAULT(5, "generation");
                gen = bumpGeneration(view.accid, PChar->id);

                XITROVE_FAULT(6, "revision");
                rev = bumpRevision(view.accid);

                result = fmt::format("row={}|slot={}|qty={}|left={}|rev={}", rowId, *slot, *qty, remaining, rev);

                XITROVE_FAULT(7, "witness");
                witnessSent = true;
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'rput', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                                            view.accid,
                                            PChar->id,
                                            *reqid,
                                            params,
                                            result,
                                            rowId,
                                            static_cast<uint8>(*slot),
                                            static_cast<uint16>(*itemId),
                                            *qty,
                                            signature,
                                            extra,
                                            gen,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        claim->rollback();
        ensureNoOpenTransaction(PChar);
        const auto logged = findRequest(view.accid, *reqid);
        if (logged && logged->found)
        {
            return answerEarlier(*logged, params);
        }
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        claim->rollback();
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] recruit deposit {} by {} failed{}: {}", *reqid, PChar->getName(), witnessSent ? " at the witness" : "", e.what());
        claim->rollback();
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (outcome == TxOutcome::Unsafe)
    {
        claim->rollback();
        failClosed(PChar, fmt::format("recruit deposit {}: the connection's transaction state is unknown after a failed START TRANSACTION", *reqid));
        return refuse("halted");
    }
    if (outcome == TxOutcome::NotCommitted)
    {
        claim->rollback();
        return refuse("db");
    }
    if (outcome == TxOutcome::Unknown)
    {
        const auto committed = resolveOutcome(PChar, view.accid, *reqid, params);
        if (!committed)
        {
            claim->rollback();
            return refuse("halted");
        }
        if (!*committed)
        {
            claim->rollback();
            return refuse("db");
        }
    }

#ifdef XITROVE_TEST_HOOKS
    if (faultIs("memory-fail"))
    {
        claim->rollback();
        failClosed(PChar, fmt::format("recruit deposit {} committed but memory could not follow (injected)", *reqid));
        return refuse("halted");
    }
#endif
    if (PInventory->GetItem(static_cast<uint8>(*slot)) != PItem)
    {
        claim->rollback();
        failClosed(PChar, fmt::format("recruit deposit {} committed but slot {} no longer holds the claimed stack", *reqid, *slot));
        return refuse("halted");
    }
    if (!claim->commit())
    {
        failClosed(PChar, fmt::format("recruit deposit {} committed but its item claim could not be released", *reqid));
        return refuse("halted");
    }

    if (partial)
    {
        PItem->setQuantity(remaining);
        PChar->pushPacket<GP_SERV_COMMAND_ITEM_NUM>(source, static_cast<uint8>(*slot), remaining);
    }
    else
    {
        auto removed = PInventory->RemoveItem(static_cast<uint8>(*slot));
        PChar->pushPacket<GP_SERV_COMMAND_ITEM_ATTR>(nullptr, source, static_cast<uint8>(*slot));
        PChar->pushPacket<GP_SERV_COMMAND_ITEM_SAME>(PChar);
    }
    PChar->updateCharVarCache(GenVar, static_cast<int32>(gen));

    if (PBot != nullptr && !liveInsert(PBot, location, target, std::move(liveItem)))
    {
        failClosed(PChar, fmt::format("recruit deposit {} committed but {}'s slot {}/{} could not take the item", *reqid, r.name, location, target));
        return refuse("halted");
    }

#ifdef XITROVE_TEST_HOOKS
    ++testHooks.memoryApplies;
#endif

    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = "rput";
    out["replay"]  = false;
    return out;
}

// The recruit -> the player's inventory. As a withdrawal (apiTake) in every step; the stack comes out of its slot.
auto apiRecruitTake(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg, sol::object botArg, sol::object rowIdArg, sol::object itemIdArg,
                    sol::object qtyArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }

    const auto scope    = toText(scopeArg);
    const auto reqid    = toText(reqidArg);
    const auto rowId    = toUInt(rowIdArg, 1, 0xFFFFFFFF);
    const auto itemId   = toUInt(itemIdArg, 1, 0xFFFE);
    const auto qty      = toUInt(qtyArg, 1, 0xFFFFFFFF);
    uint8      location = 0;
    uint8      from     = 0;
    if (!reqid || !validReqId(*reqid) || !rowId || !itemId || !qty || !recruitSlotOf(*rowId, location, from))
    {
        return refuse("badreq");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    RecruitView r;
    if (const auto code = loadRecruit(PChar, botArg, r, false); !code.empty())
    {
        return refuse(code);
    }

    const auto params = fmt::format("rtake|actor={}|bot={}|row={}|item={}|qty={}", PChar->id, r.charid, *rowId, *itemId, *qty);
    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }
    const auto earlier = findRequest(view.accid, *reqid);
    if (!earlier)
    {
        return refuse("busy");
    }
    if (earlier->found)
    {
        return answerEarlier(*earlier, params);
    }
    CCharEntity* PBot = nullptr;
    if (const auto code = recruitReady(r, PBot); !code.empty())
    {
        return refuse(code);
    }
    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    if (const auto code = transferBlock(PChar); !code.empty())
    {
        return refuse(code);
    }

    const auto stored = db::preparedStmt("SELECT itemId, quantity, bazaar, signature, extra FROM char_inventory WHERE charid = ? AND location = ? AND slot = ?", r.charid, location, from);
    if (!stored)
    {
        return refuse("busy");
    }
    if (!stored->next())
    {
        return refuse("gone");
    }
    const auto storedItem   = stored->get<uint16>("itemId");
    const auto storedQty    = stored->get<uint32>("quantity");
    const auto rowSignature = stored->get<std::string>("signature");
    const auto extraBytes   = rawExtraOf(stored);
    const auto extraValid   = charExtraOf(extraBytes);
    if (storedItem != *itemId)
    {
        return refuse("stale");
    }
    if (stored->get<uint32>("bazaar") != 0)
    {
        return refuse("busy");
    }
    if (!extraValid)
    {
        return refuse("corrupt");
    }
    std::string signature = rowSignature;
    Extra       extra     = *extraValid;
    if (*qty > storedQty)
    {
        return refuse("qty");
    }

    // (2026-12-21) a called recruit: the very stack in memory, which may be newer than its row (its extra bytes)
    CItem* PLive = nullptr;
    if (PBot != nullptr)
    {
        auto* PCont = PBot->getStorage(static_cast<xi::Container>(location));
        PLive       = PCont != nullptr ? PCont->GetItem(from) : nullptr;
        if (PLive == nullptr || PLive->getID() != storedItem || PLive->getQuantity() != storedQty)
        {
            return refuse("stale");
        }
        // (a piece it wears is marked busy: it comes off below, and must be free then)
        if ((PLive->isBusy() && liveWornSlot(PBot, PLive) < 0) || itemInUse(PBot, PLive) || PLive->getCharPrice() != 0)
        {
            return refuse("rbusy");
        }
        signature = PLive->getSignature();
        std::memcpy(extra.data(), PLive->m_extra, ExtraSize);
    }
    auto PItem = hydrate(storedItem, *qty, signature, extra);
    if (PItem == nullptr)
    {
        return refuse("unknown");
    }
    const bool partial = *qty < storedQty;
    if (const auto code = itemPolicy(PItem.get(), partial); !code.empty())
    {
        return refuse(code);
    }
    if (*qty > PItem->getStackSize())
    {
        return refuse("stack");
    }
    if (PItem->hasFlag(xi::ItemFlag::Rare) && charutils::HasItem(PChar, storedItem))
    {
        return refuse("rare");
    }

    auto* PInventory = PChar->getStorage(xi::Container::Inventory);
    uint8 target     = 0;
    for (uint8 i = 1; i <= PInventory->GetSize(); ++i)
    {
        if (PInventory->GetItem(i) == nullptr)
        {
            target = i;
            break;
        }
    }
    if (target == 0)
    {
        return refuse("invfull");
    }

    // (a called recruit takes off what it wears of it before anything else: as the game takes off a piece)
    if (PBot != nullptr)
    {
        liveTakeOff(PBot, PLive);
        if (PLive->isBusy())
        {
            return refuse("rbusy");
        }
    }

    uint32                    gen = 0;
    uint64                    rev = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;
    bool                      witnessSent = false;
    const uint32              left        = storedQty - *qty;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, *scope, *reqid, fenceIssue);
                recruitStillSame(r, PBot);

                XITROVE_FAULT(2, "item row lock");
                const auto row = must(db::preparedStmt("SELECT itemId, quantity, bazaar, signature, extra FROM char_inventory WHERE charid = ? AND location = ? AND slot = ? FOR UPDATE",
                                                       r.charid,
                                                       location,
                                                       from),
                                      "item row lock");
                if (!row->next())
                {
                    throw Refusal("gone");
                }
                if (row->get<uint16>("itemId") != storedItem || row->get<uint32>("quantity") != storedQty || row->get<std::string>("signature") != rowSignature ||
                    rawExtraOf(row) != extraBytes || row->get<uint32>("bazaar") != 0)
                {
                    throw Refusal("stale");
                }

                XITROVE_FAULT(3, "item row");
                recruitRemove(r.charid, location, from, storedItem, storedQty, *qty);

                XITROVE_FAULT(4, "inventory");
                const auto inserted = db::preparedStmt("INSERT INTO char_inventory (charid, location, slot, itemId, quantity, signature, extra) VALUES (?, 0, ?, ?, ?, ?, ?)",
                                                       PChar->id,
                                                       target,
                                                       storedItem,
                                                       *qty,
                                                       signature,
                                                       extra);
                if (!inserted || inserted->rowsAffected() != 1)
                {
                    throw Refusal("sync");
                }

                XITROVE_FAULT(5, "generation");
                gen = bumpGeneration(view.accid, PChar->id);

                XITROVE_FAULT(6, "revision");
                rev = bumpRevision(view.accid);

                result = fmt::format("row={}|slot={}|qty={}|left={}|rev={}", *rowId, target, *qty, left, rev);

                XITROVE_FAULT(7, "witness");
                witnessSent = true;
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'rtake', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                                            view.accid,
                                            PChar->id,
                                            *reqid,
                                            params,
                                            result,
                                            *rowId,
                                            target,
                                            storedItem,
                                            *qty,
                                            signature,
                                            extra,
                                            gen,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        const auto logged = findRequest(view.accid, *reqid);
        if (logged && logged->found)
        {
            return answerEarlier(*logged, params);
        }
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] recruit withdrawal {} by {} failed{}: {}", *reqid, PChar->getName(), witnessSent ? " at the witness" : "", e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (outcome == TxOutcome::Unsafe)
    {
        failClosed(PChar, fmt::format("recruit withdrawal {}: the connection's transaction state is unknown after a failed START TRANSACTION", *reqid));
        return refuse("halted");
    }
    if (outcome == TxOutcome::NotCommitted)
    {
        return refuse("db");
    }
    if (outcome == TxOutcome::Unknown)
    {
        const auto committed = resolveOutcome(PChar, view.accid, *reqid, params);
        if (!committed)
        {
            return refuse("halted");
        }
        if (!*committed)
        {
            return refuse("db");
        }
    }

#ifdef XITROVE_TEST_HOOKS
    if (faultIs("memory-fail"))
    {
        failClosed(PChar, fmt::format("recruit withdrawal {} committed but memory could not follow (injected)", *reqid));
        return refuse("halted");
    }
#endif
    if (PBot != nullptr && !liveRemove(PBot, location, from, PLive, storedQty, *qty))
    {
        failClosed(PChar, fmt::format("recruit withdrawal {} committed but {}'s slot {}/{} no longer holds the stack", *reqid, r.name, location, from));
        return refuse("halted");
    }
    if (PInventory->GetItem(target) != nullptr || PInventory->InsertItem(std::move(PItem), target) != target)
    {
        failClosed(PChar, fmt::format("recruit withdrawal {} committed but inventory slot {} could not take the item", *reqid, target));
        return refuse("halted");
    }
    PChar->pushPacket<GP_SERV_COMMAND_ITEM_ATTR>(PInventory->GetItem(target), xi::Container::Inventory, target);
    PChar->pushPacket<GP_SERV_COMMAND_ITEM_SAME>(PChar);
    PChar->updateCharVarCache(GenVar, static_cast<int32>(gen));

#ifdef XITROVE_TEST_HOOKS
    ++testHooks.memoryApplies;
#endif

    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = "rtake";
    out["replay"]  = false;
    return out;
}

// The trove or one of the player's squad bags <-> the recruit (dir "in": into the recruit, "out": out of it). Stored
// rows and the recruit's rows only, as a move between two bags (apiBagMove): no inventory, no generation.
// (2026-12-21, owner) dir "pass": from the recruit straight to another recruit of the same player, whose character id
// is then given in place of the bag's mate. One transaction; each of the two may be offline or called.
auto apiRecruitMove(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg, sol::object botArg, sol::object dirArg, sol::object mateArg, sol::object rowIdArg,
                    sol::object itemIdArg, sol::object qtyArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }

    const auto scope  = toText(scopeArg);
    const auto reqid  = toText(reqidArg);
    const auto dir    = toText(dirArg);
    const auto mateId = toUInt(mateArg, 0, 0xFFFFFFFF);
    const auto rowId  = toUInt(rowIdArg, 1, 0xFFFFFFFF);
    const auto itemId = toUInt(itemIdArg, 1, 0xFFFE);
    const auto qty    = toUInt(qtyArg, 1, 0xFFFFFFFF);
    if (!reqid || !validReqId(*reqid) || !dir || (*dir != "in" && *dir != "out" && *dir != "pass") || !mateId || !rowId || !itemId || !qty)
    {
        return refuse("badreq");
    }
    const bool into     = *dir == "in";
    const bool pass     = *dir == "pass";
    uint8      location = 0;
    uint8      from     = 0;
    if (!into && !recruitSlotOf(*rowId, location, from))
    {
        return refuse("badreq");
    }
    if (!bagsAvailable)
    {
        return refuse("nobags");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    Store store;
    store.capacity = view.capacity;
    if (*mateId != 0 && !pass)
    {
        if (const auto code = bagStore(PChar, view, *mateId, store); !code.empty())
        {
            return refuse(code);
        }
    }
    RecruitView r;
    if (const auto code = loadRecruit(PChar, botArg, r, false); !code.empty())
    {
        return refuse(code);
    }
    RecruitView taker; // "pass": the recruit that gets it
    if (pass)
    {
        if (const auto code = loadRecruit(PChar, mateArg, taker, false); !code.empty())
        {
            return refuse(code);
        }
        if (taker.charid == r.charid)
        {
            return refuse("badreq");
        }
    }

    const auto params = fmt::format("rmove|actor={}|bot={}|dir={}|bag={}|row={}|item={}|qty={}", PChar->id, r.charid, *dir, pass ? taker.charid : store.mate, *rowId, *itemId, *qty);
    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }
    const auto earlier = findRequest(view.accid, *reqid);
    if (!earlier)
    {
        return refuse("busy");
    }
    if (earlier->found)
    {
        return answerEarlier(*earlier, params);
    }
    CCharEntity* PBot = nullptr;
    if (const auto code = recruitReady(r, PBot); !code.empty())
    {
        return refuse(code);
    }
    CCharEntity* PTaker = nullptr;
    if (pass)
    {
        if (const auto code = recruitReady(taker, PTaker); !code.empty())
        {
            return refuse(code);
        }
    }
    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    if (const auto code = transferBlock(PChar); !code.empty())
    {
        return refuse(code);
    }

    // the stack as it is now, where it is said to be
    std::unique_ptr<db::ResultSet> stored;
    if (!into)
    {
        stored = db::preparedStmt("SELECT itemId AS itemid, quantity, bazaar, signature, extra FROM char_inventory WHERE charid = ? AND location = ? AND slot = ?", r.charid, location, from);
    }
    else if (store.mate != 0)
    {
        stored = db::preparedStmt("SELECT itemid, quantity, 0 AS bazaar, signature, extra FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ?", *rowId, view.accid, store.mate);
    }
    else
    {
        stored = db::preparedStmt("SELECT itemid, quantity, 0 AS bazaar, signature, extra FROM warehouse_item WHERE id = ? AND accid = ? AND owner = ?", *rowId, view.accid, view.owner);
    }
    if (!stored)
    {
        return refuse("busy");
    }
    if (!stored->next())
    {
        return refuse("gone");
    }
    const auto storedItem   = stored->get<uint16>("itemid");
    const auto storedQty    = stored->get<uint32>("quantity");
    const auto rowSignature = stored->get<std::string>("signature");
    const auto extraBytes   = rawExtraOf(stored);
    const auto extraValid   = into ? blobToExtra(extraBytes) : charExtraOf(extraBytes);
    if (storedItem != *itemId)
    {
        return refuse("stale");
    }
    if (stored->get<uint32>("bazaar") != 0)
    {
        return refuse("busy");
    }
    if (!extraValid)
    {
        return refuse("corrupt");
    }
    std::string signature = rowSignature;
    Extra       extra     = *extraValid;
    if (*qty > storedQty)
    {
        return refuse("qty");
    }

    // (2026-12-21) out of a called recruit: the very stack in memory, which may be newer than its row (its extra bytes)
    CItem* PLive = nullptr;
    if (PBot != nullptr && !into)
    {
        auto* PCont = PBot->getStorage(static_cast<xi::Container>(location));
        PLive       = PCont != nullptr ? PCont->GetItem(from) : nullptr;
        if (PLive == nullptr || PLive->getID() != storedItem || PLive->getQuantity() != storedQty)
        {
            return refuse("stale");
        }
        // (a piece it wears is marked busy: it comes off below, and must be free then)
        if ((PLive->isBusy() && liveWornSlot(PBot, PLive) < 0) || itemInUse(PBot, PLive) || PLive->getCharPrice() != 0)
        {
            return refuse("rbusy");
        }
        signature = PLive->getSignature();
        std::memcpy(extra.data(), PLive->m_extra, ExtraSize);
    }

    const auto PItem = hydrate(storedItem, *qty, signature, extra);
    if (PItem == nullptr)
    {
        return refuse("unknown");
    }
    const bool partial = *qty < storedQty;
    if (const auto code = itemPolicy(PItem.get(), partial); !code.empty())
    {
        return refuse(code);
    }
    if ((into || pass) && *qty > PItem->getStackSize())
    {
        return refuse("stack"); // never a stack above the template's size in a character's container
    }

    // what a recruit gets: which one, and its character in memory while it is called
    const RecruitView& getter  = pass ? taker : r;
    CCharEntity* const PGetter = pass ? PTaker : (into ? PBot : nullptr);
    const bool         rare    = PItem->hasFlag(xi::ItemFlag::Rare);

    // into a called recruit: the item it gets in memory (as a login builds it from the row written below)
    std::unique_ptr<CItem> liveItem;
    if (PGetter != nullptr)
    {
        liveItem = hydrate(storedItem, *qty, signature, extra);
        if (liveItem == nullptr)
        {
            return refuse("unknown");
        }
    }
    // a refusal that can be known now comes before a worn piece is taken off (the transaction looks again)
    if (pass)
    {
        try
        {
            if (rare && recruitHas(getter.charid, storedItem, PGetter))
            {
                return refuse("rare");
            }
            if (recruitPlace(getter, PItem.get(), PGetter).second == 0)
            {
                return refuse("full");
            }
        }
        catch (const std::exception& e)
        {
            ShowErrorFmt("[XITrove] recruit move {} by {}: {}", *reqid, PChar->getName(), e.what());
            return refuse("busy");
        }
    }
    if (PLive != nullptr)
    {
        liveTakeOff(PBot, PLive);
        if (PLive->isBusy())
        {
            return refuse("rbusy");
        }
    }

    uint8                     toLocation = 0;
    uint8                     toSlot     = 0;
    uint32                    newRow = 0;
    uint64                    rev    = 0;
    std::string               result;
    std::optional<FenceIssue> fenceIssue;
    bool                      witnessSent = false;
    const uint32              left        = storedQty - *qty;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, *scope, *reqid, fenceIssue);
                recruitStillSame(r, PBot);
                if (pass)
                {
                    recruitStillSame(taker, PTaker);
                }

                XITROVE_FAULT(2, "item row lock");
                std::unique_ptr<db::ResultSet> row;
                if (!into)
                {
                    row = must(db::preparedStmt("SELECT itemId AS itemid, quantity, bazaar, signature, extra FROM char_inventory WHERE charid = ? AND location = ? AND slot = ? FOR UPDATE",
                                                r.charid,
                                                location,
                                                from),
                               "item row lock");
                }
                else if (store.mate != 0)
                {
                    row = must(db::preparedStmt("SELECT itemid, quantity, 0 AS bazaar, signature, extra FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? FOR UPDATE",
                                                *rowId,
                                                view.accid,
                                                store.mate),
                               "item row lock");
                }
                else
                {
                    row = must(db::preparedStmt("SELECT itemid, quantity, 0 AS bazaar, signature, extra FROM warehouse_item WHERE id = ? AND accid = ? AND owner = ? FOR UPDATE",
                                                *rowId,
                                                view.accid,
                                                view.owner),
                               "item row lock");
                }
                if (!row->next())
                {
                    throw Refusal("gone");
                }
                if (row->get<uint16>("itemid") != storedItem || row->get<uint32>("quantity") != storedQty || row->get<std::string>("signature") != rowSignature ||
                    rawExtraOf(row) != extraBytes || row->get<uint32>("bazaar") != 0)
                {
                    throw Refusal("stale");
                }

                XITROVE_FAULT(3, "capacity");
                if (into || pass)
                {
                    if (rare && recruitHas(getter.charid, storedItem, PGetter))
                    {
                        throw Refusal("rare");
                    }
                    std::tie(toLocation, toSlot) = recruitPlace(getter, PItem.get(), PGetter);
                    if (toSlot == 0)
                    {
                        throw Refusal("full");
                    }
                }
                else
                {
                    const auto used = must(store.mate != 0
                                               ? db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_squad_item WHERE accid = ? AND mate_id = ?", view.accid, store.mate)
                                               : db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_item WHERE accid = ? AND owner = ?", view.accid, view.owner),
                                           "capacity");
                    if (!used->next() || used->get<uint32>("n") >= store.capacity)
                    {
                        throw Refusal("full");
                    }
                }

                XITROVE_FAULT(4, "item row");
                if (!into)
                {
                    recruitRemove(r.charid, location, from, storedItem, storedQty, *qty);
                }
                else if (store.mate != 0)
                {
                    if (!partial)
                    {
                        mustAffect(db::preparedStmt("DELETE FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? AND quantity = ?", *rowId, view.accid, store.mate, storedQty),
                                   1,
                                   "item delete");
                    }
                    else
                    {
                        mustAffect(db::preparedStmt("UPDATE warehouse_squad_item SET quantity = ? WHERE id = ? AND accid = ? AND mate_id = ? AND quantity = ?",
                                                    left,
                                                    *rowId,
                                                    view.accid,
                                                    store.mate,
                                                    storedQty),
                                   1,
                                   "item update");
                    }
                }
                else
                {
                    if (!partial)
                    {
                        mustAffect(db::preparedStmt("DELETE FROM warehouse_item WHERE id = ? AND accid = ? AND owner = ? AND quantity = ?", *rowId, view.accid, view.owner, storedQty),
                                   1,
                                   "item delete");
                    }
                    else
                    {
                        mustAffect(db::preparedStmt("UPDATE warehouse_item SET quantity = ? WHERE id = ? AND accid = ? AND owner = ? AND quantity = ?",
                                                    left,
                                                    *rowId,
                                                    view.accid,
                                                    view.owner,
                                                    storedQty),
                                   1,
                                   "item update");
                    }
                }

                XITROVE_FAULT(5, "item insert");
                if (into || pass)
                {
                    recruitInsert(getter.charid, toLocation, toSlot, storedItem, *qty, signature, extra);
                    newRow = recruitRowId(toLocation, toSlot);
                }
                else
                {
                    if (store.mate != 0)
                    {
                        mustAffect(db::preparedStmt("INSERT INTO warehouse_squad_item (accid, owner_charid, mate_id, itemid, quantity, signature, extra, from_charid) "
                                                    "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                                    view.accid,
                                                    store.owner,
                                                    store.mate,
                                                    storedItem,
                                                    *qty,
                                                    signature,
                                                    extra,
                                                    PChar->id),
                                   1,
                                   "item insert");
                    }
                    else
                    {
                        mustAffect(db::preparedStmt("INSERT INTO warehouse_item (accid, owner, itemid, quantity, signature, extra, from_charid) VALUES (?, ?, ?, ?, ?, ?, ?)",
                                                    view.accid,
                                                    view.owner,
                                                    storedItem,
                                                    *qty,
                                                    signature,
                                                    extra,
                                                    PChar->id),
                                   1,
                                   "item insert");
                    }
                    const auto id = must(db::preparedStmt("SELECT LAST_INSERT_ID() AS id"), "item id");
                    if (!id->next())
                    {
                        throw StatementFailed("no item id");
                    }
                    newRow = id->get<uint32>("id");
                }

                XITROVE_FAULT(6, "revision");
                rev = bumpRevision(view.accid);

                result = fmt::format("row={}|slot=0|qty={}|left={}|rev={}", newRow, *qty, left, rev);

                XITROVE_FAULT(7, "witness");
                witnessSent = true;
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'rmove', ?, ?, ?, 0, ?, ?, ?, ?, 0, ?)",
                                            view.accid,
                                            PChar->id,
                                            *reqid,
                                            params,
                                            result,
                                            newRow,
                                            storedItem,
                                            *qty,
                                            signature,
                                            extra,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        const auto logged = findRequest(view.accid, *reqid);
        if (logged && logged->found)
        {
            return answerEarlier(*logged, params);
        }
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] recruit move {} by {} failed{}: {}", *reqid, PChar->getName(), witnessSent ? " at the witness" : "", e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (const auto code = settleStored(PChar, outcome, view.accid, *reqid, params, "recruit move"); !code.empty())
    {
        return refuse(code);
    }
    forgetStock(store.mate);

    // known committed: the memory of each called recruit follows
    if (PLive != nullptr && !liveRemove(PBot, location, from, PLive, storedQty, *qty))
    {
        failClosed(PChar, fmt::format("recruit move {} committed but {}'s memory could not follow ({} {}/{})", *reqid, r.name, *dir, location, from));
        return refuse("halted");
    }
    if (PGetter != nullptr && !liveInsert(PGetter, toLocation, toSlot, std::move(liveItem)))
    {
        failClosed(PChar, fmt::format("recruit move {} committed but {}'s memory could not follow ({} {}/{})", *reqid, getter.name, *dir, toLocation, toSlot));
        return refuse("halted");
    }

    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = "rmove";
    out["replay"]  = false;
    return out;
}

// (the server) Everything in a mate's squad bag that the recruit made from it can hold goes into the recruit, in the
// bag's order; first its inventory is made RecruitInventorySize slots big. What does not fit, or may not move (refused
// by the item policy, damaged, a Rare item it holds already), stays in the bag. Called by squad_recruits.lua before
// the recruit logs in. -> ok, moved (stacks), left (stacks still in the bag)
auto apiRecruitFill(CLuaBaseEntity* player, sol::object botArg, sol::object mateArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto mateId = toUInt(mateArg, 1, 0xFFFFFFFF);
    if (!mateId)
    {
        return refuse("badreq");
    }
    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    Store store;
    if (const auto code = bagStore(PChar, view, *mateId, store); !code.empty())
    {
        return refuse(code);
    }
    RecruitView r;
    if (const auto code = loadRecruit(PChar, botArg, r, true); !code.empty())
    {
        return refuse(code);
    }

    // its inventory (D4b): raised, never lowered; a plain setting of the character, outside the transfer
    if (r.bags[0].size < RecruitInventorySize)
    {
        if (!db::preparedStmt("UPDATE char_storage SET inventory = ? WHERE charid = ? AND inventory < ?", RecruitInventorySize, r.charid, RecruitInventorySize))
        {
            return refuse("busy");
        }
        r.bags[0].size = RecruitInventorySize;
    }

    const auto reqid  = serverReqId("f");
    const auto scope  = scopeFor(PChar->id);
    const auto params = fmt::format("rfill|actor={}|bot={}|bag={}", PChar->id, r.charid, store.mate);

    uint32                    moved = 0;
    uint32                    left  = 0;
    uint64                    rev   = 0;
    std::optional<FenceIssue> fenceIssue;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, scope, reqid, fenceIssue);
                recruitStillOffline(r);

                XITROVE_FAULT(2, "item rows");
                const auto rows = must(db::preparedStmt("SELECT id, itemid, quantity, signature, extra FROM warehouse_squad_item WHERE accid = ? AND mate_id = ? ORDER BY id FOR UPDATE",
                                                        view.accid,
                                                        store.mate),
                                       "item rows");
                struct Row
                {
                    uint32      id;
                    uint16      item;
                    uint32      qty;
                    std::string signature;
                    std::string raw;
                };
                std::vector<Row> all;
                while (rows->next())
                {
                    all.push_back({ rows->get<uint32>("id"), rows->get<uint16>("itemid"), rows->get<uint32>("quantity"), rows->get<std::string>("signature"), rawExtraOf(rows) });
                }

                XITROVE_FAULT(3, "moves");
                for (const auto& one : all)
                {
                    const auto             extra = blobToExtra(one.raw);
                    std::unique_ptr<CItem> PItem;
                    if (extra)
                    {
                        PItem = hydrate(one.item, one.qty, one.signature, *extra);
                    }
                    if (PItem == nullptr || !itemPolicy(PItem.get(), false).empty() || one.qty > PItem->getStackSize() ||
                        (PItem->hasFlag(xi::ItemFlag::Rare) && recruitHas(r.charid, one.item)))
                    {
                        ++left;
                        continue;
                    }
                    const auto [location, slot] = recruitPlace(r, PItem.get());
                    if (slot == 0)
                    {
                        ++left;
                        continue;
                    }
                    mustAffect(db::preparedStmt("DELETE FROM warehouse_squad_item WHERE id = ? AND accid = ? AND mate_id = ? AND quantity = ?", one.id, view.accid, store.mate, one.qty),
                               1,
                               "item delete");
                    recruitInsert(r.charid, location, slot, one.item, one.qty, one.signature, *extra);
                    ++moved;
                }
                if (moved == 0)
                {
                    throw Refusal("nothing");
                }

                XITROVE_FAULT(6, "revision");
                rev = bumpRevision(view.accid);

                XITROVE_FAULT(7, "witness");
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, gen, rev) "
                                            "VALUES (?, ?, ?, 'rfill', ?, ?, 0, 0, 0, ?, '', 0, ?)",
                                            view.accid,
                                            PChar->id,
                                            reqid,
                                            params,
                                            fmt::format("moved={}|left={}|rev={}", moved, left, rev),
                                            moved,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        if (refusal.code == "nothing")
        {
            sol::table none = ::lua.create_table();
            none["ok"]      = true;
            none["code"]    = "ok";
            none["moved"]   = 0;
            none["left"]    = left;
            return none;
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] filling recruit {} from bag {} of {} failed: {}", r.charid, store.mate, PChar->getName(), e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    forgetStock(store.mate); // also when the outcome is not known: the next question reads the database
    if (const auto code = settleStored(PChar, outcome, view.accid, reqid, params, "recruit fill"); !code.empty())
    {
        return refuse(code);
    }

    sol::table out = ::lua.create_table();
    out["ok"]      = true;
    out["code"]    = "ok";
    out["moved"]   = moved;
    out["left"]    = left;
    out["rev"]     = static_cast<double>(rev);
    return out;
}

// (the server) Everything the recruit carries in its eight containers goes back: into the mate's squad bag (mate 0:
// none) while it has room, then into the trove while that has room. What may not move, or finds no room, stays on the
// character. Called by squad_recruits.lua when the mate is released or set aside, once the recruit is offline.
// -> ok, bag (stacks into the bag), trove (stacks into the trove), left (stacks still on the character)
auto apiRecruitEmpty(CLuaBaseEntity* player, sol::object botArg, sol::object mateArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto mateId = toUInt(mateArg, 0, 0xFFFFFFFF);
    if (!mateId)
    {
        return refuse("badreq");
    }
    if (!bagsAvailable)
    {
        return refuse("nobags");
    }
    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    Store store;
    if (*mateId != 0)
    {
        if (const auto code = bagStore(PChar, view, *mateId, store); !code.empty())
        {
            return refuse(code);
        }
    }
    RecruitView r;
    if (const auto code = loadRecruit(PChar, botArg, r, true); !code.empty())
    {
        return refuse(code);
    }

    const auto reqid  = serverReqId("e");
    const auto scope  = scopeFor(PChar->id);
    const auto params = fmt::format("rempty|actor={}|bot={}|bag={}", PChar->id, r.charid, store.mate);

    uint32                    toBag   = 0;
    uint32                    toTrove = 0;
    uint32                    left    = 0;
    uint64                    rev     = 0;
    std::optional<FenceIssue> fenceIssue;

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, scope, reqid, fenceIssue);
                recruitStillOffline(r);

                XITROVE_FAULT(2, "item rows");
                const auto rows = must(db::preparedStmt("SELECT ci.location AS location, ci.slot AS slot, ci.itemId AS itemId, ci.quantity AS quantity, ci.bazaar AS bazaar, "
                                                        "ci.signature AS signature, ci.extra AS extra FROM char_inventory ci WHERE " XITROVE_RECRUIT_ROWS " ORDER BY ci.location, ci.slot FOR UPDATE",
                                                        r.charid),
                                       "item rows");
                struct Row
                {
                    uint8       location;
                    uint8       slot;
                    uint16      item;
                    uint32      qty;
                    uint32      bazaar;
                    std::string signature;
                    std::string raw;
                };
                std::vector<Row> all;
                while (rows->next())
                {
                    all.push_back({ static_cast<uint8>(rows->get<uint32>("location")), static_cast<uint8>(rows->get<uint32>("slot")), rows->get<uint16>("itemId"),
                                    rows->get<uint32>("quantity"), rows->get<uint32>("bazaar"), rows->get<std::string>("signature"), rawExtraOf(rows) });
                }

                auto countOf = [&](bool bag) -> uint32
                {
                    const auto used = must(bag ? db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_squad_item WHERE accid = ? AND mate_id = ?", view.accid, store.mate)
                                               : db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_item WHERE accid = ? AND owner = ?", view.accid, view.owner),
                                           "capacity");
                    return used->next() ? used->get<uint32>("n") : 0xFFFFFFFF;
                };
                uint32 bagUsed   = store.mate != 0 ? countOf(true) : 0;
                uint32 troveUsed = countOf(false);
                const uint32 bagRoom   = store.mate != 0 ? store.capacity : 0;
                const uint32 troveRoom = view.capacity;

                XITROVE_FAULT(3, "moves");
                for (const auto& one : all)
                {
                    const auto             extra = charExtraOf(one.raw);
                    std::unique_ptr<CItem> PItem;
                    if (extra)
                    {
                        PItem = hydrate(one.item, one.qty, one.signature, *extra);
                    }
                    if (one.bazaar != 0 || PItem == nullptr || !itemPolicy(PItem.get(), false).empty())
                    {
                        ++left;
                        continue;
                    }
                    const bool intoBag = store.mate != 0 && bagUsed < bagRoom;
                    if (!intoBag && troveUsed >= troveRoom)
                    {
                        ++left;
                        continue;
                    }
                    recruitRemove(r.charid, one.location, one.slot, one.item, one.qty, one.qty);
                    if (intoBag)
                    {
                        mustAffect(db::preparedStmt("INSERT INTO warehouse_squad_item (accid, owner_charid, mate_id, itemid, quantity, signature, extra, from_charid) "
                                                    "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                                    view.accid,
                                                    store.owner,
                                                    store.mate,
                                                    one.item,
                                                    one.qty,
                                                    one.signature,
                                                    *extra,
                                                    PChar->id),
                                   1,
                                   "bag insert");
                        ++bagUsed;
                        ++toBag;
                    }
                    else
                    {
                        mustAffect(db::preparedStmt("INSERT INTO warehouse_item (accid, owner, itemid, quantity, signature, extra, from_charid) VALUES (?, ?, ?, ?, ?, ?, ?)",
                                                    view.accid,
                                                    view.owner,
                                                    one.item,
                                                    one.qty,
                                                    one.signature,
                                                    *extra,
                                                    PChar->id),
                                   1,
                                   "trove insert");
                        ++troveUsed;
                        ++toTrove;
                    }
                }
                if (toBag + toTrove == 0)
                {
                    throw Refusal("nothing");
                }

                XITROVE_FAULT(6, "revision");
                rev = bumpRevision(view.accid);

                XITROVE_FAULT(7, "witness");
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, gen, rev) "
                                            "VALUES (?, ?, ?, 'rempty', ?, ?, 0, 0, 0, ?, '', 0, ?)",
                                            view.accid,
                                            PChar->id,
                                            reqid,
                                            params,
                                            fmt::format("bag={}|trove={}|left={}|rev={}", toBag, toTrove, left, rev),
                                            toBag + toTrove,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        return refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        if (refusal.code == "nothing")
        {
            sol::table none = ::lua.create_table();
            none["ok"]      = true;
            none["code"]    = "ok";
            none["bag"]     = 0;
            none["trove"]   = 0;
            none["left"]    = left;
            return none;
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] emptying recruit {} into bag {} of {} failed: {}", r.charid, store.mate, PChar->getName(), e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    forgetStock(store.mate);
    if (const auto code = settleStored(PChar, outcome, view.accid, reqid, params, "recruit empty"); !code.empty())
    {
        return refuse(code);
    }

    sol::table out = ::lua.create_table();
    out["ok"]      = true;
    out["code"]    = "ok";
    out["bag"]     = toBag;
    out["trove"]   = toTrove;
    out["left"]    = left;
    out["rev"]     = static_cast<double>(rev);
    return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// Craft storage: its size and the drop choice, the trove's materials moved over, and drops (2026-12-18)
// ---------------------------------------------------------------------------------------------------------------------

// Which drops go to the trove by themselves: a sum of these, a character's own choice, 0 (nothing) until it is made.
const std::string DropVar       = "[WH]drops";
constexpr uint32  DropCrystals  = 1; // crystals -> craft storage
constexpr uint32  DropMaterials = 2; // crafting materials -> craft storage
constexpr uint32  DropOther     = 4; // everything else -> the trove
constexpr uint32  DropAll       = DropCrystals | DropMaterials | DropOther;

auto dropChoice(const CCharEntity* PChar) -> uint32
{
    return static_cast<uint32>(PChar->getCharVar(DropVar)) & DropAll;
}

// {ok, rows, drops}. maskArg nil: only read; a number 0-7: the new choice.
auto apiCraft(CLuaBaseEntity* player, const sol::object& maskArg = sol::lua_nil) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const bool set  = maskArg.valid() && maskArg.get_type() != sol::type::lua_nil;
    const auto mask = set ? toUInt(maskArg, 0, DropAll) : std::optional<uint32>(0);
    if (!mask)
    {
        return refuse("badreq");
    }
    if (!craftAvailable)
    {
        return refuse("nocraft");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    const auto used = db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_craft WHERE accid = ? AND owner = ?", view.accid, view.owner);
    if (!used || !used->next())
    {
        return refuse("busy");
    }
    if (set)
    {
        PChar->setCharVar(DropVar, static_cast<int32>(*mask));
    }

    sol::table out = ::lua.create_table();
    out["ok"]      = true;
    out["code"]    = "ok";
    out["rows"]    = used->get<uint32>("n");
    out["drops"]   = dropChoice(PChar);
    return out;
}

// Every plain material and crystal in the trove, into the craft storage: one transaction, like Merge Stacks, whose
// record it uses (warehouse_merge, one row per stack that went, qty_after 0). Log op 'bmove'.
auto apiCraftFill(CLuaBaseEntity* player, sol::object scopeArg, sol::object reqidArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto scope = toText(scopeArg);
    const auto reqid = toText(reqidArg);
    if (!reqid || !validReqId(*reqid))
    {
        return refuse("badreq");
    }
    if (!craftAvailable || !mergeAvailable)
    {
        return refuse("nocraft");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    const auto params = fmt::format("bmove|actor={}|from=0|bag=craft|all", PChar->id);
    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }
    const auto earlier = findRequest(view.accid, *reqid);
    if (!earlier)
    {
        return refuse("busy");
    }
    if (earlier->found)
    {
        return answerEarlier(*earlier, params);
    }
    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    if (const auto code = transferBlock(PChar); !code.empty())
    {
        return refuse(code);
    }

    std::string               result;
    std::optional<FenceIssue> fenceIssue;
    const Extra               noExtra{};

    TxOutcome outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, *scope, *reqid, fenceIssue);

                XITROVE_FAULT(2, "rows lock");
                std::vector<MergeRow> rows;
                uint32                before = 0;
                {
                    std::map<uint16, bool> known; // item -> may it be kept as a number
                    const auto             all = must(db::preparedStmt("SELECT id, itemid, quantity, signature, extra, from_charid, CAST(stored_at AS CHAR) AS stored_text "
                                                                                   "FROM warehouse_item WHERE accid = ? AND owner = ? ORDER BY itemid, id FOR UPDATE",
                                                                       view.accid,
                                                                       view.owner),
                                                      "rows lock");
                    while (all->next())
                    {
                        ++before;
                        const auto bytes = blobToExtra(rawExtraOf(all));
                        if (!all->get<std::string>("signature").empty() || !bytes || !plainBytes(bytes->data()))
                        {
                            continue;
                        }
                        MergeRow row;
                        row.id       = all->get<uint32>("id");
                        row.itemId   = all->get<uint16>("itemid");
                        row.qty      = all->get<uint32>("quantity");
                        row.fromChar = all->get<uint32>("from_charid");
                        row.storedAt = all->get<std::string>("stored_text");
                        auto found   = known.find(row.itemId);
                        if (found == known.end())
                        {
                            found = known.emplace(row.itemId, craftable(hydrate(row.itemId, 1, "", noExtra).get())).first;
                        }
                        if (found->second && row.qty > 0)
                        {
                            rows.push_back(std::move(row));
                        }
                    }
                }
                if (rows.empty())
                {
                    throw Refusal("nothing");
                }

                XITROVE_FAULT(3, "rows change");
                std::map<uint16, uint32> sums;
                uint32                   pieces = 0;
                for (const auto& row : rows)
                {
                    mustAffect(db::preparedStmt("DELETE FROM warehouse_item WHERE id = ? AND accid = ? AND owner = ? AND quantity = ?", row.id, view.accid, view.owner, row.qty), 1, "fill delete");
                    mustAffect(db::preparedStmt("INSERT INTO warehouse_merge (accid, reqid, item_row, itemid, qty_before, qty_after, from_charid_before, stored_at_before) "
                                                "VALUES (?, ?, ?, ?, ?, 0, ?, ?)",
                                                view.accid,
                                                *reqid,
                                                row.id,
                                                row.itemId,
                                                row.qty,
                                                row.fromChar,
                                                row.storedAt),
                               1,
                               "fill record");
                    sums[row.itemId] += row.qty;
                    pieces += row.qty;
                }

                XITROVE_FAULT(4, "craft rows");
                for (const auto& [itemId, qty] : sums)
                {
                    addCraft(view, itemId, qty);
                }

                XITROVE_FAULT(6, "revision");
                const auto rev   = bumpRevision(view.accid);
                const auto freed = static_cast<uint32>(rows.size());
                result           = fmt::format("row=0|slot=0|qty={}|left={}|rev={}|freed={}|items={}", pieces, before - freed, rev, freed, sums.size());

                XITROVE_FAULT(7, "witness");
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'bmove', ?, ?, 0, 0, 0, ?, '', ?, 0, ?)",
                                            view.accid,
                                            PChar->id,
                                            *reqid,
                                            params,
                                            result,
                                            pieces,
                                            noExtra,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        const auto logged = findRequest(view.accid, *reqid);
        return logged && logged->found ? answerEarlier(*logged, params) : refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] moving materials {} by {} failed: {}", *reqid, PChar->getName(), e.what());
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (const auto code = settleStored(PChar, outcome, view.accid, *reqid, params, "fill"); !code.empty())
    {
        return refuse(code);
    }
    sol::table out = resultTable(result);
    out["ok"]      = true;
    out["code"]    = "ok";
    out["op"]      = "bmove";
    out["replay"]  = false;
    return out;
}

// Where a drop goes for this character: 0 = the inventory as always, otherwise the one choice that takes it.
auto dropPlace(CCharEntity* PChar, uint16 itemId) -> uint32
{
    if (!moduleEnabled || !craftAvailable || halted() || PChar == nullptr)
    {
        return 0;
    }
    const auto choice = dropChoice(PChar); // (from memory: for a character that chose nothing this is the whole cost)
    if (choice == 0)
    {
        return 0;
    }

    const auto PItem = xi::items::spawn(itemId);
    if (PItem == nullptr)
    {
        return 0;
    }
    if (craftable(PItem.get()))
    {
        const auto kind = craftCrystals.contains(itemId) ? DropCrystals : DropMaterials;
        if ((choice & kind) != 0)
        {
            return kind;
        }
        return 0; // (its own choice is off: "everything else" does not mean this one)
    }

    if ((choice & DropOther) == 0 || !itemPolicy(PItem.get(), false).empty() || !plainBytes(PItem->m_extra))
    {
        return 0;
    }
    // an item with charges gets its data when it is made for an inventory: it goes there
    if (const auto* PUsable = dynamic_cast<const CItemUsable*>(PItem.get()); PUsable != nullptr && PUsable->getMaxCharges() > 0)
    {
        return 0;
    }
    return DropOther;
}

// A full trove is remembered for a few seconds, so a drop that waits in the pool does not count it on every tick.
std::map<uint32, std::chrono::steady_clock::time_point> dropFull;

auto dropWants(CCharEntity* PChar, uint16 itemId) -> bool
{
    try
    {
        const auto place = dropPlace(PChar, itemId);
        if (place == 0)
        {
            return false;
        }
        const auto full = dropFull.find(PChar->id);
        if (full != dropFull.end() && std::chrono::steady_clock::now() < full->second)
        {
            return false;
        }
        AccountView view;
        bool        room = eligibility(PChar).empty() && loadAccount(PChar, view).empty() && view.lockState.empty();
        if (room && place == DropOther)
        {
            const auto used = db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_item WHERE accid = ? AND owner = ?", view.accid, view.owner);
            room            = used && used->next() && used->get<uint32>("n") < view.capacity;
        }
        if (room)
        {
            dropFull.erase(PChar->id);
        }
        else
        {
            dropFull[PChar->id] = std::chrono::steady_clock::now() + std::chrono::seconds(5);
        }
        return room;
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] drop check failed: {}", e.what());
        return false;
    }
}

// A drop (qty: how many of it) into the craft storage or the trove, as the server's own operation ('badd': no inventory,
// no generation). Allowed in combat: nothing of the character changes. "" = all of it stored; anything else = none of it.
auto storeDrop(CCharEntity* PChar, uint16 itemId, uint32 place, uint32 qty = 1) -> std::string
{
    if (qty == 0)
    {
        return "badreq";
    }
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return code;
    }
    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return code;
    }
    if (!view.lockState.empty())
    {
        return view.lockState;
    }

    const Extra noExtra{};
    const auto  PItem  = hydrate(itemId, 1, "", noExtra);
    if (PItem == nullptr)
    {
        return "badreq";
    }
    const uint32 stack = std::max<uint32>(1, PItem->getStackSize());
    const bool  craft  = place != DropOther;
    const auto  reqid  = serverReqId("d");
    const auto  scope  = scopeFor(PChar->id);
    const auto  params = fmt::format("badd|actor={}|bag={}|item={}|qty={}|why=drop", PChar->id, craft ? "craft" : "0", itemId, qty);

    std::optional<FenceIssue> fenceIssue;
    TxOutcome                 outcome = TxOutcome::NotCommitted;
    try
    {
        outcome = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, scope, reqid, fenceIssue);

                XITROVE_FAULT(4, "item row");
                uint32 rowId = itemId;
                if (craft)
                {
                    addCraft(view, itemId, qty);
                }
                else
                {
                    // onto plain stacks of the same item that have room, the rest in stacks of its own
                    rowId       = 0;
                    uint32 left = qty;
                    if (mergeableItem(PItem.get()))
                    {
                        std::vector<std::pair<uint32, uint32>> room; // row id, how many more it holds
                        const auto                             part = must(db::preparedStmt("SELECT id, quantity, signature, extra FROM warehouse_item WHERE accid = ? AND owner = ? AND itemid = ? AND quantity < ? ORDER BY id FOR UPDATE",
                                                                                            view.accid,
                                                                                            view.owner,
                                                                                            itemId,
                                                                                            stack),
                                                                           "drop stack");
                        while (part->next())
                        {
                            const auto bytes = blobToExtra(rawExtraOf(part));
                            if (part->get<std::string>("signature").empty() && bytes && plainBytes(bytes->data()))
                            {
                                room.emplace_back(part->get<uint32>("id"), stack - part->get<uint32>("quantity"));
                            }
                        }
                        for (const auto& [id, more] : room)
                        {
                            if (left == 0)
                            {
                                break;
                            }
                            const auto add = std::min(left, more);
                            mustAffect(db::preparedStmt("UPDATE warehouse_item SET quantity = quantity + ? WHERE id = ? AND accid = ?", add, id, view.accid), 1, "drop add");
                            left -= add;
                            rowId = id;
                        }
                    }
                    while (left > 0)
                    {
                        const auto add  = std::min(left, stack);
                        const auto used = must(db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_item WHERE accid = ? AND owner = ?", view.accid, view.owner), "capacity");
                        if (!used->next() || used->get<uint32>("n") >= view.capacity)
                        {
                            throw Refusal("full");
                        }
                        mustAffect(db::preparedStmt("INSERT INTO warehouse_item (accid, owner, itemid, quantity, signature, extra, from_charid) VALUES (?, ?, ?, ?, '', ?, ?)",
                                                    view.accid,
                                                    view.owner,
                                                    itemId,
                                                    add,
                                                    noExtra,
                                                    PChar->id),
                                   1,
                                   "item insert");
                        const auto id = must(db::preparedStmt("SELECT LAST_INSERT_ID() AS id"), "item id");
                        if (!id->next())
                        {
                            throw StatementFailed("no item id");
                        }
                        rowId = id->get<uint32>("id");
                        left -= add;
                    }
                }

                XITROVE_FAULT(6, "revision");
                const auto rev    = bumpRevision(view.accid);
                const auto result = fmt::format("row={}|slot=0|qty={}|left=0|rev={}", rowId, qty, rev);

                XITROVE_FAULT(7, "witness");
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'badd', ?, ?, ?, 0, ?, ?, '', ?, 0, ?)",
                                            view.accid,
                                            PChar->id,
                                            reqid,
                                            params,
                                            result,
                                            rowId,
                                            itemId,
                                            qty,
                                            noExtra,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        ensureNoOpenTransaction(PChar);
        return "busy";
    }
    catch (const Refusal& refusal)
    {
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refusal.code;
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] storing the drop {} for {} failed: {}", itemId, PChar->getName(), e.what());
        ensureNoOpenTransaction(PChar);
        return "db";
    }
    return settleStored(PChar, outcome, view.accid, reqid, params, "drop");
}

auto takeDrops(CCharEntity* PChar, uint16 itemId, uint32 qty) -> bool
{
    try
    {
        const auto place = dropPlace(PChar, itemId);
        if (place == 0)
        {
            return false;
        }
        const auto code = storeDrop(PChar, itemId, place, qty);
        if (code == "halted")
        {
            return true; // (what the database did is not known, and the server stops: never a second one in the inventory)
        }
        if (!code.empty())
        {
            return false;
        }
        return true; // (no chat line of its own: the pool's "obtains" line says it, and the log is busy enough - owner 2026-12-19)
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] drop {} failed: {}", itemId, e.what());
        return false;
    }
}

auto dropTake(CCharEntity* PChar, uint16 itemId) -> bool
{
    return takeDrops(PChar, itemId, 1);
}

// (2026-12-26, Nyssara Veylith) XiTroveLoot(player, itemId, qty) -> true = stored: what a treasure casket hands out goes
// where the same drop from a monster would, by the same choices. false = nothing was stored, and it is the inventory's.
// A Rare item the character already holds is refused here as the treasure pool refuses it.
auto apiLoot(CCharEntity* PChar, uint16 itemId, uint32 qty) -> bool
{
    if (PChar == nullptr || qty == 0 || qty > 99 || dropPlace(PChar, itemId) == 0)
    {
        return false;
    }
    const auto PItem = xi::items::spawn(itemId);
    if (PItem == nullptr || (PItem->hasFlag(xi::ItemFlag::Rare) && charutils::HasItem(PChar, itemId)))
    {
        return false;
    }
    return takeDrops(PChar, itemId, qty);
}

// ---------------------------------------------------------------------------------------------------------------------
// Crafting straight out of storage (2026-12-19, owner: "a crafting interface in the trove that knows every recipe ...
// maybe even start a craft directly in the trove")
// ---------------------------------------------------------------------------------------------------------------------
//
//   XiTroveRecipe(player, id)  -> one recipe of synth_recipes, as the game loaded it
//   XiTroveStock(player)       -> how many of each thing a recipe uses lie in the craft storage and in the trove
//   XiTroveSynth(player, scope, reqid, recipe, put, outcome, lost) -> one craft, as ONE transaction
//
// The adapter (modules/custom/lua/xitrove_synth.lua) decides who may craft what and rolls the outcome; this part only
// moves the things. What a craft uses comes out of the craft storage first, then the trove, then the inventory; what it
// makes goes back into storage (put = 1: a material to the craft storage, anything else to the trove) or the inventory.
// Either all of it happens or none: materials out, result in, revision, witness. The outcome is not part of `params`, so a
// request sent again is answered with what it did the first time, whatever the adapter rolled meanwhile.
// Equipment, weapons and furnishings are used only when they are plain: no signature, no augments, no data of their own.
// Never used: what is worn, held by something else, in the bazaar, or in a squad mate's bag.

struct SynthRecipeRow
{
    uint32                                   id      = 0; // (the table goes beyond 65535)
    bool                                     desynth = false;
    uint16                                   keyItem = 0;
    std::array<uint8, 8>                     levels{};
    uint16                                   crystal   = 0;
    uint16                                   hqCrystal = 0;
    std::array<uint16, 8>                    ingredients{};
    std::array<std::pair<uint16, uint32>, 4> results{};
    std::string                              tag;
};
std::map<uint32, SynthRecipeRow> synthTable;
std::unordered_set<uint16>       synthUses; // every crystal and ingredient of every recipe

void loadSynthTable()
{
    synthTable.clear();
    synthUses.clear();
    const auto rset = db::preparedStmt("SELECT ID, Desynth, KeyItem, Wood, Smith, Gold, Cloth, Leather, Bone, Alchemy, Cook, Crystal, HQCrystal, "
                                       "Ingredient1, Ingredient2, Ingredient3, Ingredient4, Ingredient5, Ingredient6, Ingredient7, Ingredient8, "
                                       "Result, ResultHQ1, ResultHQ2, ResultHQ3, ResultQty, ResultHQ1Qty, ResultHQ2Qty, ResultHQ3Qty, COALESCE(content_tag, '') AS tag FROM synth_recipes");
    static constexpr std::array levels{ "Wood", "Smith", "Gold", "Cloth", "Leather", "Bone", "Alchemy", "Cook" };
    static constexpr std::array parts{ "Ingredient1", "Ingredient2", "Ingredient3", "Ingredient4", "Ingredient5", "Ingredient6", "Ingredient7", "Ingredient8" };
    static constexpr std::array made{ "Result", "ResultHQ1", "ResultHQ2", "ResultHQ3" };
    static constexpr std::array count{ "ResultQty", "ResultHQ1Qty", "ResultHQ2Qty", "ResultHQ3Qty" };
    while (rset && rset->next())
    {
        SynthRecipeRow row;
        row.id        = rset->get<uint32>("ID");
        row.desynth   = rset->get<uint32>("Desynth") != 0;
        row.keyItem   = rset->get<uint16>("KeyItem");
        row.crystal   = rset->get<uint16>("Crystal");
        row.hqCrystal = rset->get<uint16>("HQCrystal");
        row.tag       = rset->get<std::string>("tag");
        for (std::size_t i = 0; i < 8; ++i)
        {
            row.levels[i]      = rset->get<uint8>(levels[i]);
            row.ingredients[i] = rset->get<uint16>(parts[i]);
            synthUses.insert(row.ingredients[i]);
        }
        for (std::size_t i = 0; i < 4; ++i)
        {
            row.results[i] = { rset->get<uint16>(made[i]), rset->get<uint32>(count[i]) };
            if (row.results[i].first == 0) // (no such quality: the normal result, as the game gives it)
            {
                row.results[i].first = row.results[0].first;
            }
            if (row.results[i].second == 0)
            {
                row.results[i].second = std::max<uint32>(1, row.results[0].second);
            }
        }
        synthUses.insert(row.crystal);
        synthUses.insert(row.hqCrystal);
        synthTable[row.id] = row;
    }
    synthUses.erase(0);
}

auto synthGear(uint16 itemId) -> bool
{
    const CItem* PItem = xi::items::lookup(itemId);
    return PItem == nullptr || PItem->isType(ITEM_EQUIPMENT) || PItem->isType(ITEM_WEAPON) || PItem->isType(ITEM_FURNISHING);
}

// May a stored stack be used up by a craft? Its data must be readable, and a piece of equipment must be plain.
template <typename R>
auto synthUsable(const R& rset, bool gear) -> bool
{
    const auto bytes = blobToExtra(rawExtraOf(rset));
    return bytes && (!gear || (rset->template get<std::string>("signature").empty() && plainBytes(bytes->data())));
}

auto apiRecipe(CLuaBaseEntity* player, const sol::object& idArg) -> sol::table
{
    if (const auto code = eligibility(toChar(player)); !code.empty())
    {
        return refuse(code);
    }
    const auto id    = toUInt(idArg, 1, 0xFFFFFF);
    const auto found = id ? synthTable.find(*id) : synthTable.end();
    if (!craftAvailable)
    {
        return refuse("nocraft");
    }
    if (found == synthTable.end())
    {
        return refuse("norecipe");
    }
    const auto& row = found->second;

    sol::table out     = ::lua.create_table();
    sol::table levels  = ::lua.create_table();
    sol::table parts   = ::lua.create_table();
    sol::table results = ::lua.create_table();
    sol::table counts  = ::lua.create_table();
    for (std::size_t i = 0; i < 8; ++i)
    {
        levels[i + 1] = row.levels[i];
        if (row.ingredients[i] != 0)
        {
            parts.add(row.ingredients[i]);
        }
    }
    for (std::size_t i = 0; i < 4; ++i)
    {
        results[i + 1] = row.results[i].first;
        counts[i + 1]  = row.results[i].second;
    }
    out["ok"]          = true;
    out["code"]        = "ok";
    out["id"]          = row.id;
    out["desynth"]     = row.desynth;
    out["keyItem"]     = row.keyItem;
    out["crystal"]     = row.crystal;
    out["levels"]      = levels;
    out["ingredients"] = parts;
    out["results"]     = results;
    out["counts"]      = counts;
    out["enabled"]     = luautils::IsContentEnabled(row.tag);
    return out;
}

auto apiStock(CLuaBaseEntity* player) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    if (!craftAvailable)
    {
        return refuse("nocraft");
    }
    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }

    std::map<uint16, std::pair<uint64, uint64>> have; // item -> in the craft storage, in the trove
    const auto                                  craft = db::preparedStmt("SELECT itemid, quantity FROM warehouse_craft WHERE accid = ? AND owner = ?", view.accid, view.owner);
    while (craft && craft->next())
    {
        const auto itemId = craft->get<uint16>("itemid");
        if (synthUses.contains(itemId))
        {
            have[itemId].first += craft->get<uint32>("quantity");
        }
    }
    const auto trove = db::preparedStmt("SELECT itemid, quantity, signature, extra FROM warehouse_item WHERE accid = ? AND owner = ?", view.accid, view.owner);
    while (trove && trove->next())
    {
        const auto itemId = trove->get<uint16>("itemid");
        if (synthUses.contains(itemId) && synthUsable(trove, synthGear(itemId)))
        {
            have[itemId].second += trove->get<uint32>("quantity");
        }
    }
    if (!craft || !trove)
    {
        return refuse("busy");
    }

    sol::table out  = ::lua.create_table();
    sol::table rows = ::lua.create_table();
    for (const auto& [itemId, qty] : have)
    {
        sol::table row = ::lua.create_table();
        row["itemId"]  = itemId;
        row["craft"]   = static_cast<double>(qty.first);
        row["trove"]   = static_cast<double>(qty.second);
        rows.add(row);
    }
    out["ok"]   = true;
    out["code"] = "ok";
    out["rev"]  = static_cast<double>(view.rev);
    out["rows"] = rows;
    return out;
}

enum class SynthPlace : uint8
{
    Craft,
    Trove,
    Inventory,
};

struct SynthUse
{
    SynthPlace  from   = SynthPlace::Craft;
    uint32      row    = 0; // warehouse_item.id, or the inventory slot
    uint16      itemId = 0;
    uint32      before = 0;
    uint32      qty    = 0;
    CItem*      PItem  = nullptr; // (inventory) the claimed stack
    uint32      fromChar = 0;     // (trove) for the record
    std::string storedAt;
};

// `put`: the result goes into storage. `outcome`: 0 broke, 1 normal, 2-4 HQ1-HQ3. `lost`: in a break, which ingredients
// are gone (bit 0 = the first); the crystal always is.
auto apiSynth(CLuaBaseEntity* player, const sol::object& scopeArg, const sol::object& reqidArg, const sol::object& recipeArg, const sol::object& putArg,
              const sol::object& outcomeArg, const sol::object& lostArg) -> sol::table
{
    auto* PChar = toChar(player);
    if (const auto code = eligibility(PChar); !code.empty())
    {
        return refuse(code);
    }
    const auto scope    = toText(scopeArg);
    const auto reqid    = toText(reqidArg);
    const auto recipeId = toUInt(recipeArg, 1, 0xFFFFFF);
    const auto put      = toUInt(putArg, 0, 1);
    const auto outcome  = toUInt(outcomeArg, 0, 4);
    const auto lost     = toUInt(lostArg, 0, 255);
    if (!reqid || !validReqId(*reqid) || !recipeId || !put || !outcome || !lost)
    {
        return refuse("badreq");
    }
    if (!craftAvailable)
    {
        return refuse("nocraft");
    }

    AccountView view;
    if (const auto code = loadAccount(PChar, view); !code.empty())
    {
        return refuse(code);
    }
    const auto params = fmt::format("synth|actor={}|recipe={}|put={}", PChar->id, *recipeId, *put);
    if (!scope || !scopeMatches(PChar->id, *scope))
    {
        return refuse("epoch");
    }
    const auto earlier = findRequest(view.accid, *reqid);
    if (!earlier)
    {
        return refuse("busy");
    }
    if (earlier->found)
    {
        return answerEarlier(*earlier, params);
    }
    if (!view.lockState.empty())
    {
        return refuse(view.lockState);
    }
    const auto found = synthTable.find(*recipeId);
    if (found == synthTable.end())
    {
        return refuse("norecipe");
    }
    const auto& recipe = found->second;

    // ---- what the craft needs, and where that lies. All of it must be there, also in a craft that breaks.
    std::map<uint16, uint32> need;
    for (const auto itemId : recipe.ingredients)
    {
        if (itemId != 0)
        {
            ++need[itemId];
        }
    }

    struct Pile
    {
        std::vector<SynthUse> parts; // in the order they are used up
        uint64                total = 0;
    };
    auto* PInventory = PChar->getStorage(xi::Container::Inventory);
    bool  readable   = true;
    auto  pileOf     = [&](uint16 itemId) -> Pile
    {
        Pile       pile;
        const bool gear = synthGear(itemId);
        auto       add  = [&pile](SynthUse part)
        {
            pile.total += part.before;
            pile.parts.push_back(std::move(part));
        };

        const auto craft = db::preparedStmt("SELECT quantity FROM warehouse_craft WHERE accid = ? AND owner = ? AND itemid = ?", view.accid, view.owner, itemId);
        if (craft && craft->next())
        {
            add({ .from = SynthPlace::Craft, .row = itemId, .itemId = itemId, .before = craft->get<uint32>("quantity") });
        }
        // the smallest stacks first: they leave the trove soonest
        const auto trove = db::preparedStmt("SELECT id, quantity, signature, extra, from_charid, CAST(stored_at AS CHAR) AS stored_text FROM warehouse_item "
                                            "WHERE accid = ? AND owner = ? AND itemid = ? ORDER BY quantity, id",
                                            view.accid,
                                            view.owner,
                                            itemId);
        while (trove && trove->next())
        {
            if (synthUsable(trove, gear))
            {
                add({ .from     = SynthPlace::Trove,
                      .row      = trove->get<uint32>("id"),
                      .itemId   = itemId,
                      .before   = trove->get<uint32>("quantity"),
                      .fromChar = trove->get<uint32>("from_charid"),
                      .storedAt = trove->get<std::string>("stored_text") });
            }
        }
        readable = readable && craft && trove;
        for (uint8 slot = 1; slot <= PInventory->GetSize(); ++slot)
        {
            auto* PItem = PInventory->GetItem(slot);
            if (PItem == nullptr || PItem->getID() != itemId || PItem->isBusy() || itemInUse(PChar, PItem) || PItem->getCharPrice() != 0)
            {
                continue;
            }
            if (gear && (!PItem->getSignature().empty() || !plainBytes(PItem->m_extra)))
            {
                continue;
            }
            add({ .from = SynthPlace::Inventory, .row = slot, .itemId = itemId, .before = PItem->getQuantity(), .PItem = PItem });
        }
        return pile;
    };

    std::map<uint16, Pile> piles;
    piles[recipe.crystal] = pileOf(recipe.crystal);
    uint16 crystal        = recipe.crystal;
    if (piles[crystal].total < 1 && recipe.hqCrystal != 0)
    {
        crystal        = recipe.hqCrystal; // (only when it is the only one at hand)
        piles[crystal] = pileOf(crystal);
    }
    ++need[crystal];
    for (const auto& [itemId, qty] : need)
    {
        if (!piles.contains(itemId))
        {
            piles[itemId] = pileOf(itemId);
        }
        if (!readable)
        {
            return refuse("busy");
        }
        if (piles[itemId].total < qty)
        {
            return refuse("materials");
        }
    }

    // ---- what is used up
    std::map<uint16, uint32> spend;
    ++spend[crystal];
    std::string lostText;
    for (std::size_t i = 0; i < recipe.ingredients.size(); ++i)
    {
        const auto itemId = recipe.ingredients[i];
        if (itemId == 0 || (*outcome == 0 && ((*lost >> i) & 1) == 0))
        {
            continue;
        }
        ++spend[itemId];
        if (*outcome == 0)
        {
            lostText += (lostText.empty() ? "" : ".") + std::to_string(itemId);
        }
    }
    std::vector<SynthUse> uses;
    bool                  inventory = false;
    for (const auto& [itemId, qty] : spend)
    {
        uint32 left = qty;
        for (auto part : piles[itemId].parts)
        {
            if (left == 0)
            {
                break;
            }
            part.qty = std::min(left, part.before);
            left -= part.qty;
            inventory = inventory || part.from == SynthPlace::Inventory;
            uses.push_back(std::move(part));
        }
    }

    // ---- where the result goes. Asked for every quality the recipe can give, so that the room never depends on the roll.
    auto placeFor = [&](uint16 itemId) -> std::optional<SynthPlace>
    {
        const auto PItem = xi::items::spawn(itemId);
        if (PItem == nullptr)
        {
            return std::nullopt;
        }
        if (*put == 0)
        {
            return SynthPlace::Inventory;
        }
        if (craftable(PItem.get()))
        {
            return SynthPlace::Craft;
        }
        // (an item with charges has data of its own from the start, and what the trove does not take cannot go there)
        return itemPolicy(PItem.get(), false).empty() && plainBytes(PItem->m_extra) ? SynthPlace::Trove : SynthPlace::Inventory;
    };
    uint32 slotsTrove = 0;
    bool   toBag      = false;
    for (const auto& [itemId, qty] : recipe.results)
    {
        const auto place = placeFor(itemId);
        if (!place)
        {
            return refuse("unknown");
        }
        const CItem* PLook = xi::items::lookup(itemId);
        if (*place == SynthPlace::Trove)
        {
            slotsTrove = std::max(slotsTrove, (qty + PLook->getStackSize() - 1) / PLook->getStackSize());
        }
        else if (*place == SynthPlace::Inventory)
        {
            toBag = true;
            if (qty > PLook->getStackSize())
            {
                return refuse("stack");
            }
            if (PLook->hasFlag(xi::ItemFlag::Rare) && charutils::HasItem(PChar, itemId))
            {
                return refuse("rare");
            }
        }
    }

    // Nothing of the character changes when all of it happens in storage: then it may be done in a fight, as a drop may.
    if (inventory || toBag)
    {
        if (const auto code = transferBlock(PChar); !code.empty())
        {
            return refuse(code);
        }
    }

    const auto madeId    = *outcome > 0 ? recipe.results[*outcome - 1].first : static_cast<uint16>(0);
    const auto madeQty   = *outcome > 0 ? recipe.results[*outcome - 1].second : 0;
    const auto madePlace = *outcome > 0 ? *placeFor(madeId) : SynthPlace::Craft;
    auto       PMade     = *outcome > 0 ? xi::items::spawn(madeId) : nullptr;
    Extra      madeExtra{};
    if (PMade)
    {
        PMade->setQuantity(madeQty);
        std::memcpy(madeExtra.data(), PMade->m_extra, ExtraSize);
    }

    uint8  target       = 0; // the inventory slot of the result
    uint32 targetBefore = 0; // ...and what lies there already (0: a free slot)
    if (toBag)
    {
        for (uint8 i = 1; i <= PInventory->GetSize() && target == 0; ++i)
        {
            if (PInventory->GetItem(i) == nullptr)
            {
                target = i;
            }
        }
        if (target == 0)
        {
            return refuse("invfull");
        }
        // onto a plain stack of it that has room (never one this craft uses)
        for (uint8 i = 1; i <= PInventory->GetSize() && madeId != 0 && plainBytes(madeExtra.data()) && !spend.contains(madeId); ++i)
        {
            const auto* PStack = PInventory->GetItem(i);
            if (PStack != nullptr && PStack->getID() == madeId && !PStack->isBusy() && !itemInUse(PChar, PStack) && PStack->getCharPrice() == 0 &&
                PStack->getSignature().empty() && plainBytes(PStack->m_extra) && PStack->getQuantity() + madeQty <= PStack->getStackSize())
            {
                target       = i;
                targetBefore = PStack->getQuantity();
                break;
            }
        }
    }
    const bool toInventory = *outcome > 0 && madePlace == SynthPlace::Inventory;
    const bool touchesBag  = inventory || toInventory;

    // claim every stack of the inventory this changes
    std::unique_ptr<ItemClaimTransaction> claim;
    if (inventory || (toInventory && targetBefore > 0))
    {
        claim        = ItemClaimTransaction::start(PChar);
        bool claimed = claim != nullptr;
        for (const auto& use : uses)
        {
            claimed = claimed && (use.from != SynthPlace::Inventory || claim->claimSlot(xi::Container::Inventory, static_cast<uint8>(use.row)) == use.PItem);
        }
        if (claimed && toInventory && targetBefore > 0)
        {
            claimed = claim->claimSlot(xi::Container::Inventory, target) != nullptr;
        }
        if (!claimed)
        {
            if (claim)
            {
                claim->rollback();
            }
            return refuse("busy");
        }
    }
    auto release = [&claim]
    {
        if (claim)
        {
            claim->rollback();
        }
    };

    static constexpr std::array outcomeNames{ "fail", "nq", "hq1", "hq2", "hq3" };
    std::string                 result;
    std::optional<FenceIssue>   fenceIssue;
    uint32                      gen = 0;

    TxOutcome settled = TxOutcome::NotCommitted;
    try
    {
        settled = runTransaction(
            [&]
            {
                XITROVE_FAULT(1, "account lock");
                openAccount(view.accid, PChar->id, *scope, *reqid, fenceIssue);

                XITROVE_FAULT(2, "capacity");
                if (slotsTrove > 0)
                {
                    const auto used = must(db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_item WHERE accid = ? AND owner = ?", view.accid, view.owner), "capacity");
                    if (!used->next() || used->get<uint32>("n") + slotsTrove > view.capacity)
                    {
                        throw Refusal("full");
                    }
                }

                // every row must still hold what was counted above, or nothing happens ("sync")
                XITROVE_FAULT(3, "materials");
                for (const auto& use : uses)
                {
                    const auto left = use.before - use.qty;
                    if (use.from == SynthPlace::Craft)
                    {
                        mustAffect(left == 0 ? db::preparedStmt("DELETE FROM warehouse_craft WHERE accid = ? AND owner = ? AND itemid = ? AND quantity = ?", view.accid, view.owner, use.itemId, use.before)
                                             : db::preparedStmt("UPDATE warehouse_craft SET quantity = ? WHERE accid = ? AND owner = ? AND itemid = ? AND quantity = ?", left, view.accid, view.owner, use.itemId, use.before),
                                   1,
                                   "material");
                    }
                    else if (use.from == SynthPlace::Trove)
                    {
                        mustAffect(left == 0 ? db::preparedStmt("DELETE FROM warehouse_item WHERE id = ? AND accid = ? AND owner = ? AND itemid = ? AND quantity = ?", use.row, view.accid, view.owner, use.itemId, use.before)
                                             : db::preparedStmt("UPDATE warehouse_item SET quantity = ? WHERE id = ? AND accid = ? AND owner = ? AND itemid = ? AND quantity = ?", left, use.row, view.accid, view.owner, use.itemId, use.before),
                                   1,
                                   "material");
                        if (mergeAvailable) // the record of a stored stack that changed, as Merge Stacks and cfill keep it
                        {
                            mustAffect(db::preparedStmt("INSERT INTO warehouse_merge (accid, reqid, item_row, itemid, qty_before, qty_after, from_charid_before, stored_at_before) "
                                                        "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                                                        view.accid,
                                                        *reqid,
                                                        use.row,
                                                        use.itemId,
                                                        use.before,
                                                        left,
                                                        use.fromChar,
                                                        use.storedAt),
                                       1,
                                       "material record");
                        }
                    }
                    else
                    {
                        const auto slot = static_cast<uint8>(use.row);
                        mustAffect(left == 0 ? db::preparedStmt("DELETE FROM char_inventory WHERE charid = ? AND location = 0 AND slot = ? AND itemId = ? AND quantity = ?", PChar->id, slot, use.itemId, use.before)
                                             : db::preparedStmt("UPDATE char_inventory SET quantity = ? WHERE charid = ? AND location = 0 AND slot = ? AND itemId = ? AND quantity = ?", left, PChar->id, slot, use.itemId, use.before),
                                   1,
                                   "material");
                    }
                }

                XITROVE_FAULT(4, "result");
                uint32 rowId = 0;
                if (*outcome > 0 && madePlace == SynthPlace::Craft)
                {
                    addCraft(view, madeId, madeQty);
                    rowId = madeId;
                }
                else if (*outcome > 0 && madePlace == SynthPlace::Trove)
                {
                    const auto size = PMade->getStackSize();
                    uint32     left = madeQty;
                    if (mergeableItem(PMade.get()))
                    {
                        const auto part = must(db::preparedStmt("SELECT id, quantity, signature, extra FROM warehouse_item WHERE accid = ? AND owner = ? AND itemid = ? AND quantity + ? <= ? ORDER BY id FOR UPDATE",
                                                                view.accid,
                                                                view.owner,
                                                                madeId,
                                                                left,
                                                                size),
                                               "result stack");
                        while (rowId == 0 && part->next())
                        {
                            const auto bytes = blobToExtra(rawExtraOf(part));
                            if (part->get<std::string>("signature").empty() && bytes && plainBytes(bytes->data()))
                            {
                                rowId = part->get<uint32>("id");
                            }
                        }
                    }
                    if (rowId != 0)
                    {
                        mustAffect(db::preparedStmt("UPDATE warehouse_item SET quantity = quantity + ? WHERE id = ? AND accid = ?", left, rowId, view.accid), 1, "result add");
                        left = 0;
                    }
                    while (left > 0)
                    {
                        const auto n = std::min<uint32>(left, size);
                        mustAffect(db::preparedStmt("INSERT INTO warehouse_item (accid, owner, itemid, quantity, signature, extra, from_charid) VALUES (?, ?, ?, ?, '', ?, ?)",
                                                    view.accid,
                                                    view.owner,
                                                    madeId,
                                                    n,
                                                    madeExtra,
                                                    PChar->id),
                                   1,
                                   "result insert");
                        const auto id = must(db::preparedStmt("SELECT LAST_INSERT_ID() AS id"), "result id");
                        if (!id->next())
                        {
                            throw StatementFailed("no item id");
                        }
                        rowId = id->get<uint32>("id");
                        left -= n;
                    }
                }
                else if (toInventory && targetBefore > 0)
                {
                    mustAffect(db::preparedStmt("UPDATE char_inventory SET quantity = ? WHERE charid = ? AND location = 0 AND slot = ? AND itemId = ? AND quantity = ?",
                                                targetBefore + madeQty,
                                                PChar->id,
                                                target,
                                                madeId,
                                                targetBefore),
                               1,
                               "result add");
                }
                else if (toInventory)
                {
                    const auto inserted = db::preparedStmt("INSERT INTO char_inventory (charid, location, slot, itemId, quantity, signature, extra) VALUES (?, 0, ?, ?, ?, '', ?)",
                                                           PChar->id,
                                                           target,
                                                           madeId,
                                                           madeQty,
                                                           madeExtra);
                    if (!inserted || inserted->rowsAffected() != 1)
                    {
                        throw Refusal("sync"); // (a row already in that slot: the database and memory disagree)
                    }
                }

                XITROVE_FAULT(5, "generation");
                if (touchesBag)
                {
                    gen = bumpGeneration(view.accid, PChar->id);
                }

                XITROVE_FAULT(6, "revision");
                const auto  rev   = bumpRevision(view.accid);
                const uint8 slot  = toInventory ? target : 0;
                const auto* where = *outcome == 0 ? "-" : madePlace == SynthPlace::Craft ? "c" : madePlace == SynthPlace::Trove ? "t" : "i";
                result            = fmt::format("row={}|slot={}|qty={}|left=0|rev={}|out={}|item={}|at={}|lost={}", rowId, slot, madeQty, rev, outcomeNames[*outcome], madeId, where, lostText.empty() ? "-" : lostText);

                XITROVE_FAULT(7, "witness");
                mustAffect(db::preparedStmt("INSERT INTO warehouse_log (accid, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, signature, extra, gen, rev) "
                                            "VALUES (?, ?, ?, 'synth', ?, ?, ?, ?, ?, ?, '', ?, ?, ?)",
                                            view.accid,
                                            PChar->id,
                                            *reqid,
                                            params,
                                            result,
                                            rowId,
                                            slot,
                                            madeId,
                                            madeQty,
                                            madeExtra,
                                            gen,
                                            rev),
                           1,
                           "witness");
                XITROVE_FAULT(8, "before commit");
            },
            true);
    }
    catch (const ReplayFound&)
    {
        release();
        ensureNoOpenTransaction(PChar);
        const auto logged = findRequest(view.accid, *reqid);
        return logged && logged->found ? answerEarlier(*logged, params) : refuse("busy");
    }
    catch (const Refusal& refusal)
    {
        release();
        ensureNoOpenTransaction(PChar);
        if (fenceIssue)
        {
            persistLock(view.accid, fenceIssue->state, fenceIssue->detail);
        }
        return refuse(refusal.code);
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] craft {} by {} failed: {}", *reqid, PChar->getName(), e.what());
        release();
        ensureNoOpenTransaction(PChar);
        return refuse("db");
    }

    if (const auto code = settleStored(PChar, settled, view.accid, *reqid, params, "craft"); !code.empty())
    {
        release();
        return refuse(code);
    }

    // known committed: the inventory follows, with no further database write
    if (touchesBag)
    {
#ifdef XITROVE_TEST_HOOKS
        if (faultIs("memory-fail"))
        {
            release();
            failClosed(PChar, fmt::format("craft {} committed but memory could not follow (injected)", *reqid));
            return refuse("halted");
        }
#endif
        bool follows = !claim || claim->commit();
        for (const auto& use : uses)
        {
            const auto slot = static_cast<uint8>(use.row);
            if (!follows || use.from != SynthPlace::Inventory)
            {
                continue;
            }
            if (PInventory->GetItem(slot) != use.PItem)
            {
                follows = false;
            }
            else if (use.qty < use.before)
            {
                use.PItem->setQuantity(use.before - use.qty);
                PChar->pushPacket<GP_SERV_COMMAND_ITEM_NUM>(xi::Container::Inventory, slot, use.before - use.qty);
            }
            else
            {
                auto removed = PInventory->RemoveItem(slot);
                PChar->pushPacket<GP_SERV_COMMAND_ITEM_ATTR>(nullptr, xi::Container::Inventory, slot);
            }
        }
        if (follows && toInventory)
        {
            if (targetBefore > 0)
            {
                PInventory->GetItem(target)->setQuantity(targetBefore + madeQty);
                PChar->pushPacket<GP_SERV_COMMAND_ITEM_NUM>(xi::Container::Inventory, target, targetBefore + madeQty);
            }
            else if (PInventory->GetItem(target) != nullptr || PInventory->InsertItem(std::move(PMade), target) != target)
            {
                follows = false;
            }
            else
            {
                PChar->pushPacket<GP_SERV_COMMAND_ITEM_ATTR>(PInventory->GetItem(target), xi::Container::Inventory, target);
            }
        }
        if (!follows)
        {
            failClosed(PChar, fmt::format("craft {} committed but the inventory could not follow", *reqid));
            return refuse("halted");
        }
        PChar->pushPacket<GP_SERV_COMMAND_ITEM_SAME>(PChar);
        PChar->updateCharVarCache(GenVar, static_cast<int32>(gen));
#ifdef XITROVE_TEST_HOOKS
        ++testHooks.memoryApplies;
#endif
    }

    sol::table out  = resultTable(result);
    sol::table used = ::lua.create_table();
    for (const auto& use : uses)
    {
        sol::table one = ::lua.create_table();
        one["from"]    = use.from == SynthPlace::Craft ? "c" : use.from == SynthPlace::Trove ? "t" : "i";
        one["itemId"]  = use.itemId;
        one["qty"]     = use.qty;
        used.add(one);
    }
    out["ok"]     = true;
    out["code"]   = "ok";
    out["op"]     = "synth";
    out["replay"] = false;
    out["used"]   = used;
    return out;
}

// Runs an API function so no C++ exception ever escapes into Lua.
auto guarded(const std::function<sol::table()>& fn) -> sol::table
{
    try
    {
        return fn();
    }
    catch (const std::exception& e)
    {
        ShowErrorFmt("[XITrove] internal error: {}", e.what());
        return refuse("internal");
    }
}

// The i-th Lua argument after the player, or nil when it was not given (it is then refused as "badreq").
auto arg(const sol::variadic_args& va, std::size_t i) -> sol::object
{
    if (i >= va.size())
    {
        return sol::lua_nil;
    }
    return va[i];
}

// ---------------------------------------------------------------------------------------------------------------------
// Start-up checks
// ---------------------------------------------------------------------------------------------------------------------

// Every table a transfer writes must be transactional, or one statement could stay behind after a rollback.
auto checkEngines(const std::vector<std::string>& tables, std::string& problem) -> bool
{
    for (const auto& table : tables)
    {
        const auto rset = db::preparedStmt("SELECT ENGINE AS engine FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?", table);
        if (!rset)
        {
            problem = "could not read the engine of " + table;
            return false;
        }
        if (!rset->next())
        {
            problem = "table " + table + " is missing (modules/custom/sql/xitrove.sql not imported?)";
            return false;
        }
        if (rset->get<std::string>("engine") != "InnoDB")
        {
            problem = "table " + table + " is " + rset->get<std::string>("engine") + ", not InnoDB";
            return false;
        }
    }
    return true;
}

const std::vector<std::string> TransferTables = { "char_inventory", "char_vars", "accounts", "chars",
                                                  "warehouse_account", "warehouse_item", "warehouse_char", "warehouse_log" };
const std::vector<std::string> RecruitTables  = { "char_equip", "char_storage", "accounts_sessions" };

#ifdef XITROVE_TEST_HOOKS
// ---------------------------------------------------------------------------------------------------------------------
// Test-only API (xi_test binary only)
// ---------------------------------------------------------------------------------------------------------------------

std::thread holderThread; // holdAccount's second connection

auto testRows(const std::unique_ptr<db::ResultSet>& rset, const std::vector<std::string>& numeric, const std::vector<std::string>& text,
              const std::vector<std::string>& blobs) -> sol::table
{
    sol::table rows = ::lua.create_table();
    int        n    = 0;
    if (!rset)
    {
        return rows;
    }
    while (rset->next())
    {
        sol::table row = ::lua.create_table();
        for (const auto& key : numeric)
        {
            row[key] = rset->isNull(key) ? sol::object(sol::lua_nil) : sol::make_object(::lua, static_cast<double>(rset->get<int64>(key)));
        }
        for (const auto& key : text)
        {
            row[key] = rset->isNull(key) ? sol::object(sol::lua_nil) : sol::make_object(::lua, rset->get<std::string>(key));
        }
        for (const auto& key : blobs)
        {
            const auto bytes = rset->getBlobBytes(key);
            row[key]         = toHex(reinterpret_cast<const uint8*>(bytes.data()), bytes.size());
        }
        rows[++n] = row;
    }
    return rows;
}

void registerTestApi()
{
    auto t = ::lua.create_named_table("XiTroveTest");

    t["setFault"] = [](const std::string& name, sol::optional<int> step)
    {
        testHooks.fault     = name;
        testHooks.faultStep = step.value_or(0);
    };
    t["clearFault"] = []()
    {
        testHooks.fault.clear();
        testHooks.faultStep = 0;
    };
    t["reset"] = []()
    {
        testHooks = TestHooks{};
    };
    t["halted"] = []()
    {
        return testHooks.halted;
    };
    t["haltReason"] = []()
    {
        return testHooks.haltReason;
    };
    t["counters"] = []()
    {
        sol::table out        = ::lua.create_table();
        out["memoryApplies"]  = testHooks.memoryApplies;
        out["resolves"]       = testHooks.resolves;
        out["lastResolution"] = testHooks.lastResolution;
        return out;
    };
    t["setRankCapacity"] = [](bool on)
    {
        testHooks.rankCapacity = on;
    };
    t["rankReached"] = [](uint32 accid) -> uint32
    {
        const auto rset = db::preparedStmt("SELECT rank_reached FROM warehouse_account WHERE accid = ?", accid);
        return rset && rset->next() ? rset->get<uint32>("rank_reached") : 0;
    };
    t["allowTestAccounts"] = [](bool allow)
    {
        testHooks.allowTestAccounts = allow;
    };
    t["setEnabled"] = [](bool enabled)
    {
        // as OnInit does when the setting is on: a world that is switched on has an epoch
        std::string problem;
        moduleEnabled = enabled && ensureEpoch() && ensureOwnerColumn(problem) && ensureRankColumn(problem);
        mergeAvailable = moduleEnabled && checkEngines({ "warehouse_merge" }, problem);
        bagsAvailable  = moduleEnabled && checkEngines({ "warehouse_squad_item" }, problem);
        recruitsAvailable = bagsAvailable && checkEngines(RecruitTables, problem);
        craftAvailable    = moduleEnabled && ensureCraftTable() && checkEngines({ "warehouse_craft" }, problem);
        loadCraftItems();
        if (craftAvailable && synthTable.empty()) // (a world that started with the setting off has not read the recipes)
        {
            loadSynthTable();
        }
        stockCache.clear();
        dropFull.clear();
    };
    // (2026-12-18) a drop, as the treasure pool asks for it
    t["dropWants"] = [](CLuaBaseEntity* player, uint16 itemId)
    {
        return dropstore::Wants(toChar(player), itemId);
    };
    t["dropTake"] = [](CLuaBaseEntity* player, uint16 itemId)
    {
        return dropstore::Take(toChar(player), itemId);
    };
    // (2026-12-11) recruits' bags: a bot player's character for a test (the disposable test database only), offline,
    // with the default containers of a new character. -> its character id
    t["makeRecruit"] = [](const std::string& name) -> uint32
    {
        const auto next = db::preparedStmt("SELECT COALESCE(MAX(charid), 0) + 1 AS id FROM chars");
        if (!next || !next->next())
        {
            return 0;
        }
        const auto charid = next->get<uint32>("id");
        const auto accid  = BotAccountBase + 900000 + (charid % 90000);
        if (!db::preparedStmt("INSERT INTO chars (charid, accid, charname, pos_zone, nation) VALUES (?, ?, ?, 0, 0)", charid, accid, name))
        {
            return 0;
        }
        db::preparedStmt("INSERT INTO char_storage (charid) VALUES (?) ON DUPLICATE KEY UPDATE charid = charid", charid);
        db::preparedStmt("DELETE FROM char_inventory WHERE charid = ?", charid);
        db::preparedStmt("INSERT INTO char_inventory (charid) VALUES (?)", charid); // (its gil row)
        return charid;
    };
    t["setRecruitStorage"] = [](uint32 charid, uint32 inventory, uint32 wardrobes)
    {
        db::preparedStmt("UPDATE char_storage SET inventory = ?, wardrobe = ?, wardrobe2 = ?, wardrobe3 = ?, wardrobe4 = ?, wardrobe5 = ?, wardrobe6 = ?, wardrobe7 = ? WHERE charid = ?",
                         inventory, wardrobes, wardrobes, wardrobes, wardrobes, wardrobes, wardrobes, wardrobes, charid);
    };
    t["recruitStorage"] = [](uint32 charid) -> uint32
    {
        const auto rset = db::preparedStmt("SELECT inventory FROM char_storage WHERE charid = ?", charid);
        return rset && rset->next() ? rset->get<uint32>("inventory") : 0;
    };
    // a session row, as a logged-in bot player has (bots.cpp upsertSessionRow); false removes it
    // (2026-12-21) a character in the world made a bot player's (its account in the bots' range), as a called recruit is;
    // accid given: put back. -> the account it had
    t["asRecruit"] = [](uint32 charid, sol::optional<uint32> accid) -> uint32
    {
        const auto old = db::preparedStmt("SELECT accid FROM chars WHERE charid = ?", charid);
        if (!old || !old->next())
        {
            return 0;
        }
        const auto had = old->get<uint32>("accid");
        db::preparedStmt("UPDATE chars SET accid = ? WHERE charid = ?", accid.value_or(BotAccountBase + 950000 + (charid % 40000)), charid);
        return had;
    };
    t["setRecruitOnline"] = [](uint32 charid, bool online)
    {
        if (online)
        {
            db::preparedStmt("INSERT INTO accounts_sessions (accid, charid) SELECT accid, charid FROM chars WHERE charid = ?", charid);
        }
        else
        {
            db::preparedStmt("DELETE FROM accounts_sessions WHERE charid = ?", charid);
        }
    };
    t["putRecruitItem"] = [](uint32 charid, uint32 location, uint32 slot, uint32 itemId, uint32 qty, sol::optional<std::string> signature)
    {
        Extra extra{};
        return db::preparedStmt("INSERT INTO char_inventory (charid, location, slot, itemId, quantity, signature, extra) VALUES (?, ?, ?, ?, ?, ?, ?)",
                                charid, location, slot, itemId, qty, signature.value_or(""), extra) != nullptr;
    };
    t["equipRecruit"] = [](uint32 charid, uint32 equipSlot, uint32 location, uint32 slot)
    {
        db::preparedStmt("REPLACE INTO char_equip (charid, slotid, equipslotid, containerid) VALUES (?, ?, ?, ?)", charid, slot, equipSlot, location);
    };
    t["recruitEquipRows"] = [](uint32 charid)
    {
        auto rset = db::preparedStmt("SELECT slotid, equipslotid, containerid FROM char_equip WHERE charid = ? ORDER BY equipslotid", charid);
        return testRows(rset, { "slotid", "equipslotid", "containerid" }, {}, {});
    };
    t["cleanRecruit"] = [](uint32 charid)
    {
        db::preparedStmt("DELETE FROM accounts_sessions WHERE charid = ?", charid);
        db::preparedStmt("DELETE FROM char_equip WHERE charid = ?", charid);
        db::preparedStmt("DELETE FROM char_inventory WHERE charid = ?", charid);
        db::preparedStmt("DELETE FROM char_storage WHERE charid = ?", charid);
        db::preparedStmt("DELETE FROM chars WHERE charid = ?", charid);
    };
    t["setBagsAvailable"] = [](sol::optional<bool> available)
    {
        // nil: as OnInit decides it (is the table there and InnoDB); true / false: as given
        std::string problem;
        bagsAvailable = available ? *available : checkEngines({ "warehouse_squad_item" }, problem);
        recruitsAvailable = bagsAvailable && checkEngines(RecruitTables, problem); // (2026-12-11: the recruits' bags go with them)
        stockCache.clear();
        return bagsAvailable;
    };
    t["bagRows"] = [](uint32 accid)
    {
        auto rset = db::preparedStmt("SELECT id, accid, owner_charid, mate_id, itemid, quantity, signature, extra, from_charid FROM warehouse_squad_item WHERE accid = ? ORDER BY id", accid);
        return testRows(rset, { "id", "accid", "owner_charid", "mate_id", "itemid", "quantity", "from_charid" }, { "signature" }, { "extra" });
    };
    // (2026-12-18) the craft storage of an account
    t["craftRows"] = [](uint32 accid)
    {
        auto rset = db::preparedStmt("SELECT accid, itemid, quantity, owner FROM warehouse_craft WHERE accid = ? ORDER BY owner, itemid", accid);
        return testRows(rset, { "accid", "itemid", "quantity" }, { "owner" }, {});
    };
    // a character's listings on the auction house, and their removal
    t["auctionRows"] = [](uint32 charid)
    {
        auto rset = db::preparedStmt("SELECT itemid, stack, seller, price, seller_name FROM auction_house WHERE seller = ? ORDER BY id", charid);
        return testRows(rset, { "itemid", "stack", "seller", "price" }, { "seller_name" }, {});
    };
    t["cleanAuction"] = [](uint32 charid)
    {
        db::preparedStmt("DELETE FROM auction_house WHERE seller = ?", charid);
    };
    t["setCraftRow"] = [](uint32 accid, uint16 itemid, uint32 quantity)
    {
        return db::preparedStmt("REPLACE INTO warehouse_craft (accid, owner, itemid, quantity) VALUES (?, '', ?, ?)", accid, itemid, quantity) != nullptr;
    };
    t["setCraftAvailable"] = [](sol::optional<bool> available)
    {
        // nil: as OnInit decides it (is the table there and InnoDB); true / false: as given
        std::string problem;
        craftAvailable = available ? *available : checkEngines({ "warehouse_craft" }, problem);
        return craftAvailable;
    };
    // a squad mate of a test character (the disposable test database only): its id
    t["makeMate"] = [](uint32 charid, uint32 slot) -> uint32
    {
        db::preparedStmt("INSERT INTO squad_mate (charid, slot, name) VALUES (?, ?, 'Testmate') ON DUPLICATE KEY UPDATE name = 'Testmate'", charid, slot);
        const auto rset = db::preparedStmt("SELECT id FROM squad_mate WHERE charid = ? AND slot = ?", charid, slot);
        return rset && rset->next() ? rset->get<uint32>("id") : 0;
    };
    // one mate removed without its bag being looked at (as a tool outside the game would)
    t["deleteMate"] = [](uint32 mate)
    {
        db::preparedStmt("DELETE FROM squad_mate WHERE id = ?", mate);
        stockCache.clear();
    };
    t["cleanMates"] = [](uint32 charid)
    {
        db::preparedStmt("DELETE FROM squad_mate WHERE charid = ?", charid);
        stockCache.clear();
    };
    t["enabled"] = []()
    {
        return moduleEnabled;
    };
    t["fingerprint"] = [](uint16 itemId, uint32 quantity, const std::string& signature, const std::string& extraHex)
    {
        Extra extra{};
        for (std::size_t i = 0; i < ExtraSize && i * 2 + 1 < extraHex.size(); ++i)
        {
            extra[i] = static_cast<uint8>(std::stoul(extraHex.substr(i * 2, 2), nullptr, 16));
        }
        return fingerprint(itemId, quantity, signature, extra.data());
    };

    // database fixtures (the disposable test database only)
    t["inventoryRows"] = [](uint32 charid)
    {
        auto rset = db::preparedStmt("SELECT location, slot, itemId, quantity, bazaar, signature, extra FROM char_inventory WHERE charid = ? ORDER BY location, slot", charid);
        return testRows(rset, { "location", "slot", "itemId", "quantity", "bazaar" }, { "signature" }, { "extra" });
    };
    t["troveRows"] = [](uint32 accid)
    {
        auto rset = db::preparedStmt("SELECT id, accid, itemid, quantity, signature, extra, from_charid FROM warehouse_item WHERE accid = ? ORDER BY id", accid);
        return testRows(rset, { "id", "accid", "itemid", "quantity", "from_charid" }, { "signature" }, { "extra" });
    };
    t["logRows"] = [](uint32 accid)
    {
        auto rset = db::preparedStmt("SELECT id, actor_charid, reqid, op, params, result, item_row, inv_slot, itemid, quantity, gen, rev FROM warehouse_log WHERE accid = ? ORDER BY id", accid);
        return testRows(rset, { "id", "actor_charid", "item_row", "inv_slot", "itemid", "quantity", "gen", "rev" }, { "reqid", "op", "params", "result" }, {});
    };
    t["mergeRows"] = [](uint32 accid)
    {
        auto rset = db::preparedStmt("SELECT accid, reqid, item_row, itemid, qty_before, qty_after, from_charid_before, CAST(stored_at_before AS CHAR) AS stored_at_before "
                                     "FROM warehouse_merge WHERE accid = ? ORDER BY reqid, item_row",
                                     accid);
        return testRows(rset, { "accid", "item_row", "itemid", "qty_before", "qty_after", "from_charid_before" }, { "reqid", "stored_at_before" }, {});
    };
    t["setMergeAvailable"] = [](sol::optional<bool> available)
    {
        // nil: as OnInit decides it (is the table there and InnoDB); true / false: as given
        std::string problem;
        mergeAvailable = available ? *available : checkEngines({ "warehouse_merge" }, problem);
        return mergeAvailable;
    };
    t["accountRow"] = [](uint32 accid)
    {
        auto rset = db::preparedStmt("SELECT accid, owner_login, capacity, rev, lock_state, lock_detail FROM warehouse_account WHERE accid = ?", accid);
        return testRows(rset, { "accid", "capacity", "rev" }, { "owner_login", "lock_state", "lock_detail" }, {});
    };
    t["fenceRows"] = [](uint32 accid)
    {
        auto rset = db::preparedStmt("SELECT wc.charid, wc.gen, cv.value FROM warehouse_char wc LEFT JOIN char_vars cv ON cv.charid = wc.charid AND cv.varname = '[WH]gen' WHERE wc.accid = ? ORDER BY wc.charid", accid);
        return testRows(rset, { "charid", "gen", "value" }, {}, {});
    };
    t["charVarDb"] = [](uint32 charid, const std::string& name) -> sol::object
    {
        auto rset = db::preparedStmt("SELECT value FROM char_vars WHERE charid = ? AND varname = ?", charid, name);
        if (rset && rset->next())
        {
            return sol::make_object(::lua, rset->get<int32>("value"));
        }
        return sol::lua_nil;
    };
    t["setCharVarDb"] = [](uint32 charid, const std::string& name, sol::optional<int32> value)
    {
        if (value)
        {
            return db::preparedStmt("REPLACE INTO char_vars (charid, varname, value, expiry) VALUES (?, ?, ?, 0)", charid, name, *value) != nullptr;
        }
        return db::preparedStmt("DELETE FROM char_vars WHERE charid = ? AND varname = ?", charid, name) != nullptr;
    };
    t["moveCharToAccount"] = [](uint32 charid, uint32 accid)
    {
        return db::preparedStmt("UPDATE chars SET accid = ? WHERE charid = ?", accid, charid) != nullptr;
    };
    t["deleteChar"] = [](uint32 charid)
    {
        return db::preparedStmt("DELETE FROM chars WHERE charid = ?", charid) != nullptr;
    };
    t["setAccountCreated"] = [](uint32 accid, const std::string& when)
    {
        return db::preparedStmt("UPDATE accounts SET timecreate = ? WHERE id = ?", when, accid) != nullptr;
    };
    t["setAccountLogin"] = [](uint32 accid, const std::string& login)
    {
        return db::preparedStmt("UPDATE accounts SET login = ? WHERE id = ?", login, accid) != nullptr;
    };
    t["setAccountStatus"] = [](uint32 accid, uint32 status)
    {
        return db::preparedStmt("UPDATE accounts SET status = ? WHERE id = ?", status, accid) != nullptr;
    };
    t["recreateAccount"] = [](uint32 accid, const std::string& login, const std::string& when)
    {
        // the account is deleted (its characters with it, by the account_delete trigger) and the id handed out again
        db::preparedStmt("DELETE FROM accounts WHERE id = ?", accid);
        return db::preparedStmt("INSERT INTO accounts (id, login, password, timecreate, status, priv) VALUES (?, ?, 'x', ?, 1, 1)", accid, login, when) != nullptr;
    };
    t["deleteAccount"] = [](uint32 accid)
    {
        return db::preparedStmt("DELETE FROM accounts WHERE id = ?", accid) != nullptr;
    };
    // a stored row's extra data damaged on purpose: `hex` = any number of bytes, nil = SQL NULL
    t["setTroveRowExtraRaw"] = [](uint32 rowId, sol::optional<std::string> hex)
    {
        if (!hex)
        {
            return db::preparedStmt("UPDATE warehouse_item SET extra = NULL WHERE id = ?", rowId) != nullptr;
        }
        // UNHEX of a bound string: the binder has no variable-length blob type
        return db::preparedStmt("UPDATE warehouse_item SET extra = UNHEX(?) WHERE id = ?", *hex, rowId) != nullptr;
    };
    // the signature as an item's Lua exdata path leaves it: changed in memory (m_extra) and marked dirty, the
    // char_inventory.signature column untouched
    t["setMemorySignature"] = [](CLuaBaseEntity* player, uint8 slot, const std::string& signature)
    {
        auto* PChar = toChar(player);
        auto* PItem = PChar ? PChar->getStorage(xi::Container::Inventory)->GetItem(slot) : nullptr;
        if (!PItem)
        {
            return false;
        }
        PItem->setSignature(signature);
        PItem->setDirty(true);
        return true;
    };
    // a transaction opened / rolled back by hand on the main thread's session (to prove the probe below sees one)
    t["rawStart"] = []()
    {
        return db::preparedStmt("START TRANSACTION") != nullptr;
    };
    t["rawRollback"] = []()
    {
        return db::preparedStmt("ROLLBACK") != nullptr;
    };
    // Is a transaction open on the main thread's session? @@in_transaction is the server's own answer.
    t["sessionInTransaction"] = []() -> sol::object
    {
        auto rset = db::preparedStmt("SELECT @@in_transaction AS intx");
        if (rset && rset->next())
        {
            return sol::make_object(::lua, rset->get<uint32>("intx") != 0);
        }
        return sol::lua_nil;
    };
    // Where tests may write their own files: the XITROVE_TEST_DIR environment variable, else the system temp folder.
    t["scratchDir"] = []() -> std::string
    {
        std::string dir;
        if (const char* configured = std::getenv("XITROVE_TEST_DIR"); configured != nullptr && *configured != '\0')
        {
            dir = configured;
        }
        else
        {
            std::error_code ec;
            dir = std::filesystem::temp_directory_path(ec).generic_string();
            if (ec || dir.empty())
            {
                dir = ".";
            }
        }
        std::replace(dir.begin(), dir.end(), '\\', '/');
        while (dir.size() > 1 && dir.back() == '/')
        {
            dir.pop_back();
        }
        return dir;
    };
    t["setCapacity"] = [](uint32 accid, uint32 capacity)
    {
        return db::preparedStmt("UPDATE warehouse_account SET capacity = ? WHERE accid = ?", capacity, accid) != nullptr;
    };
    t["clearLock"] = [](uint32 accid)
    {
        return db::preparedStmt("UPDATE warehouse_account SET lock_state = '', lock_detail = '', locked_at = NULL WHERE accid = ?", accid) != nullptr;
    };
    t["setFenceGen"] = [](uint32 accid, uint32 charid, uint32 gen)
    {
        return db::preparedStmt("UPDATE warehouse_char SET gen = ? WHERE accid = ? AND charid = ?", gen, accid, charid) != nullptr;
    };
    // the fence row as if an earlier character with this id had made it (another creation time)
    t["setFenceCreated"] = [](uint32 accid, uint32 charid, const std::string& when)
    {
        return db::preparedStmt("UPDATE warehouse_char SET char_created = ? WHERE accid = ? AND charid = ?", when, accid, charid) != nullptr;
    };
    // a stack straight into a squad mate's bag (plain: no signature, no own data)
    t["insertBagRow"] = [](uint32 accid, uint32 charid, uint32 mate, uint16 itemid, uint32 quantity)
    {
        Extra extra{};
        db::preparedStmt("INSERT INTO warehouse_squad_item (accid, owner_charid, mate_id, itemid, quantity, signature, extra, from_charid) VALUES (?, ?, ?, ?, ?, '', ?, ?)",
                         accid,
                         charid,
                         mate,
                         itemid,
                         quantity,
                         extra,
                         charid);
        stockCache.clear();
        auto rset = db::preparedStmt("SELECT LAST_INSERT_ID() AS id");
        return (rset && rset->next()) ? rset->get<uint32>("id") : 0U;
    };
    t["insertTroveRow"] =[](uint32 accid, uint16 itemid, uint32 quantity, const std::string& signature, uint32 fromChar)
    {
        Extra extra{};
        db::preparedStmt("INSERT INTO warehouse_item (accid, itemid, quantity, signature, extra, from_charid) VALUES (?, ?, ?, ?, ?, ?)", accid, itemid, quantity, signature, extra, fromChar);
        auto rset = db::preparedStmt("SELECT LAST_INSERT_ID() AS id");
        return (rset && rset->next()) ? rset->get<uint32>("id") : 0U;
    };
    t["setTroveRowItem"] = [](uint32 rowId, uint16 itemid)
    {
        return db::preparedStmt("UPDATE warehouse_item SET itemid = ? WHERE id = ?", itemid, rowId) != nullptr;
    };
    t["setInventoryExtraDb"] = [](uint32 charid, uint8 slot, const std::string& extraHex)
    {
        Extra extra{};
        for (std::size_t i = 0; i < ExtraSize && i * 2 + 1 < extraHex.size(); ++i)
        {
            extra[i] = static_cast<uint8>(std::stoul(extraHex.substr(i * 2, 2), nullptr, 16));
        }
        return db::preparedStmt("UPDATE char_inventory SET extra = ? WHERE charid = ? AND location = 0 AND slot = ?", extra, charid, slot) != nullptr;
    };
    t["deleteInventoryRowDb"] = [](uint32 charid, uint8 slot)
    {
        return db::preparedStmt("DELETE FROM char_inventory WHERE charid = ? AND location = 0 AND slot = ?", charid, slot) != nullptr;
    };
    t["insertInventoryRowDb"] = [](uint32 charid, uint8 slot, uint16 itemid, uint32 quantity)
    {
        Extra extra{};
        return db::preparedStmt("INSERT INTO char_inventory (charid, location, slot, itemId, quantity, signature, extra) VALUES (?, 0, ?, ?, ?, '', ?)", charid, slot, itemid, quantity, extra) != nullptr;
    };
    // (2026-12-10) a plain stack into a container (Mog Satchel 5, Sack 6, Case 7), the way the game adds one: memory
    // and its char_inventory row. -> the slot, or 0
    t["addToContainer"] = [](CLuaBaseEntity* player, uint8 container, uint16 itemId, uint32 quantity) -> uint32
    {
        auto* PChar = toChar(player);
        if (!PChar)
        {
            return 0U;
        }
        auto tx = ItemClaimTransaction::start(PChar);
        if (!tx)
        {
            return 0U;
        }
        const auto slot = tx->give(static_cast<xi::Container>(container), itemId, quantity, Silence(true));
        if (!slot || !tx->commit())
        {
            return 0U;
        }
        return *slot;
    };
    // what memory holds in a slot of any container: { itemId, qty } or nil
    t["containerItem"] = [](CLuaBaseEntity* player, uint8 container, uint8 slot) -> sol::object
    {
        auto* PChar      = toChar(player);
        auto* PContainer = PChar ? PChar->getStorage(static_cast<xi::Container>(container)) : nullptr;
        auto* PItem      = PContainer ? PContainer->GetItem(slot) : nullptr;
        if (!PItem)
        {
            return sol::lua_nil;
        }
        sol::table out = ::lua.create_table();
        out["itemId"]  = PItem->getID();
        out["qty"]     = PItem->getQuantity();
        return out;
    };
    // the in-memory item's extra bytes, without the database (a "dirty" item whose flush is still to come)
    t["setMemoryExtra"] = [](CLuaBaseEntity* player, uint8 slot, const std::string& extraHex, bool dirty)
    {
        auto* PChar = toChar(player);
        auto* PItem = PChar ? PChar->getStorage(xi::Container::Inventory)->GetItem(slot) : nullptr;
        if (!PItem)
        {
            return false;
        }
        for (std::size_t i = 0; i < ExtraSize && i * 2 + 1 < extraHex.size(); ++i)
        {
            PItem->m_extra[i] = static_cast<uint8>(std::stoul(extraHex.substr(i * 2, 2), nullptr, 16));
        }
        PItem->setDirty(dirty);
        return true;
    };
    // a charged item as if used `secondsAgo` seconds ago with `charges` left (memory only, marked dirty like a real use)
    t["setUsable"] = [](CLuaBaseEntity* player, uint8 slot, uint8 charges, uint32 secondsAgo)
    {
        auto* PChar   = toChar(player);
        auto* PItem   = PChar ? PChar->getStorage(xi::Container::Inventory)->GetItem(slot) : nullptr;
        auto* PUsable = dynamic_cast<CItemUsable*>(PItem);
        if (!PUsable)
        {
            return false;
        }
        PUsable->setCurrentCharges(charges);
        PUsable->setLastUseTime(timer::now() - std::chrono::seconds(secondsAgo));
        PUsable->setDirty(true);
        return true;
    };
    t["memoryItem"] = [](CLuaBaseEntity* player, uint8 slot) -> sol::object
    {
        auto* PChar = toChar(player);
        auto* PItem = PChar ? PChar->getStorage(xi::Container::Inventory)->GetItem(slot) : nullptr;
        if (!PItem)
        {
            return sol::lua_nil;
        }
        sol::table out   = ::lua.create_table();
        out["itemId"]    = PItem->getID();
        out["qty"]       = PItem->getQuantity();
        out["signature"] = PItem->getSignature();
        out["extra"]     = toHex(PItem->m_extra, ExtraSize);
        out["state"]     = static_cast<int>(PItem->state());
        out["subAugmented"] = PItem->isSubType(ITEM_AUGMENTED);
        out["dirty"]     = PItem->isDirty();
        if (auto* PUsable = dynamic_cast<CItemUsable*>(PItem))
        {
            out["charges"]   = PUsable->getCurrentCharges();
            out["reuseLeft"] = static_cast<double>(std::chrono::duration_cast<std::chrono::seconds>(PUsable->getNextUseTime() - timer::now()).count());
            // absolute (server clock), so a comparison across a relog is not thrown off by the time a zone change skips
            out["nextUse"] = static_cast<double>(std::chrono::duration_cast<std::chrono::seconds>(PUsable->getNextUseTime().time_since_epoch()).count());
        }
        if (auto* PEquip = dynamic_cast<CItemEquipment*>(PItem))
        {
            sol::table mods = ::lua.create_table();
            int        n    = 0;
            for (const auto& mod : PEquip->modList)
            {
                sol::table m = ::lua.create_table();
                m["id"]      = static_cast<int>(mod.getModID());
                m["value"]   = mod.getModAmount();
                mods[++n]    = m;
            }
            out["mods"] = mods;
        }
        return out;
    };
    // Makes an online test character a character of `accid` (chars.accid and the live PChar->accid), without zoning:
    // the game allows one online character per account (accounts_sessions UNIQUE accid), so a second character of the
    // same account cannot really be online at once. This stands for "logged in later on that account".
    t["joinAccount"] = [](CLuaBaseEntity* player, uint32 accid)
    {
        auto* PChar = toChar(player);
        if (!PChar || !db::preparedStmt("UPDATE chars SET accid = ? WHERE charid = ?", accid, PChar->id))
        {
            return false;
        }
        PChar->accid = accid;
        return true;
    };
    t["accid"] = [](CLuaBaseEntity* player)
    {
        auto* PChar = toChar(player);
        return PChar ? PChar->accid : 0U;
    };
    t["charStatus"] = [](CLuaBaseEntity* player)
    {
        auto* PChar = toChar(player);
        return PChar ? static_cast<int>(PChar->status) : -1;
    };
    t["setTrial"] = [](CLuaBaseEntity* player, uint8 slot, uint16 trial)
    {
        auto* PChar  = toChar(player);
        auto* PEquip = PChar ? dynamic_cast<CItemEquipment*>(PChar->getStorage(xi::Container::Inventory)->GetItem(slot)) : nullptr;
        if (!PEquip)
        {
            return false;
        }
        PEquip->setTrialNumber(trial);
        return true;
    };
    // T1: the statements of one runTransaction share one connection: a row written inside is visible inside, invisible
    // to a second connection, and gone after ROLLBACK.
    t["connectionProbe"] = [](uint32 accid)
    {
        sol::table out = ::lua.create_table();
        bool       insideSeen = false;
        bool       otherSaw   = true;
        double     insideId   = 0;
        double     afterId    = 0;
        try
        {
            runTransaction(
                [&]
                {
                    auto idRow = must(db::preparedStmt("SELECT CONNECTION_ID() AS id"), "id");
                    insideId   = idRow->next() ? static_cast<double>(idRow->get<uint64>("id")) : -1;
                    must(db::preparedStmt("INSERT INTO warehouse_account (accid, owner_login, owner_created) VALUES (?, 'probe', NOW())", accid), "insert");
                    auto seen  = must(db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_account WHERE accid = ?", accid), "inside read");
                    insideSeen = seen->next() && seen->get<uint32>("n") == 1;

                    std::thread other(
                        [&]
                        {
                            auto rset = db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_account WHERE accid = ?", accid);
                            otherSaw  = rset && rset->next() && rset->get<uint32>("n") > 0;
                            db::clearStatementCache();
                        });
                    other.join();
                    throw StatementFailed("probe: roll back");
                });
        }
        catch (const StatementFailed&)
        {
        }
        auto idRow = db::preparedStmt("SELECT CONNECTION_ID() AS id");
        afterId    = (idRow && idRow->next()) ? static_cast<double>(idRow->get<uint64>("id")) : -1;
        auto left  = db::preparedStmt("SELECT COUNT(*) AS n FROM warehouse_account WHERE accid = ?", accid);

        out["insideSeen"]  = insideSeen;
        out["otherSaw"]    = otherSaw;
        out["sameSession"] = insideId == afterId && insideId > 0;
        out["afterRollback"] = (left && left->next()) ? static_cast<int>(left->get<uint32>("n")) : -1;
        return out;
    };
    // Capacity under concurrent access: another connection takes the account lock, adds `rows` stored stacks and
    // commits after `holdMs`. Returns once it holds the lock; joinHolder() waits for it.
    t["holdAccount"] = [](uint32 accid, uint32 rows, uint32 holdMs)
    {
        if (holderThread.joinable())
        {
            holderThread.join();
        }
        auto locked  = std::make_shared<std::atomic<bool>>(false);
        holderThread = std::thread(
            [accid, rows, holdMs, locked]
            {
                db::preparedStmt("START TRANSACTION");
                db::preparedStmt("SELECT rev FROM warehouse_account WHERE accid = ? FOR UPDATE", accid);
                *locked = true;
                for (uint32 i = 0; i < rows; ++i)
                {
                    Extra extra{};
                    db::preparedStmt("INSERT INTO warehouse_item (accid, itemid, quantity, signature, extra, from_charid) VALUES (?, 4096, 1, '', ?, 0)", accid, extra);
                }
                std::this_thread::sleep_for(std::chrono::milliseconds(holdMs));
                db::preparedStmt("COMMIT");
                db::clearStatementCache();
            });
        while (!*locked)
        {
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        }
        return true;
    };
    t["joinHolder"] = []()
    {
        if (holderThread.joinable())
        {
            holderThread.join();
        }
    };
    // co-op fixture tables (shapes of launcher_passport.py)
    t["coopGuestTable"] = [](bool present)
    {
        if (present)
        {
            return db::preparedStmt("CREATE TABLE IF NOT EXISTS `coop_guest` (`guest_id` VARCHAR(32) NOT NULL, `gkey` VARCHAR(64) NOT NULL, "
                                    "`home_world` VARCHAR(64) NOT NULL, `home_charid` INT UNSIGNED NOT NULL, `name` VARCHAR(15) NOT NULL, "
                                    "`charid` INT UNSIGNED NOT NULL, `accid` INT UNSIGNED NOT NULL, `login` VARCHAR(16) NOT NULL, "
                                    "`state` VARCHAR(16) NOT NULL DEFAULT 'active', `nonce` VARCHAR(64) NOT NULL, `generation` INT UNSIGNED NOT NULL DEFAULT 1, "
                                    "`arrived` DATETIME NOT NULL, `updated` DATETIME NOT NULL, `final_file` TEXT NULL, `info` TEXT NULL, "
                                    "PRIMARY KEY (`guest_id`), UNIQUE KEY `home` (`home_world`, `home_charid`)) ENGINE=InnoDB") != nullptr;
        }
        return db::preparedStmt("DROP TABLE IF EXISTS `coop_guest`") != nullptr;
    };
    // a coop_guest table without the columns the check reads: the query fails (not "no table")
    t["makeBrokenCoopGuest"] = []()
    {
        db::preparedStmt("DROP TABLE IF EXISTS `coop_guest`");
        return db::preparedStmt("CREATE TABLE `coop_guest` (`guest_id` VARCHAR(32) NOT NULL, PRIMARY KEY (`guest_id`)) ENGINE=InnoDB") != nullptr;
    };
    t["coopGuestRow"] =[](const std::string& guestId, uint32 charid, uint32 accid, const std::string& state)
    {
        return db::preparedStmt("REPLACE INTO coop_guest (guest_id, gkey, home_world, home_charid, name, charid, accid, login, state, nonce, arrived, updated) "
                                "VALUES (?, 'k', 'otherworld', ?, 'Visitor', ?, ?, 'vtest', ?, 'n', NOW(), NOW())",
                                guestId,
                                charid,
                                charid,
                                accid,
                                state) != nullptr;
    };
    t["engineCheck"] = [](sol::table names)
    {
        std::vector<std::string> tables;
        for (const auto& kv : names)
        {
            tables.push_back(kv.second.as<std::string>());
        }
        std::string problem;
        const bool  ok  = checkEngines(tables, problem);
        sol::table  out = ::lua.create_table();
        out["ok"]       = ok;
        out["problem"]  = problem;
        return out;
    };
    t["makeMyIsamProbe"] = [](bool present)
    {
        if (present)
        {
            return db::preparedStmt("CREATE TABLE IF NOT EXISTS xitrove_myisam_probe (id INT) ENGINE=MyISAM") != nullptr;
        }
        return db::preparedStmt("DROP TABLE IF EXISTS xitrove_myisam_probe") != nullptr;
    };
    t["cleanAccount"] = [](uint32 accid)
    {
        db::preparedStmt("DELETE FROM warehouse_item WHERE accid = ?", accid);
        db::preparedStmt("DELETE FROM warehouse_log WHERE accid = ?", accid);
        db::preparedStmt("DELETE FROM warehouse_merge WHERE accid = ?", accid);
        db::preparedStmt("DELETE FROM warehouse_squad_item WHERE accid = ?", accid);
        db::preparedStmt("DELETE FROM warehouse_craft WHERE accid = ?", accid);
        stockCache.clear();
        db::preparedStmt("DELETE FROM warehouse_char WHERE accid = ?", accid);
        db::preparedStmt("DELETE FROM warehouse_account WHERE accid = ?", accid);
    };
    // Cancellation racing a transfer, on a second connection.
    // raceVoid: with fault "race-void" at step N, the cancellation of `reqid` starts when the next transfer reaches N.
    t["raceVoid"] = [](uint32 accid, uint32 charid, const std::string& reqid)
    {
        raceVoid.accid  = accid;
        raceVoid.charid = charid;
        raceVoid.reqid  = reqid;
    };
    // voidElsewhere: the cancellation runs now; it returns once the row is written (or the call is over) and then keeps
    // its transaction - and the account lock - open for holdMs.
    t["voidElsewhere"] = [](uint32 accid, uint32 charid, const std::string& reqid, uint32 holdMs)
    {
        startRaceVoid(accid, charid, reqid, holdMs);
        while (!raceVoid.written && !raceVoid.finished)
        {
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        }
        return raceVoid.written.load();
    };
    t["joinRaceVoid"] = []()
    {
        if (raceVoid.thread.joinable())
        {
            raceVoid.thread.join();
        }
        sol::table out = ::lua.create_table();
        out["result"]  = raceVoid.result;
        out["blocked"] = raceVoid.blocked;
        return out;
    };
    // ----- M3: scope, world epoch, generation tokens -----
    t["scope"] = [](uint32 charid)
    {
        return scopeFor(charid);
    };
    // stands for the same database running in another place (another computer, folder or port)
    t["placeSalt"] = [](sol::optional<std::string> salt)
    {
        testHooks.placeSalt = salt.value_or("");
    };
    // what the launcher does at the end of a whole-world restore (nil, nil: a database that has no epoch yet)
    t["setEpoch"] = [](sol::optional<int32> a, sol::optional<int32> b)
    {
        db::preparedStmt("DELETE FROM server_variables WHERE name IN ('[XITrove]WorldA', '[XITrove]WorldB')");
        if (a && b)
        {
            db::preparedStmt("INSERT INTO server_variables (name, value) VALUES ('[XITrove]WorldA', ?), ('[XITrove]WorldB', ?)", *a, *b);
        }
    };
    t["epoch"] = []()
    {
        sol::table out = ::lua.create_table();
        auto       rset = db::preparedStmt("SELECT name, value FROM server_variables WHERE name IN ('[XITrove]WorldA', '[XITrove]WorldB') ORDER BY name");
        while (rset && rset->next())
        {
            out[rset->get<std::string>("name") == EpochVarA ? "a" : "b"] = rset->get<int32>("value");
        }
        return out;
    };
    t["ensureEpoch"] = []()
    {
        return ensureEpoch();
    };
    // `count` starters at the same moment, each on its own connection, against a database without an epoch:
    // how many succeeded, and the distinct pairs they read back afterwards (must be exactly one)
    t["epochRace"] = [](uint32 count)
    {
        db::preparedStmt("DELETE FROM server_variables WHERE name IN ('[XITrove]WorldA', '[XITrove]WorldB')");
        // Only the epoch statements race. Each starter opens its connection, and later ends (which closes it), one at
        // a time: the database layer's per-thread connections are not made to be opened or closed by many threads at
        // the same instant, and that is not what is under test here.
        std::mutex                     oneAtATime;
        std::atomic<uint32>            connected{ 0 };
        std::atomic<bool>              go{ false };
        std::atomic<uint32>            succeeded{ 0 };
        std::vector<std::string>       seen(count);
        std::deque<std::atomic<bool>>  mayEnd(count);
        std::vector<std::thread>       starters;
        for (uint32 i = 0; i < count; ++i)
        {
            mayEnd[i] = false;
            starters.emplace_back(
                [&, i]
                {
                    {
                        std::lock_guard<std::mutex> lock(oneAtATime);
                        db::preparedStmt("SELECT 1"); // this thread's own connection
                    }
                    ++connected;
                    while (!go)
                    {
                        std::this_thread::yield();
                    }
                    if (ensureEpoch())
                    {
                        ++succeeded;
                    }
                    auto rset = db::preparedStmt("SELECT GROUP_CONCAT(value ORDER BY name SEPARATOR '/') AS pair FROM server_variables "
                                                 "WHERE name IN ('[XITrove]WorldA', '[XITrove]WorldB')");
                    seen[i] = (rset && rset->next()) ? rset->get<std::string>("pair") : "?";
                    rset.reset();
                    while (!mayEnd[i])
                    {
                        std::this_thread::sleep_for(std::chrono::milliseconds(1));
                    }
                });
        }
        while (connected < count)
        {
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
        go = true;
        for (uint32 i = 0; i < count; ++i)
        {
            mayEnd[i] = true;
            starters[i].join();
        }
        std::sort(seen.begin(), seen.end());
        seen.erase(std::unique(seen.begin(), seen.end()), seen.end());
        sol::table out   = ::lua.create_table();
        out["succeeded"] = succeeded.load();
        out["pairs"]     = static_cast<uint32>(seen.size());
        out["pair"]      = seen.empty() ? "" : seen.front();
        return out;
    };
    // the tokens the next transfers get, in order (stages two troves arriving at the same value)
    t["nextTokens"] = [](sol::table values)
    {
        testHooks.nextTokens.clear();
        for (const auto& entry : values)
        {
            testHooks.nextTokens.push_back(entry.second.as<int32>());
        }
    };
    t["setCharCreated"] = [](uint32 charid, const std::string& when)
    {
        return db::preparedStmt("UPDATE chars SET timecreated = ? WHERE charid = ?", when, charid) != nullptr;
    };
    // stands for a whole-world restore to a time before this request: its row is gone with everything else
    t["forgetRequest"] = [](uint32 accid, const std::string& reqid)
    {
        return db::preparedStmt("DELETE FROM warehouse_log WHERE accid = ? AND reqid = ?", accid, reqid) != nullptr;
    };
    t["connectionId"] = []()
    {
        auto rset = db::preparedStmt("SELECT CONNECTION_ID() AS id");
        return (rset && rset->next()) ? static_cast<double>(rset->get<uint64>("id")) : 0.0;
    };

    // Two connections: a second thread (its own connection) holds the account row's lock for `holdMs`, while the main
    // thread runs `mode`: "autocommit-for-update" (a standalone locking read), "tx-for-update" (an explicit locking
    // transaction, as resolveOutcome does) or "plain" (a non-locking read). Returns how long the main read took and
    // what it saw. `commitValue` (>= 0): the holder changes rev to it and commits; -1: it rolls back.
    t["lockProbe"] = [](uint32 accid, const std::string& mode, uint32 holdMs, double commitValue)
    {
        std::atomic<bool> locked{ false };
        std::atomic<bool> holderOk{ true };
        std::thread       holder(
            [&]
            {
                holderOk = db::preparedStmt("START TRANSACTION") != nullptr;
                auto row = db::preparedStmt("SELECT rev FROM warehouse_account WHERE accid = ? FOR UPDATE", accid);
                holderOk = holderOk && row && row->next();
                if (commitValue >= 0)
                {
                    holderOk = holderOk && db::preparedStmt("UPDATE warehouse_account SET rev = ? WHERE accid = ?", static_cast<uint64>(commitValue), accid) != nullptr;
                }
                locked = true;
                std::this_thread::sleep_for(std::chrono::milliseconds(holdMs));
                if (commitValue >= 0)
                {
                    holderOk = holderOk && db::preparedStmt("COMMIT") != nullptr;
                }
                else
                {
                    holderOk = holderOk && db::preparedStmt("ROLLBACK") != nullptr;
                }
                db::clearStatementCache();
            });
        while (!locked)
        {
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        }

        const auto start = timer::now();
        double     seen  = -1;
        bool       ok    = false;
        if (mode == "plain")
        {
            auto rset = db::preparedStmt("SELECT rev FROM warehouse_account WHERE accid = ?", accid);
            ok        = rset && rset->next();
            seen      = ok ? static_cast<double>(rset->get<uint64>("rev")) : -1;
        }
        else if (mode == "autocommit-for-update")
        {
            auto rset = db::preparedStmt("SELECT rev FROM warehouse_account WHERE accid = ? FOR UPDATE", accid);
            ok        = rset && rset->next();
            seen      = ok ? static_cast<double>(rset->get<uint64>("rev")) : -1;
        }
        else
        {
            const auto outcome = runTransaction(
                [&]
                {
                    auto rset = must(db::preparedStmt("SELECT rev FROM warehouse_account WHERE accid = ? FOR UPDATE", accid), "probe");
                    ok        = rset->next();
                    seen      = ok ? static_cast<double>(rset->get<uint64>("rev")) : -1;
                });
            ok = ok && outcome == TxOutcome::Committed;
        }
        const auto waited = std::chrono::duration_cast<std::chrono::milliseconds>(timer::now() - start).count();
        holder.join();

        sol::table out  = ::lua.create_table();
        out["ok"]       = ok;
        out["holderOk"] = holderOk.load();
        out["waitedMs"] = static_cast<double>(waited);
        out["seen"]     = seen;
        return out;
    };
}
#endif

class XiTroveModule : public CPPModule
{
    void OnInit() override
    {
        TracyZoneScoped;

        moduleEnabled  = false;
        mergeAvailable = false;
        bagsAvailable  = false;
        recruitsAvailable = false;
        craftAvailable = false;
        if (!settings::get<bool>("main.XITROVE_ENABLED"))
        {
            disabledReason = "main.XITROVE_ENABLED is off";
            ShowInfo("[XITrove] off (main.XITROVE_ENABLED = false): no XITrove table is read or written");
        }
        else
        {
            std::string problem;
            if (checkEngines(TransferTables, problem) && !ensureEpoch())
            {
                problem = "the world epoch could not be made or read (server_variables)";
            }
            if (problem.empty())
            {
                ensureOwnerColumn(problem);
            }
            if (problem.empty())
            {
                ensureRankColumn(problem);
            }
            if (problem.empty())
            {
                moduleEnabled = true;
                ShowInfoFmt("[XITrove] on: {} stacks per account by default{}", configuredCapacity(), rankCapacityOn() ? fmt::format(" ({} to {} by nation rank; squad bags {} to {})", troveCapacityFor(1), troveCapacityFor(RankMax), bagCapacityFor(1), bagCapacityFor(RankMax)) : "");
                // Merge Stacks needs its own table. Without it (a database from before it, the SQL not imported yet)
                // XITrove works as before and a merge is refused: it never runs without its record.
                std::string mergeProblem;
                mergeAvailable = checkEngines({ "warehouse_merge" }, mergeProblem);
                if (!mergeAvailable)
                {
                    ShowWarningFmt("[XITrove] Merge Stacks is off: {}", mergeProblem);
                }
                // Squad bags need their own table too, in the same way.
                std::string bagProblem;
                bagsAvailable = checkEngines({ "warehouse_squad_item" }, bagProblem);
                if (!bagsAvailable)
                {
                    ShowWarningFmt("[XITrove] squad bags are off: {}", bagProblem);
                }
                // (2026-12-11) recruits' own bags: the bags, and the character tables they write besides char_inventory
                std::string recruitProblem;
                recruitsAvailable = bagsAvailable && checkEngines(RecruitTables, recruitProblem);
                if (bagsAvailable && !recruitsAvailable)
                {
                    ShowWarningFmt("[XITrove] recruits' bags are off: {}", recruitProblem);
                }
                // (2026-12-18) the craft storage, and the drops that go to the trove by themselves
                std::string craftProblem;
                craftAvailable = ensureCraftTable() && checkEngines({ "warehouse_craft" }, craftProblem);
                if (craftAvailable)
                {
                    loadCraftItems();
                    loadSynthTable();
                }
                else
                {
                    ShowWarningFmt("[XITrove] the craft storage is off: {}", craftProblem);
                }
            }
            else
            {
                disabledReason = problem;
                ShowCriticalFmt("[XITrove] NOT enabled: {}", problem);
            }
        }

        dropstore::Set(&dropWants, &dropTake);
        ::lua.set_function("XiTroveNoteUse", [](CLuaBaseEntity* player, CLuaItem* item)
                           { noteRareUse(toChar(player), item != nullptr ? item->GetItem() : nullptr); });
        ::lua.set_function("XiTroveLoot", [](CLuaBaseEntity* player, uint16 itemId, sol::optional<uint32> qty) -> bool
                           { return apiLoot(toChar(player), itemId, qty.value_or(1)); });

        // (2026-12-18) the craft storage (its rows through XiTroveBag*, with 4294967295 as the mate's id)
        ::lua.set_function("XiTroveCraft", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiCraft(player, arg(va, 0)); }); });
        ::lua.set_function("XiTroveCraftFill", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiCraftFill(player, arg(va, 0), arg(va, 1)); }); });
        // (2026-12-19) crafting straight out of storage (the rules and the roll: modules/custom/lua/xitrove_synth.lua)
        ::lua.set_function("XiTroveRecipe", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiRecipe(player, arg(va, 0)); }); });
        ::lua.set_function("XiTroveStock", [](CLuaBaseEntity* player)
                           { return guarded([&] { return apiStock(player); }); });
        ::lua.set_function("XiTroveSynth", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiSynth(player, arg(va, 0), arg(va, 1), arg(va, 2), arg(va, 3), arg(va, 4), arg(va, 5)); }); });
        ::lua.set_function("XiTroveInfo", [](CLuaBaseEntity* player)
                           { return guarded([&] { return apiInfo(player); }); });
        ::lua.set_function("XiTrovePage", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiPage(player, arg(va, 0), arg(va, 1)); }); });
        ::lua.set_function("XiTroveItem", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiItem(player, arg(va, 0)); }); });
        // (2026-12-10) an optional last argument on InvSlot, Put and BagPut: the container the stack is in (depositSource)
        ::lua.set_function("XiTroveInvSlot", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiInvSlot(player, arg(va, 0), arg(va, 1)); }); });
        ::lua.set_function("XiTroveSources", [](CLuaBaseEntity* player)
                           { return guarded([&] { return apiSources(player); }); });
        // protocol 2: the scope (XiTroveScope) is the first argument of every request that changes or reports a transfer
        ::lua.set_function("XiTrovePut", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiPut(player, arg(va, 0), arg(va, 1), arg(va, 2), arg(va, 3), arg(va, 4), arg(va, 5), sol::lua_nil, arg(va, 6)); }); });
        ::lua.set_function("XiTroveTake", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiTake(player, arg(va, 0), arg(va, 1), arg(va, 2), arg(va, 3), arg(va, 4)); }); });
        ::lua.set_function("XiTroveUse", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiTake(player, arg(va, 0), arg(va, 1), arg(va, 2), arg(va, 3), arg(va, 4), sol::lua_nil, TakeFor::Use); }); });
        ::lua.set_function("XiTroveDiscard", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiTake(player, arg(va, 0), arg(va, 1), arg(va, 2), arg(va, 3), arg(va, 4), arg(va, 5), TakeFor::Discard); }); });
        ::lua.set_function("XiTroveStatus", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiStatus(player, arg(va, 0), arg(va, 1)); }); });
        ::lua.set_function("XiTroveVoid", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiVoid(player, arg(va, 0), arg(va, 1)); }); });
        ::lua.set_function("XiTroveMerge", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiMerge(player, arg(va, 0), arg(va, 1)); }); });
        // (2026-12-14) the auction house from the trove: suggested prices, and one row put up
        ::lua.set_function("XiTroveAhPrice", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiAhPrice(player, arg(va, 0)); }); });
        ::lua.set_function("XiTroveList", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiList(player, arg(va, 0), arg(va, 1), arg(va, 2), arg(va, 3), arg(va, 4), arg(va, 5), arg(va, 6), arg(va, 7)); }); });
        // squad bags (the mate's id first; 0 is never a bag)
        ::lua.set_function("XiTroveBagsAvailable", []()
                           { return moduleEnabled && bagsAvailable && !halted(); });
        ::lua.set_function("XiTroveBagInfo", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiBagInfo(player, arg(va, 0)); }); });
        ::lua.set_function("XiTroveBagPage", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiPage(player, arg(va, 1), arg(va, 2), arg(va, 0)); }); });
        ::lua.set_function("XiTroveBagItem", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiItem(player, arg(va, 1), arg(va, 0)); }); });
        ::lua.set_function("XiTroveBagPut", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiPut(player, arg(va, 1), arg(va, 2), arg(va, 3), arg(va, 4), arg(va, 5), arg(va, 6), arg(va, 0), arg(va, 7)); }); });
        ::lua.set_function("XiTroveBagTake", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiTake(player, arg(va, 1), arg(va, 2), arg(va, 3), arg(va, 4), arg(va, 5), arg(va, 0)); }); });
        ::lua.set_function("XiTroveBagMove", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiBagMove(player, arg(va, 0), arg(va, 1), arg(va, 2), arg(va, 3), arg(va, 4), arg(va, 5), arg(va, 6)); }); });
        ::lua.set_function("XiTroveBagUse", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiBagUse(player, arg(va, 0), arg(va, 1)); }); });
        ::lua.set_function("XiTroveBagAdd", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiBagAdd(player, arg(va, 0), arg(va, 1), arg(va, 2), arg(va, 3), arg(va, 4)); }); });
        ::lua.set_function("XiTroveBagRescue", [](CLuaBaseEntity* player)
                           { return guarded([&] { return apiBagRescue(player); }); });
        ::lua.set_function("XiTroveBagStock", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiBagStock(player, arg(va, 0)); }); });
        // (2026-12-11) recruits' own bags (the recruit's character id first, after the player)
        ::lua.set_function("XiTroveRecruitsAvailable", []()
                           { return moduleEnabled && recruitsAvailable && !halted(); });
        ::lua.set_function("XiTroveRecruitInfo", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiRecruitInfo(player, arg(va, 0)); }); });
        ::lua.set_function("XiTroveRecruitPage", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiRecruitPage(player, arg(va, 0), arg(va, 1), arg(va, 2)); }); });
        ::lua.set_function("XiTroveRecruitItem", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiRecruitItem(player, arg(va, 0), arg(va, 1)); }); });
        ::lua.set_function("XiTroveRecruitStock", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiRecruitStock(player, arg(va, 0)); }); });
        ::lua.set_function("XiTroveRecruitPut", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiRecruitPut(player, arg(va, 1), arg(va, 2), arg(va, 0), arg(va, 3), arg(va, 4), arg(va, 5), arg(va, 6), arg(va, 7)); }); });
        ::lua.set_function("XiTroveRecruitTake", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiRecruitTake(player, arg(va, 1), arg(va, 2), arg(va, 0), arg(va, 3), arg(va, 4), arg(va, 5)); }); });
        ::lua.set_function("XiTroveRecruitMove", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiRecruitMove(player, arg(va, 1), arg(va, 2), arg(va, 0), arg(va, 3), arg(va, 4), arg(va, 5), arg(va, 6), arg(va, 7)); }); });
        ::lua.set_function("XiTroveRecruitFill", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiRecruitFill(player, arg(va, 0), arg(va, 1)); }); });
        ::lua.set_function("XiTroveRecruitEmpty", [](CLuaBaseEntity* player, sol::variadic_args va)
                           { return guarded([&] { return apiRecruitEmpty(player, arg(va, 0), arg(va, 1)); }); });
        ::lua.set_function("XiTroveWorldPlace", []()
                           { return apiWorldPlace(); });
        ::lua.set_function("XiTroveScope", [](CLuaBaseEntity* player) -> std::string
                           { return apiScope(player); });

#ifdef XITROVE_TEST_HOOKS
        registerTestApi();
        ShowInfo("[XITrove] test hooks compiled in (xi_test only)");
#endif
    }

    // (2026-12-28) a Rare item used out of the bags in a fight counts as well (see "Rare items in a fight")
    void OnCharZoneIn(CCharEntity* PChar) override
    {
        fights.erase(PChar->id);
        if (!moduleEnabled || PChar->PAI == nullptr)
        {
            return;
        }
        PChar->PAI->EventHandler.removeListener("XITROVE_RARE");
        PChar->PAI->EventHandler.addListener("ITEM_USE", ::lua["XiTroveNoteUse"], "XITROVE_RARE");
    }

    void OnCharZoneOut(CCharEntity* PChar) override
    {
        fights.erase(PChar->id);
    }

    // a tracked fight is looked at now and then, so that its end is known when nobody asks
    void OnTimeServerTick() override
    {
        for (auto it = fights.begin(); it != fights.end();)
        {
            auto* PChar = zoneutils::GetChar(it->first);
            ++it; // (fightOf may remove the one it looked at)
            if (PChar != nullptr)
            {
                fightOf(PChar);
            }
        }
    }
};

} // namespace

REGISTER_CPP_MODULE(XiTroveModule);
