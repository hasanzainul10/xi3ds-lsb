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
#include "map/lua/textmap.h"
#include "map/map_application.h"
#include "search/search_application.h"
#include "world/world_application.h"

#include <sqlite3.h>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <exception>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <malloc.h>
#include <sys/stat.h>
#include <unistd.h>

// libctru's end of the heap that sbrk hands out.
extern "C" char* fake_heap_end;

extern "C" int  xi_local_thread(void);
extern "C" void xi_local_cores(int* map, int helpers[4], int* failed);
extern "C" void xi_bundle_open(const char* dir);
extern "C" void xi_bytecode_open(void);

namespace
{

constexpr int serverCount = 4;

std::atomic<int> state{ XI_LOCAL_IDLE };
std::atomic<int> readyCount{ 0 };
std::string      dir;

std::mutex                            statusMutex;
std::string                           status = "not started";
std::chrono::steady_clock::time_point startTime;

// The heap the program can still take: free blocks malloc holds, and what
// it has not asked the system for yet.
auto heapFreeKb() -> long
{
    const struct mallinfo info = mallinfo();
    const long            top  = static_cast<long>(fake_heap_end - static_cast<char*>(sbrk(0)));
    return (static_cast<long>(info.fordblks) + top) / 1024;
}

void setStatus(const std::string& text)
{
    const std::lock_guard lock(statusMutex);
    status = text;
    // Each status also goes to the card, to tell after the fact where a
    // start stopped: dir/log/xilocal.txt.
    if (!dir.empty())
    {
        if (FILE* f = std::fopen((dir + "/log/xilocal.txt").c_str(), "a"))
        {
            const auto seconds = std::chrono::duration_cast<std::chrono::seconds>(std::chrono::steady_clock::now() - startTime).count();
            std::fprintf(f, "%lld s: %s (%ld KB heap free)\n", static_cast<long long>(seconds), text.c_str(), heapFreeKb());
            std::fclose(f);
        }
    }
}

// An exception no thread catches ends the app with the system's error
// screen: its message goes to the card first.
void onTerminate()
{
    std::string what = "stopped: no exception";
    if (auto e = std::current_exception())
    {
        try
        {
            std::rethrow_exception(e);
        }
        catch (const std::exception& ex)
        {
            what = std::string("stopped: ") + ex.what();
        }
        catch (...)
        {
            what = "stopped: an unknown exception";
        }
    }
    setStatus(what);
    std::abort();
}

// Runs one server on its own thread; an error stops only that server.
template <typename App>
auto serve(const char* name, App& app) -> std::jthread
{
    return std::jthread([name, &app] {
        try
        {
            app.run();
        }
        catch (const std::exception& e)
        {
            setStatus(std::string(name) + " server: " + e.what());
        }
    });
}

template <typename App>
auto make(const char* name) -> std::unique_ptr<App>
{
    const char* args[] = { name };
    return std::make_unique<App>(1, const_cast<char**>(args));
}

} // namespace

extern "C" void xi3ds_memnet_start(void);

extern "C" void xi3ds_socket_failed(int domain, int type, int err)
{
    setStatus("socket(" + std::to_string(domain) + ", " + std::to_string(type) + ") failed: errno " + std::to_string(err));
}

// Application::markLoaded calls this as each server becomes ready.
extern "C" void xi3ds_server_ready(const char* name)
{
    const int ready = ++readyCount;
    setStatus(std::string(name) + " server ready (" + std::to_string(ready) + " of " + std::to_string(serverCount) + ")");
    if (ready == serverCount)
    {
        int map = 0;
        int helpers[4]{};
        int failed = 0;
        xi_local_cores(&map, helpers, &failed);
        setStatus("map server on core " + std::to_string(map) + ", helper threads on cores 0/1/2/3: " + std::to_string(helpers[0]) + "/" + std::to_string(helpers[1]) + "/" + std::to_string(helpers[2]) + "/" + std::to_string(helpers[3]) + ", not started: " + std::to_string(failed));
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
        xi_bytecode_open();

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
        auto worldThread   = serve("world", *world);
        auto connectThread = serve("connect", *connect);
        auto searchThread  = serve("search", *search);
        map->run();
        setStatus("the map server stopped");
    }
    catch (const std::exception& e)
    {
        setStatus(e.what());
    }
    state = XI_LOCAL_STOPPED;
}

extern "C" void xi_local_dialogue(int (*path)(int zone, char* out, size_t n))
{
    textmap::setDialoguePaths(path);
}

extern "C" int xi_local_sql(const char* path, const char* sql, int (*row)(void*, int, char**, char**), void* user)
{
    // Before the servers: they keep the file open from their start on.
    if (state != XI_LOCAL_IDLE)
    {
        return 0;
    }
    // SQLite cannot take a device name; a path from "/" is on the card.
    std::string file = path;
    if (const auto colon = file.find(':'); colon != std::string::npos)
    {
        file = file.substr(colon + 1);
    }
    sqlite3* db = nullptr;
    if (sqlite3_open_v2(file.c_str(), &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, "unix-none") != SQLITE_OK)
    {
        sqlite3_close(db);
        return 0;
    }
    sqlite3_busy_timeout(db, 5000);
    sqlite3_exec(db, "PRAGMA locking_mode = EXCLUSIVE; PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;", nullptr, nullptr, nullptr);
    const int result = sqlite3_exec(db, sql, row, user, nullptr);
    // The close folds the log into the file, as the servers' own start expects.
    sqlite3_close(db);
    return result == SQLITE_OK;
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
    // The servers' logs and the status go here; a card folder copied from a
    // zip may lack the empty folder.
    mkdir((dir + "/log").c_str(), 0777);
    setStatus("starting");
    std::set_terminate(onTerminate);
    // From here on new sockets stay inside the program (memnet.c), so the
    // client and the servers reach each other with no Wi-Fi network.
    xi3ds_memnet_start();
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
