// World-bot positioning helpers. No client or database state is changed here.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <optional>
#include <deque>

namespace botnav
{
template <typename Position>
float horizontalDistanceSquared(const Position& a, const Position& b)
{
    const float dx = a.x - b.x;
    const float dz = a.z - b.z;
    return dx * dx + dz * dz;
}

template <typename Position, typename Positions>
bool separated(const Position& candidate, const Positions& occupied, float gap = 1.25f)
{
    for (const auto& other : occupied)
    {
        if (std::abs(candidate.y - other.y) < 2.0f && horizontalDistanceSquared(candidate, other) < gap * gap)
        {
            return false;
        }
    }
    return true;
}

// Prefer the approach side, then try alternating sides. The caller validates
// ground, reservations and a complete route before accepting any candidate.
template <typename Position, typename Accept>
std::optional<Position> chooseCombatPosition(const Position& center, float radius, float angle, float maxRadius, Accept&& accept)
{
    constexpr float pi = 3.14159265358979323846f;
    for (int ring = 0; ring < 2; ++ring)
    {
        const float r = std::min(radius + ring * 0.8f, maxRadius);
        if (ring != 0 && r <= radius + 0.05f)
        {
            break;
        }
        for (int i = 0; i < 16; ++i)
        {
            if (r < 0.01f && i != 0)
            {
                break;
            }
            const int turn = i == 0 ? 0 : ((i + 1) / 2) * (i % 2 ? 1 : -1);
            const float a = angle + turn * pi / 8.0f;
            Position candidate = center;
            candidate.x += std::cos(a) * r;
            candidate.z += std::sin(a) * r;
            if (accept(candidate))
            {
                return candidate;
            }
        }
    }
    return std::nullopt;
}

// (2026-12-19, the owner: "they should not be so sensitive about standing too close that it ruins their positioning") the room
// between two members is a wish: first the usual 1.25 yalms, then half a yalm, then the place is taken anyway. Walkable and
// reachable stay demands. KeepGap: the room a place it already has needs when its monster moves.
inline constexpr std::array<float, 3> Gaps{ 1.25f, 0.5f, 0.0f };
inline constexpr float KeepGap = 0.5f;

// chooseCombatPosition with those three steps. accept(candidate, gap, crowded) sets crowded when only the room was missing;
// a step that missed nothing but ground or a way ends the search, as less room would not help.
template <typename Position, typename Accept>
std::optional<Position> chooseSpacedPosition(const Position& center, float radius, float angle, float maxRadius, Accept&& accept)
{
    for (const float gap : Gaps)
    {
        bool crowded = false;
        if (auto chosen = chooseCombatPosition(center, radius, angle, maxRadius, [&](Position& candidate)
                                               { return accept(candidate, gap, crowded); }))
        {
            return chosen;
        }
        if (!crowded)
        {
            break;
        }
    }
    return std::nullopt;
}

// Player movement breadcrumbs, rather than facing changes, orient followers.
// A bounded trail also supplies single-file destinations around corners.
template <typename Position>
class FollowTrail
{
    std::deque<Position> points_;
    float initialHeading_ = 0;
public:
    void reset(const Position& point, float heading)
    {
        points_.clear();
        points_.push_back(point);
        initialHeading_ = heading;
    }
    void update(const Position& point)
    {
        if (points_.empty()) reset(point, 0);
        else if (horizontalDistanceSquared(points_.back(), point) >= 0.6f * 0.6f)
        {
            points_.push_back(point);
            if (points_.size() > 64) points_.pop_front();
        }
    }
    const Position& newest() const { return points_.back(); }
    Position behind(float back, float side) const
    {
        Position result = points_.back();
        float dx = std::cos(initialHeading_), dz = std::sin(initialHeading_);
        for (std::size_t i = points_.size() - 1; i > 0; --i)
        {
            const auto& newer = points_[i];
            const auto& older = points_[i - 1];
            const float len = std::sqrt(horizontalDistanceSquared(newer, older));
            if (len < 0.01f) continue;
            dx = (newer.x - older.x) / len;
            dz = (newer.z - older.z) / len;
            if (back <= len)
            {
                const float f = back / len;
                result = newer;
                result.x += (older.x - newer.x) * f;
                result.y += (older.y - newer.y) * f;
                result.z += (older.z - newer.z) * f;
                result.x -= dz * side;
                result.z += dx * side;
                return result;
            }
            back -= len;
            result = older;
        }
        result.x -= dx * back + dz * side;
        result.z -= dz * back - dx * side;
        return result;
    }
};

template <typename Position>
Position followPosition(const FollowTrail<Position>& trail, int slot, bool narrow, float distance)
{
    const float back = std::max(2.5f, distance) + (narrow ? slot : slot / 2) * 1.9f;
    const float side = narrow ? 0.0f : (slot % 2 == 0 ? -0.95f : 0.95f);
    return trail.behind(back, side);
}

// (alliances, 2026-12-14) a large following behind a leader who stands still: rows of FollowColumns, so the last of 17 stands
// about 12 yalms back instead of 30 in single file. Slot 0 is the middle of the first row, then left and right of it.
inline constexpr int   FollowColumns    = 3;
inline constexpr int   FollowRowsAbove  = 6; // more followers than this stand in rows; this many or fewer as before
inline constexpr float FollowRowSpacing = 1.9f;

// (2026-12-15) rows only with alliances switched on, more than FollowRowsAbove following and the leader still; off, the
// line of the release
inline auto FollowInRows(const int following, const bool leaderStill, const bool on) -> bool
{
    if (!on || !leaderStill)
    {
        return false;
    }

    return following > FollowRowsAbove;
}

// the places in the line behind the leader: 18 with alliances (17 members and the leader), the release's 12 when off
inline auto FollowLineSlots(const bool on) -> int
{
    if (on)
    {
        return 18;
    }

    return 12;
}

template <typename Position>
auto followRowPosition(const FollowTrail<Position>& trail, const int slot, const float distance) -> Position
{
    const float back   = std::max(2.5f, distance) + static_cast<float>(slot / FollowColumns) * FollowRowSpacing;
    const int   column = slot % FollowColumns; // 0 middle, 1 left, 2 right
    const float side   = [&]
    {
        if (column == 1)
        {
            return -FollowRowSpacing;
        }

        if (column == 2)
        {
            return FollowRowSpacing;
        }

        return 0.0f;
    }();
    return trail.behind(back, side);
}

// A point on a nearby floor or across a wall is not a valid walking step.
// A failed projection never falls back to the unchecked requested position.
template <typename Position, typename Project>
bool groundStep(const Position& from, const Position& wanted, Position& result, Project&& project)
{
    Position ground = wanted;
    if (!project(from, wanted, ground) || !std::isfinite(ground.x) || !std::isfinite(ground.y) || !std::isfinite(ground.z) ||
        horizontalDistanceSquared(ground, wanted) > 0.15f * 0.15f || std::abs(ground.y - from.y) > 1.5f)
    {
        return false;
    }
    result = ground;
    return true;
}
} // namespace botnav
