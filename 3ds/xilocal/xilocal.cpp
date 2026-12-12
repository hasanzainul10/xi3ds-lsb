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

// The lite servers inside a 3DS program (xilocal.h). The map server is made
// first: it sets up the logs, Lua and settings that the others share. World,
// connect and search run their event loops on threads; the map server runs
// on the thread xilocal_thread.c makes.

#include "xilocal.h"

#include "login/connect_application.h"
#include "map/map_application.h"
#include "search/search_application.h"
#include "world/world_application.h"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <exception>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <unistd.h>

extern "C" int  xi_local_thread(void);
extern "C" void xi_bundle_open(const char* dir);

namespace
{

constexpr int serverCount = 4;

std::atomic<int> state{ XI_LOCAL_IDLE };
std::atomic<int> readyCount{ 0 };
std::string      dir;

std::mutex                            statusMutex;
std::string                           status = "not started";
std::chrono::steady_clock::time_point startTime;

void setStatus(const std::string& text)
{
    const std::lock_guard lock(statusMutex);
    status = text;
}

template <typename App>
auto make(const char* name) -> std::unique_ptr<App>
{
    const char* args[] = { name };
    return std::make_unique<App>(1, const_cast<char**>(args));
}

} // namespace

// Application::markLoaded calls this as each server becomes ready.
extern "C" void xi3ds_server_ready(const char* name)
{
    const int ready = ++readyCount;
    setStatus(std::string(name) + " server ready (" + std::to_string(ready) + " of " + std::to_string(serverCount) + ")");
    if (ready == serverCount)
    {
        state = XI_LOCAL_READY;
    }
}

extern "C" void xi_local_run(void*)
{
    try
    {
        if (chdir(dir.c_str()) != 0)
        {
            throw std::runtime_error("no " + dir);
        }

        setStatus("loading the servers");
        // The map server's arguments; a test may give its own in map.args.
        std::vector<std::string> words = { "xi_map", "--ip", "127.0.0.1", "--port", "57240", "--lazy" };
        if (std::ifstream file("map.args"); file)
        {
            words.clear();
            for (std::string word; file >> word;)
            {
                words.push_back(word);
            }
        }
        std::vector<char*> mapArgs;
        for (auto& word : words)
        {
            mapArgs.push_back(word.data());
        }
        auto map = std::make_unique<MapApplication>(static_cast<int>(mapArgs.size()), mapArgs.data());
        auto        world     = make<WorldApplication>("xi_world");
        auto        connect   = make<ConnectApplication>("xi_connect");
        auto        search    = make<SearchApplication>("xi_search");

        setStatus("loading the scripts and zones");
        std::jthread worldThread([&] { world->run(); });
        std::jthread connectThread([&] { connect->run(); });
        std::jthread searchThread([&] { search->run(); });
        map->run();
        setStatus("the map server stopped");
    }
    catch (const std::exception& e)
    {
        setStatus(e.what());
    }
    state = XI_LOCAL_STOPPED;
}

extern "C" int xi_local_start(const char* folder)
{
    int expected = XI_LOCAL_IDLE;
    if (!state.compare_exchange_strong(expected, XI_LOCAL_STARTING))
    {
        return 0;
    }

    dir       = folder;
    startTime = std::chrono::steady_clock::now();
    xi_bundle_open(folder);
    if (!xi_local_thread())
    {
        setStatus("no thread for the servers");
        state = XI_LOCAL_STOPPED;
        return 0;
    }
    return 1;
}

extern "C" int xi_local_state(void)
{
    return state;
}

extern "C" const char* xi_local_status(void)
{
    // The client reads the line from its own thread: a copy per call.
    static thread_local std::string line;
    const auto                      seconds = std::chrono::duration_cast<std::chrono::seconds>(std::chrono::steady_clock::now() - startTime).count();
    {
        const std::lock_guard lock(statusMutex);
        line = status;
    }
    if (state == XI_LOCAL_STARTING)
    {
        line += " (" + std::to_string(seconds) + " s)";
    }
    return line.c_str();
}
