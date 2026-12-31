#pragma once

// A travelling body's way round what would attack it (travel_path.h finds the way itself).
//
// The caller says which places are dangerous (Danger: within a monster's senses, nothing solid in between). Then:
//   * the shortest way, when nothing dangerous lies on it
//   * else the search over the walking map counts dangerous ground as much longer, so another corridor wins when there is one
//   * where the way still crosses danger it is bent round it, over open ground (around(): a fine grid on the walking map)
//   * where that fails, that stretch is closed and the search runs again, so every other way is tried before giving up
//   * no way at all: the way up to the last calm place before the danger, and which danger it was
//   * a body that stands in danger already (a monster came near) first leaves it, never going closer
// Points are in Detour's space, as in travel_path.h.

#include "travel_path.h"

#include <chrono>
#include <cstdint>
#include <memory>

namespace travelpath
{

// What makes a place dangerous (the caller's number for it), or nothing. margin: with this many yalms to spare.
using Danger = std::function<std::optional<std::size_t>(const Point& at, float margin)>;

constexpr float       SampleStep  = 1.0f;  // a way is looked at every yalm
constexpr float       CellSize    = 2.0f;  // the grid's step
constexpr float       AroundReach = 60.0f; // a way round goes at most this far from where it leaves the way
constexpr std::size_t AroundNodes = 1500;
constexpr float       RunUp       = 4.0f; // a way round leaves the way this far before the danger, and joins it this far after
constexpr float       CalmMargin  = 6.0f; // where a body waits
constexpr int         MaxTries    = 6;    // ways tried before giving up
constexpr float       GoalRoom    = 2.0f; // the goal itself may lie this much closer to a danger than the way there
constexpr float       GoalReach   = 4.0f; // ... and the ground this close to it

constexpr auto PlanTime = std::chrono::milliseconds(12); // after this long no further way is tried

struct Route
{
    Path                       path;    // to the goal; blocked: to the calm place where it waits (no steps: it stands there)
    std::optional<std::size_t> blocked; // what it cannot get past
};

struct Ground
{
    dtPolyRef ref = 0;
    Point     at{};
};

inline auto groundAt(const dtNavMeshQuery& query, const Point& at) -> Ground
{
    constexpr float extents[3] = { 1.0f, 3.0f, 1.0f };
    dtQueryFilter   filter;
    filter.setExcludeFlags(DisabledFlag | JumpFlag);
    Ground out;
    query.findNearestPoly(at.data(), extents, &filter, &out.ref, out.at.data());
    return out;
}

// The ground under a line walked step by step: on its own floor, where a line between two corners is a hill off.
class Tread
{
    const dtNavMeshQuery& query_;
    dtQueryFilter         filter_;
    Ground                here_;

public:
    Tread(const dtNavMeshQuery& query, const Ground& start)
    : query_(query)
    , here_(start)
    {
        filter_.setExcludeFlags(DisabledFlag | JumpFlag);
    }

    // on from another place (across a jump)
    void from(const Ground& start)
    {
        here_ = start;
    }

    // a step of a few yalms at most
    auto to(const Point& at) -> const Ground&
    {
        Ground                    next;
        std::array<dtPolyRef, 32> visited{};
        int                       count = 0;
        if (here_.ref &&
            dtStatusSucceed(query_.moveAlongSurface(here_.ref, here_.at.data(), at.data(), &filter_, next.at.data(), visited.data(), &count, static_cast<int>(visited.size()))) &&
            count > 0 && flat(next.at, at) <= 0.3f)
        {
            next.ref = visited[count - 1];
            query_.getPolyHeight(next.ref, next.at.data(), &next.at[1]);
            here_ = next;
            return here_;
        }

        here_ = groundAt(query_, at);
        if (!here_.ref || flat(here_.at, at) > 1.0f)
        {
            here_ = { 0, at };
        }

        return here_;
    }
};

// The shortest walk over open ground from `from`, through nothing dangerous and no closed door, to a place `done` accepts,
// or nothing. toward: where it heads for (the search's guess of what is left), nullptr: any way.
inline auto around(const dtNavMeshQuery& query, const Ways& ways, const Point& from, const Point* toward, const std::function<bool(const Point&)>& bad, const std::function<bool(const Ground&)>& done) -> std::optional<std::vector<Point>>
{
    struct Node
    {
        Ground ground;
        int    parent = -1;
        float  cost   = 0.0f;
        bool   closed = false;
    };

    dtQueryFilter filter;
    filter.setExcludeFlags(DisabledFlag | JumpFlag);
    const auto start = groundAt(query, from);
    if (!start.ref)
    {
        return std::nullopt;
    }

    const auto left = [&](const Point& at) -> float
    {
        if (!toward)
        {
            return 0.0f;
        }

        return flat(at, *toward);
    };
    const auto cellOf = [&](const Point& at)
    {
        return std::make_tuple(static_cast<int>(std::lround((at[0] - start.at[0]) / CellSize)), static_cast<int>(std::lround((at[2] - start.at[2]) / CellSize)), static_cast<int>(std::floor(at[1] / 3.0f)));
    };

    std::vector<Node>                                                                              nodes{ { start } };
    std::map<std::tuple<int, int, int>, int>                                                       known{ { cellOf(start.at), 0 } };
    std::priority_queue<std::pair<float, int>, std::vector<std::pair<float, int>>, std::greater<>> open;
    open.push({ left(start.at), 0 });
    int found = -1;
    while (!open.empty() && nodes.size() < AroundNodes)
    {
        const int current = open.top().second;
        open.pop();
        if (nodes[current].closed)
        {
            continue;
        }

        nodes[current].closed = true;
        const auto here       = nodes[current].ground;
        if (done(here))
        {
            found = current;
            break;
        }

        for (int dx = -1; dx <= 1; ++dx)
        {
            for (int dz = -1; dz <= 1; ++dz)
            {
                if (dx == 0 && dz == 0)
                {
                    continue;
                }

                const Point wanted{ here.at[0] + dx * CellSize, here.at[1], here.at[2] + dz * CellSize };
                const auto  cell = cellOf(wanted);
                const auto  at   = known.find(cell);
                if (at != known.end() && nodes[at->second].closed)
                {
                    continue;
                }

                if (flat(wanted, start.at) > AroundReach)
                {
                    continue;
                }

                Ground                    next;
                std::array<dtPolyRef, 32> visited{};
                int                       count = 0;
                if (dtStatusFailed(query.moveAlongSurface(here.ref, here.at.data(), wanted.data(), &filter, next.at.data(), visited.data(), &count, static_cast<int>(visited.size()))) ||
                    count == 0 || flat(next.at, wanted) > 0.1f ||
                    ways.shuts(visited.data(), count))
                {
                    continue;
                }

                next.ref = visited[count - 1];
                query.getPolyHeight(next.ref, next.at.data(), &next.at[1]);
                if (std::abs(next.at[1] - here.at[1]) > CellSize * 1.2f)
                {
                    continue;
                }

                const float cost = nodes[current].cost + dtVdist(here.at.data(), next.at.data());
                const auto  key  = cellOf(next.at);
                if (const auto it = known.find(key); it != known.end())
                {
                    auto& other = nodes[it->second];
                    if (!other.closed && cost < other.cost)
                    {
                        other.parent = current;
                        other.cost   = cost;
                        other.ground = next;
                        open.push({ cost + left(next.at), it->second });
                    }

                    continue;
                }

                Node node{ next, current, cost, bad(next.at) }; // (a dangerous cell is remembered as closed: asked once)
                known[key] = static_cast<int>(nodes.size());
                nodes.push_back(node);
                if (!node.closed)
                {
                    open.push({ cost + left(next.at), static_cast<int>(nodes.size()) - 1 });
                }
            }
        }
    }

    if (found < 0)
    {
        return std::nullopt;
    }

    std::vector<Ground> way;
    for (int i = found; i >= 0; i = nodes[i].parent)
    {
        way.push_back(nodes[i].ground);
    }

    std::reverse(way.begin(), way.end());

    // straight where nothing is in the way
    std::vector<Point> out;
    for (std::size_t i = 0; i + 1 < way.size();)
    {
        std::size_t next = i + 1;
        for (std::size_t ahead = std::min(way.size() - 1, i + 12); ahead > i + 1; --ahead)
        {
            float                     hit = 0.0f;
            float                     normal[3]{};
            std::array<dtPolyRef, 64> polys{};
            int                       count = 0;
            if (dtStatusFailed(query.raycast(way[i].ref, way[i].at.data(), way[ahead].at.data(), &filter, &hit, normal, polys.data(), &count, static_cast<int>(polys.size()))) || hit <= 1.0f ||
                ways.shuts(polys.data(), count))
            {
                continue;
            }

            const float length = flat(way[i].at, way[ahead].at);
            bool        clear  = true;
            Tread       tread(query, way[i]);
            for (float s = SampleStep; clear && s < length; s += SampleStep)
            {
                Point at{};
                dtVlerp(at.data(), way[i].at.data(), way[ahead].at.data(), s / length);
                clear = !bad(tread.to(at).at);
            }

            if (clear)
            {
                next = ahead;
                break;
            }
        }

        out.push_back(way[next].at);
        i = next;
    }

    return out;
}

// The way with every dangerous stretch bent round, or what stopped it: calm holds the way up to where it may wait.
class Bend
{
    struct Sample
    {
        Point       at{};
        dtPolyRef   ref  = 0;
        std::size_t step = 0; // the step it lies on the way to
        bool        bad  = false;
    };

    const dtNavMeshQuery& query_;
    const Ways&           ways_;
    const Danger&         danger_;
    const bool            look_; // only looks whether the way is calm: stops at the first danger

    auto bad(const Point& at) const -> bool
    {
        return danger_(at, 0.0f).has_value();
    }

public:
    Path                          way; // complete: bent; else: up to the last place before the danger
    std::optional<std::size_t>    blocked;
    std::unordered_set<dtPolyRef> closed; // the ground of the stretch it could not get round

    Bend(const dtNavMeshQuery& query, const Ways& ways, const Danger& danger, const Path& path, const Ground& start, const bool look = false)
    : query_(query)
    , ways_(ways)
    , danger_(danger)
    , look_(look)
    {
        way.complete       = path.complete;
        way.steep          = path.steep;
        Point       from   = start.at;
        Ground      ground = start; // where the next walk begins
        std::size_t i      = 0;
        while (i < path.steps.size())
        {
            if (path.steps[i].across)
            {
                // a crossing: its far end cannot be moved
                if (const auto what = danger_(path.steps[i].at, 0.0f))
                {
                    stop(what, { groundAt(query_, path.steps[i].at).ref });
                    return;
                }

                add(path.steps[i], from);
                ground = groundAt(query_, from);
                ++i;
                continue;
            }

            std::vector<Sample> samples{ { from, ground.ref, i, false } };
            Tread               tread(query_, ground);
            std::size_t         end = i;
            Point               at  = from;
            for (; end < path.steps.size() && !path.steps[end].across; ++end)
            {
                const Point& to     = path.steps[end].at;
                const float  length = dtVdist(at.data(), to.data());
                const int    count  = std::max(1, static_cast<int>(std::ceil(length / SampleStep)));
                for (int s = 1; s <= count; ++s)
                {
                    Point line{};
                    dtVlerp(line.data(), at.data(), to.data(), static_cast<float>(s) / static_cast<float>(count));
                    const auto& under = tread.to(line);
                    samples.push_back({ under.at, under.ref, end, bad(under.at) });
                }

                at = to;
            }

            if (!walk(samples, from))
            {
                return;
            }

            i = end;
        }
    }

private:
    void add(const Step& step, Point& from)
    {
        way.length += dtVdist(from.data(), step.at.data());
        way.steps.push_back(step);
        from = step.at;
    }

    void stop(const std::optional<std::size_t> what, const std::vector<dtPolyRef>& stretch)
    {
        blocked      = what;
        way.complete = false;
        closed.insert(stretch.begin(), stretch.end());
        closed.erase(0);
    }

    // one walk between two crossings
    auto walk(const std::vector<Sample>& samples, Point& from) -> bool
    {
        const auto  runUp  = static_cast<std::size_t>(RunUp / SampleStep);
        std::size_t done   = 0; // samples walked so far
        const auto  walkTo = [&](const std::size_t last)
        {
            for (std::size_t s = done; s < last; ++s)
            {
                // the corner between two steps
                if (samples[s + 1].step != samples[s].step && s > 0)
                {
                    add({ samples[s].at, std::nullopt }, from);
                }
            }

            if (last > done)
            {
                add({ samples[last].at, std::nullopt }, from);
            }

            done = last;
        };

        for (std::size_t s = 1; s < samples.size(); ++s)
        {
            if (!samples[s].bad)
            {
                continue;
            }

            // to where it stays clear for as long as a run-up
            std::size_t after = s;
            std::size_t clear = 0;
            for (std::size_t k = s; k < samples.size(); ++k)
            {
                ++clear;
                if (samples[k].bad)
                {
                    clear = 0;
                }

                if (clear > runUp)
                {
                    break;
                }

                after = k + 1;
            }

            const std::size_t      before = std::max(done, s - std::min(s, runUp));
            std::vector<dtPolyRef> stretch;
            for (std::size_t k = s; k < std::min(after, samples.size()); ++k)
            {
                if (samples[k].bad)
                {
                    stretch.push_back(samples[k].ref);
                }
            }

            const std::size_t join   = std::min(after, samples.size() - 1);
            const auto        what   = danger_(samples[s].at, 0.0f);
            const auto        detour = [&]() -> std::optional<std::vector<Point>>
            {
                if (look_ || samples[join].bad)
                {
                    return std::nullopt; // (samples[join]: the end of the walk lies in it)
                }

                const Point to = samples[join].at;
                return around(
                    query_, ways_, samples[before].at, &to, [&](const Point& p)
                    {
                        return bad(p);
                    },
                    [&](const Ground& here)
                    {
                        if (flat(here.at, to) > CellSize * 1.5f || std::abs(here.at[1] - to[1]) > 3.0f)
                        {
                            return false;
                        }

                        dtQueryFilter filter;
                        filter.setExcludeFlags(DisabledFlag | JumpFlag);
                        float                     hit = 0.0f;
                        float                     normal[3]{};
                        std::array<dtPolyRef, 32> polys{};
                        int                       count = 0;
                        if (dtStatusFailed(query_.raycast(here.ref, here.at.data(), to.data(), &filter, &hit, normal, polys.data(), &count, static_cast<int>(polys.size()))) || hit <= 1.0f ||
                            ways_.shuts(polys.data(), count))
                        {
                            return false;
                        }

                        Point middle{};
                        dtVlerp(middle.data(), here.at.data(), to.data(), 0.5f);
                        return !bad(middle);
                    });
            }();
            if (!detour)
            {
                walkTo(before);
                stop(what, stretch);
                return false;
            }

            walkTo(before);
            for (const auto& at : *detour)
            {
                add({ at, std::nullopt }, from);
            }

            add({ samples[join].at, std::nullopt }, from);
            done = join;
            s    = join;
        }

        walkTo(samples.size() - 1);
        return true;
    }
};

// The way up to a calm place: cut back from its end to the last place with CalmMargin to spare.
inline void cutBack(const dtNavMeshQuery& query, Path& path, const Ground& start, const Danger& danger)
{
    std::vector<Step> kept;
    std::vector<Step> best;
    Point             from = start.at;
    Tread             tread(query, start);
    for (const auto& step : path.steps)
    {
        if (!step.across)
        {
            const float length = dtVdist(from.data(), step.at.data());
            for (float s = SampleStep * 2.0f; s < length; s += SampleStep * 2.0f)
            {
                Point line{};
                dtVlerp(line.data(), from.data(), step.at.data(), s / length);
                const Point at = tread.to(line).at;
                if (!danger(at, CalmMargin))
                {
                    best = kept;
                    best.push_back({ at, std::nullopt });
                }
            }
        }

        kept.push_back(step);
        from = step.at;
        tread.from(groundAt(query, from));
        if (!danger(step.at, CalmMargin))
        {
            best = kept;
        }
    }

    path.steps  = std::move(best);
    path.length = 0.0f;
    from        = start.at;
    for (const auto& step : path.steps)
    {
        path.length += dtVdist(from.data(), step.at.data());
        from = step.at;
    }
}

// A danger answered once for each yalm of ground: the tries of one plan look at the same places again and again.
inline auto remembered(const Danger& danger, const Point& goal) -> Danger
{
    auto known = std::make_shared<std::unordered_map<std::uint64_t, std::optional<std::size_t>>>();
    return [known, &danger, goal](const Point& at, float margin) -> std::optional<std::size_t>
    {
        if (flat(at, goal) < GoalReach)
        {
            return danger(at, margin - GoalRoom);
        }

        if (margin != 0.0f)
        {
            return danger(at, margin);
        }

        const auto part = [](const float value, const float cell, const std::uint64_t mask) -> std::uint64_t
        {
            return static_cast<std::uint64_t>(static_cast<std::int64_t>(std::floor(value / cell))) & mask;
        };
        const auto key = part(at[0], 1.0f, 0xFFFF) | part(at[2], 1.0f, 0xFFFF) << 16 | part(at[1], 2.0f, 0xFFFF) << 32;
        if (const auto it = known->find(key); it != known->end())
        {
            return it->second;
        }

        const auto what = danger(at, 0.0f);
        known->emplace(key, what);
        return what;
    };
}

// As find(), round what is dangerous. Not complete and not blocked: there is no way at all, danger or not.
// closer: the same dangers, but one the body stands in already reaches only up to it (what it may walk through to get out).
inline auto findSafe(const dtNavMesh& mesh, const dtNavMeshQuery& query, const Ways& ways, dtPolyRef startRef, Point start, const dtPolyRef endRef, const Point& end, const float clearance, const Allow& allow, const Danger& full, const Danger& closer) -> Route
{
    const auto until  = std::chrono::steady_clock::now() + PlanTime;
    Danger     danger = remembered(full, end);

    // it stands in danger: out of it first, the shortest way that goes no closer
    std::vector<Step> out;
    float             outLength = 0.0f;
    if (danger(start, 0.0f))
    {
        const auto leave = around(
            query, ways, start, nullptr, [&](const Point& at)
            {
                return closer(at, 0.0f).has_value();
            },
            [&](const Ground& here)
            {
                return !danger(here.at, 1.0f);
            });
        const auto ground = [&]() -> Ground
        {
            if (!leave || leave->empty())
            {
                return {};
            }

            return groundAt(query, leave->back());
        }();
        if (ground.ref)
        {
            Point from = start;
            for (const auto& at : *leave)
            {
                outLength += dtVdist(from.data(), at.data());
                out.push_back({ at, std::nullopt });
                from = at;
            }

            startRef = ground.ref;
            start    = ground.at;
        }
        else
        {
            danger = remembered(closer, end); // (no way out: on, no closer than it stands)
        }
    }

    Route route;
    Care  care;
    care.danger = [&](const Point& at)
    {
        return danger(at, 0.0f).has_value();
    };

    // the shortest way first: most meet no danger, and a careful search asks about danger all over the map
    const auto shortest = find(mesh, query, ways, startRef, start, endRef, end, clearance, allow);
    const bool way      = shortest.complete; // there is one, dangerous or not
    Bend       plain(query, ways, danger, shortest, { startRef, start }, true);
    const bool calm    = !plain.blocked;
    const bool goalBad = danger(end, 0.0f).has_value(); // (then no other way helps)
    if (calm)
    {
        route.path = std::move(plain.way);
    }

    for (int attempt = 0; !calm && attempt < MaxTries; ++attempt)
    {
        auto       path     = find(mesh, query, ways, startRef, start, endRef, end, clearance, allow, &care);
        const bool complete = path.complete;
        if (!complete && attempt > 0)
        {
            break;
        }

        Bend bend(query, ways, danger, path, { startRef, start });
        if (attempt == 0 || !bend.blocked)
        {
            // (blocked: the first way is the shortest one, it waits there and names what stands there)
            route.path    = std::move(bend.way);
            route.blocked = bend.blocked;
        }

        if (!bend.blocked || !complete || goalBad || std::chrono::steady_clock::now() > until)
        {
            break;
        }

        bend.closed.erase(startRef);
        bend.closed.erase(endRef);
        const auto before = care.closed.size();
        care.closed.insert(bend.closed.begin(), bend.closed.end());
        if (care.closed.size() == before)
        {
            break;
        }
    }

    if (route.blocked)
    {
        cutBack(query, route.path, { startRef, start }, danger);

        // it stands too close as it is: to the nearest calm place
        if (route.path.steps.empty() && danger(start, CalmMargin))
        {
            const auto place = around(
                query, ways, start, nullptr, [&](const Point& at)
                {
                    return danger(at, 0.0f).has_value();
                },
                [&](const Ground& here)
                {
                    return !danger(here.at, CalmMargin);
                });
            Point from = start;
            for (const auto& at : place.value_or(std::vector<Point>{}))
            {
                route.path.length += dtVdist(from.data(), at.data());
                route.path.steps.push_back({ at, std::nullopt });
                from = at;
            }
        }
    }

    if (!way)
    {
        route.blocked.reset(); // (what stands there is not why it cannot get there)
    }

    route.path.length += outLength;
    route.path.steps.insert(route.path.steps.begin(), out.begin(), out.end());
    return route;
}

} // namespace travelpath
