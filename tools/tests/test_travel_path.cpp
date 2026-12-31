// The travelling body's path search (travel_path.h) and its way round monsters (travel_avoid.h) on small walking maps built here.
// Build and run: tools\tests\run_cpp_tests.cmd
#undef NDEBUG
#include "../../modules/custom/cpp/travel_avoid.h"

#include <DetourNavMeshBuilder.h>

#include <cassert>
#include <iostream>
#include <memory>

using travelpath::Point;

namespace
{

// a place in the game's own coordinates (y grows downwards)
struct Spot
{
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
};

constexpr float Cell = 5.0f;
constexpr int   Side = 24; // 120 yalms

struct Jump
{
    Point a{};
    Point b{};
};

struct Map
{
    std::unique_ptr<dtNavMesh, decltype(&dtFreeNavMesh)>           mesh{ nullptr, dtFreeNavMesh };
    std::unique_ptr<dtNavMeshQuery, decltype(&dtFreeNavMeshQuery)> query{ nullptr, dtFreeNavMeshQuery };
};

// Squares of 5 yalms: height(x, z) of a square, nothing where there is no ground. Two squares touch where they are level.
template <typename Height>
auto build(Height&& height, const std::vector<Jump>& jumps = {}) -> Map
{
    std::vector<unsigned short> verts;
    std::vector<unsigned short> polys;
    std::vector<unsigned short> flags;
    std::vector<unsigned char>  areas;
    std::vector<int>            index(Side * Side, -1);
    int                         count = 0;
    for (int z = 0; z < Side; ++z)
    {
        for (int x = 0; x < Side; ++x)
        {
            if (height(x, z))
            {
                index[z * Side + x] = count++;
            }
        }
    }

    for (int z = 0; z < Side; ++z)
    {
        for (int x = 0; x < Side; ++x)
        {
            const std::optional<float> y = height(x, z);
            if (!y)
            {
                continue;
            }

            const auto first = static_cast<unsigned short>(verts.size() / 3);
            const auto level = static_cast<unsigned short>((*y + 50.0f) * 10.0f);
            for (const auto& [cx, cz] : { std::pair{ x, z }, std::pair{ x, z + 1 }, std::pair{ x + 1, z + 1 }, std::pair{ x + 1, z } })
            {
                verts.insert(verts.end(), { static_cast<unsigned short>(cx * 50), level, static_cast<unsigned short>(cz * 50) });
            }

            const auto beside = [&](const int nx, const int nz) -> unsigned short
            {
                if (nx < 0 || nz < 0 || nx >= Side || nz >= Side || index[nz * Side + nx] < 0 || std::abs(*height(nx, nz) - *y) > 0.01f)
                {
                    return 0xffff;
                }

                return static_cast<unsigned short>(index[nz * Side + nx]);
            };
            for (unsigned short v = 0; v < 4; ++v)
            {
                polys.push_back(static_cast<unsigned short>(first + v));
            }

            polys.insert(polys.end(), { beside(x - 1, z), beside(x, z + 1), beside(x + 1, z), beside(x, z - 1) });
            flags.push_back(1);
            areas.push_back(0);
        }
    }

    std::vector<float>          linkVerts;
    std::vector<float>          linkRadius(jumps.size(), 0.6f);
    std::vector<unsigned short> linkFlags(jumps.size(), travelpath::JumpFlag);
    std::vector<unsigned char>  linkAreas(jumps.size(), 0);
    std::vector<unsigned char>  linkDirs(jumps.size(), DT_OFFMESH_CON_BIDIR);
    std::vector<unsigned int>   linkIds(jumps.size(), 0);
    for (const auto& jump : jumps)
    {
        linkVerts.insert(linkVerts.end(), jump.a.begin(), jump.a.end());
        linkVerts.insert(linkVerts.end(), jump.b.begin(), jump.b.end());
    }

    dtNavMeshCreateParams params{};
    params.verts            = verts.data();
    params.vertCount        = static_cast<int>(verts.size() / 3);
    params.polys            = polys.data();
    params.polyFlags        = flags.data();
    params.polyAreas        = areas.data();
    params.polyCount        = count;
    params.nvp              = 4;
    params.offMeshConVerts  = linkVerts.data();
    params.offMeshConRad    = linkRadius.data();
    params.offMeshConFlags  = linkFlags.data();
    params.offMeshConAreas  = linkAreas.data();
    params.offMeshConDir    = linkDirs.data();
    params.offMeshConUserID = linkIds.data();
    params.offMeshConCount  = static_cast<int>(jumps.size());
    params.bmin[1]          = -50.0f;
    params.bmax[0]          = Side * Cell;
    params.bmax[1]          = 50.0f;
    params.bmax[2]          = Side * Cell;
    params.walkableHeight   = 2.0f;
    params.walkableClimb    = 0.5f;
    params.cs               = 0.1f;
    params.ch               = 0.1f;
    params.buildBvTree      = true;

    unsigned char* data = nullptr;
    int            size = 0;
    assert(dtCreateNavMeshData(&params, &data, &size));
    Map map;
    map.mesh.reset(dtAllocNavMesh());
    assert(dtStatusSucceed(map.mesh->init(data, size, DT_TILE_FREE_DATA)));
    map.query.reset(dtAllocNavMeshQuery());
    assert(dtStatusSucceed(map.query->init(map.mesh.get(), 2048)));
    return map;
}

struct Monster
{
    Point at{};
    float radius = 0.0f;
};

auto dangerOf(const std::vector<Monster>& monsters) -> travelpath::Danger
{
    return [monsters](const Point& at, const float margin) -> std::optional<std::size_t>
    {
        for (std::size_t i = 0; i < monsters.size(); ++i)
        {
            if (travelpath::flat(monsters[i].at, at) < monsters[i].radius + margin)
            {
                return i;
            }
        }

        return std::nullopt;
    };
}

const travelpath::Allow anyJump = [](const travelpath::Crossing&)
{
    return true;
};

auto go(const Map& map, const Point& from, const Point& to, const std::vector<Monster>& monsters = {}, const travelpath::Fixes& fixes = {}, const travelpath::Allow& allow = anyJump) -> travelpath::Route
{
    const travelpath::Ways ways(*map.mesh, *map.query, fixes, 1.4f);
    const auto             start = travelpath::groundAt(*map.query, from);
    const auto             end   = travelpath::groundAt(*map.query, to);
    assert(start.ref && end.ref);
    if (monsters.empty())
    {
        return { travelpath::find(*map.mesh, *map.query, ways, start.ref, start.at, end.ref, end.at, 0.6f, allow), std::nullopt };
    }

    // (one whose reach it stands in counts only up to there: it walks out of it)
    auto less = monsters;
    for (auto& monster : less)
    {
        const float away = travelpath::flat(monster.at, from);
        if (away < monster.radius)
        {
            monster.radius = std::max(0.0f, away - 0.5f);
        }
    }

    return travelpath::findSafe(*map.mesh, *map.query, ways, start.ref, start.at, end.ref, end.at, 0.6f, allow, dangerOf(monsters), dangerOf(less));
}

// how near to a monster's reach the walk comes (below 0: seen)
auto nearest(const travelpath::Route& route, Point from, const std::vector<Monster>& monsters) -> float
{
    float least = 1000.0f;
    for (const auto& step : route.path.steps)
    {
        for (int i = 0; i <= 50; ++i)
        {
            const float f = static_cast<float>(i) / 50.0f;
            const Point at{ from[0] + (step.at[0] - from[0]) * f, 0.0f, from[2] + (step.at[2] - from[2]) * f };
            for (const auto& monster : monsters)
            {
                least = std::min(least, travelpath::flat(monster.at, at) - monster.radius);
            }
        }

        from = step.at;
    }

    return least;
}

// every border from west to east over the middle (x = 60) of the rows z0 to z1, barred
void bar(const Map& map, travelpath::Ways& ways, const float z0, const float z1, const float length)
{
    const dtNavMesh& mesh   = *map.mesh;
    const auto       middle = [&](const dtPolyRef ref) -> Point
    {
        const dtMeshTile* tile = nullptr;
        const dtPoly*     poly = nullptr;
        assert(dtStatusSucceed(mesh.getTileAndPolyByRef(ref, &tile, &poly)));
        Point out{};
        dtVlerp(out.data(), &tile->verts[poly->verts[0] * 3], &tile->verts[poly->verts[2] * 3], 0.5f);
        return out;
    };
    const dtMeshTile* tile = mesh.getTile(0);
    for (int i = 0; i < tile->header->polyCount; ++i)
    {
        const auto ref = mesh.getPolyRefBase(tile) | static_cast<dtPolyRef>(i);
        const auto at  = middle(ref);
        if (at[0] > 60.0f || at[0] < 55.0f || at[2] < z0 || at[2] > z1)
        {
            continue;
        }

        for (unsigned int link = tile->polys[i].firstLink; link != DT_NULL_LINK; link = tile->links[link].next)
        {
            if (middle(tile->links[link].ref)[0] > 60.0f)
            {
                ways.bar(ref, tile->links[link].ref, length);
            }
        }
    }
}

auto endOf(const travelpath::Route& route) -> Point
{
    assert(!route.path.steps.empty());
    return route.path.steps.back().at;
}

} // namespace

auto main() -> int
{
    const Point west{ 5, 0, 62 };
    const Point east{ 115, 0, 62 };
    const auto  field = [](int, int) -> std::optional<float>
    {
        return 0.0f;
    };
    // two halls, 15 yalms wide in the south and 25 in the north, between two rooms
    const auto halls = [](const int x, const int z) -> std::optional<float>
    {
        if (x < 4 || x >= Side - 4 || (z >= 2 && z < 5) || (z >= 15 && z < 20))
        {
            return 0.0f;
        }

        return std::nullopt;
    };

    {
        const auto map   = build(field);
        const auto plain = go(map, west, east);
        assert(plain.path.complete && std::abs(plain.path.length - 110.0f) < 1.0f);
        const std::vector<Monster> one{ { { 60, 0, 62 }, 15 } };
        const auto                 round = go(map, west, east, one);
        assert(round.path.complete && !round.blocked && nearest(round, west, one) >= -0.1f && round.path.length < 135.0f);
        std::cout << "PASS an open field: straight, and round a monster in the middle\n";

        const std::vector<Monster> wall{ { { 60, 0, 20 }, 22 }, { { 60, 0, 60 }, 22 }, { { 60, 0, 100 }, 22 } };
        const auto                 held = go(map, west, east, wall);
        assert(held.blocked && !held.path.complete);
        if (!held.path.steps.empty())
        {
            assert(nearest(held, west, wall) >= -0.1f);
            assert(!dangerOf(wall)(endOf(held), travelpath::CalmMargin - 0.5f));
        }

        std::cout << "PASS monsters from side to side: which one, and it waits at a calm place before them\n";

        const std::vector<Monster> near{ { { 12, 0, 62 }, 12 } };
        const auto                 out = go(map, west, east, near);
        assert(out.path.complete && !out.blocked && travelpath::flat(endOf(out), east) < 0.5f);
        std::cout << "PASS it stands in a monster's reach: out of it, and on\n";

        const std::vector<Monster> there{ { { 112, 0, 62 }, 12 } };
        assert(go(map, west, east, there).blocked == 0u);
        std::cout << "PASS the goal is in a monster's reach: blocked by that one\n";
    }
    {
        // (a hall's width from it: seen from there, but no calm place to wait)
        const auto                 map = build(field);
        const std::vector<Monster> all{ { { 12, 0, 62 }, 5 }, { { 60, 0, 20 }, 22 }, { { 60, 0, 60 }, 22 }, { { 60, 0, 100 }, 22 } };
        const auto                 back = go(map, west, east, all);
        assert(back.blocked && !back.path.steps.empty() && !dangerOf(all)(endOf(back), travelpath::CalmMargin - 0.5f));
        std::cout << "PASS no way on, and one near where it stands: it waits further off\n";
    }
    {
        const auto map = build(halls);
        assert(go(map, west, east).path.complete);
        const std::vector<Monster> north{ { { 60, 0, 87 }, 16 } };
        const auto                 south = go(map, { 5, 0, 87 }, { 115, 0, 87 }, north);
        assert(south.path.complete && !south.blocked && nearest(south, { 5, 0, 87 }, north) >= -0.1f && south.path.length > 180.0f);
        std::cout << "PASS a monster fills one hall: by the other one\n";

        const std::vector<Monster> both{ { { 60, 0, 87 }, 16 }, { { 60, 0, 17 }, 12 } };
        const auto                 none = go(map, { 5, 0, 87 }, { 115, 0, 87 }, both);
        assert(none.blocked && !none.path.complete);
        std::cout << "PASS both halls filled: blocked\n";

        travelpath::Fixes door;
        door.closed.push_back({ { 60, 0, 87 }, 14 });
        const auto shut = go(map, { 5, 0, 87 }, { 115, 0, 87 }, {}, door);
        assert(shut.path.complete && shut.path.length > 180.0f);
        std::cout << "PASS a door in one hall: by the other one\n";
    }
    {
        // ground a player does not get over
        const auto       map = build(halls);
        travelpath::Ways ways(*map.mesh, *map.query, {}, 1.4f);
        const auto       from = [&](const Point& at, const Point& to, const std::vector<Monster>& monsters) -> travelpath::Path
        {
            const auto start = travelpath::groundAt(*map.query, at);
            const auto end   = travelpath::groundAt(*map.query, to);
            if (monsters.empty())
            {
                return travelpath::find(*map.mesh, *map.query, ways, start.ref, start.at, end.ref, end.at, 0.6f, anyJump);
            }

            return travelpath::findSafe(*map.mesh, *map.query, ways, start.ref, start.at, end.ref, end.at, 0.6f, anyJump, dangerOf(monsters), dangerOf(monsters)).path;
        };
        const auto north = [](const travelpath::Path& path) -> bool
        {
            return std::any_of(path.steps.begin(), path.steps.end(), [](const auto& step)
                               {
                                   return step.at[2] >= 74.0f;
                               });
        };
        assert(north(from(west, east, {})));
        bar(map, ways, 74, 101, travelpath::RoundLength);
        const auto round = from(west, east, {});
        assert(round.complete && !round.steep && !north(round));
        std::cout << "PASS a bank with a way round it: by the other hall\n";

        bar(map, ways, 0, 101, travelpath::SteepLength);
        const std::vector<Monster> far{ { { 5, 0, 5 }, 3 } };
        for (const auto& monsters : { std::vector<Monster>{}, far })
        {
            const auto foot = from(west, east, monsters);
            assert(!foot.complete && foot.steep && !foot.steps.empty());
            const auto end = foot.steps.back().at;
            assert(end[0] < 59.9f && end[0] > 59.0f);
            const auto again = from(end, east, monsters);
            assert(!again.complete && again.steep && (again.steps.empty() || again.steps.back().at[0] < 59.9f));
        }

        assert(from(east, west, {}).complete);
        // (the hall's far end is walled off as well: down there nothing is gained, so it stays above)
        travelpath::Fixes wall;
        wall.closed.push_back({ { 5, 0, 62 }, 30 });
        travelpath::Ways other(*map.mesh, *map.query, wall, 1.4f);
        bar(map, other, 0, 101, travelpath::SteepLength);
        const auto above = travelpath::groundAt(*map.query, east);
        const auto goal  = travelpath::groundAt(*map.query, west);
        const auto stays = travelpath::find(*map.mesh, *map.query, other, above.ref, above.at, goal.ref, goal.at, 0.6f, anyJump);
        assert(!stays.complete && !stays.steps.empty() && stays.steps.back().at[0] > 60.0f);
        assert(!travelpath::leadsOn(*map.mesh, ways, travelpath::groundAt(*map.query, west).ref, 5000.0f, anyJump));
        assert(travelpath::leadsOn(*map.mesh, ways, travelpath::groundAt(*map.query, east).ref, 5000.0f, anyJump));
        std::cout << "PASS a cliff right across: to its foot, never over it at the next try either, and down it from above\n";
    }
    {
        // the west lies 4 yalms higher; one ledge link; in between nothing (a gap of 5 yalms, so no seam)
        const auto cliff = [](const int x, int) -> std::optional<float>
        {
            if (x < 12)
            {
                return 4.0f;
            }

            return 0.0f;
        };
        const Point high{ 5, 4, 62 };
        const auto  map  = build(cliff, { { { 59, 4, 62 }, { 61, 0, 62 } } });
        const auto  down = go(map, high, east);
        assert(down.path.complete);
        assert(std::count_if(down.path.steps.begin(), down.path.steps.end(), [](const auto& step)
                             {
                                 return step.across == travelpath::Crossing::Kind::Jump;
                             }) == 1);
        assert(!go(map, east, high).path.complete);
        assert(!go(map, high, east, {}, {}, [](const travelpath::Crossing&)
                   {
                       return false;
                   })
                    .path.complete);
        std::cout << "PASS a ledge: down it, never up it, nor through a wall\n";

        travelpath::Fixes stairs;
        stairs.open.push_back({ { 59, 4, 62 }, { 61, 0, 62 } });
        assert(go(map, east, high, {}, stairs).path.complete);
        travelpath::Fixes wrong;
        wrong.blocked.push_back({ { 59, 4, 62 }, { 61, 0, 62 } });
        assert(!go(map, high, east, {}, wrong).path.complete);
        std::cout << "PASS the reviewed fixes: stairs both ways, a wrong link none\n";
    }
    {
        // two islands 10 yalms apart
        const auto islands = [](const int x, int) -> std::optional<float>
        {
            if (x == 12 || x == 13)
            {
                return std::nullopt;
            }

            return 0.0f;
        };
        const auto map = build(islands);
        assert(!go(map, west, east).path.complete);
        travelpath::Fixes bridge;
        bridge.links.push_back({ { 59, 0, 62 }, { 71, 0, 62 }, false });
        assert(go(map, west, east, {}, bridge).path.complete);
        assert(!go(map, east, west, {}, bridge).path.complete);
        std::cout << "PASS a one-way link of the fixes: one way\n";
    }
    {
        // a step 1 yalm up, then a second one the walking map does not join to it
        const auto steps = [](const int x, int) -> std::optional<float>
        {
            if (x < 12)
            {
                return 0.0f;
            }

            if (x == 12)
            {
                return 1.0f;
            }

            return 2.0f;
        };
        const auto        map = build(steps);
        const Point       step{ 62, 1, 62 };
        const Point       above{ 100, 2, 62 };
        travelpath::Fixes loose;
        loose.links.push_back({ { 30, 0, 62 }, { 64.5f, 1, 62 }, false });
        assert(go(map, west, above, {}, loose).path.complete); // everything within a yalm of its end
        travelpath::Fixes hop;
        hop.links.push_back({ { 30, 0, 62 }, { 64.5f, 1, 62 }, false, true });
        assert(go(map, west, step, {}, hop).path.complete);
        assert(!go(map, west, above, {}, hop).path.complete);
        assert(!go(map, step, west, {}, hop).path.complete);
        std::cout << "PASS a hop: one way, to the ground at its end and none beside it\n";
    }
    {
        // a deck of 5 x 5 yalms cut off from a hall: no way leads off it, unless a link does
        const auto deck = [](const int x, const int z) -> std::optional<float>
        {
            if (x == 1 || (x == 0 && z != 0))
            {
                return std::nullopt;
            }

            return 0.0f;
        };
        const auto all = [](const travelpath::Crossing&)
        {
            return true;
        };
        const Point on{ 2, 0, 2 };
        const auto  leads = [&](const Map& map, const Point& at, const travelpath::Fixes& fixes) -> bool
        {
            const travelpath::Ways ways(*map.mesh, *map.query, fixes, 1.5f);
            dtQueryFilter          filter;
            constexpr float        reach[3] = { 1, 2, 1 };
            dtPolyRef              ref      = 0;
            map.query->findNearestPoly(at.data(), reach, &filter, &ref, nullptr);
            assert(ref);
            return travelpath::leadsOn(*map.mesh, ways, ref, 1000.0f, all);
        };
        const auto map = build(deck);
        assert(!leads(map, on, {}));
        assert(leads(map, east, {}));
        travelpath::Fixes plank;
        plank.links.push_back({ { 4, 0, 2 }, { 11, 0, 2 }, true });
        assert(leads(map, on, plank));
        std::cout << "PASS a deck cut off from the rest leads nowhere, with a plank it does\n";
    }
    {
        // a patch one yalm above a hall it is not joined to: a body on it steps down, where nothing stands in between if it can
        const auto patch = [](const int x, const int z) -> std::optional<float>
        {
            if (x < 2 && z < 2)
            {
                return 1.0f;
            }

            return 0.0f;
        };
        const auto map   = build(patch);
        const auto start = travelpath::groundAt(*map.query, { 2, 1, 2 });
        const auto end   = travelpath::groundAt(*map.query, east);
        // (clear only from there on along the patch)
        const auto stepOff = [&](const travelpath::Ways& ways, const dtPolyRef ref, const float clearFrom) -> std::optional<travelpath::StepOff>
        {
            return travelpath::stepOffPatch(*map.mesh, *map.query, ways, ref, 1000.0f, anyJump, [&](const Point& from, const Point&)
                                            {
                                                return from[2] >= clearFrom;
                                            });
        };
        const auto search = [&](const travelpath::Ways& ways) -> travelpath::Path
        {
            return travelpath::find(*map.mesh, *map.query, ways, start.ref, start.at, end.ref, end.at, 0.6f, anyJump);
        };
        for (const float clearFrom : { 0.0f, 9.0f, 100.0f })
        {
            travelpath::Ways ways(*map.mesh, *map.query, {}, 1.4f);
            assert(!search(ways).complete);
            assert(!stepOff(ways, end.ref, clearFrom));
            const auto off = stepOff(ways, start.ref, clearFrom);
            assert(off);
            assert(!search(ways).complete); // (nobody else's way)
            ways.add(off->from, off->step);
            const auto path = search(ways);
            assert(path.complete);
            const auto hop = std::find_if(path.steps.begin(), path.steps.end(), [](const travelpath::Step& step)
                                          {
                                              return step.across.has_value();
                                          });
            assert(hop != path.steps.end() && (clearFrom > 10.0f || hop->at[2] >= clearFrom));
        }

        // half of the patch is a closed door: the other half is a room, and its door is its only way out
        travelpath::Fixes door;
        door.closed.push_back({ { 2, 1, 7 }, 1.0f });
        const travelpath::Ways shut(*map.mesh, *map.query, door, 1.4f);
        assert(shut.closed(travelpath::groundAt(*map.query, { 2, 1, 7 }).ref) && !shut.closed(start.ref));
        assert(!stepOff(shut, start.ref, 0.0f));
        std::cout << "PASS a body on a patch cut off from the rest steps onto the ground beside it, never out of a closed room\n";
    }
    {
        // a pit one yalm deep: no player steps out of it
        const auto pit = [](const int x, const int z) -> std::optional<float>
        {
            if (x < 2 && z < 2)
            {
                return -1.0f;
            }

            return 0.0f;
        };
        const auto             map = build(pit);
        const travelpath::Ways ways(*map.mesh, *map.query, {}, 1.4f);
        const auto             in = travelpath::groundAt(*map.query, { 2, -1, 2 });
        assert(!travelpath::stepOffPatch(*map.mesh, *map.query, ways, in.ref, 1000.0f, anyJump, [](const Point&, const Point&)
                                         {
                                             return true;
                                         }));
        std::cout << "PASS a body in a pit does not step up out of it\n";
    }
    {
        // monsters from the south to a bank no player gets over: the open ground behind it is no way round them
        const auto       map = build(field);
        travelpath::Ways ways(*map.mesh, *map.query, {}, 1.4f);
        const auto       round = [&]() -> travelpath::Route
        {
            const std::vector<Monster> two{ { { 60, 0, 18 }, 18 }, { { 60, 0, 50 }, 16 } };
            const auto                 start = travelpath::groundAt(*map.query, west);
            const auto                 end   = travelpath::groundAt(*map.query, east);
            return travelpath::findSafe(*map.mesh, *map.query, ways, start.ref, start.at, end.ref, end.at, 0.6f, anyJump, dangerOf(two), dangerOf(two));
        };
        assert(!round().blocked);
        bar(map, ways, 64, 125, travelpath::SteepLength);
        assert(round().blocked);
        std::cout << "PASS round a monster, but never over ground no player gets over\n";
    }
    {
        // the west lies 4 yalms higher, with a ledge; nothing leads over the gap in the east
        const auto terrace = [](const int x, int) -> std::optional<float>
        {
            if (x == 20)
            {
                return std::nullopt;
            }

            if (x < 12)
            {
                return 4.0f;
            }

            return 0.0f;
        };
        const Point high{ 5, 4, 62 };
        const auto  map  = build(terrace, { { { 59, 4, 62 }, { 61, 0, 62 } } });
        const auto  far  = go(map, high, { 118, 0, 62 });
        const auto  near = go(map, high, { 107, 0, 62 });
        assert(!far.path.complete && endOf(far)[0] < 60.1f);
        assert(!near.path.complete && endOf(near)[0] > 95.0f);
        travelpath::Fixes stairs;
        stairs.links.push_back({ { 57, 4, 12 }, { 63, 0, 12 }, true });
        const auto back = go(map, high, { 118, 0, 62 }, {}, stairs);
        assert(!back.path.complete && endOf(back)[0] > 95.0f);
        std::cout << "PASS a way that ends far short of the goal jumps off a ledge only where stairs lead back up\n";
    }
    {
        // walking a ledge: at it, towards the landing, and only down (or up a step)
        const travelpath::Drop<Spot> ledge{ { 0, 0, 0 }, { 1, 4, 0 } };
        assert(travelpath::atDrop(Spot{ 0.2f, 0, 0 }, Spot{ 1, 4, 0 }, ledge));
        assert(!travelpath::atDrop(Spot{ -2, 0, 0 }, Spot{ 1, 4, 0 }, ledge));
        assert(!travelpath::atDrop(Spot{ 0, 0, 0 }, Spot{ 5, 4, 0 }, ledge));
        const travelpath::Drop<Spot> up{ { 1, 4, 0 }, { 0, 0, 0 } };
        assert(!travelpath::atDrop(Spot{ 1, 4, 0 }, Spot{ 0, 0, 0 }, up));
        const travelpath::Drop<Spot> step{ { 1, 1, 0 }, { 0, 0, 0 } };
        assert(travelpath::atDrop(Spot{ 1, 1, 0 }, Spot{ 0, 0, 0 }, step));
        std::cout << "PASS it falls only at the ledge, towards the landing, and only down\n";
    }
    {
        // over a bank 4 yalms long: flat, a slope up, then level with the landing
        const auto bank = [](const float x, const float y, const float) -> std::optional<float>
        {
            const float ground = [&]
            {
                if (x < 1.0f)
                {
                    return 0.0f;
                }

                return -std::min(2.0f, (x - 1.0f) * 1.5f);
            }();
            if (ground < y)
            {
                return std::nullopt; // (only what lies below the point)
            }

            return ground;
        };
        const Spot landing{ 4, -2, 0 };
        Spot       at{ 0, 0, 0 };
        int        steps = 0;
        while (at.x < landing.x && steps < 100)
        {
            const Spot before = at;
            at                = travelpath::hopStep(at, landing, 0.25f, bank);
            assert(std::abs(at.x - before.x) <= 0.27f && std::abs(at.y - *bank(at.x, -9.0f, 0)) < 0.01f);
            ++steps;
        }

        assert(at.x == landing.x && at.y == landing.y && steps == 16);

        const auto none = [](const float, const float, const float) -> std::optional<float>
        {
            return std::nullopt;
        };
        const Spot half = travelpath::hopStep(Spot{ 0, 0, 0 }, landing, 2.0f, none);
        assert(std::abs(half.x - 2.0f) < 0.01f && std::abs(half.y + 1.0f) < 0.01f);
        std::cout << "PASS a long hop is walked in steps, on the ground\n";

        // a gap 30 yalms deep under the way over: not down into it
        const auto chasm = [](const float, const float, const float) -> std::optional<float>
        {
            return 30.0f;
        };
        const Spot over = travelpath::hopStep(Spot{ 0, 0, 0 }, Spot{ 4, 0, 0 }, 0.5f, chasm);
        assert(std::abs(over.x - 0.5f) < 0.01f && std::abs(over.y) < 0.01f);
        std::cout << "PASS a hop over a deep gap does not go down into it\n";
    }
    {
        // a square whose height the map builder never set lies on the straight way: round it
        const auto map  = build(field);
        const auto spot = travelpath::groundAt(*map.query, { 62.5f, 0, 62.5f });
        assert(spot.ref);
        const dtMeshTile* tile = nullptr;
        const dtPoly*     poly = nullptr;
        assert(dtStatusSucceed(map.mesh->getTileAndPolyByRef(spot.ref, &tile, &poly)));
        std::array<float, 3> unset{ 62.5f, 13107, 62.5f };
        auto&                changed = *const_cast<dtMeshTile*>(tile);
        auto&                detail  = changed.detailMeshes[poly - tile->polys];
        changed.detailVerts          = unset.data();
        detail.vertBase              = 0;
        detail.vertCount             = 1;
        const travelpath::Ways ways(*map.mesh, *map.query, {}, 1.4f);
        const auto             start = travelpath::groundAt(*map.query, { 20, 0, 62 });
        const auto             end   = travelpath::groundAt(*map.query, { 100, 0, 62 });
        const auto             way   = travelpath::find(*map.mesh, *map.query, ways, start.ref, start.at, end.ref, end.at, 0.6f, anyJump);
        assert(ways.closed(spot.ref) && way.complete && way.length > 80.05f && way.length < 90.0f);
        // one that stands on it gets off
        const auto off = travelpath::find(*map.mesh, *map.query, ways, spot.ref, { 62.5f, 0, 62.5f }, end.ref, end.at, 0.6f, anyJump);
        assert(off.complete);
        std::cout << "PASS ground whose height was never set is walked round\n";
    }
    {
        // the shortest way is taken as it is when nothing dangerous lies on it
        const auto                 map = build(field);
        const std::vector<Monster> aside{ { { 60, 0, 100 }, 15 } };
        int                        asked = 0;
        const auto                 seen  = dangerOf(aside);
        const travelpath::Danger   count = [&](const Point& at, const float margin)
        {
            ++asked;
            return seen(at, margin);
        };
        const travelpath::Ways ways(*map.mesh, *map.query, {}, 1.4f);
        const auto             start = travelpath::groundAt(*map.query, west);
        const auto             end   = travelpath::groundAt(*map.query, east);
        const auto             safe  = travelpath::findSafe(*map.mesh, *map.query, ways, start.ref, start.at, end.ref, end.at, 0.6f, anyJump, count, count);
        const auto             plain = go(map, west, east);
        assert(safe.path.complete && !safe.blocked && std::abs(safe.path.length - plain.path.length) < 0.01f);
        assert(asked < 150);
        std::cout << "PASS nothing dangerous on the shortest way: that way, with danger looked for on it only\n";
    }
    return 0;
}
