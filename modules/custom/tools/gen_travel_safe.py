"""Writes modules/custom/lua/travel_safe.lua: places of each area where no monster lives near, for a body that stops there
alone (a dismissed squadmate logs out in one; bot_travel.lua travel.goSafe).

A spot is ground a player can walk to from a route point, and back from, past the bars of travel_ground.bin (navground.exe
reach), at least CLEAR yalms from every place a monster of the area spawns: its point, or anywhere in its spawn region
(data/zones/<zone>/mobs.yaml and regions.yaml), on the same level (LEVEL yalms of height). Where an area has none, LESS
yalms. Spread SPACING yalms apart.

The table: spots[zone] = { x, y, z, clear, x, y, z, clear, ... }. An area with monsters and no such spot: an empty list. An area
without monsters is not listed: safe anywhere.

    <python with PyYAML> modules/custom/tools/gen_travel_safe.py <navmesh folder> [--zones 1,2]
Run after gen_travel_ground.py (it reads travel_ground.bin, travel_mesh.lua and travel_links.lua). An area without a collision
mesh has no bars: there a spot is ground of a part of the walking map that holds a route point.
"""

import math
import os
import subprocess
import sys
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor

import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_travel_ground as ground  # noqa: E402
import gen_travel_mesh as gtm  # noqa: E402

LOADER = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
ROOT = gtm.ROOT
OUT = os.path.join(ROOT, "modules", "custom", "lua", "travel_safe.lua")
CLEAR, LESS, LEVEL, SPACING = 30.0, 20.0, 10.0, 60.0
STEP = 4.0  # yalms between the points a spawn region is stood for by


def inside(poly, x, z):
    hit = False
    for i, a in enumerate(poly):
        b = poly[i - 1]
        if (a[2] > z) != (b[2] > z) and x < (b[0] - a[0]) * (z - a[2]) / (b[2] - a[2]) + a[0]:
            hit = not hit
    return hit


def lairs(key):
    """Every place a monster of this area spawns, a region as points STEP apart."""
    folder = os.path.join(ROOT, "data", "zones", key)
    path = os.path.join(folder, "mobs.yaml")
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as f:
        spawns = (yaml.load(f, Loader=LOADER) or {}).get("spawns") or {}
    out, names = set(), set()
    for s in spawns.values():
        at, region = s.get("at"), s.get("region")
        # (1, 1, 1) and (0, 0, 0): placed by a script when it is wanted, or fished up
        if at and tuple(at[:3]) not in ((1.0, 1.0, 1.0), (0.0, 0.0, 0.0)):
            out.add(tuple(float(v) for v in at[:3]))
        for r in region if isinstance(region, list) else [region] if region else []:
            names.add(r)
    path = os.path.join(folder, "regions.yaml")
    regions = {}
    if names and os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            regions = (yaml.load(f, Loader=LOADER) or {}).get("regions") or {}
    for n in names:
        poly = (regions.get(n) or {}).get("poly")
        if not poly:
            raise SystemExit("%s: no spawn region %s" % (key, n))
        out.update(tuple(float(v) for v in p) for p in poly)
        high = sum(p[1] for p in poly) / len(poly)
        x0, x1 = min(p[0] for p in poly), max(p[0] for p in poly)
        z0, z1 = min(p[2] for p in poly), max(p[2] for p in poly)
        for i in range(int((x1 - x0) / STEP) + 1):
            for j in range(int((z1 - z0) / STEP) + 1):
                x, z = x0 + i * STEP, z0 + j * STEP
                if inside(poly, x, z):
                    near = min(poly, key=lambda p: (p[0] - x) ** 2 + (p[2] - z) ** 2)
                    out.add((x, near[1] if len(poly) > 8 else high, z))
    return list(out)


def navpath(navdir, queries, hand):
    res = subprocess.run(
        [gtm.NAVPATH, navdir, str(gtm.CLIMB_UP), hand, os.path.join(navdir, "..", "ximeshes")],
        input="\n".join(queries) + "\n",
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        raise SystemExit("navpath failed: %s" % res.stderr[-2000:])
    return res.stdout.splitlines()


def walkable(maps, nav, bars, points, spots):
    """Which of these spots a player can walk to from a route point, and back from."""
    if not os.path.exists(maps.ximesh(nav)):
        return set(spots)
    asked = ["FROM %r %r %r" % tuple(p) for p in points] + ["TO %d %r %r %r" % (i, *p) for i, p in enumerate(spots)]
    answers = (line.split() for line in maps.navground("reach", nav, bars, asked))
    return {spots[int(tag)] for tag, answer in answers if answer == "in"}


def spots_of(job):
    maps, bars, area, key = job
    navdir, hand = maps.navdir, maps.hand
    away = lairs(key)
    if not away:
        return None
    snap = area["snap"]
    points = [snap[3 * i : 3 * i + 3] for i in range(len(area["keys"])) if snap[3 * i] is not False]
    out = navpath(
        navdir,
        ["REGIONS %s" % area["nav"]] + ["LOCATE %s %r %r %r %d" % (area["nav"], *p, i) for i, p in enumerate(points)],
        hand,
    )
    end = out.index("end")
    part, boxes = {}, []
    for line in out[:end]:
        f = line.split()
        if f[0] == "poly":
            part[int(f[1])] = int(f[3])
            boxes.append((int(f[3]), [float(v) for v in f[4:10]], float(f[10])))
    good = {part.get(int(line.split("\t")[1])) for line in out[end + 1 :]} - {None}
    # the points of the ground: the middle of each polygon, more of a wide one
    tries = [tuple(p) for p in points]
    for p, b, size in boxes:
        if p in good and size >= 4:
            wide, deep = b[3] - b[0], b[5] - b[2]
            nx, nz = max(1, round(wide / 15)), max(1, round(deep / 15))
            for i in range(nx):
                for j in range(nz):
                    tries.append((b[0] + wide * (i + 0.5) / nx, (b[1] + b[4]) / 2, b[2] + deep * (j + 0.5) / nz))
    cell = defaultdict(list)
    for m in away:
        cell[(int(m[0] // CLEAR), int(m[2] // CLEAR))].append(m)

    def clear(p):
        cx, cz, best = int(p[0] // CLEAR), int(p[2] // CLEAR), CLEAR
        for x in range(cx - 1, cx + 2):
            for z in range(cz - 1, cz + 2):
                for m in cell.get((x, z), ()):
                    if abs(m[1] - p[1]) < LEVEL:
                        best = min(best, math.hypot(m[0] - p[0], m[2] - p[2]))
        return best

    rated = [(clear(p), p) for p in tries]
    rated = [(c, p) for c, p in rated if c >= LESS]
    if not rated:
        return []
    located = navpath(
        navdir,
        ["REGIONS %s" % area["nav"]] + ["LOCATE %s %r %r %r %d" % (area["nav"], *p, i) for i, (_, p) in enumerate(rated)],
        hand,
    )
    spots = []
    for line, (c, _) in zip(located[located.index("end") + 1 :], rated):
        f = line.split("\t")
        if f[1] != "-1" and part.get(int(f[1])) in good and float(f[2]) <= 1.5:
            # as the table holds it: beside a border, a tenth of a yalm more is another polygon
            spots.append((c, tuple(round(float(v), 1) for v in f[3].split(","))))
    reached = walkable(maps, area["nav"], bars, points, sorted({p for _, p in spots}))
    kept = []
    for least in (CLEAR, LESS):
        for c, p in spots:
            if (
                c >= least
                and p in reached
                and clear(p) >= least
                and all(math.hypot(p[0] - q[0], p[2] - q[2]) >= SPACING or abs(p[1] - q[1]) > LEVEL for q, _ in kept)
            ):
                kept.append((p, least))
        if kept:
            break
    return kept


def main():
    args = sys.argv[1:]
    only = {int(v) for v in args[args.index("--zones") + 1].split(",")} if "--zones" in args else None
    lua = lambda n: os.path.join(ROOT, "modules", "custom", "lua", n)
    travel = gtm.read_lua_data(lua("travel_data.lua"))
    maps = ground.Maps(args[0])
    areas = maps.areas
    bars = ground.read()
    zones = dict(gtm.items(travel["zones"]))
    todo = [z for z in sorted(areas) if (only is None or z in only) and zones[z]["type"] not in ("none", "city")]
    try:
        with ThreadPoolExecutor(ground.JOBS) as pool:
            jobs = [(maps, bars.get(z, (0, {}))[1], areas[z], zones[z]["key"]) for z in todo]
            found = dict(zip(todo, pool.map(spots_of, jobs)))
    finally:
        maps.close()
    body, n, less, empty = [], 0, [], []
    for z in todo:
        if found[z] is None:
            continue
        flat = ", ".join("%g, %g, %g, %d" % (*p, c) for p, c in found[z])
        body.append("    [%d] = { %s }, -- %s" % (z, flat, zones[z]["name"]))
        n += len(found[z])
        if not found[z]:
            empty.append(zones[z]["key"])
        elif found[z][0][1] < CLEAR:
            less.append(zones[z]["key"])
    text = [
        "-- GENERATED by modules/custom/tools/gen_travel_safe.py. Do not edit by hand.",
        "-- Places where no monster spawns near, for a body that stops there alone (bot_travel.lua travel.goSafe):",
        "-- spots[zone] = { x, y, z, yalms clear, ... }. An empty list: an area with monsters and no such place. Not listed: no monsters.",
        "local d = {}",
        "",
        "d.spots =",
        "{",
    ]
    if only is None:
        with open(OUT, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(text + body + ["}", "", "return d", ""]))
    else:
        print("\n".join(body))
    print("%d areas with monsters, %d spots; only %d yalms clear: %s; none: %s" % (len(body), n, LESS, " ".join(less), " ".join(empty)))


if __name__ == "__main__":
    main()
