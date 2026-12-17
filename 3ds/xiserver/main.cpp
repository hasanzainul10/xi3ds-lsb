/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

// xiserver.3dsx: the lite servers alone on a 3DS, started as the client's
// "Play offline" starts them (3ds/xilocal), for testing them on their own.
// Its data is in sdmc:/3ds/xiserver (3ds/make_card.sh).

#include "xilocal.h"

extern "C" void xi3ds_platform_init(void);
extern "C" void xi3ds_platform_wait(void);
extern "C" void xi3ds_note(const char* fmt, ...);
extern "C" int  xi3ds_main_loop(void);
extern "C" void xi3ds_mem_note(const char* tag);

int main()
{
    xi3ds_platform_init();
    if (!xi_local_start("sdmc:/3ds/xiserver"))
    {
        xi3ds_note("not started: %s", xi_local_status());
    }

    // The status every five seconds (300 frames) while the servers start.
    for (int frame = 1; xi3ds_main_loop() && xi_local_state() == XI_LOCAL_STARTING; ++frame)
    {
        if (frame % 120 == 0)
        {
            xi3ds_note("%s", xi_local_status());
            xi3ds_mem_note("start");
        }
    }
    xi3ds_note("%s: %s", xi_local_state() == XI_LOCAL_READY ? "ready" : "stopped", xi_local_status());

    for (int frame = 1; frame <= 1800 && xi3ds_main_loop(); ++frame)
    {
        if (frame % 300 == 0)
        {
            xi3ds_mem_note("after");
        }
    }
    xi3ds_platform_wait();
    return 0;
}
