// navground: where the walking map lets a body go on and the game lets no player: a bank too steep, a step too high, a gap too
// narrow (player_ground.h). An offline tool for gen_travel_ground.py and gen_travel_safe.py; build with build.cmd. It is not
// part of the server build (modules/init.txt does not list it), but it walks as the server does (cpp/travel_path.h).
//   navground.exe borders <nav> <ximesh> <hand file>
//     Prints "print <n>" (which walking map this is, travelpath::printOf), then a bar per line:
//       <polygon> <next polygon> <grade>                 over the border the two share
//       <polygon> <next polygon> <grade> x y z x y z     by this jump link, fix or tile seam between them
//     grade 1: only by a way round; 2: no way at all
//   navground.exe follow <nav> <ximesh> <hand file> <bars>
//     Follows the way the server finds between two places, with the bars known so far. Reads "<tag> x y z x y z".
//       refused <tag>                        the bars leave no way
//       bar <polygon> <next polygon> 1       the way goes over this border and a player does not follow: go round it
//       stuck <tag> x y z x y z              the same of a jump link or a hop (for the hand files)
//       done <ways found>
//   navground.exe reach <nav> <ximesh> <hand file> <bars>
//     Reads "FROM x y z" (route points), then "TO <tag> x y z". Prints "<tag> in" for a place a player can walk to from a route
//     point and back from, "<tag> out" for any other. Two things are asked: the bars leave a way there and back, and the ground
//     itself goes on underfoot from a route point to there. The second is the stricter one: a bar is found between two polygons
//     alone, and a long bank can be passed in many small steps none of which is wrong.
// <bars>: a file with lines as `borders` prints them. The hand file is gen_travel_ground.py's, as navpath.cpp reads it.
#include "area_files.h"
#include "player_ground.h"

#include "travel_path.h"

#include "DetourNavMeshQuery.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <sstream>
#include <string>
#include <tuple>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

using playerground::Ground;
using playerground::Place;
using Moving = Ground::Moving;

constexpr float Clearance = 0.6f; // a travelling body keeps off the walls (its server value)

// Cells round two polygons a player may use to get from one to the other.
constexpr int NearCells = 4;  // 0.8 yalms: straight over the border
constexpr int WideCells = 29; // 5.8 yalms: a way round

// The same of a jump link or a fix.
constexpr int LinkNear = 8;  // 1.6 yalms
constexpr int LinkWide = 35; // 7 yalms

constexpr float  SliverReach = 0.8f; // a polygon with hardly any ground of its own has the ground this near
constexpr size_t FewCells    = 3;    // hardly any
constexpr float  MapOff      = 1.3f; // the walking map lies at most this far over or under its ground

enum Grade : int
{
    Open  = 0,
    Round = 1,
    NoWay = 2,
};

// The walking map of an area with its fixes, as a travelling body has them.
struct Area
{
    dtNavMesh*                      mesh = nullptr;
    dtNavMeshQuery                  query;
    Collision                       collision;
    std::optional<travelpath::Ways> ways;
};

static auto toDetour(const float* p) -> travelpath::Point
{
    return { p[0], -p[1], -p[2] };
}

static void stop(const std::string& why)
{
    std::fprintf(stderr, "navground: %s\n", why.c_str());
    std::exit(2);
}

static auto fixesOf(const std::vector<Hand>& entries) -> travelpath::Fixes
{
    travelpath::Fixes out;
    for (const auto& entry : entries)
    {
        if (entry.op == "cut")
        {
            out.closed.push_back({ toDetour(entry.a), entry.radius });
        }
        else if (entry.op == "block")
        {
            out.blocked.emplace_back(toDetour(entry.a), toDetour(entry.b));
        }
        else if (entry.op == "open")
        {
            out.open.emplace_back(toDetour(entry.a), toDetour(entry.b));
        }
        else if (entry.op != "snap")
        {
            out.links.push_back({ toDetour(entry.a), toDetour(entry.b), entry.op == "bridge", entry.op == "hop" });
        }
    }

    return out;
}

static void load(Area& area, const std::string& nav, const std::string& ximesh, const std::string& handFile)
{
    loadHand(handFile.c_str());
    area.mesh = readNavFile(nav);
    if (!area.mesh || !readCollision(ximesh, area.collision))
    {
        stop("cannot read " + nav + " or " + ximesh);
    }

    // the flags the server gives every polygon (detour_navmesh.cpp)
    const dtNavMesh& mesh = *area.mesh;
    for (int i = 0; i < mesh.getMaxTiles(); ++i)
    {
        const dtMeshTile* tile = mesh.getTile(i);
        if (!tile || !tile->header)
        {
            continue;
        }

        for (int p = 0; p < tile->header->polyCount; ++p)
        {
            dtPoly& poly = tile->polys[p];
            if (poly.getType() == DT_POLYTYPE_OFFMESH_CONNECTION)
            {
                poly.flags = kFlagJump | 1;
            }
            else if (poly.flags == 0)
            {
                poly.flags = 1;
            }
        }
    }

    area.query.init(area.mesh, 2048);
    area.ways.emplace(mesh, area.query, fixesOf(hand[baseName(nav)]), travelpath::ClimbUp);
}

static void readBars(Area& area, const std::string& path)
{
    FILE* file = std::fopen(path.c_str(), "r");
    if (!file)
    {
        stop("cannot read " + path);
    }

    char line[256];
    while (std::fgets(line, sizeof(line), file))
    {
        unsigned long long from   = 0;
        unsigned long long to     = 0;
        int                grade  = 0;
        float              at[6]  = {};
        const int          count  = std::sscanf(line, "%llu %llu %d %f %f %f %f %f %f", &from, &to, &grade, &at[0], &at[1], &at[2], &at[3], &at[4], &at[5]);
        const float        length = [&]
        {
            if (grade == Round)
            {
                return travelpath::RoundLength;
            }

            return travelpath::SteepLength;
        }();
        if (count == 3)
        {
            area.ways->bar(static_cast<dtPolyRef>(from), static_cast<dtPolyRef>(to), length);
        }
        else if (count == 9)
        {
            area.ways->barWay(static_cast<dtPolyRef>(from), static_cast<dtPolyRef>(to), toDetour(&at[0]), toDetour(&at[3]), length);
        }
        else
        {
            stop(std::string("bad line in ") + path + ": " + line);
        }
    }

    std::fclose(file);
}

// Nothing in the way a yalm above the upper end: what the server asks before it takes a jump link (bots.cpp dropClear).
static auto clearOver(const Collision& collision, const travelpath::Crossing& crossing) -> bool
{
    if (crossing.kind == travelpath::Crossing::Kind::Hop)
    {
        return true;
    }

    const float over    = std::min(-crossing.from[1], -crossing.at[1]) - 1.0f;
    const float from[3] = { crossing.from[0], over, -crossing.from[2] };
    const float to[3]   = { crossing.at[0], over, -crossing.at[2] };
    return firstHit(collision, from, to) < 0;
}

static auto groundFilter() -> dtQueryFilter
{
    dtQueryFilter filter;
    filter.setExcludeFlags(kFlagDisabled | kFlagJump);
    return filter;
}

// A place as the game has it, to the hundredth: as it is written, so that a list read back means the same place.
static auto written(const travelpath::Point& at) -> playerground::Point
{
    const auto hundredths = [](const float value) -> float
    {
        return static_cast<float>(std::nearbyint(static_cast<double>(value) * 100.0) / 100.0);
    };
    return { hundredths(at[0]), hundredths(-at[1]), hundredths(-at[2]) };
}

// ------------------------------------------------------------------------------------------------- borders

// One polygon of the walking map and the ground a player stands on in it.
struct Polygon
{
    dtPolyRef                                   ref  = 0;
    const dtMeshTile*                           tile = nullptr;
    const dtPoly*                               poly = nullptr;
    std::array<float, DT_VERTS_PER_POLYGON * 3> corners{};
    float                                       low[2]  = { 1e9f, 1e9f }; // x and z as the game has them
    float                                       high[2] = { -1e9f, -1e9f };
    std::vector<Place>                          ground;        // all of it
    std::vector<Place>                          nearPiece;     // its largest piece, joined on foot close by
    std::vector<Place>                          widePiece;     // ... joined on foot with a way round
    int                                         parted = Open; // a sliver that lies between pieces of ground: from this grade on it leads nowhere
    std::vector<size_t>                         next;          // the polygons beside it
    std::vector<int>                            grades;        // how a player gets there

    auto piece(const int grade) const -> const std::vector<Place>&
    {
        if (grade == Round)
        {
            return nearPiece;
        }

        return widePiece;
    }

    auto best() const -> const std::vector<Place>&
    {
        if (widePiece.empty())
        {
            return ground;
        }

        return widePiece;
    }
};

static auto cellsFor(const int grade) -> int
{
    if (grade == Round)
    {
        return NearCells;
    }

    return WideCells;
}

class Borders
{
    Area&                area_;
    Ground&              ground_;
    std::vector<Polygon> polygons_;

    // go(cell, its middle in Detour's space) for each cell at most `more` yalms outside the polygon's box
    template <typename Go>
    void overCells(const Polygon& polygon, const float more, Go&& go) const
    {
        for (int z = ground_.zCell(polygon.low[1] - more); z <= ground_.zCell(polygon.high[1] + more); ++z)
        {
            for (int x = ground_.xCell(polygon.low[0] - more); x <= ground_.xCell(polygon.high[0] + more); ++x)
            {
                if (const auto cell = ground_.cellAt(x, z))
                {
                    const float middle[3] = { ground_.xMiddle(x), 0.0f, -ground_.zMiddle(z) };
                    go(*cell, middle);
                }
            }
        }
    }

    void collect()
    {
        const dtNavMesh&                      mesh = *area_.mesh;
        std::unordered_map<dtPolyRef, size_t> index;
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
                if (poly.getType() != DT_POLYTYPE_GROUND || (poly.flags & kFlagDisabled))
                {
                    continue;
                }

                Polygon polygon;
                polygon.ref  = mesh.getPolyRefBase(tile) | static_cast<dtPolyRef>(p);
                polygon.tile = tile;
                polygon.poly = &poly;
                for (int corner = 0; corner < poly.vertCount; ++corner)
                {
                    float* at = &polygon.corners[static_cast<size_t>(corner) * 3];
                    dtVcopy(at, &tile->verts[poly.verts[corner] * 3]);
                    polygon.low[0]  = std::min(polygon.low[0], at[0]);
                    polygon.high[0] = std::max(polygon.high[0], at[0]);
                    polygon.low[1]  = std::min(polygon.low[1], -at[2]);
                    polygon.high[1] = std::max(polygon.high[1], -at[2]);
                }

                index[polygon.ref] = polygons_.size();
                polygons_.push_back(std::move(polygon));
            }
        }

        for (auto& polygon : polygons_)
        {
            for (unsigned int link = polygon.poly->firstLink; link != DT_NULL_LINK; link = polygon.tile->links[link].next)
            {
                const auto it = index.find(polygon.tile->links[link].ref);
                if (it != index.end() && std::find(polygon.next.begin(), polygon.next.end(), it->second) == polygon.next.end())
                {
                    polygon.next.push_back(it->second);
                }
            }

            polygon.grades.assign(polygon.next.size(), Open);
        }
    }

    // Each place belongs to the one polygon over it that is closest in height.
    void shareGround()
    {
        constexpr size_t    nobody = SIZE_MAX;
        std::vector<size_t> owner(ground_.size(), nobody);
        std::vector<float>  gap(ground_.size(), 1e9f);
        for (size_t k = 0; k < polygons_.size(); ++k)
        {
            const auto& polygon = polygons_[k];
            overCells(polygon, 0.0f, [&](const size_t cell, const float* middle)
                      {
                          float height = 0.0f;
                          if (!dtPointInPolygon(middle, polygon.corners.data(), polygon.poly->vertCount) ||
                              dtStatusFailed(area_.query.getPolyHeight(polygon.ref, middle, &height)))
                          {
                              return;
                          }

                          std::optional<Place> closest;
                          float                least = MapOff;
                          ground_.standingIn(cell, [&](const Place place)
                                             {
                                                 if (const float off = std::abs(ground_.height(place) - height); off < least)
                                                 {
                                                     least   = off;
                                                     closest = place;
                                                 }
                                             });
                          if (closest && least < gap[*closest])
                          {
                              gap[*closest]   = least;
                              owner[*closest] = k;
                          }
                      });
        }

        for (Place place = 0; place < ground_.size(); ++place)
        {
            if (owner[place] != nobody)
            {
                polygons_[owner[place]].ground.push_back(place);
            }
        }
    }

    // A sliver at a wall or a steep strip: the ground beside it stands for its own.
    auto groundBeside(const Polygon& polygon) const -> std::vector<Place>
    {
        std::vector<Place> out;
        overCells(polygon, SliverReach, [&](const size_t cell, const float* middle)
                  {
                      float closest[3];
                      bool  inside = false;
                      if (dtStatusFailed(area_.query.closestPointOnPoly(polygon.ref, middle, closest, &inside)) ||
                          dtVdist2DSqr(middle, closest) > SliverReach * SliverReach)
                      {
                          return;
                      }

                      ground_.standingIn(cell, [&](const Place place)
                                         {
                                             if (std::abs(ground_.height(place) - closest[1]) < MapOff)
                                             {
                                                 out.push_back(place);
                                             }
                                         });
                  });
        return out;
    }

    // The largest piece of a polygon's ground. A sliver with one piece beside it is passed; one between several parts them.
    void findPieces(Polygon& polygon)
    {
        const bool sliver = polygon.ground.size() < FewCells;
        if (sliver)
        {
            polygon.ground = groundBeside(polygon);
        }

        if (polygon.ground.empty())
        {
            polygon.parted = NoWay;
            return;
        }

        const std::unordered_set<Place> own(polygon.ground.begin(), polygon.ground.end());
        for (const int grade : { Round, NoWay })
        {
            const auto         box = ground_.boxOf(polygon.ground, cellsFor(grade));
            std::vector<Place> largest;
            size_t             pieces = 0;
            ground_.startSearch();
            for (const auto place : polygon.ground)
            {
                if (ground_.met(place))
                {
                    continue;
                }

                std::vector<Place> piece;
                for (const auto other : ground_.reachMore({ place }, box, Moving::Walk))
                {
                    if (own.contains(other))
                    {
                        piece.push_back(other);
                    }
                }

                if (piece.size() >= FewCells)
                {
                    ++pieces;
                }

                if (piece.size() > largest.size())
                {
                    largest = std::move(piece);
                }
            }

            if (grade == Round)
            {
                polygon.nearPiece = largest;
            }

            polygon.widePiece = std::move(largest);
            if (!sliver || pieces <= 1)
            {
                break;
            }

            polygon.parted = grade;
        }
    }

    auto metAny(const std::vector<Place>& places) const -> bool
    {
        return std::any_of(places.begin(), places.end(), [&](const Place place)
                           {
                               return ground_.met(place);
                           });
    }

    // From its ground to the ground of each polygon beside it: straight over, by a way round, or not at all.
    void gradeBorders(Polygon& polygon)
    {
        for (const int grade : { Round, NoWay })
        {
            const bool whole = polygon.parted < grade;
            if (whole)
            {
                const auto& piece = polygon.piece(grade);
                ground_.reach(piece, ground_.boxOf(piece, cellsFor(grade)), Moving::WalkOrFall);
            }

            bool more = false;
            for (size_t k = 0; k < polygon.next.size(); ++k)
            {
                const auto& to = polygons_[polygon.next[k]];
                if (polygon.grades[k] == grade - 1 && !(whole && to.parted < grade && metAny(to.piece(grade))))
                {
                    polygon.grades[k] = grade;
                    more              = true;
                }
            }

            if (!more)
            {
                return;
            }
        }
    }

    // The polygon behind a shut border may have a smaller piece of ground (a way between two curbs) one walks into. When every
    // way on from that polygon can be reached through it, the border is a way round after all.
    void lookAgain(const size_t from)
    {
        auto& polygon = polygons_[from];
        for (size_t k = 0; k < polygon.next.size(); ++k)
        {
            const auto& to = polygons_[polygon.next[k]];
            if (polygon.grades[k] != NoWay || polygon.ground.empty() || to.ground.empty())
            {
                continue;
            }

            auto both = polygon.ground;
            both.insert(both.end(), to.ground.begin(), to.ground.end());
            ground_.reach(polygon.best(), ground_.boxOf(both, WideCells), Moving::WalkOrFall);
            if (!metAny(to.ground))
            {
                continue;
            }

            size_t reached = 0;
            size_t missed  = 0;
            for (size_t on = 0; on < to.next.size(); ++on)
            {
                if (to.next[on] == from || to.grades[on] == NoWay)
                {
                    continue;
                }

                if (metAny(polygons_[to.next[on]].best()))
                {
                    ++reached;
                }
                else
                {
                    ++missed;
                }
            }

            if (reached > 0 && missed == 0)
            {
                polygon.grades[k] = Round;
            }
        }
    }

public:
    Borders(Area& area, Ground& ground)
    : area_(area)
    , ground_(ground)
    {
        collect();
        shareGround();
        for (auto& polygon : polygons_)
        {
            findPieces(polygon);
        }

        for (auto& polygon : polygons_)
        {
            gradeBorders(polygon);
        }

        for (size_t k = 0; k < polygons_.size(); ++k)
        {
            lookAgain(k);
        }
    }

    void print() const
    {
        for (const auto& polygon : polygons_)
        {
            for (size_t k = 0; k < polygon.next.size(); ++k)
            {
                if (polygon.grades[k] != Open)
                {
                    std::printf("%llu %llu %d\n", static_cast<unsigned long long>(polygon.ref), static_cast<unsigned long long>(polygons_[polygon.next[k]].ref), polygon.grades[k]);
                }
            }
        }
    }
};

// The jump links, fixes and tile seams a player does not get over.
static void printLinks(const Area& area, Ground& ground)
{
    const dtNavMesh& mesh = *area.mesh;
    for (int i = 0; i < mesh.getMaxTiles(); ++i)
    {
        const dtMeshTile* tile = mesh.getTile(i);
        if (!tile || !tile->header)
        {
            continue;
        }

        for (int p = 0; p < tile->header->polyCount; ++p)
        {
            const auto  ref       = mesh.getPolyRefBase(tile) | static_cast<dtPolyRef>(p);
            const auto* crossings = area.ways->from(ref);
            if (!crossings)
            {
                continue;
            }

            for (const auto& crossing : *crossings)
            {
                const auto from = written(crossing.from);
                const auto to   = written(crossing.at);
                if (!clearOver(area.collision, crossing) || ground.passes(from, to, false, LinkNear))
                {
                    continue;
                }

                const int grade = [&]
                {
                    if (ground.passes(from, to, false, LinkWide))
                    {
                        return Round;
                    }

                    return NoWay;
                }();
                std::printf("%llu %llu %d %.2f %.2f %.2f %.2f %.2f %.2f\n", static_cast<unsigned long long>(ref), static_cast<unsigned long long>(crossing.to), grade, from.x, from.y, from.z, to.x, to.y, to.z);
            }
        }
    }
}

static void runBorders(Area& area)
{
    std::printf("print %u\n", travelpath::printOf(*area.mesh));
    Ground ground(area.collision);
    Borders(area, ground).print();
    printLinks(area, ground);
}

// ------------------------------------------------------------------------------------------------- follow

struct Snapped
{
    dtPolyRef         ref = 0;
    travelpath::Point at{};
};

static auto snap(const Area& area, const travelpath::Point& at, const std::array<float, 3>& extents) -> Snapped
{
    const auto filter = groundFilter();
    Snapped    out;
    area.query.findNearestPoly(at.data(), extents.data(), &filter, &out.ref, out.at.data());
    return out;
}

constexpr std::array<float, 3> PointExtents = { 2.5f, 5.0f, 2.5f }; // where a route point stands (as the server looks)
constexpr std::array<float, 3> StepExtents  = { 0.5f, 1.5f, 0.5f }; // a corner of a way: on the map already

// the borders a straight walk goes over
static void printCrossed(const Area& area, const travelpath::Point& from, const travelpath::Point& to)
{
    constexpr int               most = 64;
    std::array<dtPolyRef, most> polys{};
    const auto                  filter = groundFilter();
    const auto                  start  = snap(area, from, StepExtents);
    travelpath::Point           end{};
    int                         count = 0;
    if (start.ref != 0)
    {
        area.query.moveAlongSurface(start.ref, start.at.data(), to.data(), &filter, end.data(), polys.data(), &count, most);
    }

    for (int i = 1; i < count; ++i)
    {
        std::printf("bar %llu %llu %d\n", static_cast<unsigned long long>(polys[i - 1]), static_cast<unsigned long long>(polys[i]), Round);
    }
}

static void runFollow(Area& area)
{
    using Stretch = std::tuple<float, float, float, float, float, float, bool>;

    Ground            ground(area.collision);
    std::set<Stretch> followed; // many ways share a stretch
    size_t            found = 0;
    const auto        allow = [&](const travelpath::Crossing& crossing)
    {
        return clearOver(area.collision, crossing);
    };

    std::string line;
    while (std::getline(std::cin, line))
    {
        std::istringstream in(line);
        std::string        tag;
        float              a[3];
        float              b[3];
        if (!(in >> tag >> a[0] >> a[1] >> a[2] >> b[0] >> b[1] >> b[2]))
        {
            stop("bad line: " + line);
        }

        const auto start = snap(area, toDetour(a), PointExtents);
        const auto goal  = snap(area, toDetour(b), PointExtents);
        const auto path  = [&]
        {
            if (start.ref == 0 || goal.ref == 0)
            {
                return travelpath::Path{};
            }

            return travelpath::find(*area.mesh, area.query, *area.ways, start.ref, start.at, goal.ref, goal.at, Clearance, allow);
        }();
        if (!path.complete)
        {
            std::printf("refused %s\n", tag.c_str());
            continue;
        }

        ++found;
        auto from = written(start.at);
        for (const auto& step : path.steps)
        {
            const auto to     = written(step.at);
            const bool walked = !step.across.has_value();
            if (followed.emplace(from.x, from.y, from.z, to.x, to.y, to.z, walked).second && !ground.passes(from, to, walked, LinkNear))
            {
                if (walked)
                {
                    printCrossed(area, { from.x, -from.y, -from.z }, { to.x, -to.y, -to.z });
                }
                else
                {
                    std::printf("stuck %s %.2f %.2f %.2f %.2f %.2f %.2f\n", tag.c_str(), from.x, from.y, from.z, to.x, to.y, to.z);
                }
            }

            from = to;
        }
    }

    std::printf("done %zu\n", found);
}

// ------------------------------------------------------------------------------------------------- reach

using Links = std::unordered_map<dtPolyRef, std::vector<dtPolyRef>>;

// Every step from polygon to polygon a travelling body may take, bars and doors kept.
static auto stepsOf(const Area& area) -> Links
{
    Links            out;
    const dtNavMesh& mesh = *area.mesh;
    const auto&      ways = *area.ways;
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
            const auto    ref  = mesh.getPolyRefBase(tile) | static_cast<dtPolyRef>(p);
            if (poly.getType() != DT_POLYTYPE_GROUND || (poly.flags & kFlagDisabled) || ways.closed(ref))
            {
                continue;
            }

            auto& next = out[ref];
            for (unsigned int link = poly.firstLink; link != DT_NULL_LINK; link = tile->links[link].next)
            {
                const auto        to       = tile->links[link].ref;
                const dtMeshTile* nextTile = nullptr;
                const dtPoly*     nextPoly = nullptr;
                if (dtStatusSucceed(mesh.getTileAndPolyByRef(to, &nextTile, &nextPoly)) && nextPoly->getType() == DT_POLYTYPE_GROUND &&
                    !(nextPoly->flags & kFlagDisabled) && !ways.closed(to) && ways.steep(ref, to) < travelpath::SteepLength)
                {
                    next.push_back(to);
                }
            }

            if (const auto* crossings = ways.from(ref))
            {
                for (const auto& crossing : *crossings)
                {
                    if (crossing.extra < travelpath::SteepLength && !ways.closed(crossing.to) && clearOver(area.collision, crossing))
                    {
                        next.push_back(crossing.to);
                    }
                }
            }
        }
    }

    return out;
}

static auto flood(const Links& links, const std::vector<dtPolyRef>& from) -> std::unordered_set<dtPolyRef>
{
    std::unordered_set<dtPolyRef> met(from.begin(), from.end());
    std::vector<dtPolyRef>        open(met.begin(), met.end());
    while (!open.empty())
    {
        const auto ref = open.back();
        open.pop_back();
        const auto it = links.find(ref);
        if (it == links.end())
        {
            continue;
        }

        for (const auto to : it->second)
        {
            if (met.insert(to).second)
            {
                open.push_back(to);
            }
        }
    }

    return met;
}

// The ground one comes to on foot from the route points: what ground.met() says from now on.
static void floodGround(Ground& ground, const std::vector<playerground::Point>& points)
{
    std::vector<Place> starts;
    for (const auto& point : points)
    {
        if (const auto start = ground.nearest(point, 1.5f, 1.5f))
        {
            starts.push_back(*start);
        }
    }

    constexpr int everywhere = 1 << 30;
    ground.reach(starts, { -everywhere, everywhere, -everywhere, everywhere }, Moving::Walk);
}

// Ground one came to at most a yalm from this place, across and up or down.
static auto metNear(const Ground& ground, const playerground::Point& at) -> bool
{
    constexpr int reach = 5; // cells
    bool          met   = false;
    for (int dx = -reach; dx <= reach; ++dx)
    {
        for (int dz = -reach; dz <= reach; ++dz)
        {
            if (const auto cell = ground.cellAt(ground.xCell(at.x) + dx, ground.zCell(at.z) + dz))
            {
                ground.standingIn(*cell, [&](const Place place)
                                  {
                                      met = met || (ground.met(place) && std::abs(ground.height(place) + at.y) < 1.0f);
                                  });
            }
        }
    }

    return met;
}

static void runReach(Area& area)
{
    Ground     ground(area.collision);
    const auto steps = stepsOf(area);
    Links      back;
    for (const auto& [from, next] : steps)
    {
        for (const auto to : next)
        {
            back[to].push_back(from);
        }
    }

    std::vector<playerground::Point> stands;
    std::vector<dtPolyRef>           points;
    std::unordered_set<dtPolyRef>    there;
    std::unordered_set<dtPolyRef>    home;
    bool                             flooded = false;
    std::string                      line;
    while (std::getline(std::cin, line))
    {
        std::istringstream in(line);
        std::string        what;
        std::string        tag;
        float              at[3];
        in >> what;
        if (what == "TO")
        {
            in >> tag;
        }

        if (!(in >> at[0] >> at[1] >> at[2]))
        {
            stop("bad line: " + line);
        }

        const playerground::Point spot{ at[0], at[1], at[2] };
        if (what == "FROM")
        {
            stands.push_back(spot);
            if (const auto point = snap(area, toDetour(at), PointExtents); point.ref != 0)
            {
                points.push_back(point.ref);
            }

            continue;
        }

        if (!flooded)
        {
            there = flood(steps, points);
            home  = flood(back, points);
            floodGround(ground, stands);
            flooded = true;
        }

        const auto  place  = snap(area, toDetour(at), StepExtents);
        const char* answer = "out";
        if (place.ref != 0 && there.contains(place.ref) && home.contains(place.ref) && metNear(ground, spot))
        {
            answer = "in";
        }

        std::printf("%s %s\n", tag.c_str(), answer);
    }
}

auto main(int argc, char** argv) -> int
{
    const std::vector<std::string> args(argv + 1, argv + argc);
    const bool                     borders = !args.empty() && args[0] == "borders" && args.size() == 4;
    const bool                     barred  = !args.empty() && (args[0] == "follow" || args[0] == "reach") && args.size() == 5;
    if (!borders && !barred)
    {
        stop("borders <nav> <ximesh> <hand file> | follow or reach <nav> <ximesh> <hand file> <bars>");
    }

    Area area;
    load(area, args[1], args[2], args[3]);
    if (borders)
    {
        runBorders(area);
        return 0;
    }

    readBars(area, args[4]);
    if (args[0] == "follow")
    {
        runFollow(area);
    }
    else
    {
        runReach(area);
    }

    return 0;
}
