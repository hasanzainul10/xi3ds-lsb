/*
 * The 3DS build has no OpenSSL. The one-time and session values the lobby
 * draws from RAND_bytes are for the player's own local account, so the
 * game's generator is enough.
 */
#pragma once

#include "common/xirand.h"

inline int RAND_bytes(unsigned char* buf, int num)
{
    for (int i = 0; i < num; ++i)
    {
        buf[i] = static_cast<unsigned char>(xirand::GetRandomNumber<uint32_t>(0, 255));
    }
    return 1;
}
