"""Writes modules/custom/data/travel_ground.bin: where the walking maps let a body go on and the game lets no player (a bank too
steep, a step too high, a gap too narrow). Read by the server (cpp/travel_ground.h, which describes the file).

For each area, navpath/navground.exe follows a player's body over the collision mesh, between every two polygons of the walking
map that touch and along every jump link, fix and tile seam. Each is open, a way round (only by walking round it) or no way.
To these come:
  * travel_ground_learned.txt: borders that pass the test, and yet a player does not follow the way that goes over them (it
    cuts a corner over a curb). They count as a way round. --learn finds them: it follows every way between two route points
    the way the server walks it, adds the borders of each walk a player cannot do, and begins again until there is none.
From these are taken:
  * travel_ground_open.txt: ways reviewed by hand that stay open.
  * the bridge, oneway and open entries of travel_mesh_hand.txt.

    <python> modules/custom/tools/gen_travel_ground.py <navmesh folder> [--learn [--fresh]] [--zones 1,2] [--out <file>]
--learn also follows the pairs of travel_mesh_steep.txt and brings that file up to date (run gen_travel_mesh.py again when it
changed). --fresh forgets what was learned before. With --zones nothing is learned, and only these areas are in the file: give
--out.
Any Python 3 runs it. The collision meshes are read from the navmesh folder's sibling `ximeshes`; an area without one has no
bars. navground.exe must be built first (navpath/build.cmd). Run after gen_travel_mesh.py: it reads travel_mesh.lua and
travel_links.lua.
"""

import argparse
import math
import os
import re
import struct
import subprocess
import sys
import tempfile
import zlib
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_travel_mesh as gtm  # noqa: E402

NAVGROUND = os.path.join(HERE, "navpath", "navground.exe")
OUT = os.path.join(gtm.ROOT, "modules", "custom", "data", "travel_ground.bin")
LEARNED = os.path.join(HERE, "travel_ground_learned.txt")
OPEN = os.path.join(HERE, "travel_ground_open.txt")

ROUND, NO_WAY = 1, 2  # the grades of a bar, as navground.cpp has them
JOBS = min(5, gtm.JOBS)  # areas at once: each takes up to two gigabytes of memory
SAME_WAY = 1.6  # yalms between the ends of a reviewed way and those of the link it opens

# the file (cpp/travel_ground.h)
MAGIC = b"XTG1"
AREA, BORDER, WAY = "<IIIIII", "<II", "<IIhhhhhh"
NO_WAY_BIT = 0x80000000
PER_YALM = 20


def area_key(name):
    return re.sub(r"[^a-z0-9]", "", name.lower())


def read_links():
    """travel_links.lua: { zone: [(what, numbers...)] }, the fixes a travelling body has."""
    out, zone = {}, None
    with open(gtm.LINKS_OUT, encoding="utf-8") as f:
        for line in f:
            area = re.match(r"\s+\[(\d+)\] = ", line)
            entry = re.match(r"\s+\{ '(\w+)', (.+) \},$", line)
            if area:
                zone = out.setdefault(int(area[1]), [])
            elif entry:
                zone.append((entry[1], *entry[2].split(", ")))
    return out


def content(path):
    """The lines of a hand file, as lists of words, without comments."""
    with open(path, encoding="utf-8") as f:
        return [words for words in (line.split("#")[0].split() for line in f) if words]


class Maps:
    """The areas of travel_mesh.lua and where their walking maps and collision meshes are."""

    def __init__(self, navdir, only=None):
        mesh = gtm.read_lua_data(gtm.OUT)
        self.navdir = navdir.replace("\\", "/")
        self.areas = {z: a for z, a in gtm.items(mesh["areas"]) if only is None or z in only}
        if gtm.fingerprint(self.navdir, {a["nav"] for _, a in gtm.items(mesh["areas"])}) != mesh["navmeshes"]:
            raise SystemExit("travel_mesh.lua was made from other navmeshes: run gen_travel_mesh.py first")

        # travel_links.lua as navground.exe reads it
        fd, self.hand = tempfile.mkstemp(suffix=".txt", prefix="travel_ground_hand_")
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
            for zone, entries in read_links().items():
                for entry in entries if zone in self.areas else ():
                    f.write("%s %s\n" % (self.areas[zone]["nav"], " ".join(entry)))

    def close(self):
        os.remove(self.hand)

    def ximesh(self, nav):
        return os.path.join(self.navdir, "..", "ximeshes", nav[: -len(".nav")] + ".ximesh")

    def measured(self):
        """The walking maps with a collision mesh to measure them on."""
        return sorted(nav for nav in {a["nav"] for a in self.areas.values()} if os.path.exists(self.ximesh(nav)))

    def navground(self, mode, nav, bars=None, queries=()):
        """The lines navground.exe prints. bars: { (from, to, *ends): grade }"""
        command = [NAVGROUND, mode, os.path.join(self.navdir, nav), self.ximesh(nav), self.hand]
        bars_path = None
        if bars is not None:
            fd, bars_path = tempfile.mkstemp(suffix=".txt", prefix="travel_ground_bars_")
            with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
                for (a, b, *ends), grade in bars.items():
                    f.write(" ".join(str(v) for v in (a, b, grade, *ends)) + "\n")
            command.append(bars_path)
        try:
            res = subprocess.run(command, input="".join(q + "\n" for q in queries), capture_output=True, text=True)
        finally:
            if bars_path:
                os.remove(bars_path)
        if res.returncode != 0:
            raise SystemExit("%s: navground failed (%d) %s" % (nav, res.returncode, res.stderr[-2000:]))
        return res.stdout.splitlines()


def each(work, things):
    """{ thing: work(thing) }, JOBS at once."""
    with ThreadPoolExecutor(JOBS) as pool:
        return dict(zip(things, pool.map(work, things)))


# ------------------------------------------------------------------------------------------- what is measured
def measure(maps, nav):
    """(which walking map this is, its bars)"""
    lines = maps.navground("borders", nav)
    bars = {}
    for line in lines[1:]:
        f = line.split()
        key = (int(f[0]), int(f[1]), *f[3:])
        bars[key] = max(bars.get(key, ROUND), int(f[2]))
    return int(lines[0].split()[1]), bars


# ------------------------------------------------------------------------------------------- what is learned
def read_learned():
    """{ area: (which walking map, [(polygon, next polygon)]) }"""
    out, area = {}, None
    for f in content(LEARNED) if os.path.exists(LEARNED) else ():
        if f[0] == "area":
            area = out.setdefault(f[1], (int(f[2]), []))
        else:
            area[1].append((int(f[0]), int(f[1])))
    return out


def write_learned(learned):
    text = [
        "# GENERATED by gen_travel_ground.py --learn, which says what this is. Per area: which walking map it was learned on, then the",
        "# borders: polygon, next polygon.",
    ]
    for key, (print_, borders) in sorted(learned.items()):
        if borders:
            text += ["", "area %s %d" % (key, print_)] + ["%d %d" % pair for pair in sorted(set(borders))]
    with open(LEARNED, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(text) + "\n")


def add_learned(nav, print_, bars, learned):
    old_print, borders = learned.get(area_key(nav[:-4]), (print_, []))
    if old_print != print_:
        print("%s: learned on another walking map, left out. Run with --learn" % nav)
        return
    for pair in borders:
        bars.setdefault(pair, ROUND)


# ------------------------------------------------------------------------------------------- what stays open
class Reviewed:
    def __init__(self):
        self.pairs = defaultdict(set)  # area -> (polygon, next polygon)
        self.ways = defaultdict(list)  # area -> (from, to, entry)
        self.used = set()
        self.own = []
        for f in content(OPEN):
            self.add(f)
            self.own.append(tuple(f))
        for f in content(gtm.HAND):
            if f[1] in ("bridge", "oneway", "open"):
                self.add(f)

    def add(self, f):
        area = area_key(f[0])
        if f[1] == "pair":
            self.pairs[area].add((int(f[2]), int(f[3])))
            return
        a, b = [float(v) for v in f[2:5]], [float(v) for v in f[5:8]]
        self.ways[area].append((a, b, tuple(f)))
        if f[1] != "oneway":
            self.ways[area].append((b, a, tuple(f)))

    def opens(self, area, bar):
        if len(bar) == 2:
            if bar in self.pairs[area]:
                self.used.add((area, *bar))
                return True
            return False
        entries = self.of_way(area, bar[2:])
        self.used.update(entries)
        return bool(entries)

    def of_way(self, area, ends):
        """The entries that open the link between these two places."""
        a, b = [float(v) for v in ends[:3]], [float(v) for v in ends[3:]]
        return [e for p, q, e in self.ways[area] if math.dist(a, p) < SAME_WAY and math.dist(b, q) < SAME_WAY]

    def check(self, areas):
        """An entry of travel_ground_open.txt that opens nothing is wrong, or no longer wanted."""
        idle = []
        for f in self.own:
            area = area_key(f[0])
            name = (area, int(f[2]), int(f[3])) if f[1] == "pair" else f
            if area in areas and name not in self.used:
                idle.append(" ".join(f))
        if idle:
            raise SystemExit("travel_ground_open.txt: these open nothing:\n" + "\n".join(idle))


def without_reviewed(nav, bars, reviewed):
    area = area_key(nav[:-4])
    return {bar: grade for bar, grade in bars.items() if not reviewed.opens(area, bar)}


# ------------------------------------------------------------------------------------------- learning
def read_steep():
    """travel_mesh_steep.txt: { area: [(route point, route point)] }"""
    out = defaultdict(list)
    for f in content(gtm.STEEP):
        out[area_key(f[0])].append((f[1], f[2]))
    return out


def ways_to_follow(area, steep):
    """{ tag: (from, to) as keys } and the queries: every pair of route points with a way, and those known to have none."""
    keys = [str(k) for _, k in gtm.items(area["keys"])]
    snap, lengths, n = area["snap"], area["all"], len(keys)
    known = set(steep)
    pairs, queries = [], []
    for i in range(n):
        for j in range(n):
            if i == j or snap[3 * i] is False or snap[3 * j] is False:
                continue
            if lengths[i * n + j] >= 0 or (keys[i], keys[j]) in known:
                queries.append("%d %s" % (len(pairs), " ".join(str(v) for v in snap[3 * i : 3 * i + 3] + snap[3 * j : 3 * j + 3])))
                pairs.append((keys[i], keys[j]))
    return pairs, queries


def follow(maps, area, bars, steep):
    """(borders to learn, links a player only gets over by a way round, refused pairs of route points)"""
    pairs, queries = ways_to_follow(area, steep)
    borders, stuck, refused = set(), [], []
    for line in maps.navground("follow", area["nav"], bars, queries):
        f = line.split()
        if f[0] == "bar" and (int(f[1]), int(f[2])) not in bars:
            borders.add((int(f[1]), int(f[2])))
        elif f[0] == "stuck":
            stuck.append(tuple(f[2:]))
        elif f[0] == "refused":
            refused.append(pairs[int(f[1])])
    return borders, stuck, refused


def learn(maps, measured, reviewed, learned):
    """Follow, learn, and again where something was learned, until every walk is one a player can do."""
    steep = read_steep()
    by_nav = {a["nav"]: a for a in maps.areas.values()}
    todo, refused, links, turn = sorted(measured), {}, {}, 0
    while todo:
        turn += 1

        def one(nav):
            print_, found = measured[nav]
            bars = dict(found)
            add_learned(nav, print_, bars, learned)
            return follow(maps, by_nav[nav], without_reviewed(nav, bars, reviewed), steep[area_key(nav[:-4])])

        done, todo = each(one, todo), []
        count = 0
        for nav, (borders, stuck, refuses) in done.items():
            area = area_key(nav[:-4])
            refused[area] = refuses
            fresh = {pair for pair in borders if pair not in reviewed.pairs[area]}
            links[nav] = [ends for ends in stuck if not reviewed.of_way(area, ends)]
            if fresh:
                old = learned.get(area, (0, []))[1] if learned.get(area, (0, []))[0] == measured[nav][0] else []
                learned[area] = (measured[nav][0], old + sorted(fresh))
                count += len(fresh)
                todo.append(nav)
        print("round %d: %d areas followed, %d borders learned" % (turn, len(done), count), flush=True)
    for nav, ways in sorted(links.items()):
        for ends in ways:
            print("%s: a way uses a link a player only gets over by a way round: %s" % (nav, " ".join(ends)))
    write_learned(learned)
    write_steep(steep, refused)


def write_steep(steep, refused):
    """The refused pairs into travel_mesh_steep.txt: those that lead on again leave it, new ones go to its end."""
    with open(gtm.STEEP, encoding="utf-8") as f:
        lines = f.read().split("\n")
    kept, gone = [], 0
    for line in lines:
        f = line.split("#")[0].split()
        if f and area_key(f[0]) in refused and (f[1], f[2]) not in refused[area_key(f[0])]:
            gone += 1
        else:
            kept.append(line)
    zones = gtm.read_lua_data(os.path.join(gtm.ROOT, "modules", "custom", "lua", "travel_data.lua"))["zones"]
    names = {area_key(zone["key"]): zone["key"] for _, zone in gtm.items(zones)}
    new = ["%s %s %s" % (names[z], *pair) for z, pairs in sorted(refused.items()) for pair in pairs if pair not in steep[z]]
    if gone or new:
        with open(gtm.STEEP, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(kept).rstrip("\n") + "\n" + "".join(line + "\n" for line in new))
        print("travel_mesh_steep.txt: %d pairs left it, %d came in. Run gen_travel_mesh.py again" % (gone, len(new)))


# ------------------------------------------------------------------------------------------- the file
def packed(bars):
    """The two lists of one area, packed, and how many are in each."""
    borders, ways = [], []
    for (a, b, *ends), grade in bars.items():
        if a >= NO_WAY_BIT or b >= NO_WAY_BIT:
            raise SystemExit("a polygon number over 31 bits: the file has no room for it")
        to = b | NO_WAY_BIT if grade == NO_WAY else b
        if ends:
            # Detour's space: y and z the other way round
            at = [float(v) * sign for v, sign in zip(ends, (1, -1, -1, 1, -1, -1))]
            ways.append((a, to, *(round(v * PER_YALM) for v in at)))
        else:
            borders.append((a, to))
    raw = b"".join(struct.pack(BORDER, *v) for v in sorted(borders)) + b"".join(struct.pack(WAY, *v) for v in sorted(ways))
    return zlib.compress(raw, 9), len(borders), len(ways)


def write(path, areas):
    """areas: { zone: (which walking map, bars) }"""
    head, body = b"", b""
    lists = [(zone, print_, *packed(bars)) for zone, (print_, bars) in sorted(areas.items()) if bars]
    start = len(MAGIC) + 4 + struct.calcsize(AREA) * len(lists)
    for zone, print_, data, borders, ways in lists:
        head += struct.pack(AREA, zone, print_, start + len(body), len(data), borders, ways)
        body += data
    with open(path, "wb") as f:
        f.write(MAGIC + struct.pack("<I", len(lists)) + head + body)
    print("%s: %d areas, %d borders, %d links" % (os.path.basename(path), len(lists), sum(v[3] for v in lists), sum(v[4] for v in lists)))


def read(path=OUT):
    """The file again: { zone: (which walking map, bars) }"""
    with open(path, "rb") as f:
        data = f.read()
    if data[: len(MAGIC)] != MAGIC:
        raise SystemExit("%s is no list of ground" % path)
    out = {}
    for i in range(struct.unpack_from("<I", data, len(MAGIC))[0]):
        zone, print_, at, size, borders, ways = struct.unpack_from(AREA, data, len(MAGIC) + 4 + struct.calcsize(AREA) * i)
        raw, bars = zlib.decompress(data[at : at + size]), {}
        edge = struct.calcsize(BORDER) * borders
        for a, b in struct.iter_unpack(BORDER, raw[:edge]):
            bars[(a, b & ~NO_WAY_BIT)] = NO_WAY if b & NO_WAY_BIT else ROUND
        for a, b, *ends in struct.iter_unpack(WAY, raw[edge:]):
            place = tuple(v * sign / PER_YALM for v, sign in zip(ends, (1, -1, -1, 1, -1, -1)))
            bars[(a, b & ~NO_WAY_BIT, *place)] = NO_WAY if b & NO_WAY_BIT else ROUND
        out[zone] = (print_, bars)
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("navmeshes")
    parser.add_argument("--learn", action="store_true")
    parser.add_argument("--fresh", action="store_true")
    parser.add_argument("--zones")
    parser.add_argument("--out", default=OUT)
    args = parser.parse_args()
    only = {int(v) for v in args.zones.split(",")} if args.zones else None
    if only and (args.learn or args.out == OUT):
        raise SystemExit("--zones makes a part of the file: give --out, without --learn")
    maps = Maps(args.navmeshes, only)
    try:
        measured = each(lambda nav: measure(maps, nav), maps.measured())
        reviewed = Reviewed()
        learned = {} if args.fresh else read_learned()
        if args.learn:
            learn(maps, measured, reviewed, learned)
        for nav, (print_, bars) in measured.items():
            add_learned(nav, print_, bars, learned)
        done = {nav: (print_, without_reviewed(nav, bars, reviewed)) for nav, (print_, bars) in measured.items()}
        reviewed.check({area_key(nav[:-4]) for nav in measured})
        write(args.out, {zone: done[a["nav"]] for zone, a in maps.areas.items() if a["nav"] in done})
    finally:
        maps.close()


if __name__ == "__main__":
    main()
