/*
===========================================================================

  Copyright (c) 2026 Project Crystal Dev Team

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

#include "cutscene.h"

#include "id_maps.h"
#include "profile.h"

#include "common/logging.h"

#include "entities/char_entity.h"
#include "map_session.h"
#include "packets/basic.h"
#include "packets/char_status.h"

#include <algorithm>
#include <optional>
#include <vector>

namespace compatibility::cutscene
{

namespace
{

// An event packet queued for the client: the zone whose event file holds the event, and its number.
struct EventStart
{
    uint16 zone   = 0;
    uint16 event  = 0;
    bool   zoneIn = false;
};

// The zone's idle event. The zone's own block carries it in some zones, and then the client also waits for its
// actors at a zone-in event.
constexpr uint16 kIdleEvent = 0xFFFE;

// The event a packet starts, if it is an event packet. A 0x00A always counts, zone 0 meaning no zone-in event.
auto eventStart(CBasicPacket& packet) -> std::optional<EventStart>
{
    switch (packet.getType())
    {
        case 0x00A:
            return EventStart{ packet.ref<uint16>(0x62), packet.ref<uint16>(0x64), true };
        case 0x032:
        case 0x033:
            return EventStart{ packet.ref<uint16>(0x0A), packet.ref<uint16>(0x0C), false };
        case 0x034:
            return EventStart{ packet.ref<uint16>(0x2A), packet.ref<uint16>(0x2C), false };
        default:
            return std::nullopt;
    }
}

// The entity types the request handler answers for (packets/c2s/0x016_charreq.cpp).
auto actorEntity(CCharEntity* PChar, const uint16 actIndex) -> CBaseEntity*
{
    return PChar->GetEntity(actIndex, TYPE_NPC | TYPE_SHIP);
}

// One event's actors the server can send, as today's indexes. listed is the size of the event's list.
auto eventActors(const Profile& profile, CCharEntity* PChar, const EventStart& start, size_t& listed) -> std::vector<uint16>
{
    std::vector<uint16> actors;
    listed = 0;

    // Only the zone's own events (they name its NPCs), not in a Mog House (the request reply has a special case
    // there), and only events the client has (the translator drops the others).
    if (start.zone == 0 || start.zone != static_cast<uint16>(PChar->getZone()) || PChar->inMogHouse() ||
        !profile.maps().hasEvent(start.zone, start.event))
    {
        return actors;
    }

    const auto list = profile.maps().cutscene(start.zone, start.event);
    listed          = list.size();
    for (const auto old : list)
    {
        // An actor with no index today is left to the client to request, as with no list.
        const auto now = profile.maps().actIndexFromOld(start.zone, old);
        if (now && actorEntity(PChar, *now) != nullptr)
        {
            actors.push_back(*now);
        }
    }
    return actors;
}

// Queues each actor's spawn packet, the reply its request would get.
void queueEntitiesForCutscene(CCharEntity* PChar, const std::vector<uint16>& actors, const uint16 zone, const uint16 event, const size_t listed)
{
    size_t sent = 0;
    for (const auto actIndex : actors)
    {
        if (auto* PEntity = actorEntity(PChar, actIndex))
        {
            PChar->updateEntityPacket(PEntity, ENTITY_SPAWN, UPDATE_ALL_MOB);
            ++sent;
        }
    }

    ShowDebugFmt("compatibility: sent {} of {} actors ahead for event {} in zone {} to {}", sent, listed, event, zone, PChar->getName());
}

} // namespace

void beforeDispatch(MapSession* PSession, CCharEntity* PChar, CBasicPacket& packet)
{
    if (PSession->client.profile == nullptr || PChar->loc.zone == nullptr)
    {
        return;
    }

    // What an event still waits for, after the actors sent ahead (the index is today's: translateC2S ran).
    if (packet.getType() == 0x016 && PChar->isInEvent())
    {
        ShowDebugFmt("compatibility: {} requested actor {:#05x} during event {}", PChar->getName(), packet.ref<uint16>(0x04), PChar->currentEvent->eventId);
        return;
    }

    if (packet.getType() != 0x00C)
    {
        return;
    }

    auto& preload = PChar->cutscenePreload;
    if (!preload.pending)
    {
        return;
    }
    preload.pending = false;

    queueEntitiesForCutscene(PChar, preload.actors, preload.zone, preload.event, preload.listed);

    // A zone-level event also waits for the player's own character: the client requests it first, and the reply
    // would wait behind everything the 0x00C queues (a datagram or so every 4 s). This is that reply (the request
    // handler's self case), after the actors so the flagged ones stay in the first datagram.
    PChar->updateEntityPacket(PChar, ENTITY_SPAWN, UPDATE_ALL_CHAR);
    PChar->pushPacket<CCharStatusPacket>(PChar);

    // Then the idle event's actors, which the client asks for next. Last, since the hold doesn't count them.
    if (preload.idleListed > 0)
    {
        queueEntitiesForCutscene(PChar, preload.idle, preload.zone, kIdleEvent, preload.idleListed);
    }
}

void afterDispatch(MapSession* PSession, CCharEntity* PChar, const size_t queued)
{
    const auto* profile = PSession->client.profile;
    if (profile == nullptr || PChar->loc.zone == nullptr)
    {
        return;
    }

    // Read the starts first: queueing entities appends to the list.
    std::vector<EventStart> starts;
    const auto&             list = PChar->getPacketList();
    for (size_t i = std::min(queued, list.size()); i < list.size(); ++i)
    {
        if (const auto start = eventStart(*list[i]))
        {
            starts.push_back(*start);
        }
    }

    for (const auto& start : starts)
    {
        size_t listed = 0;
        auto   actors = eventActors(*profile, PChar, start, listed);

        if (!start.zoneIn)
        {
            if (listed > 0)
            {
                queueEntitiesForCutscene(PChar, actors, start.zone, start.event, listed);
            }
            continue;
        }

        // A new 0x00A (a repeated one too) replaces what an earlier one worked out.
        auto& preload = PChar->cutscenePreload;
        preload.clean();
        if (actors.empty())
        {
            continue;
        }

        preload.zone    = start.zone;
        preload.event   = start.event;
        preload.listed  = listed;
        preload.actors  = std::move(actors);
        preload.pending = true;
        for (const auto actIndex : eventActors(*profile, PChar, EventStart{ start.zone, kIdleEvent, true }, preload.idleListed))
        {
            if (std::ranges::find(preload.actors, actIndex) == preload.actors.end())
            {
                preload.idle.push_back(actIndex);
            }
        }
    }
}

// The player misses a cutscene and whatever its finish handler would give, so this is a warning.
void skipMissingEvent(MapSession* PSession, const char* what, const uint16 zone, const uint16 event)
{
    auto* PChar = PSession->PChar.get();
    ShowWarningFmt("legacy: {} {} in zone {} is not in the legacy data; skipped for {}", what, event, zone, PChar ? PChar->getName() : "?");
    if (PChar && PChar->currentEvent && PChar->currentEvent->eventId == event)
    {
        PChar->endCurrentEvent();
    }
}

auto zoneInActorCount(const CCharEntity* PChar) -> uint16
{
    return static_cast<uint16>(PChar->cutscenePreload.actors.size());
}

auto isZoneInActor(CCharEntity* PChar, const uint16 actIndex) -> bool
{
    auto& preload = PChar->cutscenePreload;
    if (preload.actors.empty())
    {
        return false;
    }

    // The flag only counts toward the zone-in hold, so it stops with the zone-in event.
    if (!preload.pending && !PChar->isInEvent())
    {
        preload.clean();
        return false;
    }
    return std::ranges::find(preload.actors, actIndex) != preload.actors.end();
}

} // namespace compatibility::cutscene
