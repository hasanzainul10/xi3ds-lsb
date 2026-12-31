// navpath: measure navmesh path lengths and connectivity offline, with the server's own navmeshes/<Zone>.nav files
// (realistic travel). Used by gen_travel_mesh.py; build with build.cmd (Detour from the CPM cache). An
// offline tool: it is not part of the server build (modules/init.txt does not list it).
// Same file format, filter flags and Y/Z flips as src/map/navmesh/detour_navmesh.cpp.
//   navpath.exe <navmesh folder> [climb] [hand file] [collision folder]
//     climb: jump links rising at most this many yalms stay two-way (default 0)
//     collision folder: the zones' .ximesh files (default: the navmesh folder's sibling `ximeshes`; "-": none). The
//       wall rule: a jump link whose horizontal leg, 1.0 yalm above its upper end and run out to above its lower end,
//       hits any triangle of the collision mesh goes through a wall, a rail or a barricade, and one that falls more than
//       10 yalms or reaches further than 4.5 is taken by no body: it is closed both ways (DISABLED), before the hand entries. The server builds links per
//       tile and vetoes only those crossing barrier triangles
//     hand file: reviewed fixes of the mesh (gen_travel_mesh.py writes it from travel_mesh_hand.txt), one per line:
//       <navfile> block  ax ay az bx by bz    the jump link with these two ends is closed both ways (DISABLED)
//       <navfile> open   ax ay az bx by bz    the jump link with these ends is walked both ways, by bots too (stairs
//                                             the mesh turned into a link)
//       <navfile> bridge ax ay az bx by bz    the ground polys within (1, 1.5, 1) of a and those of b are linked both
//                                             ways (a mesh defect; a = b: a corner touch)
//       <navfile> oneway ax ay az bx by bz    the same, from a's polys to b's only (a drop the mesh missed)
//       <navfile> hop    ax ay az bx by bz    from the one ground poly nearest to a to the one nearest to b (found on the
//                                             collision mesh, so exact: never the polys around them)
//       <navfile> cut    x y z r              ground polys whose centre is within r (3D) of x y z are closed (a door:
//                                             the generator joins its two sides as an edge of its own, or not at all)
//       <navfile> snap   x y z radius [vx vy vz]   a route point at x y z snaps to the largest group of ground polys
//                                             within radius (across) and 10 yalms (up and down) of it, not to the
//                                             nearest poly; with a walk-out point v (a door, the line's arrival): the
//                                             largest group within radius of v, at its point nearest to v
//     It prints "HAND <navfile> <op> <n> <x y z>" on stderr per entry: n = links or polys it changed (0: no effect).
//   reads queries on stdin: <navfile> <sx> <sy> <sz> <ex> <ey> <ez> <tag> (FFXI coords)
// Prints one line per query (tab separated):
//   tag status straight2d snapStart snapEnd, then for "all links" and for "bots" (JUMP links excluded, as planPath's
//   AvoidLinks::Yes): connected len3d len2d pts serverOk serverLen islandStart islandEnd; then the snapped start, the
//   snapped end, the bots' corner points and the all-links corner points ("x,y,z;x,y,z;..."), and the indexes of the
//   all-links corners where a jump link starts ("3,7": corner 3 is a link's start, corner 4 its other end),
//   then the hops of the bots' path and of the all-links path: the corner indexes where the path crosses a hand bridge
//   or one-way (a mesh defect the server's own mesh keeps: the body is placed there from the corner before)
//   status: ok / nostart / noend / noload
//   connected: 1 when the end poly is reachable from the start poly over mesh links (directed BFS, no limit). Jump
//   links count from their high end to their low end only (a drop): the server's files have them two-way
//   (navmesh_builder.cpp, for mob pathing), and a player cannot climb a ledge
//   len3d: Detour path length with large limits (0 if not connected); pts < 0: the path stops short of the goal
//   serverOk: the server's own limits (2048 search nodes, 512 corridor polys) reach within 5 yalms of the goal
// A line "GAP <navfile> sx sy sz ex ey ez tag" instead measures the gap between two islands (all links): the closest
// mesh vertices of the polys reachable from the start and of those reachable from the end but not from the start.
//   tag gap gap3d across dy ax,ay,az bx,by,bz   (or "tag none": the end is reachable, or no poly near either point)
// "WALLS <navfile>" lists the jump links the wall rule closed: "wall ux uy uz lx ly lz" (upper end, lower end), then
// "end".
// Diagnostics (for writing hand entries): "LINKS <navfile> x y z r" lists the jump links with an end within r (across)
// of the point: "link ax,ay,az bx,by,bz rise flags"; "SNAP <navfile> x y z r" prints the default snap and the ground
// poly groups within r: "snap x,y,z group size" then "group size nearest x,y,z dist".
#include "DetourCommon.h"
#include "DetourNavMesh.h"
#include "DetourNavMeshQuery.h"
#include "area_files.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <iostream>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <tuple>
#include <unordered_map>
#include <unordered_set>
#include <vector>

static auto sameEnd(const float* ffxi, const float* dt) -> bool
{
    float d[3];
    toDt(ffxi, d);
    return dtVdist(d, dt) <= 0.3f;
}

struct Mesh
{
    dtNavMesh*      mesh = nullptr;
    dtNavMeshQuery* bigQ = nullptr;
    dtNavMeshQuery* srvQ = nullptr;
};

static std::map<std::string, Mesh> cache;

// Tile seams Detour left open: a poly edge on a tile border (DT_EXT_LINK) with no link, within kSeamGap of an open
// border edge of a neighbouring tile. Detour links tiles only where the border edges line up; where they do not, a
// walkable surface is cut in two (seen: Selbina's pier, 0.6 yalms). A player walks over such a seam, so link the two
// polys both ways. Only tile-border edges are joined, never two edges across a wall inside a tile.
constexpr float kSeamGap = 0.75f;

static auto segPointDist(const float* a, const float* b, const float* p) -> float
{
    float t = 0;
    return std::sqrt(dtDistancePtSegSqr2D(p, a, b, t) + 0.0f) + std::fabs(p[1] - (a[1] + t * (b[1] - a[1])));
}

// a free link of a tile, taken from its free list, from `poly`'s edge `edge` to `to`. Returns false when none is left.
static auto takeLink(dtMeshTile* tile, dtPoly* poly, const dtPolyRef to, const int edge) -> bool
{
    if (tile->linksFreeList == DT_NULL_LINK)
    {
        return false;
    }

    const unsigned int idx = tile->linksFreeList;
    tile->linksFreeList    = tile->links[idx].next;
    dtLink& link           = tile->links[idx];
    link.ref               = to;
    link.edge              = static_cast<unsigned char>(edge);
    link.side              = 0xff;
    link.bmin              = 0;
    link.bmax              = 255;
    link.next              = poly->firstLink;
    poly->firstLink        = idx;
    return true;
}

static std::map<std::string, std::vector<std::array<float, 3>>> seamList;                                            // per nav file: where seams were bridged (FFXI)
static const bool                                               noSeams = std::getenv("NAVPATH_NOSEAMS") != nullptr; // as the server: no seam bridged

static auto bridgeSeams(dtNavMesh* m, std::vector<std::array<float, 3>>* where) -> int
{
    struct Edge
    {
        dtMeshTile* tile;
        dtPoly*     poly;
        dtPolyRef   ref;
        int         edge;
        float       a[3];
        float       b[3];
    };

    std::vector<Edge> open;
    const dtNavMesh&  cm = *m;
    for (int i = 0; i < cm.getMaxTiles(); ++i)
    {
        dtMeshTile* tile = const_cast<dtMeshTile*>(cm.getTile(i));
        if (!tile || !tile->header)
        {
            continue;
        }

        const dtPolyRef base = cm.getPolyRefBase(tile);
        for (int pi = 0; pi < tile->header->polyCount; ++pi)
        {
            dtPoly* p = &tile->polys[pi];
            if (p->getType() != DT_POLYTYPE_GROUND)
            {
                continue;
            }

            for (int j = 0; j < p->vertCount; ++j)
            {
                if (!(p->neis[j] & DT_EXT_LINK))
                {
                    continue;
                }

                bool linked = false;
                for (unsigned int l = p->firstLink; l != DT_NULL_LINK; l = tile->links[l].next)
                {
                    linked = linked || tile->links[l].edge == j;
                }

                if (linked)
                {
                    continue;
                }

                Edge e{ tile, p, base | static_cast<dtPolyRef>(pi), j, {}, {} };
                dtVcopy(e.a, &tile->verts[p->verts[j] * 3]);
                dtVcopy(e.b, &tile->verts[p->verts[(j + 1) % p->vertCount] * 3]);
                open.push_back(e);
            }
        }
    }

    std::map<std::pair<int, int>, std::vector<size_t>> grid;
    const auto                                         cellOf = [](const Edge& e)
    {
        return std::make_pair(static_cast<int>(std::floor((e.a[0] + e.b[0]) / 2 / 4)),
                              static_cast<int>(std::floor((e.a[2] + e.b[2]) / 2 / 4)));
    };

    for (size_t i = 0; i < open.size(); ++i)
    {
        grid[cellOf(open[i])].push_back(i);
    }

    int bridged = 0;
    for (Edge& e : open)
    {
        const auto c     = cellOf(e);
        dtPolyRef  best  = 0;
        float      bestD = kSeamGap;
        for (int dx = -2; dx <= 2; ++dx)
        {
            for (int dz = -2; dz <= 2; ++dz)
            {
                const auto it = grid.find({ c.first + dx, c.second + dz });
                if (it == grid.end())
                {
                    continue;
                }

                for (const size_t k : it->second)
                {
                    const Edge& o = open[k];
                    if (o.tile == e.tile)
                    {
                        continue;
                    }

                    // the closer end of each edge to the other edge, and the two midpoints
                    float mid[3];
                    dtVlerp(mid, o.a, o.b, 0.5f);
                    const float d = std::min({ segPointDist(e.a, e.b, o.a), segPointDist(e.a, e.b, o.b), segPointDist(e.a, e.b, mid) });
                    if (d < bestD)
                    {
                        bestD = d;
                        best  = o.ref;
                    }
                }
            }
        }

        if (best && takeLink(e.tile, e.poly, best, e.edge))
        {
            ++bridged;
            if (where)
            {
                where->push_back({ (e.a[0] + e.b[0]) / 2, -(e.a[1] + e.b[1]) / 2, -(e.a[2] + e.b[2]) / 2 });
            }
        }
    }

    return bridged;
}

// a link from ground poly `from` to poly `to` (anywhere), through from's edge nearest to `toward` (Detour coords).
// Returns false when the tile has no free link left.
static auto addLink(dtNavMesh* m, const dtPolyRef from, const dtPolyRef to, const float* toward) -> bool
{
    const dtMeshTile* ct = nullptr;
    const dtPoly*     cp = nullptr;
    if (dtStatusFailed(m->getTileAndPolyByRef(from, &ct, &cp)))
    {
        return false;
    }

    dtMeshTile* tile = const_cast<dtMeshTile*>(ct);
    dtPoly*     poly = const_cast<dtPoly*>(cp);
    for (unsigned int l = poly->firstLink; l != DT_NULL_LINK; l = tile->links[l].next)
    {
        if (tile->links[l].ref == to)
        {
            return true; // already linked
        }
    }

    int   edge  = 0;
    float bestD = 1e30f;
    for (int j = 0; j < poly->vertCount; ++j)
    {
        float mid[3];
        dtVlerp(mid, &tile->verts[poly->verts[j] * 3], &tile->verts[poly->verts[(j + 1) % poly->vertCount] * 3], 0.5f);
        const float d = dtVdistSqr(mid, toward);
        if (d < bestD)
        {
            bestD = d;
            edge  = j;
        }
    }

    return takeLink(tile, poly, to, edge);
}

static std::string collisionDir;

static auto slopeNy(const Tri& tri) -> float
{
    const float e1[3] = { tri.v[3] - tri.v[0], tri.v[4] - tri.v[1], tri.v[5] - tri.v[2] };
    const float e2[3] = { tri.v[6] - tri.v[0], tri.v[7] - tri.v[1], tri.v[8] - tri.v[2] };
    const float n[3]  = { e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2], e1[0] * e2[1] - e1[1] * e2[0] };
    const float len   = std::sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]);
    if (len > 0)
    {
        return std::fabs(n[1]) / len;
    }

    return 0;
}

// the wall rule for one jump link with ends u (upper) and l (lower), FFXI coordinates: the server's own (bots.cpp dropClear, and
// travel_path.h MaxFall and MaxReach), or the table promises ways no body takes (the hollows of Western Altepa)
static auto throughWall(const Collision& c, const float* u, const float* l) -> bool
{
    const float p[3] = { u[0], u[1] - 1.0f, u[2] };
    const float q[3] = { l[0], u[1] - 1.0f, l[2] };
    return firstHit(c, p, q) >= 0 || l[1] - u[1] > 10.0f || std::hypot(l[0] - u[0], l[2] - u[2]) > 4.5f;
}

static std::map<std::string, std::vector<std::array<float, 6>>> wallLinks; // per nav file: the links closed

static float             climbUp      = 0.0f; // jump links rising at most this much stay two-way (argument 2)
static int               riseHist[11] = {};   // jump links by rise, half-yalm bins (the last: 5 and more)
static std::vector<Hand> noHands;

// Each jump link (an off-mesh connection, flagged JUMP for the bots' filter): closed by the wall rule or a hand
// "block", walked both ways by a hand "open", else one way down unless it rises at most climbUp. Returns the links made
// one way. The server builds every jump link two-way (navmesh_builder.cpp: "mirroring retail mob pathing"); a player
// can drop down a ledge but not climb it, so the low end's ground poly link into the connection is taken away. Detour y
// is up (the FFXI y flipped).
static auto shapeJumpLinks(dtNavMesh* m, const Collision& coll, std::vector<Hand>& hands, std::vector<std::array<float, 6>>& walls) -> int
{
    const dtNavMesh& cm     = *m;
    int              oneWay = 0;
    for (int i = 0; i < cm.getMaxTiles(); ++i)
    {
        const dtMeshTile* tile = cm.getTile(i);
        if (!tile || !tile->header)
        {
            continue;
        }

        const dtPolyRef base = cm.getPolyRefBase(tile);
        for (int c = 0; c < tile->header->offMeshConCount; ++c)
        {
            const unsigned short poly = tile->offMeshCons[c].poly;
            m->setPolyFlags(base | poly, tile->polys[poly].flags | kFlagJump);
            const dtPolyRef con    = base | poly;
            const dtPoly&   cp     = tile->polys[poly];
            const float     y0     = tile->verts[cp.verts[0] * 3 + 1];
            const float     y1     = tile->verts[cp.verts[1] * 3 + 1];
            const int       lowEnd = static_cast<int>(y0 > y1);
            const float     rise   = std::fabs(y0 - y1);
            ++riseHist[std::min(10, static_cast<int>(rise * 2))];
            // the wall rule: a link through a wall, a rail or a barricade is closed (a hand "open" still opens it).
            // Links the file already disables are left alone
            if (coll.ok && !(cp.flags & kFlagDisabled))
            {
                const float* vu = &tile->verts[cp.verts[1 - lowEnd] * 3];
                const float* vl = &tile->verts[cp.verts[lowEnd] * 3];
                // ends rounded to 0.01, as the research's lists printed them (so the rule reproduces conn/wall-links)
                const auto r2 = [](const float v)
                {
                    return std::round(v * 100.0f) / 100.0f;
                };
                const float uf[3] = { r2(vu[0]), r2(-vu[1]), r2(-vu[2]) };
                const float lf[3] = { r2(vl[0]), r2(-vl[1]), r2(-vl[2]) };
                if (throughWall(coll, uf, lf))
                {
                    m->setPolyFlags(con, tile->polys[poly].flags | kFlagDisabled);
                    walls.push_back({ uf[0], uf[1], uf[2], lf[0], lf[1], lf[2] });
                }
            }

            // hand entries: a link closed both ways, or one walked both ways (by bots too)
            bool         opened = false;
            const float* v0     = &tile->verts[cp.verts[0] * 3];
            const float* v1     = &tile->verts[cp.verts[1] * 3];
            for (Hand& h : hands)
            {
                const bool match = (sameEnd(h.a, v0) && sameEnd(h.b, v1)) || (sameEnd(h.a, v1) && sameEnd(h.b, v0));
                if ((h.op != "block" && h.op != "open") || !match)
                {
                    continue;
                }

                ++h.used;
                if (h.op == "block")
                {
                    m->setPolyFlags(con, tile->polys[poly].flags | kFlagDisabled);
                }
                else
                {
                    m->setPolyFlags(con, tile->polys[poly].flags & ~(kFlagJump | kFlagDisabled));
                    opened = true;
                }
            }

            if (opened || rise <= climbUp)
            {
                continue; // walked both ways, or a step a player can climb: two-way
            }

            dtPolyRef low = 0;
            for (unsigned int l = cp.firstLink; l != DT_NULL_LINK; l = tile->links[l].next)
            {
                if (tile->links[l].edge == lowEnd)
                {
                    low = tile->links[l].ref;
                }
            }

            const dtMeshTile* lt = nullptr;
            const dtPoly*     lp = nullptr;
            if (!low || dtStatusFailed(cm.getTileAndPolyByRef(low, &lt, &lp)))
            {
                continue;
            }

            dtMeshTile*  mt   = const_cast<dtMeshTile*>(lt);
            dtPoly*      mp   = const_cast<dtPoly*>(lp);
            unsigned int prev = DT_NULL_LINK;
            for (unsigned int l = mp->firstLink; l != DT_NULL_LINK; prev = l, l = mt->links[l].next)
            {
                if (mt->links[l].ref != con)
                {
                    continue;
                }

                if (prev == DT_NULL_LINK)
                {
                    mp->firstLink = mt->links[l].next;
                }
                else
                {
                    mt->links[prev].next = mt->links[l].next;
                }

                ++oneWay;
                break;
            }
        }
    }

    return oneWay;
}

// hand cuts (doors): ground polys with their centre within r of the point are closed
static void cutDoors(dtNavMesh* m, std::vector<Hand>& hands)
{
    const dtNavMesh& cm = *m;
    for (Hand& h : hands)
    {
        if (h.op != "cut")
        {
            continue;
        }

        for (int i = 0; i < cm.getMaxTiles(); ++i)
        {
            const dtMeshTile* tile = cm.getTile(i);
            if (!tile || !tile->header)
            {
                continue;
            }

            const dtPolyRef base = cm.getPolyRefBase(tile);
            for (int pi = 0; pi < tile->header->polyCount; ++pi)
            {
                const dtPoly& poly = tile->polys[pi];
                if (poly.getType() != DT_POLYTYPE_GROUND)
                {
                    continue;
                }

                float c[3] = { 0, 0, 0 };
                for (int k = 0; k < poly.vertCount; ++k)
                {
                    dtVadd(c, c, &tile->verts[poly.verts[k] * 3]);
                }

                dtVscale(c, c, 1.0f / poly.vertCount);
                const float dx = c[0] - h.a[0];
                const float dy = -c[1] - h.a[1];
                const float dz = -c[2] - h.a[2];
                if (dx * dx + dy * dy + dz * dz >= h.radius * h.radius)
                {
                    continue;
                }

                m->setPolyFlags(base | static_cast<dtPolyRef>(pi), poly.flags | kFlagDisabled);
                ++h.used;
            }
        }
    }
}

// hand bridges and one-way links: between the ground polys near each end
// The links hand bridges and one-ways added, per mesh: (from poly, to poly) -> the hand's point on each side
// (Detour coords). The server's mesh does not have them: a path that takes one is split there, and the body is placed
// across (a hop: the corner after it is marked)
static std::map<const dtNavMesh*, std::map<std::pair<dtPolyRef, dtPolyRef>, std::array<float, 6>>> handLinks;

static void addBridges(dtNavMesh* m, const std::string& name, std::vector<Hand>& hands)
{
    dtNavMeshQuery* q = dtAllocNavMeshQuery();
    if (!q || dtStatusFailed(q->init(m, 2048)))
    {
        dtFreeNavMeshQuery(q);
        return;
    }

    dtQueryFilter f;
    f.setIncludeFlags(0xFFFF);
    f.setExcludeFlags(kFlagDisabled);
    const float be[3] = { 1.0f, 1.5f, 1.0f };
    for (Hand& h : hands)
    {
        if (h.op != "bridge" && h.op != "oneway" && h.op != "hop")
        {
            continue;
        }

        float pa[3];
        float pb[3];
        toDt(h.a, pa);
        toDt(h.b, pb);
        dtPolyRef a[32];
        dtPolyRef b[32];
        int       na = 0;
        int       nb = 0;
        if (h.op == "hop")
        {
            float at[3];
            q->findNearestPoly(pa, be, &f, &a[0], at);
            q->findNearestPoly(pb, be, &f, &b[0], at);
            na = a[0] ? 1 : 0;
            nb = b[0] ? 1 : 0;
        }
        else
        {
            // As the server does (travel_path.h groundNear): the ground itself must come this near, not only its box. By the
            // box alone the table promised a way out of an Altepa hollow the server did not have
            const auto near = [&](const float* at, dtPolyRef* polys, int& count)
            {
                dtPolyRef found[64];
                int       n = 0;
                q->queryPolygons(at, be, &f, found, &n, 64);
                for (int i = 0; i < n && count < 32; ++i)
                {
                    const dtMeshTile* tile = nullptr;
                    const dtPoly*     poly = nullptr;
                    float             c[3];
                    if (dtStatusSucceed(m->getTileAndPolyByRef(found[i], &tile, &poly)) && poly->getType() == DT_POLYTYPE_GROUND &&
                        dtStatusSucceed(q->closestPointOnPoly(found[i], at, c, nullptr)) && std::abs(c[0] - at[0]) <= be[0] &&
                        std::abs(c[1] - at[1]) <= be[1] && std::abs(c[2] - at[2]) <= be[2])
                    {
                        polys[count++] = found[i];
                    }
                }
            };
            near(pa, a, na);
            near(pb, b, nb);
        }

        for (int i = 0; i < na; ++i)
        {
            for (int j = 0; j < nb; ++j)
            {
                if (a[i] == b[j])
                {
                    continue;
                }

                if (!addLink(m, a[i], b[j], pb))
                {
                    std::fprintf(stderr, "HANDFULL %s %s: no free link\n", name.c_str(), h.op.c_str());
                    continue;
                }

                handLinks[m][{ a[i], b[j] }] = { pa[0], pa[1], pa[2], pb[0], pb[1], pb[2] };
                ++h.used;
                if (h.op != "bridge")
                {
                    continue;
                }

                if (!addLink(m, b[j], a[i], pa))
                {
                    std::fprintf(stderr, "HANDFULL %s %s: no free link\n", name.c_str(), h.op.c_str());
                    continue;
                }

                handLinks[m][{ b[j], a[i] }] = { pb[0], pb[1], pb[2], pa[0], pa[1], pa[2] };

                ++h.used;
            }
        }
    }

    dtFreeNavMeshQuery(q);
}

static auto loadMesh(const std::string& fn) -> dtNavMesh*
{
    const std::string  name  = baseName(fn);
    std::vector<Hand>& hands = [&]() -> std::vector<Hand>&
    {
        const auto hit = hand.find(name);
        if (hit != hand.end())
        {
            return hit->second;
        }

        return noHands;
    }();

    dtNavMesh* m = readNavFile(fn);
    if (!m)
    {
        return nullptr;
    }

    Collision coll;
    if (collisionDir != "-")
    {
        readCollision(collisionDir + name.substr(0, name.size() - 4) + ".ximesh", coll);
    }

    auto&     walls  = wallLinks[name];
    const int oneWay = shapeJumpLinks(m, coll, hands, walls);
    const int seams  = noSeams ? 0 : bridgeSeams(m, &seamList[name]);
    cutDoors(m, hands);
    if (!hands.empty())
    {
        addBridges(m, name, hands);
    }

    for (const Hand& h : hands)
    {
        if (h.op != "snap")
        {
            std::fprintf(stderr, "HAND %s %s %d %.1f %.1f %.1f\n", name.c_str(), h.op.c_str(), h.used, h.a[0], h.a[1], h.a[2]);
        }
    }

    const char* checked = "nocollision";
    if (coll.ok)
    {
        checked = "checked";
    }

    std::fprintf(stderr, "WALL %s %d %s\n", name.c_str(), static_cast<int>(walls.size()), checked);
    std::fprintf(stderr, "%s: %d jump links made one way (down), %d through walls closed, %d tile seams bridged\n", fn.c_str(), oneWay, static_cast<int>(walls.size()), seams);
    return m;
}

static auto getMesh(const std::string& fn) -> Mesh*
{
    const auto it = cache.find(fn);
    if (it != cache.end())
    {
        if (it->second.mesh)
        {
            return &it->second;
        }

        return nullptr;
    }

    Mesh m;
    m.mesh = loadMesh(fn);
    if (m.mesh)
    {
        m.bigQ = dtAllocNavMeshQuery();
        m.srvQ = dtAllocNavMeshQuery();
        if (!m.bigQ || !m.srvQ || dtStatusFailed(m.bigQ->init(m.mesh, 65000)) || dtStatusFailed(m.srvQ->init(m.mesh, 2048)))
        {
            dtFreeNavMeshQuery(m.bigQ);
            dtFreeNavMeshQuery(m.srvQ);
            dtFreeNavMesh(m.mesh);
            m = Mesh{};
        }
    }

    cache[fn] = m;
    if (m.mesh)
    {
        return &cache[fn];
    }

    return nullptr;
}

// the polys reachable from a start poly (directed, over links that pass the filter), cached per mesh, start and filter.
// Emptied between query lines once it holds kReachCacheMax sets: each set can hold a whole area's polys, and
// a run with many different start polys grew it past 12 GB
constexpr size_t                                                                                        kReachCacheMax = 256;
static std::map<std::tuple<const dtNavMesh*, dtPolyRef, unsigned short>, std::unordered_set<dtPolyRef>> reachCache;

static auto reachSet(const dtNavMesh* nav, const dtPolyRef a, const dtQueryFilter& filter) -> const std::unordered_set<dtPolyRef>&
{
    const auto key = std::make_tuple(nav, a, filter.getExcludeFlags());
    const auto it  = reachCache.find(key);
    if (it != reachCache.end())
    {
        return it->second;
    }

    std::unordered_set<dtPolyRef>& seen = reachCache[key];
    seen.insert(a);
    std::deque<dtPolyRef> q{ a };
    while (!q.empty())
    {
        const dtPolyRef r = q.front();
        q.pop_front();
        const dtMeshTile* t = nullptr;
        const dtPoly*     p = nullptr;
        if (dtStatusFailed(nav->getTileAndPolyByRef(r, &t, &p)))
        {
            continue;
        }

        for (unsigned int i = p->firstLink; i != DT_NULL_LINK; i = t->links[i].next)
        {
            const dtPolyRef   n  = t->links[i].ref;
            const dtMeshTile* nt = nullptr;
            const dtPoly*     np = nullptr;
            if (!n || seen.count(n) || dtStatusFailed(nav->getTileAndPolyByRef(n, &nt, &np)) || !filter.passFilter(n, nt, np))
            {
                continue;
            }

            seen.insert(n);
            q.push_back(n);
        }
    }

    return seen;
}

static int lastIslandS = 0;
static int lastIslandE = 0;

static auto reachable(const dtNavMesh* nav, const dtPolyRef a, const dtPolyRef b, const dtQueryFilter& filter) -> bool
{
    const auto& fs = reachSet(nav, a, filter);
    const auto& bs = reachSet(nav, b, filter);
    lastIslandS    = static_cast<int>(fs.size());
    lastIslandE    = static_cast<int>(bs.size());
    return fs.count(b) > 0;
}

static auto pathLen(const float* pts, const int n, const bool twoD) -> double
{
    double s = 0;
    for (int i = 1; i < n; ++i)
    {
        const double dx = pts[i * 3] - pts[(i - 1) * 3];
        double       dy = 0;
        if (!twoD)
        {
            dy = pts[i * 3 + 1] - pts[(i - 1) * 3 + 1];
        }

        const double dz = pts[i * 3 + 2] - pts[(i - 1) * 3 + 2];
        s += std::sqrt(dx * dx + dy * dy + dz * dz);
    }

    return s;
}

// the mesh vertices of a set of polys, leaving out those of `skip` (if any)
static auto polyVerts(const dtNavMesh* nav, const std::unordered_set<dtPolyRef>& set, const std::unordered_set<dtPolyRef>* skip) -> std::vector<std::array<float, 3>>
{
    std::vector<std::array<float, 3>> out;
    for (const dtPolyRef r : set)
    {
        const dtMeshTile* t = nullptr;
        const dtPoly*     p = nullptr;
        if ((skip && skip->count(r)) || dtStatusFailed(nav->getTileAndPolyByRef(r, &t, &p)))
        {
            continue;
        }

        for (int i = 0; i < p->vertCount; ++i)
        {
            const float* v = &t->verts[p->verts[i] * 3];
            out.push_back({ v[0], v[1], v[2] });
        }
    }

    return out;
}

// the closest pair of mesh vertices between two sets of polys (3D), with the distance across and up or down
static void islandGap(const dtNavMesh* nav, const std::unordered_set<dtPolyRef>& a, const std::unordered_set<dtPolyRef>& b, const char* tag)
{
    const auto va = polyVerts(nav, a, nullptr);
    const auto vb = polyVerts(nav, b, &a);
    if (va.empty() || vb.empty())
    {
        std::printf("%s\tnone\n", tag);
        std::fflush(stdout);
        return;
    }

    double               best = 1e18;
    std::array<float, 3> pa{};
    std::array<float, 3> pb{};
    for (const float cell : { 2.0f, 8.0f, 32.0f, 128.0f, 512.0f, 4096.0f })
    {
        std::map<std::pair<int, int>, std::vector<size_t>> grid;
        for (size_t i = 0; i < vb.size(); ++i)
        {
            grid[{ static_cast<int>(std::floor(vb[i][0] / cell)), static_cast<int>(std::floor(vb[i][2] / cell)) }].push_back(i);
        }

        for (const auto& v : va)
        {
            const int cx = static_cast<int>(std::floor(v[0] / cell));
            const int cz = static_cast<int>(std::floor(v[2] / cell));
            for (int dx = -1; dx <= 1; ++dx)
            {
                for (int dz = -1; dz <= 1; ++dz)
                {
                    const auto it = grid.find({ cx + dx, cz + dz });
                    if (it == grid.end())
                    {
                        continue;
                    }

                    for (const size_t i : it->second)
                    {
                        const double ddx = vb[i][0] - v[0];
                        const double ddy = vb[i][1] - v[1];
                        const double ddz = vb[i][2] - v[2];
                        const double d   = ddx * ddx + ddy * ddy + ddz * ddz;
                        if (d < best)
                        {
                            best = d;
                            pa   = v;
                            pb   = vb[i];
                        }
                    }
                }
            }
        }

        if (std::sqrt(best) <= cell)
        {
            break;
        }
    }

    const double across = std::sqrt((pb[0] - pa[0]) * (pb[0] - pa[0]) + (pb[2] - pa[2]) * (pb[2] - pa[2]));
    std::printf("%s\tgap\t%.1f\t%.1f\t%.1f\t%.1f,%.1f,%.1f\t%.1f,%.1f,%.1f\n", tag, std::sqrt(best), across, std::fabs(pb[1] - pa[1]), pa[0], -pa[1], -pa[2], pb[0], -pb[1], -pb[2]);
    std::fflush(stdout);
}

// ground poly groups: polys joined by ground links (no jump links, no DISABLED polys), undirected; per mesh
static std::map<const dtNavMesh*, std::map<dtPolyRef, std::pair<int, int>>> groupCache; // poly -> (group, size)

static auto isOpenGround(const dtPoly* p) -> bool
{
    return p->getType() == DT_POLYTYPE_GROUND && !(p->flags & kFlagDisabled);
}

static auto groupsOf(const dtNavMesh* nav) -> const std::map<dtPolyRef, std::pair<int, int>>&
{
    const auto it = groupCache.find(nav);
    if (it != groupCache.end())
    {
        return it->second;
    }

    auto&                    out = groupCache[nav];
    std::map<dtPolyRef, int> grp;
    std::vector<int>         sizes;
    for (int i = 0; i < nav->getMaxTiles(); ++i)
    {
        const dtMeshTile* t = nav->getTile(i);
        if (!t || !t->header)
        {
            continue;
        }

        const dtPolyRef base = nav->getPolyRefBase(t);
        for (int p = 0; p < t->header->polyCount; ++p)
        {
            const dtPolyRef r0 = base | static_cast<dtPolyRef>(p);
            if (!isOpenGround(&t->polys[p]) || grp.count(r0))
            {
                continue;
            }

            const int g = static_cast<int>(sizes.size());
            sizes.push_back(0);
            std::deque<dtPolyRef> q{ r0 };
            grp[r0] = g;
            while (!q.empty())
            {
                const dtPolyRef r = q.front();
                q.pop_front();
                ++sizes[g];
                const dtMeshTile* rt = nullptr;
                const dtPoly*     rp = nullptr;
                if (dtStatusFailed(nav->getTileAndPolyByRef(r, &rt, &rp)))
                {
                    continue;
                }

                for (unsigned int l = rp->firstLink; l != DT_NULL_LINK; l = rt->links[l].next)
                {
                    const dtPolyRef   n  = rt->links[l].ref;
                    const dtMeshTile* nt = nullptr;
                    const dtPoly*     np = nullptr;
                    if (!n || grp.count(n) || dtStatusFailed(nav->getTileAndPolyByRef(n, &nt, &np)) || !isOpenGround(np))
                    {
                        continue;
                    }

                    grp[n] = g;
                    q.push_back(n);
                }
            }
        }
    }

    // links are stored per poly: a one-sided link (a hand one-way) can split a group in two; join them
    bool changed = true;
    while (changed)
    {
        changed = false;
        for (auto& [r, g] : grp)
        {
            const dtMeshTile* rt = nullptr;
            const dtPoly*     rp = nullptr;
            if (dtStatusFailed(nav->getTileAndPolyByRef(r, &rt, &rp)))
            {
                continue;
            }

            for (unsigned int l = rp->firstLink; l != DT_NULL_LINK; l = rt->links[l].next)
            {
                const auto o = grp.find(rt->links[l].ref);
                if (o == grp.end() || o->second == g)
                {
                    continue;
                }

                const int from = std::max(g, o->second);
                const int to   = std::min(g, o->second);
                for (auto& [r2, g2] : grp)
                {
                    if (g2 == from)
                    {
                        g2 = to;
                    }
                }

                sizes[to] += sizes[from];
                sizes[from] = 0;
                changed     = true;
            }
        }
    }

    for (const auto& [r, g] : grp)
    {
        out[r] = { g, sizes[g] };
    }

    return out;
}

// the re-snap rule (hand "snap"): of the ground polys within radius across and 10 yalms up and down of p, the group
// with the most polys; the nearest point on it. Returns false (keep the default snap) when no poly is near.
static auto resnap(Mesh* m, const dtQueryFilter& filter, const float* p, const float radius, dtPolyRef* ref, float* pt, const bool print) -> bool
{
    const float ext[3] = { radius, 10.0f, radius };
    dtPolyRef   polys[512];
    int         n = 0;
    m->bigQ->queryPolygons(p, ext, &filter, polys, &n, 512);
    const auto&        groups = groupsOf(m->mesh);
    std::map<int, int> sizeOf;
    for (int i = 0; i < n; ++i)
    {
        const auto it = groups.find(polys[i]);
        if (it != groups.end())
        {
            sizeOf[it->second.first] = it->second.second;
        }
    }

    int bestG = -1;
    for (const auto& [g, sz] : sizeOf)
    {
        if (bestG < 0 || sz > sizeOf[bestG])
        {
            bestG = g;
        }
    }

    // the point of group g nearest to p: its distance (1e30 when none), the point and poly into bp and br
    const auto nearestOf = [&](const int g, float* bp, dtPolyRef* br)
    {
        float bd = 1e30f;
        for (int i = 0; i < n; ++i)
        {
            const auto it = groups.find(polys[i]);
            if (it == groups.end() || it->second.first != g)
            {
                continue;
            }

            float c[3];
            m->bigQ->closestPointOnPoly(polys[i], p, c, nullptr);
            if (dtVdist(c, p) < bd)
            {
                bd = dtVdist(c, p);
                dtVcopy(bp, c);
                *br = polys[i];
            }
        }

        return bd;
    };

    for (const auto& [g, sz] : sizeOf)
    {
        if (!print)
        {
            break;
        }

        float       bp[3] = {};
        dtPolyRef   br    = 0;
        const float bd    = nearestOf(g, bp, &br);
        std::printf("group %d size %d nearest %.1f,%.1f,%.1f dist %.1f\n", g, sz, bp[0], -bp[1], -bp[2], bd);
    }

    if (bestG < 0)
    {
        return false;
    }

    nearestOf(bestG, pt, ref);
    return true;
}

static auto snapEntry(const std::string& fn, const float* s) -> const Hand*
{
    const auto hit = hand.find(baseName(fn));
    if (hit == hand.end())
    {
        return nullptr;
    }

    for (Hand& h : hit->second)
    {
        if (h.op == "snap" && std::fabs(h.a[0] - s[0]) < 0.05f && std::fabs(h.a[1] - s[1]) < 0.05f && std::fabs(h.a[2] - s[2]) < 0.05f)
        {
            ++h.used;
            return &h;
        }
    }

    return nullptr;
}

// the corner points of a found corridor, Detour coords, or 0 when Detour gives none
static auto straightPath(dtNavMeshQuery* q, const float* sn, const float* en, std::vector<dtPolyRef>& corridor, const int npolys, std::vector<float>& straight, const int maxPts, unsigned char* flags = nullptr) -> int
{
    int nstr = 0;
    if (dtStatusFailed(q->findStraightPath(sn, en, corridor.data(), npolys, straight.data(), flags, nullptr, &nstr, maxPts)))
    {
        return 0;
    }

    return nstr;
}

static std::string navDir;

// a point on poly `ref` near p (Detour coords), moved up to `in` yalms toward the poly's centre: a spot clearly on that side
static void insidePoint(dtNavMeshQuery* q, const dtNavMesh* nav, const dtPolyRef ref, const float* p, const float in, float* out)
{
    q->closestPointOnPoly(ref, p, out, nullptr);
    const dtMeshTile* t  = nullptr;
    const dtPoly*     pl = nullptr;
    if (dtStatusFailed(nav->getTileAndPolyByRef(ref, &t, &pl)) || pl->vertCount == 0)
    {
        return;
    }

    float c[3] = { 0, 0, 0 };
    for (int k = 0; k < pl->vertCount; ++k)
    {
        dtVadd(c, c, &t->verts[pl->verts[k] * 3]);
    }

    dtVscale(c, c, 1.0f / pl->vertCount);
    const float d = dtVdist2D(out, c);
    if (d > 0.01f)
    {
        float tgt[3];
        dtVlerp(tgt, out, c, std::min(1.0f, in / d));
        q->closestPointOnPoly(ref, tgt, out, nullptr);
    }
}

// The corners of a corridor (Detour coords into straight, flags), split where it takes a hand link: the straight path up
// to a spot on the near side of the link, then from a spot on its far side. hops: the corner indexes of those far-side
// spots (the body is placed there from the corner before). Returns the corner count.
static auto cornersWithHops(dtNavMeshQuery* q, const dtNavMesh* nav, const float* sn, const float* en, std::vector<dtPolyRef>& corridor, const int npolys, std::vector<float>& straight, std::vector<unsigned char>& flags, std::vector<int>& hops) -> int
{
    hops.clear();
    const auto hl = handLinks.find(nav);
    int        n  = 0;
    int        s0 = 0;
    float      cur[3];
    dtVcopy(cur, sn);
    std::vector<float>         piece(straight.size());
    std::vector<unsigned char> pf(flags.size());
    const auto                 append = [&](const float* from, const float* to, const int first, const int count, const bool hop)
    {
        int ns = 0;
        if (dtStatusFailed(q->findStraightPath(from, to, corridor.data() + first, count, piece.data(), pf.data(), nullptr, &ns, static_cast<int>(piece.size()) / 3)))
        {
            return false;
        }

        if (hop)
        {
            hops.push_back(n);
        }

        for (int i = 0; i < ns && n < static_cast<int>(flags.size()); ++i, ++n)
        {
            dtVcopy(&straight[n * 3], &piece[i * 3]);
            flags[n] = pf[i];
        }

        return true;
    };
    bool hopNext = false;
    for (int k = 0; hl != handLinks.end() && k + 1 < npolys; ++k)
    {
        const auto it = hl->second.find({ corridor[k], corridor[k + 1] });
        if (it == hl->second.end())
        {
            continue;
        }

        float a[3];
        float b[3];
        insidePoint(q, nav, corridor[k], &it->second[0], 0.75f, a);
        insidePoint(q, nav, corridor[k + 1], &it->second[3], 0.75f, b);
        if (!append(cur, a, s0, k + 1 - s0, hopNext))
        {
            return 0;
        }

        dtVcopy(cur, b);
        s0      = k + 1;
        hopNext = true;
    }

    if (!append(cur, en, s0, npolys - s0, hopNext))
    {
        return 0;
    }

    return n;
}

static void printDiagnostics(const std::string& mode, std::istringstream& ss)
{
    const float ext[3]    = { 2.5f, 5.0f, 2.5f };
    const float bigExt[3] = { 30.0f, 60.0f, 30.0f };
    std::string nfn;
    float       p[3];
    float       r = 0;
    ss >> nfn >> p[0] >> p[1] >> p[2] >> r;
    Mesh* dm = getMesh(navDir + nfn);
    if (!dm)
    {
        std::printf("noload\n");
        std::fflush(stdout);
        return;
    }

    dtQueryFilter filter;
    filter.setIncludeFlags(0xFFFF);
    filter.setExcludeFlags(kFlagDisabled);
    float pd[3];
    toDt(p, pd);
    if (mode == "SNAP")
    {
        dtPolyRef ref = 0;
        float     sn[3];
        dm->bigQ->findNearestPoly(pd, ext, &filter, &ref, sn);
        if (!ref)
        {
            dm->bigQ->findNearestPoly(pd, bigExt, &filter, &ref, sn);
        }

        const auto& groups = groupsOf(dm->mesh);
        const auto  it     = groups.find(ref);
        int         group  = -1;
        int         size   = 0;
        if (it != groups.end())
        {
            group = it->second.first;
            size  = it->second.second;
        }

        std::printf("snap %.1f,%.1f,%.1f group %d size %d\n", sn[0], -sn[1], -sn[2], group, size);
        dtPolyRef rr = 0;
        float     rp[3];
        if (resnap(dm, filter, pd, r, &rr, rp, true))
        {
            std::printf("resnap %.1f,%.1f,%.1f\n", rp[0], -rp[1], -rp[2]);
        }
    }
    else
    {
        const dtNavMesh& cm = *dm->mesh;
        for (int i = 0; i < cm.getMaxTiles(); ++i)
        {
            const dtMeshTile* t = cm.getTile(i);
            if (!t || !t->header)
            {
                continue;
            }

            for (int c = 0; c < t->header->offMeshConCount; ++c)
            {
                const dtPoly& cp = t->polys[t->offMeshCons[c].poly];
                const float*  a  = &t->verts[cp.verts[0] * 3];
                const float*  b  = &t->verts[cp.verts[1] * 3];
                const float   da = std::hypot(a[0] - pd[0], a[2] - pd[2]);
                const float   db = std::hypot(b[0] - pd[0], b[2] - pd[2]);
                if (std::min(da, db) > r)
                {
                    continue;
                }

                std::printf("link %.1f,%.1f,%.1f %.1f,%.1f,%.1f rise %.2f flags %d\n", a[0], -a[1], -a[2], b[0], -b[1], -b[2], std::fabs(a[1] - b[1]), cp.flags);
            }
        }
    }

    std::printf("end\n");
    std::fflush(stdout);
}

// ------------------------------------------------------------------------------------------------- regions
// The walkable regions of an area, for region-aware routing (travel zones research). Every open ground poly gets two
// numbers: its region with every link the table counts ("all": strongly connected parts of the directed poly graph,
// jump links one way down unless they rise at most climb, walls, hand entries, seams as configured), and its bot part
// (the same without jump links: what a body walks with ledge protection). A poly index is its place in tile order, the
// same for REGIONS and LOCATE of one run.
//   REGIONS <navfile>   prints "poly <idx> <all> <bot> <minx> <miny> <minz> <maxx> <maxy> <maxz> <area>" (FFXI coords,
//                       area in square yalms, top view) for every open ground poly; then "link <a> <b> <kind> ax,ay,az
//                       bx,by,bz" for every link from poly a to poly b whose bot parts differ (kind: jump = through a
//                       jump link, ground = a ground link between bot parts: a seam or a hand entry); then "end"
//   LOCATE <navfile> x y z tag   prints "tag <idx> <dist> sx,sy,sz" (the nearest open ground poly, extents 2.5/5/2.5
//                       then 30/60/30; idx -1: none)
//   SEAMS <navfile>     prints "seam x y z" for each tile seam bridged, then "end"
struct PolyIndex
{
    std::vector<dtPolyRef>             refs;
    std::unordered_map<dtPolyRef, int> index;
};

static std::map<const dtNavMesh*, PolyIndex> polyIndexCache;

static auto polyIndexOf(const dtNavMesh* nav) -> const PolyIndex&
{
    auto it = polyIndexCache.find(nav);
    if (it != polyIndexCache.end())
    {
        return it->second;
    }

    PolyIndex& pi = polyIndexCache[nav];
    for (int i = 0; i < nav->getMaxTiles(); ++i)
    {
        const dtMeshTile* t = nav->getTile(i);
        if (!t || !t->header)
        {
            continue;
        }

        const dtPolyRef base = nav->getPolyRefBase(t);
        for (int p = 0; p < t->header->polyCount; ++p)
        {
            const dtPolyRef r = base | static_cast<dtPolyRef>(p);
            pi.index[r]       = static_cast<int>(pi.refs.size());
            pi.refs.push_back(r);
        }
    }

    return pi;
}

// strongly connected parts over links that pass the filter (iterative Tarjan); -1 for polys the filter refuses
static auto sccOf(const dtNavMesh* nav, const dtQueryFilter& filter) -> std::vector<int>
{
    const PolyIndex&              pi = polyIndexOf(nav);
    const int                     n  = static_cast<int>(pi.refs.size());
    std::vector<std::vector<int>> adj(n);
    std::vector<char>             ok(n, 0);
    for (int i = 0; i < n; ++i)
    {
        const dtMeshTile* t = nullptr;
        const dtPoly*     p = nullptr;
        if (dtStatusFailed(nav->getTileAndPolyByRef(pi.refs[i], &t, &p)) || !filter.passFilter(pi.refs[i], t, p))
        {
            continue;
        }

        ok[i] = 1;
        for (unsigned int l = p->firstLink; l != DT_NULL_LINK; l = t->links[l].next)
        {
            const auto o = pi.index.find(t->links[l].ref);
            if (o != pi.index.end())
            {
                adj[i].push_back(o->second);
            }
        }
    }

    for (int i = 0; i < n; ++i)
    {
        adj[i].erase(std::remove_if(adj[i].begin(), adj[i].end(), [&](const int j)
                                    {
                                        return !ok[j];
                                    }),
                     adj[i].end());
    }

    std::vector<int>                    comp(n, -1), low(n, 0), num(n, -1), stack;
    std::vector<char>                   on(n, 0);
    int                                 counter = 0, comps = 0;
    std::vector<std::pair<int, size_t>> call;
    for (int s = 0; s < n; ++s)
    {
        if (!ok[s] || num[s] >= 0)
        {
            continue;
        }

        call.push_back({ s, 0 });
        num[s] = low[s] = counter++;
        stack.push_back(s);
        on[s] = 1;
        while (!call.empty())
        {
            auto& [v, k] = call.back();
            if (k < adj[v].size())
            {
                const int w = adj[v][k++];
                if (num[w] < 0)
                {
                    num[w] = low[w] = counter++;
                    stack.push_back(w);
                    on[w] = 1;
                    call.push_back({ w, 0 });
                }
                else if (on[w])
                {
                    low[v] = std::min(low[v], num[w]);
                }

                continue;
            }

            if (low[v] == num[v])
            {
                int w = -1;
                do
                {
                    w = stack.back();
                    stack.pop_back();
                    on[w]   = 0;
                    comp[w] = comps;
                } while (w != v);
                ++comps;
            }

            const int done = v;
            call.pop_back();
            if (!call.empty())
            {
                low[call.back().first] = std::min(low[call.back().first], low[done]);
            }
        }
    }

    return comp;
}

static void printRegions(const std::string& mode, std::istringstream& ss)
{
    std::string nfn;
    ss >> nfn;
    Mesh* dm = getMesh(navDir + nfn);
    if (!dm)
    {
        std::printf("noload\n");
        std::fflush(stdout);
        return;
    }

    const dtNavMesh& nav = *dm->mesh;
    if (mode == "SEAMS")
    {
        for (const auto& w : seamList[nfn])
        {
            std::printf("seam %.2f %.2f %.2f\n", w[0], w[1], w[2]);
        }

        std::printf("end\n");
        std::fflush(stdout);
        return;
    }

    dtQueryFilter all;
    all.setIncludeFlags(0xFFFF);
    all.setExcludeFlags(kFlagDisabled);
    if (mode == "LOCATE")
    {
        float       p[3];
        std::string tag;
        ss >> p[0] >> p[1] >> p[2] >> tag;
        float pd[3];
        toDt(p, pd);
        const float   ext[3]    = { 2.5f, 5.0f, 2.5f };
        const float   bigExt[3] = { 30.0f, 60.0f, 30.0f };
        dtQueryFilter ground;
        ground.setIncludeFlags(0xFFFF);
        ground.setExcludeFlags(kFlagDisabled | kFlagJump);
        dtPolyRef r     = 0;
        float     sn[3] = {};
        dm->bigQ->findNearestPoly(pd, ext, &ground, &r, sn);
        if (!r)
        {
            dm->bigQ->findNearestPoly(pd, bigExt, &ground, &r, sn);
        }

        const PolyIndex& pi = polyIndexOf(&nav);
        const auto       it = pi.index.find(r);
        if (!r || it == pi.index.end())
        {
            std::printf("%s\t-1\n", tag.c_str());
        }
        else
        {
            std::printf("%s\t%d\t%.2f\t%.2f,%.2f,%.2f\n", tag.c_str(), it->second, dtVdist(pd, sn), sn[0], -sn[1], -sn[2]);
        }

        std::fflush(stdout);
        return;
    }

    dtQueryFilter bot;
    bot.setIncludeFlags(0xFFFF);
    bot.setExcludeFlags(kFlagDisabled | kFlagJump);
    const std::vector<int> ca = sccOf(&nav, all);
    const std::vector<int> cb = sccOf(&nav, bot);
    const PolyIndex&       pi = polyIndexOf(&nav);
    for (size_t i = 0; i < pi.refs.size(); ++i)
    {
        const dtMeshTile* t = nullptr;
        const dtPoly*     p = nullptr;
        if (ca[i] < 0 || dtStatusFailed(nav.getTileAndPolyByRef(pi.refs[i], &t, &p)) || p->getType() != DT_POLYTYPE_GROUND)
        {
            continue;
        }

        float mn[3] = { 1e9f, 1e9f, 1e9f }, mx[3] = { -1e9f, -1e9f, -1e9f };
        float area = 0;
        for (int k = 0; k < p->vertCount; ++k)
        {
            const float* v    = &t->verts[p->verts[k] * 3];
            const float* w    = &t->verts[p->verts[(k + 1) % p->vertCount] * 3];
            const float  f[3] = { v[0], -v[1], -v[2] };
            for (int d = 0; d < 3; ++d)
            {
                mn[d] = std::min(mn[d], f[d]);
                mx[d] = std::max(mx[d], f[d]);
            }

            area += v[0] * w[2] - w[0] * v[2];
        }

        std::printf("poly %d %d %d %.1f %.1f %.1f %.1f %.1f %.1f %.1f\n", static_cast<int>(i), ca[i], cb[i], mn[0], mn[1], mn[2], mx[0], mx[1], mx[2], std::fabs(area) / 2);
    }

    // links between bot parts: from a ground poly, through a jump link (the connection poly) or straight to a ground poly
    for (size_t i = 0; i < pi.refs.size(); ++i)
    {
        const dtMeshTile* t = nullptr;
        const dtPoly*     p = nullptr;
        if (ca[i] < 0 || dtStatusFailed(nav.getTileAndPolyByRef(pi.refs[i], &t, &p)) || p->getType() != DT_POLYTYPE_GROUND)
        {
            continue;
        }

        for (unsigned int l = p->firstLink; l != DT_NULL_LINK; l = t->links[l].next)
        {
            const auto o = pi.index.find(t->links[l].ref);
            if (o == pi.index.end() || ca[o->second] < 0)
            {
                continue;
            }

            const dtMeshTile* nt = nullptr;
            const dtPoly*     np = nullptr;
            nav.getTileAndPolyByRef(t->links[l].ref, &nt, &np);
            if (np->getType() == DT_POLYTYPE_OFFMESH_CONNECTION)
            {
                // the far end: the connection's link that is not back to this poly
                for (unsigned int l2 = np->firstLink; l2 != DT_NULL_LINK; l2 = nt->links[l2].next)
                {
                    const auto f = pi.index.find(nt->links[l2].ref);
                    if (f == pi.index.end() || f->second == static_cast<int>(i) || ca[f->second] < 0 || cb[f->second] == cb[i])
                    {
                        continue;
                    }

                    const float* a = &nt->verts[np->verts[0] * 3];
                    const float* b = &nt->verts[np->verts[1] * 3];
                    // a: the end on this poly's side
                    const int    e    = nt->links[l2].edge; // the far end's vertex
                    const float* far  = e == 0 ? a : b;
                    const float* near = e == 0 ? b : a;
                    std::printf("link %d %d jump %.1f,%.1f,%.1f %.1f,%.1f,%.1f\n", static_cast<int>(i), f->second, near[0], -near[1], -near[2], far[0], -far[1], -far[2]);
                }

                continue;
            }

            if (cb[o->second] == cb[i] || cb[i] < 0 || cb[o->second] < 0)
            {
                continue;
            }

            // a ground link between bot parts (a seam or a hand entry): the shared point, near the edge
            float c[3] = { 0, 0, 0 };
            for (int k = 0; k < np->vertCount; ++k)
            {
                dtVadd(c, c, &nt->verts[np->verts[k] * 3]);
            }

            dtVscale(c, c, 1.0f / np->vertCount);
            float d[3] = { 0, 0, 0 };
            for (int k = 0; k < p->vertCount; ++k)
            {
                dtVadd(d, d, &t->verts[p->verts[k] * 3]);
            }

            dtVscale(d, d, 1.0f / p->vertCount);
            std::printf("link %d %d ground %.1f,%.1f,%.1f %.1f,%.1f,%.1f\n", static_cast<int>(i), o->second, d[0], -d[1], -d[2], c[0], -c[1], -c[2]);
        }
    }

    std::printf("end\n");
    std::fflush(stdout);
}

auto main(int argc, char** argv) -> int
{
    if (argc > 1)
    {
        navDir = std::string(argv[1]) + "/";
    }

    if (argc > 2)
    {
        climbUp = static_cast<float>(std::atof(argv[2]));
    }

    if (argc > 3 && std::string(argv[3]) != "-")
    {
        loadHand(argv[3]);
    }

    collisionDir = navDir + "../ximeshes";
    if (argc > 4)
    {
        collisionDir = argv[4];
    }

    if (collisionDir != "-")
    {
        collisionDir += "/";
    }

    dtQueryFilter filter;
    filter.setIncludeFlags(0xFFFF);
    filter.setExcludeFlags(kFlagDisabled);
    dtQueryFilter botFilter;
    botFilter.setIncludeFlags(0xFFFF);
    botFilter.setExcludeFlags(kFlagDisabled | kFlagJump);
    const float                ext[3]    = { 2.5f, 5.0f, 2.5f };
    const float                bigExt[3] = { 30.0f, 60.0f, 30.0f };
    std::vector<dtPolyRef>     corridor(60000);
    std::vector<float>         straight(60000 * 3);
    std::vector<unsigned char> straightFlags(60000);
    std::string                line;
    while (std::getline(std::cin, line))
    {
        if (reachCache.size() >= kReachCacheMax)
        {
            reachCache.clear();
        }

        std::istringstream ss(line);
        const bool         gapMode = line.rfind("GAP ", 0) == 0;
        if (gapMode)
        {
            std::string skip;
            ss >> skip;
        }

        if (line.rfind("WALLS ", 0) == 0)
        {
            std::string mode;
            std::string nfn;
            ss >> mode >> nfn;
            if (!getMesh(navDir + nfn))
            {
                std::printf("noload\n");
                std::fflush(stdout);
                continue;
            }

            for (const auto& w : wallLinks[nfn])
            {
                std::printf("wall %.2f %.2f %.2f %.2f %.2f %.2f\n", w[0], w[1], w[2], w[3], w[4], w[5]);
            }

            std::printf("end\n");
            std::fflush(stdout);
            continue;
        }

        if (line.rfind("REGIONS ", 0) == 0 || line.rfind("LOCATE ", 0) == 0 || line.rfind("SEAMS ", 0) == 0)
        {
            std::string mode;
            ss >> mode;
            printRegions(mode, ss);
            continue;
        }

        if (line.rfind("LINKS ", 0) == 0 || line.rfind("SNAP ", 0) == 0)
        {
            std::string mode;
            ss >> mode;
            printDiagnostics(mode, ss);
            continue;
        }

        std::string fn;
        std::string tag;
        float       s[3];
        float       e[3];
        if (!(ss >> fn >> s[0] >> s[1] >> s[2] >> e[0] >> e[1] >> e[2]))
        {
            continue;
        }

        ss >> tag;
        const double st2d = std::sqrt((e[0] - s[0]) * (e[0] - s[0]) + (e[2] - s[2]) * (e[2] - s[2]));
        Mesh*        m    = getMesh(navDir + fn);
        if (!m)
        {
            std::printf("%s\tnoload\t%.1f\n", tag.c_str(), st2d);
            std::fflush(stdout);
            continue;
        }

        float     sd[3] = { s[0], -s[1], -s[2] };
        float     ed[3] = { e[0], -e[1], -e[2] };
        dtPolyRef sr    = 0;
        dtPolyRef er    = 0;
        float     sn[3] = {};
        float     en[3] = {};
        m->bigQ->findNearestPoly(sd, ext, &filter, &sr, sn);
        if (!sr)
        {
            m->bigQ->findNearestPoly(sd, bigExt, &filter, &sr, sn);
        }

        m->bigQ->findNearestPoly(ed, ext, &filter, &er, en);
        if (!er)
        {
            m->bigQ->findNearestPoly(ed, bigExt, &filter, &er, en);
        }

        // hand "snap" entries: the largest ground group near the point, not the nearest poly
        float*     raw[2]   = { s, e };
        float*     dt[2]    = { sd, ed };
        dtPolyRef* refs[2]  = { &sr, &er };
        float*     snaps[2] = { sn, en };
        for (int k = 0; k < 2; ++k)
        {
            const Hand* h = snapEntry(fn, raw[k]);
            if (!h)
            {
                continue;
            }

            float c[3];
            if (h->via)
            {
                toDt(h->b, c);
            }
            else
            {
                dtVcopy(c, dt[k]);
            }

            resnap(m, filter, c, h->radius, refs[k], snaps[k], false);
        }

        if (gapMode)
        {
            const bool none = !sr || !er || reachSet(m->mesh, sr, filter).count(er) > 0;
            if (none)
            {
                std::printf("%s\tnone\n", tag.c_str());
                std::fflush(stdout);
                continue;
            }

            islandGap(m->mesh, reachSet(m->mesh, sr, filter), reachSet(m->mesh, er, filter), tag.c_str());
            continue;
        }

        if (!sr)
        {
            std::printf("%s\tnostart\t%.1f\n", tag.c_str(), st2d);
            std::fflush(stdout);
            continue;
        }

        if (!er)
        {
            std::printf("%s\tnoend\t%.1f\n", tag.c_str(), st2d);
            std::fflush(stdout);
            continue;
        }

        const double snapS = dtVdist(sd, sn);
        const double snapE = dtVdist(ed, en);
        std::printf("%s\tok\t%.1f\t%.1f\t%.1f", tag.c_str(), st2d, snapS, snapE);
        std::string pts;
        std::string allPts;
        std::string allLinkCorners;
        std::string allHops;
        std::string botHops;
        for (const dtQueryFilter* fp : { &filter, &botFilter })
        {
            const dtQueryFilter& pass    = *fp;
            const bool           conn    = reachable(m->mesh, sr, er, pass);
            double               full    = 0;
            double               full2   = 0;
            int                  fullPts = 0;
            int                  npolys  = 0;
            if (conn && dtStatusSucceed(m->bigQ->findPath(sr, er, sn, en, &pass, corridor.data(), &npolys, static_cast<int>(corridor.size()))) && npolys > 0)
            {
                std::vector<int> hops;
                const int        nstr = cornersWithHops(m->bigQ, m->mesh, sn, en, corridor, npolys, straight, straightFlags, hops);
                if (nstr > 0)
                {
                    std::string& hopOut = fp == &filter ? allHops : botHops;
                    for (const int h : hops)
                    {
                        hopOut += (hopOut.empty() ? "" : ",") + std::to_string(h);
                    }

                    // (all links) the corners where a jump link starts: its upper end for a drop, its lower end for a climb
                    if (fp == &filter)
                    {
                        for (int i = 0; i < nstr; ++i)
                        {
                            if (straightFlags[i] & DT_STRAIGHTPATH_OFFMESH_CONNECTION)
                            {
                                if (!allLinkCorners.empty())
                                {
                                    allLinkCorners += ",";
                                }

                                allLinkCorners += std::to_string(i);
                            }
                        }
                    }

                    const float* last = &straight[(nstr - 1) * 3];
                    full              = pathLen(straight.data(), nstr, false);
                    full2             = pathLen(straight.data(), nstr, true);
                    fullPts           = nstr;
                    if (dtVdist(last, en) > 5.0f)
                    {
                        fullPts = -nstr; // the path stops short of the goal
                    }

                    std::string& out = [&]() -> std::string&
                    {
                        if (fp == &botFilter)
                        {
                            return pts;
                        }

                        return allPts;
                    }();

                    char buf[64];
                    for (int i = 0; i < nstr; ++i)
                    {
                        if (i > 0)
                        {
                            out += ";";
                        }

                        std::snprintf(buf, sizeof(buf), "%.1f,%.1f,%.1f", straight[i * 3], -straight[i * 3 + 1], -straight[i * 3 + 2]);
                        out += buf;
                    }
                }
            }

            // the server's limits
            int    srvOk  = 0;
            double srvLen = 0;
            npolys        = 0;
            if (dtStatusSucceed(m->srvQ->findPath(sr, er, sn, en, &pass, corridor.data(), &npolys, 512)) && npolys > 0)
            {
                const int nstr = straightPath(m->srvQ, sn, en, corridor, npolys, straight, 512);
                if (nstr > 0)
                {
                    srvOk  = static_cast<int>(dtVdist(&straight[(nstr - 1) * 3], en) <= 5.0f);
                    srvLen = pathLen(straight.data(), nstr, false);
                }
            }

            std::printf("\t%d\t%.1f\t%.1f\t%d\t%d\t%.1f\t%d\t%d", static_cast<int>(conn), full, full2, fullPts, srvOk, srvLen, lastIslandS, lastIslandE);
        }

        std::printf("\t%.2f,%.2f,%.2f\t%.2f,%.2f,%.2f\t%s\t%s\t%s\t%s\t%s\n", sn[0], -sn[1], -sn[2], en[0], -en[1], -en[2], pts.c_str(), allPts.c_str(), allLinkCorners.c_str(), botHops.c_str(), allHops.c_str());
    }

    for (const auto& [nav, list] : hand)
    {
        for (const Hand& h : list)
        {
            if (h.op == "snap")
            {
                std::fprintf(stderr, "HAND %s snap %d %.1f %.1f %.1f\n", nav.c_str(), h.used, h.a[0], h.a[1], h.a[2]);
            }
        }
    }

    std::fprintf(stderr, "jump links by rise (half yalms):");
    for (int i = 0; i <= 10; ++i)
    {
        std::fprintf(stderr, " %d", riseHist[i]);
    }

    std::fprintf(stderr, "\n");
    return 0;
}
