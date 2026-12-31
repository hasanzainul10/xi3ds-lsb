/*
===========================================================================

  Copyright (c) 2025 LandSandBoat Dev Teams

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

#include "xirand.h"

#include <array>
#include <fstream>

// https://stackoverflow.com/a/45069417
#ifdef _WIN32

#include <windows.h>

#include <wincrypt.h>

#include <string>

// RtlGenRandom, the system's own generator (advapi32 exports it under this name). It needs no provider and no key
// container. Declared here, as libsodium does, so <ntsecapi.h> is not pulled in.
extern "C" BOOLEAN NTAPI SystemFunction036(PVOID RandomBuffer, ULONG RandomBufferLength);

namespace
{

// (2026-12-25, Shaarp: xi_connect, xi_world and xi_search each stopped with exit code 0xE06D7363 right after
// "Build type: Release", on every start) The first random number a thread asks for seeds its generator from
// sysrandom(), and every server asks for one while it is still being constructed, before anything can catch it.
// The old code opened the Windows user's default key container (no CRYPT_VERIFYCONTEXT) and, failing that, tried to
// create one. Random bytes need no key container, and on a PC where that container can be neither opened nor made
// both calls fail, so the server threw before it had logged a cause. Ask without a container first; the two old
// ways stay as fallbacks, and the system generator is asked when the provider gives nothing at all.
auto acquire_context(HCRYPTPROV* ctx) -> bool
{
    if (CryptAcquireContext(ctx, nullptr, nullptr, PROV_RSA_FULL, CRYPT_VERIFYCONTEXT | CRYPT_SILENT))
    {
        return true;
    }

    if (CryptAcquireContext(ctx, nullptr, nullptr, PROV_RSA_FULL, 0))
    {
        return true;
    }

    return CryptAcquireContext(ctx, nullptr, nullptr, PROV_RSA_FULL, CRYPT_NEWKEYSET) != FALSE;
}

auto providerRandom(BYTE* buffer, const DWORD length) -> bool
{
    HCRYPTPROV ctx = 0;
    if (!acquire_context(&ctx))
    {
        return false;
    }

    const bool filled = CryptGenRandom(ctx, length, buffer) != FALSE;
    CryptReleaseContext(ctx, 0); // a failed release takes nothing back: the bytes are already in the buffer

    return filled;
}

} // namespace

auto sysrandom(void* dst, size_t dstlen) -> size_t
{
    BYTE*       buffer = reinterpret_cast<BYTE*>(dst);
    const DWORD length = static_cast<DWORD>(dstlen);

    if (providerRandom(buffer, length) || SystemFunction036(buffer, length) != FALSE)
    {
        return dstlen;
    }

    throw std::runtime_error("Unable to get random bytes from Windows (error " + std::to_string(GetLastError()) + ").");
}
#elif defined(__linux__) || defined(linux) || defined(__linux)

#include <linux/random.h>
#include <sys/syscall.h>
#include <unistd.h>

auto sysrandom(void* dst, size_t dstlen) -> size_t
{
    int bytes = syscall(SYS_getrandom, dst, dstlen, 0);
    if (bytes != dstlen)
    {
        throw std::runtime_error("Unable to read N bytes from CSPRNG.");
    }

    return dstlen;
}
#else // OSX
auto sysrandom(void* dst, size_t dstlen) -> size_t
{
    char*         buffer = reinterpret_cast<char*>(dst);
    std::ifstream stream("/dev/urandom", std::ios_base::binary | std::ios_base::in);
    stream.read(buffer, dstlen);

    return dstlen;
}
#endif

void xirand::seed()
{
    // 4096 bits of entropy (128 * 32-bit words)
    //
    // Mersenne Twister engines (std::mt19937 and std::mt19937_64) have a large internal state
    // (~2.5KB). Seeding with a single 32-bit value leaves the state sparsely populated, which
    // can lead to statistical artifacts in the first outputs. Using a larger pool of entropy
    // combined with std::seed_seq ensures the state is thoroughly mixed.
    //
    // While engines like PCG or Squirrel5 require much less state, providing this amount of
    // entropy is inexpensive (once per thread) and ensures a high-quality start for any
    // selected engine. This is overkill, but cheap to do once per thread anyway.
    std::array<uint32_t, 128> seedData{};
    sysrandom(seedData.data(), seedData.size() * sizeof(uint32_t));

    std::seed_seq seq(seedData.begin(), seedData.end());
    rng().seed(seq);
}

auto xirand::rng() -> SelectedRandomEngine&
{
    // We use thread_local to give every thread its own independent RNG instance.
    // This avoids the need for locks which would otherwise cause significant
    // contention in a multi-threaded environment.
    //
    // The static 'initialized' flag ensures that every new thread automatically
    // seeds itself exactly once upon its first request for a random number.

    static thread_local bool                 initialized{ false };
    static thread_local SelectedRandomEngine engine{};

    if (!initialized)
    {
        initialized = true;
        seed();
    }

    return engine;
}
