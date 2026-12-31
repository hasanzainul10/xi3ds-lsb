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

#pragma once

#include "common/cbasetypes.h"

#include <cstddef>

class CBasicPacket;
class CCharEntity;
struct MapSession;

// Cutscenes for older clients. They request each missing cutscene actor (0x016) one at a time, every few seconds,
// so the server sends the actors cutscene_map.bin lists for an event as soon as it starts. At zone-in they are
// flagged and counted in SendCount, so the client starts the event once they arrive.
namespace compatibility::cutscene
{

// Before a translated client packet is dispatched: a 0x00C sends the pending zone-in actors.
void beforeDispatch(MapSession* PSession, CCharEntity* PChar, CBasicPacket& packet);

// After it is dispatched: handles the events queued since (queued is PChar's packet count before).
void afterDispatch(MapSession* PSession, CCharEntity* PChar, size_t queued);

// The zone-in actor count, for the 0x00A's SendCount (0: none).
auto zoneInActorCount(const CCharEntity* PChar) -> uint16;

// Whether an NPC (today's index) is a zone-in actor of the event in progress.
auto isZoneInActor(CCharEntity* PChar, uint16 actIndex) -> bool;

// Logs an event the client's files lack and ends it on the server without its finish handler.
void skipMissingEvent(MapSession* PSession, const char* what, uint16 zone, uint16 event);

} // namespace compatibility::cutscene
