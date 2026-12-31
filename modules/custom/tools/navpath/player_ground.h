#pragma once

// Where a player can stand and walk, measured on an area's collision mesh in a grid of 0.2 yalms (navground.cpp).
//
// A player stands on ground that faces up and is no steeper than 45 degrees, with nothing solid above it (from Knee to Head,
// within Body of the middle). It walks to a place beside it, or across a narrow steep band, when the height differs by a Stride
// at most. It goes down any ledge, and slides down ground too steep to stand on: never up. These were measured in the game.
//
// Positions are given as the game has them (y grows downwards). A Record's heights grow upwards.
#include "area_files.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace playerground
{

constexpr float Cell       = 0.2f;  // yalms, the side of a cell
constexpr float Slope      = 45.0f; // degrees one can stand on
constexpr float Upright    = 0.09f; // a face pointing up less than this (85 degrees) is a wall: one does not slide down it
constexpr float Stride     = 0.52f; // a step up (measured: 0.5)
constexpr float Body       = 0.5f;  // half the width of a player
constexpr float Knee       = 0.6f;  // what is lower than this above the feet is stepped over
constexpr float Head       = 1.6f;
constexpr int   Band       = 4;       // cells of steep ground a step reaches across
constexpr float Fall       = 12.0f;   // more than any ledge of the walking maps
constexpr float Shuffle    = 0.25f;   // beside a wall it fell along, a body gets over bumps this high
constexpr float FarOff     = 5000.0f; // a corner this far out is no ground (Ceizak Battlegrounds has one 10 million yalms off)
constexpr float WalkPiece  = 1.5f;    // a walk is followed in pieces of this length
constexpr float SameFloor  = 1.0f;    // (heights) the same floor
constexpr float OnTheWay   = 2.0f;    // (heights) a walking map's straight line is this far off the ground under it
constexpr float ArriveNear = 0.75f;   // there

struct Point
{
    float x = 0.0f;
    float y = 0.0f;
    float z = 0.0f;
};

// Something solid in a cell, from lo up to hi.
struct Record
{
    uint32_t cell  = 0;
    float    lo    = 0.0f;
    float    hi    = 0.0f;
    bool     floor = false; // a face one can stand on
    bool     slide = false; // too steep for that: one slides down it
};

// a cell range, both ends included
struct Box
{
    int x0 = 0;
    int x1 = 0;
    int z0 = 0;
    int z1 = 0;

    auto holds(const int x, const int z) const -> bool
    {
        return x >= x0 && x <= x1 && z >= z0 && z <= z1;
    }
};

using Place = uint32_t; // a record, by its number

class Ground
{
    using Corners = std::array<std::array<float, 3>, 3>; // of a triangle: across in cells, height upwards

    std::vector<Record>   records_;  // by cell, then height
    std::vector<uint32_t> first_;    // cell -> its first record
    std::vector<uint8_t>  standing_; // per record: a player can stand on it
    int                   width_ = 0;
    int                   depth_ = 0;
    int                   x0_    = 0;
    int                   z0_    = 0;

    // which records the search under way has met: those with its number
    std::vector<uint32_t> mark_;
    uint32_t              search_ = 0;

    static auto cellOf(const float at) -> int
    {
        return static_cast<int>(std::floor(at));
    }

    // The face's height in the middle of a cell, if it lies over it. (A little off the middle: never exactly on an edge.)
    static auto heightAt(const Corners& v, const int x, const int z) -> std::optional<float>
    {
        const float px = static_cast<float>(x) + 0.503f;
        const float pz = static_cast<float>(z) + 0.503f;
        const float d  = (v[1][2] - v[2][2]) * (v[0][0] - v[2][0]) + (v[2][0] - v[1][0]) * (v[0][2] - v[2][2]);
        if (std::abs(d) < 1e-9f)
        {
            return std::nullopt;
        }

        const float u = ((v[1][2] - v[2][2]) * (px - v[2][0]) + (v[2][0] - v[1][0]) * (pz - v[2][2])) / d;
        const float w = ((v[2][2] - v[0][2]) * (px - v[2][0]) + (v[0][0] - v[2][0]) * (pz - v[2][2])) / d;
        if (u < -1e-4f || w < -1e-4f || u + w > 1.0001f)
        {
            return std::nullopt;
        }

        return u * v[0][1] + w * v[1][1] + (1 - u - w) * v[2][1];
    }

    // The heights of the part of a face that lies in a cell (the face cut off at the cell's four sides).
    static auto spanIn(const Corners& v, const int x, const int z) -> std::optional<std::pair<float, float>>
    {
        std::array<std::array<float, 3>, 10> shape{};
        std::array<std::array<float, 3>, 10> cut{};
        std::copy(v.begin(), v.end(), shape.begin());
        size_t count = v.size();

        struct Side
        {
            size_t axis;
            int    limit;
            float  sign;
        };

        for (const auto& side : { Side{ 0, x, 1.0f }, Side{ 0, x + 1, -1.0f }, Side{ 2, z, 1.0f }, Side{ 2, z + 1, -1.0f } })
        {
            const auto limit = static_cast<float>(side.limit);
            size_t     kept  = 0;
            for (size_t k = 0; k < count; ++k)
            {
                const auto& a  = shape[k];
                const auto& b  = shape[(k + 1) % count];
                const float da = side.sign * (a[side.axis] - limit);
                const float db = side.sign * (b[side.axis] - limit);
                if (da >= 0)
                {
                    cut[kept++] = a;
                }

                if ((da >= 0) != (db >= 0))
                {
                    const float part = da / (da - db);
                    for (size_t axis = 0; axis < 3; ++axis)
                    {
                        cut[kept][axis] = a[axis] + (b[axis] - a[axis]) * part;
                    }

                    ++kept;
                }
            }

            std::swap(shape, cut);
            count = kept;
            if (count == 0)
            {
                return std::nullopt;
            }
        }

        const auto [low, high] = std::minmax_element(shape.begin(), shape.begin() + static_cast<std::ptrdiff_t>(count), [](const auto& a, const auto& b)
                                                     {
                                                         return a[1] < b[1];
                                                     });
        return std::make_pair((*low)[1], (*high)[1]);
    }

    void add(const Tri& tri)
    {
        Corners v{};
        for (size_t k = 0; k < 3; ++k)
        {
            v[k][0] = tri.v[3 * k] / Cell - static_cast<float>(x0_);
            v[k][1] = -tri.v[3 * k + 1];
            v[k][2] = tri.v[3 * k + 2] / Cell - static_cast<float>(z0_);
        }

        float a[3];
        float b[3];
        float normal[3];
        dtVsub(a, &tri.v[3], &tri.v[0]);
        dtVsub(b, &tri.v[6], &tri.v[0]);
        dtVcross(normal, a, b);
        const float size = std::sqrt(normal[0] * normal[0] + normal[1] * normal[1] + normal[2] * normal[2]);
        if (size < 1e-9f)
        {
            return;
        }

        const float up     = normal[1] / size;
        const bool  gentle = std::abs(up) >= std::cos(Slope * 3.14159265f / 180);
        const bool  slide  = !gentle && up > Upright;
        const int   x0     = std::max(0, cellOf(std::min({ v[0][0], v[1][0], v[2][0] })));
        const int   x1     = std::min(width_ - 1, cellOf(std::max({ v[0][0], v[1][0], v[2][0] })));
        const int   z0     = std::max(0, cellOf(std::min({ v[0][2], v[1][2], v[2][2] })));
        const int   z1     = std::min(depth_ - 1, cellOf(std::max({ v[0][2], v[1][2], v[2][2] })));
        for (int z = z0; z <= z1; ++z)
        {
            for (int x = x0; x <= x1; ++x)
            {
                const auto cell = static_cast<uint32_t>(z * width_ + x);
                if (gentle || slide)
                {
                    if (const auto height = heightAt(v, x, z))
                    {
                        records_.push_back({ cell, *height, *height, gentle && up > 0, slide });
                    }
                }

                if (!gentle)
                {
                    if (const auto span = spanIn(v, x, z))
                    {
                        records_.push_back({ cell, span->first, span->second });
                    }
                }
            }
        }
    }

    auto hasRoom(const Place record) const -> bool
    {
        const int   reach = static_cast<int>(std::ceil(Body / Cell));
        const int   x     = xOf(record);
        const int   z     = zOf(record);
        const float h     = records_[record].hi;
        for (int dx = -reach; dx <= reach; ++dx)
        {
            for (int dz = -reach; dz <= reach; ++dz)
            {
                if (std::hypot(static_cast<float>(dx) * Cell, static_cast<float>(dz) * Cell) > Body + 1e-3f)
                {
                    continue;
                }

                if (const auto cell = cellAt(x + dx, z + dz); cell && solid(*cell, h + Knee, h + Head))
                {
                    return false;
                }
            }
        }

        return true;
    }

    auto solid(const size_t cell, const float from, const float to) const -> bool
    {
        for (Place k = first_[cell]; k < first_[cell + 1]; ++k)
        {
            if (records_[k].hi > from && records_[k].lo < to)
            {
                return true;
            }
        }

        return false;
    }

public:
    explicit Ground(const Collision& collision)
    {
        std::vector<const Tri*> faces;
        float                   low[2]  = { 1e9f, 1e9f };
        float                   high[2] = { -1e9f, -1e9f };
        for (const auto& tri : collision.tris)
        {
            if (!std::all_of(std::begin(tri.v), std::end(tri.v), [](const float at)
                             {
                                 return std::abs(at) < FarOff;
                             }))
            {
                continue;
            }

            faces.push_back(&tri);
            for (size_t k = 0; k < 3; ++k)
            {
                for (size_t axis = 0; axis < 2; ++axis)
                {
                    low[axis]  = std::min(low[axis], tri.v[3 * k + 2 * axis]);
                    high[axis] = std::max(high[axis], tri.v[3 * k + 2 * axis]);
                }
            }
        }

        x0_    = cellOf(low[0] / Cell);
        z0_    = cellOf(low[1] / Cell);
        width_ = static_cast<int>(std::ceil(high[0] / Cell)) - x0_ + 1;
        depth_ = static_cast<int>(std::ceil(high[1] / Cell)) - z0_ + 1;
        for (const auto* tri : faces)
        {
            add(*tri);
        }

        std::sort(records_.begin(), records_.end(), [](const Record& a, const Record& b)
                  {
                      if (a.cell != b.cell)
                      {
                          return a.cell < b.cell;
                      }

                      return a.hi < b.hi;
                  });
        first_.assign(static_cast<size_t>(width_) * static_cast<size_t>(depth_) + 1, 0);
        for (const auto& record : records_)
        {
            ++first_[record.cell + 1];
        }

        for (size_t k = 1; k < first_.size(); ++k)
        {
            first_[k] += first_[k - 1];
        }

        standing_.assign(records_.size(), 0);
        mark_.assign(records_.size(), 0);
        for (Place k = 0; k < records_.size(); ++k)
        {
            standing_[k] = static_cast<uint8_t>(records_[k].floor && hasRoom(k));
        }
    }

    auto size() const -> size_t
    {
        return records_.size();
    }

    auto stands(const Place record) const -> bool
    {
        return standing_[record] != 0;
    }

    auto height(const Place record) const -> float
    {
        return records_[record].hi;
    }

    auto xOf(const Place record) const -> int
    {
        return static_cast<int>(records_[record].cell) % width_;
    }

    auto zOf(const Place record) const -> int
    {
        return static_cast<int>(records_[record].cell) / width_;
    }

    // the cell a place lies in, counted from the grid's corner (it may lie outside)
    auto xCell(const float x) const -> int
    {
        return cellOf(x / Cell) - x0_;
    }

    auto zCell(const float z) const -> int
    {
        return cellOf(z / Cell) - z0_;
    }

    // the middle of a cell
    auto xMiddle(const int x) const -> float
    {
        return (static_cast<float>(x + x0_) + 0.5f) * Cell;
    }

    auto zMiddle(const int z) const -> float
    {
        return (static_cast<float>(z + z0_) + 0.5f) * Cell;
    }

    auto cellAt(const int x, const int z) const -> std::optional<size_t>
    {
        if (x < 0 || z < 0 || x >= width_ || z >= depth_)
        {
            return std::nullopt;
        }

        return static_cast<size_t>(z) * static_cast<size_t>(width_) + static_cast<size_t>(x);
    }

    // go(record) for everything one can stand on in this cell
    template <typename Go>
    void standingIn(const size_t cell, Go&& go) const
    {
        for (Place k = first_[cell]; k < first_[cell + 1]; ++k)
        {
            if (standing_[k])
            {
                go(k);
            }
        }
    }

    // go(record) for each place one step leads to, there and back alike.
    template <typename Go>
    void walk(const Place from, Go&& go) const
    {
        static constexpr int directions[8][2] = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } };

        const float h = height(from);
        for (const auto& direction : directions)
        {
            for (int far = 1; far <= Band + 1; ++far)
            {
                const auto cell = cellAt(xOf(from) + direction[0] * far, zOf(from) + direction[1] * far);
                if (!cell)
                {
                    break;
                }

                bool found = false;
                standingIn(*cell, [&](const Place to)
                           {
                               if (std::abs(height(to) - h) <= Stride)
                               {
                                   found = true;
                                   go(to);
                               }
                           });
                if (found || solid(*cell, h + Stride, h + Head))
                {
                    break; // the band between must be low enough to step over
                }
            }
        }
    }

    // The same, and down: over a ledge, along ground too steep to stand on, beside the wall one fell along.
    template <typename Go>
    void walkOrFall(const Place from, Go&& go) const
    {
        static constexpr int directions[4][2] = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } };

        const bool firm = stands(from);
        if (firm)
        {
            walk(from, go);
        }

        const float h    = height(from);
        const float most = [&]
        {
            if (firm || records_[from].slide)
            {
                return h + 0.02f;
            }

            return h + Shuffle;
        }();
        for (const auto& direction : directions)
        {
            const auto cell = cellAt(xOf(from) + direction[0], zOf(from) + direction[1]);
            if (!cell || solid(*cell, h + Knee, h + Head))
            {
                continue;
            }

            std::optional<Place> below;
            for (Place k = first_[*cell]; k < first_[*cell + 1]; ++k)
            {
                const auto& record = records_[k];
                if ((record.floor || record.slide) && record.hi <= most && record.hi >= h - Fall && (!below || record.hi > height(*below)))
                {
                    below = k;
                }
            }

            if (below)
            {
                go(*below);
            }

            if (!firm)
            {
                standingIn(*cell, [&](const Place to)
                           {
                               if (std::abs(height(to) - h) <= Stride)
                               {
                                   go(to);
                               }
                           });
            }
        }
    }

    // The box round these places, `more` cells wider on each side.
    auto boxOf(const std::vector<Place>& places, const int more) const -> Box
    {
        Box out{ 1 << 30, -1, 1 << 30, -1 };
        for (const auto place : places)
        {
            out.x0 = std::min(out.x0, xOf(place));
            out.x1 = std::max(out.x1, xOf(place));
            out.z0 = std::min(out.z0, zOf(place));
            out.z1 = std::max(out.z1, zOf(place));
        }

        return { out.x0 - more, out.x1 + more, out.z0 - more, out.z1 + more };
    }

    enum class Moving
    {
        Walk,       // there and back alike
        WalkOrFall, // down too
    };

    // Everything that can be come to from these places inside the box. The answer to met() until the next search.
    auto reach(std::vector<Place> open, const Box& box, const Moving moving) -> std::vector<Place>
    {
        ++search_;
        return reachMore(std::move(open), box, moving);
    }

    // The same, without what this search has met already.
    auto reachMore(std::vector<Place> open, const Box& box, const Moving moving) -> std::vector<Place>
    {
        for (const auto place : open)
        {
            mark_[place] = search_;
        }

        for (size_t k = 0; k < open.size(); ++k)
        {
            const auto go = [&](const Place to)
            {
                if (mark_[to] != search_ && box.holds(xOf(to), zOf(to)))
                {
                    mark_[to] = search_;
                    open.push_back(to);
                }
            };
            if (moving == Moving::Walk)
            {
                walk(open[k], go);
            }
            else
            {
                walkOrFall(open[k], go);
            }
        }

        return open;
    }

    void startSearch()
    {
        ++search_;
    }

    auto met(const Place place) const -> bool
    {
        return mark_[place] == search_;
    }

    // The ground one stands on closest to a place, at most `side` yalms across and `high` up or down.
    auto nearest(const Point& at, const float side, const float high) const -> std::optional<Place>
    {
        const int            reach = static_cast<int>(std::ceil(side / Cell));
        std::optional<Place> best;
        float                least = 1e9f;
        for (int dx = -reach; dx <= reach; ++dx)
        {
            for (int dz = -reach; dz <= reach; ++dz)
            {
                const auto cell = cellAt(xCell(at.x) + dx, zCell(at.z) + dz);
                if (!cell)
                {
                    continue;
                }

                standingIn(*cell, [&](const Place place)
                           {
                               const float up  = std::abs(height(place) + at.y);
                               const float far = std::hypot(static_cast<float>(dx) * Cell, static_cast<float>(dz) * Cell) + up;
                               if (up <= high && far < least)
                               {
                                   least = far;
                                   best  = place;
                               }
                           });
            }
        }

        return best;
    }

    // Can a player get from a to b, keeping within `room` cells of the straight way? A walk is followed piece by piece, a drop
    // or a hop is one piece.
    auto passes(const Point& a, const Point& b, const bool walked, const int room) -> bool
    {
        auto at     = nearest(a, 1.2f, 1.5f);
        int  pieces = 1;
        if (walked)
        {
            pieces = std::max(1, static_cast<int>(std::ceil(std::hypot(b.x - a.x, b.z - a.z) / WalkPiece)));
        }

        for (int piece = 1; piece <= pieces; ++piece)
        {
            if (!at)
            {
                return false;
            }

            const float part = static_cast<float>(piece) / static_cast<float>(pieces);
            const Point to{ a.x + (b.x - a.x) * part, a.y + (b.y - a.y) * part, a.z + (b.z - a.z) * part };
            const int   x = xCell(to.x);
            const int   z = zCell(to.z);
            const Box   box{ std::min(xOf(*at), x) - room, std::max(xOf(*at), x) + room, std::min(zOf(*at), z) - room, std::max(zOf(*at), z) + room };

            std::optional<Place> got;
            float                least = 1e9f;
            for (const auto place : reach({ *at }, box, Moving::WalkOrFall))
            {
                if (!stands(place))
                {
                    continue;
                }

                const float across = std::hypot(static_cast<float>(xOf(place) - x) * Cell, static_cast<float>(zOf(place) - z) * Cell);
                const float far    = across + 0.3f * std::abs(height(place) + to.y);
                if (across <= ArriveNear && far < least)
                {
                    least = far;
                    got   = place;
                }
            }

            // (to.y is only the straight line between the two ends: the ground there says which floor is meant)
            const auto there = nearest(to, ArriveNear, 2.5f);
            if (!got || (there && std::abs(height(*got) - height(*there)) >= SameFloor && std::abs(height(*got) + to.y) >= OnTheWay))
            {
                return false;
            }

            at = got;
        }

        return true;
    }
};

} // namespace playerground
