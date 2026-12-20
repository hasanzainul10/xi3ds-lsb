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

// The lite server inside a 3DS program (xilocal.h). It is the map server,
// on the thread xilocal_thread.c makes. The engines of the world, connect
// and search servers run on its event loop and its message bus, so there is
// one loop, one pool of threads and one set of database connections, and
// what the engines do stays LandSandBoat's own code.

#include "xilocal.h"
#include "squad_service.h"

#include "login/connect_engine.h"
#include "login/login_helpers.h"
#include "map/lua/textmap.h"
#include "map/map_application.h"
#include "search/search_engine.h"
#include "world/world_engine.h"

#include "common/database.h"
#include "common/logging.h"
#include "common/settings.h"

#include <sqlite3.h>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include <malloc.h>
#include <pthread.h>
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

std::atomic<int> state{ XI_LOCAL_IDLE };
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

// Requests answered before the servers start (xi_local_ask), one at a
// time, on a thread of their own: a trip waits on the network for up to a
// minute, and the client's own stack is small.
struct Ask
{
    std::mutex              mutex;
    std::condition_variable wake;
    std::string             line;
    std::string             answer;
    bool                    started = false;
    bool                    busy    = false;
    bool                    done    = false;
};

Ask ask;

auto askMain(void*) -> void*
{
    for (;;)
    {
        std::string line;
        {
            std::unique_lock lock(ask.mutex);
            ask.wake.wait(lock, []
                          {
                              return ask.busy && !ask.done;
                          });
            line = ask.line;
        }
        auto answer = squadAsk(line);
        // The servers' start opens the file again; no handle may stay open.
        db::closeConnection();
        {
            const std::lock_guard lock(ask.mutex);
            ask.answer = std::move(answer);
            ask.done   = true;
        }
    }
    return nullptr;
}

// The little the requests need of what the map server sets up.
auto askSetUp() -> bool
{
    if (chdir(dir.c_str()) != 0)
    {
        return false;
    }
    mkdir("log", 0777);
    logging::InitializeLog("visit", "log/visit.log", false);
    // settings/default/network.lua's file; the servers read it there.
    settings::set("network.SQL_DATABASE", std::string("xi.sqlite"));
    settings::set("logging.LOG_INFO", true);
    settings::set("logging.LOG_WARNING", true);
    settings::set("logging.LOG_DEBUG", false);

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 256 * 1024);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_t  thread;
    const bool made = pthread_create(&thread, &attr, askMain, nullptr) == 0;
    pthread_attr_destroy(&attr);
    return made;
}

} // namespace

extern "C" long xi3ds_heap_free_kb(void)
{
    return heapFreeKb();
}

extern "C" void xi3ds_memnet_start(void);

extern "C" void xi3ds_socket_failed(int domain, int type, int err)
{
    setStatus("socket(" + std::to_string(domain) + ", " + std::to_string(type) + ") failed: errno " + std::to_string(err));
}

// Application::markLoaded calls this once the map server is ready, and with
// it the engines made before it.
extern "C" void xi3ds_server_ready(const char*)
{
    int map = 0;
    int helpers[4]{};
    int failed = 0;
    xi_local_cores(&map, helpers, &failed);
    setStatus("ready: map server on core " + std::to_string(map) + ", helper threads on cores 0/1/2/3: " + std::to_string(helpers[0]) + "/" + std::to_string(helpers[1]) + "/" + std::to_string(helpers[2]) + "/" + std::to_string(helpers[3]) + ", not started: " + std::to_string(failed));
    state = XI_LOCAL_READY;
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

        setStatus("loading the server");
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
        // Made first: it sets up the logs, Lua and settings.
        auto map = std::make_unique<MapApplication>(static_cast<int>(mapArgs.size()), mapArgs.data());

        setStatus("loading the lobby");
        auto world = std::make_unique<WorldEngine>(map->scheduler(), map->zmqService(), WorldEngine::EnableHTTPServer{ false });
        loginHelpers::loadZoneLookups();
        auto connect = std::make_unique<ConnectEngine>(map->scheduler(), map->zmqService());
        auto search  = std::make_unique<SearchEngine>(map->scheduler());
        search->onInitialize();
        startSquadService(map->scheduler());

        setStatus("loading the scripts and zones");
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

extern "C" int xi_local_ask(const char* folder, const char* line)
{
    const std::lock_guard lock(ask.mutex);
    if (state != XI_LOCAL_IDLE || ask.busy)
    {
        return 0;
    }
    if (!ask.started)
    {
        dir = folder;
        if (!askSetUp())
        {
            return 0;
        }
        ask.started = true;
    }
    ask.line = line;
    ask.done = false;
    ask.busy = true;
    ask.wake.notify_one();
    return 1;
}

extern "C" int xi_local_answer(char* out, size_t n)
{
    const std::lock_guard lock(ask.mutex);
    if (!ask.busy)
    {
        return -1;
    }
    if (!ask.done)
    {
        return 0;
    }
    std::snprintf(out, n, "%s", ask.answer.c_str());
    ask.busy = false;
    ask.answer.clear();
    return 1;
}

extern "C" int xi_local_start(const char* folder)
{
    {
        const std::lock_guard lock(ask.mutex);
        if (ask.busy)
        {
            return 0;
        }
    }
    int expected = XI_LOCAL_IDLE;
    if (!state.compare_exchange_strong(expected, XI_LOCAL_STARTING))
    {
        return 0;
    }
    // The map server sets the logs up again, under its own names.
    if (ask.started)
    {
        logging::ShutDown();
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
