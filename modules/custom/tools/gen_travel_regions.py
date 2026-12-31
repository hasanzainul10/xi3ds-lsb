"""Writes modules/custom/lua/travel_regions.lua: the walkable regions of every area with a navmesh, for the route finder's
loose ends (realistic travel).

A region is a part of an area's walking map where every point reaches every other with the links the travel table
counts (the same navpath.exe, climb, wall rule and hand entries as gen_travel_mesh.py: drops one way, climbs up to
CLIMB_UP both ways, hand bridges, one-ways, cuts and snaps). Between regions only one way (a drop) or not at all. The
finder joins a loose end (where a member stands, where the player stands) only to route points whose region reaches
it (the target) or that its region reaches (the start), so a member is never sent to the nearest route point when that
one is on a floor above, on the other side of a cliff or behind a door.

The table, per area:
  pts   the region of each route point (travel_mesh.lua areas[zone].keys order; 0: a fragment, unknown)
  reach { [region] = { regions it reaches one way } } (only regions with a way down to another)
  main  the region of most of the area (cells only where another region has ground too: a position in no cell is in it), or nil
  traps { [region] = true }: a hand entry `trap` stands in it (a floor one falls onto and never leaves on foot), or nil
  cells { [cz] = 'x0:x1:region:ylo:yhi;...' } runs of CELL-yalm cells along x in row cz (floor(z / CELL)) where a
        region other than main has ground, with its height range
Left out, unless a route point stands there: regions smaller than MIN_AREA square yalms (ledges, roofs, fragments), and those
no route point leads to and where no monster or person of data/zones stands (hills behind the walls). A
position there is looked up as the region nearest in height in its cell, or main.

    <python> modules/custom/tools/gen_travel_regions.py <navmesh folder> [--zones 1,2]
Run after gen_travel_mesh.py (it reads travel_mesh.lua for the route points and their snapped positions).
"""

import math
import os
import re
import subprocess
import sys
import tempfile
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_travel_mesh as gtm  # noqa: E402

ROOT = gtm.ROOT
OUT = os.path.join(ROOT, "modules", "custom", "lua", "travel_regions.lua")
CELL = 8.0
MIN_AREA = 400.0
NEAR = 2.5  # a monster or person stands in a region when the walking map is this near
MAIN_SHARE = 0.5  # the largest region is `main` when it holds at least this share of the listed regions' ground


def inhabitants(key):
    """Where the monsters and people of an area stand (data/zones/<key>/mobs.yaml, npcs.yaml: `at: [ x, y, z`)."""
    out = []
    for name in ("mobs.yaml", "npcs.yaml"):
        path = os.path.join(ROOT, "data", "zones", key, name)
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8") as f:
            for m in re.finditer(r"\bat:\s*\[\s*(-?[\d.]+),\s*(-?[\d.]+),\s*(-?[\d.]+)", f.read()):
                at = tuple(float(v) for v in m.groups())
                if any(at):  # (0, 0, 0: placed by a script)
                    out.append(at)
    return out


def spread(start, ways):
    """Everything `ways` leads to from start, start included."""
    seen, todo = set(start), list(start)
    while todo:
        for s in ways[todo.pop()]:
            if s not in seen:
                seen.add(s)
                todo.append(s)
    return seen


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 2
    navdir = args[0]
    only = None
    if "--zones" in args:
        only = {int(v) for v in args[args.index("--zones") + 1].split(",")}
    L = lambda n: os.path.join(ROOT, "modules", "custom", "lua", n)
    travel = gtm.read_lua_data(L("travel_data.lua"))
    gates = gtm.read_lua_data(L("gates_data.lua"))
    mesh = gtm.read_lua_data(L("travel_mesh.lua"))
    areas = dict(gtm.items(mesh["areas"]))
    if gtm.fingerprint(navdir, {a["nav"] for a in areas.values()}) != mesh["navmeshes"]:
        raise SystemExit("travel_mesh.lua was made from other navmeshes: run gen_travel_mesh.py first")
    zone_ids = {z["key"]: zid for zid, z in gtm.items(travel["zones"])}
    hand = gtm.read_all(gtm.HAND, zone_ids)
    pts = gtm.route_points(travel, gates)
    hareas = {z: {"nav": a["nav"], "keys": list(a["keys"])} for z, a in areas.items()}
    hpts = {}
    for z, a in areas.items():
        for k in a["keys"]:
            x, y, zz = (int(v) / 10 for v in k.split(","))
            hpts.setdefault(z, {})[k] = {"x": x, "y": y, "z": zz}
    for e in hand:
        if e["op"] == "snap":
            e["point"] = gtm.key_of(*e["a"])
            p = pts.get(e["zone"], {}).get(e["point"])
            if p:
                hpts[e["zone"]][e["point"]] = p
    lines = gtm.nav_hand_lines([e for e in hand if e["zone"] in hareas], hareas, hpts)
    fd, hand_path = tempfile.mkstemp(suffix=".txt", prefix="travel_regions_hand_")
    with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    zones = sorted(z for z in areas if only is None or z in only)
    q = []
    living = {z: inhabitants(travel["zones"][z]["key"]) for z in zones}
    for z in zones:
        a = areas[z]
        q.append("REGIONS %s" % a["nav"])
        for i in range(len(a["keys"])):
            q.append("LOCATE %s %r %r %r %d" % (a["nav"], a["snap"][3 * i], a["snap"][3 * i + 1], a["snap"][3 * i + 2], i))
        for i, e in enumerate(e for e in hand if e["op"] == "trap" and e["zone"] == z):
            q.append("LOCATE %s %r %r %r %d" % ((a["nav"],) + e["a"] + (i,)))
        for i, at in enumerate(living[z]):
            q.append("LOCATE %s %r %r %r %d" % ((a["nav"],) + at + (i,)))
    res = subprocess.run(
        [gtm.NAVPATH, navdir, str(gtm.CLIMB_UP), hand_path, os.path.join(navdir, "..", "ximeshes")],
        input="\n".join(q) + "\n",
        capture_output=True,
        text=True,
    )
    os.remove(hand_path)
    if res.returncode != 0:
        raise SystemExit("navpath failed: %s" % res.stderr[-2000:])
    out = res.stdout.splitlines()
    k = 0
    body = []
    stats = {"areas": 0, "regions": 0, "runs": 0, "multi": 0}
    for z in zones:
        a = areas[z]
        poly, links = {}, []
        while out[k] != "end":
            f = out[k].split()
            if f[0] == "poly":
                poly[int(f[1])] = (int(f[3]), [float(v) for v in f[4:10]], float(f[10]))
            elif f[0] == "link":
                links.append((int(f[1]), int(f[2])))
            k += 1
        k += 1
        ptReg = []
        for i in range(len(a["keys"])):
            f = out[k].split("\t")
            k += 1
            ptReg.append(poly[int(f[1])][0] if f[1] != "-1" and int(f[1]) in poly else None)
        trapReg = []
        for e in hand:
            if e["op"] == "trap" and e["zone"] == z:
                f = out[k].split("\t")
                k += 1
                if f[1] == "-1" or int(f[1]) not in poly:
                    raise SystemExit("%s: the trap stands on no ground" % e["where"])
                trapReg.append(poly[int(f[1])][0])
        held = set()
        for _ in living[z]:
            f = out[k].split("\t")
            k += 1
            if f[1] != "-1" and int(f[1]) in poly and float(f[2]) < NEAR:
                held.add(poly[int(f[1])][0])
        area = defaultdict(float)
        for c, bb, ar in poly.values():
            area[c] += ar
        succ = defaultdict(set)
        for x, y in links:
            if x in poly and y in poly:
                cx, cy = poly[x][0], poly[y][0]
                if cx != cy:
                    succ[cx].add(cy)
        points = {c for c in ptReg if c is not None}
        used = spread(points, succ) | held
        keep = {c for c, ar in area.items() if ar >= MIN_AREA and c in used} | points | set(trapReg)
        order = sorted(keep, key=lambda c: -area[c])
        rid = {c: n + 1 for n, c in enumerate(order)}
        reach = {}
        for c, r in rid.items():  # (by way of the pieces left out as well: a ledge on the way is a small one)
            others = sorted(rid[s] for s in spread({c}, succ) if s != c and s in rid)
            if others:
                reach[r] = others
        total = sum(area[c] for c in keep)
        mainReg = rid[order[0]] if order and area[order[0]] >= MAIN_SHARE * total else None
        stats["areas"] += 1
        stats["regions"] += len(rid)
        if len(rid) <= 1:
            # one region: nothing to tell apart
            continue
        stats["multi"] += 1
        # cells: per row cz, per region, the x cells it covers, with the height range per cell
        rows = defaultdict(lambda: defaultdict(dict))  # cz -> region -> cx -> [ylo, yhi]
        for c, bb, ar in poly.values():
            r = rid.get(c)
            if r is None:
                continue
            for cx in range(math.floor(bb[0] / CELL), math.floor(bb[3] / CELL) + 1):
                for cz in range(math.floor(bb[2] / CELL), math.floor(bb[5] / CELL) + 1):
                    cell = rows[cz][r].get(cx)
                    if cell is None:
                        rows[cz][r][cx] = [bb[1], bb[4]]
                    else:
                        cell[0], cell[1] = min(cell[0], bb[1]), max(cell[1], bb[4])
        # the main region only where another one has ground in the cell too: anywhere else it goes without saying
        if mainReg:
            for cz in list(rows):
                others = {cx for r, xs in rows[cz].items() if r != mainReg for cx in xs}
                for cx in [cx for cx in rows[cz].get(mainReg, {}) if cx not in others]:
                    del rows[cz][mainReg][cx]
                if not rows[cz].get(mainReg, True):
                    del rows[cz][mainReg]
                if not rows[cz]:
                    del rows[cz]
        cellText = []
        for cz in sorted(rows):
            runs = []
            for r in sorted(rows[cz]):
                xs = sorted(rows[cz][r])
                start = prev = xs[0]
                lo, hi = rows[cz][r][start]
                for cx in xs[1:] + [None]:
                    if cx is not None and cx == prev + 1:
                        lo, hi = min(lo, rows[cz][r][cx][0]), max(hi, rows[cz][r][cx][1])
                        prev = cx
                        continue
                    runs.append("%d:%d:%d:%d:%d" % (start, prev, r, math.floor(lo), math.ceil(hi)))
                    if cx is not None:
                        start = prev = cx
                        lo, hi = rows[cz][r][cx]
            stats["runs"] += len(runs)
            cellText.append("[%d] = '%s'" % (cz, ";".join(runs)))
        body.append("    [%d] = { -- %s" % (z, travel["zones"][z]["key"]))
        body.append("        pts = { %s }," % ", ".join(str(rid.get(c, 0)) if c is not None else "0" for c in ptReg))
        if reach:
            body.append(
                "        reach = { %s },"
                % ", ".join("[%d] = { %s }" % (r, ", ".join(map(str, v))) for r, v in sorted(reach.items()))
            )
        if mainReg:
            body.append("        main = %d," % mainReg)
        if trapReg:
            for c in trapReg:
                if rid[c] in reach or c in ptReg:
                    raise SystemExit("%s: a trap entry stands where a way leads out or a route point is" % a["nav"])
            body.append("        traps = { %s }," % ", ".join("[%d] = true" % r for r in sorted({rid[c] for c in trapReg})))
        body.append("        cells = { %s }," % ", ".join(cellText))
        body.append("    },")
    text = [
        "-- GENERATED by modules/custom/tools/gen_travel_regions.py. Do not edit by hand. Run it again after",
        "-- gen_travel_mesh.py (the route points, the hand entries or the navmeshes changed).",
        "-- The walkable regions of each area with more than one (travel_route.lua joins a loose end only to route points",
        "-- whose region reaches it); the header of the generator explains the fields. Cells are %d yalms." % CELL,
        "local d = {}",
        "",
        "d.cell = %d" % CELL,
        "d.areas =",
        "{",
    ] + body + ["}", "", "return d", ""]
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(text))
    print(
        "wrote %s (%d bytes): %d areas, %d with more than one region, %d regions, %d cell runs"
        % (os.path.relpath(OUT, ROOT), os.path.getsize(OUT), stats["areas"], stats["multi"], stats["regions"], stats["runs"])
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
