/*
===========================================================================
  FFXI Offline: bot players (step 4.1, proof of concept)

  Real characters with no game window, played from inside the map server, the way LandSandBoat's own test
  framework plays its test characters (src/test/lua/lua_simulation.cpp + lua_client_entity_pair_packets.cpp):
  a session with no network address, the character loaded with charutils::LoadChar, and the same client
  packets a game client sends (log in, zone in, walk, act, chat, answer an invite) handed straight to the
  server's own packet handlers (validate + process). Everything the server sends back to a bot is read and
  dropped here, except the few messages a bot must react to (zoning, a party invite, an event).

  The bot sessions belong to this module (they are not in the network's session list), so the network never
  sends to them and never times them out. A bot only exists while a real player is on the server (its
  sessions borrow that player's scheduler pointer, which some packet handlers need).

  Lua API (global functions, used by modules/custom/lua/bots.lua):
    BotCreate(name, race, face, job, nation, zone, x, y, z) -> charId or 0, message
    BotCreateSquad(name, race, face, job, nation, zone, x, y, z, row) -> charId or 0, message, recovery ("", "reload" or "uncertain")
    BotLogin(charId) -> true/false, message          BotLogout(charId)
    BotRename(charId, name) -> true/false, message    (only while logged out)
    BotNameTaken(name) -> true when any character has it (a failed query counts as taken)
    BotIsBot(charId) -> bool                          BotList() -> { charId = { name, online, zone } }
    BotMoveTo(charId, x, y, z) -> bool                BotFollow(charId, entity, distance)   BotStop(charId)
    BotTravelTo(charId, x, y, z) -> state, length, monster  (travel: any place in
      its area a player can walk to, round the monsters that would attack it; travel::plan)
    BotIsMoving(charId) -> bool
    BotHome(charId) -> zone, x, y, z, nation (its Home Point, logged in or not; zone 0: it never set one)
    BotNationHome(nation) -> zone, x, y, z (the Home Point of a bot of that nation that set none)
    BotSavedPlace(charId) -> zone, x, y, z (where it logs in; zone 0: no such character)
    BotAttack(charId, target) / BotAttackOff(charId)  BotCast(charId, spellId, target)
    BotWeaponSkill(charId, wsId, target)              BotAbility(charId, abilityId, target)
    BotShoot(charId, target) (a ranged attack, /shoot)
    BotQuarry(charId) / BotSprint(charId) (in a Ballista match)   BotTalk(charId, npc)
    BotChat(charId, kind, text)  kind: 0 say, 1 shout, 4 party
    BotAnswerInvite(charId, accept)                   BotLeaveParty(charId)
    BotInvite(charId, playerEntity[, "alliance"]) (the bot invites you)  BotMakeLeader(charId, name)
    BotAllianceJoin(leaderBotId, playerId) -> ok, reason (its party joins the player's alliance)  BotAllianceLeave(leaderBotId)
    BotAllianceBreakup(playerId) (the alliance the player leads ends, as /acmd breakup)
    BotMoveItem(charId, from, slot, to[, qty]) -> ok, reason
    BotLot(charId, slot) -> ok, reason                BotPass(charId, slot) -> bool
    BotUseItem(charId, bag, slot) -> ok, reason       BotCollectReturns(charId, max) -> { { id, qty } }
  Lua callbacks (optional): xi.bots.onInvite(botEntity, inviterName), xi.bots.onLogin(botEntity), xi.bots.onZoneIn(botEntity),
    xi.bots.onTradeRequest(botEntity, { from, id })
===========================================================================
*/

#include "bot_navigation.h"
#include "bot_pearl_trade.h"
#include "bot_search_invite.h"
#include "squad_body_row.h"
#include "travel_plan.h"

#include "common/database.h"
#include "common/lua.h"
#include "common/utils.h"
#include "common/xirand.h"

#include "map/ability.h"
#include "map/ai/ai_container.h"
#include "map/ai/controllers/player_controller.h"
#include "map/ai/helpers/squad_alliance_on.h"
#include "map/alliance.h"
#include "map/autotranslate.h"
#include "map/ai/states/item_state.h"
#include "map/ai/states/magic_state.h"
#include "map/ai/states/range_state.h"
#include "map/entities/char_entity.h"
#include "map/entities/mob_entity.h"
#include "map/items.h"
#include "map/lua/lua_base_entity.h"
#include "map/map_progress.h"
#include "map/map_session.h"
#include "map/map_constants.h"
#include "map/navmesh/navmesh.h"
#include "map/ximesh/ximesh.h"
#include "map/packets/basic.h"
#include "map/packets/c2s/0x00a_login.h"
#include "map/packets/c2s/0x011_zone_transition.h"
#include "map/packets/c2s/0x015_pos.h"
#include "map/packets/c2s/0x01a_action.h"
#include "map/packets/c2s/0x032_trade_req.h"
#include "map/packets/c2s/0x033_trade_res.h"
#include "map/packets/c2s/0x034_trade_list.h"
#include "map/packets/s2c/0x023_item_trade_list.h"
#include "map/utils/hardcoreutils.h"
#include "common/settings.h" // (2026-12-21) mateLotsRare: the squad bags level
#include <functional>
#include <set>
#include "map/packets/c2s/0x036_item_transfer.h"
#include "map/packets/s2c/0x022_item_trade_res.h"
#include "map/items/transactions/player_trade.h"
#include "map/treasure_pool.h"
#include "map/packets/c2s/0x04e_auc.h"
#include "map/packets/c2s/0x05b_eventend.h"
#include "map/packets/c2s/0x05d_motion.h"
#include "map/packets/c2s/0x06e_group_solicit_req.h"
#include "map/packets/c2s/0x06f_group_leave.h"
#include "map/packets/c2s/0x071_group_strike.h"
#include "map/packets/c2s/0x074_group_solicit_res.h"
#include "map/packets/c2s/0x077_group_change2.h"
#include "map/packets/c2s/0x0b5_chat_std.h"
#include "map/packets/c2s/0x104_bazaar_exit.h"
#include "map/packets/c2s/0x105_bazaar_list.h"
#include "map/packets/c2s/0x106_bazaar_buy.h"
#include "map/packets/c2s/0x109_bazaar_open.h"
#include "map/packets/c2s/0x10a_bazaar_itemset.h"
#include "map/packets/c2s/0x10b_bazaar_close.h"
#include "map/packets/c2s/0x0b6_chat_name.h"
#include "map/packets/c2s/0x0c4_group_comlink_active.h"
#include "map/items/item_linkshell.h"
#include "map/items/transactions/item_claim.h"
#include "map/packets/c2s/0x096_combine_ask.h"
#include "map/packets/c2s/0x0e8_camp.h"
#include "map/item_container.h"
#include "map/linkshell.h"
#include "map/merit.h" // (2026-12-10, recruits) CMeritPoints::GetLimitPoints
#include "map/items/item.h"
#include "map/packets/c2s/validation.h"
#include "map/party.h"
#include "map/status_effect_container.h"
#include "map/persist_batch.h"
#include "map/enums/party_kind.h"
#include "map/utils/charutils.h"
#include "map/utils/blueutils.h"
#include "map/utils/puppetutils.h"
#include "map/utils/itemutils.h"
#include "map/items/item_usable.h"
#include "map/blue_spell.h"
#include "map/spell.h"
#include "map/utils/moduleutils.h"
#include "map/utils/zoneutils.h"
#include "map/zone.h"

// bot players: item moves, item use, lots and passes (the packets the client sends)
#include "map/packets/c2s/0x029_item_move.h"
#include "map/packets/c2s/0x037_item_use.h"
#include "map/packets/c2s/0x041_trophy_entry.h"
#include "map/packets/c2s/0x042_trophy_absence.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstring>
#include <ctime>
#include <deque>
#include <map>
#include <memory>
#include <optional>
#include <stdexcept>
#include <string>
#include <tuple>
#include <vector>

namespace
{

// Bot ACCOUNTS start at 21000000 (that is what marks a bot). Bot CHARACTERS use 16000000-16777215: the game client
// treats any id from 0x01000000 (16777216) up as an NPC or monster and will not invite it, so a character id must stay below.
constexpr uint32 BotAccBase     = 21000000;
constexpr uint32 BotCharBase    = 16000000;
constexpr uint32 BotCharEnd     = 0x01000000;
float            g_runYalmsPerSec = 5.0f;  // a player running at normal speed (BotSetRunSpeed; measured against yours by bots.lua)
constexpr auto   StepInterval   = std::chrono::milliseconds(200);
// How often a walking bot sends its position. The zone's own logic tick is 400 ms, far too coarse for a player
// character (a real client sends about ten position packets a second): at that rate a bot jumps 1.6 yalms at a time.
constexpr auto   MoveInterval   = std::chrono::milliseconds(100);
// The scheduler never replays missed movement ticks, so the time a late tick could not walk is kept as debt and walked
// over the next updates. (With a 0.2 s cap that time was lost and bots ran at 3.1 to 3.8 yalms/s instead of 4; walked
// in one go, a bot moved up to 2 yalms in one update after a stall: a visible hop.)
constexpr float TickSeconds = std::chrono::duration<float>(MoveInterval).count();
// One update walks at most this many intervals of time, so a bot catching up moves at most 1.5 times its usual step.
constexpr float CatchUpFactor = 1.5f;
// At most this much debt is kept, so a long stall never leaves a bot hurrying for long.
constexpr float MaxDebtSeconds = 1.0f;
// One ground-checked step at most this long, so a longer step (mounted, or catching up) still follows walls and slopes.
constexpr float MaxSubStepYalms = 0.5f;
// Counts movement ticks, so a bot's debt is kept only while it walks on consecutive ticks.
uint64 g_moveTick = 0;

// what stopped a travelling body the last time it asked: while nothing changed, it need not be planned again
struct TravelBarrier
{
    uint32            monsterId = 0;
    std::string       monster;
    position_t        monsterAt{};
    position_t        bodyAt{};
    position_t        goal{};
    timer::time_point until{};
};

// one that waits for its turn to be planned, and then for its body to ask what came of it
struct TravelWish
{
    position_t                    goal{};
    timer::time_point             asked{};
    std::optional<travel::Answer> answer;
    timer::time_point             answered{};
};

struct Bot
{
    uint32                      charId    = 0;
    uint32                      accId     = 0;
    std::string                 name;          // kept here so Lua can list bots without asking the database
    uint16                      lastZone  = 0;
    std::unique_ptr<MapSession> session;
    bool                        online    = false;
    bool                        zoning    = false; // the server sent "zone out": log in again when it has left the old zone
    timer::time_point           lastStep  = {};
    timer::time_point           zoneSince = {};
    // walking
    std::vector<position_t>     path;
    size_t                      pathIdx   = 0;
    // travel (BotTravelTo): the end of the path travel::plan made (onTravelPath), the ledges and hops on it, where it is going,
    // and when it next looks round for monsters
    std::optional<position_t>    travelEnd;
    travel::Drops                drops;
    std::optional<position_t>    hopTo; // it is on a hop, off the walking map: where that ends
    position_t                   travelGoal{};
    timer::time_point            travelLookAt{};
    std::optional<TravelBarrier> travelBarrier;
    bool                         travelWaits = false; // a monster is in its way: it goes to a calm place and waits there
    timer::time_point            travelAskedAt{};
    std::optional<TravelWish>    travelWish;
    // catching up after late movement ticks (stepMovement)
    float                       moveDebt  = 0.0f; // seconds of walking that late ticks could not walk yet
    uint64                      moveTick  = 0;    // the movement tick it last walked on and kept walking after
    xi::ZoneId                  moveZone{};
    position_t                  movePos{};        // where that tick left it
    // following an entity
    uint32                      followId  = 0;
    uint16                      followTarg = 0;
    float                       followDist = 3.0f;
    timer::time_point           followRepath = {};
    bool                        enhancedMovement = false;
    bool                        followReserved = false;
    int                         followSlot = -1;
    bool                        followNarrow = false;
    bool                        followRows = false; // (alliances) its place is in the rows of a large following
    position_t                  followGoal{};
    timer::time_point           followNarrowUntil{};
    bool                        combatReserved = false;
    position_t                  combatOffset{};
    bool                        combatManual = false;
    position_t                  combatGoal{};
    timer::time_point           combatExpires{};
    float                       combatDistance = 0.0f;
    // a party invite that arrived (answered on the next tick, never from inside the server's own handler)
    bool                        invitePending = false;
    std::string                 inviterName;
    timer::time_point           inviteAt = {};
    timer::time_point           standRetryAt{};
    timer::time_point           lastWalkSent{};
    bool                        standWaitLogged = false;
    float                       moveCounter = 0.0f;
    timer::time_point           retryAt = {};
    uint32                      pearlRecipient = 0;
    timer::time_point           pearlInvite    = {};
};

// Never freed on purpose: at server exit the zones are gone before static objects are destroyed, and a bot
// character destroyed that late could touch them. The operating system frees it all anyway.
auto& g_bots = *new std::map<uint32, std::unique_ptr<Bot>>();

// A player's invite to a bot that is in a bot-run party. The standard handler refuses invites to
// anyone already grouped, so the bot leaves first and the invite is delivered again afterwards.
struct PendingPlayerInvite
{
    uint32            playerId = 0;
    PartyKind         kind     = PartyKind::Party;
    timer::time_point at       = {};
    bool              left     = false;
};
auto& g_pendingPlayerInvites = *new std::map<uint32, PendingPlayerInvite>(); // [bot charId]

timer::time_point g_lastGlobalTick = {};
timer::time_point g_lastPlayerSeen = {};
timer::time_point g_lastLuaTick    = {};
timer::time_point g_lastFriendSweep = {};
// the fast position tick for bots that are walking (never cancelled: it lives as long as the map server)
Scheduler::Token* g_moveTimer = nullptr;

// (2026-11-21) gifts: a real player can trade items to a bot player. The bot has no game client to open the trade
// window or press OK, so the module does both: it opens the trade a moment after the request, and accepts when the
// player presses OK. Bot-initiated pearl trades use answerPearlTrade separately.
struct GiftTrade
{
    uint32            bot;
    uint32            player;
    timer::time_point at;
    bool              done; // false: open the window at `at`; true: the player pressed OK, thank them once it closed
    std::map<uint16, uint32> before{}; // (2026-11-27, romance) the player's inventory when OK was pressed: what left it was the gift
};
auto& g_gifts = *new std::vector<GiftTrade>();

// (2026-11-27) item id -> count in a character's inventory (gil not counted)
auto inventoryCounts(CCharEntity* PChar) -> std::map<uint16, uint32>
{
    std::map<uint16, uint32> counts;
    CItemContainer*          inv = PChar->getStorage(xi::Container::Inventory);
    for (uint8 slot = 1; slot <= inv->GetSize(); ++slot)
    {
        CItem* PItem = inv->GetItem(slot);
        if (PItem && PItem->getID() != 0 && PItem->getID() != 0xFFFF)
        {
            counts[PItem->getID()] += PItem->getQuantity();
        }
    }

    return counts;
}

auto botOf(uint32 charId) -> Bot*
{
    auto it = g_bots.find(charId);
    return it == g_bots.end() ? nullptr : it->second.get();
}

auto charOf(Bot* b) -> CCharEntity*
{
    return (b && b->session) ? b->session->PChar.get() : nullptr;
}

// XI: Forever Offline (2026-12-21, the owner: "I wear an Emperor Hairpin and want another for a mate; it drops, but as I
// have one it is lost"; "only with squad bags on") The loop below makes every bot player of a pool with a real player
// pass at once ("Bots pass all loot"). A Rare a player already holds cannot go to that player, so when every player of
// the pool holds one and the bots had passed, nobody could take it and the pool threw it away. With squad bags (world
// level 3: XITROVE_SQUAD_BAGS and XITROVE_ENABLED), a squad mate's body that has room and none of its own lots on it
// instead, and wins it into its own bags (the Bag window moves it from there). The players who hold one pass, since they
// cannot lot on it, so it is handed out at once. Without squad bags, nothing changes. -> true when the body lotted
//
// rareLotFor: the lot itself, for a body whose squad bags and owner were checked. isPlayer tells the pool's players from its
// bot players (botOf; a test passes its own). -> true when PBot lotted (or the pool passed for it)
auto rareLotFor(CCharEntity* PBot, CTreasurePool* pool, uint16 itemId, uint8 slot, const std::function<bool(const CCharEntity*)>& isPlayer) -> bool
{
    const CItem* PDef = xi::items::lookup(itemId);
    if (PDef == nullptr || !PDef->hasFlag(xi::ItemFlag::Rare) || slot >= TREASUREPOOL_SIZE || pool->getItems()[slot].ID != itemId)
    {
        return false;
    }

    if (pool->hasLottedItem(PBot, slot) || charutils::HasItem(PBot, itemId) || PBot->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() == 0)
    {
        return false;
    }

    // every player of the pool holds one (else a player can take it, as before)
    std::vector<CCharEntity*> holders;
    for (CCharEntity* member : pool->getMembers())
    {
        if (member == nullptr || member == PBot || !isPlayer(member))
        {
            continue;
        }

        if (!charutils::HasItem(member, itemId))
        {
            return false;
        }

        holders.push_back(member);
    }

    if (holders.empty())
    {
        return false;
    }

    pool->lotItem(PBot, slot, xirand::GetRandomNumber(1, 1000));
    if (pool->getItems()[slot].ID != itemId)
    {
        ShowInfoFmt("[bots-loot] {} lots on Rare item {} (pool slot {}): every player holds one", PBot->getName(), itemId, slot);
        return true; // (its lot decided it at once)
    }

    if (!pool->hasLottedItem(PBot, slot) || pool->hasPassedItem(PBot, slot))
    {
        return pool->hasPassedItem(PBot, slot); // (the pool refused the lot: it passed for it, or nothing happened)
    }

    ShowInfoFmt("[bots-loot] {} lots on Rare item {} (pool slot {}): every player holds one", PBot->getName(), itemId, slot);
    for (CCharEntity* holder : holders)
    {
        if (pool->getItems()[slot].ID == itemId && !pool->hasLottedItem(holder, slot))
        {
            pool->passItem(holder, slot);
        }
    }

    return true;
}

auto mateLotsRare(CCharEntity* PBot, CTreasurePool* pool, uint16 itemId, uint8 slot) -> bool
{
    const CItem* PDef = xi::items::lookup(itemId);
    if (PDef == nullptr || !PDef->hasFlag(xi::ItemFlag::Rare))
    {
        return false; // (the usual case first: nothing else is asked)
    }

    if (!settings::get<bool>("main.XITROVE_SQUAD_BAGS") || !settings::get<bool>("main.XITROVE_ENABLED"))
    {
        return false;
    }

    if (hardcoreutils::squadMateOwnerId(PBot) == 0)
    {
        return false; // (a bot player of the world, not a squad mate's body)
    }

    return rareLotFor(PBot, pool, itemId, slot,
                      [](const CCharEntity* member)
                      {
                          return botOf(member->id) == nullptr;
                      });
}

// /sea carries only the low 20 bits. Resolve an online bot before the party
// mode check, even if Hardcore runs first. Never redirect a live player.
auto resolveSearchInvite(MapSession* session, CCharEntity* PChar, GP_CLI_COMMAND_GROUP_SOLICIT_REQ& invite) -> bool
{
    if (invite.UniqueNo >= 0x100000 || botOf(invite.UniqueNo) || zoneutils::GetChar(invite.UniqueNo))
    {
        return true;
    }

    // All current bot IDs share the same high four bits. Only a registered,
    // online bot in that range can be the expanded target.
    constexpr uint32 searchMask = 0xFFFFF;
    static_assert((BotCharBase & ~searchMask) == ((BotCharEnd - 1) & ~searchMask));
    const uint32 fullId = (BotCharBase & ~searchMask) | invite.UniqueNo;
    const auto*  target = botOf(fullId);
    if (fullId < BotCharBase || !target || !target->online)
    {
        return true;
    }

    auto resolved     = invite;
    resolved.UniqueNo = fullId;
    resolved.ActIndex = 0;
    if (!resolved.validate(session, PChar).valid())
    {
        return false;
    }

    invite = resolved;
    ShowInfoFmt("[bots] {}'s invite from the search list goes to {}", PChar->getName(), target->name);
    return true;
}

// Any real player's scheduler (some packet handlers need PSession->scheduler)
auto findScheduler() -> Scheduler*
{
    Scheduler* found = nullptr;
    zoneutils::ForEachZone(
        [&](CZone* PZone)
        {
            if (found)
            {
                return;
            }

            PZone->ForEachChar(
                [&](CCharEntity* PChar)
                {
                    if (!found && PChar->PSession && PChar->PSession->scheduler && !botOf(PChar->id))
                    {
                        found = PChar->PSession->scheduler;
                    }
                });
        });
    return found;
}

// Hands one client packet to the server's own handler, as if the bot's game client had sent it.
template <typename T>
auto inject(Bot* b, T& pkt) -> bool
{
    CCharEntity* PChar = charOf(b);
    if (!PChar)
    {
        return false;
    }

    pkt.header.id   = static_cast<uint16>(T::packetId) & 0x1FF;
    pkt.header.size = static_cast<uint16>(((sizeof(T) + 3) / 4) & 0x7F);

    const auto result = pkt.validate(b->session.get(), PChar);
    if (!result.valid())
    {
        ShowDebugFmt("[bots] {} {} not accepted: {}", PChar->getName(), T::name, result.errorString());
        return false;
    }

    pkt.process(b->session.get(), PChar);
    return true;
}

// A bot invites a player for its own shell. Never treat a return offer as a gift.
auto pearlFor(CCharEntity* character, uint32 shellId) -> CItemLinkshell*
{
    auto* inventory = character->getStorage(xi::Container::Inventory);
    for (uint8 slot = 1; slot <= inventory->GetSize(); ++slot)
    {
        auto* pearl = dynamic_cast<CItemLinkshell*>(inventory->GetItem(slot));
        if (pearl && pearl->GetLSID() == shellId && pearl->GetLSType() != LSTYPE_BROKEN)
        {
            return pearl;
        }
    }

    return nullptr;
}

auto readyForPearl(CCharEntity* character) -> bool
{
    return character->loc.zone && character->status != xi::Status::Disappear && !character->requestedZoneChange &&
           !character->isDead() && !character->isInEvent() && !character->m_PMonstrosity && !character->m_moghouseID &&
           !character->PInstance && !character->PBattlefield && !character->isInDynamis() && !character->isJailed() &&
           character->PAI && !character->PAI->IsEngaged();
}

auto canBringPearl(CCharEntity* bot, CCharEntity* player, uint32 shellId) -> bool
{
    if (!bot || !player || !shellId || botOf(player->id) || bot->PParty || !readyForPearl(bot) || !readyForPearl(player) ||
        hardcoreutils::isBotPlayer(player) || !hardcoreutils::isBotPlayer(bot) || hardcoreutils::squadMateOwnerId(bot) != 0 ||
        charutils::IsAidBlocked(bot, player) || bot->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() == 0 ||
        player->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() == 0)
    {
        return false;
    }

    auto* pearl = bot->getLinkshell(SLOT_LINK2);
    return pearl && pearl->getID() == ITEMID::LINKPEARL && pearl->GetLSType() == LSTYPE_LINKPEARL &&
           pearl->GetLSID() == shellId && !pearlFor(player, shellId);
}

// Only a matching bot-initiated request can be polled or cancelled. A later player gift is independent.
auto tradePearl(uint32 botId, uint32 playerId, uint32 shellId, const std::string& action) -> std::string
{
    auto* entry  = botOf(botId);
    auto* bot    = charOf(entry);
    auto* player = zoneutils::GetChar(playerId);
    if (!bot || !entry || !entry->online || entry->zoning)
    {
        return "away";
    }

    const bool ours = bot->TradePending.initiator && bot->TradePending.entity.UniqueNo == playerId &&
                      entry->pearlRecipient == playerId && entry->pearlInvite == bot->TradePending.invitedAt;
    if (action == "cancel")
    {
        if (ours)
        {
            PlayerTradeTransaction::cancel(bot);
            // Before Start the departing player may have cleared its half already. The stock
            // cancel cannot find that partner. Release only this exact orphaned invitation.
            if (bot->TradePending.initiator && bot->TradePending.entity.UniqueNo == playerId &&
                bot->TradePending.invitedAt == entry->pearlInvite && entry->pearlRecipient == playerId &&
                !bot->activePlayerTradeTransaction() && !bot->tradePartner())
            {
                bot->TradePending.clean();
            }
        }

        return "closed";
    }

    if (action == "return")
    {
        if (readyForPearl(bot) && !bot->PParty && !bot->tradePartner() && !bot->activePlayerTradeTransaction())
        {
            return "ready";
        }

        return "busy";
    }

    if (!player || !shellId)
    {
        return "away";
    }

    if (pearlFor(player, shellId))
    {
        return "owned";
    }

    if (player->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() == 0)
    {
        return "full";
    }

    if (!canBringPearl(bot, player, shellId))
    {
        return "busy";
    }

    if (action == "wait")
    {
        if (ours && bot->tradePartner() == player && bot->loc.zone == player->loc.zone && distance(bot->loc.p, player->loc.p) <= 6.0f)
        {
            return "open";
        }

        return "closed";
    }

    if (bot->tradePartner() || player->tradePartner() || bot->activePlayerTradeTransaction() || player->activePlayerTradeTransaction())
    {
        return "busy";
    }

    if (action == "check")
    {
        return "ready";
    }

    if (action != "invite" || bot->loc.zone != player->loc.zone || distance(bot->loc.p, player->loc.p) > 6.0f)
    {
        return "away";
    }

    GP_CLI_COMMAND_TRADE_REQ request{};
    request.UniqueNo = player->id;
    request.ActIndex = player->targid;
    if (inject(entry, request) && bot->tradePartner() == player && bot->TradePending.initiator)
    {
        entry->pearlRecipient = playerId;
        entry->pearlInvite    = bot->TradePending.invitedAt;
        return "open";
    }

    return "busy";
}

// The ordinary request and trade responses run through the same handlers as a player's. Preview the
// bot's own pearl on Start. Create the loose copy only within Make, so a timeout, disconnect or refused
// invitation never leaves a spare item in either bag. The worn pearl never leaves its equipment slot.
void answerPearlTrade(MapSession* session, CCharEntity* player, CCharEntity* bot, const GP_CLI_COMMAND_TRADE_RES* response)
{
    const auto kind = static_cast<GP_CLI_COMMAND_TRADE_RES_KIND>(response->Kind);
    if (kind != GP_CLI_COMMAND_TRADE_RES_KIND::Start && kind != GP_CLI_COMMAND_TRADE_RES_KIND::Make)
    {
        response->process(session, player);
        return;
    }

    const auto requested = ::lua["BotRequestedPearl"].get<sol::optional<sol::protected_function>>();
    if (!requested || !requested->valid())
    {
        PlayerTradeTransaction::cancel(bot);
        return;
    }

    auto result = (*requested)(CLuaBaseEntity(bot), CLuaBaseEntity(player), false);
    if (!result.valid() || result.get_type() != sol::type::number)
    {
        PlayerTradeTransaction::cancel(bot);
        return;
    }

    const auto shellId = result.get<uint32>();
    if (!canBringPearl(bot, player, shellId) || bot->loc.zone != player->loc.zone || distance(bot->loc.p, player->loc.p) > 6.0f)
    {
        PlayerTradeTransaction::cancel(bot);
        return;
    }

    auto* source = bot->getLinkshell(SLOT_LINK2);
    if (kind == GP_CLI_COMMAND_TRADE_RES_KIND::Start)
    {
        if (!player->activePlayerTradeTransaction())
        {
            response->process(session, player);
            if (player->activePlayerTradeTransaction())
            {
                player->pushPacket<GP_SERV_COMMAND_ITEM_TRADE_LIST>(source, 1, 1);
            }
        }

        return;
    }

    auto* transaction = player->activePlayerTradeTransaction();
    if (!transaction || !transaction->offered(player).empty() || !transaction->offered(bot).empty())
    {
        PlayerTradeTransaction::cancel(bot);
        return;
    }

    auto       copy = ItemClaimTransaction::start(bot);
    const auto slot = copy->give(xi::Container::Inventory, xi::items::clone(*source), Silence::Yes);
    if (!slot)
    {
        PlayerTradeTransaction::cancel(bot);
        return;
    }

    GP_CLI_COMMAND_TRADE_LIST offer{};
    offer.ItemNum    = 1;
    offer.ItemNo     = ITEMID::LINKPEARL;
    offer.ItemIndex  = *slot;
    offer.TradeIndex = 1;
    if (!inject(botOf(bot->id), offer))
    {
        PlayerTradeTransaction::cancel(bot);
        return;
    }

    const auto listed = transaction->offered(bot);
    if (listed.size() != 1 || listed.front().transactionSlot != 1 || listed.front().itemId != ITEMID::LINKPEARL ||
        listed.front().qty != 1 || !transaction->offered(player).empty())
    {
        PlayerTradeTransaction::cancel(bot);
        return;
    }

    transaction->accept(bot);
    response->process(session, player);
    if (!pearlFor(player, shellId))
    {
        return; // The stock trade refused the transfer. The loose copy rolls back with its claim.
    }

    if (copy->commit())
    {
        auto confirmed = (*requested)(CLuaBaseEntity(bot), CLuaBaseEntity(player), true);
        if (!confirmed.valid())
        {
            sol::error err = confirmed;
            ShowErrorFmt("[bots] Linkpearl delivered, membership update failed: {}", err.what());
        }
        else if (confirmed.get_type() != sol::type::number || confirmed.get<uint32>() != shellId)
        {
            ShowErrorFmt("[bots] Linkpearl {} delivered to {}, missing confirmation", shellId, player->id);
        }
    }
}

// Identify the specific invitation, including its time. Neither a subsequent trade between the
// same characters nor a player-initiated gift qualifies for this exception.
auto handlePearlResponse(MapSession* session, CCharEntity* player, CBasicPacket& packet) -> bool
{
    const auto type = packet.getType();
    if ((type != 0x033 && type != 0x034) || player->TradePending.initiator || hardcoreutils::isBotPlayer(player))
    {
        return false;
    }

    auto* bot = player->tradePartner();
    if (!bot)
    {
        return false;
    }

    auto* entry = botOf(bot->id);
    if (!entry || !bot->TradePending.initiator || entry->pearlRecipient != player->id ||
        entry->pearlInvite != bot->TradePending.invitedAt || entry->pearlInvite != player->TradePending.invitedAt)
    {
        return false;
    }

    if (!entry->online || entry->zoning || charOf(entry) != bot)
    {
        PlayerTradeTransaction::cancel(bot);
        return true;
    }

    if (type == 0x034)
    {
        // A positive quantity includes gil in slot zero. Cancel before the stock handler can
        // stage the first offer. Clearing a slot cannot turn the cancelled exchange back on.
        if (packet.as<GP_CLI_COMMAND_TRADE_LIST>()->ItemNum > 0)
        {
            PlayerTradeTransaction::cancel(bot);
        }

        return true;
    }

    answerPearlTrade(session, player, bot, packet.as<GP_CLI_COMMAND_TRADE_RES>());
    return true;
}

void drainPackets(Bot* b)
{
    CCharEntity* PChar = charOf(b);
    if (!PChar)
    {
        return;
    }

    // popPacket (not clearPacketList) keeps the server's own bookkeeping right (pending position updates etc.)
    while (!PChar->isPacketListEmpty())
    {
        std::ignore = PChar->popPacket();
    }
}

auto rotationTowards(const position_t& from, const position_t& to) -> uint8
{
    const float angle = std::atan2(-(to.z - from.z), to.x - from.x);
    float       turn  = angle / (2.0f * 3.14159265f);
    if (turn < 0)
    {
        turn += 1.0f;
    }

    return static_cast<uint8>(static_cast<int>(turn * 256.0f) & 0xFF);
}

// Use the ordinary rest-off handler first. A failed request must not be
// followed by a movement packet; keep the route and retry at a bounded rate.
bool endBotRest(Bot* b)
{
    CCharEntity* character = charOf(b);
    if (!character || !b->online || character->isDead()) return false;
    const bool effect = character->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Healing);
    const bool pose = character->animation == xi::Animation::Healing;
    if (!effect && !pose)
    {
        b->standRetryAt = {};
        b->standWaitLogged = false;
        return true;
    }
    const auto now = timer::now();
    if (now < b->standRetryAt) return false;
    b->standRetryAt = now + std::chrono::seconds(1);
    if (effect)
    {
        if (pose)
        {
            GP_CLI_COMMAND_CAMP off{};
            off.Mode = static_cast<uint32_t>(GP_CLI_COMMAND_CAMP_MODE::Off);
            inject(b, off);
        }
        else
        {
            // A missing rest animation makes the packet validator reject /heal
            // off. Remove only Healing through its normal effect-loss callback.
            character->StatusEffectContainer->DelStatusEffectSilent(xi::StatusEffect::Healing);
        }
    }
    const bool stillHealing = character->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Healing);
    if (!stillHealing && character->animation == xi::Animation::Healing)
    {
        // Repair only an orphaned healing pose, never a cast/death/event pose.
        character->animation = character->PAI && character->PAI->IsEngaged() ? xi::Animation::Attack : xi::Animation::None;
        character->updatemask |= UPDATE_HP;
        ShowInfoFmt("[bots-rest] {} repaired an orphaned resting pose", character->getName());
    }
    if (stillHealing || character->animation == xi::Animation::Healing)
    {
        if (!b->standWaitLogged) ShowInfoFmt("[bots-rest] {} waiting for rest to end before moving", character->getName());
        b->standWaitLogged = true;
        return false;
    }
    character->updatemask |= UPDATE_HP;
    if (character->loc.zone) character->loc.zone->UpdateEntityPacket(character, ENTITY_UPDATE, UPDATE_HP);
    ShowInfoFmt("[bots-rest] {} stopped resting; standing state published", character->getName());
    b->standRetryAt = {};
    b->standWaitLogged = false;
    return true;
}

void sendPosition(Bot* b, const position_t& p, uint8 rotation, bool moving, float dt)
{
    GP_CLI_COMMAND_POS pkt{};
    pkt.x         = p.x;
    pkt.z         = p.y; // the client sends height in the middle (see 0x015_pos.cpp: "Not a typo")
    pkt.y         = p.z;
    pkt.dir       = static_cast<int8_t>(rotation);
    pkt.RunMode   = 1;
    if (CCharEntity* PChar = charOf(b))
    {
        if (moving)
        {
            // Match CPathFind's animation clock (0x35, or 0x28 with a speed
            // change, per logic tick). Keep fractional units at our faster rate.
            const float unitsPerTick = PChar->GetSpeed() != PChar->UpdateSpeed() ? 40.0f : 53.0f;
            const float tickSeconds  = std::chrono::duration<float>(kLogicUpdateInterval).count();
            b->moveCounter = std::fmod(b->moveCounter + unitsPerTick * dt / tickSeconds, 8192.0f);
        }
        pkt.MoveFlame  = moving ? static_cast<uint16>(b->moveCounter) : 0;
        pkt.facetarget = PChar->m_TargID;
    }

    if (inject(b, pkt))
    {
        CCharEntity* PChar = charOf(b);
        if (PChar && PChar->loc.zone && (PChar->updatemask & UPDATE_POS))
        {
            // The normal PostTick broadcast is limited to the zone tick and a
            // 250 ms throttle. Publish each accepted bot step on its 100 ms timer.
            // Use the normal zone broadcaster to preserve visibility/spawn rules.
            uint8 mask = UPDATE_POS;
            const auto now = timer::now();
            // Animation lives in the general/HP section, not in UPDATE_POS.
            // Include it on departure and whenever a state update is pending.
            if ((PChar->updatemask & UPDATE_HP) || now - b->lastWalkSent > std::chrono::milliseconds(300)) mask |= UPDATE_HP;
            PChar->loc.zone->UpdateEntityPacket(PChar, ENTITY_UPDATE, mask);
            b->lastWalkSent = now;
            // Keep HP pending for the normal owner/party status processing.
            PChar->updatemask &= ~UPDATE_POS;
        }
    }
}

// Refresh once per second; every bot in the same zone/instance shares the
// result. Town NPCs and bot sessions never enable the expensive behavior.
struct ZoneObservers
{
    timer::time_point refreshAt{};
    std::map<CZone*, std::map<CInstance*, bool>> observed;
};
auto& g_zoneObservers = *new ZoneObservers();

bool enhancedMovementFor(CCharEntity* character)
{
    if (!character || !character->loc.zone)
    {
        return false;
    }
    const auto now = timer::now();
    if (now >= g_zoneObservers.refreshAt)
    {
        g_zoneObservers.observed.clear();
        g_zoneObservers.refreshAt = now + std::chrono::seconds(1);
    }
    auto& instances = g_zoneObservers.observed[character->loc.zone];
    if (auto it = instances.find(character->PInstance); it != instances.end())
    {
        return it->second;
    }
    bool watched = false;
    character->loc.zone->ForEachCharInstance(character, [&](CCharEntity* player)
    {
        if (!botOf(player->id) && player->PSession && !player->PSession->shuttingDown)
        {
            watched = true;
        }
    });
    instances[character->PInstance] = watched;
    return watched;
}

// (2026-12-19) is it standing off the walking map (more than a step's tolerance from the ground under it)?
auto offWalkingMap(NavMesh* nav, const position_t& at, position_t& ground) -> bool
{
    const auto nearest = nav->findClosestValidPoint(at);
    if (!nearest)
    {
        return false;
    }

    ground = *nearest;
    return botnav::horizontalDistanceSquared(at, ground) > 0.15f * 0.15f || std::abs(at.y - ground.y) > 1.5f;
}

auto legacyPlanPath(CCharEntity* PChar, const position_t& goal) -> std::vector<position_t>
{
    std::vector<position_t> out;
    CZone*                  PZone = PChar->loc.zone;
    if (!PZone || !PZone->navMesh())
    {
        out.push_back(goal); // no walking map here: straight line
        return out;
    }

    // Both ends are put on walkable ground first: a spot a little off the walking map made the search fail, and
    // the old fallback was a straight line to the goal - through walls, off ledges, across water.
    auto*      nav   = PZone->navMesh();
    position_t start = PChar->loc.p;
    position_t end   = goal;
    if (!nav->validPosition(start))
    {
        if (auto p = nav->findClosestValidPoint(start))
        {
            start = *p;
        }
    }

    if (!nav->validPosition(end))
    {
        if (auto p = nav->findClosestValidPoint(end))
        {
            end = *p;
        }
    }

    bool found = false;
    if (auto result = nav->findPath(start, end, 0.5f, AvoidLinks::No))
    {
        found = true;
        for (const auto& point : result->points)
        {
            // the first points are where it already stands: walking "to" them made it twitch at every new plan
            if (out.empty() && distance(PChar->loc.p, point.position) < 0.4f)
            {
                continue;
            }

            out.push_back(point.position);
        }
    }

    if (!found)
    {
        // no route: as far as the ground allows towards the goal, never through a wall (an empty plan = it stays put)
        if (auto p = nav->findFurthestValidPoint(start, end))
        {
            if (distance(PChar->loc.p, *p) > 0.75f)
            {
                out.push_back(*p);
            }
        }
    }

    return out;
}

// (2026-12-19, Discord Dexee: a squad mate stayed "Springfielda") a deleted character (accid 0) keeps its row and its name, and does not
// hold that name: it is renamed to _<charid>, as at the character creation (login_helpers.cpp characterCreationError).
void freeDeletedName(const std::string& name)
{
    db::preparedStmt("UPDATE chars SET charname = CONCAT('_', charid) WHERE charname = ? AND accid = 0", name);
}

auto planPath(CCharEntity* PChar, const position_t& goal) -> std::vector<position_t>
{
    if (!enhancedMovementFor(PChar))
    {
        return legacyPlanPath(PChar, goal);
    }
    std::vector<position_t> out;
    auto* nav = PChar->loc.zone ? PChar->loc.zone->navMesh() : nullptr;
    if (!nav)
    {
        return out;
    }

    // Bounded ground projection only. Never snap a bot to a distant polygon
    // and join it by an unchecked straight line through the intervening wall.
    position_t start = PChar->loc.p;
    position_t end = goal;
    const auto groundStart = nav->findClosestValidPoint(start);
    const auto groundEnd = nav->findClosestValidPoint(end);
    // (2026-12-19) a member standing a little off the walking map (by a wall, or set down there by a warp or a call)
    // never walked again: the start was refused. Within stepOnReach of the ground, with no wall in between, the plan
    // starts there and the first leg steps back onto it (stepMovement walks that leg straight).
    const bool startOk = groundStart && std::abs(start.y - groundStart->y) <= 1.5f &&
                         (botnav::horizontalDistanceSquared(start, *groundStart) <= 0.75f * 0.75f || travel::canStepOnto(PChar->loc.zone, start, *groundStart));
    if (!startOk || !groundEnd ||
        botnav::horizontalDistanceSquared(end, *groundEnd) > 0.75f * 0.75f || std::abs(end.y - groundEnd->y) > 2.0f)
    {
        return out;
    }
    start = *groundStart;
    end = *groundEnd;
    if (auto result = nav->findPath(start, end, 0.6f, AvoidLinks::Yes))
    {
        for (const auto& point : result->points)
        {
            if (out.empty() && distance(PChar->loc.p, point.position) < 0.05f)
            {
                continue;
            }
            out.push_back(point.position);
        }
    }
    // No direct-line fallback: failed or missing navigation means wait.
    return out;
}

// it walks a path travel::plan made
auto onTravelPath(const Bot* b) -> bool
{
    return b->travelEnd && !b->path.empty() && distance(b->path.back(), *b->travelEnd) < 0.01f;
}

// it is on a hop of that path (never planned from there: the walking map has no ground under it)
auto onHop(const Bot* b) -> bool
{
    return b->hopTo && onTravelPath(b) && b->pathIdx < b->path.size() && distance(b->path[b->pathIdx], *b->hopTo, true) < 0.3f;
}

// The time planning may take in a movement tick (100 ms): many bodies that set off together, or that a monster stops
// together, wait in line (g_travelLine).
constexpr float PlanMsPerTick = 6.0f;

struct TravelLoad
{
    uint64 tick   = 0;
    float  spent  = 0.0f; // milliseconds in this tick
    uint32 plans  = 0;    // since BotTravelStats was last read
    uint32 waited = 0;
    float  total  = 0.0f;
    float  most   = 0.0f;
};

TravelLoad g_travelLoad;
auto&      g_travelLine = *new std::deque<uint32>(); // (never freed, as g_bots)

auto mayPlan() -> bool
{
    if (g_travelLoad.tick != g_moveTick)
    {
        g_travelLoad.tick  = g_moveTick;
        g_travelLoad.spent = 0.0f;
    }

    return g_travelLoad.spent < PlanMsPerTick;
}

// it stands before the same monster, on the way to the same goal, and neither moved: the answer is the same
auto sameBarrier(Bot* b, CCharEntity* PChar, const position_t& goal) -> bool
{
    constexpr float same = 2.0f;
    if (!b->travelBarrier || !b->path.empty() || timer::now() > b->travelBarrier->until ||
        distance(b->travelBarrier->goal, goal) > same * 2.0f || distance(b->travelBarrier->bodyAt, PChar->loc.p) > 0.5f)
    {
        return false;
    }

    // (and no other one comes near where it waits)
    const travel::Watchers watchers(PChar, 60.0f);
    if (watchers.of(PChar->loc.p, travelpath::CalmMargin, false))
    {
        return false;
    }

    bool there = false;
    PChar->loc.zone->ForEachMobInstance(PChar, [&](CMobEntity* PMob)
                                        {
                                            there = there || (PMob->id == b->travelBarrier->monsterId && distance(PMob->loc.p, b->travelBarrier->monsterAt) <= same &&
                                                              travel::noticeRange(PMob, PChar) > 0.0f);
                                        });
    return there;
}

// plans the way and sets off
auto travelTo(Bot* b, CCharEntity* PChar, const position_t& goal) -> travel::Plan
{
    travel::Plan plan;
    if (sameBarrier(b, PChar, goal))
    {
        plan.state   = "blocked";
        plan.monster = b->travelBarrier->monster;
        return plan;
    }

    mayPlan(); // (this tick's account)
    const auto begun  = timer::now();
    plan              = travel::plan(PChar, goal);
    const float took  = std::chrono::duration<float, std::milli>(timer::now() - begun).count();
    g_travelLoad.most = std::max(g_travelLoad.most, took);
    g_travelLoad.spent += took;
    g_travelLoad.total += took;
    ++g_travelLoad.plans;

    b->followId       = 0;
    b->followReserved = false;
    b->followSlot     = -1;
    b->combatReserved = false;
    b->path           = plan.path;
    b->pathIdx        = 0;
    b->drops          = plan.drops;
    b->travelGoal     = goal;
    // (each body at its own moment, so they do not all look ahead in one tick)
    b->travelLookAt = timer::now() + travel::LookInterval + std::chrono::milliseconds(PChar->id % 5 * 100);
    b->travelEnd.reset();
    b->travelBarrier.reset();
    b->travelWaits = plan.state == "blocked";
    if (!b->path.empty())
    {
        b->travelEnd = b->path.back();
    }
    else if (plan.state == "blocked")
    {
        // (cornered: nothing better to go to just now)
        b->travelLookAt  = timer::now() + std::chrono::seconds(5);
        b->travelBarrier = TravelBarrier{ plan.monsterId, plan.monster, plan.monsterAt, PChar->loc.p, goal, timer::now() + std::chrono::seconds(30) };
    }

    return plan;
}

// it is planned in its turn
void waitForTravel(Bot* b, const position_t& goal)
{
    if (!b->travelWish)
    {
        g_travelLine.push_back(b->charId);
        ++g_travelLoad.waited;
    }

    b->travelWish = TravelWish{ goal, timer::now(), std::nullopt, {} };
}

// Its body asks: planned at once when no one waits, else in its turn, and told when it asks again.
auto askTravel(Bot* b, CCharEntity* PChar, const position_t& goal) -> travel::Answer
{
    const auto now   = timer::now();
    auto&      wish  = b->travelWish;
    b->travelAskedAt = now;
    if (wish && wish->answer)
    {
        // (a goal that moves on: it walks to where that was, the caller asks again when it is far enough off)
        const float same = [&]
        {
            if (!b->path.empty())
            {
                return 30.0f;
            }

            return 3.0f;
        }();
        const bool holds = now - wish->answered < std::chrono::seconds(5) && distance(wish->goal, goal) <= same;
        const auto told  = *wish->answer;
        wish.reset();
        if (holds)
        {
            return told;
        }
    }

    if (!wish && !onHop(b) && g_travelLine.empty() && mayPlan())
    {
        return travelTo(b, PChar, goal);
    }

    waitForTravel(b, goal);
    travel::Answer busy;
    busy.state = "busy";
    return busy;
}

// Those in line, once a movement tick: one at least. A body that has not asked again for a while does something else now (it
// fights, say), and is passed over.
void serveTravel()
{
    constexpr auto      patience = std::chrono::seconds(10);
    bool                any      = false;
    std::vector<uint32> later; // (on a hop: planned from where that ends)
    while (!g_travelLine.empty() && (!any || mayPlan()))
    {
        Bot* b = botOf(g_travelLine.front());
        g_travelLine.pop_front();
        CCharEntity* PChar = charOf(b);
        if (!b || !b->travelWish || b->travelWish->answer)
        {
            continue;
        }

        if (!PChar || !b->online || b->zoning || PChar->isDead() || !PChar->loc.zone || PChar->PAI->IsEngaged() ||
            timer::now() - b->travelWish->asked > patience)
        {
            b->travelWish.reset();
            continue;
        }

        if (onHop(b))
        {
            later.push_back(b->charId);
            continue;
        }

        any                     = true;
        b->travelWish->answer   = travelTo(b, PChar, b->travelWish->goal);
        b->travelWish->answered = timer::now();
    }

    g_travelLine.insert(g_travelLine.end(), later.begin(), later.end());
}

// Its hop is over before its end (told to do something else): down at the landing, for the walking map has no ground under it
// and no way can be planned from there. Not when it was placed elsewhere meanwhile.
void endHop(Bot* b)
{
    CCharEntity* PChar = charOf(b);
    if (b->hopTo && PChar && PChar->loc.zone && b->moveZone == PChar->getZone() && distance(PChar->loc.p, b->movePos) <= 0.05f)
    {
        sendPosition(b, *b->hopTo, PChar->loc.p.rotation, false, 0.0f);
    }

    b->hopTo.reset();
}

// it does something else now
void endTravel(Bot* b)
{
    endHop(b);
    b->travelEnd.reset();
    b->drops.clear();
    b->travelBarrier.reset();
    b->travelWish.reset();
    b->travelWaits = false;
}

// planned again for a monster that moved: now, or in its turn
void lookedAgain(Bot* b, CCharEntity* PChar)
{
    if (b->travelWish && !b->travelWish->answer)
    {
        return; // (it waits for its turn already)
    }

    if (g_travelLine.empty() && mayPlan())
    {
        travelTo(b, PChar, b->travelGoal);
        return;
    }

    b->travelWish.reset();
    waitForTravel(b, b->travelGoal);
}

// Monsters move, and one may walk up to where it waits for another: it goes to the next calm place then.
void lookAround(Bot* b, CCharEntity* PChar)
{
    const auto now = timer::now();
    if (!b->travelWaits || !b->path.empty() || now < b->travelLookAt || PChar->PAI->IsEngaged() ||
        now - b->travelAskedAt > std::chrono::seconds(30))
    {
        return;
    }

    constexpr float room = travelpath::CalmMargin / 2.0f;
    b->travelLookAt      = now + travel::LookInterval;
    const travel::Watchers watchers(PChar, travel::LookAhead * 2.0f);
    if (watchers.of(PChar->loc.p, room, false))
    {
        lookedAgain(b, PChar);
    }
}

// Every LookInterval it looks at the next LookAhead yalms of its way, and plans again when a monster would notice it there
// now. It walks on meanwhile, or stops when there is no way (the caller asks again and hears why).
void lookAhead(Bot* b, CCharEntity* PChar)
{
    const auto now = timer::now();
    if (now < b->travelLookAt || !onTravelPath(b) || onHop(b))
    {
        return;
    }

    b->travelLookAt = now + travel::LookInterval;
    const travel::Watchers watchers(PChar, travel::LookAhead * 2.0f);
    auto* const            map = travel::mapOf(PChar->loc.zone);
    if (watchers.empty() || !map)
    {
        return;
    }

    travelpath::Tread tread(map->query, travelpath::groundAt(map->query, travel::toMesh(PChar->loc.p)));
    position_t        from   = PChar->loc.p;
    float             walked = 0.0f;
    for (std::size_t i = b->pathIdx; i < b->path.size() && walked < travel::LookAhead; ++i)
    {
        const position_t& to     = b->path[i];
        const float       length = distance(from, to);
        const int         count  = std::max(1, static_cast<int>(std::ceil(length / 2.0f)));
        for (int step = 1; step <= count && walked + length * static_cast<float>(step - 1) / static_cast<float>(count) < travel::LookAhead; ++step)
        {
            const float      f = static_cast<float>(step) / static_cast<float>(count);
            const position_t line(from.x + (to.x - from.x) * f, from.y + (to.y - from.y) * f, from.z + (to.z - from.z) * f, 0, 0);
            const auto       at    = travel::fromMesh(tread.to(travel::toMesh(line)).at);
            const float      slack = [&]
            {
                if (distance(at, b->travelGoal) < travelpath::GoalReach)
                {
                    return travelpath::GoalRoom;
                }

                return travel::LookSlack;
            }();
            if (watchers.of(at, -slack, walked + length * f < travel::LookNear))
            {
                lookedAgain(b, PChar);
                return;
            }
        }

        walked += length;
        from = to;
    }
}

// (2026-12-19, Discord Yurial, Hexblood: New tanks ran away from Trick Attack) players: count real players too. A new spot keeps clear of
// them; a spot it already has is not given up because a player steps up to it (to stand behind it for Trick Attack).
auto combatOccupants(CCharEntity* PChar, bool players = true) -> std::vector<position_t>
{
    std::vector<position_t> occupied;
    // The zone/instance already owns this list. Do not scan the global bot
    // population for every reservation in every fight.
    PChar->loc.zone->ForEachCharInstance(PChar, [&](CCharEntity* other)
    {
        if (other == PChar || other->isDead())
        {
            return;
        }
        Bot* otherBot = botOf(other->id);
        if (!otherBot && !players)
        {
            return;
        }
        if (!otherBot || otherBot->path.empty())
        {
            occupied.push_back(other->loc.p);
        }
        if (otherBot && otherBot->online && !otherBot->zoning && otherBot->followReserved && otherBot->followId != 0)
        {
            occupied.push_back(otherBot->followGoal);
        }
        if (!otherBot || !otherBot->online || otherBot->zoning || !otherBot->combatReserved)
        {
            return;
        }
        if (otherBot->combatManual)
        {
            if (timer::now() < otherBot->combatExpires || !otherBot->path.empty())
            {
                occupied.push_back(otherBot->combatGoal);
            }
            return;
        }
        CBaseEntity* target = other->GetEntity(otherBot->followTarg);
        if (!target || target->id != otherBot->followId || target->objtype != TYPE_MOB ||
            static_cast<CBattleEntity*>(target)->isDead())
        {
            return;
        }
        position_t reserved = target->loc.p;
        reserved.x += otherBot->combatOffset.x;
        reserved.y += otherBot->combatOffset.y;
        reserved.z += otherBot->combatOffset.z;
        occupied.push_back(reserved);
    });
    return occupied;
}

// Explicit ability/camp destinations use the same claims as normal following.
// A nearby alternative must still be walkable and reachable; the room to others is a wish (botnav::Gaps).
// besidePlayers: the place is meant to be close to a player (the Trick Attack partner spot), so players do not push it aside.
// exactGap: (2026-12-19) this very point with this room to others, or nothing: refused, what it was doing goes on (the caller has another
// point: the arc behind the monster, bots.lua behindTurn).
bool reserveCombatDestination(Bot* b, CCharEntity* PChar, const position_t& wanted, bool besidePlayers = false, std::optional<float> exactGap = std::nullopt)
{
    if (!enhancedMovementFor(PChar))
    {
        b->followId = 0;
        b->followReserved = false;
        b->followSlot = -1;
        b->combatReserved = false;
        b->combatManual = false;
        b->path = legacyPlanPath(PChar, wanted);
        b->pathIdx = 0;
        return !b->path.empty();
    }
    // Camp/ability callers often repeat an unchanged destination every second.
    // Keep the existing route/arrival, also when somebody stepped close to it since (2026-12-19).
    if (b->combatReserved && b->combatManual && distance(b->combatGoal, wanted) <= 0.15f &&
        (!b->path.empty() || distance(PChar->loc.p, b->combatGoal) <= 0.15f))
    {
        b->combatExpires = timer::now() + std::chrono::seconds(5);
        return true;
    }
    const auto occupied = combatOccupants(PChar, !besidePlayers);
    auto* nav = PChar->loc.zone->navMesh();
    std::vector<position_t> noWay; // (no route there: not planned again with less room)
    const auto accept = [&](position_t& candidate, const float gap, bool& crowded)
    {
        auto ground = nav ? nav->findClosestValidPoint(candidate) : std::nullopt;
        if (!ground || botnav::horizontalDistanceSquared(candidate, *ground) > 0.35f * 0.35f ||
            std::abs(candidate.y - ground->y) > 2.0f || !botnav::separated(*ground, noWay, 0.01f))
        {
            return false;
        }
        if (!botnav::separated(*ground, occupied, gap))
        {
            crowded = true;
            return false;
        }
        candidate = *ground;
        if (distance(PChar->loc.p, candidate) <= 0.15f)
        {
            b->path.clear();
            return true;
        }
        auto path = planPath(PChar, candidate);
        if (path.empty() || distance(path.back(), candidate) > 0.1f)
        {
            noWay.push_back(candidate);
            return false;
        }
        b->path = std::move(path);
        b->pathIdx = 0;
        return true;
    };
    std::optional<position_t> selected;
    if (exactGap)
    {
        position_t exact   = wanted;
        bool       crowded = false;
        if (!accept(exact, *exactGap, crowded))
        {
            return false;
        }
        selected = exact;
    }
    else
    {
        const float angle = std::atan2(PChar->loc.p.z - wanted.z, PChar->loc.p.x - wanted.x);
        selected          = botnav::chooseSpacedPosition(wanted, 0.0f, angle, 0.8f, accept);
    }
    b->followId = 0;
    b->followReserved = false;
    b->followSlot = -1;
    b->combatReserved = selected.has_value();
    b->combatManual = true;
    b->combatExpires = timer::now() + std::chrono::seconds(5);
    if (selected)
    {
        b->combatGoal = *selected;
    }
    else
    {
        b->path.clear();
    }
    return selected.has_value();
}

void reserveCombatPosition(Bot* b, CCharEntity* PChar, CBattleEntity* target)
{
    if (!enhancedMovementFor(PChar))
    {
        b->combatReserved = false;
        b->combatManual = false;
        b->path = legacyPlanPath(PChar, target->loc.p);
        b->pathIdx = 0;
        return;
    }
    // the spot it has: it keeps it while the monster stands, whoever steps close (2026-12-19); when the monster moves, it goes along
    // unless another bot is in the way. A new one keeps clear of players too (combatOccupants)
    auto       occupied = combatOccupants(PChar, false);
    position_t held = target->loc.p;
    held.x += b->combatOffset.x;
    held.y += b->combatOffset.y;
    held.z += b->combatOffset.z;
    if (b->combatReserved && !b->combatManual && std::abs(b->combatDistance - b->followDist) < 0.1f &&
        distance(held, b->combatGoal) <= 0.15f &&
        (!b->path.empty() || distance(PChar->loc.p, b->combatGoal) <= 0.15f))
    {
        return; // stationary target and a valid route/arrival: no navmesh search
    }
    b->combatManual = false;

    auto* nav = PChar->loc.zone->navMesh();
    const bool melee = b->followDist < 5.0f;
    const float maxRadius = melee ? std::max(1.8f, PChar->GetMeleeRange(target) - 0.4f) : b->followDist + 0.8f;
    const float radius = melee ? std::clamp(std::max(b->followDist, target->modelHitboxSize + 0.8f), 1.8f, maxRadius) : b->followDist;
    std::vector<position_t> noWay; // (no route there: not planned again with less room)
    const auto accept = [&](position_t& candidate, const float gap, bool& crowded)
    {
        if (!nav)
        {
            return false;
        }
        auto ground = nav->findClosestValidPoint(candidate);
        if (!ground || botnav::horizontalDistanceSquared(candidate, *ground) > 0.35f * 0.35f ||
            std::abs(candidate.y - ground->y) > 2.0f || !botnav::separated(*ground, noWay, 0.01f) ||
            (melee && distance(*ground, target->loc.p) > maxRadius))
        {
            return false;
        }
        if (!botnav::separated(*ground, occupied, gap))
        {
            crowded = true;
            return false;
        }
        candidate = *ground;
        if (distance(PChar->loc.p, candidate) <= 0.15f)
        {
            b->path.clear();
            return true;
        }
        auto path = planPath(PChar, candidate);
        if (path.empty() || distance(path.back(), candidate) > 0.1f)
        {
            noWay.push_back(candidate);
            return false; // a partial path is not a reachable combat slot
        }
        b->path = std::move(path);
        b->pathIdx = 0;
        return true;
    };

    position_t candidate = target->loc.p;
    candidate.x += b->combatOffset.x;
    candidate.y += b->combatOffset.y;
    candidate.z += b->combatOffset.z;
    // Keep a valid reservation rather than choosing a fresh side every turn.
    bool crowded = false;
    bool found = b->combatReserved && std::abs(b->combatDistance - b->followDist) < 0.1f && accept(candidate, botnav::KeepGap, crowded);
    if (!found)
    {
        occupied = combatOccupants(PChar); // (accept reads it)
        const float angle = std::atan2(PChar->loc.p.z - target->loc.p.z, PChar->loc.p.x - target->loc.p.x);
        if (auto chosen = botnav::chooseSpacedPosition(target->loc.p, radius, angle, maxRadius, accept))
        {
            candidate = *chosen;
            found = true;
        }
    }
    b->combatReserved = found;
    b->combatDistance = b->followDist;
    if (found)
    {
        b->combatGoal = candidate;
        b->combatOffset.x = candidate.x - target->loc.p.x;
        b->combatOffset.y = candidate.y - target->loc.p.y;
        b->combatOffset.z = candidate.z - target->loc.p.z;
    }
    else
    {
        b->path.clear(); // nowhere to stand or no way there: wait

        // (2026-12-13, Discord Jaymz: a puller stood still on its way to a monster) still far from it, the exact spot does not
        // matter yet: towards the walkable ground nearest to it, by the same strict route. Closer than this, or already at the
        // distance it fights from (a mage standing far), it waits, as above.
        constexpr float ApproachFrom = 8.0f;
        if (nav && distance(PChar->loc.p, target->loc.p) > std::max(ApproachFrom, maxRadius))
        {
            if (const auto ground = nav->findClosestValidPoint(target->loc.p))
            {
                b->path    = planPath(PChar, *ground);
                b->pathIdx = 0;
            }
        }
    }
}

struct LeaderFollowTrail
{
    CZone* zone = nullptr;
    CInstance* instance = nullptr;
    timer::time_point lastSeen{};
    timer::time_point lastMovement{};
    botnav::FollowTrail<position_t> trail;
};
auto& g_followTrails = *new std::map<uint32, LeaderFollowTrail>();

void reserveFollowPosition(Bot* b, CCharEntity* character, CCharEntity* leader)
{
    auto& state = g_followTrails[leader->id];
    const auto now = timer::now();
    if (state.zone != leader->loc.zone || state.instance != leader->PInstance ||
        now - state.lastSeen > std::chrono::seconds(10) ||
        botnav::horizontalDistanceSquared(state.trail.newest(), leader->loc.p) > 20.0f * 20.0f)
    {
        state.trail.reset(leader->loc.p, -static_cast<float>(leader->loc.p.rotation) * 2.0f * 3.14159265f / 256.0f);
        state.zone = leader->loc.zone;
        state.instance = leader->PInstance;
    }
    const bool leaderMoved = botnav::horizontalDistanceSquared(state.trail.newest(), leader->loc.p) >= 0.6f * 0.6f;
    if (leaderMoved) state.lastMovement = now;
    state.trail.update(leader->loc.p);
    state.lastSeen = now;
    const auto occupied = combatOccupants(character);
    std::vector<int> taken;
    int following = 1; // (this bot, and every other one that follows this leader now)
    character->loc.zone->ForEachCharInstance(character, [&](CCharEntity* other)
    {
        Bot* follower = botOf(other->id);
        if (follower && follower != b && follower->online && !follower->zoning && !other->isDead() && follower->followId == leader->id)
        {
            ++following;
            if (follower->followReserved)
            {
                taken.push_back(follower->followSlot);
            }
        }
    });
    auto* nav = character->loc.zone->navMesh();
    // (alliances, 2026-12-14) rows: more than FollowRowsAbove follow and the leader stands still. Otherwise as before.
    const auto trySlotIn = [&](int slot, bool narrow, bool rows)
    {
        if (std::find(taken.begin(), taken.end(), slot) != taken.end()) return false;
        const position_t candidate = [&]
        {
            if (rows)
            {
                return botnav::followRowPosition(state.trail, slot, b->followDist);
            }

            return botnav::followPosition(state.trail, slot, narrow, b->followDist);
        }();
        // Reuse an unchanged destination and route. Facing in place never moves the trail.
        if (b->followReserved && slot == b->followSlot && narrow == b->followNarrow && rows == b->followRows &&
            distance(candidate, b->followGoal) <= 0.6f && botnav::separated(b->followGoal, occupied, 1.5f) &&
            (!b->path.empty() || distance(character->loc.p, b->followGoal) <= 0.3f)) return true;
        auto ground = nav ? nav->findClosestValidPoint(candidate) : std::nullopt;
        if (!ground || botnav::horizontalDistanceSquared(candidate, *ground) > 0.35f * 0.35f ||
            std::abs(candidate.y - ground->y) > 2.0f || !botnav::separated(*ground, occupied, 1.5f)) return false;
        if (distance(character->loc.p, *ground) <= 0.3f) b->path.clear();
        else
        {
            auto path = planPath(character, *ground);
            if (path.empty() || distance(path.back(), *ground) > 0.1f) return false;
            b->path = std::move(path);
            b->pathIdx = 0;
        }
        if (narrow && (!b->followReserved || !b->followNarrow)) b->followNarrowUntil = now + std::chrono::seconds(3);
        b->followSlot = slot;
        b->followNarrow = narrow;
        b->followRows = rows;
        b->followGoal = *ground;
        b->followReserved = true;
        return true;
    };
    const auto trySlot = [&](int slot, bool narrow)
    {
        return trySlotIn(slot, narrow, false);
    };
    constexpr int FollowSlots = 18;
    // (2026-12-15) rows only with alliances switched on: off, the line of before them
    if (botnav::FollowInRows(following, now - state.lastMovement > std::chrono::seconds(1), squad::alliance::SwitchedOn()))
    {
        if (b->followSlot >= 0 && b->followRows && trySlotIn(b->followSlot, false, true)) return;
        for (int slot = 0; slot < FollowSlots; ++slot)
        {
            if (b->followRows && slot == b->followSlot) continue;
            if (trySlotIn(slot, false, true)) return;
        }
        // (no free place in the rows here: the line, as before)
    }
    const bool keepNarrow = b->followNarrow &&
        (now - state.lastMovement > std::chrono::seconds(1) || now < b->followNarrowUntil);
    if (b->followSlot >= 0)
    {
        if (keepNarrow && trySlot(b->followSlot, true)) return;
        if (trySlot(b->followSlot, false)) return;
        if (trySlot(b->followSlot, true))
        {
            b->followNarrowUntil = now + std::chrono::seconds(3);
            return;
        }
    }
    // (alliances, 2026-12-13) a place behind the player for each of the 17 members of an alliance: with 12, five of them
    // found no free place, stood still, and were only brought along by the catch-up rule. (2026-12-14) 12 with alliances
    // switched off, as before them
    const int lineSlots = botnav::FollowLineSlots(squad::alliance::SwitchedOn());
    for (int slot = 0; slot < lineSlots; ++slot)
    {
        if (slot == b->followSlot) continue;
        if (trySlot(slot, false) || trySlot(slot, true)) return;
    }
    b->followReserved = false;
    b->path.clear(); // no reachable free spot: wait, never collapse onto the leader
}

// a travelling body stands at a ledge of its path (or where the walking map is cut), and its next point is the landing: that
// drop, its landing on the walking map there, or nothing
auto dropAt(Bot* b, CCharEntity* PChar, const position_t& at, const position_t& next) -> std::optional<travelpath::Drop<position_t>>
{
    auto* nav = PChar->loc.zone->navMesh();
    if (!nav || !onTravelPath(b))
    {
        return std::nullopt;
    }

    for (const auto& drop : b->drops)
    {
        if (!travelpath::atDrop(at, next, drop))
        {
            continue;
        }

        const auto ground = nav->findClosestValidPoint(drop.landing);
        if (!ground || botnav::horizontalDistanceSquared(*ground, drop.landing) > 0.15f * 0.15f || std::abs(ground->y - drop.landing.y) > 0.5f)
        {
            return std::nullopt;
        }

        auto made    = drop;
        made.landing = *ground;
        return made;
    }

    return std::nullopt;
}

void stepMovement(Bot* b, float dt)
{
    CCharEntity* PChar = charOf(b);
    if (!PChar || !PChar->loc.zone || PChar->isDead())
    {
        return;
    }

    const bool enhanced = enhancedMovementFor(PChar);
    if (b->enhancedMovement != enhanced)
    {
        b->enhancedMovement = enhanced;
        b->followReserved = false;
        b->followSlot = -1;
        b->combatReserved = false;
        b->combatManual = false;
        b->followRepath = {};
        if (b->followId != 0)
        {
            b->path.clear(); // re-plan when a player enters or leaves this zone
        }
    }

    // (2026-12-14, the owner: the puller is slow to start for home) its song has landed: only the animation is left, which moving
    // cannot cancel (CMagicState::HasMoved is asked when the cast ends). Out on a camp pull (bots.lua holdForPull) it walks then.
    const bool sungAndPulling = PChar->PAI && PChar->PAI->IsCurrentState<CMagicState>() && PChar->PAI->GetCurrentState()->IsCompleted() &&
                                PChar->GetLocalVar("GAMBIT_PULLING") > static_cast<uint32>(std::time(nullptr));

    // moving cancels a spell, a shot and an item: a bot that is casting (a cure on you, say) stands still until it is done
    if (PChar->PAI && ((PChar->PAI->IsCurrentState<CMagicState>() && !sungAndPulling) || PChar->PAI->IsCurrentState<CRangeState>() || PChar->PAI->IsCurrentState<CItemState>()))
    {
        return;
    }

    // Follow decisions are throttled independently of the smooth movement tick.
    if (b->followId != 0)
    {
        CBaseEntity* PTarget = PChar->GetEntity(b->followTarg);
        if (!PTarget || PTarget->id != b->followId || PTarget->loc.zone != PChar->loc.zone ||
            (PTarget->objtype == TYPE_MOB && static_cast<CBattleEntity*>(PTarget)->isDead()))
        {
            b->followId = 0;
            b->followReserved = false;
            b->followSlot = -1;
            b->combatReserved = false;
            b->path.clear();
        }
        else if (enhanced && PTarget->objtype == TYPE_MOB)
        {
            b->followReserved = false;
            b->followSlot = -1;
            if (timer::now() >= b->followRepath)
            {
                reserveCombatPosition(b, PChar, static_cast<CBattleEntity*>(PTarget));
                b->followRepath = timer::now() + std::chrono::milliseconds(b->combatReserved || !b->path.empty() ? 1000 : 3000);
            }
        }
        else if (enhanced && PTarget->objtype == TYPE_PC && !botOf(PTarget->id))
        {
            b->combatReserved = false;
            b->combatManual = false;
            if (timer::now() >= b->followRepath)
            {
                reserveFollowPosition(b, PChar, static_cast<CCharEntity*>(PTarget));
                b->followRepath = timer::now() + std::chrono::milliseconds(b->followReserved ? 500 : 2000);
            }
        }
        else
        {
            b->followReserved = false;
            b->combatReserved = false;
            const float d = distance(PChar->loc.p, PTarget->loc.p);
            if (d <= b->followDist)
            {
                b->path.clear();
            }
            else if (!(b->path.empty() && d <= b->followDist + 0.8f) && timer::now() >= b->followRepath)
            {
                b->path = planPath(PChar, PTarget->loc.p);
                b->pathIdx = 0;
                b->followRepath = timer::now() + std::chrono::milliseconds(1000);
            }
        }
    }

    if (b->path.empty() || b->pathIdx >= b->path.size())
    {
        b->path.clear();
        lookAround(b, PChar);
        return;
    }

    if (!endBotRest(b)) return; // no walking until the server confirms rest has ended

    lookAhead(b, PChar); // (travel: a monster in its way since it set off)
    if (b->path.empty())
    {
        return;
    }

    // (2026-12-07, manual test: bots riding along fell behind your chocobo) a mounted character's speed is sent at half its
    // pace (CBattleEntity::UpdateSpeed: map.MOUNT_SPEED / 2, the client doubles it), so a riding bot walked at 0.8 of its run
    const float paceUnits = [&]
    {
        if (PChar->isMounted())
        {
            return PChar->GetSpeed() * 2.0f;
        }

        return static_cast<float>(PChar->GetSpeed());
    }();
    // Debt is kept only while the bot walks on from where its last tick left it, on consecutive ticks: it is dropped
    // when it stopped (arrived, cast, rested, died, speed 0) or was placed elsewhere (Lua, a teleport, a zone change).
    const bool continuing = b->moveTick != 0 && b->moveTick + 1 == g_moveTick && b->moveZone == PChar->getZone() &&
                            distance(PChar->loc.p, b->movePos) <= 0.05f;
    // the walking time owed: one interval when it sets off, else this tick's time and what earlier ticks could not walk
    const float owed = [&]
    {
        if (!continuing)
        {
            return std::min(dt, TickSeconds);
        }

        return b->moveDebt + dt;
    }();
    // One update walks at most CatchUpFactor intervals; the rest waits for the next ones. (A cap per update, not per
    // second: under load the timer runs in bunches, a long gap then short ones, and a cap scaled by each gap fell behind.)
    const float stepSeconds = std::min(owed, TickSeconds * CatchUpFactor);
    float       budget      = g_runYalmsPerSec * (paceUnits / 50.0f) * stepSeconds;
    position_t  pos         = PChar->loc.p;
    uint8       rot         = pos.rotation;
    // (a travelling body walks on the ground and takes its ledges whether a player is in the area or not)
    const bool grounded = enhanced || onTravelPath(b);
    if (b->hopTo && !onHop(b))
    {
        b->hopTo.reset(); // (it was given another path)
    }

    while (budget > 0 && b->pathIdx < b->path.size())
    {
        const position_t& next = b->path[b->pathIdx];
        // measured flat: the ground check sets the height, so a waypoint a little above or below the ground counts as
        // reached (in 3D a short step never got closer than that height, and the bot stood still with its path left)
        const float       d    = distance(pos, next, true);
        if (d > 0.05f)
        {
            // (straight above or below, the direction is undefined: keep the facing it had)
            rot = rotationTowards(pos, next);
        }

        // a travelling body on a hop: over ground the walking map lacks (a steep bank), at its walking pace
        if (b->hopTo)
        {
            const float step  = std::min({ d, budget, MaxSubStepYalms });
            const auto  floor = [mesh = PChar->loc.zone->xiMesh()](const float x, const float y, const float z) -> std::optional<float>
            {
                const auto hit = mesh->query(x, y, z);
                if (!hit)
                {
                    return std::nullopt;
                }

                return hit->y;
            };
            const auto to = *b->hopTo;
            pos           = travelpath::hopStep(pos, to, step, floor);
            budget -= std::max(step, 0.05f);
            if (distance(pos, to, true) < 0.001f)
            {
                b->hopTo.reset();
                ++b->pathIdx;
            }

            continue;
        }

        // at a ledge of a travelling body's path: one quick fall to the landing, as a player falls. The 1.5 yalm height limit
        // of a walking step is passed for this step only; the landing must be on the walking map.
        if (!b->drops.empty())
        {
            if (const auto drop = dropAt(b, PChar, pos, next))
            {
                if (drop->hop && distance(pos, drop->landing, true) > travelpath::HopStep)
                {
                    b->hopTo = drop->landing;
                    continue;
                }

                if (!drop->hop)
                {
                    ShowInfoFmt("[bots] {} takes a jump link ({:.1f} yalms down) at {:.1f} {:.1f} {:.1f}", PChar->getName(), drop->landing.y - pos.y, pos.x, pos.y, pos.z);
                }

                pos = drop->landing;
                ++b->pathIdx;
                break; // (the fall is this update's move)
            }
        }

        position_t wanted = pos;
        const float step = std::min({ d, budget, MaxSubStepYalms });
        if (d > 0.001f)
        {
            const float f = step / d;
            wanted.x += (next.x - pos.x) * f;
            wanted.y += (next.y - pos.y) * f;
            wanted.z += (next.z - pos.z) * f;
        }
        else
        {
            // straight above or below it: step onto it, the ground check sets the height
            wanted.x = next.x;
            wanted.y = next.y;
            wanted.z = next.z;
        }
        position_t checked = pos;
        auto* nav = PChar->loc.zone->navMesh();
        checked = wanted;
        if (grounded && (!nav || !botnav::groundStep(pos, wanted, checked, [nav](const position_t& from, const position_t& to, position_t& result)
                                                     {
                                                         return nav->moveAlongSurface(from, to, result);
                                                     })))
        {
            // a travelling body's step along a wall or a steep bank: taken when it still comes closer to the corner
            position_t slid{};
            if (nav && onTravelPath(b) && nav->moveAlongSurface(pos, wanted, slid) && std::abs(slid.y - pos.y) <= 2.5f &&
                distance(slid, next, true) <= d - step * 0.4f)
            {
                pos = slid;
                budget -= step;
                continue;
            }

            // a travelling body passes a corner within a yalm that the check cannot land on: the inset path puts corners on poly
            // edges, where the projection can slide away, and the same plan would come back every time
            position_t ground{};
            const bool off = nav && offWalkingMap(nav, pos, ground);
            if (nav && !off && onTravelPath(b) && d <= 1.0f && b->pathIdx + 1 < b->path.size())
            {
                ++b->pathIdx;
                continue;
            }

            // (2026-12-19) off the walking map (planPath allowed the start, canStepOnto), it walks straight back onto
            // the nearest ground first: the ground check slid every step to the map's edge and refused it, so a member
            // by a wall never moved again. The path's own first point may lie further in (the corridor keeps clear of walls).
            if (!nav || b->pathIdx != 0 || !off || !travel::canStepOnto(PChar->loc.zone, pos, ground))
            {
                b->path.clear();
                b->followRepath = timer::now() + std::chrono::milliseconds(1000);
                break;
            }

            if (botnav::horizontalDistanceSquared(next, ground) > 0.15f * 0.15f || std::abs(next.y - ground.y) > 0.5f)
            {
                b->path.insert(b->path.begin(), ground); // (next is a reference into the path: the loop reads it again)
                continue;
            }

            checked = wanted;
        }
        pos = checked;
        budget -= step;
        if (d <= step + 0.001f)
        {
            ++b->pathIdx;
        }

        // following: stop at the follow distance
        if (b->followId != 0 && !b->combatReserved && !b->followReserved)
        {
            if (CBaseEntity* PTarget = PChar->GetEntity(b->followTarg))
            {
                if (distance(pos, PTarget->loc.p) <= b->followDist)
                {
                    b->path.clear();
                    break;
                }
            }
        }
    }

    const bool moved = distance(PChar->loc.p, pos) > 0.001f;
    if (moved)
    {
        sendPosition(b, pos, rot, true, stepSeconds);
    }
    if (b->pathIdx >= b->path.size())
    {
        b->path.clear();
    }

    // (review) the debt is kept only when the server took the step: a refused position (charmed, disappearing, a
    // placement pending) leaves loc.p where it was, and a standing bot must not run up debt
    const bool taken = moved && distance(PChar->loc.p, pos) <= 0.001f;
    if (taken && !b->path.empty())
    {
        b->moveDebt = std::min(owed - stepSeconds, MaxDebtSeconds);
        b->moveTick = g_moveTick;
        b->moveZone = PChar->getZone();
        b->movePos  = PChar->loc.p;
    }
    else
    {
        b->moveDebt = 0.0f;
        b->moveTick = 0;
    }
}

// Walking bots are stepped on their own timer, ten times a second, instead of from the zone logic tick (400 ms).
// The client draws exactly the positions it is sent, so small steps at a client's rate are what makes a bot run.
void stepWalkingBots()
{
    static timer::time_point last = timer::now();
    const auto               now  = timer::now();
    const float              dt   = std::min(TickSeconds * CatchUpFactor + MaxDebtSeconds, std::chrono::duration<float>(now - last).count());
    last                          = now;
    ++g_moveTick;

    {
    for (auto& [id, b] : g_bots)
    {
        if (b->online && !b->zoning && (!b->path.empty() || b->followId != 0 || b->travelWaits))
        {
            stepMovement(b.get(), dt);
        }
    }    }

    serveTravel();
}

void upsertSessionRow(Bot* b, CZone* PZone, CCharEntity* PChar)
{
    // Never delete-then-insert here. accounts_parties has a foreign key on accounts_sessions(charid) with
    // ON DELETE CASCADE, so deleting the session row on every zone change also deleted the bot's party row:
    // after any area change the server no longer found its party and dropped it (bot parties fell apart, a bot
    // that joined you left your party as soon as it zoned, Level Sync was refused). A real client keeps its row.
    //
    // The row also says which map server the character is on (address + port). The world server delivers tells,
    // party and linkshell messages by that. A bot's row had port 0, an address nothing listens on: every /tell to
    // a bot came back "not received", and messages for a party of bots only went nowhere.
    uint8        key[20]{};
    const uint32 ip   = PZone ? PZone->GetIP() : 0;
    const uint16 port = PZone ? PZone->GetPort() : 0;

    // LoadChar registers equipped pearls before a fresh login has a session
    // row to update. Publish only accepted memberships, in their actual slots.
    auto* first  = PChar->PLinkshell1 ? PChar->getLinkshell(SLOT_LINK1) : nullptr;
    auto* second = PChar->PLinkshell2 ? PChar->getLinkshell(SLOT_LINK2) : nullptr;
    db::preparedStmt("INSERT INTO accounts_sessions(accid,charid,session_key,server_addr,server_port,client_addr,version_mismatch,"
                     "linkshellid1,linkshellrank1,linkshellid2,linkshellrank2) "
                     "VALUES(?,?,?,?,?,?,?,?,?,?,?) "
                     "ON DUPLICATE KEY UPDATE server_addr = VALUES(server_addr), server_port = VALUES(server_port), version_mismatch = 0, "
                     "linkshellid1 = VALUES(linkshellid1), linkshellrank1 = VALUES(linkshellrank1), "
                     "linkshellid2 = VALUES(linkshellid2), linkshellrank2 = VALUES(linkshellrank2)",
                     b->accId, b->charId, key, ip, port, 0, 0,
                     first ? PChar->PLinkshell1->getID() : 0u, first ? first->GetLSType() : 0,
                     second ? PChar->PLinkshell2->getID() : 0u, second ? second->GetLSType() : 0);
}

// the crystal that is the Home Point of a bot of this nation that set none (homepoint.lua)
auto nationHome(const xi::Nation nation) -> std::optional<std::pair<xi::ZoneId, position_t>>
{
    switch (nation)
    {
        case xi::Nation::Sandoria:
            return std::pair{ xi::ZoneId::PortSanDoria, position_t{ -66.077f, -4, -104.948f, 0, 192 } };
        case xi::Nation::Bastok:
            return std::pair{ xi::ZoneId::BastokMines, position_t{ 39, 0, -43, 0, 0 } };
        case xi::Nation::Windurst:
            return std::pair{ xi::ZoneId::WindurstWoods, position_t{ 9, -2, 0, 0, 0 } };
        default:
            return std::nullopt;
    }
}

void setHome(CCharEntity* PChar, const xi::ZoneId zone, const position_t& pos)
{
    const auto result = db::preparedStmt("UPDATE chars SET home_zone = ?, home_rot = ?, home_x = ?, home_y = ?, home_z = ? WHERE charid = ?",
                                         zone,
                                         pos.rotation,
                                         pos.x,
                                         pos.y,
                                         pos.z,
                                         PChar->id);
    if (!result || result->rowsAffected() != 1)
    {
        ShowWarningFmt("[bots] Could not update the Home Point of {}", PChar->getName());
        return;
    }

    PChar->profile.home_point.destination = zone;
    PChar->profile.home_point.p           = pos;
}

// A new bot starts beside its caller. With the opening cutscene disabled,
// charCreate binds that spot as its Home Point, even inside a Spire. None
// of these four lobbies has a Home Point. Use a crystal in the nation's city
// for affected bots, including old recruits.
// One that never set a Home Point gets the same: after a fall it would be sent to area 0, which leads nowhere.
void repairHomePoint(CCharEntity* PChar)
{
    if (!PChar)
    {
        return;
    }

    switch (PChar->profile.home_point.destination)
    {
        case xi::ZoneId::Unknown:
        case xi::ZoneId::SpireOfHolla:
        case xi::ZoneId::SpireOfDem:
        case xi::ZoneId::SpireOfMea:
        case xi::ZoneId::SpireOfVahzl:
            break;
        default:
            return;
    }

    if (const auto home = nationHome(PChar->profile.nation))
    {
        setHome(PChar, home->first, home->second);
    }
}

// The areas of an expansion that is switched off sleep until a player enters (zoneutils::LoadZoneList). A bot that logged out in
// one, or was sent to area 0 by a Home Point it never set, comes back at its Home Point; when that sleeps too, at its
// nation's.
void leaveSleepingArea(CCharEntity* PChar)
{
    auto& loc = PChar->loc;
    if (loc.destination != xi::ZoneId::Unknown && zoneutils::GetZone(loc.destination) != nullptr)
    {
        return;
    }

    const auto& home = PChar->profile.home_point;
    if (home.destination != xi::ZoneId::Unknown && zoneutils::GetZone(home.destination) != nullptr)
    {
        loc.destination = home.destination;
        loc.p           = home.p;
    }
    else if (const auto start = nationHome(PChar->profile.nation))
    {
        loc.destination = start->first;
        loc.p           = start->second;
    }
    else
    {
        return;
    }

    loc.boundary        = 0;
    PChar->m_moghouseID = 0;
    db::preparedStmt("UPDATE chars SET pos_zone = ?, pos_rot = ?, pos_x = ?, pos_y = ?, pos_z = ?, moghouse = 0, boundary = 0 WHERE charid = ?",
                     loc.destination,
                     loc.p.rotation,
                     loc.p.x,
                     loc.p.y,
                     loc.p.z,
                     PChar->id);
}

// Log in / zone in: the same packets the test framework (and a real client) send.
auto zoneIn(Bot* b) -> bool
{
    auto* scheduler = findScheduler();
    if (!scheduler)
    {
        return false;
    }

    if (!b->session)
    {
        b->session = std::make_unique<MapSession>();
    }

    MapSession* s = b->session.get();
    s->scheduler   = scheduler;
    s->charID      = b->charId;
    s->accountID   = b->accId;
    s->blowfish.status = BLOWFISH_PENDING_ZONE;
    s->PChar.reset();
    s->PChar = charutils::LoadChar(b->charId);
    if (!s->PChar)
    {
        return false;
    }

    CCharEntity* PChar = s->PChar.get();
    PChar->PSession    = s;
    if (!b->zoning) // a log in, not a change of area
    {
        repairHomePoint(PChar);
        leaveSleepingArea(PChar);
    }

    if (zoneutils::GetZone(PChar->loc.destination) == nullptr)
    {
        ShowWarningFmt("[bots] {}: zone {} is not loaded on this map server", PChar->getName(), PChar->loc.destination);
        s->PChar.reset();
        return false;
    }

    upsertSessionRow(b, zoneutils::GetZone(PChar->loc.destination), PChar);

    GP_CLI_COMMAND_LOGIN login{};
    login.UniqueNo = b->charId;
    if (!inject(b, login))
    {
        return false;
    }

    GP_CLI_COMMAND_ZONE_TRANSITION transition{};
    transition.unknown00 = 2;
    transition.unknown01 = 0;
    inject(b, transition);

    b->online   = PChar->loc.zone != nullptr;
    b->zoning   = false;
    b->lastStep = timer::now();
    b->path.clear();
    endTravel(b);
    drainPackets(b);

    // (2026-12-15, Discord jamiehavok and Jaymz: "my squadmates all have ?s by their name") a bot character is new, so it
    // carried the New Adventurer "?" for its first hours of play time; bot players and squad mates' bodies never wear it
    if (b->online && !PChar->playerConfig.NewAdventurerOffFlg)
    {
        PChar->playerConfig.NewAdventurerOffFlg = true;
        PChar->updatemask |= UPDATE_HP;
        charutils::SavePlayerSettings(PChar);
    }

    return b->online;
}

void logout(Bot* b)
{
    CCharEntity* PChar = charOf(b);
    if (PChar && PChar->loc.zone)
    {
        persist::flush(PChar, IsLogout::Yes);
        charutils::SaveCharPosition(PChar);
        PChar->status = xi::Status::Shutdown;
        charutils::removeCharFromZone(PChar); // also drops it from its party
    }

    drainPackets(b);
    db::preparedStmt("DELETE FROM accounts_sessions WHERE charid = ?", b->charId);
    if (b->session)
    {
        b->session->PChar.reset();
    }

    b->online = false;
    b->zoning = false;
    b->path.clear();
    b->followId = 0;
    b->followReserved = false;
    b->followSlot = -1;
    b->combatReserved = false;
}

void callLua(const char* fn, CCharEntity* PChar, const sol::object& arg)
{
    const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
    if (!xiTable)
    {
        return;
    }

    const sol::optional<sol::table> botsTable = (*xiTable)["bots"].get<sol::optional<sol::table>>();
    if (!botsTable)
    {
        return;
    }

    sol::protected_function f = (*botsTable)[fn];
    if (f.valid())
    {
        auto result = f(CLuaBaseEntity(PChar), arg);
        if (!result.valid())
        {
            sol::error err = result;
            ShowErrorFmt("[bots] xi.bots.{}: {}", fn, err.what());
        }
    }
}

// (Squadmates V2, 2026-12-12, Discord MisterProfane) the player pressed OK on a trade to a bot: Lua (xi.bots.onTradeOffer,
// custom/v2/items.lua) names the trade slots the player keeps, gear given to a squad mate's body with "you keep the item" on or
// one of a kind. Those are taken out of the trade, so the piece never leaves the player's bag (augments, signature and all).
void releaseKeptGear(CCharEntity* PChar, CCharEntity* PBot, PlayerTradeTransaction* transaction)
{
    const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
    if (!xiTable)
    {
        return;
    }

    const sol::optional<sol::table> botsTable = (*xiTable)["bots"].get<sol::optional<sol::table>>();
    if (!botsTable)
    {
        return;
    }

    sol::protected_function f = (*botsTable)["onTradeOffer"];
    if (!f.valid())
    {
        return;
    }

    auto items = ::lua.create_table();
    for (const auto& offer : transaction->offered(PChar))
    {
        auto row    = ::lua.create_table();
        row["slot"] = offer.transactionSlot;
        row["id"]   = offer.itemId;
        row["qty"]  = offer.qty;
        items.add(row);
    }

    auto info     = ::lua.create_table();
    info["from"]  = std::string(PChar->getName());
    info["items"] = items;

    auto result = f(CLuaBaseEntity(PBot), info);
    if (!result.valid())
    {
        sol::error err = result;
        ShowErrorFmt("[bots] xi.bots.onTradeOffer: {}", err.what());
        return;
    }

    if (result.get_type() != sol::type::table)
    {
        return;
    }

    const sol::table keep = result;
    for (std::size_t i = 1; i <= keep.size(); ++i)
    {
        if (const sol::optional<int> slot = keep[i]; slot && *slot > 0 && *slot < static_cast<int>(PlayerTradeTransaction::MaxSlots))
        {
            transaction->setSlot(PChar, static_cast<uint8>(*slot), 0, 0, 0);
        }
    }
}

void callLuaPlain(const char* fn)
{
    const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
    if (!xiTable)
    {
        return;
    }

    const sol::optional<sol::table> botsTable = (*xiTable)["bots"].get<sol::optional<sol::table>>();
    if (!botsTable)
    {
        return;
    }

    sol::protected_function f = (*botsTable)[fn];
    if (f.valid())
    {
        auto result = f();
        if (!result.valid())
        {
            sol::error err = result;
            ShowErrorFmt("[bots] xi.bots.{}: {}", fn, err.what());
        }
    }
}

// ---- the friend list's mail: messages in xi_profile's mailboxes (accounts_messages), in PlayOnline's own format ----
// Worked out from four messages two real game clients sent each other on this server (2026-11-18: a friend request
// both ways, the "accepted" answer and a plain message). A row's name is the 72-byte message header in polcore's
// base64; its data is "<title>\x07<text>\0". The game reads a new message when xi_profile sends it the message notice
// (PresenceManager::pollBots does that for mail from bots) or when it logs in. Only the parts the clients filled in
// are set; everything else stays 0, as in theirs.
namespace polmail
{
constexpr uint64 PolIdMask = 0x1C273E4567891133ull; // XORed into both account ids of a header (xi_profile notices.cpp)
constexpr char   Alphabet[] = "TSG8IncW3HFKokOg79qzeCmZs2yBYEQVAUxR5rbwi4P@jMDLtpvad0f_J1hlN6uX";
constexpr uint8  Plain = 0, FriendRequest = 1, FriendAccepted = 9, FriendDeclined = 10;
// the titles the game writes (16 bytes at most: "Friend registration" is cut short in the client's own answer too)
constexpr const char* TitleRequest  = "Let's be friends";
constexpr const char* TitleAccepted = "Friend registrat";
constexpr const char* TitlePlain    = "FINAL FANTASY XI";

// polcore's base64: its own digits, and a short last group padded with its zero digit instead of '='
auto base64(const std::vector<uint8>& in) -> std::string
{
    std::string out;
    for (size_t i = 0; i < in.size(); i += 3)
    {
        const uint32 n = (static_cast<uint32>(in[i]) << 16) | (i + 1 < in.size() ? static_cast<uint32>(in[i + 1]) << 8 : 0u) |
                         (i + 2 < in.size() ? static_cast<uint32>(in[i + 2]) : 0u);
        for (int shift = 18; shift >= 0; shift -= 6)
        {
            out += Alphabet[(n >> shift) & 0x3F];
        }
    }

    return out;
}

void put(std::vector<uint8>& b, size_t at, uint64 value, size_t bytes)
{
    for (size_t i = 0; i < bytes; ++i)
    {
        b[at + i] = static_cast<uint8>(value >> (8 * i));
    }
}

// one stored message: { row name, row data }. summaryOf: the title whose first 15 letters go in the header (a
// client's "accepted" answer keeps the request's title there).
auto make(uint32 fromAcc, const std::string& fromName, uint32 toAcc, uint8 type, const std::string& title, const std::string& text,
          const std::string& summaryOf, uint32 seq, uint32 date) -> std::pair<std::string, std::string>
{
    std::string data = title.substr(0, 16);
    data += '\x07';
    data += text;
    data += '\0';

    std::vector<uint8> h(72, 0);
    put(h, 0, fromAcc ^ PolIdMask, 8);
    put(h, 8, toAcc ^ PolIdMask, 8);
    std::memcpy(h.data() + 16, fromName.data(), std::min<size_t>(fromName.size(), 15));
    std::memcpy(h.data() + 32, summaryOf.data(), std::min<size_t>(summaryOf.size(), 15));
    put(h, 48, seq, 4);
    put(h, 52, date, 4);
    put(h, 56, data.size(), 4);
    put(h, 62, (static_cast<uint64>(type & 0x1F) << 7) | 0x8000, 2);       // DataType 0, Type, Code 0, not online, valid
    put(h, 64, 1, 2);                                                        // ContentsId: FINAL FANTASY XI
    put(h, 66, 0x0002 | (summaryOf.size() > 15 ? 0x1000 : 0), 2);           // Language 1, title longer than its summary
    return { base64(h), data };
}

// (2026-11-22, Sunie: "bots don't recognize auto-translate text") Chat a player types to the bots (tells, party,
// linkshell, shouts) with auto-translate phrases in it arrives as raw bytes (FD 02 02 xx xx FD), which the bots and
// their chat AI read as garbage. The game's own table (autotranslate.cpp, the one squad.cpp uses for party chat) turns
// each phrase into "{ words }"; the braces are taken off, so what reaches Lua is the line as plain text.
auto plainChat(const std::string& raw) -> std::string
{
    if (raw.find('\xFD') == std::string::npos)
    {
        return raw;
    }

    const std::string text = autotranslate::replaceBytes(raw);
    std::string       out;
    out.reserve(text.size());
    for (std::size_t i = 0; i < text.size(); ++i)
    {
        if (text.compare(i, 2, "{ ") == 0)
        {
            // a phrase right after a word or another phrase: keep them apart
            if (!out.empty() && out.back() != ' ')
            {
                out += ' ';
            }

            ++i;
            continue;
        }

        if (text.compare(i, 2, " }") == 0)
        {
            ++i;
            continue;
        }

        out += text[i];
    }

    return out;
}

// the text of a stored message (after the title), printable letters only; auto-translate phrases are left out
auto textOf(const std::string& data) -> std::string
{
    const auto start = data.find('\x07');
    std::string out;
    bool translated = false;
    for (size_t i = start == std::string::npos ? 0 : start + 1; i < data.size() && data[i] != '\0'; ++i)
    {
        const auto c = static_cast<uint8>(data[i]);
        if (c == 0xFD)
        {
            translated = !translated;
        }
        else if (!translated && c >= 0x20 && c < 0x7F)
        {
            out += static_cast<char>(c);
        }
    }

    return out;
}
} // namespace polmail

auto& g_mailSeq = *new std::map<uint32, uint32>(); // [bot account] = its next message number (a client counts per session too)

// a bot's message into a player's mailbox (with the limits a game client meets in xi_profile)
auto postMail(Bot* b, uint32 toAcc, uint8 type, const std::string& title, const std::string& text, const std::string& summaryOf) -> bool
{
    if (auto rset = db::preparedStmt("SELECT COUNT(*) AS messages, COALESCE(SUM(sender_accid = ?), 0) AS mine FROM accounts_messages WHERE accid = ?", b->accId, toAcc);
        !rset || !rset->next() || rset->get<uint32>("messages") >= 100 || rset->get<uint32>("mine") >= 10)
    {
        return false;
    }

    const auto date        = static_cast<uint32>(std::time(nullptr));
    const auto [name, data] = polmail::make(b->accId, b->name, toAcc, type, title, text, summaryOf, g_mailSeq[b->accId]++, date);
    auto rset              = db::preparedStmt("INSERT IGNORE INTO accounts_messages(accid, name, sender_accid, type, data) VALUES(?, ?, ?, ?, ?)",
                                              toAcc, name, b->accId, type, data);
    return rset && rset->rowsAffected() == 1;
}

// a real player's account by character name (0: none)
auto playerAccount(const std::string& name) -> uint32
{
    if (auto rset = db::preparedStmt("SELECT accid FROM chars WHERE charname = ? AND accid < ? LIMIT 1", name, BotAccBase); rset && rset->next())
    {
        return rset->get<uint32>("accid");
    }

    return 0;
}

// the name an account goes by: its character that is on, else its first
auto playerNameOf(uint32 accId) -> std::string
{
    if (auto rset = db::preparedStmt("SELECT c.charname FROM chars c LEFT JOIN accounts_sessions s ON s.charid = c.charid "
                                     "WHERE c.accid = ? ORDER BY s.charid IS NULL, c.charid LIMIT 1",
                                     accId);
        rset && rset->next())
    {
        return rset->get<std::string>("charname");
    }

    return {};
}

// xi.bots.<fn>(bot, info) for the friend list's events
void callBotLua(const char* fn, CCharEntity* PBot, const sol::table& info)
{
    const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
    if (!xiTable)
    {
        return;
    }

    const sol::optional<sol::table> botsTable = (*xiTable)["bots"].get<sol::optional<sol::table>>();
    if (!botsTable)
    {
        return;
    }

    sol::protected_function f = (*botsTable)[fn];
    if (f.valid())
    {
        auto result = f(CLuaBaseEntity(PBot), info);
        if (!result.valid())
        {
            sol::error err = result;
            ShowErrorFmt("[bots] xi.bots.{}: {}", fn, err.what());
        }
    }
}

// a bot's mailbox: what real players sent it (a message, or the answer to its friend request). Read while it is on
// (Lua answers), then deleted, as a game client does. Friend requests are left to sweepFriendRequests.
void sweepBotMail()
{
    struct Mail
    {
        uint32      botAcc;
        std::string name;
        uint32      from;
        uint8       type;
        std::string data;
        uint32      botChar;
    };

    std::vector<Mail> mail;
    if (auto rset = db::preparedStmt("SELECT m.accid, m.name, m.sender_accid, m.type, m.data, c.charid FROM accounts_messages m "
                                     "JOIN chars c ON c.accid = m.accid "
                                     "WHERE m.accid >= ? AND m.sender_accid < ? AND m.type <> 1 LIMIT 50",
                                     BotAccBase, BotAccBase))
    {
        while (rset->next())
        {
            mail.push_back({ rset->get<uint32>("accid"), rset->get<std::string>("name"), rset->get<uint32>("sender_accid"),
                             rset->get<uint8>("type"), rset->getBlobBytes("data"), rset->get<uint32>("charid") });
        }
    }

    for (const auto& m : mail)
    {
        Bot*         b    = botOf(m.botChar);
        CCharEntity* PBot = (b && b->online && !b->zoning) ? charOf(b) : nullptr;
        if (PBot == nullptr)
        {
            continue; // (it reads its mail when it is on)
        }

        const auto from = playerNameOf(m.from);
        auto       info = ::lua.create_table();
        info["from"]    = from;
        if (m.type == polmail::Plain)
        {
            info["text"] = polmail::textOf(m.data);
            ShowInfoFmt("[bots] {} reads a message from {}", b->name, from);
            callBotLua("onMessage", PBot, info);
        }
        else if (m.type == polmail::FriendAccepted || m.type == polmail::FriendDeclined)
        {
            info["accepted"] = m.type == polmail::FriendAccepted;
            ShowInfoFmt("[bots] {} {} {}'s friend request", from, m.type == polmail::FriendAccepted ? "accepted" : "turned down", b->name);
            callBotLua("onFriendReply", PBot, info);
        }

        db::preparedStmt("DELETE FROM accounts_messages WHERE accid = ? AND name = ?", m.botAcc, m.name);
    }
}

// the friend list (served by xi_profile): a real player asked a bot to be friends. The bot answers while it is on
// (xi.bots.onFriendRequest decides: true = accept, false = turn down, nil = not yet, it asks again on a later sweep):
// the player's entry stops being pending and the bot lists the player too, the way xi_profile does it when a client
// accepts. xi_profile shows it to the player within a few seconds (PresenceManager::pollBots).
constexpr uint8 FriendListSize = 200;

void sweepFriendRequests()
{
    // a player took a bot off their friend list: the bot drops them too (as a real player would notice and do).
    // (Only accepted entries: a request the bot sent waits with no entry on the player's side yet.)
    db::preparedStmt("DELETE b FROM accounts_friends b "
                     "LEFT JOIN accounts_friends p ON p.accid = b.friend_accid AND p.blacklist = 0 AND p.friend_accid = b.accid "
                     "WHERE b.accid >= ? AND b.friend_accid < ? AND b.blacklist = 0 AND b.pending = 0 AND p.accid IS NULL",
                     BotAccBase, BotAccBase);

    // messages and answers real players sent to bots
    sweepBotMail();

    struct Request
    {
        uint32 accId;
        uint32 botAcc;
        uint32 botChar;
    };

    std::vector<Request> requests;
    if (auto rset = db::preparedStmt("SELECT f.accid, f.friend_accid, c.charid FROM accounts_friends f JOIN chars c ON c.accid = f.friend_accid "
                                     "WHERE f.blacklist = 0 AND f.pending = 1 AND f.accid < ? AND f.friend_accid >= ? LIMIT 100",
                                     BotAccBase, BotAccBase))
    {
        while (rset->next())
        {
            requests.push_back({ rset->get<uint32>("accid"), rset->get<uint32>("friend_accid"), rset->get<uint32>("charid") });
        }
    }

    for (const auto& r : requests)
    {
        Bot*         b    = botOf(r.botChar);
        CCharEntity* PBot = (b && b->online && !b->zoning) ? charOf(b) : nullptr;
        if (PBot == nullptr)
        {
            continue; // (it answers when it logs in)
        }

        std::string playerName;
        if (auto rset = db::preparedStmt("SELECT c.charname FROM chars c LEFT JOIN accounts_sessions s ON s.charid = c.charid "
                                         "WHERE c.accid = ? ORDER BY s.charid IS NULL, c.charid LIMIT 1",
                                         r.accId);
            rset && rset->next())
        {
            playerName = rset->get<std::string>("charname");
        }

        bool accept = true;
        bool later  = false;
        const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
        if (xiTable)
        {
            const sol::optional<sol::table> botsTable = (*xiTable)["bots"].get<sol::optional<sol::table>>();
            if (botsTable)
            {
                sol::protected_function f = (*botsTable)["onFriendRequest"];
                if (f.valid())
                {
                    auto info    = ::lua.create_table();
                    info["from"] = playerName;
                    auto result  = f(CLuaBaseEntity(PBot), info);
                    if (!result.valid())
                    {
                        sol::error err = result;
                        ShowErrorFmt("[bots] xi.bots.onFriendRequest: {}", err.what());
                    }
                    else if (result.get_type() == sol::type::boolean)
                    {
                        accept = result.get<bool>();
                    }
                    else
                    {
                        later = true; // (nil: it has not made up its mind; the request stays as it is)
                    }
                }
            }
        }

        // the request message the client left in the bot's mailbox is read now (also when it waits: unread
        // messages count against the sender's limit in xi_profile, and only the friend entry needs to wait)
        db::preparedStmt("DELETE FROM accounts_messages WHERE accid = ? AND sender_accid = ? AND type = ?", r.botAcc, r.accId, polmail::FriendRequest);
        if (later)
        {
            continue;
        }

        if (!accept)
        {
            db::preparedStmt("DELETE FROM accounts_friends WHERE accid = ? AND blacklist = 0 AND friend_accid = ? AND pending = 1", r.accId, r.botAcc);
            ShowInfoFmt("[bots] {} turned down a friend request from {}", b->name, playerName);
            continue;
        }

        db::preparedStmt("UPDATE accounts_friends SET pending = 0 WHERE accid = ? AND blacklist = 0 AND friend_accid = ?", r.accId, r.botAcc);

        // its own list: the player (kept if already there, else at its first free place)
        bool listed = false;
        std::vector<bool> used(FriendListSize, false);
        if (auto rset = db::preparedStmt("SELECT list_index, friend_accid FROM accounts_friends WHERE accid = ? AND blacklist = 0", r.botAcc))
        {
            while (rset->next())
            {
                const auto index = rset->get<uint32>("list_index");
                if (index < FriendListSize)
                {
                    used[index] = true;
                }

                listed = listed || rset->get<uint32>("friend_accid") == r.accId;
            }
        }

        if (listed)
        {
            db::preparedStmt("UPDATE accounts_friends SET pending = 0 WHERE accid = ? AND blacklist = 0 AND friend_accid = ?", r.botAcc, r.accId);
        }
        else
        {
            const auto it = std::find(used.begin(), used.end(), false);
            if (it == used.end())
            {
                continue;
            }

            const auto index = static_cast<uint32>(std::distance(used.begin(), it));
            db::preparedStmt("INSERT INTO accounts_friends(accid, blacklist, list_index, friend_accid, display_order, name, pending) VALUES(?, 0, ?, ?, ?, ?, 0)",
                             r.botAcc, index, r.accId, index, playerName.substr(0, 15));
        }

        // and answers the way a game client does: an "accepted" message (the player's list updates at once)
        postMail(b, r.accId, polmail::FriendAccepted, polmail::TitleAccepted, "", polmail::TitleRequest);
        ShowInfoFmt("[bots] {} and {} are now friends", b->name, playerName);
    }
}

void tickBot(Bot* b)
{
    CCharEntity* PChar = charOf(b);

    // zoning: the old zone is done with it -> log in to the new one
    if (b->zoning)
    {
        if (!PChar || PChar->loc.zone == nullptr)
        {
            if (timer::now() - b->zoneSince > std::chrono::milliseconds(500) && timer::now() >= b->retryAt)
            {
                if (!zoneIn(b))
                {
                    b->retryAt = timer::now() + std::chrono::seconds(2); // e.g. you are zoning too: try again
                    if (timer::now() - b->zoneSince > std::chrono::seconds(30))
                    {
                        ShowWarningFmt("[bots] {} could not finish zoning", b->charId);
                        logout(b);
                    }
                }
                else
                {
                    // a new character object in the new zone: its Lua brain (timers) must start again
                    callLua("onZoneIn", charOf(b), sol::lua_nil);
                }
            }
        }

        return;
    }

    if (!PChar || !b->online)
    {
        return;
    }

    // never stay inside an event (a bot has no window to watch a cutscene or pick a menu option)
    if (PChar->isInEvent() && PChar->currentEvent)
    {
        GP_CLI_COMMAND_EVENTEND end{};
        end.UniqueNo  = PChar->currentEvent->targetEntity ? PChar->currentEvent->targetEntity->id : PChar->id;
        end.ActIndex  = PChar->currentEvent->targetEntity ? PChar->currentEvent->targetEntity->targid : PChar->targid;
        end.EventPara = static_cast<uint16>(PChar->currentEvent->eventId);
        end.Mode      = static_cast<uint16>(GP_CLI_COMMAND_EVENTEND_MODE::End);
        end.EndPara   = 0;
        inject(b, end);
    }

    // a player invite held while the bot was in a bot party: leave, then let the normal handler deliver it
    if (const auto held = g_pendingPlayerInvites.find(b->charId); held != g_pendingPlayerInvites.end() && timer::now() >= held->second.at)
    {
        CCharEntity* PPlayer = zoneutils::GetChar(held->second.playerId);
        if (!PPlayer)
        {
            g_pendingPlayerInvites.erase(held);
        }
        else if (!PChar->PParty)
        {
            // Level Sync lingers 30 s after leaving a synced party, and the server refuses to invite anyone who has it
            PChar->StatusEffectContainer->DelStatusEffectSilent(xi::StatusEffect::LevelSync);
            GP_CLI_COMMAND_GROUP_SOLICIT_REQ req{};
            req.UniqueNo = b->charId;
            req.ActIndex = PChar->loc.zone == PPlayer->loc.zone ? PChar->targid : 0;
            req.Kind     = held->second.kind;
            req.process(PPlayer->PSession, PPlayer);
            g_pendingPlayerInvites.erase(held);
        }
        else if (!held->second.left)
        {
            GP_CLI_COMMAND_GROUP_LEAVE leave{};
            leave.Kind = PartyKind::Party;
            if (!inject(b, leave))
            {
                ShowInfoFmt("[bots] {} could not leave its party for {}'s invite", PChar->getName(), PPlayer->getName());
                g_pendingPlayerInvites.erase(held);
            }
            else
            {
                held->second.left = true;
                held->second.at   = timer::now() + std::chrono::milliseconds(1200);
            }
        }
        else
        {
            ShowInfoFmt("[bots] {} is still in a party; {}'s invite was dropped", PChar->getName(), PPlayer->getName());
            g_pendingPlayerInvites.erase(held);
        }
    }

    // a party invite: ask Lua (xi.bots.onInvite), or accept after a short pause
    if (b->invitePending && timer::now() >= b->inviteAt)
    {
        b->invitePending = false;
        const sol::optional<sol::table> xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
        bool handled = false;
        if (xiTable)
        {
            const sol::optional<sol::table> botsTable = (*xiTable)["bots"].get<sol::optional<sol::table>>();
            if (botsTable)
            {
                sol::protected_function f = (*botsTable)["onInvite"];
                handled                   = f.valid();
            }
        }

        if (handled)
        {
            callLua("onInvite", PChar, sol::make_object(::lua, b->inviterName));
        }
        else if (PChar->InvitePending.entity.UniqueNo != 0)
        {
            GP_CLI_COMMAND_GROUP_SOLICIT_RES res{};
            res.Res = static_cast<uint8_t>(GP_CLI_COMMAND_GROUP_SOLICIT_RES_RES::Accept);
            inject(b, res);
        }
    }

    // movement is not stepped here: stepWalkingBots() runs it on its own, faster timer
    drainPackets(b);
}

auto targetOf(const sol::object& o) -> CBaseEntity*
{
    if (o.is<CLuaBaseEntity*>())
    {
        if (auto* e = o.as<CLuaBaseEntity*>())
        {
            return e->GetBaseEntity();
        }
    }

    return nullptr;
}

auto action(uint32 charId, GP_CLI_COMMAND_ACTION_ACTIONID id, CBaseEntity* PTarget, uint32 param) -> bool
{
    Bot*         b     = botOf(charId);
    CCharEntity* PChar = charOf(b);
    if (!PChar || !b->online)
    {
        return false;
    }

    // (2026-12-21, Discord mark devlin) between two zones it has none, and the handler looks its target up there: "attack"
    // while a fallen mate was on its way to its Home Point crashed the map server
    if (PChar->loc.zone == nullptr)
    {
        return false;
    }

    // a resting bot stands up first: the server refuses every action from someone who is /healing
    // ("Invalid state: Healing"), which left bots sitting next to a monster they believed they were fighting
    if (PChar->animation == xi::Animation::Healing && id != GP_CLI_COMMAND_ACTION_ACTIONID::HomepointMenu)
    {
        if (!endBotRest(b)) return false;
    }

    GP_CLI_COMMAND_ACTION pkt{};
    pkt.UniqueNo = PTarget ? PTarget->id : PChar->id;
    pkt.ActIndex = PTarget ? PTarget->targid : PChar->targid;
    pkt.ActionID = id;
    switch (id)
    {
        case GP_CLI_COMMAND_ACTION_ACTIONID::CastMagic:
            pkt.CastMagic.SpellId = param;
            break;
        case GP_CLI_COMMAND_ACTION_ACTIONID::Weaponskill:
            pkt.Weaponskill.SkillId = param;
            break;
        case GP_CLI_COMMAND_ACTION_ACTIONID::JobAbility:
            pkt.JobAbility.SkillId = param;
            break;
        default:
            break;
    }

    return inject(b, pkt);
}

auto validName(const std::string& name) -> bool
{
    if (name.size() < 3 || name.size() > 15 || !std::isupper(static_cast<unsigned char>(name[0])))
    {
        return false;
    }

    for (char c : name)
    {
        if (!std::isalpha(static_cast<unsigned char>(c)))
        {
            return false;
        }
    }

    return true;
}

enum class IdSpace
{
    Account,
    Character,
};

// The database layer only accepts queries written out at compile time now, so the id space is chosen here
// instead of building the query from a table name.
auto nextId(const IdSpace space, uint32 base, uint32 end, bool strict = false) -> uint32
{
    uint32     id   = base;
    const auto rset = [&]()
    {
        if (space == IdSpace::Account)
        {
            return db::preparedStmt("SELECT MAX(id) AS m FROM accounts WHERE id >= ? AND id < ?", base, end);
        }
        return db::preparedStmt("SELECT MAX(charid) AS m FROM chars WHERE charid >= ? AND charid < ?", base, end);
    }();
    if (!rset || rset->rowsCount() == 0 || !rset->next())
    {
        if (strict)
        {
            throw std::runtime_error("bots: could not choose a new id");
        }
        return base;
    }

    if (!rset->isNull("m"))
    {
        id = std::max(base, rset->get<uint32>("m") + 1);
        if (strict && id >= end)
        {
            throw std::runtime_error("bots: no more ids");
        }
    }

    return id;
}

auto insertBotCharacter(uint32 accId, uint32 charId, const std::string& name, uint8 race, uint8 face, uint8 job, uint8 nation, uint16 zone, float x, float y, float z) -> bool
{
    // the same rows the login server writes for a new character (login_helpers.cpp saveCharacter)
    bool ok = db::preparedStmt("INSERT INTO chars(charid,accid,charname,pos_zone,nation,pos_x,pos_y,pos_z,playtime) VALUES(?,?,?,?,?,?,?,?,60)",
                               charId,
                               accId,
                               name,
                               zone,
                               nation,
                               x,
                               y,
                               z) != nullptr;
    ok      = ok && db::preparedStmt("INSERT INTO char_look(charid,face,race,size) VALUES(?,?,?,?)", charId, face, race, 0) != nullptr;
    ok      = ok && db::preparedStmt("INSERT INTO char_stats(charid,mjob) VALUES(?,?)", charId, job) != nullptr;
    // (database triggers may already have made some of these rows: same "ON DUPLICATE KEY" as the login server)
    ok = ok && db::preparedStmt("INSERT INTO char_exp(charid) VALUES(?) ON DUPLICATE KEY UPDATE charid = charid", charId) != nullptr;
    ok = ok && db::preparedStmt("INSERT INTO char_jobs(charid) VALUES(?) ON DUPLICATE KEY UPDATE charid = charid", charId) != nullptr;
    ok = ok && db::preparedStmt("INSERT INTO char_points(charid) VALUES(?) ON DUPLICATE KEY UPDATE charid = charid", charId) != nullptr;
    ok = ok && db::preparedStmt("INSERT INTO char_unlocks(charid) VALUES(?) ON DUPLICATE KEY UPDATE charid = charid", charId) != nullptr;
    ok = ok && db::preparedStmt("INSERT INTO char_profile(charid) VALUES(?) ON DUPLICATE KEY UPDATE charid = charid", charId) != nullptr;
    ok = ok && db::preparedStmt("INSERT INTO char_storage(charid) VALUES(?) ON DUPLICATE KEY UPDATE charid = charid", charId) != nullptr;

    ok = ok && db::preparedStmt("INSERT INTO char_flags(charid) VALUES(?) ON DUPLICATE KEY UPDATE disconnecting = disconnecting", charId) != nullptr;
    ok = ok && db::preparedStmt("DELETE FROM char_inventory WHERE charid = ?", charId) != nullptr;
    ok = ok && db::preparedStmt("INSERT INTO char_inventory(charid) VALUES(?)", charId) != nullptr;

    // NEW_ADVENTURER title: not a "first login", so no opening cutscene (as the test framework does)
    uint8 titles[sizeof(CCharEntity::m_TitleList)]{};
    addBit(206, titles, sizeof(titles));
    ok = ok && db::preparedStmt("UPDATE chars SET titles = ? WHERE charid = ?", titles, charId) != nullptr;
    return ok;
}

void registerCreatedBot(uint32 accId, uint32 charId, const std::string& name, uint16 zone)
{
    auto b         = std::make_unique<Bot>();
    b->charId      = charId;
    b->accId       = accId;
    b->name        = name;
    b->lastZone    = zone;
    g_bots[charId] = std::move(b);
}

// Check every table changed by character creation, including the char_insert trigger.
// A legacy nontransactional table would leave a partial character after rollback.
auto squadStorageReady() -> bool
{
    const auto tables = db::preparedStmt("SELECT COUNT(*) AS n FROM information_schema.tables "
                                         "WHERE table_schema = DATABASE() AND engine = 'InnoDB' AND table_name IN "
                                         "('accounts', 'chars', 'char_look', 'char_stats', 'char_exp', 'char_jobs', 'char_points', "
                                         "'char_unlocks', 'char_profile', 'char_storage', 'char_flags', 'char_inventory', "
                                         "'char_equip', 'char_history', 'char_pet', 'squad_mate', 'squad_body')");
    return tables && tables->next() && tables->get<uint32>("n") == 17;
}

// A first call creates one character and its ownership link in the same transaction.
// A refusal never recycles a bot, even one that looks incomplete. Lua can try another
// name on a collision. Only a committed character is visible to the bot scheduler.
auto createSquadBot(const std::string& name, uint8 race, uint8 face, uint8 job, uint8 nation, uint16 zone, float x, float y, float z, const sol::table& row) -> std::tuple<uint32, std::string, std::string>
{
    const auto owner = squadbody::number(row, "owner");
    const auto mate  = squadbody::number(row, "mate");
    if (!validName(name) || owner == 0 || mate == 0 || name != squadbody::text(row, "name"))
    {
        return { 0, "invalid squad character or owner", "" };
    }

    if (db::getDatabase().isInTransaction() || ::lua["SquadBodyEngine"].get_type() != sol::type::function ||
        ::lua["GetSquadBodies"].get_type() != sol::type::function || ::lua["SaveSquadBodies"].get_type() != sol::type::function ||
        !squadStorageReady())
    {
        return { 0, "squad ownership storage is unavailable", "" };
    }

    uint32      accId    = 0;
    uint32      charId   = 0;
    bool        inserted = false;
    std::string refused;
    std::string recovery;
    const auto  create = [&]()
    {
        // Every first caller must hold this card's lock before checking for a body.
        // A second attempt after a restart or a stale read cannot mint another one.
        const auto card = db::preparedStmt("SELECT m.id FROM squad_mate m JOIN chars c ON c.charid = m.charid "
                                           "WHERE m.id = ? AND m.charid = ? AND m.name = ? AND c.charname = ? "
                                           "AND c.accid > 0 AND c.accid < ? FOR UPDATE",
                                           mate,
                                           owner,
                                           squadbody::text(row, "mn"),
                                           squadbody::text(row, "on"),
                                           BotAccBase);
        if (!card || !card->next())
        {
            refused = "the squadmate or its owner could not be confirmed";
            return;
        }

        const auto linked = db::preparedStmt("SELECT body_charid FROM squad_body WHERE owner_charid = ? AND mate_id = ? FOR UPDATE", owner, mate);
        if (!linked)
        {
            refused = "the ownership link could not be checked";
            return;
        }
        if (linked->rowsCount() != 0)
        {
            refused  = "this squadmate already has a character. Try again";
            recovery = "reload";
            return;
        }

        const auto taken = db::preparedStmt("SELECT accid FROM chars WHERE charname = ? AND accid <> 0 LIMIT 1 FOR UPDATE", name);
        if (!taken)
        {
            refused = "the character name could not be checked";
            return;
        }
        if (taken->rowsCount() != 0)
        {
            refused = "that name is taken";
            return;
        }

        accId  = nextId(IdSpace::Account, BotAccBase, 0xFFFFFFFF, true);
        charId = nextId(IdSpace::Character, BotCharBase, BotCharEnd, true);
        if (!db::preparedStmt("UPDATE chars SET charname = CONCAT('_', charid) WHERE charname = ? AND accid = 0", name) ||
            !db::preparedStmt("INSERT INTO accounts (id, login, password) VALUES (?, ?, ?)", accId, fmt::format("bot_{}", accId), "!bot-account-no-login!") ||
            !insertBotCharacter(accId, charId, name, race, face, job, nation, zone, x, y, z))
        {
            throw std::runtime_error("bots: could not create the squad character");
        }

        squadbody::insert(charId, row);
        inserted = true;
    };
    const auto committed = db::transaction(create);

    if (!committed && !db::preparedStmt("ROLLBACK"))
    {
        // A witness from an open transaction could be our own uncommitted write.
        return { 0, "ownership could not be verified. Restart the map server", "uncertain" };
    }

    if (!inserted)
    {
        if (!refused.empty())
        {
            return { 0, refused, recovery };
        }
        return { 0, "could not save the character and its ownership", "" };
    }

    if (!committed)
    {
        // COMMIT may have succeeded even if its reply was lost. Only a fresh
        // read of the exact pair can distinguish this from a rollback.
        const auto witness = db::preparedStmt("SELECT c.charid FROM chars c JOIN squad_body b ON b.body_charid = c.charid "
                                              "WHERE c.charid = ? AND c.accid = ? AND c.charname = ? AND b.owner_charid = ? AND b.mate_id = ?",
                                              charId,
                                              accId,
                                              name,
                                              owner,
                                              mate);
        if (!witness)
        {
            return { 0, "ownership could not be verified. Restart the map server", "uncertain" };
        }
        if (!witness->next())
        {
            return { 0, "could not save the character and its ownership", "" };
        }
    }

    registerCreatedBot(accId, charId, name, zone);
    return { charId, "created", "" };
}

} // namespace

class BotsModule : public CPPModule
{
    void OnInit() override
    {
        // Sessions of an earlier server run are gone: clear their rows so /sea does not list ghosts
        db::preparedStmt("DELETE FROM accounts_sessions WHERE accid >= ?", BotAccBase);
        // The one-off migration of first-version bot ids is retired: it rewrote every table holding a charid,
        // which needs a query built at runtime, and the database layer now only accepts compile-time queries.
        // Every bot made since already lives in the new id range.

        // (2026-11-18, Reika) a PLAYER account made after the bots (a dual box account, from the setup script or the
        // game's own "create account") got the next id after the last bot, so it was loaded below as a bot and played
        // while its owner was away. Bot accounts are named bot_<id>; anything else in the bot range moves below it.
        if (auto rset = db::preparedStmt("SELECT id, login FROM accounts WHERE id >= ? AND login NOT LIKE 'bot\\_%' AND password <> '!bot-account-no-login!'", BotAccBase))
        {
            std::vector<uint32> misplaced;
            while (rset->next())
            {
                misplaced.push_back(rset->get<uint32>("id"));
            }

            for (const uint32 oldId : misplaced)
            {
                uint32 newId = 1000;
                if (auto top = db::preparedStmt("SELECT COALESCE(MAX(id), 999) AS m FROM accounts WHERE id < ?", BotAccBase); top && top->next())
                {
                    newId = std::max<uint32>(1000, top->get<uint32>("m") + 1);
                }

                // a copy of the account under the new id first (other tables point at accounts.id with foreign keys), then
                // the rows that belong to it, then the old row (whatever still points at it goes with it: login tokens)
                db::preparedStmt("DELETE FROM accounts_sessions WHERE accid = ?", oldId);
                if (!db::preparedStmt("INSERT INTO accounts (id, login, password, current_email, registration_email, timecreate, timelastmodify, "
                                      "content_ids, expansions, features, status, priv) SELECT ?, login, password, current_email, registration_email, "
                                      "timecreate, timelastmodify, content_ids, expansions, features, status, priv FROM accounts WHERE id = ?",
                                      newId, oldId))
                {
                    ShowWarningFmt("[bots] player account {} is in the bot id range and could not be moved", oldId);
                    continue;
                }
                db::preparedStmt("UPDATE chars SET accid = ? WHERE accid = ?", newId, oldId);
                db::preparedStmt("UPDATE accounts_friends SET accid = ? WHERE accid = ?", newId, oldId);
                db::preparedStmt("UPDATE accounts_friends SET friend_accid = ? WHERE friend_accid = ?", newId, oldId);
                db::preparedStmt("UPDATE accounts_messages SET accid = ? WHERE accid = ?", newId, oldId);
                db::preparedStmt("UPDATE accounts_messages SET sender_accid = ? WHERE sender_accid = ?", newId, oldId);
                db::preparedStmt("UPDATE accounts_banned SET accid = ? WHERE accid = ?", newId, oldId);
                db::preparedStmt("DELETE FROM accounts WHERE id = ?", oldId);
                ShowWarningFmt("[bots] player account {} was in the bot id range; moved to id {} (it is no longer played as a bot)", oldId, newId);
            }
        }

        // Every bot account/character this module ever made
        if (auto rset = db::preparedStmt("SELECT c.charid, c.accid, c.charname, c.pos_zone FROM chars c WHERE c.accid >= ?", BotAccBase))
        {
            while (rset->next())
            {
                auto b      = std::make_unique<Bot>();
                b->charId   = rset->get<uint32>("charid");
                b->accId    = rset->get<uint32>("accid");
                b->name     = rset->get<std::string>("charname");
                b->lastZone = rset->get<uint16>("pos_zone");
                g_bots[b->charId] = std::move(b);
            }
        }

        ShowInfoFmt("[bots] {} bot character(s) known", g_bots.size());

        ::lua.set_function("BotCreate",
                           [](const std::string& name, uint8 race, uint8 face, uint8 job, uint8 nation, uint16 zone, float x, float y, float z) -> std::tuple<uint32, std::string>
                           {
                               if (!validName(name))
                               {
                                   return { 0, "name must be 3-15 letters, starting with a capital" };
                               }

                               freeDeletedName(name);
                               auto taken = db::preparedStmt("SELECT charid, accid FROM chars WHERE charname = ? LIMIT 1", name);
                               if (taken && taken->rowsCount() > 0 && taken->next())
                               {
                                   const uint32 oldChar = taken->get<uint32>("charid");
                                   const uint32 oldAcc  = taken->get<uint32>("accid");
                                   if (oldAcc < BotAccBase || (botOf(oldChar) && botOf(oldChar)->online))
                                   {
                                       return { 0, "that name is taken" };
                                   }

                                   // (2026-12-11, Squadmates V2 piece 5) a bot player's character is permanent: an offline bot is never
                                   // removed to free its name (it may be a recruit, a set-aside squad mate, a body with a history).
                                   // Only one left half-made by an earlier attempt (no look or no stats row) is made again.
                                   const auto whole = db::preparedStmt("SELECT (SELECT COUNT(*) FROM char_look WHERE charid = ?) AS l, "
                                                                       "(SELECT COUNT(*) FROM char_stats WHERE charid = ?) AS s",
                                                                       oldChar, oldChar);
                                   if (!whole || !whole->next() || (whole->get<uint32>("l") > 0 && whole->get<uint32>("s") > 0))
                                   {
                                       return { 0, "that name is taken" };
                                   }

                                   // a bot of ours with that name left half-made by an earlier attempt: remove it and make it again.
                                   // Deleting the account removes the character and all its rows (database triggers account_delete/char_delete).
                                   db::preparedStmt("DELETE FROM accounts_sessions WHERE charid = ?", oldChar);
                                   db::preparedStmt("DELETE FROM accounts WHERE id = ?", oldAcc);
                                   db::preparedStmt("DELETE FROM chars WHERE charid = ?", oldChar);
                                   g_bots.erase(oldChar);
                               }

                               const uint32 accId  = nextId(IdSpace::Account, BotAccBase, 0xFFFFFFFF);
                               const uint32 charId = nextId(IdSpace::Character, BotCharBase, BotCharEnd);
                               if (!db::preparedStmt("INSERT INTO accounts (id, login, password) VALUES (?, ?, ?)", accId, fmt::format("bot_{}", accId), "!bot-account-no-login!"))
                               {
                                   return { 0, "could not create the account" };
                               }

                               if (!insertBotCharacter(accId, charId, name, race, face, job, nation, zone, x, y, z))
                               {
                                   // take the half-made bot away again (the triggers remove its rows)
                                   db::preparedStmt("DELETE FROM accounts WHERE id = ?", accId);
                                   db::preparedStmt("DELETE FROM chars WHERE charid = ?", charId);
                                   return { 0, "could not create the character (see the map server log)" };
                               }

                               registerCreatedBot(accId, charId, name, zone);
                               return { charId, "created" };
                           });

        ::lua.set_function("BotCreateSquad", createSquadBot);

        ::lua.set_function("BotLogin",
                           [](uint32 charId) -> std::tuple<bool, std::string>
                           {
                               Bot* b = botOf(charId);
                               if (!b)
                               {
                                   return { false, "not a bot" };
                               }

                               if (b->online)
                               {
                                   return { true, "already online" };
                               }

                               if (!findScheduler())
                               {
                                   return { false, "a real player must be online" };
                               }

                               if (!zoneIn(b))
                               {
                                   logout(b);
                                   return { false, "log in failed (see the map server log)" };
                               }

                               callLua("onLogin", charOf(b), sol::lua_nil);
                               repairHomePoint(charOf(b)); // (a new one set it as it logged in)
                               return { true, "logged in" };
                           });

        ::lua.set_function("BotLogout", [](uint32 charId)
                           {
                               if (Bot* b = botOf(charId); b && (b->online || b->zoning))
                               {
                                   logout(b);
                               }
                           });

        // (2026-12-15, Discord Munro; Hurami: a squad mate's rename goes through to its body) a bot's character takes a
        // new name while it is logged out. The name must be free among all characters (a player's too).
        // (2026-12-16) Friend list rows keep a copy of the name they show (accounts_friends.name, read by xi_profile when a
        // client loads its list): every row of its account (a bot account has this one character) takes the new name in the
        // same step, or none does.
        ::lua.set_function("BotRename",
                           [](uint32 charId, const std::string& name) -> std::tuple<bool, std::string>
                           {
                               Bot* b = botOf(charId);
                               if (!b)
                               {
                                   return { false, "not a bot" };
                               }

                               if (b->online || b->zoning)
                               {
                                   return { false, "it is online" };
                               }

                               if (!validName(name))
                               {
                                   return { false, "name must be 3-15 letters, starting with a capital" };
                               }

                               freeDeletedName(name);
                               auto taken = db::preparedStmt("SELECT charid FROM chars WHERE charname = ? AND charid <> ? LIMIT 1", name, charId);
                               if (taken && taken->rowsCount() > 0)
                               {
                                   return { false, "that name is taken" };
                               }

                               const std::string oldName = b->name;
                               // clang-format off
                               const auto renamed = db::transaction([&]()
                               {
                                   if (!db::preparedStmt("UPDATE chars SET charname = ? WHERE charid = ?", name, charId))
                                   {
                                       throw std::runtime_error(fmt::format("BotRename: could not rename {} to {}", oldName, name));
                                   }

                                   if (!db::preparedStmt("UPDATE accounts_friends SET name = ? WHERE friend_accid = ?", name, b->accId))
                                   {
                                       throw std::runtime_error(fmt::format("BotRename: could not rename {} on its friends' lists", oldName));
                                   }
                               });
                               // clang-format on
                               if (!renamed)
                               {
                                   return { false, "could not rename the character (see the map server log)" };
                               }

                               b->name = name;
                               return { true, "renamed" };
                           });

        // (2026-12-16) is this name taken by any character (a player's too)? The same test as BotRename's, asked before a
        // bot player is logged out to give its name away (squad_recruits.lua), so it is never logged out for nothing.
        // (2026-12-19) a deleted character does not count: BotRename frees its name (freeDeletedName).
        ::lua.set_function("BotNameTaken",
                           [](const std::string& name) -> bool
                           {
                               auto taken = db::preparedStmt("SELECT charid FROM chars WHERE charname = ? AND accid <> 0 LIMIT 1", name);
                               return !taken || taken->rowsCount() > 0;
                           });

        // (2026-12-23, Discord Blastinrails "Squad Names some gain +a") is another player's squad mate's character left behind
        // for good? Asked of the tables themselves, because Lua cannot tell: a character deleted in the game keeps its row
        // AND its own name (view_session.cpp only sets accid 0), so the proof by name (_<charid>, Del<charid><name>) never
        // saw it; and GetSquad reads as empty for "no cards" and for a failed query alike, so a deleted card of a player
        // with no other cards could not be told from a table that was away. A character that travels keeps an account
        // (the away account) and its cards, so it is never taken for one of these.
        // -> 1 its owner was deleted (accid 0) or has no row, 2 its owner lives and has no such squad card (mateId 0: not
        // asked), 0 neither, or a table could not be asked (then nothing is concluded)
        ::lua.set_function("BotLeftBehind",
                           [](uint32 ownerId, uint32 mateId) -> int32
                           {
                               auto owner = db::preparedStmt("SELECT accid FROM chars WHERE charid = ? LIMIT 1", ownerId);
                               if (!owner)
                               {
                                   return 0;
                               }

                               if (!owner->next() || owner->get<uint32>("accid") == 0)
                               {
                                   return 1;
                               }

                               if (mateId == 0)
                               {
                                   return 0;
                               }

                               auto card = db::preparedStmt("SELECT id FROM squad_mate WHERE id = ? AND charid = ? LIMIT 1", mateId, ownerId);
                               return (card && card->rowsCount() == 0) ? 2 : 0;
                           });

        // (2026-12-24, Discord Shadow73: "Squads body size always at small") a squad mate's character takes the body size
        // picked for it in the squad menu. A character is drawn at the size of its own look (char_look.size: 0 small,
        // 1 medium, 2 large), and every bot character is made small (insertBotCharacter), so the choice was never seen on
        // a New squadmate. Written to the table, which a log in reads, and to the character when it is in the game (the
        // game draws a character's size when it appears, so one already on screen shows it at its next appearance).
        // -> true when it was saved
        ::lua.set_function("BotSetSize",
                           [](uint32 charId, uint8 size) -> bool
                           {
                               Bot* b = botOf(charId);
                               if (b == nullptr || size > 2)
                               {
                                   return false;
                               }

                               if (!db::preparedStmt("UPDATE char_look SET size = ? WHERE charid = ?", size, charId))
                               {
                                   return false;
                               }

                               if (CCharEntity* PChar = charOf(b))
                               {
                                   PChar->look.size = size;
                                   PChar->updatemask |= UPDATE_HP;
                               }

                               return true;
                           });

        ::lua.set_function("BotIsBot", [](uint32 charId) -> bool
                           { return botOf(charId) != nullptr; });

        // (Squadmates V2, 2026-12-12, the owner: every item can be unlocked for the squad by trading one) an Ex item may be
        // given to a squad mate's body: Lua decides (SquadItemMayTradeEx in modules/custom/v2/items.lua: the receiver is a
        // squad mate's body and the item can be unlocked). Any other trade keeps the retail rule.
        PlayerTradeTransaction::AllowExclusive = [](CCharEntity* from, CCharEntity* to, CItem* item) -> bool
        {
            if (!from || !to || !item || !botOf(to->id) || botOf(from->id))
            {
                return false;
            }

            sol::object fn = ::lua["SquadItemMayTradeEx"];
            if (fn.get_type() != sol::type::function)
            {
                return false;
            }

            auto result = fn.as<sol::protected_function>()(from->id, to->id, static_cast<uint32>(item->getID()));
            return result.valid() && result.get_type() == sol::type::boolean && result.get<bool>();
        };

        // BotItemUseInfo(itemId) -> { targets, charges, useDelay, reuseDelay } (seconds; targets = xi.targetType bits), or nil
        // when the item is not a usable item (Squadmates V2, 2026-12-12: what a squad mate's "Use item" rule may target)
        ::lua.set_function("BotItemUseInfo", [](uint32 itemId) -> sol::object
                           {
                               const auto* PItem = xi::items::lookup<CItemUsable>(static_cast<uint16>(itemId));
                               if (!PItem)
                               {
                                   return sol::lua_nil;
                               }

                               auto t          = ::lua.create_table();
                               t["targets"]    = static_cast<uint32>(PItem->getValidTarget());
                               t["charges"]    = PItem->getMaxCharges();
                               t["useDelay"]   = static_cast<uint32>(std::chrono::duration_cast<std::chrono::seconds>(PItem->getUseDelay()).count());
                               t["reuseDelay"] = static_cast<uint32>(std::chrono::duration_cast<std::chrono::seconds>(PItem->getReuseDelay()).count());
                               return t;
                           });
        ::lua.set_function("BotList", []() -> sol::table
                           {
                               auto t = ::lua.create_table();
                               for (auto& [id, b] : g_bots)
                               {
                                   auto row      = ::lua.create_table();
                                   row["online"] = b->online || b->zoning;
                                   row["name"]   = b->name;
                                   if (CCharEntity* PChar = charOf(b.get()); PChar && b->online && PChar->loc.zone)
                                   {
                                       b->lastZone = static_cast<uint16>(PChar->getZone());
                                   }

                                   row["zone"] = b->lastZone;
                                   t[id]       = row;
                               }

                               return t;
                           });

        // cheap checks for the brains (called every second per bot)
        // Elapsed seconds, including blocked time. Lua os.clock measures CPU time on Linux.
        ::lua.set_function("BotElapsedSeconds", []() -> double
                           {
                               return std::chrono::duration<double>(timer::now().time_since_epoch()).count();
                           });

        ::lua.set_function("BotProgressSequence", []() -> uint32
                           {
                               return map_progress::read().sequence;
                           });

        // The periodic inventory pass runs inside the global Lua tick, across all zones.
        ::lua.set_function("BotInventoryProgress", [](bool active)
                           {
                               if (active)
                               {
                                   map_progress::mark(map_progress::Step::BotInventory);
                               }
                               else
                               {
                                   map_progress::mark(map_progress::Step::BotLua);
                               }
                           });

        ::lua.set_function("BotIsOnline", [](uint32 charId) -> bool
                           {
                               Bot* b = botOf(charId);
                               return b && b->online && !b->zoning;
                           });

        ::lua.set_function("BotPlayerOnline", []() -> bool
                           { return findScheduler() != nullptr; });

        // /heal on or off (resting at a Home Point)
        ::lua.set_function("BotHeal", [](uint32 charId, bool on) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || PChar->isDead())
                               {
                                   return false;
                               }

                               if (!on) return endBotRest(b);
                               if (PChar->PAI && PChar->PAI->IsEngaged()) return false;

                               const bool healing = PChar->animation == xi::Animation::Healing;
                               if (healing == on)
                               {
                                   return true;
                               }

                               if (on)
                               {
                                   b->path.clear();
                                   endTravel(b);
                                   b->followId = 0;
                                   b->followReserved = false;
                                   b->followSlot = -1;
                                   b->combatReserved = false;
                               }

                               GP_CLI_COMMAND_CAMP pkt{};
                               pkt.Mode = static_cast<uint32_t>(on ? GP_CLI_COMMAND_CAMP_MODE::On : GP_CLI_COMMAND_CAMP_MODE::Off);
                               return inject(b, pkt);
                           });

        // an emote (/wave, /bow ...): number = xi.emote.X, mode = xi.emoteMode.X
        ::lua.set_function("BotEmote", [](uint32 charId, const sol::object& target, uint8 number, uint8 mode) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online)
                               {
                                   return false;
                               }

                               CBaseEntity* PTarget = targetOf(target);
                               if (!PTarget || PTarget->loc.zone != PChar->loc.zone)
                               {
                                   PTarget = PChar;
                               }

                               GP_CLI_COMMAND_MOTION pkt{};
                               pkt.UniqueNo = PTarget->id;
                               pkt.ActIndex = PTarget->targid;
                               pkt.Number   = number;
                               pkt.Mode     = mode;
                               return inject(b, pkt);
                           });

        // where an OFFLINE bot will be at its next log in
        ::lua.set_function("BotPlace", [](uint32 charId, uint16 zone, float x, float y, float z, uint8 rot) -> bool
                           {
                               Bot* b = botOf(charId);
                               if (!b || b->online || b->zoning)
                               {
                                   return false;
                               }

                               b->lastZone = zone;
                               return db::preparedStmt("UPDATE chars SET pos_zone = ?, pos_prevzone = ?, pos_x = ?, pos_y = ?, pos_z = ?, pos_rot = ? WHERE charid = ?",
                                                       zone, zone, x, y, z, rot, charId) != nullptr;
                           });

        ::lua.set_function("BotMoveTo", [](uint32 charId, float x, float y, float z) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online)
                               {
                                   return false;
                               }

                               b->followId = 0;

                               b->followReserved = false;

                               b->followSlot = -1;
                               b->combatReserved = false;
                               endTravel(b);
                               b->path     = planPath(PChar, position_t(x, y, z, 0, 0));
                               b->pathIdx  = 0;
                               return !b->path.empty(); // (false: no way there, or it already stands there)
                           });

        // travel: walks to any place in its area a player could walk to, under Sneak and Invisible.
        // -> state, yalms to walk, monster (name):
        //   'moving'   on its way
        //   'there'    it stands there
        //   'short'    no way there: on its way to the nearest place it can walk to (BotIsMoving false: it stands there)
        //   'blocked'  no way past that monster: on its way to a calm place before it (BotIsMoving false: it waits there)
        //   'none'     it, or the goal, is not on the walking map, or it is not in the world
        //   'busy'     others are planned first: it waits in line, nothing changed; ask again next turn, the answer is kept
        ::lua.set_function("BotTravelTo", [](uint32 charId, float x, float y, float z) -> std::tuple<std::string, float, std::string>
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || PChar->isDead() || !PChar->loc.zone)
                               {
                                   return { "none", 0.0f, "" };
                               }

                               const auto plan = askTravel(b, PChar, position_t(x, y, z, 0, 0));
                               return { plan.state, plan.length, plan.monster };
                           });

        // -> does the ground there lead on to the rest of its area (false: a boat, a balcony, behind a counter)? true when not known
        ::lua.set_function("BotGroundLeadsOn", [](uint16 zoneId, float x, float y, float z) -> bool
                           {
                               CZone*      PZone = zoneutils::GetZone(static_cast<xi::ZoneId>(zoneId));
                               auto* const map   = travel::mapOf(PZone);
                               if (!map)
                               {
                                   return true;
                               }

                               const auto ref = travel::groundNear(*map, position_t(x, y, z, 0, 0)).first;
                               if (!ref)
                               {
                                   return true;
                               }

                               const bool walls = dynamic_cast<const NullXiMesh*>(PZone->xiMesh()) == nullptr;
                               return travelpath::leadsOn(*map->mesh, *map->ways, ref, travel::LeadsOnRoom, [&](const travelpath::Crossing& crossing)
                                                          {
                                                              return travel::mayCross(PZone, walls, crossing);
                                                          });
                           });

        // -> plans made, their milliseconds (sum, longest), and how often one had to wait its turn, since the last call
        ::lua.set_function("BotTravelStats", []() -> std::tuple<uint32, float, float, uint32>
                           {
                               const auto load     = g_travelLoad;
                               g_travelLoad.plans  = 0;
                               g_travelLoad.waited = 0;
                               g_travelLoad.total  = 0.0f;
                               g_travelLoad.most   = 0.0f;
                               return { load.plans, load.total, load.most, load.waited };
                           });

        // exactGap: this very point with this room to others, or false (reserveCombatDestination)
        ::lua.set_function("BotCombatMoveTo", [](uint32 charId, float x, float y, float z, sol::optional<bool> besidePlayers, sol::optional<float> exactGap) -> bool
                           {
                               Bot* b = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || PChar->isDead() || !PChar->loc.zone ||
                                   (PChar->PAI && PChar->PAI->IsCurrentState<CMagicState>()))
                               {
                                   return false;
                               }

                               endTravel(b);
                               return reserveCombatDestination(b, PChar, position_t(x, y, z, 0, 0), besidePlayers.value_or(false),
                                                               exactGap ? std::optional<float>(*exactGap) : std::nullopt);
                           });

        ::lua.set_function("BotFollow", [](uint32 charId, const sol::object& target, sol::optional<float> dist) -> bool
                           {
                               Bot*         b       = botOf(charId);
                               CCharEntity* PChar   = charOf(b);
                               CBaseEntity* PTarget = targetOf(target);
                               if (!PChar || !PTarget)
                               {
                                   return false;
                               }

                               // Already following this one: only the distance may change. The brains call this every
                               // second, and planning a new path each time restarted the walk each second (the jerky
                               // running); the movement tick re-plans on its own timer.
                               if (b->followId == PTarget->id && b->followTarg == PTarget->targid && PTarget->loc.zone == PChar->loc.zone)
                               {
                                   b->followDist = std::clamp(dist.value_or(3.0f), 0.5f, 20.0f);
                                   return true;
                               }

                               b->followReserved = false;
                               b->followSlot = -1;
                               b->followId   = PTarget->id;
                               b->followTarg = PTarget->targid;
                               b->followDist = std::clamp(dist.value_or(3.0f), 0.5f, 20.0f);
                               b->followRepath = {};
                               b->combatReserved = false;
                               b->path.clear();
                               endTravel(b);
                               return true;
                           });

        // Lua can detect the shared reservation system and bypass its old
        // unreserved flank destinations. BotFollow itself handles mob targets.
        ::lua["BotCombatFollow"] = ::lua["BotFollow"];

        ::lua.set_function("BotStop", [](uint32 charId)
                           {
                               if (Bot* b = botOf(charId))
                               {
                                   b->followId = 0;
                                   b->followReserved = false;
                                   b->followSlot = -1;
                                   b->combatReserved = false;
                                   b->path.clear();
                                   endTravel(b);
                               }
                           });

        ::lua.set_function("BotIsMoving", [](uint32 charId) -> bool
                           {
                               Bot* b = botOf(charId);
                               return b && !b->path.empty();
                           });

        // XI: Forever Offline (2026-11-30, Discord SprinklesAK "Caster bots stand too far away"): how many living monsters within
        // 30 yalms are attacking this bot (their battle target is the bot). The squad mates' rule "a mate a monster is attacking
        // stands still and casts" (CTrustController AttackedByAnyFoe) for bots: bots.lua stops a caster's walking while this is
        // above 0, so it no longer runs off with the monster after it (pulling more on the way). 0 for an unknown or offline bot.
        ::lua.set_function("BotFoesOn", [](uint32 charId) -> int32
                           {
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (PChar == nullptr || PChar->loc.zone == nullptr)
                               {
                                   return 0;
                               }

                               int32 count = 0;
                               PChar->loc.zone->ForEachMob([&](CMobEntity* PMob)
                                                           {
                                                               if (PMob != nullptr && !PMob->isDead() && PMob->allegiance == xi::Allegiance::Mob &&
                                                                   PMob->GetBattleTarget() == PChar && distance(PMob->loc.p, PChar->loc.p) < 30.0f)
                                                               {
                                                                   ++count;
                                                               }
                                                           });
                               return count;
                           });

        ::lua.set_function("BotAttack", [](uint32 charId, const sol::object& target) -> bool
                           { return action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::Attack, targetOf(target), 0); });

        ::lua.set_function("BotAttackOff", [](uint32 charId) -> bool
                           { return action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::AttackOff, nullptr, 0); });

        // (2026-12-12, Discord blitz: "Auto-attack On/Off does nothing") a bot's normal attacks on or off (gambits_member.lua
        // M.autoAttack); CCharEntity::CanAttack reads it for bots only
        ::lua.set_function("BotAutoAttack", [](uint32 charId, bool on) -> bool
                           {
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (!PChar || !PChar->PAI || !PChar->PAI->GetController())
                               {
                                   return false;
                               }

                               PChar->PAI->GetController()->SetAutoAttackEnabled(on);
                               return true;
                           });

        // A spell is interrupted when the caster "started moving" (CMagicState reads m_lastMoveDistance, which only a
        // position packet updates). A bot sends position packets only while it walks, so after it stopped the last
        // step's distance stayed there and every spell it began was interrupted at once, even standing still
        // (ChazDingle, delukard). It is standing (stepMovement stops it while it casts), so that distance is 0 now.
        ::lua.set_function("BotCast", [](uint32 charId, uint32 spellId, const sol::object& target) -> bool
                           {
                               if (CCharEntity* PChar = charOf(botOf(charId)))
                               {
                                   PChar->m_lastMoveDistance = 0.0f;
                               }

                               return action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::CastMagic, targetOf(target), spellId);
                           });

        // a ranged attack (bow, gun, crossbow, throwing), the same packet as /shoot (bots_party.lua: RNG / COR / pullers)
        ::lua.set_function("BotShoot", [](uint32 charId, const sol::object& target) -> bool
                           { return action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::Shoot, targetOf(target), 0); });

        // (2026-12-21) Ballista (modules/ballista): /quarry and /sprint, and a press on an NPC (a rook), the same packets a
        // client sends, so the match engine's own checks, waits and penalties hold for a bot as for a player
        ::lua.set_function("BotQuarry", [](uint32 charId) -> bool
                           { return action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::Quarry, nullptr, 0); });

        ::lua.set_function("BotSprint", [](uint32 charId) -> bool
                           { return action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::Sprint, nullptr, 0); });

        ::lua.set_function("BotTalk", [](uint32 charId, const sol::object& target) -> bool
                           {
                               CBaseEntity* PTarget = targetOf(target);
                               return PTarget != nullptr && action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::Talk, PTarget, 0);
                           });

        ::lua.set_function("BotWeaponSkill", [](uint32 charId, uint32 wsId, const sol::object& target) -> bool
                           { return action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::Weaponskill, targetOf(target), wsId); });

        // A controller can still be locked after login or casting even when
        // the character looks idle. Packet acceptance does not check this.
        ::lua.set_function("BotCanAct", [](uint32 charId) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!b || !b->online || b->zoning || !PChar || !PChar->PAI || !PChar->PAI->CanChangeState())
                               {
                                   return false;
                               }

                               auto* controller = dynamic_cast<CPlayerController*>(PChar->PAI->GetController());
                               return controller && controller->canAct();
                           });

        // (2026-12-12) does this ability only go on an enemy (BotAbility then needs the bot to fight one)?
        ::lua.set_function("BotAbilityNeedsEnemy", [](uint32 abilityId) -> bool
                           {
                               const CAbility* PAbility = ability::GetAbility(static_cast<xi::JobAbility>(abilityId));
                               if (PAbility == nullptr)
                               {
                                   return false;
                               }

                               const uint16 valid = static_cast<uint16>(PAbility->getValidTarget());
                               return (valid & static_cast<uint16>(xi::TargetType::Enemy)) && !(valid & static_cast<uint16>(xi::TargetType::Self));
                           });

        ::lua.set_function("BotAbility", [](uint32 charId, uint32 abilityId, const sol::object& target) -> bool
                           {
                               // job profile lines say "target: self" for Provoke and the like (the squad's trust AI aims those
                               // at its battle target by itself); a bot sent them at itself and the server refused, so WAR bots
                               // never provoked (2026-11-18). An enemy-only ability goes to the monster it is fighting.
                               CBaseEntity* PTarget = targetOf(target);
                               if (CAbility* PAbility = ability::GetAbility(static_cast<xi::JobAbility>(abilityId)))
                               {
                                   const uint16 valid = static_cast<uint16>(PAbility->getValidTarget());
                                   if ((valid & static_cast<uint16>(xi::TargetType::Enemy)) && !(valid & static_cast<uint16>(xi::TargetType::Self)) && (!PTarget || PTarget->objtype != TYPE_MOB))
                                   {
                                       CCharEntity* PChar = charOf(botOf(charId));
                                       PTarget = PChar ? PChar->GetBattleTarget() : nullptr;
                                       if (!PTarget)
                                       {
                                           return false;
                                       }
                                   }
                               }
                               return action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::JobAbility, PTarget, abilityId);
                           });

        // A Blue Mage bot sets its blue magic (what the client's "Set Spells" menu does: 0x102): every set spell is
        // taken off, then the spells in `wanted` (blue spell ids, the bot's preference first) go into the free slots
        // while it has the slots and set points for them, and only ones it knows and is high enough for.
        // Returns how many are set. (2026-11-17)
        // A Puppetmaster bot fits its automaton (what the client's attachment menu does: 0x102): every attachment is
        // taken off, then the item ids in `wanted` (preference first) are unlocked and fitted while there are free
        // slots, up to `count`. The game's own check refuses one that the head and frame have no element capacity
        // left for, so those are just skipped. Returns how many are fitted. (2026-11-17)
        ::lua.set_function("BotSetAttachments", [](uint32 charId, const sol::table& wanted, uint8 count) -> int
                           {
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (!PChar || (PChar->GetMJob() != xi::Job::PUP && PChar->GetSJob() != xi::Job::PUP))
                               {
                                   return 0;
                               }

                               for (uint8 i = 0; i < 12; ++i)
                               {
                                   if (PChar->getAutomatonAttachment(i) != 0)
                                   {
                                       puppetutils::setAttachment(PChar, i, 0);
                                   }
                               }

                               uint8 slot = 0;
                               for (const auto& kv : wanted)
                               {
                                   if (slot >= 12 || slot >= count)
                                   {
                                       break;
                                   }

                                   const auto itemId = kv.second.as<uint32>();
                                   if (itemId <= 0x2100 || itemId > 0x21FF)
                                   {
                                       continue;
                                   }

                                   const CItem* PItem = xi::items::lookup(static_cast<uint16>(itemId));
                                   if (!PItem)
                                   {
                                       continue;
                                   }

                                   if (!puppetutils::HasAttachment(PChar, PItem))
                                   {
                                       puppetutils::UnlockAttachment(PChar, PItem);
                                   }

                                   puppetutils::setAttachment(PChar, slot, static_cast<uint8>(itemId - 0x2100));
                                   if (PChar->getAutomatonAttachment(slot) == static_cast<uint8>(itemId - 0x2100))
                                   {
                                       ++slot;
                                   }
                               }

                               puppetutils::SaveAutomaton(PChar);
                               return slot;
                           });

        ::lua.set_function("BotSetBlueSpells", [](uint32 charId, const sol::table& wanted) -> int
                           {
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (!PChar || (PChar->GetMJob() != xi::Job::BLU && PChar->GetSJob() != xi::Job::BLU))
                               {
                                   return 0;
                               }

                               for (uint8 i = 0; i < 20; ++i)
                               {
                                   if (PChar->m_SetBlueSpells[i] != 0)
                                   {
                                       auto* POld = static_cast<CBlueSpell*>(spell::GetSpell(static_cast<xi::Spell>(PChar->m_SetBlueSpells[i] + 0x200)));
                                       if (POld)
                                       {
                                           blueutils::SetBlueSpell(PChar, POld, i, false);
                                       }
                                   }
                               }

                               const uint8 slots  = blueutils::GetTotalSlots(PChar);
                               const uint8 mLevel = PChar->m_LevelRestriction != 0 && PChar->m_LevelRestriction < PChar->GetMLevel() ? PChar->m_LevelRestriction : PChar->GetMLevel();
                               const uint8 sLevel = PChar->GetSLevel();
                               uint8       slot   = 0;
                               int         set    = 0;
                               for (const auto& kv : wanted)
                               {
                                   if (slot >= slots)
                                   {
                                       break;
                                   }

                                   const auto id = kv.second.as<uint32>();
                                   if (id < 0x200 || id >= 0x300 || !charutils::hasSpell(PChar, static_cast<uint16>(id)))
                                   {
                                       continue;
                                   }

                                   auto* PSpell = dynamic_cast<CBlueSpell*>(spell::GetSpell(static_cast<xi::Spell>(id)));
                                   if (!PSpell)
                                   {
                                       continue;
                                   }

                                   const bool mainOk = PChar->GetMJob() == xi::Job::BLU && mLevel >= PSpell->getJob(xi::Job::BLU);
                                   const bool subOk  = PChar->GetSJob() == xi::Job::BLU && sLevel >= PSpell->getJob(xi::Job::BLU);
                                   if (!mainOk && !subOk)
                                   {
                                       continue;
                                   }

                                   blueutils::SetBlueSpell(PChar, PSpell, slot, true);
                                   if (PChar->m_SetBlueSpells[slot] != 0)
                                   {
                                       ++slot;
                                       ++set;
                                   }
                               }

                               charutils::BuildingCharTraitsTable(PChar);
                               PChar->UpdateHealth();
                               return set;
                           });

        // its inventory: { { slot, id, qty, stack, ah }, ... } (ah = may go on the auction house)
        ::lua.set_function("BotInventory", [](uint32 charId) -> sol::table
                           {
                               auto         t     = ::lua.create_table();
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (!PChar)
                               {
                                   return t;
                               }

                               CItemContainer* inv = PChar->getStorage(xi::Container::Inventory);
                               for (uint8 slot = 1; slot <= inv->GetSize(); ++slot)
                               {
                                   CItem* PItem = inv->GetItem(slot);
                                   if (!PItem || PItem->getID() == 0 || PItem->getID() == 0xFFFF)
                                   {
                                       continue;
                                   }

                                   auto row     = ::lua.create_table();
                                   row["slot"]  = slot;
                                   row["id"]    = PItem->getID();
                                   row["qty"]   = PItem->getQuantity();
                                   row["stack"] = PItem->getStackSize();
                                   row["ah"]    = !PItem->hasFlag(xi::ItemFlag::NoAuction) && !PItem->isBusy();
                                   t.add(row);
                               }

                               return t;
                           });

        // a synthesis: crystal + up to 8 ingredient item ids (from its inventory), the same packet the client sends
        ::lua.set_function("BotSynth", [](uint32 charId, uint16 crystal, const sol::table& ingredients) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online)
                               {
                                   return false;
                               }

                               CItemContainer* inv = PChar->getStorage(xi::Container::Inventory);
                               std::map<uint8, uint32> used;
                               auto findSlot = [&](uint16 itemId) -> int
                               {
                                   for (uint8 slot = 1; slot <= inv->GetSize(); ++slot)
                                   {
                                       CItem* PItem = inv->GetItem(slot);
                                       if (PItem && PItem->getID() == itemId && !PItem->isBusy() && used[slot] < PItem->getQuantity())
                                       {
                                           used[slot]++;
                                           return slot;
                                       }
                                   }

                                   return -1;
                               };

                               GP_CLI_COMMAND_COMBINE_ASK pkt{};
                               const int crystalSlot = findSlot(crystal);
                               if (crystalSlot < 0)
                               {
                                   return false;
                               }

                               pkt.Crystal    = crystal;
                               pkt.CrystalIdx = static_cast<uint8_t>(crystalSlot);
                               uint8 n        = 0;
                               for (const auto& kv : ingredients)
                               {
                                   const sol::object& value = kv.second;
                                   if (n >= 8 || !value.is<uint16>())
                                   {
                                       break;
                                   }

                                   const uint16 itemId = value.as<uint16>();
                                   const int    slot   = findSlot(itemId);
                                   if (slot < 0)
                                   {
                                       return false;
                                   }

                                   pkt.ItemNo[n]  = itemId;
                                   pkt.TableNo[n] = static_cast<uint8_t>(slot);
                                   n++;
                               }

                               if (n == 0)
                               {
                                   return false;
                               }

                               pkt.Items = n;
                               return inject(b, pkt);
                           });

        // trade one item to an NPC (a HELM point: the tool), the same packet the client sends
        ::lua.set_function("BotTrade", [](uint32 charId, const sol::object& npc, uint16 itemId, uint32 qty) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               CBaseEntity* PNpc  = targetOf(npc);
                               if (!PChar || !b->online || !PNpc)
                               {
                                   return false;
                               }

                               CItemContainer* inv = PChar->getStorage(xi::Container::Inventory);
                               for (uint8 slot = 1; slot <= inv->GetSize(); ++slot)
                               {
                                   CItem* PItem = inv->GetItem(slot);
                                   if (PItem && PItem->getID() == itemId && !PItem->isBusy() && PItem->getQuantity() >= qty)
                                   {
                                       GP_CLI_COMMAND_ITEM_TRANSFER pkt{};
                                       pkt.UniqueNo                = PNpc->id;
                                       pkt.ActIndex                = PNpc->targid;
                                       pkt.ItemNum                 = 1;
                                       pkt.ItemNumTbl[0]           = qty;
                                       pkt.PropertyItemIndexTbl[0] = slot;
                                       return inject(b, pkt);
                                   }
                               }

                               return false;
                           });

        // move the item in one slot of its bags to another bag (gear into a Mog Wardrobe anywhere, stock into the Mog
        // Safe in a Mog-menu zone), the same 0x029 packet the client sends when you drag an item. qty 0/nil = the whole
        // stack. The handler's own validate() refuses what a player couldn't do (a bag out of reach, a busy item,
        // non-equipment into a wardrobe); Lua reads the bags and checks its reasons before calling.
        // Returns ok, reason. ok means the item really left that slot (checked after the handler ran; it is synchronous).
        ::lua.set_function("BotMoveItem", [](uint32 charId, uint8 from, uint8 slot, uint8 to, sol::optional<uint32> qty) -> std::tuple<bool, std::string>
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || b->zoning)
                               {
                                   return { false, "offline" };
                               }

                               // Wardrobe 8 is the cosmetic wardrobe (hardcore_wardrobe.cpp / cosmetic_wardrobe.cpp). Those
                               // filter 0x029 in OnIncomingPacket, which inject() does not go through: keep bots out of it.
                               if (to >= MAX_CONTAINER_ID || from >= MAX_CONTAINER_ID || static_cast<xi::Container>(to) == xi::Container::Wardrobe8)
                               {
                                   return { false, "bad container" };
                               }

                               CItemContainer* src   = PChar->getStorage(static_cast<xi::Container>(from));
                               CItemContainer* dst   = PChar->getStorage(static_cast<xi::Container>(to));
                               const CItem*    PItem = [&]() -> const CItem*
                               {
                                   if (!src)
                                   {
                                       return nullptr;
                                   }

                                   return src->GetItem(slot);
                               }();
                               if (!PItem || PItem->getID() == 0 || !dst)
                               {
                                   return { false, "not found" };
                               }

                               // a full destination is not refused by validate(); process() would log it as an error
                               if (dst->GetFreeSlotsCount() == 0)
                               {
                                   return { false, "destination full" };
                               }

                               const uint32 have = PItem->getQuantity();
                               const uint64 uid  = PItem->uid();

                               // a target slot of 82 or more: the first free one (below 82 the handler merges onto that slot)
                               constexpr uint8 ANY_FREE_SLOT = 82;

                               GP_CLI_COMMAND_ITEM_MOVE pkt{};
                               pkt.ItemNum    = std::min(qty.value_or(have), have);
                               pkt.Category1  = from;
                               pkt.Category2  = to;
                               pkt.ItemIndex1 = slot;
                               pkt.ItemIndex2 = ANY_FREE_SLOT;
                               if (pkt.ItemNum == 0)
                               {
                                   pkt.ItemNum = have;
                               }

                               if (!inject(b, pkt))
                               {
                                   return { false, "refused" };
                               }

                               // a whole-stack move leaves the slot empty; a split leaves the same object with less in it
                               const CItem* after = src->GetItem(slot);
                               if (after && after->uid() == uid && after->getQuantity() >= have)
                               {
                                   return { false, "not moved" };
                               }

                               ShowInfoFmt("[bots-bag] {} moved item {} x{} from bag {} to bag {}", PChar->getName(), PItem->getID(), pkt.ItemNum, from, to);
                               return { true, "" };
                           });

        // BotUseItem(charId, bag, slot) -> ok, reason: use one item on itself, as the client's item-use packet (0x037),
        // through the game's own handler - its checks, the use animation, the item's script and the messages everyone
        // around sees ("<bot> uses a scroll of Aero III", "<bot> learns Aero III!"). ok: the use started (it completes
        // a moment later, or is interrupted); Lua checks the result (e.g. bot:hasSpell) afterwards.
        // (Squadmates V2, 2026-12-12) targetId / targetIndex (optional): the entity the item is used on (an enemy for an Anima,
        // a party member), as the client names it in the packet; without them, on itself as before
        ::lua.set_function("BotUseItem", [](uint32 charId, uint8 bag, uint8 slot, sol::optional<uint32> targetId, sol::optional<uint16> targetIndex) -> std::tuple<bool, std::string>
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || b->zoning)
                               {
                                   return { false, "offline" };
                               }

                               if (PChar->animation == xi::Animation::Healing && !endBotRest(b))
                               {
                                   return { false, "resting" };
                               }

                               CItemContainer* PBag  = PChar->getStorage(static_cast<xi::Container>(bag));
                               CItem*          PItem = [&]() -> CItem*
                               {
                                   if (!PBag)
                                   {
                                       return nullptr;
                                   }

                                   return PBag->GetItem(slot);
                               }();
                               if (!PItem || PItem->getID() == 0 || PItem->isBusy())
                               {
                                   return { false, "no free item in that slot" };
                               }

                               const uint16            itemId = PItem->getID(); // (read before: a use may finish at once)
                               GP_CLI_COMMAND_ITEM_USE pkt{};
                               const bool other      = targetId.has_value() && targetIndex.has_value() && *targetId != 0 && *targetId != PChar->id;
                               pkt.UniqueNo          = other ? *targetId : PChar->id;
                               pkt.ItemNum           = 0;
                               pkt.ActIndex          = other ? *targetIndex : PChar->targid;
                               pkt.PropertyItemIndex = slot;
                               pkt.Category          = bag;
                               if (!inject(b, pkt))
                               {
                                   return { false, "refused" };
                               }

                               ShowInfoFmt("[bots-bag] {} uses item {} (bag {} slot {})", PChar->getName(), itemId, bag, slot);
                               return { true, "" };
                           });

        // auction house: put an item up (single, or a full stack), the same packet the client sends (towns only)
        ::lua.set_function("BotAucSell", [](uint32 charId, uint16 itemId, uint32 price, bool stack) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || price == 0)
                               {
                                   return false;
                               }

                               uint32 listed = 0;
                               if (auto rset = db::preparedStmt("SELECT COUNT(*) AS n FROM auction_house WHERE seller = ? AND sale = 0", PChar->id); rset && rset->next())
                               {
                                   listed = rset->get<uint32>("n");
                               }

                               CItemContainer* inv = PChar->getStorage(xi::Container::Inventory);
                               for (uint8 slot = 1; slot <= inv->GetSize(); ++slot)
                               {
                                   CItem* PItem = inv->GetItem(slot);
                                   if (!PItem || PItem->getID() != itemId || PItem->isBusy())
                                   {
                                       continue;
                                   }

                                   if (stack && (PItem->getStackSize() <= 1 || PItem->getQuantity() != PItem->getStackSize()))
                                   {
                                       continue;
                                   }

                                   GP_CLI_COMMAND_AUC pkt{};
                                   pkt.Command                   = GP_CLI_COMMAND_AUC_COMMAND::LotIn;
                                   pkt.AucWorkIndex              = static_cast<int8_t>(std::min<uint32>(listed, 6));
                                   pkt.Param.LotIn.LimitPrice    = price;
                                   pkt.Param.LotIn.ItemWorkIndex = slot;
                                   pkt.Param.LotIn.ItemStacks    = stack ? 0 : 1;
                                   return inject(b, pkt);
                               }

                               return false;
                           });

        // auction house: buy the cheapest listing of an item at or below a price (single or stack)
        ::lua.set_function("BotAucBuy", [](uint32 charId, uint16 itemId, uint32 price, bool stack) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || price == 0)
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_AUC pkt{};
                               pkt.Command              = GP_CLI_COMMAND_AUC_COMMAND::Bid;
                               pkt.AucWorkIndex         = 0;
                               pkt.Param.Bid.BidPrice   = price;
                               pkt.Param.Bid.ItemNo     = itemId;
                               pkt.Param.Bid.ItemStacks = stack ? 0 : 1;
                               return inject(b, pkt);
                           });

        // auction house: what is for sale right now (not its own), newest first: { { id, stack, price, seller }, ... }
        // (XI: Forever Offline, 2026-12-07, Vinci Alessandro: lag spikes and R0s, worse with a full squad) every bot's market
        // errand, gear shopping and crafting trip asked the database for the newest 500 listings itself: up to ~110 times a
        // minute at ~0.4 s each on a large auction house, and the map server waits for each one. One read every 30
        // seconds now serves every caller (the newest 520 unsold listings; each caller's own are left out here, so a
        // caller still gets up to its limit). A listing sold in between only makes a bot's bid fail, as with a player.
        ::lua.set_function("BotAucListings", [](uint32 charId, uint32 limit) -> sol::table
                           {
                               struct AucRow
                               {
                                   uint16 id;
                                   bool   stack;
                                   uint32 price;
                                   uint32 seller;
                               };

                               static std::vector<AucRow>                    cache;
                               static std::chrono::steady_clock::time_point readAt{};
                               static bool                                   everRead = false;

                               const auto now = std::chrono::steady_clock::now();
                               if (!everRead || now - readAt >= std::chrono::seconds(30))
                               {
                                   everRead = true;
                                   readAt   = now;
                                   cache.clear();
                                   if (auto rset = db::preparedStmt("SELECT itemid, stack, price, seller FROM auction_house WHERE sale = 0 ORDER BY date DESC LIMIT 520"))
                                   {
                                       while (rset->next())
                                       {
                                           cache.push_back({ rset->get<uint16>("itemid"), rset->get<uint8>("stack") != 0,
                                                             rset->get<uint32>("price"), rset->get<uint32>("seller") });
                                       }
                                   }
                               }

                               auto         t    = ::lua.create_table();
                               const uint32 most = std::min<uint32>(limit, 500);
                               uint32       n    = 0;
                               for (const auto& r : cache)
                               {
                                   if (n >= most)
                                   {
                                       break;
                                   }

                                   if (r.seller == charId)
                                   {
                                       continue;
                                   }

                                   auto row      = ::lua.create_table();
                                   row["id"]     = r.id;
                                   row["stack"]  = r.stack;
                                   row["price"]  = r.price;
                                   row["seller"] = r.seller;
                                   t.add(row);
                                   ++n;
                               }

                               return t;
                           });

        // auction house: the gil from its sales (the auction_house_buy trigger puts it in the delivery box, which a bot
        // never opens): takes it out and returns the total, for Lua to add to its gil
        ::lua.set_function("BotCollectSales", [](uint32 charId) -> uint32
                           {
                               uint32 total = 0;
                               if (auto rset = db::preparedStmt("SELECT CAST(COALESCE(SUM(quantity), 0) AS UNSIGNED) AS g FROM delivery_box WHERE charid = ? AND box = 1 AND itemid = 65535", charId);
                                   rset && rset->next())
                               {
                                   total = rset->get<uint32>("g");
                               }

                               if (total > 0)
                               {
                                   db::preparedStmt("DELETE FROM delivery_box WHERE charid = ? AND box = 1 AND itemid = 65535", charId);
                               }

                               return total;
                           });

        // auction house: the items its expired listings sent back (the search server returns them to the delivery box,
        // which a bot never opens), moved into its bag while it has room: { { id, qty }, ... }. Only plain items (no
        // exdata) come out; a row leaves the box before its item is given and goes back if the bag refuses it.
        ::lua.set_function("BotCollectReturns", [](uint32 charId, uint32 maxItems) -> sol::table
                           {
                               auto         t     = ::lua.create_table();
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || b->zoning)
                               {
                                   return t;
                               }

                               struct Returned
                               {
                                   uint16 slot;
                                   uint16 itemId;
                                   uint32 quantity;
                               };

                               // only what the auction house sent back (senderid 0, search server ExpireAHItems): no gil,
                               // nothing with extra data, nothing a player or a script sent
                               std::vector<Returned> rows;
                               if (auto rset = db::preparedStmt("SELECT slot, itemid, quantity FROM delivery_box WHERE charid = ? AND box = 1 AND senderid = 0 "
                                                                "AND itemid != ? AND extra IS NULL ORDER BY slot LIMIT ?",
                                                                charId,
                                                                static_cast<uint16>(ITEMID::GIL),
                                                                std::min<uint32>(maxItems, 80)))
                               {
                                   while (rset->next())
                                   {
                                       rows.push_back({ rset->get<uint16>("slot"), rset->get<uint16>("itemid"), rset->get<uint32>("quantity") });
                                   }
                               }

                               for (const auto& r : rows)
                               {
                                   if (PChar->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() == 0)
                                   {
                                       break;
                                   }

                                   // a Rare item it holds again stays in the box (the bag cannot take a second one); the
                                   // other returns are still taken
                                   const CItem* PDef = xi::items::lookup(r.itemId);
                                   if (PDef && PDef->hasFlag(xi::ItemFlag::Rare) && charutils::HasItem(PChar, r.itemId))
                                   {
                                       continue;
                                   }

                                   // as dboxutils TakeItemFromCell: the row goes and the item comes in one transaction
                                   auto transaction = ItemClaimTransaction::start(PChar);
                                   if (!transaction)
                                   {
                                       break;
                                   }

                                   // clang-format off
                                   const auto success = db::transaction([&]()
                                   {
                                       const auto del = db::preparedStmt("DELETE FROM delivery_box WHERE charid = ? AND box = 1 AND slot = ? AND itemid = ? LIMIT 1",
                                                                         charId, r.slot, r.itemId);
                                       if (del && del->rowsAffected() && transaction->give(xi::Container::Inventory, r.itemId, r.quantity, Silence::Yes))
                                       {
                                           return;
                                       }

                                       throw std::runtime_error(fmt::format("BotCollectReturns: could not take item {} x{} from slot {} for {}",
                                                                            r.itemId, r.quantity, r.slot, PChar->getName()));
                                   });
                                   // clang-format on
                                   if (!success || !transaction->commit())
                                   {
                                       continue; // (rolled back: the row stays; the next one is tried)
                                   }

                                   auto row   = ::lua.create_table();
                                   row["id"]  = r.itemId;
                                   row["qty"] = r.quantity;
                                   t.add(row);
                               }

                               return t;
                           });

        // auction house: how many of its own items are up for sale
        ::lua.set_function("BotAucCount", [](uint32 charId) -> uint32
                           {
                               if (auto rset = db::preparedStmt("SELECT COUNT(*) AS n FROM auction_house WHERE seller = ? AND sale = 0", charId); rset && rset->next())
                               {
                                   return rset->get<uint32>("n");
                               }

                               return 0;
                           });

        // bazaar (bots_trade.lua): the same packets a player's client sends - close (price mode), set prices, open.
        // An item at price 0 leaves the bazaar. Returns true when the item is priced (or cleared) as asked.
        ::lua.set_function("BotBazaarSet", [](uint32 charId, uint16 itemId, uint32 price) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online)
                               {
                                   return false;
                               }

                               CItemContainer* inv = PChar->getStorage(xi::Container::Inventory);
                               int             found = -1;
                               for (uint8 slot = 1; slot <= inv->GetSize(); ++slot)
                               {
                                   CItem* PItem = inv->GetItem(slot);
                                   if (!PItem || PItem->getID() != itemId || PItem->hasFlag(xi::ItemFlag::Exclusive))
                                   {
                                       continue;
                                   }

                                   const bool listed = PItem->state() == xi::ItemState::Bazaar;
                                   if (price == 0 ? listed : (!PItem->isBusy() || listed))
                                   {
                                       found = slot;
                                       break;
                                   }
                               }

                               if (found < 0)
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_BAZAAR_CLOSE close{};
                               std::ignore = inject(b, close);

                               GP_CLI_COMMAND_BAZAAR_ITEMSET set{};
                               set.ItemIndex = static_cast<uint8_t>(found);
                               set.Price     = std::min<uint32>(price, 99999999);
                               const bool ok = inject(b, set);

                               GP_CLI_COMMAND_BAZAAR_OPEN open{};
                               std::ignore = inject(b, open);
                               return ok && inv->GetItem(found) != nullptr && inv->GetItem(found)->getCharPrice() == set.Price;
                           });

        // what a character (a bot, or you) has in its bazaar right now: { { id, price, qty, slot }, ... } (empty when none)
        ::lua.set_function("BotBazaarItems", [](uint32 charId) -> sol::table
                           {
                               auto         t     = ::lua.create_table();
                               CCharEntity* PChar = zoneutils::GetChar(charId);
                               if (!PChar)
                               {
                                   if (Bot* b = botOf(charId))
                                   {
                                       PChar = charOf(b);
                                   }
                               }

                               if (!PChar || !PChar->hasBazaar())
                               {
                                   return t;
                               }

                               CItemContainer* inv = PChar->getStorage(xi::Container::Inventory);
                               for (uint8 slot = 1; slot <= inv->GetSize(); ++slot)
                               {
                                   CItem* PItem = inv->GetItem(slot);
                                   if (PItem && PItem->getCharPrice() != 0)
                                   {
                                       auto row     = ::lua.create_table();
                                       row["id"]    = PItem->getID();
                                       row["price"] = PItem->getCharPrice();
                                       row["qty"]   = PItem->getQuantity();
                                       row["slot"]  = slot;
                                       t.add(row);
                                   }
                               }

                               return t;
                           });

        // a bot buys from someone's bazaar (same zone, standing close): views it, buys qty of the cheapest listing of
        // itemId at or below maxPrice (each), leaves. Returns the gil it paid (0 = nothing bought).
        ::lua.set_function("BotBazaarBuy", [](uint32 charId, uint32 sellerId, uint16 itemId, uint32 maxPrice, uint32 qty) -> uint32
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || !PChar->loc.zone || maxPrice == 0)
                               {
                                   return 0;
                               }

                               CCharEntity* PSeller = PChar->loc.zone->GetCharByID(sellerId);
                               if (!PSeller || PSeller == PChar || !PSeller->hasBazaar() || distance(PChar->loc.p, PSeller->loc.p) > 12.0f)
                               {
                                   return 0;
                               }

                               CItemContainer* sInv = PSeller->getStorage(xi::Container::Inventory);
                               int             best = -1;
                               uint32          bestPrice = 0;
                               for (uint8 slot = 1; slot <= sInv->GetSize(); ++slot)
                               {
                                   CItem* PItem = sInv->GetItem(slot);
                                   if (PItem && PItem->getID() == itemId && PItem->getCharPrice() != 0 && PItem->getCharPrice() <= maxPrice &&
                                       (best < 0 || PItem->getCharPrice() < bestPrice))
                                   {
                                       best      = slot;
                                       bestPrice = PItem->getCharPrice();
                                   }
                               }

                               if (best < 0)
                               {
                                   return 0;
                               }

                               const uint32 num = std::max<uint32>(1, std::min<uint32>(qty, sInv->GetItem(best)->getQuantity()));
                               const uint32 gilBefore = PChar->getStorage(xi::Container::Inventory)->GetItem(0) ? PChar->getStorage(xi::Container::Inventory)->GetItem(0)->getQuantity() : 0;

                               PChar->BazaarID.clean();
                               GP_CLI_COMMAND_BAZAAR_LIST list{};
                               list.UniqueNo = PSeller->id;
                               list.ActIndex = PSeller->targid;
                               if (!inject(b, list))
                               {
                                   return 0;
                               }

                               GP_CLI_COMMAND_BAZAAR_BUY buy{};
                               buy.BazaarItemIndex = static_cast<uint8_t>(best);
                               buy.BuyNum          = num;
                               std::ignore         = inject(b, buy);

                               GP_CLI_COMMAND_BAZAAR_EXIT leave{};
                               std::ignore = inject(b, leave);
                               PChar->BazaarID.clean();

                               const uint32 gilAfter = PChar->getStorage(xi::Container::Inventory)->GetItem(0) ? PChar->getStorage(xi::Container::Inventory)->GetItem(0)->getQuantity() : 0;
                               return gilBefore > gilAfter ? gilBefore - gilAfter : 0;
                           });

        // dead: "return to your Home Point" (the same answer a player gives the death menu)
        ::lua.set_function("BotHomepoint", [](uint32 charId) -> bool
                           {
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (!PChar || !PChar->isDead())
                               {
                                   return false;
                               }

                               // (2026-11-20) not counted for conquest: see charutils::HomePoint
                               PChar->SetLocalVar("BotNoConquest", 1);

                               return action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::HomepointMenu, nullptr, 0);
                           });

        // its Home Point, where a warp takes it, and its nation
        ::lua.set_function("BotHome", [](uint32 charId) -> std::tuple<uint16, float, float, float, uint8>
                           {
                               if (const CCharEntity* PChar = charOf(botOf(charId)))
                               {
                                   const auto& home = PChar->profile.home_point;
                                   return { static_cast<uint16>(home.destination), home.p.x, home.p.y, home.p.z, static_cast<uint8>(PChar->profile.nation) };
                               }

                               const auto rset = db::preparedStmt("SELECT home_zone, home_x, home_y, home_z, nation FROM chars WHERE charid = ? LIMIT 1", charId);
                               if (!rset || !rset->next())
                               {
                                   return { 0, 0.0f, 0.0f, 0.0f, 0 };
                               }

                               return { rset->get<uint16>("home_zone"), rset->get<float>("home_x"), rset->get<float>("home_y"), rset->get<float>("home_z"), rset->get<uint8>("nation") };
                           });

        // (no such nation: San d'Oria's)
        ::lua.set_function("BotNationHome", [](uint8 nation) -> std::tuple<uint16, float, float, float>
                           {
                               const auto [zone, pos] = nationHome(static_cast<xi::Nation>(nation)).value_or(*nationHome(xi::Nation::Sandoria));
                               return { static_cast<uint16>(zone), pos.x, pos.y, pos.z };
                           });

        ::lua.set_function("BotSetHome", [](uint32 charId, uint16 zone, float x, float y, float z) -> bool
                           {
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (!PChar)
                               {
                                   return false;
                               }

                               setHome(PChar, static_cast<xi::ZoneId>(zone), position_t{ x, y, z, 0, 0 });
                               return true;
                           });

        ::lua.set_function("BotSavedPlace", [](uint32 charId) -> std::tuple<uint16, float, float, float>
                           {
                               const auto rset = db::preparedStmt("SELECT pos_zone, pos_x, pos_y, pos_z FROM chars WHERE charid = ? LIMIT 1", charId);
                               if (!rset || !rset->next())
                               {
                                   return { 0, 0.0f, 0.0f, 0.0f };
                               }

                               return { rset->get<uint16>("pos_zone"), rset->get<float>("pos_x"), rset->get<float>("pos_y"), rset->get<float>("pos_z") };
                           });

        // (2026-11-28, Discord "Telling a Squad member to raise is not working") dead with a Raise or Reraise offered: accept it,
        // the answer a player gives the raise menu. Nothing answered it before, so a raised bot stayed down until it went home,
        // and every later Raise on it was refused (raise.lua: a menu already open).
        ::lua.set_function("BotAcceptRaise", [](uint32 charId) -> bool
                           {
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (!PChar || !PChar->isDead() || PChar->m_hasRaise == 0)
                               {
                                   return false;
                               }

                               return action(charId, GP_CLI_COMMAND_ACTION_ACTIONID::RaiseMenu, nullptr, 0); // (StatusId 0 = Accept)
                           });

        // a new linkshell (as using a Linkshell item does): its id, 0 when the name is taken
        ::lua.set_function("BotMakeLinkshell", [](const std::string& name, uint16 color) -> uint32
                           { return linkshell::RegisterNewLinkshell(name, color); });

        botinvite::resolve       = &resolveSearchInvite;
        botpearl::handleResponse = &handlePearlResponse;
        ::lua.set_function("BotTradePearl", &tradePearl);

        // its linkpearl of this linkshell, in its bag: the slot, or -1
        auto pearlSlot = [](CCharEntity* PChar, uint32 lsId) -> int
        {
            if (auto* pearl = pearlFor(PChar, lsId))
            {
                return pearl->getSlotID();
            }

            return -1;
        };

        ::lua.set_function("BotHasPearl", [pearlSlot](uint32 charId, uint32 lsId) -> bool
                           {
                               CCharEntity* PChar = charOf(botOf(charId));
                               return PChar && lsId != 0 && pearlSlot(PChar, lsId) >= 0;
                           });

        // puts on its pearl of this linkshell (linkshell 2), the same packet the client sends from the Linkshell menu.
        // (addLinkpearl(name, true) is not used: it reloads the whole inventory, and what the bot wears then points at
        // freed items - saved as garbage, it crashed the next login.)
        // (2026-12-19, given pearls) link = 1 puts it on as linkshell 1: a pearl a player gave the bot (bots_given_ls.lua) goes
        // there, so the bot's own linkshell (always linkshell 2) never takes its place. Nothing or 2: linkshell 2, as before.
        ::lua.set_function("BotEquipPearl", [pearlSlot](uint32 charId, uint32 lsId, sol::optional<uint8> link) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || lsId == 0)
                               {
                                   return false;
                               }

                               const bool first    = link && *link == 1;
                               const auto wantSlot = first ? SLOT_LINK1 : SLOT_LINK2;
                               for (const auto slot : { SLOT_LINK1, SLOT_LINK2 })
                               {
                                   if (first && slot != wantSlot)
                                   {
                                       continue; // (asked for linkshell 1: only that one counts as "already on")
                                   }

                                   if (auto* worn = PChar->getLinkshell(slot); worn && worn->GetLSID() == lsId)
                                   {
                                       return true; // (already on)
                                   }
                               }

                               const int slot = pearlSlot(PChar, lsId);
                               if (slot < 0)
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_GROUP_COMLINK_ACTIVE pkt{};
                               pkt.a           = 15;
                               pkt.ItemIndex   = static_cast<uint8_t>(slot);
                               pkt.Category    = static_cast<uint8_t>(xi::Container::Inventory);
                               pkt.ActiveFlg   = static_cast<uint8_t>(GP_CLI_COMMAND_GROUP_COMLINK_ACTIVE_ACTIVEFLG::EquipOrCreate);
                               pkt.LinkshellId = static_cast<uint8_t>(first ? GP_CLI_COMMAND_GROUP_COMLINK_ACTIVE_LINKSHELLID::Linkshell1
                                                                            : GP_CLI_COMMAND_GROUP_COMLINK_ACTIVE_LINKSHELLID::Linkshell2);
                               if (!inject(b, pkt))
                               {
                                   return false;
                               }

                               auto* worn = PChar->getLinkshell(wantSlot);
                               return worn && worn->GetLSID() == lsId;
                           });

        // it left its linkshell: pearls off (the client's unequip packet), then the linkpearls thrown away (a shell
        // item, 513, is kept)
        // (2026-12-19, given pearls) keep = a linkshell whose pearl stays on and in the bag (the pearl a player gave it:
        // leaving its own bot linkshell no longer throws that one away). only = that linkshell's pearls alone go
        // (BotRemovePearl: it leaves a player's linkshell).
        auto dropPearls = [](uint32 charId, uint32 keep, uint32 only) -> uint32
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online)
                               {
                                   return 0;
                               }

                               auto spare = [keep, only](CItemLinkshell* PItem) -> bool
                               {
                                   const uint32 lsId = PItem->GetLSID();
                                   return (keep != 0 && lsId == keep) || (only != 0 && lsId != only);
                               };

                               for (const auto slot : { SLOT_LINK1, SLOT_LINK2 })
                               {
                                   auto* worn = PChar->getLinkshell(slot);
                                   if (!worn || worn->getLocationID() != static_cast<uint8>(xi::Container::Inventory) || spare(worn))
                                   {
                                       continue;
                                   }

                                   GP_CLI_COMMAND_GROUP_COMLINK_ACTIVE pkt{};
                                   pkt.a           = 15;
                                   pkt.ItemIndex   = worn->getSlotID();
                                   pkt.Category    = static_cast<uint8_t>(xi::Container::Inventory);
                                   pkt.ActiveFlg   = static_cast<uint8_t>(GP_CLI_COMMAND_GROUP_COMLINK_ACTIVE_ACTIVEFLG::Unequip);
                                   pkt.LinkshellId = static_cast<uint8_t>(slot == SLOT_LINK1 ? GP_CLI_COMMAND_GROUP_COMLINK_ACTIVE_LINKSHELLID::Linkshell1
                                                                                             : GP_CLI_COMMAND_GROUP_COMLINK_ACTIVE_LINKSHELLID::Linkshell2);
                                   inject(b, pkt);
                               }

                               uint32          dropped = 0;
                               CItemContainer* inv     = PChar->getStorage(xi::Container::Inventory);
                               for (uint8 slot = 1; slot <= inv->GetSize(); ++slot)
                               {
                                   auto* PItem = dynamic_cast<CItemLinkshell*>(inv->GetItem(slot));
                                   if (!PItem || PItem->getID() == 513 || PItem->isBusy() || spare(PItem))
                                   {
                                       continue;
                                   }

                                   auto transaction = ItemClaimTransaction::start(PChar);
                                   if (transaction && transaction->take(xi::Container::Inventory, slot, 1) && transaction->commit())
                                   {
                                       dropped++;
                                   }
                               }

                               return dropped;
                           };

        ::lua.set_function("BotDropPearls", [dropPearls](uint32 charId, sol::optional<uint32> keep) -> uint32
                           { return dropPearls(charId, keep.value_or(0), 0); });

        // (2026-12-19, given pearls) it leaves this linkshell only: that pearl off and thrown away. -> how many went
        ::lua.set_function("BotRemovePearl", [dropPearls](uint32 charId, uint32 lsId) -> uint32
                           { return lsId == 0 ? 0 : dropPearls(charId, 0, lsId); });

        // (2026-12-19, given pearls) the linkpearls in its bag (a Linkshell item, 513, and broken pearls left out):
        // { { slot, ls = linkshell id, item = 514 or 515, name = the linkshell's name }, ... }
        ::lua.set_function("BotPearls", [](uint32 charId) -> sol::table
                           {
                               auto         t     = ::lua.create_table();
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (!PChar)
                               {
                                   return t;
                               }

                               CItemContainer* inv = PChar->getStorage(xi::Container::Inventory);
                               for (uint8 slot = 1; slot <= inv->GetSize(); ++slot)
                               {
                                   auto* PItem = dynamic_cast<CItemLinkshell*>(inv->GetItem(slot));
                                   if (!PItem || PItem->getID() == 513 || PItem->GetLSType() == LSTYPE_BROKEN || PItem->GetLSID() == 0)
                                   {
                                       continue;
                                   }

                                   std::string name;
                                   if (CLinkshell* PLinkshell = linkshell::GetLinkshell(PItem->GetLSID()))
                                   {
                                       name = PLinkshell->getName();
                                   }
                                   else
                                   {
                                       name = PItem->getSignature();
                                   }

                                   auto row    = ::lua.create_table();
                                   row["slot"] = slot;
                                   row["ls"]   = PItem->GetLSID();
                                   row["item"] = PItem->getID();
                                   row["name"] = name;
                                   t.add(row);
                               }

                               return t;
                           });

        // (2026-12-19, given pearls) the linkshells a character wears now, a bot or a real player in this map server:
        // { ls1 = id, ls2 = id, name1, name2 } (0 and "" for an empty slot), or nil when it is not here
        ::lua.set_function("WornLinkshells", [](uint32 charId) -> sol::object
                           {
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (!PChar)
                               {
                                   PChar = zoneutils::GetChar(charId);
                               }

                               if (!PChar)
                               {
                                   return sol::lua_nil;
                               }

                               auto t     = ::lua.create_table();
                               t["ls1"]   = PChar->PLinkshell1 ? PChar->PLinkshell1->getID() : 0u;
                               t["ls2"]   = PChar->PLinkshell2 ? PChar->PLinkshell2->getID() : 0u;
                               t["name1"] = PChar->PLinkshell1 ? std::string(PChar->PLinkshell1->getName()) : std::string();
                               t["name2"] = PChar->PLinkshell2 ? std::string(PChar->PLinkshell2->getName()) : std::string();
                               return t;
                           });

        // a /tell from the bot to someone (the same packet the client sends)
        ::lua.set_function("BotTell", [](uint32 charId, const std::string& to, const std::string& text) -> bool
                           {
                               Bot* b = botOf(charId);
                               if (!charOf(b) || !b->online || text.empty() || to.empty())
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_CHAT_NAME pkt{};
                               pkt.unknown04 = 3; // (the server checks these two the way the client sends them)
                               pkt.unknown05 = 0;
                               std::strncpy(reinterpret_cast<char*>(pkt.sName), to.c_str(), sizeof(pkt.sName) - 1);
                               std::strncpy(reinterpret_cast<char*>(pkt.Mes), text.c_str(), sizeof(pkt.Mes) - 1);
                               return inject(b, pkt);
                           });

        // the friend list as the bots see it (bots_friends.lua): every entry a real player has for a bot.
        // { { bot = bot charid, acc = player account, name = the player's character (the one on, if any),
        //     mutual = both listed and accepted, asked = the player's request still waits, listed = the bot lists them } }
        ::lua.set_function("BotFriendList", []() -> sol::table
                           {
                               auto out = ::lua.create_table();
                               auto rset = db::preparedStmt("SELECT p.accid AS acc, bc.charid AS bot, p.pending AS ppending, "
                                                            "COALESCE(b.pending, 1) AS bpending, (b.accid IS NOT NULL) AS listed, "
                                                            "COALESCE((SELECT c.charname FROM chars c LEFT JOIN accounts_sessions s ON s.charid = c.charid "
                                                            "WHERE c.accid = p.accid ORDER BY s.charid IS NULL, c.charid LIMIT 1), '') AS pname "
                                                            "FROM accounts_friends p "
                                                            "JOIN chars bc ON bc.accid = p.friend_accid "
                                                            "LEFT JOIN accounts_friends b ON b.accid = p.friend_accid AND b.blacklist = 0 AND b.friend_accid = p.accid "
                                                            "WHERE p.accid < ? AND p.friend_accid >= ? AND p.blacklist = 0",
                                                            BotAccBase, BotAccBase);
                               if (!rset)
                               {
                                   return out;
                               }

                               int i = 1;
                               while (rset->next())
                               {
                                   const bool playerPending = rset->get<uint32>("ppending") != 0;
                                   const bool listed        = rset->get<uint32>("listed") != 0;
                                   const bool botPending    = rset->get<uint32>("bpending") != 0;

                                   auto row      = ::lua.create_table();
                                   row["bot"]    = rset->get<uint32>("bot");
                                   row["acc"]    = rset->get<uint32>("acc");
                                   row["name"]   = rset->get<std::string>("pname");
                                   row["mutual"] = !playerPending && listed && !botPending;
                                   row["asked"]  = playerPending;
                                   row["listed"] = listed;
                                   out[i++]      = row;
                               }

                               return out;
                           });

        // (2026-12-16, the Squads menu's Friends tab) how many friend requests bots sent a real player that wait for an
        // answer in the game's Friend List: the bot lists the player, still pending, and the player has no entry for it yet.
        // Read only.
        ::lua.set_function("BotFriendRequestsWaiting", [](const std::string& playerName) -> uint32
                           {
                               const uint32 acc = playerAccount(playerName);
                               if (acc == 0)
                               {
                                   return 0;
                               }

                               if (auto rset = db::preparedStmt("SELECT COUNT(*) AS n FROM accounts_friends b "
                                                                "LEFT JOIN accounts_friends p ON p.accid = b.friend_accid AND p.friend_accid = b.accid "
                                                                "WHERE b.accid >= ? AND b.friend_accid = ? AND b.blacklist = 0 AND b.pending = 1 AND p.accid IS NULL",
                                                                BotAccBase, acc);
                                   rset && rset->next())
                               {
                                   return rset->get<uint32>("n");
                               }

                               return 0;
                           });

        // a bot sends a real player a friend request (the game shows it like any other): ok, why
        // ("sent", or why not: "not on", "no such player", "blocked", "listed" = it already lists them or asked before,
        // "asked" = the player asked it first, "full", "mailbox")
        ::lua.set_function("BotFriendRequest", [](uint32 charId, const std::string& playerName) -> std::tuple<bool, std::string>
                           {
                               Bot* b = botOf(charId);
                               if (!charOf(b) || !b->online)
                               {
                                   return { false, "not on" };
                               }

                               const uint32 acc = playerAccount(playerName);
                               if (acc == 0)
                               {
                                   return { false, "no such player" };
                               }

                               bool blocked = false, listed = false, asked = false;
                               if (auto rset = db::preparedStmt("SELECT accid, blacklist FROM accounts_friends "
                                                                "WHERE (accid = ? AND friend_accid = ?) OR (accid = ? AND friend_accid = ?)",
                                                                b->accId, acc, acc, b->accId))
                               {
                                   while (rset->next())
                                   {
                                       const bool mine = rset->get<uint32>("accid") == b->accId;
                                       const bool black = rset->get<uint32>("blacklist") != 0;
                                       blocked = blocked || (!mine && black);
                                       listed  = listed || mine;
                                       asked   = asked || (!mine && !black);
                                   }
                               }

                               if (blocked || listed || asked)
                               {
                                   return { false, blocked ? "blocked" : (listed ? "listed" : "asked") };
                               }

                               std::vector<bool> used(FriendListSize, false);
                               if (auto rset = db::preparedStmt("SELECT list_index FROM accounts_friends WHERE accid = ? AND blacklist = 0", b->accId))
                               {
                                   while (rset->next())
                                   {
                                       const auto index = rset->get<uint32>("list_index");
                                       if (index < FriendListSize)
                                       {
                                           used[index] = true;
                                       }
                                   }
                               }

                               const auto it = std::find(used.begin(), used.end(), false);
                               if (it == used.end())
                               {
                                   return { false, "full" };
                               }

                               const auto index = static_cast<uint32>(std::distance(used.begin(), it));
                               db::preparedStmt("INSERT INTO accounts_friends(accid, blacklist, list_index, friend_accid, display_order, name, pending) VALUES(?, 0, ?, ?, ?, ?, 1)",
                                                b->accId, index, acc, index, playerName.substr(0, 15));
                               if (!postMail(b, acc, polmail::FriendRequest, polmail::TitleRequest, playerName, polmail::TitleRequest))
                               {
                                   db::preparedStmt("DELETE FROM accounts_friends WHERE accid = ? AND blacklist = 0 AND friend_accid = ? AND pending = 1", b->accId, acc);
                                   return { false, "mailbox" };
                               }

                               ShowInfoFmt("[bots] {} sent {} a friend request", b->name, playerName);
                               return { true, "sent" };
                           });

        // a bot leaves a friend a message (the game's own: the icon lights up, it waits when they are off). Mail needs
        // no log in, so a bot that is off can write too (bots_friends.lua: the mail you find after days away).
        // As in the era, only to a friend: both listed, both accepted.
        ::lua.set_function("BotSendMessage", [](uint32 charId, const std::string& playerName, const std::string& text) -> bool
                           {
                               Bot* b = botOf(charId);
                               const uint32 acc = playerAccount(playerName);
                               if (b == nullptr || acc == 0)
                               {
                                   return false;
                               }

                               auto rset = db::preparedStmt("SELECT COUNT(*) AS n FROM accounts_friends "
                                                            "WHERE blacklist = 0 AND pending = 0 AND ((accid = ? AND friend_accid = ?) OR (accid = ? AND friend_accid = ?))",
                                                            b->accId, acc, acc, b->accId);
                               if (!rset || !rset->next() || rset->get<uint32>("n") != 2)
                               {
                                   return false;
                               }

                               std::string clean;
                               for (const char c : text)
                               {
                                   if (static_cast<uint8>(c) >= 0x20 && static_cast<uint8>(c) < 0x7F && clean.size() < 120)
                                   {
                                       clean += c;
                                   }
                               }

                               if (clean.empty() || !postMail(b, acc, polmail::Plain, polmail::TitlePlain, clean, polmail::TitlePlain))
                               {
                                   return false;
                               }

                               ShowInfoFmt("[bots] {} left {} a message", b->name, playerName);
                               return true;
                           });

        ::lua.set_function("BotChat", [](uint32 charId, uint8 kind, const std::string& text) -> bool
                           {
                               Bot* b = botOf(charId);
                               if (!charOf(b) || !b->online || text.empty())
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_CHAT_STD pkt{};
                               pkt.Kind = kind;
                               std::strncpy(reinterpret_cast<char*>(pkt.Str), text.c_str(), sizeof(pkt.Str) - 1);
                               return inject(b, pkt);
                           });

        ::lua.set_function("BotAnswerInvite", [](uint32 charId, bool accept) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || PChar->InvitePending.entity.UniqueNo == 0)
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_GROUP_SOLICIT_RES res{};
                               res.Res = static_cast<uint8_t>(accept ? GP_CLI_COMMAND_GROUP_SOLICIT_RES_RES::Accept : GP_CLI_COMMAND_GROUP_SOLICIT_RES_RES::Decline);
                               return inject(b, res);
                           });

        // the bot invites a player (the player answers with /join, as with any invite). kind: nothing or "party" for a party;
        // "alliance" (alliances, 2026-12-13): the bot leads a party and invites the leader of another party into an alliance
        ::lua.set_function("BotInvite", [](uint32 charId, const sol::object& who, const sol::optional<std::string>& kind) -> bool
                           {
                               Bot*         b       = botOf(charId);
                               CCharEntity* PChar   = charOf(b);
                               CBaseEntity* PTarget = targetOf(who);
                               if (!PChar || !PTarget || PTarget->objtype != TYPE_PC)
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_GROUP_SOLICIT_REQ pkt{};
                               pkt.UniqueNo = PTarget->id;
                               pkt.ActIndex = PTarget->loc.zone == PChar->loc.zone ? PTarget->targid : 0;
                               pkt.Kind     = PartyKind::Party;
                               if (kind && *kind == "alliance")
                               {
                                   pkt.Kind = PartyKind::Alliance;
                                   ShowInfoFmt("[bots] {} invites {} to an alliance", PChar->getName(), PTarget->getName());
                                   return inject(b, pkt);
                               }

                               ShowInfoFmt("[bots] {} invites {} to a party", PChar->getName(), PTarget->getName());
                               return inject(b, pkt);
                           });

        // (alliances, 2026-12-13) The party a bot leads joins the alliance of a player, as if the player had sent it an alliance
        // invitation (/acmd add) and the bot had accepted: the checks of both packets (0x06e_group_solicit_req.cpp,
        // 0x074_group_solicit_res.cpp) and the same calls, without a client. -> ok, why not
        // (round 7) leaderDown = true: the repair pass of a formed alliance takes back in a party whose leader lies dead and none
        // of whose members stands (they fell outside the alliance, so its Raise rows could not reach them). A bot answers no
        // invitation window, so nothing waits on it; any other call keeps the packet's check (a fallen leader cannot accept)
        ::lua.set_function("BotAllianceJoin", [](uint32 charId, uint32 playerId, sol::optional<bool> leaderDown) -> std::tuple<bool, std::string>
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               CCharEntity* PHead = zoneutils::GetChar(playerId);
                               if (!b || !b->online || !PChar || !PHead)
                               {
                                   return { false, "offline" };
                               }

                               // the one who invites: it leads a party, and the alliance when there is one, and that has room
                               if (!PHead->PParty || PHead->PParty->GetLeader() != PHead)
                               {
                                   return { false, "no party" };
                               }

                               CAlliance* PAlliance = PHead->PParty->m_PAlliance;
                               if (PAlliance && PAlliance->getMainParty() != PHead->PParty)
                               {
                                   return { false, "not alliance leader" };
                               }

                               // the one invited: alive, the leader of a party that is in no alliance, not Level Synced
                               if (!PChar->PParty || PChar->PParty->GetLeader() != PChar)
                               {
                                   return { false, "not leader" };
                               }

                               if (PChar->PParty == PHead->PParty)
                               {
                                   return { false, "same party" };
                               }

                               if (PChar->PParty->m_PAlliance)
                               {
                                   return { PChar->PParty->m_PAlliance == PAlliance, "allied" };
                               }

                               if (PAlliance && PAlliance->isFull())
                               {
                                   return { false, "full" };
                               }

                               if (PChar->isDead() && !leaderDown.value_or(false))
                               {
                                   return { false, "dead" };
                               }

                               if (PChar->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::LevelSync))
                               {
                                   return { false, "synced" };
                               }

                               if (PChar->PParty->HasTrusts() || PHead->PParty->HasTrusts())
                               {
                                   return { false, "trusts" };
                               }

                               PChar->InvitePending.clean();
                               if (!PAlliance)
                               {
                                   PAlliance                  = new CAlliance(PHead);
                                   PHead->PParty->m_PAlliance = PAlliance;
                               }

                               PAlliance->addParty(PChar->PParty);
                               if (PChar->PParty->m_PAlliance != PAlliance)
                               {
                                   return { false, "refused" };
                               }

                               ShowInfoFmt("[bots] {}'s party joins {}'s alliance", PChar->getName(), PHead->getName());
                               return { true, "" };
                           });

        // (alliances) the party a bot leads leaves its alliance (/acmd leave: the same packet); the last party ends the alliance
        ::lua.set_function("BotAllianceLeave", [](uint32 charId) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !PChar->PParty || !PChar->PParty->m_PAlliance || PChar->PParty->GetLeader() != PChar)
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_GROUP_LEAVE pkt{};
                               pkt.Kind = PartyKind::Alliance;
                               return inject(b, pkt);
                           });

        // (alliances) the alliance a player leads ends, as /acmd breakup ends it (0x070_group_breakup.cpp: the same call).
        // The parties stay parties. For "!squad alliance breakup", which has no client packet behind it.
        ::lua.set_function("BotAllianceBreakup", [](uint32 playerId) -> bool
                           {
                               CCharEntity* PHead = zoneutils::GetChar(playerId);
                               if (!PHead || !PHead->PParty || PHead->PParty->GetLeader() != PHead)
                               {
                                   return false;
                               }

                               CAlliance* PAlliance = PHead->PParty->m_PAlliance;
                               if (!PAlliance || PAlliance->getMainParty() != PHead->PParty)
                               {
                                   return false;
                               }

                               ShowInfoFmt("[bots] {}'s alliance is broken up", PHead->getName());
                               PAlliance->dissolveAlliance();
                               return true;
                           });

        // Join a player's party the way accepting an invite would, but without an invite packet: a normal
        // invite is refused for anyone already in a party, and the client cannot target someone in another
        // area at all. This is what a "want a party?" tell uses, so it works from anywhere and when the
        // player is already grouped. The bot then follows and zones over on its own.
        // (2026-12-18, Discord Yumainai: "mates still don't join party on HC Silver"; the log only had "could not join
        // the party of Yinsu after 12 tries (party size 1)") BotJoinParty says no without a reason, and nothing in three
        // logs told which of its five ways out was taken. BotJoinPartyWhy(charId, playerId) reads the same things and
        // names the one a join would stop at now ("" when nothing is in its way). It changes nothing.
        ::lua.set_function("BotJoinPartyWhy", [](uint32 charId, uint32 playerId) -> std::string
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               CCharEntity* PHead = zoneutils::GetChar(playerId);
                               if (!b || !PChar)
                               {
                                   return "the mate is not a bot player in the world";
                               }

                               if (!b->online)
                               {
                                   return "the mate is not online yet";
                               }

                               if (!PHead)
                               {
                                   return "the party's head is not in the world";
                               }

                               const auto partyLine = [](CParty* PParty) -> std::string
                               {
                                   CBattleEntity* PLeader = PParty->GetLeader();
                                   return fmt::format("party {} led by {}, {} member(s) here, {} in the database", PParty->GetPartyID(),
                                                      PLeader != nullptr ? PLeader->getName() : std::string("nobody"), PParty->members.size(),
                                                      PParty->LoadPartySize());
                               };

                               if (PChar->PParty)
                               {
                                   if (PChar->PParty == PHead->PParty)
                                   {
                                       return "";
                                   }

                                   return fmt::format("the mate is in another party ({})", partyLine(PChar->PParty));
                               }

                               if (!PHead->PParty)
                               {
                                   // BotJoinParty defers a join while the leader's saved party reloads.
                                   // Report the pending request without scheduling another one.
                                   if (squad::alliance::SwitchedOn() && PHead->ReloadParty())
                                   {
                                       return "the party has not loaded yet (reload pending)";
                                   }

                                   return "";
                               }

                               if (PHead->PParty->GetLeader() != PHead)
                               {
                                   return fmt::format("{} does not lead the party it is in ({})", PHead->getName(), partyLine(PHead->PParty));
                               }

                               if (PHead->PParty->IsFull())
                               {
                                   return fmt::format("the party counts as full ({})", partyLine(PHead->PParty));
                               }

                               return "";
                           });

        ::lua.set_function("BotJoinParty", [](uint32 charId, uint32 playerId) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               CCharEntity* PHead = zoneutils::GetChar(playerId);
                               if (!b || !b->online || !PChar || !PHead)
                               {
                                   return false;
                               }

                               if (PChar->PParty)
                               {
                                   return PChar->PParty == PHead->PParty;
                               }

                               if (!PHead->PParty)
                               {
                                   // (alliances, 2026-12-14) a head that is in a party which is not loaded yet (it changed
                                   // areas this moment, with all its members: the area put them out together, and
                                   // charutils::LoadParty has not run for it) gets no new party here. The new one could
                                   // not take the head in (its party counts six in the database), was left on it all the
                                   // same, and its members then loaded into it: a party without its leader, lost to the
                                   // alliance. The caller tries again when the head's party is back. (2026-12-14) Not asked
                                   // with alliances switched off, as before them.
                                   if (squad::alliance::SwitchedOn())
                                   {
                                       if (auto rset = db::preparedStmt("SELECT partyid FROM accounts_parties WHERE charid = ? LIMIT 1", PHead->id);
                                           rset && rset->next())
                                       {
                                           // (review E7) a row whose party nobody loads (a row left over) refused here for
                                           // ever: the head's party is loaded from it at the end of this tick, as after a
                                           // change of area (charutils::ReloadParty: it joins that party in memory or makes
                                           // it anew from the row), and the caller's next try finds it
                                           if (!PHead->ReloadParty())
                                           {
                                               ShowInfoFmt("[bots] {} has a party in the database but none loaded: loading it before {} joins", PHead->getName(), PChar->getName());
                                               PHead->ReloadPartyInc();
                                           }

                                           return false;
                                       }
                                   }

                                   PHead->PParty = new CParty(PHead);
                               }

                               // (trusts / squad mates may be out: IsFull() counts them)
                               if (PHead->PParty->GetLeader() != PHead || PHead->PParty->IsFull())
                               {
                                   return false;
                               }

                               // (alliances, soak Q2) a bot with no party in memory can still have a party row: it changed
                               // areas with its party a moment ago and that party was not loaded for it again. AddMember's
                               // INSERT then failed (one row per character), the old row kept it in its old party in the
                               // database, and that party counted six in IsFull: nobody could join it any more (members
                               // lined up for party 1 were sent home after "form" right after a change of area).
                               // (2026-12-14) With alliances switched off nothing is deleted, as before them.
                               if (squad::alliance::SwitchedOn())
                               {
                                   db::preparedStmt("DELETE FROM accounts_parties WHERE charid = ?", PChar->id);
                               }

                               PHead->PParty->AddMember(PChar);

                               if (PChar->PParty != PHead->PParty)
                               {
                                   ShowErrorFmt("[bots] {} could not be added to {}'s party", PChar->getName(), PHead->getName());
                                   return false;
                               }

                               // send the full member list now (the normal AddMember reload is asynchronous)
                               PHead->PParty->ReloadPartyMembers(PHead);
                               ShowInfoFmt("[bots] {} joins {}'s party", PChar->getName(), PHead->getName());
                               return true;
                           });

        // the bot (party leader) hands the leader role to someone in the party
        ::lua.set_function("BotMakeLeader", [](uint32 charId, const std::string& name) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !PChar->PParty || PChar->PParty->GetLeader() != PChar)
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_GROUP_CHANGE2 pkt{};
                               std::strncpy(reinterpret_cast<char*>(pkt.sName), name.c_str(), sizeof(pkt.sName) - 1);
                               pkt.Kind       = static_cast<uint8_t>(GP_CLI_COMMAND_GROUP_CHANGE2_KIND::Party);
                               pkt.ChangeKind = static_cast<uint8_t>(GP_CLI_COMMAND_GROUP_CHANGE2_CHANGEKIND::SetPartyLeader);
                               return inject(b, pkt);
                           });

        // Level Sync on a party member (the leader's /levelsync, the same packet the client sends); an empty name turns it off.
        // The server's own rules apply: the target must be level 10+ and in the same area.
        ::lua.set_function("BotLevelSync", [](uint32 charId, const std::string& name) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || !PChar->PParty || PChar->PParty->GetLeader() != PChar)
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_GROUP_CHANGE2 pkt{};
                               std::strncpy(reinterpret_cast<char*>(pkt.sName), name.c_str(), sizeof(pkt.sName) - 1);
                               pkt.Kind       = static_cast<uint8_t>(GP_CLI_COMMAND_GROUP_CHANGE2_KIND::Party);
                               pkt.ChangeKind = static_cast<uint8_t>(name.empty() ? GP_CLI_COMMAND_GROUP_CHANGE2_CHANGEKIND::DisableLevelSync
                                                                                  : GP_CLI_COMMAND_GROUP_CHANGE2_CHANGEKIND::SetLevelSync);

                               // a bot can keep a Level Sync effect from a party it left: that blocks every new sync, so it goes
                               CParty* PParty = PChar->PParty;
                               if (!name.empty() && PParty->GetSyncTarget() == nullptr)
                               {
                                   for (auto* member : PParty->members)
                                   {
                                       if (member && botOf(member->id) && member->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::LevelSync))
                                       {
                                           member->StatusEffectContainer->DelStatusEffectSilent(xi::StatusEffect::LevelSync);
                                           ShowInfoFmt("[bots] {}: an old Level Sync effect removed", member->getName());
                                       }
                                   }
                               }

                               const bool sent = inject(b, pkt);
                               if (sent && !name.empty() && PParty == PChar->PParty && PParty->GetSyncTarget() == nullptr)
                               {
                                   // why the server said no (the leader's message is not visible for a bot)
                                   std::string why = "unknown";
                                   for (auto* member : PParty->members)
                                   {
                                       if (!member)
                                       {
                                           continue;
                                       }

                                       if (member->getName() == name && member->GetMLevel() < 10)
                                       {
                                           why = fmt::format("{} is below level 10", name);
                                       }
                                       else if (member->getName() == name && member->getZone() != PChar->getZone())
                                       {
                                           why = fmt::format("{} is in another area", name);
                                       }
                                       else if (member->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::LevelRestriction, xi::StatusEffect::LevelSync,
                                                                                                xi::StatusEffect::SjRestriction, xi::StatusEffect::Confrontation,
                                                                                                xi::StatusEffect::Battlefield }))
                                       {
                                           why = fmt::format("{} has a level restriction / sync / battlefield effect", member->getName());
                                       }
                                   }

                                   ShowWarningFmt("[bots] {}: Level Sync on {} refused ({})", PChar->getName(), name, why);
                               }

                               return sent;
                           });

        // whose level its party is synced to ("" = none)
        ::lua.set_function("BotSyncTarget", [](uint32 charId) -> std::string
                           {
                               CCharEntity* PChar = charOf(botOf(charId));
                               if (!PChar || !PChar->PParty || !PChar->PParty->GetSyncTarget())
                               {
                                   return "";
                               }

                               return PChar->PParty->GetSyncTarget()->getName();
                           });

        // the bot the Lua side works on now (0 = none), so the watchdog's last line names it if that work never ends
        ::lua.set_function("BotWorkingOn", [](uint32 charId)
                           { map_progress::about(charId); });

        // how fast the bots run at normal speed (yalms per second), set from bots.lua
        ::lua.set_function("BotSetRunSpeed", [](float yalmsPerSec) -> float
                           {
                               g_runYalmsPerSec = std::clamp(yalmsPerSec, 1.0f, 10.0f);
                               return g_runYalmsPerSec;
                           });

        ::lua.set_function("BotLeaveParty", [](uint32 charId) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !PChar->PParty)
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_GROUP_LEAVE pkt{};
                               pkt.Kind = PartyKind::Party;
                               return inject(b, pkt);
                           });

        // lot on a pool slot, the same packet the client sends. Returns ok, reason. Refused (empty slot, already
        // lotted or passed, bag full, a Rare it already has) where CTreasurePool::lotItem would silently ignore the lot.
        ::lua.set_function("BotLot", [](uint32 charId, uint8 slot) -> std::tuple<bool, std::string>
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || b->zoning)
                               {
                                   return { false, "offline" };
                               }

                               CTreasurePool* pool = PChar->PTreasurePool;
                               if (!pool)
                               {
                                   return { false, "no pool" };
                               }

                               if (slot >= TREASUREPOOL_SIZE || pool->getItems()[slot].ID == 0)
                               {
                                   return { false, "empty slot" };
                               }

                               // copied before injecting: the lot may complete the set and resolve the item at once
                               const uint16 itemId = pool->getItems()[slot].ID;
                               if (pool->hasLottedItem(PChar, slot))
                               {
                                   return { false, "already acted" };
                               }

                               if (PChar->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() == 0)
                               {
                                   return { false, "bag full" };
                               }

                               const CItem* PDef = xi::items::lookup(itemId);
                               if (PDef && PDef->hasFlag(xi::ItemFlag::Rare) && charutils::HasItem(PChar, itemId))
                               {
                                   return { false, "rare held" };
                               }

                               GP_CLI_COMMAND_TROPHY_ENTRY pkt{};
                               pkt.TrophyItemIndex = slot;
                               if (!inject(b, pkt))
                               {
                                   return { false, "not accepted" };
                               }

                               ShowInfoFmt("[bots-loot] {} lots on item {} (pool slot {})", PChar->getName(), itemId, slot);
                               return { true, "" };
                           });

        // pass on a pool slot (also takes back its own lot), the same packet the client sends
        ::lua.set_function("BotPass", [](uint32 charId, uint8 slot) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || b->zoning || PChar->PTreasurePool == nullptr)
                               {
                                   return false;
                               }

                               CTreasurePool* pool = PChar->PTreasurePool;
                               if (slot >= TREASUREPOOL_SIZE || pool->getItems()[slot].ID == 0 || pool->hasPassedItem(PChar, slot))
                               {
                                   return false;
                               }

                               GP_CLI_COMMAND_TROPHY_ABSENCE pkt{};
                               pkt.TrophyItemIndex = slot;
                               return inject(b, pkt);
                           });

        // XI: Forever Offline (Squadmates V2, 2026-12-11, Discord bug report) a squad mate's body passes on everything
        // (squad_recruits.lua passLoot, the "no share" perk), but a party pool waits for every member, so a drop sat in the
        // pool until its timer. A Classic squad mate is a Trust, not a pool member, so the player got it at once. When every
        // other member of the player's pool has passed on this slot, the player lots on it here, as its own lot button does
        // (0x041 trophy entry), and wins it at once. Never over the player's own lot or pass, never with a full bag, never
        // for a Rare it already holds: then the pool waits as usual. A bot that lotted is never overruled.
        // Returns true when the player lotted.
        ::lua.set_function("BotOwnerTakes", [](uint32 playerId, uint8 slot) -> bool
                           {
                               CCharEntity* PChar = zoneutils::GetChar(playerId);
                               if (PChar == nullptr || PChar->PTreasurePool == nullptr || slot >= TREASUREPOOL_SIZE)
                               {
                                   return false;
                               }

                               CTreasurePool* pool   = PChar->PTreasurePool;
                               const uint16   itemId = pool->getItems()[slot].ID;
                               if (itemId == 0 || pool->hasLottedItem(PChar, slot) ||
                                   PChar->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() == 0)
                               {
                                   return false;
                               }

                               const CItem* PDef = xi::items::lookup(itemId);
                               if (PDef && PDef->hasFlag(xi::ItemFlag::Rare) && charutils::HasItem(PChar, itemId))
                               {
                                   return false;
                               }

                               if (pool->memberCount() < 2)
                               {
                                   return false; // (alone: the pool hands it over by itself)
                               }

                               for (CCharEntity* PMember : pool->getMembers())
                               {
                                   if (PMember != PChar && !pool->hasPassedItem(PMember, slot))
                                   {
                                       return false;
                                   }
                               }

                               pool->lotItem(PChar, slot, xirand::GetRandomNumber(1, 1000));
                               ShowInfoFmt("[bots-loot] {} takes item {} (pool slot {}): everyone else passed", PChar->getName(), itemId, slot);
                               return true;
                           });

#ifdef XITROVE_TEST_HOOKS
        // (2026-12-21, xi_test only) rareLotFor on a test character, the ids in `players` counting as the pool's players and
        // every other member as a bot player. -> true when mateId lotted
        ::lua.set_function("BotsTestRareLot", [](uint32 mateId, uint8 slot, sol::table players) -> bool
                           {
                               CCharEntity* PMate = zoneutils::GetChar(mateId);
                               if (PMate == nullptr || PMate->PTreasurePool == nullptr || slot >= TREASUREPOOL_SIZE)
                               {
                                   return false;
                               }

                               std::set<uint32> ids;
                               for (const auto& [_, v] : players)
                               {
                                   ids.insert(v.as<uint32>());
                               }

                               return rareLotFor(PMate, PMate->PTreasurePool, PMate->PTreasurePool->getItems()[slot].ID, slot,
                                                 [&ids](const CCharEntity* member)
                                                 {
                                                     return ids.contains(member->id);
                                                 });
                           });
#endif

        // (2026-12-10, recruits) the exp a bot character has on a job, or -1. squad_recruits.lua writes an enlisted squad
        // mate's exp back to its squad row with it (Lua has no other way to read a character's exp).
        ::lua.set_function("BotJobExp", [](uint32 charId, uint8 job) -> int32
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || job >= MAX_JOBTYPE)
                               {
                                   return -1;
                               }

                               return static_cast<int32>(PChar->jobs.exp[job]);
                           });

        // (2026-12-10, recruits earn their own merits) Does this character earn limit points in place of exp at 75 (the
        // game's own switch, packet 0x0BE ChangeMode)? BotMeritMode(charId) answers for any character in the world, a
        // real player too; BotMeritMode(botId, true | false) also sets it for a bot character, as the packet does.
        // squad_recruit_merits.lua keeps a recruit on its owner's choice with it. -> the mode afterwards
        ::lua.set_function("BotMeritMode", [](uint32 charId, sol::object const& on) -> bool
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = b ? charOf(b) : zoneutils::GetChar(charId);
                               if (!PChar || (b && !b->online))
                               {
                                   return false;
                               }

                               if (b && on.is<bool>() && PChar->MeritMode != on.as<bool>())
                               {
                                   const bool want = on.as<bool>();
                                   if (db::preparedStmt("UPDATE char_exp SET mode = ? WHERE charid = ? LIMIT 1", want ? 1 : 0, PChar->id))
                                   {
                                       PChar->MeritMode = want;
                                   }
                               }

                               return PChar->MeritMode;
                           });

        // the limit points a bot character has toward its next merit point (0-9999), or -1
        ::lua.set_function("BotLimitPoints", [](uint32 charId) -> int32
                           {
                               Bot*         b     = botOf(charId);
                               CCharEntity* PChar = charOf(b);
                               if (!PChar || !b->online || PChar->PMeritPoints == nullptr)
                               {
                                   return -1;
                               }

                               return static_cast<int32>(PChar->PMeritPoints->GetLimitPoints());
                           });
    }

    // Your own party chat: orders for bots in your party ("follow", "stay", "attack", "stop") -> xi.bots.partyOrder
    auto OnIncomingPacket(MapSession* session, CCharEntity* PChar, CBasicPacket& packet) -> bool override
    {
        if (botOf(PChar->id))
        {
            return false;
        }

        if (handlePearlResponse(session, PChar, packet))
        {
            return true;
        }

        // (2026-12-20, the owner's decision) the game's own Remove (the party menu, /pcmd kick) of a bot from a real player's
        // party is the player dismissing it. The stock handler kicks it here, then Lua is told at once (xi.bots.onPartyKick:
        // bots_party_keep.lua), before anything (a bot's own turn, the alliance's pass) can put it back. Also one changing
        // areas or offline, in his party only in the database (the stock handler's other branch). A Remove that took nobody
        // out tells nothing.
        if (packet.getType() == 0x071)
        {
            const auto* strike = packet.as<GP_CLI_COMMAND_GROUP_STRIKE>();
            if (static_cast<GP_CLI_COMMAND_GROUP_STRIKE_KIND>(strike->Kind) != GP_CLI_COMMAND_GROUP_STRIKE_KIND::Party || !PChar->PParty)
            {
                return false;
            }

            const auto name    = asStringFromUntrustedSource(strike->sName, sizeof(strike->sName));
            auto*      PVictim = dynamic_cast<CCharEntity*>(PChar->PParty->GetMemberByName(name));
            const auto botId   = [&]() -> uint32
            {
                if (PVictim != nullptr)
                {
                    return PVictim->id;
                }

                return charutils::getCharIdFromName(name);
            }();

            // its party row, as the stock handler reads it for a member that is not loaded here
            const auto hasRow = [&]() -> bool
            {
                const auto rset = db::preparedStmt("SELECT charid FROM accounts_parties WHERE partyid = ? AND charid = ? LIMIT 1", PChar->id, botId);
                return rset && rset->next();
            };

            if (botId == 0 || botId == PChar->id || botOf(botId) == nullptr || (PVictim == nullptr && !hasRow()))
            {
                return false;
            }

            strike->process(session, PChar);

            CCharEntity* PBot = charOf(botOf(botId));
            const bool   left = [&]() -> bool
            {
                if (PBot != nullptr && PBot->PParty != nullptr)
                {
                    return PBot->PParty != PChar->PParty;
                }

                return PBot != nullptr || !hasRow();
            }();

            if (left)
            {
                callLua("onPartyKick", PChar, sol::make_object(::lua, botId));
            }

            return true;
        }

        // (2026-11-21) a real player offers a bot a trade: the stock handler sends the request as usual and the bot
        // "accepts" it shortly after (OnZoneTick); when the player presses OK, the bot presses OK too
        if (packet.getType() == 0x032)
        {
            const auto* req = packet.as<GP_CLI_COMMAND_TRADE_REQ>();
            if (Bot* b = botOf(req->UniqueNo); b && b->online && !b->zoning)
            {
                g_gifts.push_back({ req->UniqueNo, PChar->id, timer::now() + std::chrono::milliseconds(1500), false });
            }
        }
        else if (packet.getType() == 0x033)
        {
            const auto* res = packet.as<GP_CLI_COMMAND_TRADE_RES>();
            if (static_cast<GP_CLI_COMMAND_TRADE_RES_KIND>(res->Kind) == GP_CLI_COMMAND_TRADE_RES_KIND::Make)
            {
                CCharEntity* PBot = PChar->tradePartner();
                if (PBot != nullptr && !PBot->TradePending.initiator && botOf(PBot->id) != nullptr)
                {
                    if (auto* transaction = PChar->activePlayerTradeTransaction())
                    {
                        releaseKeptGear(PChar, PBot, transaction); // (before the accepts: a changed slot clears them)
                        transaction->accept(PBot); // (the stock handler then accepts for the player and completes it)
                        g_gifts.push_back({ PBot->id, PChar->id, timer::now() + std::chrono::milliseconds(1000), true, inventoryCounts(PChar) });
                    }
                }
            }
        }

        // a real player's party invite to a bot: write it in the log (to see why an invite did not arrive)
        // a real player's /tell to a bot: the bot hears it (xi.bots.onTell); the tell itself goes on as normal
        if (packet.getType() == 0x0B6)
        {
            const auto* tell = packet.as<GP_CLI_COMMAND_CHAT_NAME>();
            std::string to(reinterpret_cast<const char*>(tell->sName), strnlen(reinterpret_cast<const char*>(tell->sName), sizeof(tell->sName)));
            const auto  length = std::min<std::size_t>((tell->header.size * 4u) > 0x15u ? (tell->header.size * 4u) - 0x15u : 0u, sizeof(tell->Mes));
            std::string text(reinterpret_cast<const char*>(tell->Mes), strnlen(reinterpret_cast<const char*>(tell->Mes), length));
            for (auto& [id, b] : g_bots)
            {
                if (b->online && !b->zoning && b->name.size() == to.size() &&
                    std::equal(to.begin(), to.end(), b->name.begin(), [](char x, char y) { return std::tolower(static_cast<unsigned char>(x)) == std::tolower(static_cast<unsigned char>(y)); }))
                {
                    if (CCharEntity* PBot = charOf(b.get()))
                    {
                        auto info    = ::lua.create_table();
                        info["from"] = std::string(PChar->getName());
                        info["text"] = polmail::plainChat(text);
                        callLua("onTell", PBot, info);
                    }

                    break;
                }
            }

            return false;
        }

        if (packet.getType() == 0x06E)
        {
            auto* inv = packet.as<GP_CLI_COMMAND_GROUP_SOLICIT_REQ>();
            if (!resolveSearchInvite(session, PChar, *inv))
            {
                return true;
            }

            ShowInfoFmt("[bots] player {} sent 0x06E for char {} (index {}, kind {})", PChar->getName(), inv->UniqueNo, inv->ActIndex, static_cast<int>(inv->Kind));
            const uint32 botId = inv->UniqueNo;
            if (Bot* target = botOf(botId))
            {
                CCharEntity* PBot       = charOf(target);
                const bool   botGrouped = PBot && PBot->PParty != nullptr;

                ShowInfoFmt("[bots] {} invites bot {} (index {}, kind {}); bot is {} in a party{}", PChar->getName(), inv->UniqueNo, inv->ActIndex,
                            static_cast<int>(inv->Kind), botGrouped ? "already" : "not",
                            PChar->PTrusts.empty() ? "" : "; inviter has squad mates out");

                // a bot that just left a synced party still carries Level Sync for 30 s: the standard handler
                // answers "cannot invite" for that, so it goes before the invite is processed
                if (PBot && !botGrouped && PBot->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::LevelSync))
                {
                    PBot->StatusEffectContainer->DelStatusEffectSilent(xi::StatusEffect::LevelSync);
                }

                // A bot in a bot-run party leaves it and takes the invite: the standard handler refuses
                // anyone who is already grouped, which is why /pcmd invite did nothing for those bots.
                // (alliances, 2026-12-13) not for an alliance invitation: that one is meant for the leader of a party, and the
                // standard handler delivers it (the bot answers in xi.bots.onInvite). (2026-12-15) With alliances switched off
                // every invite, as before them
                if (squad::alliance::BotLeavesForInvite(botGrouped, inv->Kind == PartyKind::Party, squad::alliance::SwitchedOn()))
                {
                    const bool     leaderIsBot = botOf(PBot->PParty->GetPartyID()) != nullptr;
                    const bool     canInvite   = !PChar->PParty ||
                                             (PChar->PParty->GetLeader() == PChar && !PChar->PParty->IsFull());

                    if (leaderIsBot && canInvite)
                    {
                        g_pendingPlayerInvites[botId] = PendingPlayerInvite{
                            .playerId = PChar->id,
                            .kind     = inv->Kind,
                            .at       = timer::now() + std::chrono::milliseconds(1200),
                        };
                        ShowInfoFmt("[bots] {} leaves its bot party to take {}'s invite", PBot->getName(), PChar->getName());
                        return true; // consumed here: the standard handler would answer "cannot invite"
                    }
                }
            }

            return false;
        }

        if (packet.getType() != 0x0B5)
        {
            return false;
        }

        const auto* chat = packet.as<GP_CLI_COMMAND_CHAT_STD>();
        const bool  party = chat->Kind == static_cast<uint8_t>(GP_CLI_COMMAND_CHAT_STD_KIND::Party) && PChar->PParty;
        const bool  ls    = chat->Kind == static_cast<uint8_t>(GP_CLI_COMMAND_CHAT_STD_KIND::Linkshell1) ||
                         chat->Kind == static_cast<uint8_t>(GP_CLI_COMMAND_CHAT_STD_KIND::Linkshell2);
        // your shouts and yells too: a bot may answer (bots_tele.lua: "need tele holla" - a bot WHM offers)
        const bool shout = chat->Kind == static_cast<uint8_t>(GP_CLI_COMMAND_CHAT_STD_KIND::Shout) ||
                           chat->Kind == static_cast<uint8_t>(GP_CLI_COMMAND_CHAT_STD_KIND::Yell);
        if (!party && !ls && !shout)
        {
            return false;
        }

        const auto length = std::min<std::size_t>((chat->header.size * 4u) > 6u ? (chat->header.size * 4u) - 6u : 0u, sizeof(chat->Str));
        std::string text(reinterpret_cast<const char*>(chat->Str), strnlen(reinterpret_cast<const char*>(chat->Str), length));
        if (ls)
        {
            // (2026-12-19, given pearls) which linkshell it was said on: xi.bots.lsChatOn(player, { text, ls = id, slot = 1 or 2 })
            const bool  first     = chat->Kind == static_cast<uint8_t>(GP_CLI_COMMAND_CHAT_STD_KIND::Linkshell1);
            CLinkshell* PLinkshell = first ? PChar->PLinkshell1 : PChar->PLinkshell2;
            auto        info       = ::lua.create_table();
            info["text"]           = polmail::plainChat(text);
            info["ls"]             = PLinkshell ? PLinkshell->getID() : 0u;
            info["slot"]           = first ? 1 : 2;
            callLua("lsChatOn", PChar, sol::make_object(::lua, info));
            return false; // the message still goes to linkshell chat as normal
        }

        callLua(shout ? "playerShout" : (party ? "partyOrder" : "lsChat"), PChar, sol::make_object(::lua, polmail::plainChat(text)));
        return false; // the message still goes to party / linkshell chat as normal
    }

    void OnPushPacket(CCharEntity* PChar, const std::unique_ptr<CBasicPacket>& packet) override
    {
        Bot* b = botOf(PChar->id);
        if (!b || charOf(b) != PChar)
        {
            return;
        }

        switch (packet->getType())
        {
            case 0x00B: // zone out (logout packet with "zone change"): log in again once it has left
                b->zoning    = true;
                b->zoneSince = timer::now();
                b->path.clear();
                b->followId = 0;
                b->followReserved = false;
                b->followSlot = -1;
                b->combatReserved = false;
                break;
            case 0x0DC: // party invite
                b->invitePending = true;
                b->inviteAt      = timer::now() + std::chrono::milliseconds(1500);
                b->inviterName.clear();
                if (CCharEntity* PInviter = zoneutils::GetChar(PChar->InvitePending.entity.UniqueNo))
                {
                    b->inviterName = PInviter->getName();
                }
                break;
            default:
                break;
        }
    }

    void OnZoneTick(CZone* PZone) override
    {
        // all bots, every 200 ms, after a zone has finished its own tick
        const auto now = timer::now();

        // This callback can run on any zone tick. Its global work has no single zone.
        map_progress::mark(map_progress::Step::BotGifts);
        // (2026-11-21) gift trades (see g_gifts)
        for (auto it = g_gifts.begin(); it != g_gifts.end();)
        {
            if (now < it->at)
            {
                ++it;
                continue;
            }

            CCharEntity* PBot  = charOf(botOf(it->bot));
            CCharEntity* PChar = zoneutils::GetChar(it->player);
            if (PBot != nullptr && PChar != nullptr)
            {
                if (!it->done)
                {
                    // still asked, nobody else's trade open: open the window on both sides, as the stock 0x033 Start does
                    if (PBot->TradePending.entity.UniqueNo == PChar->id && !PBot->TradePending.initiator &&
                        PBot->activePlayerTradeTransaction() == nullptr)
                    {
                        // let Lua make room first (xi.bots.onTradeRequest: an inventory routine may free slots)
                        auto info    = ::lua.create_table();
                        info["from"] = std::string(PChar->getName());
                        info["id"]   = PChar->id;
                        callLua("onTradeRequest", PBot, info);

                        if (charOf(botOf(it->bot)) != PBot || PBot->TradePending.entity.UniqueNo != PChar->id ||
                            PBot->activePlayerTradeTransaction() != nullptr)
                        {
                            // the bot went offline or zoning, or the request went away: nothing to open
                        }
                        else if (PlayerTradeTransaction::start(PBot, PChar) != nullptr)
                        {
                            PChar->pushPacket<GP_SERV_COMMAND_ITEM_TRADE_RES>(PBot, GP_ITEM_TRADE_RES_KIND::Start);
                            PBot->pushPacket<GP_SERV_COMMAND_ITEM_TRADE_RES>(PChar, GP_ITEM_TRADE_RES_KIND::Start);
                        }
                        else
                        {
                            PBot->TradePending.clean();
                            PChar->TradePending.clean();
                            PChar->pushPacket<GP_SERV_COMMAND_ITEM_TRADE_RES>(PBot, GP_ITEM_TRADE_RES_KIND::ErrYouTrade);
                        }
                    }
                }
                else if (PBot->activePlayerTradeTransaction() == nullptr)
                {
                    auto info    = ::lua.create_table();
                    info["from"] = std::string(PChar->getName());
                    // (2026-11-27) what the player gave: everything that left their inventory with this trade
                    auto       given = ::lua.create_table();
                    const auto after = inventoryCounts(PChar);
                    for (const auto& [itemId, qty] : it->before)
                    {
                        const auto left = after.contains(itemId) ? after.at(itemId) : 0u;
                        if (left < qty)
                        {
                            auto row   = ::lua.create_table();
                            row["id"]  = itemId;
                            row["qty"] = qty - left;
                            given.add(row);
                        }
                    }
                    info["items"] = given;
                    callLua("onGift", PBot, info);
                }
                // (still open: the player changed the items after OK; their next OK queues a new entry)
            }

            it = g_gifts.erase(it);
        }

        // the bots' own position tick, started once there is a scheduler to hang it on
        if (g_moveTimer == nullptr)
        {
            if (Scheduler* scheduler = findScheduler())
            {
                g_moveTimer = new Scheduler::Token(scheduler->intervalOnMainThread(
                    MoveInterval,
                    []()
                    {
                        map_progress::mark(map_progress::Step::BotWalking);
                        stepWalkingBots();
                        map_progress::mark(map_progress::Step::ScheduledDone);
                    }));
            }
        }

        if (now - g_lastGlobalTick < StepInterval)
        {
            return;
        }

        map_progress::mark(map_progress::Step::BotSessions);
        g_lastGlobalTick = now;

        if (findScheduler() != nullptr)
        {
            g_lastPlayerSeen = now;
        }

        // a real player gone for a minute (not just zoning): the bots log out too
        const bool nobody = now - g_lastPlayerSeen > std::chrono::seconds(60);
        for (auto& [id, b] : g_bots)
        {
            if (!b->online && !b->zoning)
            {
                continue;
            }

            if (nobody)
            {
                logout(b.get());
                continue;
            }

            map_progress::about(id);
            tickBot(b.get());
        }
        map_progress::about(0);

        // (2026-11-21, delukard) bot players in a party with a real player pass every drop at once, so your loot comes
        // to you without waiting out the lot timer. The launcher's "Bots pass all loot" (bots_config.lua pass_loot, on by
        // default; bots_life.lua sets BOTS_PASS_LOOT).
        map_progress::mark(map_progress::Step::BotLoot);
        if (!nobody && ::lua["BOTS_PASS_LOOT"].get_or(true))
        {
            for (auto& [id, b] : g_bots)
            {
                CCharEntity* PBot = b->online && !b->zoning ? charOf(b.get()) : nullptr;
                CTreasurePool* pool = PBot ? PBot->PTreasurePool : nullptr;
                if (pool == nullptr || pool->itemCount() == 0)
                {
                    continue;
                }

                bool withPlayer = false;
                for (CCharEntity* member : pool->getMembers())
                {
                    withPlayer = withPlayer || (member != nullptr && botOf(member->id) == nullptr);
                }

                if (!withPlayer)
                {
                    continue;
                }

                for (const auto& item : pool->getItems())
                {
                    if (item.ID != 0 && !pool->hasPassedItem(PBot, item.SlotID) && !pool->hasLottedItem(PBot, item.SlotID))
                    {
                        // XI: Forever Offline (2026-12-21, the owner: an Emperor Hairpin for a mate was lost) with squad
                        // bags, a squad mate's body lots on a Rare that no player of the pool can take (they hold one)
                        if (mateLotsRare(PBot, pool, item.ID, item.SlotID))
                        {
                            continue;
                        }
                        pool->passItem(PBot, item.SlotID);
                    }
                }
            }
        }

        // once a second: the Lua side (roster, log in / log out schedule), only while a real player is on
        if (!nobody && now - g_lastLuaTick >= std::chrono::seconds(1) && findScheduler() != nullptr)
        {
            g_lastLuaTick = now;
            map_progress::mark(map_progress::Step::BotLua);
            callLuaPlain("onTick");
        }

        // every 10 seconds: friend requests to bots
        if (!nobody && now - g_lastFriendSweep >= std::chrono::seconds(10))
        {
            g_lastFriendSweep = now;
            map_progress::mark(map_progress::Step::BotFriends);
            sweepFriendRequests();
        }
    }
};

REGISTER_CPP_MODULE(BotsModule);
