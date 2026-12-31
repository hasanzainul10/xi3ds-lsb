/*
===========================================================================

  Copyright (c) 2026 Project Crystal Dev Team
  Copyright (c) 2026 XI: Forever Offline (accounts kept; see below)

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
#include "data/enums/zone.h"

#include <functional>

#include <httplib.h>

// The API the PlayOnline lobby (the PS2 door) uses to reach this world: its characters, and entering the world.
// The lobby never touches this world's database; everything it needs from it goes through here.
//
// Every route is under /api/lobby and needs `Authorization: Bearer <network.LOBBY_API_KEY>`. With no key set the
// routes answer 404, so a world that does not serve a lobby exposes nothing. Bodies and answers are JSON.
//
//   POST /api/lobby/characters/list        {"characters":[{"contentId":1,"charId":1}, ...]}
//        200 {"characters":[{"found":true,"contentId":1,"charId":1,"name":"...", ...}, {"found":false}, ...]}
//        One answer per request, in order; not found also covers a character on another content id. charId 0
//        finds whichever character the content id holds.
//   POST /api/lobby/characters/check-name  {"name":"Foo"}                          200 {"error":0}
//   POST /api/lobby/characters/create      {"contentId","polId","name","race","face","size","job","nation","startZone"}
//        200 {"charId":3}. Sent again with the same content id, POL ID and name, it answers the same charid.
//   POST /api/lobby/characters/rename      {"contentId","charId","name"}           200 {}
//   POST /api/lobby/characters/delete      {"contentId","charId"}                  200 {}
//   POST /api/lobby/characters/online      {"charIds":[1,2]}                       200 {"online":false}
//   POST /api/lobby/sessions/enter         {"contentId","charId","key":"<40 hex>","serverAddr","serverPort",
//                                           "clientAddr","clientVersion","clientExpansions","account":{"polId"}}
//        200 {"serverAddr","serverPort"}: the map server of the character's zone, which is where the session is
//        for. 409 while the character, or another character of the same PlayOnline account, is in this world.
//
// A refusal is 4xx with {"error":<lobby error code>,"message":"..."}; 401 for a wrong key, 5xx when the database
// fails or the world is too busy to answer.
//
// How this differs from Project Crystal's world, which the API comes from. There, PlayOnline is the only account
// authority: chars.accid holds the content id and chars.pol_id the PlayOnline account. Here xi_connect and the
// accounts table stay as they are, so:
//
//   - A PlayOnline account gets an account of this world the first time it makes a character (accounts_pol maps
//     the numeric POL ID to accounts.id). Its login is "ps2-" and the PlayOnline ID, and its password matches
//     nothing, so nobody signs in to it through xi_connect. From then on it is an ordinary account: bans
//     (accounts.status), the delivery box's same-account rule and everything else keyed on accid work unchanged.
//   - chars_pol remembers which content id each of those characters was made on. A content id holds one character.
//   - Names, new characters, the player cap, maintenance mode and the login limit follow xi_connect's own code
//     (login_helpers), so a character made on a PS2 is the same as one made on a PC.
//   - Entering the world tells the zone's map server over IPC, as xi_connect does, so the map server takes the
//     client's first packet the usual way.
//
// The handlers run on the world's main thread (database, Lua settings and IPC live there); the HTTP worker that
// took the request waits for the answer.
namespace lobby_api
{

struct Hooks
{
    // Queues work on the world's main thread
    std::function<void(std::function<void()>)> postToMainThread;

    // Tells the map server of a zone that a character is about to arrive. Called on the main thread.
    std::function<void(uint32 charId, xi::ZoneId zoneId)> announceArrival;
};

void registerRoutes(httplib::Server& server, Hooks hooks);

} // namespace lobby_api
