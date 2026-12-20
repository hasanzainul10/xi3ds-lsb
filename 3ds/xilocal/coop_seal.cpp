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

// SHA-256 and SHAKE-256 are written out here: the 3DS build's mbedTLS has
// no SHAKE, and this file stays free of the server so a PC can test it
// against the kit's Python.

#include "coop_seal.h"

#include <algorithm>
#include <cctype>
#include <cstring>

namespace coop
{

namespace
{

constexpr const char* PREFIX      = "XIFO1-";
constexpr const char* LINK_PREFIX = "XIFO2-";

auto ror(uint32_t x, int n) -> uint32_t
{
    return (x >> n) | (x << (32 - n));
}

constexpr std::array<uint32_t, 64> K = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
};

void shaBlock(uint32_t* h, const uint8_t* p)
{
    uint32_t w[64];
    for (int i = 0; i < 16; i++)
    {
        w[i] = (uint32_t)p[4 * i] << 24 | (uint32_t)p[4 * i + 1] << 16 | (uint32_t)p[4 * i + 2] << 8 | p[4 * i + 3];
    }
    for (int i = 16; i < 64; i++)
    {
        const uint32_t s0 = ror(w[i - 15], 7) ^ ror(w[i - 15], 18) ^ (w[i - 15] >> 3);
        const uint32_t s1 = ror(w[i - 2], 17) ^ ror(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i]              = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], k = h[7];
    for (int i = 0; i < 64; i++)
    {
        const uint32_t t1 = k + (ror(e, 6) ^ ror(e, 11) ^ ror(e, 25)) + ((e & f) ^ (~e & g)) + K[i] + w[i];
        const uint32_t t2 = (ror(a, 2) ^ ror(a, 13) ^ ror(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
        k                 = g;
        g                 = f;
        f                 = e;
        e                 = d + t1;
        d                 = c;
        c                 = b;
        b                 = a;
        a                 = t1 + t2;
    }
    h[0] += a;
    h[1] += b;
    h[2] += c;
    h[3] += d;
    h[4] += e;
    h[5] += f;
    h[6] += g;
    h[7] += k;
}

constexpr std::array<uint64_t, 24> RC = {
    0x0000000000000001ULL, 0x0000000000008082ULL, 0x800000000000808aULL, 0x8000000080008000ULL, 0x000000000000808bULL, 0x0000000080000001ULL, 0x8000000080008081ULL, 0x8000000000008009ULL, 0x000000000000008aULL, 0x0000000000000088ULL, 0x0000000080008009ULL, 0x000000008000000aULL, 0x000000008000808bULL, 0x800000000000008bULL, 0x8000000000008089ULL, 0x8000000000008003ULL, 0x8000000000008002ULL, 0x8000000000000080ULL, 0x000000000000800aULL, 0x800000008000000aULL, 0x8000000080008081ULL, 0x8000000000008080ULL, 0x0000000080000001ULL, 0x8000000080008008ULL
};
constexpr std::array<int, 24> ROT = { 1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, 27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44 };
constexpr std::array<int, 24> PI  = { 10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, 15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1 };

auto rol64(uint64_t x, int n) -> uint64_t
{
    return (x << n) | (x >> (64 - n));
}

void keccak(uint64_t* s)
{
    for (int round = 0; round < 24; round++)
    {
        uint64_t c[5];
        for (int x = 0; x < 5; x++)
        {
            c[x] = s[x] ^ s[x + 5] ^ s[x + 10] ^ s[x + 15] ^ s[x + 20];
        }
        for (int x = 0; x < 5; x++)
        {
            const uint64_t d = c[(x + 4) % 5] ^ rol64(c[(x + 1) % 5], 1);
            for (int y = 0; y < 25; y += 5)
            {
                s[y + x] ^= d;
            }
        }
        uint64_t t = s[1];
        for (int i = 0; i < 24; i++)
        {
            const uint64_t next = s[PI[i]];
            s[PI[i]]            = rol64(t, ROT[i]);
            t                   = next;
        }
        for (int y = 0; y < 25; y += 5)
        {
            uint64_t row[5];
            std::memcpy(row, s + y, sizeof(row));
            for (int x = 0; x < 5; x++)
            {
                s[y + x] = row[x] ^ (~row[(x + 1) % 5] & row[(x + 2) % 5]);
            }
        }
        s[0] ^= RC[round];
    }
}

// Lanes are little-endian, whatever the machine.
void xorByte(uint64_t* s, size_t at, uint8_t b)
{
    s[at / 8] ^= (uint64_t)b << (8 * (at % 8));
}

auto lanesByte(const uint64_t* s, size_t at) -> uint8_t
{
    return (uint8_t)(s[at / 8] >> (8 * (at % 8)));
}

auto unbase64url(const std::string& text) -> std::string
{
    std::string out;
    uint32_t    acc  = 0;
    int         bits = 0;
    for (const char ch : text)
    {
        int v;
        if (ch >= 'A' && ch <= 'Z')
            v = ch - 'A';
        else if (ch >= 'a' && ch <= 'z')
            v = ch - 'a' + 26;
        else if (ch >= '0' && ch <= '9')
            v = ch - '0' + 52;
        else if (ch == '-')
            v = 62;
        else if (ch == '_')
            v = 63;
        else if (ch == '=')
            break;
        else
            throw Error("bad base64");
        acc = (acc << 6) | (uint32_t)v;
        bits += 6;
        if (bits >= 8)
        {
            bits -= 8;
            out.push_back((char)((acc >> bits) & 0xff));
        }
    }
    return out;
}

auto validAddress(const std::string& a) -> bool
{
    if (a.empty() || a.size() > 253 || !std::isalnum((unsigned char)a[0]))
    {
        return false;
    }
    for (const char ch : a)
    {
        if (!std::isalnum((unsigned char)ch) && ch != '.' && ch != '-')
        {
            return false;
        }
    }
    return true;
}

auto validSecret(const std::string& s) -> bool
{
    if (s.size() != 32)
    {
        return false;
    }
    for (const char ch : s)
    {
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f')))
        {
            return false;
        }
    }
    return true;
}

void put(Bytes& out, const uint8_t* p, size_t n)
{
    out.insert(out.end(), p, p + n);
}

} // namespace

auto sha256(const uint8_t* data, size_t len) -> std::array<uint8_t, 32>
{
    uint32_t h[8] = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 };
    size_t   at   = 0;
    for (; at + 64 <= len; at += 64)
    {
        shaBlock(h, data + at);
    }
    uint8_t      tail[128] = {};
    const size_t left      = len - at;
    std::memcpy(tail, data + at, left);
    tail[left]          = 0x80;
    const size_t   end  = left < 56 ? 64 : 128;
    const uint64_t bits = (uint64_t)len * 8;
    for (int i = 0; i < 8; i++)
    {
        tail[end - 1 - i] = (uint8_t)(bits >> (8 * i));
    }
    shaBlock(h, tail);
    if (end == 128)
    {
        shaBlock(h, tail + 64);
    }
    std::array<uint8_t, 32> out{};
    for (int i = 0; i < 8; i++)
    {
        out[4 * i]     = (uint8_t)(h[i] >> 24);
        out[4 * i + 1] = (uint8_t)(h[i] >> 16);
        out[4 * i + 2] = (uint8_t)(h[i] >> 8);
        out[4 * i + 3] = (uint8_t)h[i];
    }
    return out;
}

auto hmacSha256(const Bytes& key, const Bytes& data) -> std::array<uint8_t, 32>
{
    uint8_t k[64] = {};
    if (key.size() > 64)
    {
        const auto d = sha256(key.data(), key.size());
        std::memcpy(k, d.data(), d.size());
    }
    else if (!key.empty())
    {
        std::memcpy(k, key.data(), key.size());
    }
    Bytes inner(64), outer(64);
    for (int i = 0; i < 64; i++)
    {
        inner[i] = k[i] ^ 0x36;
        outer[i] = k[i] ^ 0x5c;
    }
    inner.insert(inner.end(), data.begin(), data.end());
    const auto in = sha256(inner.data(), inner.size());
    outer.insert(outer.end(), in.begin(), in.end());
    return sha256(outer.data(), outer.size());
}

auto shake256(const Bytes& input, size_t outLen) -> Bytes
{
    constexpr size_t RATE  = 136;
    uint64_t         s[25] = {};
    size_t           at    = 0;
    for (const uint8_t b : input)
    {
        xorByte(s, at++, b);
        if (at == RATE)
        {
            keccak(s);
            at = 0;
        }
    }
    xorByte(s, at, 0x1f);
    xorByte(s, RATE - 1, 0x80);
    keccak(s);
    Bytes out;
    out.reserve(outLen);
    at = 0;
    while (out.size() < outLen)
    {
        if (at == RATE)
        {
            keccak(s);
            at = 0;
        }
        out.push_back(lanesByte(s, at++));
    }
    return out;
}

namespace
{

void keys(const Bytes& key, Bytes& enc, Bytes& mac)
{
    const auto e = hmacSha256(key, Bytes{ 'x', 'i', 'f', 'o', '-', 'e', 'n', 'c' });
    const auto m = hmacSha256(key, Bytes{ 'x', 'i', 'f', 'o', '-', 'm', 'a', 'c' });
    enc.assign(e.begin(), e.end());
    mac.assign(m.begin(), m.end());
}

void scramble(Bytes& data, const Bytes& enc, const uint8_t* nonce)
{
    Bytes seed = enc;
    put(seed, nonce, 16);
    const auto stream = shake256(seed, data.size());
    for (size_t i = 0; i < data.size(); i++)
    {
        data[i] ^= stream[i];
    }
}

} // namespace

auto seal(const Bytes& key, const nlohmann::json& obj, const Bytes& blob, const Bytes& nonce) -> Bytes
{
    if (nonce.size() != 16)
    {
        throw Error("A nonce is 16 bytes.");
    }
    const std::string head = obj.dump(-1, ' ', true);
    Bytes             plain;
    const uint32_t    n = (uint32_t)head.size();
    plain.push_back((uint8_t)(n >> 24));
    plain.push_back((uint8_t)(n >> 16));
    plain.push_back((uint8_t)(n >> 8));
    plain.push_back((uint8_t)n);
    plain.insert(plain.end(), head.begin(), head.end());
    plain.insert(plain.end(), blob.begin(), blob.end());

    Bytes enc, mac;
    keys(key, enc, mac);
    scramble(plain, enc, nonce.data());
    Bytes signedPart = nonce;
    signedPart.insert(signedPart.end(), plain.begin(), plain.end());
    const auto tag = hmacSha256(mac, signedPart);

    Bytes out = { 'X', 'C', '1' };
    out.insert(out.end(), nonce.begin(), nonce.end());
    out.insert(out.end(), tag.begin(), tag.end());
    out.insert(out.end(), plain.begin(), plain.end());
    return out;
}

auto seal(const Bytes& key, const nlohmann::json& obj, const Bytes& blob) -> Bytes
{
    Bytes nonce(16);
    xi_local_random(nonce.data(), nonce.size());
    return seal(key, obj, blob, nonce);
}

auto unseal(const Bytes& key, const Bytes& data, Bytes* blob) -> nlohmann::json
{
    if (data.size() < 55 || data[0] != 'X' || data[1] != 'C' || data[2] != '1')
    {
        throw Error("That was not a co-op message.");
    }
    Bytes enc, mac;
    keys(key, enc, mac);
    Bytes signedPart(data.begin() + 3, data.begin() + 19);
    signedPart.insert(signedPart.end(), data.begin() + 51, data.end());
    const auto tag  = hmacSha256(mac, signedPart);
    uint8_t    diff = 0;
    for (size_t i = 0; i < tag.size(); i++)
    {
        diff |= tag[i] ^ data[19 + i];
    }
    if (diff)
    {
        throw Error("That message was not made with the right invite code.");
    }
    Bytes plain(data.begin() + 51, data.end());
    scramble(plain, enc, data.data() + 3);
    const size_t size = (size_t)plain[0] << 24 | (size_t)plain[1] << 16 | (size_t)plain[2] << 8 | plain[3];
    if (size > plain.size() - 4)
    {
        throw Error("That message is damaged.");
    }
    const auto obj = nlohmann::json::parse(plain.begin() + 4, plain.begin() + 4 + size, nullptr, false);
    if (!obj.is_object())
    {
        throw Error("That message is damaged.");
    }
    if (blob)
    {
        blob->assign(plain.begin() + 4 + size, plain.end());
    }
    return obj;
}

namespace
{

// launcher_coop.read_link
auto readLink(const std::string& code) -> Invite
{
    const char* damaged = "That world link is damaged. Copy it again.";
    Invite      invite;
    invite.open = true;
    try
    {
        const auto data = nlohmann::json::parse(unbase64url(code.substr(6)));
        invite.address  = data.at("a").get<std::string>();
        invite.port     = data.at("p").get<int>();
        invite.pin      = data.at("f").get<std::string>();
        if (data.contains("w") && data["w"].is_string())
        {
            invite.world = data["w"].get<std::string>().substr(0, 32);
        }
    }
    catch (const std::exception&)
    {
        throw Error(damaged);
    }
    const auto keyChars = invite.pin.size() > 7 ? invite.pin.substr(7) : std::string();
    const bool pinOk    = invite.pin.rfind("SHA256:", 0) == 0 && keyChars.size() >= 20 && keyChars.size() <= 64 &&
                          std::all_of(keyChars.begin(), keyChars.end(), [](char ch)
                                      {
                                       return std::isalnum((unsigned char)ch) || ch == '+' || ch == '/';
                                      });
    if (!validAddress(invite.address) || invite.port < 1 || invite.port > 65535 || !pinOk)
    {
        throw Error(damaged);
    }
    return invite;
}

} // namespace

auto readInvite(const std::string& text) -> Invite
{
    std::string code;
    for (const char ch : text)
    {
        if (!std::isspace((unsigned char)ch))
        {
            code.push_back(ch);
        }
    }
    if (code.rfind(LINK_PREFIX, 0) == 0)
    {
        return readLink(code);
    }
    if (code.rfind(PREFIX, 0) != 0)
    {
        throw Error("That is not an invite code. It starts with XIFO1- and your friend's launcher makes it.");
    }
    const char* damaged = "That invite code is damaged. Ask your friend to copy it again.";
    Invite      invite;
    try
    {
        const auto data = nlohmann::json::parse(unbase64url(code.substr(6)));
        invite.address  = data.at("a").get<std::string>();
        invite.port     = data.at("p").get<int>();
        invite.secret   = data.at("s").get<std::string>();
        if (data.contains("w") && data["w"].is_string())
        {
            invite.world = data["w"].get<std::string>().substr(0, 32);
        }
    }
    catch (const std::exception&)
    {
        throw Error(damaged);
    }
    if (!validAddress(invite.address) || invite.port < 1 || invite.port > 65535 || !validSecret(invite.secret))
    {
        throw Error(damaged);
    }
    return invite;
}

auto inviteKey(const Invite& invite) -> Bytes
{
    if (invite.open)
    {
        static const std::string word = "xifo-open-world";
        const auto               d    = sha256((const uint8_t*)word.data(), word.size());
        return Bytes(d.begin(), d.end());
    }
    Bytes key;
    for (size_t i = 0; i + 1 < invite.secret.size(); i += 2)
    {
        key.push_back((uint8_t)std::stoi(invite.secret.substr(i, 2), nullptr, 16));
    }
    return key;
}

auto hex(const uint8_t* data, size_t len) -> std::string
{
    static const char* digits = "0123456789abcdef";
    std::string        out;
    for (size_t i = 0; i < len; i++)
    {
        out.push_back(digits[data[i] >> 4]);
        out.push_back(digits[data[i] & 15]);
    }
    return out;
}

} // namespace coop
