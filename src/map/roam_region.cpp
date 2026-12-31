/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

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

#include "roam_region.h"

#include "navmesh/navmesh.h"

#include <common/tracy.h>
#include <common/xirand.h>

// Detour for the vector math only
#include <DetourCommon.h>

#include <mapbox/earcut.hpp>

#include <algorithm>
#include <cmath>
#include <limits>
#include <numbers>
#include <ranges>
#include <stdexcept>

// earcut wants 2D points
namespace mapbox::util
{

template <>
struct nth<0, Vector3>
{
    static auto get(const Vector3& vertex) -> float
    {
        return vertex.x;
    }
};

template <>
struct nth<1, Vector3>
{
    static auto get(const Vector3& vertex) -> float
    {
        return vertex.z;
    }
};

} // namespace mapbox::util

namespace
{

// samples a roam query takes before giving up on finding a walkable point
constexpr uint8 kSampleAttempts = 8;

// the load-time check runs once, so it can try much harder before writing a region off
constexpr uint8 kValidationSamples = 64;

// how far a snap may move a point before it counts as a different point
constexpr float kSnapTolerance = 2.5f;

// how far above or below the region's surface counts as off it. nearly every spawn point lands closer than this
constexpr float kSurfaceGap = 15.0f;

// retail's 10th percentile leg
constexpr float kMinStep = 2.0f;

// rest a little inside the edge so the next leg still sees it; from the edge itself an outward leg crosses at t = 0 and is missed
constexpr float kEdgeMargin = 0.05f;

// retail legs are log-normal about RoamDistance and end near twice it; the same spread and cap fit every captured family
constexpr double kStepSigma = 0.40;
constexpr float  kStepCap   = 2.0f;

auto sampleStepDistance(const float median) -> float
{
    const auto drawn = static_cast<float>(median * std::exp(xirand::GetNormalNumber(0.0, kStepSigma)));
    return std::min(drawn, median * kStepCap);
}

// the only place the triangulator is named. it returns a flat triangle list indexing the rings concatenated in order
auto triangulate(const std::vector<RoamRegion::Ring>& rings) -> std::vector<uint32>
{
    return mapbox::earcut<uint32>(rings);
}

auto signedArea(const Vector3& a, const Vector3& b, const Vector3& c) -> float
{
    return (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z);
}

} // namespace

RoamRegion::RoamRegion(const Ring& outer, const std::vector<Ring>& holes)
{
    // earcut takes the outer ring first, then the holes
    std::vector<Ring> rings;
    rings.reserve(holes.size() + 1);
    rings.push_back(outer);
    rings.insert(rings.end(), holes.begin(), holes.end());

    const auto indices = triangulate(rings);

    // indices address the rings as one flat vertex run, in ring order
    vertices_ = rings | std::views::join | std::ranges::to<Ring>();
    if (vertices_.empty())
    {
        return;
    }
    if (vertices_.size() > std::numeric_limits<uint16>::max())
    {
        throw std::length_error("roam region has too many corners");
    }

    // keep a running area total so sampling can pick a triangle by its share of the region
    float areaSum = 0.0f;

    triangles_.reserve(indices.size() / 3);
    for (size_t i = 0; i + 2 < indices.size(); i += 3)
    {
        const auto a = static_cast<uint16>(indices[i]);
        const auto b = static_cast<uint16>(indices[i + 1]);
        const auto c = static_cast<uint16>(indices[i + 2]);

        areaSum += std::abs(signedArea(vertices_[a], vertices_[b], vertices_[c])) * 0.5f;
        triangles_.push_back({ .a = a, .b = b, .c = c, .unused = 0, .areaSum = areaSum });
    }

    ringEnds_.reserve(rings.size());
    uint32 end = 0;
    for (const auto& ring : rings)
    {
        end += static_cast<uint32>(ring.size());
        ringEnds_.push_back(end);
    }

    setBounds();
}

void RoamRegion::setBounds()
{
    // the box every query checks before touching the triangles
    boundsX_ = std::ranges::minmax(vertices_ | std::views::transform(&Vector3::x));
    boundsZ_ = std::ranges::minmax(vertices_ | std::views::transform(&Vector3::z));
}

void RoamRegion::write(std::FILE* file) const
{
    const uint32 counts[3] = { static_cast<uint32>(vertices_.size()), static_cast<uint32>(ringEnds_.size()), static_cast<uint32>(triangles_.size()) };
    std::fwrite(counts, sizeof(counts), 1, file);
    std::fwrite(vertices_.data(), sizeof(Vector3), vertices_.size(), file);
    std::fwrite(ringEnds_.data(), sizeof(uint32), ringEnds_.size(), file);
    std::fwrite(triangles_.data(), sizeof(Triangle), triangles_.size(), file);
}

auto RoamRegion::read(std::FILE* file) -> Maybe<RoamRegion>
{
    static_assert(sizeof(Vector3) == 12 && sizeof(Triangle) == 12);

    constexpr uint32 kMost = std::numeric_limits<uint16>::max();
    uint32           counts[3];
    if (std::fread(counts, sizeof(counts), 1, file) != 1 || counts[0] == 0 || counts[0] > kMost || counts[1] == 0 || counts[1] > counts[0] || counts[2] > 2 * kMost)
    {
        return std::nullopt;
    }

    RoamRegion region;
    region.vertices_.resize(counts[0]);
    region.ringEnds_.resize(counts[1]);
    region.triangles_.resize(counts[2]);
    if (std::fread(region.vertices_.data(), sizeof(Vector3), counts[0], file) != counts[0] ||
        std::fread(region.ringEnds_.data(), sizeof(uint32), counts[1], file) != counts[1] ||
        std::fread(region.triangles_.data(), sizeof(Triangle), counts[2], file) != counts[2])
    {
        return std::nullopt;
    }

    // a damaged file must not index past the corners
    const auto past = [&](const Triangle& triangle)
    {
        return std::max({ triangle.a, triangle.b, triangle.c }) >= counts[0];
    };
    if (std::ranges::any_of(region.triangles_, past) || !std::ranges::is_sorted(region.ringEnds_) || region.ringEnds_.back() != counts[0])
    {
        return std::nullopt;
    }

    region.setBounds();
    return region;
}

auto RoamRegion::contains(const float x, const float z) const -> bool
{
    TracyZoneScoped;

    // cheap reject before walking the triangle list
    if (x < boundsX_.min || x > boundsX_.max || z < boundsZ_.min || z > boundsZ_.max)
    {
        return false;
    }

    const Vector3 point{ .x = x, .y = 0.0f, .z = z };

    // inside the region means inside any one of its triangles
    return std::ranges::any_of(triangles_,
                               [&](const Triangle& triangle)
                               {
                                   const auto& a = vertices_[triangle.a];
                                   const auto& b = vertices_[triangle.b];
                                   const auto& c = vertices_[triangle.c];

                                   const auto ab = signedArea(a, b, point);
                                   const auto bc = signedArea(b, c, point);
                                   const auto ca = signedArea(c, a, point);

                                   // winding is whatever the ring was authored with, so accept either sign as long as it agrees
                                   return (ab >= 0.0f && bc >= 0.0f && ca >= 0.0f) || (ab <= 0.0f && bc <= 0.0f && ca <= 0.0f);
                               });
}

auto RoamRegion::hasWalkableSurface(const NavMesh& navMesh) const -> bool
{
    return randomPoint(&navMesh, kValidationSamples).has_value();
}

auto RoamRegion::closestPoint(const position_t& position) const -> position_t
{
    TracyZoneScoped;

    // already inside, so the position is its own answer
    if (triangles_.empty() || contains(position.x, position.z))
    {
        return position;
    }

    // this scans the edges the triangulation added too, which is harmless: from outside, a boundary edge is always hit before any of them
    auto closest         = position;
    auto closestDistance = std::numeric_limits<float>::max();
    auto consider        = [&](const Vector3& a, const Vector3& b)
    {
        float      t        = 0.0f;
        const auto distance = dtDistancePtSegSqr2D(&position.x, &a.x, &b.x, t);
        if (distance < closestDistance)
        {
            closestDistance = distance;
            dtVlerp(&closest.x, &a.x, &b.x, t);
        }
    };

    // three edges per triangle, nearest one wins
    for (const auto& triangle : triangles_)
    {
        consider(vertices_[triangle.a], vertices_[triangle.b]);
        consider(vertices_[triangle.b], vertices_[triangle.c]);
        consider(vertices_[triangle.c], vertices_[triangle.a]);
    }

    return closest;
}

auto RoamRegion::distanceOutside(const position_t& position) const -> float
{
    const auto closest = closestPoint(position);

    return std::hypot(closest.x - position.x, closest.z - position.z);
}

auto RoamRegion::isOffRegionSurface(const position_t& position) const -> bool
{
    if (position.x < boundsX_.min || position.x > boundsX_.max || position.z < boundsZ_.min || position.z > boundsZ_.max)
    {
        return false;
    }

    const Vector3 point{ .x = position.x, .y = 0.0f, .z = position.z };
    for (const auto& triangle : triangles_)
    {
        const auto& a    = vertices_[triangle.a];
        const auto& b    = vertices_[triangle.b];
        const auto& c    = vertices_[triangle.c];
        const auto  area = signedArea(a, b, c);
        if (area == 0.0f)
        {
            continue;
        }

        // barycentric weights of the point, which blend the corner heights into the surface height under it
        const auto weightA = signedArea(b, c, point) / area;
        const auto weightB = signedArea(c, a, point) / area;
        const auto weightC = signedArea(a, b, point) / area;
        if (weightA >= 0.0f && weightB >= 0.0f && weightC >= 0.0f)
        {
            const auto surfaceY = weightA * a.y + weightB * b.y + weightC * c.y;
            return std::abs(position.y - surfaceY) > kSurfaceGap;
        }
    }

    return false;
}

auto RoamRegion::clampToRegion(const position_t& from, const Vector3& direction, const float distance) const -> float
{
    TracyZoneScoped;

    // a start outside the region gets no leg
    if (!contains(from.x, from.z))
    {
        return 0.0f;
    }

    // heading out from the boundary crosses at t = 0, which the scan below skips
    if (!contains(from.x + direction.x * kEdgeMargin, from.z + direction.z * kEdgeMargin))
    {
        return 0.0f;
    }

    // first crossing of a ring edge; the ray may leave and come back
    float  nearest = distance;
    size_t ring    = 0;
    size_t start   = 0;
    for (size_t i = 0; i < vertices_.size(); ++i)
    {
        while (i >= ringEnds_[ring])
        {
            start = ringEnds_[ring++];
        }

        // each ring closes back onto its first corner
        const auto& a = vertices_[i];
        const auto& b = vertices_[i + 1 < ringEnds_[ring] ? i + 1 : start];

        const float ex    = b.x - a.x;
        const float ez    = b.z - a.z;
        const float denom = direction.x * ez - direction.z * ex;
        if (std::abs(denom) < 1e-6f)
        {
            continue;
        }

        const float dx = a.x - from.x;
        const float dz = a.z - from.z;
        const float t  = (dx * ez - dz * ex) / denom;
        const float u  = (dx * direction.z - dz * direction.x) / denom;
        if (t > 1e-4f && t < nearest && u >= 0.0f && u <= 1.0f)
        {
            nearest = t;
        }
    }

    if (nearest >= distance)
    {
        return distance;
    }

    return std::max(nearest - kEdgeMargin, 0.0f);
}

auto RoamRegion::samplePoint() const -> position_t
{
    // area-weighted, so every square yalm is equally likely however the triangles were cut
    const auto  pick     = xirand::GetRandomNumber(0.0f, triangles_.back().areaSum);
    const auto& triangle = *std::ranges::lower_bound(triangles_, pick, {}, &Triangle::areaSum);

    // two barycentric weights, folded back over the diagonal when they overshoot the triangle
    auto u = xirand::GetRandomNumber(0.0f, 1.0f);
    auto v = xirand::GetRandomNumber(0.0f, 1.0f);
    if (u + v > 1.0f)
    {
        u = 1.0f - u;
        v = 1.0f - v;
    }

    // mix the corners by those weights, y included
    const auto& a = vertices_[triangle.a];
    const auto& b = vertices_[triangle.b];
    const auto& c = vertices_[triangle.c];

    position_t point;
    point.x = a.x + u * (b.x - a.x) + v * (c.x - a.x);
    point.y = a.y + u * (b.y - a.y) + v * (c.y - a.y);
    point.z = a.z + u * (b.z - a.z) + v * (c.z - a.z);

    return point;
}

auto RoamRegion::acceptPoint(const position_t& point, const NavMesh* navMesh) const -> Maybe<position_t>
{
    // no mesh to check against, so the geometry has the final say
    if (!navMesh)
    {
        return point;
    }

    // take the mesh height over the authored one. if the snap has to travel to get there, the point was never walkable
    const auto snapped = navMesh->findClosestValidPoint(point);
    if (!snapped)
    {
        return std::nullopt;
    }

    // it landed too far from where we asked, or the snap carried it out of the region
    if (std::abs(snapped->x - point.x) > kSnapTolerance || std::abs(snapped->z - point.z) > kSnapTolerance || !contains(snapped->x, snapped->z))
    {
        return std::nullopt;
    }

    return snapped;
}

auto RoamRegion::randomPoint(const NavMesh* navMesh, const uint8 attempts) const -> Maybe<position_t>
{
    TracyZoneScoped;

    if (triangles_.empty())
    {
        return std::nullopt;
    }

    // sample until one of them survives the mesh check
    for (uint8 attempt = 0; attempt < attempts; ++attempt)
    {
        if (const auto point = acceptPoint(samplePoint(), navMesh))
        {
            return point;
        }
    }

    return std::nullopt;
}

auto RoamRegion::randomPointAt(const position_t& from, float distance, const NavMesh* navMesh) const -> Maybe<position_t>
{
    TracyZoneScoped;

    if (triangles_.empty())
    {
        return std::nullopt;
    }

    for (uint8 attempt = 0; attempt < kSampleAttempts; ++attempt)
    {
        const auto angle     = xirand::GetRandomNumber(0.0f, 2.0f * std::numbers::pi_v<float>);
        const auto direction = Vector3{ .x = std::cos(angle), .y = 0.0f, .z = std::sin(angle) };

        // shorten the step to the edge rather than discard the draw
        const auto step = clampToRegion(from, direction, sampleStepDistance(distance));

        if (step < kMinStep)
        {
            continue;
        }

        const position_t target{ from.x + direction.x * step, from.y, from.z + direction.z * step, 0, 0 };

        if (!navMesh)
        {
            return target;
        }

        // walk the surface rather than teleport: it stops at the first wall in the way, so nothing lands across geometry
        position_t reached;
        if (!navMesh->moveAlongSurface(from, target, reached))
        {
            continue;
        }

        // sliding along the surface can end outside even when the target was inside
        if (!contains(reached.x, reached.z))
        {
            continue;
        }

        // a wall shortens the walk; only one that got nowhere is retried
        if (std::hypot(reached.x - from.x, reached.z - from.z) < kMinStep)
        {
            continue;
        }

        return reached;
    }

    return std::nullopt;
}
