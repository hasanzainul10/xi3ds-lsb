#pragma once

// A travelling body's way through its area on the running server: the area's walking map (travel_path.h), the monsters that
// would attack the body (travel_avoid.h) and the walls. Here it is only planned; bots.cpp walks it (BotTravelTo).

#include "bot_navigation.h"
#include "travel_avoid.h"
#include "travel_ground.h"
#include "travel_path.h"

#include "common/logging.h"
#include "common/lua.h"
#include "common/timer.h"
#include "common/utils.h"
#include "data/enums/detects.h"
#include "map/ai/ai_container.h"
#include "map/ai/controllers/mob_controller.h"
#include "map/entities/char_entity.h"
#include "map/entities/mob_entity.h"
#include "map/navmesh/detour_navmesh.h"
#include "map/utils/charutils.h"
#include "map/ximesh/null_ximesh.h"
#include "map/ximesh/ximesh.h"
#include "map/zone.h"

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace travel
{

// what a body that asked to travel is told (BotTravelTo)
struct Answer
{
    // moving, there, short (no way all the way: to the nearest place it can walk to), steep (the same, and what is in
    // between no player climbs), blocked (none past a monster), none (it, or the goal, is off the walking
    // map), busy (others are planned first: it is told the next time it asks)
    std::string state  = "none";
    float       length = 0.0f; // yalms to walk
    std::string monster;       // blocked: which one
};

// A character off the walking map, near enough to step straight back onto it at `ground` (its nearest
// point): at most StepOnReach away sideways, 1.5 up or down, and no wall in between (the zone's collision mesh, at
// chest height as in line of sight checks; a traveller minds the invisible barriers too).
constexpr float StepOnReach = 2.5f; // (the reach of the navmesh's own start search, DetourNavMesh polyPickExt)

inline auto canStepOnto(CZone* PZone, const position_t& at, const position_t& ground, const IgnoreTransparentBarriers barriers = IgnoreTransparentBarriers::Yes) -> bool
{
    if (!PZone || botnav::horizontalDistanceSquared(at, ground) > StepOnReach * StepOnReach || std::abs(at.y - ground.y) > 1.5f)
    {
        return false;
    }

    constexpr float chest = 2.0f;
    return !PZone->xiMesh()->rayIntersect(Vector3{ at.x, at.y - chest, at.z }, Vector3{ ground.x, ground.y - chest, ground.z }, barriers);
}

// The server builds jump links through solid walls, rails and barricades (it vetoes only invisible barriers). The travel
// table's wall rule (gen_travel_mesh.py): the way across, 1.0 yalm above the link's upper end to above its other end, must
// meet nothing in the zone's collision mesh, barriers included. (Not lower, nor straight down: a landing lies within a body's
// width of the cliff, so such lines graze its edge and refuse real drops.)
inline auto dropClear(CZone* PZone, const travelpath::Drop<position_t>& drop) -> bool
{
    constexpr float above = 1.0f;
    const float     level = std::min(drop.top.y, drop.landing.y) - above; // (the upper end: a climb's is its landing)
    const Vector3   ledge{ drop.top.x, level, drop.top.z };
    const Vector3   across{ drop.landing.x, level, drop.landing.z };
    return !PZone->xiMesh()->rayIntersect(ledge, across, IgnoreTransparentBarriers::No);
}

// The way from where it stands to any place in its area a player can walk to (travel_path.h). The
// server's own search stops after 2,048 polygons, too few for a long cave, and refused a goal a few yalms under a dune.
struct Map
{
    const dtNavMesh*                  mesh = nullptr;
    dtNavMeshQuery                    query;
    std::unique_ptr<travelpath::Ways> ways;
};

// Never freed, as g_bots.
inline auto& g_maps  = *new std::map<xi::ZoneId, std::unique_ptr<Map>>();
inline auto& g_fixes = *new std::map<xi::ZoneId, travelpath::Fixes>(); // (readFixes)

inline auto toMesh(const position_t& at) -> travelpath::Point
{
    return { at.x, -at.y, -at.z };
}

inline auto fromMesh(const travelpath::Point& at) -> position_t
{
    return position_t(at[0], -at[1], -at[2], 0, 0);
}

// What the walking map has wrong, reviewed by hand (travel_links.lua: { [zone] = { { op, x, y, z, ... }, ... } }), read at the
// first use: whoever asks for a way first, whenever its module was loaded.
inline void readFixes()
{
    static bool read = false;
    if (read)
    {
        return;
    }

    read = true;

    const sol::protected_function        ask   = ::lua["require"];
    const sol::protected_function_result found = ask("modules/custom/lua/travel_links");
    if (!found.valid() || found.get_type() != sol::type::table)
    {
        ShowErrorFmt("[bots-travel] travel_links.lua cannot be read: travellers do without its links and doors");
        return;
    }

    const sol::table zones = found;
    for (const auto& [zone, entries] : zones)
    {
        auto& fixes = g_fixes[static_cast<xi::ZoneId>(zone.as<uint16>())];
        for (const auto& [index, value] : entries.as<sol::table>())
        {
            const auto entry = value.as<sol::table>();
            const auto op    = entry.get<std::string>(1);
            const auto point = [&](const int first) -> travelpath::Point
            {
                return toMesh(position_t(entry.get<float>(first), entry.get<float>(first + 1), entry.get<float>(first + 2), 0, 0));
            };
            if (op == "cut")
            {
                fixes.closed.push_back({ point(2), entry.get<float>(5) });
            }
            else if (op == "block")
            {
                fixes.blocked.emplace_back(point(2), point(5));
            }
            else if (op == "open")
            {
                fixes.open.emplace_back(point(2), point(5));
            }
            else
            {
                fixes.links.push_back({ point(2), point(5), op == "bridge", op == "hop" });
            }
        }
    }

    ShowInfoFmt("[bots-travel] fixes of the walking map read for {} areas", g_fixes.size());
}

// The area's walking map as travel uses it, made at the first use and again when the server loaded another one.
inline auto mapOf(CZone* PZone) -> Map*
{
    const auto* mesh = [&]() -> const dtNavMesh*
    {
        if (!PZone)
        {
            return nullptr;
        }

        const auto* nav = dynamic_cast<const DetourNavMesh*>(PZone->navMesh());
        if (!nav)
        {
            return nullptr;
        }

        return nav->detour();
    }();
    if (!mesh)
    {
        return nullptr;
    }

    auto& map = g_maps[PZone->GetID()];
    if (!map || map->mesh != mesh)
    {
        readFixes();
        const auto begun = timer::now();
        map              = std::make_unique<Map>();
        map->mesh        = mesh;
        if (dtStatusFailed(map->query.init(mesh, 2048)))
        {
            map.reset();
            return nullptr;
        }

        map->ways = std::make_unique<travelpath::Ways>(*mesh, map->query, g_fixes[PZone->GetID()], travelpath::ClimbUp);
        travelground::read(static_cast<uint32>(PZone->GetID()), *mesh, *map->ways);
        if (const auto took = std::chrono::duration<float, std::milli>(timer::now() - begun).count(); took > 40.0f)
        {
            ShowInfoFmt("[bots-travel] {}: walking map read for travel in {:.0f} ms", PZone->getName(), took);
        }
    }

    return map.get();
}

// A monster that would attack the traveller, how far it notices it (WatcherRoom included), and how far off it is now.
struct Watcher
{
    uint32      id = 0;
    std::string name;
    position_t  at{};
    float       range = 0.0f;
    float       away  = 0.0f;
};

// How far PMob notices this body from under Sneak and Invisible (a travelling body holds both), 0 when it would not attack
// it (as zone_entities.cpp tapMobAggro and
// CMobController::CanAggroTarget decide it, without the distance, the facing and the line of sight).
inline auto noticeRange(CMobEntity* PMob, CCharEntity* PChar) -> float
{
    if (PMob->isDead() || PMob->PMaster || PMob->m_neutral || PMob->allegiance != xi::Allegiance::Mob || !PMob->PAI->IsSpawned() || PMob->PAI->IsEngaged() ||
        (!PMob->m_Aggro && PMob->getMobMod(xi::MobMod::AlwaysAggro) == 0) || PMob->getMobMod(xi::MobMod::NoAggro) > 0 ||
        PMob->getBattleID() != PChar->getBattleID() || (PMob->m_roamFlags & xi::RoamFlag::Follow) != xi::RoamFlag::None)
    {
        return 0.0f;
    }

    const auto detects = static_cast<xi::Detects>(PMob->getMobMod(xi::MobMod::Detection));
    const auto has     = [&](const xi::Detects sense)
    {
        return (detects & sense) != xi::Detects::None;
    };
    float range = 0.0f;
    if (PMob->m_TrueDetection && has(xi::Detects::Sight))
    {
        range = std::max(range, static_cast<float>(PMob->getMobMod(xi::MobMod::SightRange)));
    }

    if (PMob->m_TrueDetection && has(xi::Detects::Hearing))
    {
        range = std::max(range, static_cast<float>(PMob->getMobMod(xi::MobMod::SoundRange)));
    }

    if (PMob->m_TrueDetection && (PMob->m_Behavior & xi::Behavior::AggroAmbush) != xi::Behavior::None)
    {
        range = std::max(range, 3.0f);
    }

    if (has(xi::Detects::Lowhp) && PChar->GetHPP() < 75)
    {
        range = std::max(range, 20.0f);
    }

    if (range <= 0.0f ||
        (charutils::CheckMob(PChar->GetMLevel(), PMob) <= EMobDifficulty::TooWeak && PMob->getMobMod(xi::MobMod::AlwaysAggro) == 0))
    {
        return 0.0f;
    }

    const bool fomor = PMob->m_Family == 172 && (PMob->m_Type & xi::MobType::Notorious) == xi::MobType::Normal &&
                       PMob->getZone() >= xi::ZoneId::LufaiseMeadows && PMob->getZone() <= xi::ZoneId::Sacrarium;
    if (fomor && PChar->getCharVar("FOMOR_HATE") < 8)
    {
        return 0.0f;
    }

    return range;
}

constexpr float WatcherRoom  = 2.0f;  // a planned way keeps this much further off than a monster notices
constexpr float LookAhead    = 25.0f; // a body on its way looks this far ahead for monsters that moved
constexpr float LookNear     = 10.0f; // ... one that has it in range already may be walked away from for this long
constexpr float LookSlack    = 1.5f;  // ... and plans again when one comes this much closer than planned
constexpr auto  LookInterval = std::chrono::milliseconds(500);

// The monsters of its area that would attack a travelling body, and which places they watch.
class Watchers
{
    static constexpr float Cell   = 32.0f;
    static constexpr float Margin = travelpath::CalmMargin; // the most a caller asks for

    CZone*                                                  PZone_;
    std::vector<Watcher>                                    all_;
    std::map<std::pair<int, int>, std::vector<std::size_t>> near_; // by the ground they watch

    static auto cellOf(const float value) -> int
    {
        return static_cast<int>(std::floor(value / Cell));
    }

public:
    // within: only monsters this close to it
    Watchers(CCharEntity* PChar, const float within)
    : PZone_(PChar->loc.zone)
    {
        if (PChar->isMounted() || unseen::Has(PChar->id))
        {
            return;
        }

        PZone_->ForEachMobInstance(PChar, [&](CMobEntity* PMob)
                                   {
                                       const float away = distance(PMob->loc.p, PChar->loc.p);
                                       if (away > within)
                                       {
                                           return;
                                       }

                                       const float range = noticeRange(PMob, PChar);
                                       if (range <= 0.0f)
                                       {
                                           return;
                                       }

                                       const auto& at    = PMob->loc.p;
                                       const float reach = range + WatcherRoom + Margin;
                                       for (int x = cellOf(at.x - reach); x <= cellOf(at.x + reach); ++x)
                                       {
                                           for (int z = cellOf(at.z - reach); z <= cellOf(at.z + reach); ++z)
                                           {
                                               near_[{ x, z }].push_back(all_.size());
                                           }
                                       }

                                       all_.push_back({ PMob->id, PMob->getName(), at, range + WatcherRoom, away });
                                   });
    }

    auto empty() const -> bool
    {
        return all_.empty();
    }

    auto get(const std::size_t index) const -> const Watcher&
    {
        return all_[index];
    }

    // The one that would notice a body at this place: in its range with nothing solid in between (CanSeeTarget).
    // closer: one that has it in range where it stands counts only up to there (the body walks out of it).
    auto of(const position_t& at, const float margin, const bool closer) const -> std::optional<std::size_t>
    {
        constexpr float eyes = 2.0f;
        const auto      cell = near_.find({ cellOf(at.x), cellOf(at.z) });
        if (cell == near_.end())
        {
            return std::nullopt;
        }

        for (const auto i : cell->second)
        {
            const auto& watcher = all_[i];
            const float range   = [&]
            {
                if (closer && watcher.away < watcher.range)
                {
                    return std::max(0.0f, watcher.away - 0.5f);
                }

                return watcher.range;
            }();
            if (distance(watcher.at, at) < range + margin &&
                !PZone_->xiMesh()->rayIntersect(Vector3{ watcher.at.x, watcher.at.y - eyes, watcher.at.z }, Vector3{ at.x, at.y - eyes, at.z }))
            {
                return i;
            }
        }

        return std::nullopt;
    }
};

// the ledges and hops on a way
using Drops = std::vector<travelpath::Drop<position_t>>;

struct Plan : Answer
{
    uint32                  monsterId = 0;
    position_t              monsterAt{};
    std::vector<position_t> path;
    Drops                   drops;
};

// the walkable ground nearest to a place: on foot, never a jump link
inline auto groundNear(const Map& map, const position_t& at) -> std::pair<dtPolyRef, travelpath::Point>
{
    dtQueryFilter ground;
    ground.setExcludeFlags(travelpath::DisabledFlag | travelpath::JumpFlag);
    constexpr float   reach[3] = { StepOnReach, 5.0f, StepOnReach };
    const auto        from     = toMesh(at);
    dtPolyRef         ref      = 0;
    travelpath::Point nearest{};
    if (dtStatusFailed(map.query.findNearestPoly(from.data(), reach, &ground, &ref, nearest.data())))
    {
        ref = 0;
    }

    return { ref, nearest };
}

// Ground that leads on to this many square yalms is no boat, balcony, shop counter or patch cut off from the rest of its area.
constexpr float LeadsOnRoom = 1000.0f;

// walls: the area has a collision mesh. Without one it cannot be checked for walls: only short drops there
inline auto mayCross(CZone* PZone, const bool walls, const travelpath::Crossing& crossing) -> bool
{
    if (crossing.kind == travelpath::Crossing::Kind::Hop)
    {
        return true;
    }

    if (!walls)
    {
        return travelpath::flat(crossing.from, crossing.at) <= travelpath::ReachNoWalls;
    }

    return dropClear(PZone, { fromMesh(crossing.from), fromMesh(crossing.at) });
}

inline auto plan(CCharEntity* PChar, const position_t& goal) -> Plan
{
    Plan        out;
    CZone*      PZone = PChar->loc.zone;
    auto* const map   = mapOf(PZone);
    if (!map)
    {
        return out;
    }

    const auto [startRef, startAt] = groundNear(*map, PChar->loc.p);
    const auto [endRef, endAt]     = groundNear(*map, goal);
    if (!startRef || !endRef)
    {
        return out;
    }

    // standing beside the map it steps onto it (canStepOnto); hanging above or below its ground it is put on it
    const position_t start = fromMesh(startAt);
    const float      aside = botnav::horizontalDistanceSquared(PChar->loc.p, start);
    if (aside > 0.75f * 0.75f && !canStepOnto(PZone, PChar->loc.p, start, IgnoreTransparentBarriers::No))
    {
        return out;
    }

    if (std::abs(PChar->loc.p.y - start.y) > 1.5f)
    {
        out.path.push_back(start);
        out.drops.push_back({ PChar->loc.p, start, 0.75f, true });
    }

    const bool walls = dynamic_cast<const NullXiMesh*>(PZone->xiMesh()) == nullptr;
    const auto allow = [&](const travelpath::Crossing& crossing) -> bool
    {
        return mayCross(PZone, walls, crossing);
    };
    const Watchers watchers(PChar, std::numeric_limits<float>::max());
    const auto     search = [&](const travelpath::Ways& ways) -> travelpath::Route
    {
        constexpr float clearance = 0.6f; // (planPath's)
        if (watchers.empty())
        {
            return { travelpath::find(*map->mesh, map->query, ways, startRef, startAt, endRef, endAt, clearance, allow), std::nullopt };
        }

        const travelpath::Danger full = [&](const travelpath::Point& at, const float margin)
        {
            return watchers.of(fromMesh(at), margin, false);
        };
        const travelpath::Danger closer = [&](const travelpath::Point& at, const float margin)
        {
            return watchers.of(fromMesh(at), margin, true);
        };
        return travelpath::findSafe(*map->mesh, map->query, ways, startRef, startAt, endRef, endAt, clearance, allow, full, closer);
    };
    auto route = search(*map->ways);
    if (!route.blocked && !route.path.complete)
    {
        const auto clear = [&](const travelpath::Point& from, const travelpath::Point& to) -> bool
        {
            constexpr float chest = 2.0f;
            const auto      a     = fromMesh(from);
            const auto      b     = fromMesh(to);
            return !PZone->xiMesh()->rayIntersect(Vector3{ a.x, a.y - chest, a.z }, Vector3{ b.x, b.y - chest, b.z }, IgnoreTransparentBarriers::No);
        };
        if (const auto off = travelpath::stepOffPatch(*map->mesh, map->query, *map->ways, startRef, LeadsOnRoom, allow, clear))
        {
            auto ways = *map->ways;
            ways.add(off->from, off->step);
            route = search(ways);
        }
    }

    out.length = route.path.length;
    if (route.blocked || !route.path.complete)
    {
        out.state = "short";
        if (route.path.steep)
        {
            out.state = "steep";
        }

        if (route.blocked)
        {
            out.state     = "blocked";
            out.monster   = watchers.get(*route.blocked).name;
            out.monsterId = watchers.get(*route.blocked).id;
            out.monsterAt = watchers.get(*route.blocked).at;
        }
    }

    position_t before = start;
    for (const auto& step : route.path.steps)
    {
        const position_t at = fromMesh(step.at);
        if (step.across)
        {
            // (a refused last corner is passed within a yalm, so the ledge counts a little further off than a follower's)
            out.drops.push_back({ before, at, 1.1f, step.across == travelpath::Crossing::Kind::Hop });
        }
        else if (out.path.empty() && distance(PChar->loc.p, at) < 0.05f)
        {
            before = at;
            continue;
        }

        out.path.push_back(at);
        before = at;
    }

    if (route.path.complete && !route.blocked)
    {
        out.state = "moving";
        if (out.path.empty())
        {
            out.state = "there";
        }
    }

    return out;
}

} // namespace travel
