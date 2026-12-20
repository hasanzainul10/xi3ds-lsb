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

// The sealed messages of Forever Offline's co-op, as the kit's
// launcher_coop.py makes them: a friend's world only answers messages made
// with the secret in its invite code. No network here, so a PC can test it.

#pragma once

#include <nlohmann/json.hpp>

#include <array>
#include <cstdint>
#include <stdexcept>
#include <string>
#include <vector>

// Random bytes from the system (xilocal_thread.c).
extern "C" void xi_local_random(void* buf, size_t n);

namespace coop
{

using Bytes = std::vector<uint8_t>;

// code: the launcher's short word for why a host said no ("key",
// "version", "closed", ...), or "unreachable".
struct Error : std::runtime_error
{
    explicit Error(const std::string& what, std::string why = "")
    : std::runtime_error(what)
    , code(std::move(why))
    {
    }

    std::string code;
};

struct Invite
{
    std::string address;
    int         port = 0;
    std::string secret; // 32 hex digits
    std::string world;
    // An open world's link (XIFO2-) has no secret. Its server is reached
    // over TLS and must show the key named by pin ("SHA256:<base64>").
    bool        open = false;
    std::string pin;
};

auto sha256(const uint8_t* data, size_t len) -> std::array<uint8_t, 32>;
auto hmacSha256(const Bytes& key, const Bytes& data) -> std::array<uint8_t, 32>;
auto shake256(const Bytes& input, size_t outLen) -> Bytes;

// The nonce is 16 bytes. Tests give their own; a real message takes a random
// one.
auto seal(const Bytes& key, const nlohmann::json& obj, const Bytes& blob, const Bytes& nonce) -> Bytes;
auto seal(const Bytes& key, const nlohmann::json& obj, const Bytes& blob = {}) -> Bytes;
// Throws Error when the message is not one, or not made with this key.
auto unseal(const Bytes& key, const Bytes& data, Bytes* blob = nullptr) -> nlohmann::json;

// An XIFO1- invite code or an XIFO2- world link. Throws Error with the
// launcher's words.
auto readInvite(const std::string& text) -> Invite;
// The key an invite's requests are sealed with: its secret, or for an open
// world the key anyone may use for hello and register.
auto inviteKey(const Invite& invite) -> Bytes;

auto hex(const uint8_t* data, size_t len) -> std::string;

} // namespace coop
