/* The 3DS build has no OpenSSL: the one call the lobby needs from it. */
#pragma once

#include <cstddef>

inline int CRYPTO_memcmp(const void* a, const void* b, size_t len)
{
    const auto* x = static_cast<const unsigned char*>(a);
    const auto* y = static_cast<const unsigned char*>(b);
    unsigned char diff = 0;
    for (size_t i = 0; i < len; ++i)
    {
        diff |= x[i] ^ y[i];
    }
    return diff != 0;
}
