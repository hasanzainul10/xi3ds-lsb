#pragma once

// The path of a body that travels: from where it stands to any place in its area a player can walk to.
//
// The server's own search (DetourNavMesh::findPath) is made for monsters: it stops after 2,048 polygons looked at and 512
// on the way, and takes a jump link in both directions. A long cave needs more, and a player cannot climb a ledge. Here:
//   * a search with room for the whole area
//   * a jump link goes down (or up a step of at most `climb`), never up a ledge, and never where allow() refuses it (a wall)
//   * the reviewed fixes of the walking map (travel_links.lua, the ones the route table was made with), and the tile seams
//     Detour left open, are ways too
//   * each stretch between two crossings is pulled straight as the server does (pathinset), so corners keep off the walls
// Needs only Detour, so the offline replay runs the same code. Points are in Detour's space (y up, z flipped).

#include "bot_navigation.h"
#include "map/navmesh/path_inset.h"

#include <DetourCommon.h>
#include <DetourNavMesh.h>
#include <DetourNavMeshQuery.h>

#include <algorithm>
#include <array>
#include <bit>
#include <cmath>
#include <cstdint>
#include <functional>
#include <limits>
#include <map>
#include <optional>
#include <queue>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace travelpath
{

using Point = std::array<float, 3>;

constexpr unsigned short JumpFlag      = 0x08; // (detour_navmesh.cpp flagLinks)
constexpr unsigned short DisabledFlag  = 0x10;
constexpr float          SeamGap       = 0.75f; // an open tile border is joined to one this close (navpath.cpp kSeamGap)
constexpr float          ClimbUp       = 1.4f;  // a jump link rising at most this is a step a player walks up (gen_travel_mesh.py CLIMB_UP)
constexpr float          MaxFall       = 10.0f; // more than any jump link of the shipped walking maps; a fall hurts no one in this game
constexpr float          MaxReach      = 4.5f;  // across, from the ledge to the landing (as above)
constexpr float          ReachNoWalls  = 1.5f;  // an area with no collision mesh cannot be checked for walls: only short drops
constexpr std::size_t    MaxNodes      = 65536; // more than the polygons of any area
constexpr int            MaxPullPoints = 2048;
constexpr float          RoundLength   = 60.0f;   // a border a player only gets over by walking round it counts as this many yalms
constexpr float          SteepLength   = 5000.0f; // one no player gets over: no way at all
constexpr float          FootInside    = 0.4f;    // a way that ends before one ends this far inside its last ground

// What the walking map has wrong in one area (travel_links.lua), in Detour's space.
struct Fixes
{
    struct Link
    {
        Point a{};
        Point b{};
        bool  both  = false;
        bool  exact = false; // a hop: the one polygon nearest to each end, never those around it
    };

    struct Ball
    {
        Point at{};
        float radius = 0.0f;
    };

    std::vector<Link>                    links;   // bridge (both ways), oneway and hop
    std::vector<std::pair<Point, Point>> blocked; // jump links that are no way
    std::vector<std::pair<Point, Point>> open;    // jump links that are stairs, walked both ways
    std::vector<Ball>                    closed;  // doors: their polygons are no ground to walk over
};

struct Crossing
{
    enum class Kind
    {
        Jump, // a jump link of the walking map
        Hop,  // a fix or a tile seam: no ledge, a place the map is cut
    };

    Kind      kind = Kind::Jump;
    dtPolyRef to   = 0;
    Point     from{};
    Point     at{};
    float     extra = 0.0f; // yalms it counts more than it is long (RoundLength, SteepLength)
};

inline auto flat(const Point& a, const Point& b) -> float
{
    return dtVdist2D(a.data(), b.data());
}

inline auto closeTo(const Point& a, const Point& b) -> bool
{
    return dtVdist(a.data(), b.data()) <= 0.3f;
}

// Which walking map this is: a sum over its polygons' corners.
inline auto printOf(const dtNavMesh& mesh) -> std::uint32_t
{
    std::uint32_t sum = 2166136261U;
    for (int i = 0; i < mesh.getMaxTiles(); ++i)
    {
        const dtMeshTile* tile = mesh.getTile(i);
        if (!tile || !tile->header)
        {
            continue;
        }

        for (int v = 0; v < tile->header->vertCount * 3; ++v)
        {
            sum = (sum ^ std::bit_cast<std::uint32_t>(tile->verts[v])) * 16777619U;
        }
    }

    return sum;
}

// The area's ways that are not a shared polygon edge, found once.
class Ways
{
    std::unordered_map<dtPolyRef, std::vector<Crossing>> from_;
    std::unordered_set<dtPolyRef>                        closed_;
    std::map<std::pair<dtPolyRef, dtPolyRef>, float>     steep_;

    static auto groundNear(const dtNavMeshQuery& query, const Point& at, const bool nearest) -> std::vector<std::pair<dtPolyRef, Point>>
    {
        constexpr float extents[3] = { 1.0f, 1.5f, 1.0f };
        dtQueryFilter   filter;
        filter.setExcludeFlags(DisabledFlag | JumpFlag);
        if (nearest)
        {
            dtPolyRef poly = 0;
            Point     closest{};
            if (dtStatusFailed(query.findNearestPoly(at.data(), extents, &filter, &poly, closest.data())) || poly == 0)
            {
                return {};
            }

            return { { poly, closest } };
        }

        std::array<dtPolyRef, 64> polys{};
        int                       count = 0;
        query.queryPolygons(at.data(), extents, &filter, polys.data(), &count, static_cast<int>(polys.size()));
        std::vector<std::pair<dtPolyRef, Point>> out;
        for (int i = 0; i < count; ++i)
        {
            Point closest{};
            if (dtStatusSucceed(query.closestPointOnPoly(polys[i], at.data(), closest.data(), nullptr)) &&
                std::abs(closest[0] - at[0]) <= extents[0] && std::abs(closest[1] - at[1]) <= extents[1] && std::abs(closest[2] - at[2]) <= extents[2])
            {
                out.emplace_back(polys[i], closest);
            }
        }

        return out;
    }

    void addJumps(const dtNavMesh& mesh, const Fixes& fixes, const float climb)
    {
        const auto listed = [](const std::vector<std::pair<Point, Point>>& list, const Point& a, const Point& b) -> bool
        {
            return std::any_of(list.begin(), list.end(), [&](const auto& link)
                               {
                                   return (closeTo(link.first, a) && closeTo(link.second, b)) || (closeTo(link.first, b) && closeTo(link.second, a));
                               });
        };

        for (int i = 0; i < mesh.getMaxTiles(); ++i)
        {
            const dtMeshTile* tile = mesh.getTile(i);
            if (!tile || !tile->header)
            {
                continue;
            }

            for (int c = 0; c < tile->header->offMeshConCount; ++c)
            {
                const unsigned int index = tile->offMeshCons[c].poly;
                const dtPoly&      poly  = tile->polys[index];
                if (poly.flags & DisabledFlag)
                {
                    continue;
                }

                std::array<Point, 2> ends{};
                dtVcopy(ends[0].data(), &tile->verts[poly.verts[0] * 3]);
                dtVcopy(ends[1].data(), &tile->verts[poly.verts[1] * 3]);
                if (listed(fixes.blocked, ends[0], ends[1]))
                {
                    continue;
                }

                const bool                            stairs = listed(fixes.open, ends[0], ends[1]);
                std::array<std::vector<dtPolyRef>, 2> ground;
                for (unsigned int link = poly.firstLink; link != DT_NULL_LINK; link = tile->links[link].next)
                {
                    if (tile->links[link].edge < 2)
                    {
                        ground[tile->links[link].edge].push_back(tile->links[link].ref);
                    }
                }

                for (int side = 0; side < 2; ++side)
                {
                    const Point& top  = ends[side];
                    const Point& foot = ends[1 - side];
                    const float  fall = top[1] - foot[1];
                    if (!stairs && (fall < -climb || fall > MaxFall || flat(top, foot) > MaxReach))
                    {
                        continue;
                    }

                    const auto kind = [&]
                    {
                        if (stairs)
                        {
                            return Crossing::Kind::Hop;
                        }

                        return Crossing::Kind::Jump;
                    }();
                    for (const auto start : ground[side])
                    {
                        for (const auto end : ground[1 - side])
                        {
                            from_[start].push_back({ kind, end, top, foot });
                        }
                    }
                }
            }
        }
    }

    void addLinks(const dtNavMeshQuery& query, const Fixes& fixes)
    {
        for (const auto& link : fixes.links)
        {
            for (const auto& [a, atA] : groundNear(query, link.a, link.exact))
            {
                for (const auto& [b, atB] : groundNear(query, link.b, link.exact))
                {
                    if (a == b)
                    {
                        continue;
                    }

                    from_[a].push_back({ Crossing::Kind::Hop, b, atA, atB });
                    if (link.both)
                    {
                        from_[b].push_back({ Crossing::Kind::Hop, a, atB, atA });
                    }
                }
            }
        }
    }

    // Tile borders with nothing linked, next to an open border of another tile: a surface the map cut in two.
    void addSeams(const dtNavMesh& mesh)
    {
        struct Edge
        {
            const dtMeshTile* tile;
            dtPolyRef         ref;
            Point             a;
            Point             b;
        };

        std::vector<Edge> open;
        for (int i = 0; i < mesh.getMaxTiles(); ++i)
        {
            const dtMeshTile* tile = mesh.getTile(i);
            if (!tile || !tile->header)
            {
                continue;
            }

            for (int p = 0; p < tile->header->polyCount; ++p)
            {
                const dtPoly& poly = tile->polys[p];
                if (poly.getType() != DT_POLYTYPE_GROUND)
                {
                    continue;
                }

                for (int e = 0; e < poly.vertCount; ++e)
                {
                    if (!(poly.neis[e] & DT_EXT_LINK))
                    {
                        continue;
                    }

                    bool linked = false;
                    for (unsigned int link = poly.firstLink; link != DT_NULL_LINK; link = tile->links[link].next)
                    {
                        linked = linked || tile->links[link].edge == e;
                    }

                    if (!linked)
                    {
                        Edge edge{ tile, mesh.getPolyRefBase(tile) | static_cast<dtPolyRef>(p), {}, {} };
                        dtVcopy(edge.a.data(), &tile->verts[poly.verts[e] * 3]);
                        dtVcopy(edge.b.data(), &tile->verts[poly.verts[(e + 1) % poly.vertCount] * 3]);
                        open.push_back(edge);
                    }
                }
            }
        }

        constexpr float                                         cell = 8.0f;
        std::map<std::pair<int, int>, std::vector<std::size_t>> grid;
        const auto                                              cellOf = [&](const Edge& edge)
        {
            return std::make_pair(static_cast<int>(std::floor((edge.a[0] + edge.b[0]) * 0.5f / cell)), static_cast<int>(std::floor((edge.a[2] + edge.b[2]) * 0.5f / cell)));
        };

        for (std::size_t i = 0; i < open.size(); ++i)
        {
            grid[cellOf(open[i])].push_back(i);
        }

        // the closest point of segment ab to p
        const auto onSegment = [](const Point& a, const Point& b, const Point& p) -> Point
        {
            float t = 0.0f;
            dtDistancePtSegSqr2D(p.data(), a.data(), b.data(), t);
            Point out{};
            dtVlerp(out.data(), a.data(), b.data(), t);
            return out;
        };

        for (std::size_t i = 0; i < open.size(); ++i)
        {
            const auto& edge = open[i];
            const auto  home = cellOf(edge);
            for (int dx = -2; dx <= 2; ++dx)
            {
                for (int dz = -2; dz <= 2; ++dz)
                {
                    const auto found = grid.find({ home.first + dx, home.second + dz });
                    if (found == grid.end())
                    {
                        continue;
                    }

                    for (const auto k : found->second)
                    {
                        const auto& other = open[k];
                        if (other.tile == edge.tile)
                        {
                            continue;
                        }

                        // where the two edges come closest: at an end or the middle of one of them
                        Point here{};
                        Point there{};
                        float gap = std::numeric_limits<float>::max();
                        for (const float t : { 0.0f, 0.5f, 1.0f })
                        {
                            Point mine{};
                            Point theirs{};
                            dtVlerp(mine.data(), edge.a.data(), edge.b.data(), t);
                            dtVlerp(theirs.data(), other.a.data(), other.b.data(), t);
                            const Point across = onSegment(other.a, other.b, mine);
                            const Point back   = onSegment(edge.a, edge.b, theirs);
                            if (const float d = dtVdist(mine.data(), across.data()); d < gap)
                            {
                                gap   = d;
                                here  = mine;
                                there = across;
                            }

                            if (const float d = dtVdist(back.data(), theirs.data()); d < gap)
                            {
                                gap   = d;
                                here  = back;
                                there = theirs;
                            }
                        }

                        if (gap <= SeamGap)
                        {
                            from_[edge.ref].push_back({ Crossing::Kind::Hop, other.ref, here, there });
                        }
                    }
                }
            }
        }
    }

    // Ground whose height the map builder never set (Recast's 0xffff, 13,107 yalms up; 59 polygons in all areas): the server
    // refuses every step onto it, so a walk goes round it.
    void closeUnset(const dtNavMesh& mesh)
    {
        constexpr float unset = 1000.0f;
        for (int i = 0; i < mesh.getMaxTiles(); ++i)
        {
            const dtMeshTile* tile = mesh.getTile(i);
            if (!tile || !tile->header || !tile->detailMeshes)
            {
                continue;
            }

            for (int p = 0; p < tile->header->polyCount; ++p)
            {
                const dtPoly& poly = tile->polys[p];
                if (poly.getType() != DT_POLYTYPE_GROUND)
                {
                    continue;
                }

                const dtPolyDetail& detail = tile->detailMeshes[p];
                const float         corner = tile->verts[poly.verts[0] * 3 + 1];
                for (unsigned int d = 0; d < detail.vertCount; ++d)
                {
                    if (tile->detailVerts[(detail.vertBase + d) * 3 + 1] > corner + unset)
                    {
                        closed_.insert(mesh.getPolyRefBase(tile) | static_cast<dtPolyRef>(p));
                        break;
                    }
                }
            }
        }
    }

    void addDoors(const dtNavMesh& mesh, const Fixes& fixes)
    {
        if (fixes.closed.empty())
        {
            return;
        }

        for (int i = 0; i < mesh.getMaxTiles(); ++i)
        {
            const dtMeshTile* tile = mesh.getTile(i);
            if (!tile || !tile->header)
            {
                continue;
            }

            for (int p = 0; p < tile->header->polyCount; ++p)
            {
                const dtPoly& poly = tile->polys[p];
                if (poly.getType() != DT_POLYTYPE_GROUND)
                {
                    continue;
                }

                Point centre{};
                dtCalcPolyCenter(centre.data(), poly.verts, static_cast<int>(poly.vertCount), tile->verts);
                for (const auto& door : fixes.closed)
                {
                    if (dtVdist(centre.data(), door.at.data()) <= door.radius)
                    {
                        closed_.insert(mesh.getPolyRefBase(tile) | static_cast<dtPolyRef>(p));
                    }
                }
            }
        }
    }

public:
    Ways(const dtNavMesh& mesh, const dtNavMeshQuery& query, const Fixes& fixes, const float climb)
    {
        addJumps(mesh, fixes, climb);
        addLinks(query, fixes);
        addSeams(mesh);
        closeUnset(mesh);
        addDoors(mesh, fixes);
    }

    auto from(const dtPolyRef ref) const -> const std::vector<Crossing>*
    {
        const auto it = from_.find(ref);
        if (it == from_.end())
        {
            return nullptr;
        }

        return &it->second;
    }

    auto closed(const dtPolyRef ref) const -> bool
    {
        return closed_.contains(ref);
    }

    void add(const dtPolyRef ref, const Crossing& crossing)
    {
        from_[ref].push_back(crossing);
    }

    // Over their shared border a player gets from this polygon to that one only by a way round (RoundLength) or not at all
    // (SteepLength): too steep, too high a step or too narrow.
    void bar(const dtPolyRef from, const dtPolyRef to, const float length)
    {
        steep_[{ from, to }] = length; // (0: open again)
    }

    // The same of a jump link or a fix between them.
    void barWay(const dtPolyRef from, const dtPolyRef to, const Point& at, const Point& landing, const float length)
    {
        for (auto& crossing : from_[from])
        {
            if (crossing.to == to && closeTo(crossing.from, at) && closeTo(crossing.at, landing))
            {
                crossing.extra = length;
            }
        }
    }

    // a walk from polygon to polygon over ground a closed door or a bar shuts
    auto shuts(const dtPolyRef* polys, const int count) const -> bool
    {
        for (int i = 0; i < count; ++i)
        {
            if (closed(polys[i]) || (i > 0 && steep(polys[i - 1], polys[i]) >= SteepLength))
            {
                return true;
            }
        }

        return false;
    }

    // no way back over this very border, or up this ledge
    auto oneWay(const dtPolyRef from, const dtPolyRef to, const std::optional<Crossing>& across) const -> bool
    {
        if (!across)
        {
            return steep(to, from) >= SteepLength;
        }

        if (across->from[1] - across->at[1] <= ClimbUp)
        {
            return false;
        }

        const auto* back = this->from(to);
        return !back || std::none_of(back->begin(), back->end(), [&](const Crossing& crossing)
                                     {
                                         return crossing.to == from && crossing.extra < SteepLength;
                                     });
    }

    auto steep(const dtPolyRef from, const dtPolyRef to) const -> float
    {
        const auto it = steep_.find({ from, to });
        if (it == steep_.end())
        {
            return 0.0f;
        }

        return it->second;
    }
};

// A path that ends this far short of the goal goes down nothing it cannot come back up: it gained nothing below (as on Al'Taieu's
// sunken floors, or in Port Bastok's canal). Near the goal it does: the player stands on a rock the map leaves out.
constexpr float ShortNear = 15.0f;

struct Step
{
    Point                         at{};
    std::optional<Crossing::Kind> across; // set: from the step before, it is a drop or a hop, not a walk
};

struct Path
{
    std::vector<Step> steps; // (the start is not among them)
    float             length   = 0.0f;
    bool              complete = false; // false: it ends at the reachable place closest to the goal
    bool              steep    = false; // not complete, and it ends at ground no player gets over (SteepLength)
};

using Allow = std::function<bool(const Crossing&)>;

// Walking it: ledges and hops, in the caller's own positions (x, y, z; the game's height grows downwards).
template <typename Position>
struct Drop
{
    Position top;          // the ledge, on the upper ground
    Position landing;      // on the lower ground
    float    from = 0.75f; // taken this close to the ledge
    bool     hop  = false; // no ledge: a place the walking map is cut, crossed up or down
};

// Its next point is the landing of `drop` and it stands at the ledge: the moment to go down.
template <typename Position>
auto atDrop(const Position& at, const Position& next, const Drop<Position>& drop) -> bool
{
    return botnav::horizontalDistanceSquared(next, drop.landing) <= 0.05f * 0.05f && std::abs(next.y - drop.landing.y) <= 0.1f &&
           botnav::horizontalDistanceSquared(at, drop.top) <= drop.from * drop.from && std::abs(at.y - drop.top.y) <= 1.0f &&
           (drop.hop || drop.landing.y - at.y >= -ClimbUp);
}

// A hop longer than this is walked, not made in one step (a slit in the walking map is stepped over; a bank it lacks is not).
inline constexpr float HopStep = 1.5f;

// A floor further than this below the straight way over is the bottom of a gap, not the way: it is stepped over.
inline constexpr float HopSink = 3.0f;

// Where it stands after `step` yalms of the straight way to `to`: on the floor under that point (floor(x, y, z): the first one
// below y, looked for from as high as such a step can climb), or on the line between them where there is none.
template <typename Position, typename Floor>
auto hopStep(const Position& from, const Position& to, const float step, Floor&& floor) -> Position
{
    const float across = std::sqrt(botnav::horizontalDistanceSquared(from, to));
    if (across <= step + 0.01f)
    {
        return to;
    }

    const float part = step / across;
    Position    at   = from;
    at.x += (to.x - from.x) * part;
    at.y += (to.y - from.y) * part;
    at.z += (to.z - from.z) * part;
    if (const std::optional<float> under = floor(at.x, std::min(from.y, at.y) - step * 2.0f - 0.3f, at.z); under && *under - at.y <= HopSink)
    {
        at.y = *under;
    }

    return at;
}

// What a careful search keeps away from (travel_avoid.h).
struct Care
{
    std::function<bool(const Point&)> danger; // dangerous ground: counted as DangerLength yalms and more
    std::unordered_set<dtPolyRef>     closed; // ground it may not use
};

constexpr float DangerLength = 40.0f;

// The ground start leads on to, looked at up to `room` square yalms. allow: a way it may take.
struct Piece
{
    std::unordered_set<dtPolyRef> polys;
    float                         ground = 0.0f;  // square yalms
    bool                          shut   = false; // it ends at a closed door
};

inline auto pieceAt(const dtNavMesh& mesh, const Ways& ways, const dtPolyRef start, const float room, const Allow& allow) -> Piece
{
    Piece                  out{ { start } };
    auto&                  seen   = out.polys;
    auto&                  ground = out.ground;
    std::vector<dtPolyRef> open{ start };
    while (!open.empty())
    {
        const auto ref = open.back();
        open.pop_back();
        const dtMeshTile* tile = nullptr;
        const dtPoly*     poly = nullptr;
        if (dtStatusFailed(mesh.getTileAndPolyByRef(ref, &tile, &poly)))
        {
            continue;
        }

        for (int i = 2; i < poly->vertCount; ++i)
        {
            ground += std::abs(dtTriArea2D(&tile->verts[poly->verts[0] * 3], &tile->verts[poly->verts[i - 1] * 3], &tile->verts[poly->verts[i] * 3])) * 0.5f;
        }

        if (ground >= room)
        {
            return out;
        }

        for (unsigned int link = poly->firstLink; link != DT_NULL_LINK; link = tile->links[link].next)
        {
            const auto        next     = tile->links[link].ref;
            const dtMeshTile* nextTile = nullptr;
            const dtPoly*     nextPoly = nullptr;
            if (dtStatusSucceed(mesh.getTileAndPolyByRef(next, &nextTile, &nextPoly)) && nextPoly->getType() == DT_POLYTYPE_GROUND &&
                (nextPoly->flags & (DisabledFlag | JumpFlag)) == 0 && ways.steep(ref, next) < SteepLength)
            {
                if (ways.closed(next))
                {
                    out.shut = true;
                }
                else if (seen.insert(next).second)
                {
                    open.push_back(next);
                }
            }
        }

        if (const auto* crossings = ways.from(ref))
        {
            for (const auto& crossing : *crossings)
            {
                if (crossing.extra < SteepLength && !ways.closed(crossing.to) && !seen.contains(crossing.to) && allow(crossing))
                {
                    seen.insert(crossing.to);
                    open.push_back(crossing.to);
                }
            }
        }
    }

    return out;
}

// Whether the ground at start leads on to at least `room` square yalms: not a boat, a balcony or a shop counter cut off
// from the rest.
inline auto leadsOn(const dtNavMesh& mesh, const Ways& ways, const dtPolyRef start, const float room, const Allow& allow) -> bool
{
    return pieceAt(mesh, ways, start, room, allow).ground >= room;
}

// The walking map holds thousands of small patches with no way off, though the ground goes on: a body can stand on one. The
// shortest step from the patch at start onto ground that leads on to `room` square yalms: at most StepOver away. One with
// something solid in between (clear(from, to) is false: a market stall) only when there is no other, for a body in there would
// never get out. None from a room behind a closed door. It is a way out for this one body, never a way of the area: add it to
// a copy of its ways.
constexpr float StepOver = 1.5f;
constexpr float StepRise = 0.8f; // ... and this far up: a player's step (0.5) and what the map is out

struct StepOff
{
    dtPolyRef from = 0;
    Crossing  step;
};

inline auto stepOffPatch(const dtNavMesh& mesh, const dtNavMeshQuery& query, const Ways& ways, const dtPolyRef start, const float room, const Allow& allow, const std::function<bool(const Point&, const Point&)>& clear) -> std::optional<StepOff>
{
    const Piece patch = pieceAt(mesh, ways, start, room, allow);
    if (patch.ground >= room || patch.shut)
    {
        return std::nullopt;
    }

    dtQueryFilter filter;
    filter.setExcludeFlags(DisabledFlag | JumpFlag);
    constexpr float                     extents[3] = { StepOver, StepOver, StepOver };
    std::unordered_map<dtPolyRef, bool> leads;
    float                               least = StepOver * 2.0f;
    dtPolyRef                           from  = 0;
    Crossing                            step{ Crossing::Kind::Hop };
    const auto                          look = [&](const dtPolyRef ref, const Point& edge)
    {
        std::array<dtPolyRef, 32> polys{};
        int                       count = 0;
        query.queryPolygons(edge.data(), extents, &filter, polys.data(), &count, static_cast<int>(polys.size()));
        for (int i = 0; i < count; ++i)
        {
            const auto to = polys[i];
            Point      at{};
            if (patch.polys.contains(to) || ways.closed(to) || dtStatusFailed(query.closestPointOnPoly(to, edge.data(), at.data(), nullptr)) ||
                at[1] - edge[1] > StepRise || edge[1] - at[1] > StepOver || ways.steep(ref, to) >= SteepLength || flat(edge, at) > StepOver || flat(edge, at) >= least)
            {
                continue;
            }

            if (!leads.contains(to))
            {
                leads[to] = leadsOn(mesh, ways, to, room, allow);
            }

            if (!leads[to])
            {
                continue;
            }

            float cost = flat(edge, at);
            if (!clear(edge, at))
            {
                cost += StepOver;
            }

            if (cost < least)
            {
                least = cost;
                from  = ref;
                step  = { Crossing::Kind::Hop, to, edge, at };
            }
        }
    };

    for (const auto ref : patch.polys)
    {
        const dtMeshTile* tile = nullptr;
        const dtPoly*     poly = nullptr;
        if (dtStatusFailed(mesh.getTileAndPolyByRef(ref, &tile, &poly)))
        {
            continue;
        }

        for (int i = 0; i < poly->vertCount; ++i)
        {
            const float* a     = &tile->verts[poly->verts[i] * 3];
            const float* b     = &tile->verts[poly->verts[(i + 1) % poly->vertCount] * 3];
            const int    parts = 1 + static_cast<int>(dtVdist(a, b));
            for (int part = 0; part < parts; ++part)
            {
                Point edge{};
                dtVlerp(edge.data(), a, b, static_cast<float>(part) / static_cast<float>(parts));
                look(ref, edge);
            }
        }
    }

    if (!from)
    {
        return std::nullopt;
    }

    return StepOff{ from, step };
}

// A point of this polygon, FootInside yalms nearer its middle (less where it is smaller).
inline auto inside(const dtNavMesh& mesh, const dtNavMeshQuery& query, const dtPolyRef ref, const Point& at) -> Point
{
    const dtMeshTile* tile = nullptr;
    const dtPoly*     poly = nullptr;
    if (dtStatusFailed(mesh.getTileAndPolyByRef(ref, &tile, &poly)))
    {
        return at;
    }

    Point middle{};
    for (int i = 0; i < poly->vertCount; ++i)
    {
        dtVmad(middle.data(), middle.data(), &tile->verts[poly->verts[i] * 3], 1.0f / static_cast<float>(poly->vertCount));
    }

    Point out{};
    dtVlerp(out.data(), at.data(), middle.data(), std::min(0.5f, FootInside / std::max(flat(at, middle), 0.01f)));
    query.getPolyHeight(ref, out.data(), &out[1]);
    return out;
}

// Whether this polygon has a border no player gets over, one way or the other.
inline auto atWall(const dtNavMesh& mesh, const Ways& ways, const dtPolyRef ref) -> bool
{
    const dtMeshTile* tile = nullptr;
    const dtPoly*     poly = nullptr;
    if (dtStatusFailed(mesh.getTileAndPolyByRef(ref, &tile, &poly)))
    {
        return false;
    }

    for (unsigned int link = poly->firstLink; link != DT_NULL_LINK; link = tile->links[link].next)
    {
        const auto next = tile->links[link].ref;
        if (ways.steep(ref, next) >= SteepLength || ways.steep(next, ref) >= SteepLength)
        {
            return true;
        }
    }

    return false;
}

// Does a path that ends short of its goal go down where it cannot come back up?
enum class Descend
{
    Checked, // only near the goal (ShortNear), or where another way leads back
    Never,
    Free,
};

// From start to end, each on a ground polygon (startRef, endRef). Empty steps: it cannot leave its polygon.
inline auto find(const dtNavMesh& mesh, const dtNavMeshQuery& query, const Ways& ways, const dtPolyRef startRef, const Point& start, const dtPolyRef endRef, const Point& end, const float clearance, const Allow& allow, const Care* care = nullptr, const Descend descend = Descend::Checked) -> Path
{
    struct Node
    {
        dtPolyRef               parent = 0;
        Point                   at{};
        float                   cost = 0.0f;
        bool                    done = false;
        std::optional<Crossing> across;
    };

    struct Open
    {
        float     total;
        dtPolyRef ref;
        float     cost;

        auto operator<(const Open& other) const -> bool
        {
            return total > other.total;
        }
    };

    Path                                out;
    std::unordered_map<dtPolyRef, Node> nodes;
    std::priority_queue<Open>           open;
    const auto                          left = [&](const Point& p)
    {
        return dtVdist(p.data(), end.data());
    };

    nodes.reserve(4096);
    nodes[startRef] = { 0, start, 0.0f, false, std::nullopt };
    open.push({ left(start), startRef, 0.0f });
    dtPolyRef best     = startRef;
    float     bestLeft = left(start);

    const auto reach = [&](const dtPolyRef from, const dtPolyRef to, const Point& at, float cost, const std::optional<Crossing>& across)
    {
        if (care && care->closed.contains(to))
        {
            return;
        }

        const auto it = nodes.find(to);
        if (it != nodes.end() && it->second.cost <= cost)
        {
            return;
        }

        if (it == nodes.end() && nodes.size() >= MaxNodes)
        {
            return;
        }

        if (care)
        {
            // (looked at where it goes in and half way there: enough to prefer another corridor)
            const Point& before = nodes[from].at;
            Point        middle{};
            dtVlerp(middle.data(), before.data(), at.data(), 0.5f);
            query.getPolyHeight(from, middle.data(), &middle[1]);
            if (care->danger(at) || care->danger(middle))
            {
                cost += DangerLength + dtVdist(before.data(), at.data()) * 4.0f;
                if (it != nodes.end() && it->second.cost <= cost)
                {
                    return;
                }
            }
        }

        nodes[to] = { from, at, cost, false, across };
        open.push({ cost + left(at), to, cost });
    };

    while (!open.empty())
    {
        const auto top = open.top();
        open.pop();
        auto& node = nodes[top.ref];
        if (node.done || top.cost > node.cost)
        {
            continue;
        }

        node.done             = true;
        const float remaining = left(node.at);
        if (top.ref == endRef)
        {
            best = endRef;
            break;
        }

        if (remaining < bestLeft)
        {
            bestLeft = remaining;
            best     = top.ref;
        }

        const Point       at   = node.at;
        const float       cost = node.cost;
        const dtMeshTile* tile = nullptr;
        const dtPoly*     poly = nullptr;
        if (dtStatusFailed(mesh.getTileAndPolyByRef(top.ref, &tile, &poly)))
        {
            continue;
        }

        for (unsigned int index = poly->firstLink; index != DT_NULL_LINK; index = tile->links[index].next)
        {
            const dtLink&     link     = tile->links[index];
            const dtMeshTile* nextTile = nullptr;
            const dtPoly*     next     = nullptr;
            if (!link.ref || dtStatusFailed(mesh.getTileAndPolyByRef(link.ref, &nextTile, &next)) || next->getType() != DT_POLYTYPE_GROUND ||
                (next->flags & DisabledFlag) || (link.ref != endRef && ways.closed(link.ref)))
            {
                continue;
            }

            const float extra = ways.steep(top.ref, link.ref);
            if (extra >= SteepLength || (descend == Descend::Never && ways.oneWay(top.ref, link.ref, std::nullopt)))
            {
                continue;
            }

            // over the shared edge, at the point nearest the straight line on to the goal
            Point a{};
            Point b{};
            dtVcopy(a.data(), &tile->verts[poly->verts[link.edge] * 3]);
            dtVcopy(b.data(), &tile->verts[poly->verts[(link.edge + 1) % poly->vertCount] * 3]);
            if (link.side != 0xff && (link.bmin != 0 || link.bmax != 255))
            {
                const Point wholeA = a;
                const Point wholeB = b;
                dtVlerp(a.data(), wholeA.data(), wholeB.data(), static_cast<float>(link.bmin) / 255.0f);
                dtVlerp(b.data(), wholeA.data(), wholeB.data(), static_cast<float>(link.bmax) / 255.0f);
            }

            float s = 0.0f;
            float t = 0.5f;
            if (!dtIntersectSegSeg2D(at.data(), end.data(), a.data(), b.data(), s, t))
            {
                t = 0.5f;
            }

            Point over{};
            dtVlerp(over.data(), a.data(), b.data(), std::clamp(t, 0.1f, 0.9f));
            reach(top.ref, link.ref, over, cost + dtVdist(at.data(), over.data()) + extra, std::nullopt);
        }

        if (const auto* crossings = ways.from(top.ref))
        {
            for (const auto& crossing : *crossings)
            {
                if (crossing.to != endRef && ways.closed(crossing.to))
                {
                    continue;
                }

                if (crossing.extra >= SteepLength || (descend == Descend::Never && ways.oneWay(top.ref, crossing.to, crossing)))
                {
                    continue;
                }

                const float total = cost + dtVdist(at.data(), crossing.from.data()) + dtVdist(crossing.from.data(), crossing.at.data()) + crossing.extra;
                const auto  known = nodes.find(crossing.to);
                if ((known != nodes.end() && known->second.cost <= total) || !allow(crossing))
                {
                    continue;
                }

                reach(top.ref, crossing.to, crossing.at, total, crossing);
            }
        }
    }

    // the polygons on the way, cut at its crossings
    std::vector<std::pair<dtPolyRef, std::optional<Crossing>>> way;
    for (dtPolyRef ref = best; ref != 0; ref = nodes[ref].parent)
    {
        way.emplace_back(ref, nodes[ref].across);
        if (way.size() > MaxNodes)
        {
            return out; // (never: a loop of parents)
        }
    }

    std::reverse(way.begin(), way.end());
    out.complete = best == endRef;
    Point goal   = end;
    if (!out.complete)
    {
        if (dtStatusFailed(query.closestPointOnPoly(best, end.data(), goal.data(), nullptr)))
        {
            return out;
        }

        bool down = false;
        for (std::size_t i = 1; i < way.size() && !down; ++i)
        {
            down = ways.oneWay(way[i - 1].first, way[i].first, way[i].second);
        }

        if (down && descend == Descend::Checked && dtVdist(goal.data(), end.data()) > ShortNear &&
            !find(mesh, query, ways, best, goal, startRef, start, clearance, allow, nullptr, Descend::Free).complete)
        {
            return find(mesh, query, ways, startRef, start, endRef, end, clearance, allow, care, Descend::Never);
        }

        // (on the border itself its next search could begin on the far side)
        out.steep = atWall(mesh, ways, best);
        if (out.steep)
        {
            goal = inside(mesh, query, best, goal);
        }
    }

    dtQueryFilter filter;
    filter.setExcludeFlags(DisabledFlag | JumpFlag);
    std::vector<float> pulled(MaxPullPoints * 3);
    Point              from = start;
    const auto         walk = [&](const std::vector<dtPolyRef>& corridor, const Point& to)
    {
        int count = pathinset::pullString(query, filter, corridor, from.data(), to.data(), clearance + pathinset::kBerthMargin, pulled.data(), MaxPullPoints);
        if (count == 0)
        {
            query.findStraightPath(from.data(), to.data(), corridor.data(), static_cast<int>(corridor.size()), pulled.data(), nullptr, nullptr, &count, MaxPullPoints);
        }

        for (int i = 1; i < count; ++i)
        {
            Point at{ pulled[i * 3], pulled[i * 3 + 1], pulled[i * 3 + 2] };
            out.length += dtVdist(from.data(), at.data());
            out.steps.push_back({ at, std::nullopt });
            from = at;
        }
    };

    std::vector<dtPolyRef> corridor;
    for (const auto& [ref, across] : way)
    {
        if (across)
        {
            walk(corridor, across->from);
            if (dtVdist(from.data(), across->from.data()) > 0.05f)
            {
                out.steps.push_back({ across->from, std::nullopt });
            }

            out.steps.push_back({ across->at, across->kind });
            out.length += dtVdist(across->from.data(), across->at.data());
            from = across->at;
            corridor.clear();
        }

        corridor.push_back(ref);
    }

    if (!out.complete && corridor.size() == 1 && dtVdist(from.data(), goal.data()) < 0.5f)
    {
        return out;
    }

    walk(corridor, goal);
    return out;
}

} // namespace travelpath
