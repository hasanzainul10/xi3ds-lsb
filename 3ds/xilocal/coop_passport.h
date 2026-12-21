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

// A character's side of a visit to a friend's world, as the kit's
// launcher_passport.py does it on a PC: the passport that carries the
// character there, and the lock that keeps it out of play at home while it
// is away. The card is never a host, so the host's half is not here.
//
// Everything here uses the database, so it runs on the map's main thread.

#pragma once

#include "coop_seal.h"

#include <nlohmann/json.hpp>

#include <string>
#include <vector>

namespace coop
{

struct World
{
    std::string id;
    std::string name;
};

struct Away
{
    unsigned       charid = 0;
    std::string    name;
    nlohmann::json host;
};

// pp.schema_signature: two worlds trade characters only when theirs match.
auto schemaSignature() -> std::string;

// This world's id, made the first time and kept in coop_meta.
auto worldIdentity() -> World;

// Packs the character and locks it at home; nothing changes if it throws.
// Returns the passport as a zip. Throws Error with code "check".
auto depart(unsigned charid, const nlohmann::json& host, const nlohmann::json& versions) -> Bytes;

void updateAway(unsigned charid, const nlohmann::json& host);

// Unlocks the character as it was before it left. Returns its name.
auto takeBack(unsigned charid) -> std::string;

// pp.come_home for a visit to an open world: the passport the host sent
// back replaces the character's rows here and unlocks it, in one
// transaction. Returns name, already, changes, notes, summary and stamps.
// Throws Error with code "bad" when the character cannot be taken in, and
// nothing changes then.
auto comeHome(const Bytes& zip) -> nlohmann::json;

// The account's characters that are away.
auto awayList(unsigned accid) -> std::vector<Away>;

// The ids the host should not give a visitor, so a character keeps its id
// when it comes back.
auto ownCharacterIds() -> nlohmann::json;

auto randomHex(size_t bytes) -> std::string;
auto fromHex(const std::string& text) -> Bytes;
auto guestKey(const std::string& secret, const std::string& guestId) -> std::string;
auto guestPassword(const std::string& gkey) -> std::string;

// launcher_coop.identity: this card's own secret (64 hex digits), made the
// first time it is needed and kept in coop/identity. It is never sent.
// Each open world is shown an id and key worked out from it (worldKeys).
// Losing the file means starting as a new visitor everywhere.
auto identity() -> std::string;

struct VisitorKeys
{
    std::string vid;  // 32 hex digits
    std::string vkey; // 64 hex digits
};

// launcher_coop.world_keys, for the world whose server has the key pin.
auto worldKeys(const std::string& secret, const std::string& pin) -> VisitorKeys;

} // namespace coop
