/*
===========================================================================

  Copyright (c) 2010-2015 Darkstar Dev Teams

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

#include "map_engine.h"

#include "map_progress.h"

#include "common/debug.h"
#include "common/huffman.h"
#include "common/ipp.h"
#ifdef XI_LITE
#include "common/lite_pack.h"
#include "common/lite_prof.h"
#endif
#include "common/logging.h"
#include "common/settings.h"
#include "common/timer.h"
#include "common/utils.h"
#include "common/vana_time.h"
#include "common/version.h"

#include "ability.h"
#include "daily_system.h"
#include "grades.h"
#include "ipc_client.h"
#include "job_points.h"
#include "map_networking.h"
#include "map_statistics.h"
#include "mob_spell_list.h"
#include "monstrosity.h"
#include "persist_batch.h"
#include "roe.h"
#include "spell.h"
#include "status_effect_container.h"
#include "time_server.h"
#include "transports/elevator_handler.h"
#include "transports/ship_handler.h"
#include "zone.h"
#include "zone_entities.h"

#include "ai/controllers/automaton_controller.h"

#include "items/item_equipment.h"

#include "packets/s2c/0x017_chat_std.h"

#include "utils/battleutils.h"
#include "utils/charutils.h"
#include "utils/conflictutils.h"
#include "utils/fishingutils.h"
#include "utils/gardenutils.h"
#include "utils/guildutils.h"
#include "utils/instanceutils.h"
#include "utils/itemutils.h"
#include "utils/mobutils.h"
#include "utils/moduleutils.h"
#include "utils/petutils.h"
#include "utils/serverutils.h"
#include "utils/synergyutils.h"
#include "utils/synthutils.h"
#include "utils/trustutils.h"
#include "utils/zoneutils.h"

#ifdef XI_3DS
#include "common/compat3ds/openfiles.h"
#include "common/lua.h"
#endif
#include <magic_enum/magic_enum.hpp>

#include <cstdlib>
#include <thread>

#ifdef _WIN32
#include <io.h>
#endif

#ifdef XI_3DS
extern "C" long xi3ds_heap_free_kb(void);

namespace
{

// The most files the game and its servers had open at once, each time that
// grows, and any opens the system refused since the last note.
void noteOpenFiles()
{
    static int  mostNoted    = 0;
    static int  refusedNoted = 0;
    static char list[4096];
    int         open    = 0;
    int         refused = 0;
    const int   most    = xi3ds_files_peak(list, sizeof(list), &open, &refused);
    if (most > mostNoted || refused > refusedNoted)
    {
        mostNoted    = most;
        refusedNoted = refused;
        liteprof::note("files: " + std::to_string(open) + " open, " + std::to_string(most) + " at most, " + std::to_string(refused) + " refused; at most:" + list);
    }
}

// Set by the watchdog thread while the main tick is stuck; runs inside the
// stuck Lua code on the main thread.
std::atomic<bool> luaStuckHooked{ false };

void luaStuckHook(lua_State* L, lua_Debug* /* ar */)
{
    lua_sethook(L, nullptr, 0, 0);
    luaStuckHooked = false;
    luaL_traceback(L, L, "main tick stuck in Lua", 0);
    const std::string trace = lua_tostring(L, -1) ? lua_tostring(L, -1) : "";
    lua_pop(L, 1);
    ShowCriticalFmt("{}", trace);
    liteprof::note(trace);
    luaL_error(L, "main tick stuck in Lua for 30 s");
}

} // namespace
#endif

MapEngine::MapEngine(Application& application, MapConfig& config)
: application_(application)
, scheduler_(application_.scheduler())
, mapStatistics_(std::make_unique<MapStatistics>())
, networking_(std::make_unique<MapNetworking>(scheduler_, *mapStatistics_, config))
, config_(config)
{
}

MapEngine::~MapEngine()
{
    networking_->sessions().shutdown();
    itemutils::FreeItemList();
    battleutils::FreeWeaponSkillsList();
    battleutils::FreeMobSkillList();
    battleutils::FreePetSkillList();
    fishingutils::CleanupFishing();
    guildutils::Cleanup();
    traits::ClearTraitsList();

    petutils::FreePetList();
    zoneutils::FreeZoneList();

    luautils::cleanup();
}

auto MapEngine::init() -> Task<void>
{
    TracyZoneScoped;

#ifdef TRACY_ENABLE
    ShowInfo("*** TRACY IS ENABLED ***");
#endif // TRACY_ENABLE

    ShowInfo(fmt::format("Last Branch: {}", version::GetGitBranch()));
    ShowInfo(fmt::format("SHA: {} ({})", version::GetGitSha(), version::GetGitDate()));

    ShowInfo("do_init: begin server initialization");

    const auto mapIPP = networking_->ipp();

    ShowInfoFmt("map_ip: {}", mapIPP.getIPString());
    ShowInfoFmt("map_port: {}", mapIPP.getPort());

    ShowInfoFmt("Zones assigned to this process: {}", zoneutils::GetZonesAssignedToThisProcess(mapIPP).size());

    ShowInfo(fmt::format("Random samples (integer): {}", utils::getRandomSampleString(0, 255)));
    ShowInfo(fmt::format("Random samples (float): {}", utils::getRandomSampleString(0.0f, 1.0f)));

    ShowInfo("do_init: connecting to database");
    ShowInfo(fmt::format("database name: {}", db::getDatabaseSchema()).c_str());
    ShowInfo(fmt::format("database server version: {}", db::getDatabaseVersion()).c_str());
    ShowInfo(fmt::format("database client version: {}", db::getDriverVersion()).c_str());

    if (!config_.inCI)
    {
        db::checkCharset();
    }

    db::checkTriggers();

    luautils::init(mapIPP, config_.inCI); // Also calls moduleutils::LoadLuaModules();

    // Delete sessions that are associated with this map process, but leave others alone
    db::preparedStmt("DELETE FROM accounts_sessions WHERE IF(? = 0 AND ? = 0, true, server_addr = ? AND server_port = ?)",
                     mapIPP.getIP(),
                     mapIPP.getPort(),
                     mapIPP.getIP(),
                     mapIPP.getPort());

    ShowInfo("do_init: huffman is reading");
    if (huffman_init() != 0)
    {
        std::exit(-1);
    }

    ShowInfo("do_init: starting ZMQ thread");
    ipcClient_ = std::make_unique<IPCClient>(networking(), application_.zmqService());
    message::init(*ipcClient_);

    // NOTE: We're phasing out server usage without ximeshes and navmeshes. For now for ease of use,
    // we're still allowing it in CI, but regular usage will demand them.
    if (!config_.inCI)
    {
#ifndef XI_LITE
        // The lite build ships prebuilt navmeshes and no ximeshes.
        if (!std::filesystem::exists("./ximeshes/") || std::filesystem::is_empty("./ximeshes/"))
        {
            ShowCritical("./ximeshes/ directory isn't present or is empty! Check your setup.");
            std::exit(-1);
        }
#endif

        if (!std::filesystem::exists("./navmeshes/") || std::filesystem::is_empty("./navmeshes/"))
        {
            ShowCritical("./navmeshes/ directory isn't present or is empty! Check your setup.");
            std::exit(-1);
        }
    }

    ShowInfo("do_init: loading items");
    itemutils::Initialize();

    ShowInfo("do_init: loading plants");
    gardenutils::Initialize();

    traits::LoadTraitsList();

    ShowInfo("do_init: loading spells");
    spell::LoadSpellList();
    mobSpellList::LoadMobSpellList();
    automaton::LoadAutomatonData();

    guildutils::Initialize();
    charutils::LoadExpTable();
    charutils::CheckCharPointsQueries();
    effects::LoadEffectsParameters();
    grade::LoadGrades();
    mobutils::LoadSpeciesData();
    battleutils::LoadSkillTable();
    meritNameSpace::LoadMeritsList();
    ability::LoadAbilitiesList();
    battleutils::LoadWeaponSkillsList();
    battleutils::LoadMobSkillsList();
    battleutils::LoadPetSkillsList();
    petutils::LoadPetList();
    trustutils::LoadTrustList();
    jobpointutils::LoadGifts();
    daily::LoadDailyItems();
    roeutils::UpdateUnityRankings();
    synthutils::LoadSynthRecipes();
    synergyutils::LoadSynergyRecipes();
    CItemEquipment::LoadAugmentData(); // TODO: Move to itemutils

    ShowInfo("do_init: loading zones");
    co_await zoneutils::Initialize(scheduler_, config_);

    if (!config_.lazyZones)
    {
        ShipHandler::getInstance()->InitializeShips();
    }

    ShowInfo("do_init: loading fishing");
    fishingutils::InitializeFishingSystem();

    monstrosity::LoadStaticData();

    if (!config_.controlledWeather)
    {
        zoneutils::InitializeWeather(); // Need VanaTime initialized
    }

    conflictutils::Initialize(); // Needs the zones and VanaTime up

    //
    // Queue up regular tasks for the Scheduler
    //

    if (!config_.isTestServer)
    {
        mapCleanupToken_        = scheduler_.intervalOnMainThread(kSessionCleanupInterval, std::bind(&MapEngine::sessionCleanup, this));
        mapGarbageCollectToken_ = scheduler_.intervalOnMainThread(kGarbageCollectionInterval, std::bind(&MapEngine::garbageCollect, this));

#ifdef XI_LITE
        unloadZonesToken_ = scheduler_.intervalOnMainThread(
            10s,
            []() -> Task<void>
            {
                zoneutils::UnloadIdleZones();
                litepack::settle();
                // Totals so far, so lag can be matched to Lua or the database.
                liteprof::note("lua " + std::to_string(luautils::luaMemoryKb()) + " KB, sql " + std::to_string(liteprof::sqlCount.load()) + " queries in " + std::to_string(liteprof::sqlMicros.load() / 1000) + " ms");
#ifdef XI_3DS
                noteOpenFiles();
                liteprof::note("heap " + std::to_string(xi3ds_heap_free_kb()) + " KB free");
                // Lua waits until its heap is 1.2 times what it held before
                // it collects again. With 20 MB held, the 3DS has no room for
                // that once a zone is loaded, so it collects at 1 MB more, or
                // at 256 KB more when little is left.
                static size_t heldKb = 0;
                const size_t  nowKb  = luautils::luaMemoryKb();
                if (heldKb == 0 || nowKb < heldKb)
                {
                    heldKb = nowKb;
                }
                else if (nowKb > heldKb + (xi3ds_heap_free_kb() < 3072 ? 256 : 1024))
                {
                    const auto start = std::chrono::steady_clock::now();
                    lua.collect_garbage();
                    heldKb = luautils::luaMemoryKb();
                    const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - start).count();
                    liteprof::note("lua collected " + std::to_string(nowKb) + " -> " + std::to_string(heldKb) + " KB in " + std::to_string(ms) + " ms");
                }
#endif
                co_return;
            });
#endif

        timeServerToken_ = scheduler_.intervalOnMainThread(
            kTimeServerTickInterval,
            [this]() -> Task<void>
            {
                co_await time_server(scheduler_, config_);
            });

        transportToken_ = scheduler_.intervalOnMainThread(
            kTransportTickInterval,
            []()
            {
                map_progress::mark(map_progress::Step::Ships);
                ShipHandler::getInstance()->tick();
                map_progress::mark(map_progress::Step::Elevators);
                ElevatorHandler::getInstance()->tick();
                map_progress::mark(map_progress::Step::ScheduledDone);
            });

        persistVolatileServerVarsToken_ = scheduler_.intervalOnMainThread(
            kPersistVolatileServerVarsInterval,
            []()
            {
                map_progress::mark(map_progress::Step::SaveVars);
                serverutils::PersistVolatileServerVars();
                map_progress::mark(map_progress::Step::ScheduledDone);
            });

        pumpIPCToken_ = scheduler_.intervalOnMainThread(
            kIPCPumpInterval,
            []()
            {
                map_progress::mark(map_progress::Step::IPC);
                message::handle_incoming();
                map_progress::mark(map_progress::Step::ScheduledDone);
            });

        flushStatisticsToken_ = scheduler_.intervalOnMainThread(
            kTimeServerTickInterval,
            [this]()
            {
                map_progress::mark(map_progress::Step::NetworkStats);
                networking().flushStatistics();
                map_progress::mark(map_progress::Step::ScheduledDone);
            });

        persistSweepToken_ = scheduler_.intervalOnMainThread(
            kPersistSweepInterval,
            [this]() -> Task<void>
            {
                co_await persistSweep();
            });
    }

    zoneutils::TOTDChange(vanadiel_time::get_totd()); // This tells the zones to spawn stuff based on time of day conditions (such as undead at night)

    ShowInfo("do_init: Removing expired database variables");
    uint32 currentTimestamp = earth_time::timestamp();
    db::preparedStmt("DELETE FROM char_vars WHERE expiry > 0 AND expiry <= ?", currentTimestamp);
    db::preparedStmt("DELETE FROM server_variables WHERE expiry > 0 AND expiry <= ?", currentTimestamp);

    moduleutils::OnInit();

    luautils::OnServerStart();
#ifdef XI_3DS
    // The start scripts leave megabytes of garbage that the 3DS needs back.
    lua.collect_garbage();
#endif

    if (!config_.isTestServer)
    {
        moduleutils::ReportLuaModuleUsage();
    }

    db::enableTimers();

    // Most startup queries never run again, so stop them holding server statement slots for the process lifetime.
    db::clearStatementCache();

    //
    // Set up the watchdog tasks
    //

    if (!config_.isTestServer)
    {
        scheduler_.postToMainThread(watchdogUpdater());
        scheduler_.postToWorkerThread(watchdogWatcher());
        scheduler_.postToWorkerThread(sampleProgress());
    }

    // If this was a "--rebuild-navmeshes" run, we're using xi_map more like a tool. So, bail
    // out now.
    if (config_.rebuildNavmeshes)
    {
        ShowInfo("Navmeshes rebuilt, exiting...");
        std::exit(0);
    }

#ifdef TRACY_ENABLE
    ShowInfo("*** TRACY IS ENABLED ***");
#endif // TRACY_ENABLE

    //
    // At this point, the scheduler is loaded up with all the tasks it will need
    // to run everything.
    //

    application_.markLoaded();
}

// Observe independently of the kill timer. The eventual crash stack can show
// normal work that resumed while the watchdog was flushing the log.
auto MapEngine::sampleProgress() -> Task<void>
{
    map_progress::Sampler sampler{ timer::now(), {} };
    while (!scheduler_.closeRequested())
    {
        co_await scheduler_.yieldFor(1s);
        if (scheduler_.closeRequested())
        {
            co_return;
        }

        const auto now       = timer::now();
        const auto heartbeat = watchdogLastUpdate_.load();
        const auto previous  = sampler.previous;
        if (heartbeat != timer::time_point{} && sampler.due(now, heartbeat))
        {
            const auto point = map_progress::read();
            const auto age   = std::chrono::duration_cast<std::chrono::milliseconds>(now - heartbeat).count();
            const auto gap   = std::chrono::duration_cast<std::chrono::milliseconds>(now - previous).count();
            ShowInfoFmt("[map-progress] age={}ms sampleGap={}ms sequence={} last={} zone={} char={}",
                        std::max<int64>(0, age), gap, point.sequence, magic_enum::enum_name(point.step), point.zone, map_progress::subject.load(std::memory_order_relaxed));
        }
    }
}

auto MapEngine::watchdogUpdater() -> Task<void>
{
    // Run "forever"
    while (!scheduler_.closeRequested())
    {
        // If something manages to block the main thread, this task won't be run, and the watcher
        // will kill the server from a worker thread.
        // We do this because if the main thread is blocked severely enough to trigger the watchdog,
        // your server is degraded - likely beyond repair.
        map_progress::mark(map_progress::Step::Heartbeat);
        watchdogLastUpdate_ = timer::now();
#ifdef XI_3DS
        if (luaStuckHooked.exchange(false))
        {
            lua_sethook(lua.lua_state(), nullptr, 0, 0);
        }
#endif
        co_await scheduler_.yieldFor(kMainThreadBacklogThreshold);
    }
}

auto MapEngine::watchdogWatcher() -> Task<void>
{
    auto period = settings::get<uint32>("main.INACTIVITY_WATCHDOG_PERIOD");

    if (config_.inCI)
    {
        // Double the timer period, to account for the slower CI environment
        period *= 2;
    }

    const auto periodMs = (period > 0) ? std::chrono::milliseconds(period) : 2000ms;

    watchdogLastUpdate_ = timer::now();

    // Run "forever"
    while (!scheduler_.closeRequested())
    {
        const auto lastUpdate = watchdogLastUpdate_.load();
#ifdef XI_3DS
        // A main tick stuck in Lua is stopped with a Lua error, and its
        // traceback is logged, so one script's endless loop does not take the
        // whole server down. lua_sethook may be called from another thread.
        static auto hookedFor = timer::time_point{};
        if ((timer::now() - lastUpdate) >= 30s && hookedFor != lastUpdate)
        {
            hookedFor      = lastUpdate;
            luaStuckHooked = true;
            lua_sethook(lua.lua_state(), luaStuckHook, LUA_MASKCOUNT, 1000);
        }
#endif
        if ((timer::now() - lastUpdate) >= periodMs)
        {
            if (debug::isRunningUnderDebugger())
            {
                ShowCriticalFmt("!!! INACTIVITY WATCHDOG HAS TRIGGERED !!!");
                ShowCriticalFmt("Process main tick has taken {}ms or more.", period);
                ShowCriticalFmt("Detaching watchdog thread, it will not fire again until restart.");
                break;
            }
            else if (!settings::get<bool>("main.DISABLE_INACTIVITY_WATCHDOG"))
            {
                ShowCriticalFmt("!!! INACTIVITY WATCHDOG HAS TRIGGERED !!!");
                ShowCriticalFmt("Process main tick has taken {}ms or more.", period);
                const auto point = map_progress::read();
                ShowCriticalFmt("[map-progress] watchdog sequence={} last={} zone={} char={}", point.sequence, magic_enum::enum_name(point.step), point.zone, map_progress::subject.load(std::memory_order_relaxed));
                ShowCriticalFmt("Killing Process!!!");

                // Allow some time for logging to flush
                std::this_thread::sleep_for(200ms);

                // Terminate directly rather than throwing.
                crash();
            }
        }

#ifdef XI_3DS
        co_await scheduler_.yieldFor(std::min<std::chrono::milliseconds>(periodMs, 5s));
#else
        co_await scheduler_.yieldFor(periodMs);
#endif
    }
}

void MapEngine::sessionCleanup() const
{
    TracyZoneScoped;

    map_progress::mark(map_progress::Step::Sessions);
    networking().sessions().cleanupSessions(networking().ipp());

    zoneutils::ForEachZone(
        [](CZone* PZone)
        {
            PZone->GetZoneEntities()->EraseStaleDynamicTargIDs();
        });
}

void MapEngine::garbageCollect() const
{
    TracyZoneScoped;

    map_progress::mark(map_progress::Step::Collect);
    luautils::garbageCollectFull();
}

auto MapEngine::persistSweep() -> Task<void>
{
    TracyZoneScoped;

    map_progress::mark(map_progress::Step::Persistence);
    PersistBatch batch;

    zoneutils::ForEachZone(
        [&](CZone* PZone)
        {
            PZone->ForEachChar(
                [&](CCharEntity* PChar)
                {
                    // mid-teardown characters are written by persist::flush instead
                    if (PChar->status == xi::Status::Disappear || PChar->status == xi::Status::Shutdown)
                    {
                        return;
                    }

                    batch.add(PChar);
                });
        });

    co_await scheduler_.spawnOnWorkerThread(
        [batch = std::move(batch)]() mutable
        {
            batch.write();
        });
}

void MapEngine::onStats(std::vector<std::string>& inputs) const
{
    mapStatistics_->print();
}

void MapEngine::onBacktrace(std::vector<std::string>& inputs) const
{
    const auto backtrace = logging::GetBacktrace();
    for (const auto& line : backtrace)
    {
        fmt::print("{}\n", line);
    }
}

void MapEngine::onReloadRecipes(std::vector<std::string>& inputs) const
{
    fmt::print("> Reloading crafting recipes\n");
    synthutils::LoadSynthRecipes();
}

void MapEngine::onGM(const std::vector<std::string>& inputs) const
{
    if (inputs.size() != 3)
    {
        fmt::print("Usage: gm <char_name> <level>. example: gm Testo 1\n");
        return;
    }

    const auto& name  = inputs[1];
    auto*       PChar = zoneutils::GetCharByName(name);
    if (!PChar)
    {
        fmt::print("Couldnt find character: {}\n", name);
        return;
    }

    const auto level = std::clamp<uint8>(static_cast<uint8>(stoi(inputs[2])), 0, 5);

    PChar->m_GMlevel = level;

    charutils::SaveCharGMLevel(PChar);

    fmt::print("> Promoting {} to GM level {}\n", PChar->name, level);
    PChar->pushPacket<GP_SERV_COMMAND_CHAT_STD>(PChar, MESSAGE_SYSTEM_3, fmt::format("You have been set to GM level {}.", level));
}

auto MapEngine::networking() const -> MapNetworking&
{
    return *networking_;
}

auto MapEngine::statistics() const -> MapStatistics&
{
    return *mapStatistics_;
}

auto MapEngine::zones() const -> std::map<xi::ZoneId, CZone*>&
{
    return g_PZoneList;
}

auto MapEngine::scheduler() -> Scheduler&
{
    return scheduler_;
}

auto MapEngine::config() const -> MapConfig&
{
    return config_;
}
