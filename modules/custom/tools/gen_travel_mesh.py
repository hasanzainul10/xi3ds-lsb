"""Writes modules/custom/lua/travel_mesh.lua: walking distances on the server's navmeshes between every pair of route
points inside each area (realistic travel). Read by travel_route.lua.

The route points are the ones travel_route.lua builds from travel_data.lua and gates_data.lua (R.setData): zone line
exits, the spots the lines put you, Home Points, Survival Guides, outposts, the nation teleporters, the Jeuno warper,
chocobo renters and where a town renter sends you, docks and landings. For every ordered pair inside an area (drops
are one way, so both directions) it measures, with navpath.exe (Detour on navmeshes/<Zone>.nav, the server's own
files and filter):
  * the path length with every mesh link (jump and drop links count: a drop that exists is used);
  * connectivity, by a full flood over the mesh links (no search limit);
  * the snapped point of each route point (findNearestPoly, extents 2.5 / 5 / 2.5, then 30 / 60 / 30).

The wall rule: navpath closes every jump link whose horizontal leg, 1.0 yalm above
its upper end, first hits a steep or barrier triangle of the zone's collision mesh (the .ximesh files beside the
navmeshes): the server vetoes only links across barriers, so many go straight through a wall, a rail or a barricade.
Jump links rising more than CLIMB_UP count one way (down). On top of the mesh, the reviewed hand entries of
travel_mesh_hand.txt (next to this file; the format is in its header) close or open single links, bridge mesh defects,
add one-way drops, re-snap points that landed on an arch or a fragment, add mechanisms (lifts, geysers, warp pads:
two route points the member is placed between after a fixed time), cut doors out of the mesh (with an edge of their own
that the finder passes only when the player's access allows: a key item, a mission step), put the same conditions on
zone lines (gates), and add zone changes made by an event (scenes). The generator refuses a bridge across a thin wall
(0.5 yalm at equal height), and an entry that changes nothing: each entry is measured again without it, and what it
changes (a pair it joins, cuts or shortens, a point it moves) is written to the table as its witness, for the tests.
Entries of one paragraph of the hand file (same area and op, the same comment above) are measured together.

Re-snap rule (hand "snap"): of the ground polys within the radius across (10 yalms up and down) of the point, or of
its walk-out point (a door) when one is given, take the group of polys joined by ground links that has the most polys,
and stand at its point nearest the point (or the walk-out point). An arch, a roof or a 1-4 poly fragment loses to the
floor the point's real walk-out uses. Applied only to the points listed, never to all: a real exit pocket behind a
0.5 yalm wall would be pulled through the wall.

    <python> modules/custom/tools/gen_travel_mesh.py <navmesh folder> [--tsv pairs.tsv] [--points points.tsv]
        [--climb N] [--hand travel_mesh_hand.txt] [--ximesh <collision folder>] [--scenes candidates.md]
    <python> modules/custom/tools/gen_travel_mesh.py --scenes candidates.md
    <python> modules/custom/tools/gen_travel_mesh.py --links
Any Python 3 runs it (it needs nothing beyond the standard library, so the 3.14 install with -I works too). The
navmesh folder is an install's server/navmeshes; the collision folder defaults to its sibling server/ximeshes.
navpath.exe must be built first (tools/navpath/build.cmd). Run again only if the zone lines, travel_data.lua, the hand
entries, the navmeshes or the collision meshes change. --tsv also writes every measured pair (with the all-links corner
points), --points every route point with what it is, for the review scripts. --scenes writes the scan of the zone
scripts for zone changes made by events (setPos to another area in a trigger area or an event's end), with what the
hand file already covers, for review; alone it only scans. --links writes only travel_links.lua (the links and doors of
the hand file, for a body's own path search); a full run writes it too.

The generator refuses a mechanism, door or scene end that does not stand on the mesh (no snapped point): the finder
would place a member at the raw coordinates.
"""

import glob
import hashlib
import math
import os
import re
import struct
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
OUT = os.path.join(ROOT, "modules", "custom", "lua", "travel_mesh.lua")
NAVPATH = os.path.join(HERE, "navpath", "navpath.exe")
# what the offline test checks the hand entries by: not read in game
WITNESS_OUT = os.path.join(ROOT, "modules", "custom", "tools", "travel_mesh_witness.lua")
LINKS_OUT = os.path.join(ROOT, "modules", "custom", "lua", "travel_links.lua")
HAND = os.path.join(HERE, "travel_mesh_hand.txt")
POCKETS = os.path.join(HERE, "travel_mesh_pockets.txt")
GROUND = os.path.join(HERE, "travel_mesh_ground.txt")
STEEP = os.path.join(HERE, "travel_mesh_steep.txt")

# Jump links: the server builds them two-way, for mob pathing (navmesh_builder.cpp), from 1 to 5 yalms of rise. A player
# drops down a ledge but cannot climb one: a link rising more than this counts one way only (down). Lower ones (rise <=
# CLIMB_UP) are steps a player walks up. Calibrated on known places: the airship
# docks and Yuhtunga need 1.37, the Jugner KRT enclave's way out (1.50) and the Sauromugue pocket (1.63) must stay
# closed, so any value from 1.37 to 1.49 works. The FFXI step height itself is not documented.
CLIMB_UP = 1.4
JOBS = max(1, min(8, (os.cpu_count() or 2) - 2))  # navpath processes at once

# where a member comes into an area (and starts a real walk): a zone line's spot, a warp's, a landing, a renter's
# field spot, the far end of a mechanism (a lift, a geyser, a warp pad), the far side of a door, where a scene puts you
ARRIVAL_KINDS = {
    "entry",
    "hp",
    "guide",
    "outpost",
    "land",
    "rentout",
    "mech",
    "door",
    "scenein",
}


def f32(v):
    """v as a 32-bit float, as navpath reads and prints it."""
    return struct.unpack("f", struct.pack("f", v))[0]


# ------------------------------------------------------------------------------------------ a small Lua table reader
TOKEN = re.compile(
    r"\s+|--[^\n]*|(?P<str>'(?:[^'\\]|\\.)*'|\"(?:[^\"\\]|\\.)*\")|(?P<num>-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)"
    r"|(?P<name>[A-Za-z_]\w*)|(?P<sym>[{}\[\]=,;.])"
)


def tokens(src):
    pos = 0
    out = []
    while pos < len(src):
        m = TOKEN.match(src, pos)
        if not m:
            raise ValueError("cannot read Lua at %r" % src[pos : pos + 40])
        pos = m.end()
        if m.lastgroup:
            out.append((m.lastgroup, m.group(m.lastgroup)))
    return out


def unquote(s):
    return re.sub(
        r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), s[1:-1]
    )


def read_lua_data(path):
    """The fields a generated data file sets on its table: `local d = {}`, `d.k = <value>`, `return d`."""
    toks = tokens(open(path, encoding="utf-8").read())
    i = 0

    def value():
        nonlocal i
        kind, v = toks[i]
        if kind == "str":
            i += 1
            return unquote(v)
        if kind == "num":
            i += 1
            return float(v) if ("." in v or "e" in v.lower()) else int(v)
        if kind == "name":
            i += 1
            return {"true": True, "false": False, "nil": None}[v]
        if v == "{":
            i += 1
            arr, rec = [], {}
            while toks[i][1] != "}":
                if toks[i][1] == "[":
                    i += 1
                    k = value()
                    i += 2  # ] =
                    rec[k] = value()
                elif toks[i][0] == "name" and toks[i + 1][1] == "=":
                    k = toks[i][1]
                    i += 2
                    rec[k] = value()
                else:
                    arr.append(value())
                if toks[i][1] in (",", ";"):
                    i += 1
            i += 1
            if rec:
                for n, a in enumerate(arr):
                    rec[n + 1] = a
                return rec
            return arr
        raise ValueError("unexpected %r" % v)

    data = {}
    while i < len(toks):
        kind, v = toks[i]
        if (
            kind == "name"
            and v == "d"
            and i + 3 < len(toks)
            and toks[i + 1][1] == "."
            and toks[i + 3][1] == "="
        ):
            key = toks[i + 2][1]
            i += 4
            data[key] = value()
        else:
            i += 1
    return data


def items(t):
    """(key, value) of a Lua table read as a list or a dict."""
    return list(enumerate(t, 1)) if isinstance(t, list) else list(t.items())


# ----------------------------------------------------------------------------------------------- the route points
def key_of(x, y, z):
    """The point's key, as travel_route.lua makes it: x, y, z times 10, rounded down after adding a half."""
    return "%d,%d,%d" % tuple(math.floor(v * 10 + 0.5) for v in (x, y, z))


def route_points(travel, gates):
    """{ zone: { key: {x, y, z, kinds:set} } } in travel_route.lua's node order (R.setData)."""
    pts = {}

    def add(zone, x, y, z, kind, label):
        k = key_of(x, y, z)
        p = pts.setdefault(zone, {}).setdefault(
            k, {"x": x, "y": y, "z": z, "kinds": set(), "labels": []}
        )
        p["kinds"].add(kind)
        p["labels"].append(label)

    name = lambda z: travel["zones"].get(z, {}).get("name", str(z))
    for zone, lst in items(gates["gates"]):
        for g in lst:
            # A line into its own area counts outside a city (Pso'Xja's portal maze, Ru'Hmet, Hu'Xzoi, Upper
            # Delkfutt's Tower); in a city it is a Mog House door. As travel_route.lua's countsLine
            if g["to"] != zone or travel["zones"].get(zone, {}).get("type") != "city":
                add(
                    g["to"],
                    g["ax"],
                    g["ay"],
                    g["az"],
                    "entry",
                    "in from %s" % name(zone),
                )
                add(zone, g["x"], g["y"], g["z"], "exit", "line to %s" % name(g["to"]))
    for i, h in items(travel["homepoints"]):
        add(h["zone"], h["x"], h["y"], h["z"], "hp", "Home Point %d" % i)
    for i, s in items(travel["guides"]):
        add(s["zone"], s["x"], s["y"], s["z"], "guide", "Survival Guide %d" % i)
    for r, o in items(travel["outposts"]):
        add(o["zone"], o["x"], o["y"], o["z"], "outpost", "outpost %d" % r)
    for s, t in items(travel["teleports"]):
        add(t["zone"], t["x"], t["y"], t["z"], "spell", "Teleport %s" % s)
    for t in travel["teleporters"]:
        add(
            t["zone"],
            t["x"],
            t["y"],
            t["z"],
            "tele",
            "teleporter %s" % t.get("npc", ""),
        )
    w = travel.get("jeunoWarper")
    if w:
        add(w["zone"], w["x"], w["y"], w["z"], "warper", "Outpost Warper")
    for zone, r in items(travel["renters"]):
        if r.get("out"):
            o = r["out"]
            add(
                o["zone"],
                o["x"],
                o["y"],
                o["z"],
                "rentout",
                "chocobo from %s" % name(zone),
            )
        for s in r["spots"]:
            add(zone, s["x"], s["y"], s["z"], "renter", "chocobo renter")
    for s in travel["ships"]:
        add(
            s["to"],
            s["ax"],
            s["ay"],
            s["az"],
            "land",
            "%s from %s" % (s["kind"], name(s["from"])),
        )
        add(
            s["from"],
            s["x"],
            s["y"],
            s["z"],
            "dock",
            "%s to %s" % (s["kind"], name(s["to"])),
        )
    return pts


def nav_files(navdir):
    norm = lambda s: re.sub(r"[^a-z0-9]", "", s.lower())
    return {norm(f[:-4]): f for f in os.listdir(navdir) if f.endswith(".nav")}, norm


def fingerprint(navdir, files):
    """Which walking maps a table was made from: a hash over the .nav files of its areas."""
    h = hashlib.sha256()
    for name in sorted(files):
        with open(os.path.join(navdir, name), "rb") as f:
            h.update(hashlib.sha256(f.read()).digest())
    return h.hexdigest()[:16]


# ------------------------------------------------------------------------------------------------- the hand entries
HAND_OPS = {
    "trap",
    "block",
    "open",
    "bridge",
    "oneway",
    "hop",
    "snap",
    "mechanism",
    "door",
    "gate",
    "scene",
    "point",
}


def read_needs(text):
    """A hand entry's needs: '-' nothing, key=A+B (key items, all of them), mission=LOG.ID, access=NAME."""
    if text == "-":
        return {}
    kind, _, value = text.partition("=")
    if not value or kind not in ("key", "mission", "access"):
        raise ValueError("needs: -, key=NAME[+NAME], mission=LOG.ID or access=NAME")
    if kind == "key":
        return {"keyItem": value.split("+")}
    if kind == "mission" and not re.match(r"^[A-Z]+\.[A-Z0-9_]+$", value):
        raise ValueError("mission=LOG.ID, e.g. COP.THE_LOST_CITY")
    return {kind: value}


def lua_str(text):
    """A Lua string literal in single quotes: backslashes and quotes escaped, line breaks refused."""
    if "\n" in text or "\r" in text:
        raise SystemExit("a line break in a name: %r" % text)
    return "'%s'" % text.replace("\\", "\\\\").replace("'", "\\'")


def lua_needs(needs):
    """The needs as a Lua table: { keyItem = 'A' } or { keyItem = { 'A', 'B' } }, { mission = '..' }, { access = '..' }."""
    if not needs:
        return "{}"
    if "keyItem" in needs:
        ki = needs["keyItem"]
        return "{ keyItem = %s }" % (
            lua_str(ki[0])
            if len(ki) == 1
            else "{ %s }" % ", ".join(lua_str(k) for k in ki)
        )
    k = next(iter(needs))
    return "{ %s = %s }" % (k, lua_str(needs[k]))


def thin_wall(a, b):
    """A gap of one mesh cell (cellSize 0.5) at equal height: the mark of a thin wall or fence, never a defect."""
    return (
        0.4 <= math.hypot(b[0] - a[0], b[2] - a[2]) <= 0.6 and abs(b[1] - a[1]) <= 0.2
    )


def read_hand(path, zone_ids, pocket=False):
    """The entries of travel_mesh_hand.txt, each with the comment lines above it (its note). Stops on a bad entry.
    pocket: travel_mesh_pockets.txt, tested on the collision mesh: thin walls are ruled out already, and no witness."""
    entries, note = [], []
    for n, raw in enumerate(open(path, encoding="utf-8"), 1):
        line = raw.strip()
        if not line:
            note = []
            continue
        if line.startswith("#"):
            note.append(line.lstrip("# ").rstrip())
            continue
        f = line.split()
        where = "%s:%d" % (os.path.basename(path), n)
        if len(f) < 2 or f[1] not in HAND_OPS:
            raise SystemExit("%s: unknown entry: %s" % (where, line))
        if f[0] not in zone_ids:
            raise SystemExit("%s: unknown zone key %s" % (where, f[0]))
        e = {
            "zone": zone_ids[f[0]],
            "key": f[0],
            "op": f[1],
            "where": where,
            "note": " ".join(note),
            "pocket": pocket,
        }
        try:
            if e["op"] == "snap":
                e["radius"] = float(f[2])
                e["a"] = tuple(float(v) for v in f[3:6])
                e["via"] = tuple(float(v) for v in f[6:9]) if len(f) >= 9 else None
            elif e["op"] == "door":
                e["dir"] = f[2]
                if e["dir"] not in ("oneway", "twoway", "closed"):
                    raise ValueError("twoway, oneway or closed")
                e["needs"] = read_needs(f[3])
                e["seconds"] = float(f[4])
                e["c"] = tuple(float(v) for v in f[5:8])
                e["radius"] = float(f[8])
                rest = f[9:]
                if e["dir"] != "closed":
                    e["a"] = tuple(float(v) for v in rest[0:3])
                    e["b"] = tuple(float(v) for v in rest[3:6])
                    rest = rest[6:]
                else:
                    e["a"] = e["c"]
                e["name"] = " ".join(rest)
                if e["radius"] <= 0 or not e["name"] or len(e["c"]) != 3:
                    raise ValueError("a radius and a name")
            elif e["op"] == "gate":
                if f[2] not in zone_ids:
                    raise ValueError("unknown zone key %s" % f[2])
                e["toZone"] = zone_ids[f[2]]
                e["needs"] = read_needs(f[3])
                rest = f[4:]
                e["at"] = None
                if rest and rest[0].startswith("@"):
                    e["at"] = tuple(float(v) for v in rest[0][1:].split(","))
                    if len(e["at"]) != 3:
                        raise ValueError("@x,y,z: the line's exit")
                    rest = rest[1:]
                e["name"] = " ".join(rest)
                if not e["needs"] or not e["name"]:
                    raise ValueError("needs and a name")
            elif e["op"] in ("point", "trap"):
                e["a"] = tuple(float(v) for v in f[2:5])
                e["name"] = " ".join(f[5:])
                if len(e["a"]) != 3 or not e["name"]:
                    raise ValueError("x y z and a name")
            elif e["op"] == "scene":
                e["needs"] = read_needs(f[2])
                e["seconds"] = float(f[3])
                e["a"] = tuple(float(v) for v in f[4:7])
                if f[7] not in zone_ids:
                    raise ValueError("unknown zone key %s" % f[7])
                e["toZone"] = zone_ids[f[7]]
                e["b"] = tuple(float(v) for v in f[8:11])
                e["name"] = " ".join(f[11:])
                if e["seconds"] <= 0 or not e["name"] or len(e["b"]) != 3:
                    raise ValueError("seconds, both spots and a name")
            elif e["op"] == "mechanism":
                if f[2] not in ("oneway", "twoway"):
                    raise ValueError("oneway or twoway")
                e["twoway"] = f[2] == "twoway"
                seconds, _, needs = f[3].partition("/")
                e["seconds"] = float(seconds)
                e["needs"] = read_needs(needs) if needs else {}
                e["a"] = tuple(float(v) for v in f[4:7])
                e["b"] = tuple(float(v) for v in f[7:10])
                e["name"] = " ".join(f[10:])
                if e["seconds"] <= 0 or not e["name"]:
                    raise ValueError("seconds and a name")
            else:
                e["a"] = tuple(float(v) for v in f[2:5])
                e["b"] = tuple(float(v) for v in f[5:8])
                if len(f) != 8:
                    raise ValueError("six numbers")
        except (ValueError, IndexError) as err:
            raise SystemExit("%s: bad entry (%s): %s" % (where, err, line))
        if not pocket and e["op"] in ("bridge", "oneway") and thin_wall(e["a"], e["b"]):
            raise SystemExit(
                "%s: refused: a 0.5 yalm gap at equal height is a thin wall, not a mesh defect: %s"
                % (where, line)
            )
        entries.append(e)
    return entries


def read_all(path, zone_ids):
    """The reviewed entries, then the two lists found on the collision mesh (slits, and hops where the map is cut)."""
    return (
        read_hand(path, zone_ids)
        + read_hand(POCKETS, zone_ids, True)
        + read_hand(GROUND, zone_ids, True)
    )


def read_steep(zone_ids):
    """The pairs of route points between which the walking map leads only up what no player climbs."""
    with open(STEEP, encoding="utf-8") as f:
        rows = [line.split() for line in f if line.strip() and line[0] != "#"]
    return {(zone_ids[z], a, b) for z, a, b in rows}


def nav_hand_lines(entries, areas, pts):
    """The entries as navpath reads them (nav file names; a snap at the route point's exact data coordinates)."""
    out = []
    for e in entries:
        nav = areas[e["zone"]]["nav"]
        if e["op"] == "snap":
            p = pts[e["zone"]][e["point"]]
            line = "%s snap %r %r %r %r" % (nav, p["x"], p["y"], p["z"], e["radius"])
            if e["via"]:
                line += " %r %r %r" % e["via"]
        elif e["op"] == "door":
            line = "%s cut %r %r %r %r" % ((nav,) + e["c"] + (e["radius"],))
        elif e["op"] in ("mechanism", "gate", "scene", "point", "trap"):
            continue
        else:
            line = "%s %s %r %r %r %r %r %r" % ((nav, e["op"]) + e["a"] + e["b"])
        out.append(line)
    return out


def write_links(entries, zones):
    """travel_links.lua: what a body's own path search (BotTravelTo) must know that the walking map has wrong."""
    by_zone = {}
    for e in entries:
        if e["op"] == "door":
            line = "{ 'cut', %r, %r, %r, %r }" % (tuple(e["c"]) + (e["radius"],))
        elif e["op"] in ("block", "open", "bridge", "oneway", "hop"):
            line = "{ '%s', %r, %r, %r, %r, %r, %r }" % (
                (e["op"],) + tuple(e["a"]) + tuple(e["b"])
            )
        else:
            continue
        by_zone.setdefault(e["zone"], []).append(line)
    L = [
        "-- GENERATED by modules/custom/tools/gen_travel_mesh.py --links from travel_mesh_hand.txt and",
        "-- travel_mesh_pockets.txt and travel_mesh_ground.txt. Do not edit by hand.",
        "-- What the walking map has wrong, reviewed, for a travelling body's own path search (travel_plan.h readFixes):",
        "--   bridge  a, b: joined both ways            oneway  a, b: only from a to b",
        "--   block   a, b: this jump link is no way    open    a, b: this jump link is stairs, both ways",
        "--   hop     a, b: as oneway, between the one piece of ground nearest to each",
        "--   cut     c, radius: a door (the route table crosses it, never a plain walk)",
        "return",
        "{",
    ]
    for zone in sorted(by_zone):
        L.append("    [%d] = -- %s" % (zone, zones[zone]["name"]))
        L.append("    {")
        L += ["        %s," % line for line in by_zone[zone]]
        L.append("    },")
    L += ["}", ""]
    with open(LINKS_OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(L))
    return sum(len(v) for v in by_zone.values())


def run_navpath(navdir, climb, queries, hand_lines, ximesh, walls=None):
    """navpath.exe on the queries with these hand lines: (stdout lines, {(nav, op, x, y, z): times used}). walls: a dict
    filled with the jump links the wall rule closed per nav file (count)."""
    fd, hand_path = tempfile.mkstemp(suffix=".txt", prefix="travel_hand_")
    with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(hand_lines) + "\n")
    # the areas are measured side by side: each process gets whole areas (field 1 of a query is its nav file), the largest first
    by_nav = {}
    for q in queries:
        by_nav.setdefault(q.split()[0], []).append(q)
    parts = [[] for _ in range(max(1, min(JOBS, len(by_nav))))]
    for group in sorted(by_nav.values(), key=len, reverse=True):
        min(parts, key=len).extend(group)
    try:
        with ThreadPoolExecutor(len(parts)) as pool:
            results = list(
                pool.map(
                    lambda part: subprocess.run(
                        [NAVPATH, navdir, climb, hand_path, ximesh],
                        input="\n".join(part) + "\n",
                        capture_output=True,
                        text=True,
                    ),
                    parts,
                )
            )
    finally:
        os.remove(hand_path)
    for res in results:
        if res.returncode != 0:
            raise SystemExit("navpath failed: %s" % res.stderr[-2000:])
    used = {}
    for line in "\n".join(res.stderr for res in results).splitlines():
        if line.startswith("HANDFULL"):
            raise SystemExit("navpath: %s" % line)
        if line.startswith("WALL ") and walls is not None:
            _, nav, n, how = line.split()
            walls[nav] = (int(n), how)
        if line.startswith("HAND "):
            _, nav, op, n, x, y, z = line.split()
            # (every process prints every entry: 0 where its area is another's)
            k = (nav, op, round(float(x), 1), round(float(y), 1), round(float(z), 1))
            used[k] = max(used.get(k, 0), int(n))
    return [line for res in results for line in res.stdout.splitlines()], used


def parse_rows(lines):
    """navpath's lines as {(zone, i, j): fields} (fields: the split line)."""
    rows = {}
    for line in lines:
        p = line.split("\t")
        zone, i, j = (int(v) for v in p[0].split("|"))
        rows[(zone, i, j)] = p
    return rows


def pair_value(p):
    """(all yalms, bot yalms) of a measured pair, -1 for no path; None when it did not measure."""
    if not p or p[1] != "ok":
        return None
    return (
        round(float(p[6])) if p[5] == "1" else -1,
        round(float(p[14])) if p[13] == "1" else -1,
    )


def witness(with_rows, without_rows, zone, n, e):
    """What one hand entry changes in its area, from the pairs measured with and without it: a pair whose connectivity
    changes (first), else one whose length changes by a yalm or more, else (snap) the point that moves. None: no
    effect (an unused entry)."""
    longer = None
    for i in range(n):
        for j in range(n):
            if i == j:
                continue
            a = pair_value(with_rows.get((zone, i, j)))
            b = pair_value(without_rows.get((zone, i, j)))
            if a is None or b is None:
                continue
            for col in (0, 1):
                if (a[col] >= 0) != (b[col] >= 0):
                    return {
                        "i": i,
                        "j": j,
                        "why": "joins" if a[col] >= 0 else "cuts",
                        "bot": col == 1,
                    }
                if longer is None and a[col] >= 0 and abs(a[col] - b[col]) >= 1:
                    longer = {
                        "i": i,
                        "j": j,
                        "why": "shorter" if a[col] < b[col] else "longer",
                        "bot": col == 1,
                    }
    if longer:
        return longer
    if e["op"] == "snap":
        k = e["index"]
        for (z, i, j), p in with_rows.items():
            q = without_rows.get((z, i, j))
            if p[1] == "ok" and q and q[1] == "ok" and (i == k or j == k):
                col = 21 if i == k else 22
                if p[col] != q[col]:
                    return {"i": k, "j": k, "why": "moves"}
    return None


# ------------------------------------------------------------------------------------- the scan for event zone changes
SET_POS = re.compile(r"player:setPos\(([^()]*)\)")
HANDLER = re.compile(r"(on\w+)\s*=\s*function|function\s+[\w.:]*\.(on\w+)\s*\(")
CHECKS = re.compile(
    r"(hasKeyItem\([^)]*\)|getCurrentMission\([^)]*\)|hasCompletedMission\([^)]*\)|getRank\([^)]*\)"
    r"|getCharVar\([^)]*\)|getMainJob\(\)|getMainLvl\(\)|hasItem\([^)]*\)|getNation\(\))"
)


def scan_scenes(travel, hand, out_path):
    """Every player:setPos(x, y, z, rot, zone) to another area in a zone script or an NPC script, in a trigger area or
    an event's end (onTriggerAreaEnter, onEventFinish), written to out_path as a list for review: the area, the file
    and line, the handler, the destination, the checks seen in the same handler, and whether the hand file has a scene
    or a gate between the two areas. Returns the number of candidates."""
    by_key = {z["key"]: zid for zid, z in items(travel["zones"])}
    covered = {(e["zone"], e["toZone"]) for e in hand if e["op"] in ("scene", "gate")}
    rows = []
    for path in sorted(
        glob.glob(os.path.join(ROOT, "scripts", "zones", "*", "Zone.lua"))
        + glob.glob(os.path.join(ROOT, "scripts", "zones", "*", "npcs", "*.lua"))
    ):
        folder = (
            os.path.relpath(path, os.path.join(ROOT, "scripts", "zones"))
            .replace("\\", "/")
            .split("/")[0]
        )
        here = by_key.get(re.sub(r"[^a-z0-9_]", "", folder.lower()))
        lines = open(path, encoding="utf-8", errors="replace").read().split("\n")
        handler, start = None, 0
        for n, line in enumerate(lines, 1):
            m = HANDLER.search(line)
            if m:
                handler, start = m.group(1) or m.group(2), n
            pos = SET_POS.search(line)
            if not pos or handler not in ("onTriggerAreaEnter", "onEventFinish"):
                continue
            args = [a.strip() for a in pos.group(1).split(",")]
            if len(args) != 5:
                continue
            dest = (
                int(args[4])
                if args[4].isdigit()
                else by_key.get(args[4].replace("xi.zone.", "").lower())
            )
            if dest is None or dest == here:
                continue
            checks = sorted(
                {c for c in CHECKS.findall("\n".join(lines[start - 1 : n]))}
            )
            name = os.path.basename(path)[:-4]
            rows.append(
                (
                    folder,
                    "%s:%d" % (os.path.relpath(path, ROOT).replace("\\", "/"), n),
                    handler,
                    "trigger area" if name == "Zone" else "NPC %s" % name,
                    travel["zones"].get(dest, {}).get("key", str(dest)),
                    ", ".join(args[:3]),
                    "; ".join(checks) or "none seen",
                    "yes" if (here, dest) in covered else "no",
                )
            )
    with open(out_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(
            "# Event zone changes (generated by gen_travel_mesh.py --scenes, for review)\n\n"
        )
        f.write(
            "Every player:setPos to another area in a trigger area (onTriggerAreaEnter) or an event's end\n"
            "(onEventFinish), in scripts/zones/*/Zone.lua and the NPC scripts. Checks: the calls seen in the same\n"
            "handler, not proof of a condition (read the script). Hand: a scene or a gate between the two areas is in\n"
            "travel_mesh_hand.txt. Missions and quests that move you once (cutscenes) are listed too: most need no\n"
            "entry.\n\n"
        )
        for folder, where, handler, who, dest, at, checks, done in rows:
            f.write(
                "- %s, %s (%s, %s)\n  - to %s at %s\n  - checks: %s\n  - hand: %s\n"
                % (folder, who, where, handler, dest, at, checks, done)
            )
    return len(rows)


# --------------------------------------------------------------------------------------------------------- main
def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 2
    scenes_out = args[args.index("--scenes") + 1] if "--scenes" in args else None
    if args[0] == "--scenes":
        travel = read_lua_data(
            os.path.join(ROOT, "modules", "custom", "lua", "travel_data.lua")
        )
        zone_ids = {z["key"]: zid for zid, z in items(travel["zones"])}
        n = scan_scenes(travel, read_hand(HAND, zone_ids), scenes_out)
        print("wrote %s: %d event zone changes" % (scenes_out, n))
        return 0
    if args[0] == "--links":
        travel = read_lua_data(
            os.path.join(ROOT, "modules", "custom", "lua", "travel_data.lua")
        )
        zones = dict(items(travel["zones"]))
        ids = {z["key"]: i for i, z in zones.items()}
        n = write_links(read_all(HAND, ids), zones)
        print("wrote %s: %d entries" % (LINKS_OUT, n))
        return 0
    navdir = args[0]
    tsv = args[args.index("--tsv") + 1] if "--tsv" in args else None
    points_out = args[args.index("--points") + 1] if "--points" in args else None
    climb = args[args.index("--climb") + 1] if "--climb" in args else str(CLIMB_UP)
    hand_path = args[args.index("--hand") + 1] if "--hand" in args else HAND
    ximesh = (
        args[args.index("--ximesh") + 1]
        if "--ximesh" in args
        else os.path.join(navdir, "..", "ximeshes")
    )
    if not os.path.isdir(ximesh):
        print("collision meshes missing: %s (give --ximesh)" % ximesh)
        return 2
    if not os.path.exists(NAVPATH):
        print("navpath.exe missing: run modules/custom/tools/navpath/build.cmd first")
        return 2

    travel = read_lua_data(
        os.path.join(ROOT, "modules", "custom", "lua", "travel_data.lua")
    )
    gates = read_lua_data(
        os.path.join(ROOT, "modules", "custom", "lua", "gates_data.lua")
    )
    pts = route_points(travel, gates)
    navs, norm = nav_files(navdir)
    zone_ids = {z["key"]: zid for zid, z in items(travel["zones"])}
    hand = read_all(hand_path, zone_ids)
    write_links(hand, dict(items(travel["zones"])))
    if scenes_out:
        sys.stderr.write(
            "event zone changes: %d, in %s\n"
            % (scan_scenes(travel, hand, scenes_out), scenes_out)
        )

    # mechanisms, doors and scenes: their ends are route points (kinds 'mech', 'door', 'scene' and 'scenein')
    def add_point(zone, end, kind, label):
        k = key_of(*end)
        p = pts.setdefault(zone, {}).setdefault(
            k, {"x": end[0], "y": end[1], "z": end[2], "kinds": set(), "labels": []}
        )
        p["kinds"].add(kind)
        p["labels"].append(label)

    for e in hand:
        if e["op"] == "point":
            add_point(e["zone"], e["a"], "spot", e["name"])
        if e["op"] == "mechanism":
            for end, word in ((e["a"], "from"), (e["b"], "to")):
                add_point(e["zone"], end, "mech", "%s (%s)" % (e["name"], word))
        elif e["op"] == "door" and e["dir"] != "closed":
            add_point(e["zone"], e["a"], "door", "%s (side a)" % e["name"])
            add_point(e["zone"], e["b"], "door", "%s (side b)" % e["name"])
        elif e["op"] == "scene":
            add_point(
                e["zone"],
                e["a"],
                "scene",
                "%s (to %s)" % (e["name"], travel["zones"][e["toZone"]]["name"]),
            )
            add_point(
                e["toZone"],
                e["b"],
                "scenein",
                "%s (from %s)" % (e["name"], travel["zones"][e["zone"]]["name"]),
            )
        elif e["op"] == "gate":
            lines = [
                (i, g)
                for i, g in enumerate(dict(items(gates["gates"])).get(e["zone"], []), 1)
                if g["to"] == e["toZone"]
            ]
            if not lines:
                raise SystemExit(
                    "%s: no zone line from %s to %s"
                    % (e["where"], e["key"], e["toZone"])
                )
            e["line"] = None
            if e["at"]:
                # one line of several: its index in the area's list in gates_data.lua (travel_route.lua's entry.line)
                near = [
                    i
                    for i, g in lines
                    if math.dist(e["at"], (g["x"], g["y"], g["z"])) <= 1.0
                ]
                if len(near) != 1:
                    raise SystemExit(
                        "%s: no single zone line to %s at %s"
                        % (e["where"], e["toZone"], e["at"])
                    )
                e["line"] = near[0]

    areas, nomesh = {}, []
    for zone in sorted(pts):
        z = travel["zones"].get(zone)
        nav = navs.get(norm(z["key"])) if z else None
        if not nav:
            nomesh.append(zone)
            continue
        areas[zone] = {"nav": nav, "keys": list(pts[zone])}

    for e in hand:
        if e["op"] == "gate":
            continue
        if e["zone"] not in areas or (e["op"] == "scene" and e["toZone"] not in areas):
            raise SystemExit("%s: %s has no navmesh" % (e["where"], e["key"]))
        if e["op"] == "snap":
            e["point"] = key_of(*e["a"])
            if e["point"] not in pts[e["zone"]]:
                raise SystemExit(
                    "%s: no route point at %s in %s"
                    % (e["where"], e["point"], e["key"])
                )
            e["index"] = areas[e["zone"]]["keys"].index(e["point"])
        if e["op"] == "mechanism" or (e["op"] == "door" and e["dir"] != "closed"):
            keys = areas[e["zone"]]["keys"]
            e["from"], e["to"] = keys.index(key_of(*e["a"])), keys.index(
                key_of(*e["b"])
            )
        if e["op"] == "scene":
            e["from"] = areas[e["zone"]]["keys"].index(key_of(*e["a"]))
            e["to"] = areas[e["toZone"]]["keys"].index(key_of(*e["b"]))

    def area_queries(zone):
        """Every ordered pair of the area (drops are one way, so both directions); one point: itself (its snap)."""
        keys, out = areas[zone]["keys"], []
        nav = areas[zone]["nav"]
        for i, a in enumerate(keys):
            for j, b in enumerate(keys):
                if i != j:
                    pa, pb = pts[zone][a], pts[zone][b]
                    out.append(
                        "%s %r %r %r %r %r %r %d|%d|%d"
                        % (
                            nav,
                            pa["x"],
                            pa["y"],
                            pa["z"],
                            pb["x"],
                            pb["y"],
                            pb["z"],
                            zone,
                            i,
                            j,
                        )
                    )
        if len(keys) == 1:
            p = pts[zone][keys[0]]
            out.append(
                "%s %r %r %r %r %r %r %d|0|0"
                % (nav, p["x"], p["y"], p["z"], p["x"], p["y"], p["z"], zone)
            )
        return out

    queries = [q for zone in sorted(areas) for q in area_queries(zone)]
    sys.stderr.write(
        "%d route points in %d areas with a navmesh, %d ordered pairs, %d hand entries\n"
        % (
            sum(len(a["keys"]) for a in areas.values()),
            len(areas),
            sum(len(a["keys"]) * (len(a["keys"]) - 1) for a in areas.values()),
            len(hand),
        )
    )
    hand_lines = nav_hand_lines(hand, areas, pts)
    walls = {}
    out_lines, used = run_navpath(navdir, climb, queries, hand_lines, ximesh, walls)
    rows = parse_rows(out_lines)

    # an entry of the two lists found on the collision mesh must still match its place (no witness: they join no route points)
    lost = [
        "%s: the %s entry matched nothing" % (e["where"], e["op"])
        for e in hand
        if e["pocket"]
        and not used.get(
            (areas[e["zone"]]["nav"], e["op"]) + tuple(round(f32(v), 1) for v in e["a"])
        )
    ]
    if lost:
        raise SystemExit("\n".join(lost))

    # every entry must change something: a link matched or added, a point re-snapped. Then what it changes, from the
    # area measured again without it (its witness, for the tests)
    for e in hand:
        if e["pocket"] or e["op"] in ("mechanism", "gate", "scene", "point", "trap"):
            continue
        nav = areas[e["zone"]]["nav"]
        if e["op"] == "door":
            k = (nav, "cut") + tuple(round(v, 1) for v in e["c"])
        elif e["op"] == "snap":
            p = pts[e["zone"]][e["point"]]
            # (navpath prints the point as a float, so 500.05 is 500.0 there: round the same float)
            k = (nav, "snap") + tuple(round(f32(p[c]), 1) for c in "xyz")
        else:
            k = (nav, e["op"]) + tuple(round(v, 1) for v in e["a"])
        if not used.get(k):
            raise SystemExit(
                "%s: the %s entry matched nothing on %s" % (e["where"], e["op"], nav)
            )
        # entries of one paragraph (same area, same op, same note) count together: two links that each join the same
        # halves (the Zhayolm sea plane) change something only as a pair
        group = [
            o
            for o in hand
            if (o["zone"], o["op"], o["note"]) == (e["zone"], e["op"], e["note"])
        ]
        others = nav_hand_lines([o for o in hand if o not in group], areas, pts)
        lines, _ = run_navpath(navdir, climb, area_queries(e["zone"]), others, ximesh)
        e["witness"] = witness(
            rows, parse_rows(lines), e["zone"], len(areas[e["zone"]]["keys"]), e
        )
        if not e["witness"]:
            raise SystemExit(
                "%s: the %s entry changes no route point's path: not needed"
                % (e["where"], e["op"])
            )

    snap = {}  # (zone, i) -> (x, y, z) or None
    allL = {}  # (zone, i, j) -> yalms or -1
    partial = []
    steep = read_steep(zone_ids)
    stats = {"pairs": 0, "all": 0}
    tsv_rows = []
    for line in out_lines:
        p = line.split("\t")
        zone, i, j = (int(v) for v in p[0].split("|"))
        if p[1] != "ok":
            if p[1] in ("nostart", "noload"):
                snap.setdefault((zone, i), None)
            if p[1] == "noend":
                snap.setdefault((zone, j), None)
            if i != j:
                allL[(zone, i, j)] = -1
            continue
        # 0 tag 1 ok 2 straight 3 snapS 4 snapE | all: 5 conn 6 len 7 len2d 8 pts 9 srvOk 10 srvLen 11 islS 12 islE
        # | bot: 13 conn 14 len 15 len2d 16 pts 17 srvOk 18 srvLen 19 islS 20 islE | 21 snS 22 snE 23 botPath 24 allPath
        snap[(zone, i)] = tuple(float(v) for v in p[21].split(","))
        snap[(zone, j)] = tuple(float(v) for v in p[22].split(","))
        if i == j:
            continue
        stats["pairs"] += 1
        a_ok = p[5] == "1"
        if a_ok and int(p[8]) < 0:
            partial.append((zone, i, j))
        keys = areas[zone]["keys"]
        a_ok = a_ok and (zone, keys[i], keys[j]) not in steep
        allL[(zone, i, j)] = round(float(p[6])) if a_ok else -1
        stats["all"] += a_ok
        if tsv:
            tsv_rows.append(p)

    # a mechanism must join route points that no walk and no other mechanism joins (its witness: route points i, j,
    # not ends of mechanisms, that reach each other with every mechanism of the area but not without this one; a chain,
    # such as Dangruf's three geysers, needs each of its links). One with a twin (Metalworks' two lifts, Ru'Aun's random
    # ways back) passes when it alone joins two route points the bare mesh does not
    def closure(z, mechs):
        n = len(areas[z]["keys"])
        nxt = {
            i: [j for j in range(n) if j != i and allL.get((z, i, j), -1) >= 0]
            for i in range(n)
        }
        for m in mechs:
            nxt[m[0]].append(m[1])
        out = {}
        for i in range(n):
            seen, todo = {i}, [i]
            while todo:
                for j in nxt[todo.pop()]:
                    if j not in seen:
                        seen.add(j)
                        todo.append(j)
            out[i] = seen
        return out

    def mech_edges(e):
        return [(e["from"], e["to"])] + ([(e["to"], e["from"])] if e["twoway"] else [])

    for e in hand:
        if e["op"] != "mechanism":
            continue
        z = e["zone"]
        others = [
            m
            for o in hand
            if o["op"] == "mechanism" and o["zone"] == z and o is not e
            for m in mech_edges(o)
        ]
        full, without, bare = (
            closure(z, others + mech_edges(e)),
            closure(z, others),
            closure(z, []),
        )
        real = [
            i for i, k in enumerate(areas[z]["keys"]) if pts[z][k]["kinds"] - {"mech"}
        ]
        # a parallel one (Metalworks' two lifts, Ru'Aun's random way back) only joins what the bare mesh does not
        e["witness"] = next(
            (
                {"i": i, "j": j, "why": "joins"}
                for i in real
                for j in real
                if j in full[i] and j not in without[i]
            ),
            None,
        ) or next(
            (
                {"i": i, "j": j, "why": "joins", "parallel": True}
                for i in real
                for j in real
                if j in full[i]
                and j not in bare[i]
                and closure(z, mech_edges(e)).get(i, set()) >= {j}
            ),
            None,
        ) or next(
            # It opens a part of the area no route point reaches otherwise: its landing (a
            # tower floor of Ru'Hmet, a room of Ru'Avitau, a map of Alzadaal), where spots stand but no line or warp
            (
                {"i": i, "j": end, "why": "opens"}
                for end in ([e["to"], e["from"]] if e["twoway"] else [e["to"]])
                for i in real
                if end in full[i] and end not in without[i]
            ),
            None,
        )
        if not e["witness"] and e["to"] not in bare[e["from"]]:
            # One of many between floating islands (Riverne): others lead there too, no walk does
            e["witness"] = {"i": e["from"], "j": e["to"], "why": "opens"}
        if not e["witness"]:
            raise SystemExit(
                "%s: the mechanism '%s' joins no route points the mesh does not: not needed"
                % (e["where"], e["name"])
            )

    # every end of a mechanism, a door or a scene stands on the mesh (the finder places a member there)
    for e in hand:
        ends = []
        if e["op"] == "mechanism" or (e["op"] == "door" and e["dir"] != "closed"):
            ends = [(e["zone"], e["from"], e["a"]), (e["zone"], e["to"], e["b"])]
        elif e["op"] == "scene":
            ends = [(e["zone"], e["from"], e["a"]), (e["toZone"], e["to"], e["b"])]
        elif e["op"] == "point":
            ends = [(e["zone"], areas[e["zone"]]["keys"].index(key_of(*e["a"])), e["a"])]
        for zone, i, at in ends:
            if snap.get((zone, i)) is None:
                raise SystemExit(
                    "%s: the %s end at %s has no mesh near it: move it onto the floor"
                    % (e["where"], e["op"], at)
                )

    # write
    L = [
        "-- GENERATED by modules/custom/tools/gen_travel_mesh.py. Do not edit by hand. To regenerate (after",
        "-- the zone lines, travel_data.lua or the navmeshes change; navpath.exe built with tools/navpath/build.cmd):",
        "--     <python> modules/custom/tools/gen_travel_mesh.py <install>/server/navmeshes   (see its header)",
        "-- Read by travel_route.lua (realistic travel): walking distances inside each area on the server's navmesh.",
        "--   areas[zone] = { nav, keys, snap, all, mech, doors }",
        "--     keys[i]  the route point i: its x, y, z times 10 rounded, 'x,y,z' (travel_route.lua's pointKey)",
        "--     snap     the point on the mesh where a member stands, x, y, z per point (flat; false: no mesh near it)",
        "--     all[(i - 1) * n + j]  yalms from point i to point j with every mesh link (drops count), -1: no path",
        "--     mech     mechanisms (lifts, geysers, warp pads), { from, to, seconds, name } with from and to indexes into",
        "--              keys: the member is placed from one to the other after `seconds`, no walking (twoway: two entries)",
        "--     doors    doors cut out of the mesh, { from, to, seconds, name, needs } (twoway: two entries): the member",
        "--              passes from one side to the other after `seconds` when the player's access grants needs. A",
        "--              mechanism with needs is listed here too, with nothing cut out",
        "--              ({}: nothing; keyItem = name or { names }; mission = 'LOG.ID'; access = name)",
        "--   nomesh = { zone, ... }  areas with route points but no navmesh (the finder falls back to straight lines)",
        "--   gates = { { from, to, line, needs, name } }  zone lines from area `from` to `to` that pass only when needs",
        "--     is granted (a door in front of them, or the event that moves you, checks it); line: only that line (its",
        "--     index in gates_data.lua's list for `from`), else every line between the two areas",
        "--   scenes = { { zone, i, toZone, j, seconds, needs, name } }  zone changes made by an event (a trigger area, a",
        "--     door that moves you), one way: from route point i of zone to route point j of toZone",
        "local d = {}",
        "",
        "-- the walking maps it was made from (a hash; gen_travel_regions.py and gen_travel_safe.py refuse others)",
        "d.navmeshes = '%s'" % fingerprint(navdir, {a["nav"] for a in areas.values()}),
        "",
        "d.areas =",
        "{",
    ]

    def num(v):
        s = ("%.1f" % v).rstrip("0").rstrip(".")
        return "0" if s in ("-0", "") else s

    unsnapped = []
    for zone, a in sorted(areas.items()):
        keys = a["keys"]
        n = len(keys)
        sn = []
        for i in range(n):
            s = snap.get((zone, i))
            if s is None:
                unsnapped.append((zone, keys[i]))
                sn.append("false, false, false")
            else:
                sn.append("%s, %s, %s" % tuple(num(v) for v in s))
        L.append("    [%d] = { -- %s" % (zone, travel["zones"][zone]["key"]))
        L.append("        nav = %s," % lua_str(a["nav"]))
        L.append("        keys = { %s }," % ", ".join(lua_str(k) for k in keys))
        L.append("        snap = { %s }," % ", ".join(sn))
        mech = []
        for e in hand:
            if e["op"] == "mechanism" and e["zone"] == zone and not e["needs"]:
                name = lua_str(e["name"])
                mech.append(
                    "{ %d, %d, %s, %s }"
                    % (e["from"] + 1, e["to"] + 1, num(e["seconds"]), name)
                )
                if e["twoway"]:
                    mech.append(
                        "{ %d, %d, %s, %s }"
                        % (e["to"] + 1, e["from"] + 1, num(e["seconds"]), name)
                    )
        if mech:
            L.append("        mech = { %s }," % ", ".join(mech))
        # Hand route points (op point): a part of the area no line, warp or mechanism stands in, joined to the
        # rest by the mesh alone; a loose end there has a route point of its own
        spots = [
            str(i + 1) for i, k in enumerate(keys) if "spot" in pts[zone][k]["kinds"]
        ]
        if spots:
            L.append("        spots = { %s }," % ", ".join(spots))
        doors = []
        for e in hand:
            # a mechanism with needs is written as a door: the same edge, nothing cut out of the mesh
            if e["zone"] == zone and (
                (e["op"] == "door" and e["dir"] != "closed") or (e["op"] == "mechanism" and e["needs"])
            ):
                name = lua_str(e["name"])
                doors.append(
                    "{ %d, %d, %s, %s, %s }"
                    % (
                        e["from"] + 1,
                        e["to"] + 1,
                        num(e["seconds"]),
                        name,
                        lua_needs(e["needs"]),
                    )
                )
                if e.get("dir") == "twoway" or e.get("twoway"):
                    doors.append(
                        "{ %d, %d, %s, %s, %s }"
                        % (
                            e["to"] + 1,
                            e["from"] + 1,
                            num(e["seconds"]),
                            name,
                            lua_needs(e["needs"]),
                        )
                    )
        if doors:
            L.append("        doors = { %s }," % ", ".join(doors))
        vals = []
        for i in range(n):
            for j in range(n):
                vals.append("0" if i == j else str(allL.get((zone, i, j), -1)))
        L.append("        all = { %s }," % ", ".join(vals))
        L.append("    },")
    L += [
        "}",
        "",
        "d.nomesh = { %s }" % ", ".join(str(z) for z in nomesh),
        "",
        "d.gates =",
        "{",
    ]
    for e in hand:
        if e["op"] == "gate":
            line = ", line = %d" % e["line"] if e["line"] else ""
            L.append(
                "    { from = %d, to = %d%s, needs = %s, name = %s },"
                % (
                    e["zone"],
                    e["toZone"],
                    line,
                    lua_needs(e["needs"]),
                    lua_str(e["name"]),
                )
            )
    L += ["}", "", "d.scenes =", "{"]
    for e in hand:
        if e["op"] == "scene":
            L.append(
                "    { zone = %d, i = %d, toZone = %d, j = %d, seconds = %s, needs = %s, name = %s },"
                % (
                    e["zone"],
                    e["from"] + 1,
                    e["toZone"],
                    e["to"] + 1,
                    num(e["seconds"]),
                    lua_needs(e["needs"]),
                    lua_str(e["name"]),
                )
            )
    L += ["}", "", "return d", ""]
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(L))

    L = [
        "-- GENERATED by modules/custom/tools/gen_travel_mesh.py with travel_mesh.lua. Do not edit by hand. Read by",
        "-- test_travel_route.lua only: every entry of travel_mesh_hand.txt changes the table.",
        "--   walls[zone] = n  jump links closed by the wall rule (through a wall, a rail or a barricade)",
        "--   hand = { { zone, op, a, b, why, i, j, drops, name, dir }, ... }  route points i, j (indexes into travel_mesh.lua's",
        "--     keys) whose path the entry `why` (joins, cuts, shorter, longer; moves: point i re-snapped; opens: a mechanism's",
        "--     landing j that no route point reaches without it). drops: the points are joined without it too, by a drop",
        "local d = {}",
        "",
        "d.walls = { %s }"
        % ", ".join(
            "[%d] = %d" % (zone, walls[a["nav"]][0])
            for zone, a in sorted(areas.items())
            if walls.get(a["nav"], (0,))[0]
        ),
        "",
        "d.hand =",
        "{",
    ]
    for e in hand:
        if e["pocket"] or e["op"] in ("gate", "scene", "point", "trap"):
            continue
        w = e["witness"]
        fields = [
            "zone = %d" % e["zone"],
            "op = '%s'" % e["op"],
            "a = { %s }" % ", ".join(num(v) for v in e["a"]),
        ]
        if e.get("b"):
            fields.append("b = { %s }" % ", ".join(num(v) for v in e["b"]))
        fields += [
            "why = '%s'" % w["why"],
            "i = %d" % (w["i"] + 1),
            "j = %d" % (w["j"] + 1),
        ]
        if w.get("bot"):
            fields.append("drops = true")
        if e["op"] in ("mechanism", "door"):
            fields.append("name = %s" % lua_str(e["name"]))
        if e["op"] == "door":
            fields.append("dir = '%s'" % e["dir"])
        L.append("    { %s }," % ", ".join(fields))
    L += ["}", "", "return d", ""]
    with open(WITNESS_OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(L))

    if tsv:
        with open(tsv, "w", encoding="utf-8", newline="\n") as f:
            f.write(
                "tag\tstatus\tstraight2d\tsnapS\tsnapE\tconnected\tpath3d\tpath2d\tpts\tserverOk\tserverLen\tislS\t"
                "islE\tbConnected\tbPath3d\tbPath2d\tbPts\tbServerOk\tbServerLen\tbIslS\tbIslE\tsnapStart\t"
                "snapEnd\tbotPath\tallPath\n"
            )
            for p in tsv_rows:
                f.write("\t".join(p) + "\n")

    if points_out:
        with open(points_out, "w", encoding="utf-8", newline="\n") as f:
            f.write("zone\tkey\tindex\tpoint\tkinds\tlabels\tx\ty\tz\tsnap\n")
            for zone, a in sorted(areas.items()):
                for i, k in enumerate(a["keys"]):
                    p = pts[zone][k]
                    s = snap.get((zone, i))
                    f.write(
                        "%d\t%s\t%d\t%s\t%s\t%s\t%r\t%r\t%r\t%s\n"
                        % (
                            zone,
                            travel["zones"][zone]["key"],
                            i + 1,
                            k,
                            ",".join(sorted(p["kinds"])),
                            "; ".join(p["labels"]),
                            p["x"],
                            p["y"],
                            p["z"],
                            "%.1f,%.1f,%.1f" % s if s else "",
                        )
                    )

    print(
        "wrote %s (%d bytes)"
        % (
            os.path.relpath(OUT, ROOT),
            os.path.getsize(OUT),
        )
    )
    print(
        "  areas with a navmesh %d, route points %d, ordered pairs %d: connected %d"
        % (
            len(areas),
            sum(len(a["keys"]) for a in areas.values()),
            stats["pairs"],
            stats["all"],
        )
    )
    print(
        "  paths that stop short of the goal %d; points with no mesh near %d"
        % (len(partial), len(unsnapped))
    )
    print(
        "  hand entries %d: %s"
        % (
            len(hand),
            ", ".join(
                "%s %d" % (op, sum(e["op"] == op for e in hand))
                for op in sorted(HAND_OPS)
            ),
        )
    )
    nocoll = [
        a["nav"]
        for a in areas.values()
        if walls.get(a["nav"], (0, "nocollision"))[1] != "checked"
    ]
    print(
        "  wall rule: %d jump links closed in %d areas; areas without a collision mesh %d%s"
        % (
            sum(walls.get(a["nav"], (0,))[0] for a in areas.values()),
            sum(1 for a in areas.values() if walls.get(a["nav"], (0,))[0]),
            len(nocoll),
            (": " + ", ".join(nocoll)) if nocoll else "",
        )
    )
    print(
        "  areas with route points but no navmesh %d: %s"
        % (
            len(nomesh),
            ", ".join(
                "%d %s" % (z, travel["zones"].get(z, {}).get("key", "?"))
                for z in nomesh
            ),
        )
    )
    for zone, k in unsnapped:
        print(
            "  NO MESH NEAR: %d %s point %s" % (zone, travel["zones"][zone]["key"], k)
        )
    for zone, i, j in partial[:20]:
        print(
            "  SHORT PATH: %d %s %d -> %d"
            % (zone, travel["zones"][zone]["key"], i + 1, j + 1)
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
