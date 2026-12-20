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

// Requests to a friend's Forever Offline launcher, as launcher_coop.call
// sends them: a sealed message POSTed to http://address:port/xifo. They go
// out on the 3DS's own network, past memnet.c. They block, so the map's
// main thread never makes them.

#pragma once

#include "coop_seal.h"

namespace coop
{

// The reply, unsealed. Throws Error: code "unreachable" when nothing
// answered, "key" when the host refused the key, else the host's own code.
auto call(const Invite& where, const std::string& keyHeader, const Bytes& key, const nlohmann::json& obj, const Bytes& blob = {}, int timeoutMs = 25000, Bytes* replyBlob = nullptr) -> nlohmann::json;

// launcher_coop.hello for an invite code.
auto hello(const Invite& invite, int timeoutMs = 12000) -> nlohmann::json;

} // namespace coop
