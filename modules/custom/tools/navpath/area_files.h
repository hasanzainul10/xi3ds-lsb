#pragma once

// What the offline tools of realistic travel read (navpath.cpp, navground.cpp): the hand file with the reviewed fixes of the
// walking maps, a walking map (navmeshes/<Zone>.nav) and a collision mesh (ximeshes/<Zone>.ximesh).
#include "DetourCommon.h"
#include "DetourNavMesh.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <sstream>
#include <string>
#include <utility>
#include <vector>
#include <zlib.h>

// the poly flags the server's navmesh uses (detour_navmesh.cpp): a jump link, a closed poly
constexpr unsigned short kFlagJump     = 0x0008;
constexpr unsigned short kFlagDisabled = 0x0010;

// ------------------------------------------------------------------------------------------------- hand entries
struct Hand
{
    std::string op;
    float       a[3]   = {};
    float       b[3]   = {};
    float       radius = 0.0f;
    bool        via    = false;
    int         used   = 0;
};

inline std::map<std::string, std::vector<Hand>> hand; // by nav file name (no folder)

inline void badHandLine(const char* what, const char* line)
{
    std::fprintf(stderr, "%s: %s", what, line);
    std::exit(2);
}

inline void loadHand(const char* path)
{
    FILE* f = std::fopen(path, "r");
    if (!f)
    {
        std::fprintf(stderr, "cannot read hand file %s\n", path);
        std::exit(2);
    }

    char buf[512];
    while (std::fgets(buf, sizeof(buf), f))
    {
        std::istringstream ss(buf);
        std::string        nav;
        Hand               h{};
        if (!(ss >> nav >> h.op) || nav[0] == '#')
        {
            continue;
        }

        if (h.op == "snap")
        {
            if (!(ss >> h.a[0] >> h.a[1] >> h.a[2] >> h.radius))
            {
                badHandLine("bad hand line", buf);
            }

            h.via = static_cast<bool>(ss >> h.b[0] >> h.b[1] >> h.b[2]);
        }
        else if (h.op == "cut")
        {
            if (!(ss >> h.a[0] >> h.a[1] >> h.a[2] >> h.radius))
            {
                badHandLine("bad hand line", buf);
            }
        }
        else if (h.op == "block" || h.op == "open" || h.op == "bridge" || h.op == "oneway" || h.op == "hop")
        {
            if (!(ss >> h.a[0] >> h.a[1] >> h.a[2] >> h.b[0] >> h.b[1] >> h.b[2]))
            {
                badHandLine("bad hand line", buf);
            }
        }
        else
        {
            badHandLine("unknown hand op", buf);
        }

        hand[nav].push_back(h);
    }

    std::fclose(f);
}

inline auto baseName(const std::string& fn) -> std::string
{
    const size_t k = fn.find_last_of("/\\");
    if (k == std::string::npos)
    {
        return fn;
    }

    return fn.substr(k + 1);
}

// FFXI coordinates to Detour (y up, z flipped) and back
inline void toDt(const float* p, float* out)
{
    out[0] = p[0];
    out[1] = -p[1];
    out[2] = -p[2];
}

constexpr int kMagic = 'M' << 24 | 'S' << 16 | 'E' << 8 | 'T';

struct SetHeader
{
    int             magic;
    int             version;
    int             numTiles;
    dtNavMeshParams params;
};

struct TileHeader
{
    dtTileRef tileRef;
    int       dataSize;
};

// ---------------------------------------------------------------------------------------- the collision mesh (.ximesh)
// zlib-compressed, FFXI coordinates (y down): the grid of cells, each a list of (mesh block, placement)
// pairs; a block's vertices placed by its 4x3 matrix; a triangle's barrier flag is bit 4 of its meta byte. Triangles are bucketed in 4-yalm columns for the segment test.
struct Tri
{
    float v[9];
    bool  barrier;
};

struct Collision
{
    std::vector<Tri>                                tris;
    std::map<std::pair<int, int>, std::vector<int>> grid;
    bool                                            ok = false;
};

// the whole file, inflated, or false
inline auto inflateFile(const std::string& path, std::vector<uint8_t>& buf) -> bool
{
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f)
    {
        return false;
    }

    std::fseek(f, 0, SEEK_END);
    const long n = std::ftell(f);
    std::fseek(f, 0, SEEK_SET);
    if (n <= 0)
    {
        std::fclose(f);
        return false;
    }

    std::vector<uint8_t> raw(static_cast<size_t>(n));
    const size_t         got = std::fread(raw.data(), 1, raw.size(), f);
    std::fclose(f);
    if (got != raw.size())
    {
        return false;
    }

    z_stream zs{};
    if (inflateInit(&zs) != Z_OK)
    {
        return false;
    }

    zs.next_in  = raw.data();
    zs.avail_in = static_cast<uInt>(raw.size());
    std::vector<uint8_t> chunk(1 << 16);
    int                  rc = Z_OK;
    while (rc != Z_STREAM_END)
    {
        zs.next_out  = chunk.data();
        zs.avail_out = static_cast<uInt>(chunk.size());
        rc           = inflate(&zs, Z_NO_FLUSH);
        if (rc != Z_OK && rc != Z_STREAM_END)
        {
            inflateEnd(&zs);
            return false;
        }

        buf.insert(buf.end(), chunk.data(), chunk.data() + (chunk.size() - zs.avail_out));
    }

    inflateEnd(&zs);
    return true;
}

inline auto readCollision(const std::string& path, Collision& c) -> bool
{
    std::vector<uint8_t> buf;
    if (!inflateFile(path, buf))
    {
        return false;
    }

    // reads that run past the end give 0 (offsets are size_t: no wrap-around on a bad offset)
    const auto rd16 = [&](const size_t o)
    {
        uint16_t v = 0;
        if (o + 2 <= buf.size())
        {
            std::memcpy(&v, buf.data() + o, 2);
        }

        return v;
    };

    const auto rd32 = [&](const size_t o)
    {
        uint32_t v = 0;
        if (o + 4 <= buf.size())
        {
            std::memcpy(&v, buf.data() + o, 4);
        }

        return v;
    };

    const size_t                             cells = static_cast<size_t>(rd16(0)) * rd16(2);
    std::map<std::pair<size_t, size_t>, int> pairs;
    for (size_t ci = 0; ci < cells; ++ci)
    {
        const size_t off = rd32(20 + ci * 4);
        if (!off)
        {
            continue;
        }

        const uint16_t cnt = rd16(off + 4);
        for (size_t e = 0; e < cnt; ++e)
        {
            pairs[{ rd32(off + 6 + e * 8), rd32(off + 6 + e * 8 + 4) }] = 1;
        }
    }

    for (const auto& kv : pairs)
    {
        const size_t   bo = kv.first.first;
        const size_t   po = kv.first.second;
        const uint16_t vc = rd16(bo);
        const uint16_t tc = rd16(bo + 2);
        const size_t   vo = bo + 8;
        const size_t   io = (vo + vc * 12 + 3) & ~static_cast<size_t>(3);
        const size_t   mo = (io + tc * 6 + 3) & ~static_cast<size_t>(3);
        if (po + 52 > buf.size() || vo + vc * 12 > buf.size() || mo + tc > buf.size())
        {
            continue;
        }

        float m[12];
        std::memcpy(m, buf.data() + po + 4, 48);
        // a placement that mirrors its block turns the faces round: ground would look down
        const float        turn     = m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6]);
        const bool         mirrored = turn < 0;
        std::vector<float> w(static_cast<size_t>(vc) * 3);
        for (size_t i = 0; i < vc; ++i)
        {
            float l[3];
            std::memcpy(l, buf.data() + vo + i * 12, 12);
            w[i * 3]     = m[0] * l[0] + m[3] * l[1] + m[6] * l[2] + m[9];
            w[i * 3 + 1] = m[1] * l[0] + m[4] * l[1] + m[7] * l[2] + m[10];
            w[i * 3 + 2] = m[2] * l[0] + m[5] * l[1] + m[8] * l[2] + m[11];
        }

        for (size_t t = 0; t < tc; ++t)
        {
            Tri  tri{};
            bool bad = false;
            for (size_t k = 0; k < 3 && !bad; ++k)
            {
                const uint16_t ix = rd16(io + (t * 3 + k) * 2);
                bad               = ix >= vc;
                if (!bad)
                {
                    std::memcpy(tri.v + k * 3, &w[static_cast<size_t>(ix) * 3], 12);
                }
            }

            if (bad)
            {
                continue;
            }

            if (mirrored)
            {
                std::swap_ranges(tri.v + 3, tri.v + 6, tri.v + 6);
            }

            tri.barrier  = ((buf[mo + t] >> 4) & 1) != 0;
            const int id = static_cast<int>(c.tris.size());
            c.tris.push_back(tri);
            const float xa = std::min({ tri.v[0], tri.v[3], tri.v[6] });
            const float xb = std::max({ tri.v[0], tri.v[3], tri.v[6] });
            const float za = std::min({ tri.v[2], tri.v[5], tri.v[8] });
            const float zb = std::max({ tri.v[2], tri.v[5], tri.v[8] });
            for (int cx = static_cast<int>(std::floor(xa / 4)); cx <= static_cast<int>(std::floor(xb / 4)); ++cx)
            {
                for (int cz = static_cast<int>(std::floor(za / 4)); cz <= static_cast<int>(std::floor(zb / 4)); ++cz)
                {
                    c.grid[{ cx, cz }].push_back(id);
                }
            }
        }
    }

    c.ok = true;
    return true;
}

// the segment from o along d against triangle a b c (Moller-Trumbore): t in [0, 1] along the segment
inline auto segTri(const float* o, const float* d, const float* a, const float* b, const float* c, float& t) -> bool
{
    const float e1[3] = { b[0] - a[0], b[1] - a[1], b[2] - a[2] };
    const float e2[3] = { c[0] - a[0], c[1] - a[1], c[2] - a[2] };
    const float h[3]  = { d[1] * e2[2] - d[2] * e2[1], d[2] * e2[0] - d[0] * e2[2], d[0] * e2[1] - d[1] * e2[0] };
    const float det   = e1[0] * h[0] + e1[1] * h[1] + e1[2] * h[2];
    if (std::fabs(det) < 1e-9f)
    {
        return false;
    }

    const float f    = 1 / det;
    const float s[3] = { o[0] - a[0], o[1] - a[1], o[2] - a[2] };
    const float u    = f * (s[0] * h[0] + s[1] * h[1] + s[2] * h[2]);
    if (u < 0 || u > 1)
    {
        return false;
    }

    const float q[3] = { s[1] * e1[2] - s[2] * e1[1], s[2] * e1[0] - s[0] * e1[2], s[0] * e1[1] - s[1] * e1[0] };
    const float v    = f * (d[0] * q[0] + d[1] * q[1] + d[2] * q[2]);
    if (v < 0 || u + v > 1)
    {
        return false;
    }

    t = f * (e2[0] * q[0] + e2[1] * q[1] + e2[2] * q[2]);
    return t >= 0 && t <= 1;
}

// the first triangle the segment p-q (FFXI) crosses, or -1
inline auto firstHit(const Collision& c, const float* p, const float* q) -> int
{
    const float d[3]  = { q[0] - p[0], q[1] - p[1], q[2] - p[2] };
    const int   x0    = static_cast<int>(std::floor(std::min(p[0], q[0]) / 4)) - 1;
    const int   x1    = static_cast<int>(std::floor(std::max(p[0], q[0]) / 4)) + 1;
    const int   z0    = static_cast<int>(std::floor(std::min(p[2], q[2]) / 4)) - 1;
    const int   z1    = static_cast<int>(std::floor(std::max(p[2], q[2]) / 4)) + 1;
    int         best  = -1;
    float       bestT = 2;
    for (int cx = x0; cx <= x1; ++cx)
    {
        for (int cz = z0; cz <= z1; ++cz)
        {
            const auto it = c.grid.find({ cx, cz });
            if (it == c.grid.end())
            {
                continue;
            }

            for (const int i : it->second)
            {
                float      t   = 0;
                const Tri& tri = c.tris[i];
                if (segTri(p, d, tri.v, tri.v + 3, tri.v + 6, t) && t < bestT)
                {
                    bestT = t;
                    best  = i;
                }
            }
        }
    }

    return best;
}

// the nav file's tiles into a new dtNavMesh, or nullptr (no file, a bad header, or Detour refuses it)
inline auto readNavFile(const std::string& fn) -> dtNavMesh*
{
    FILE* f = std::fopen(fn.c_str(), "rb");
    if (!f)
    {
        return nullptr;
    }

    SetHeader h{};
    if (std::fread(&h, sizeof(h), 1, f) != 1 || h.magic != kMagic || h.version != 1)
    {
        std::fclose(f);
        return nullptr;
    }

    dtNavMesh* m = dtAllocNavMesh();
    if (!m || dtStatusFailed(m->init(&h.params)))
    {
        dtFreeNavMesh(m);
        std::fclose(f);
        return nullptr;
    }

    for (int i = 0; i < h.numTiles; ++i)
    {
        TileHeader th{};
        if (std::fread(&th, sizeof(th), 1, f) != 1 || !th.tileRef || th.dataSize <= 0)
        {
            break;
        }

        unsigned char* data = static_cast<unsigned char*>(dtAlloc(th.dataSize, DT_ALLOC_PERM));
        if (!data)
        {
            break;
        }

        std::memset(data, 0, th.dataSize);
        if (std::fread(data, th.dataSize, 1, f) != 1)
        {
            dtFree(data);
            break;
        }

        if (dtStatusFailed(m->addTile(data, th.dataSize, DT_TILE_FREE_DATA, th.tileRef, nullptr)))
        {
            dtFree(data);
        }
    }

    std::fclose(f);
    return m;
}
