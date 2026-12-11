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

// xiserver.3dsx: the lite map server alone on a 3DS, for testing it before
// it runs inside the client. Its data is in sdmc:/3ds/xiserver. It uses port
// 54240: in Azahar the 3DS's ports are the PC's, where 54230 may be taken.

#include "map/map_application.h"

#include <exception>
#include <memory>

extern "C" void xi3ds_platform_init(void);
extern "C" void xi3ds_platform_wait(void);
extern "C" void xi3ds_note(const char* fmt, ...);

int main()
{
    xi3ds_platform_init();
    std::set_terminate(
        []
        {
            xi3ds_note("terminate called");
            xi3ds_platform_wait();
            std::abort();
        });

    try
    {
        const char* args[] = { "xi_map", "--ip", "127.0.0.1", "--port", "54240", "--lazy" };
        auto        app    = std::make_unique<MapApplication>(6, const_cast<char**>(args));
        xi3ds_note("map server made, running");
        app->run();
    }
    catch (const std::exception& e)
    {
        xi3ds_note("exception: %s", e.what());
    }

    xi3ds_platform_wait();
    return 0;
}
