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

// xiserver.3dsx: the lite servers on a 3DS, for testing them before they
// run inside the client. Its data is in sdmc:/3ds/xiserver (3ds/make_card.sh).
//
// All four servers run in this one program. The map server is made first:
// it sets up the logs, Lua and settings that the others share. World,
// connect and search each run their own event loop on a thread; the map
// server runs on the main thread. The ports are the 57xxx ones the card's
// settings name: in Azahar the 3DS's ports are the PC's, where a server on
// the PC may hold the usual ones.

#include "login/connect_application.h"
#include "map/map_application.h"
#include "search/search_application.h"
#include "world/world_application.h"

#include <exception>
#include <memory>
#include <thread>

extern "C" void xi3ds_platform_init(void);
extern "C" void xi3ds_platform_wait(void);
extern "C" void xi3ds_note(const char* fmt, ...);

namespace
{

template <typename App>
auto make(const char* name) -> std::unique_ptr<App>
{
    const char* args[] = { name };
    return std::make_unique<App>(1, const_cast<char**>(args));
}

} // namespace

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
        const char* mapArgs[] = { "xi_map", "--ip", "127.0.0.1", "--port", "57240", "--lazy" };
        auto        map       = std::make_unique<MapApplication>(6, const_cast<char**>(mapArgs));
        auto        world     = make<WorldApplication>("xi_world");
        auto        connect   = make<ConnectApplication>("xi_connect");
        auto        search    = make<SearchApplication>("xi_search");
        xi3ds_note("servers made, running");

        std::jthread worldThread([&] { world->run(); });
        std::jthread connectThread([&] { connect->run(); });
        std::jthread searchThread([&] { search->run(); });
        map->run();
    }
    catch (const std::exception& e)
    {
        xi3ds_note("exception: %s", e.what());
    }

    xi3ds_platform_wait();
    return 0;
}
