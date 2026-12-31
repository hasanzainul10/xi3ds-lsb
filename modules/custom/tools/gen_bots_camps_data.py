"""Writes modules/custom/lua/bots_camps_data.lua: the bot parties' camp table (step 3 of the 2026-12-09 camp plan).

Which camps exist comes from the era leveling guides (bots_camps_guides.py: era guides and forum camp
lists). Everything else comes from OUR zone data, never from the guides:
  * the camp's monsters: the spawns of data/zones/<zone>/mobs.yaml whose name is one of the camp's monsters;
  * their levels (the guides' levels are not always this server's);
  * the spots: the camp's monster spawns grouped by distance (a spawn without a fixed point counts at the middle of its
    region), one spot per group; with a zone line named by the guide, the spots nearest that zone line first;
  * the dangers: aggressive monsters near each spot (their levels), and night / weather monsters in the zone.
A guide monster this server does not have (another server's, [S] zones) is left out; a camp left with none is reported
and not written.

    python modules/custom/tools/gen_bots_camps_data.py           (writes the Lua file)
    python modules/custom/tools/gen_bots_camps_data.py dump ZONE (what spawns in one zone, to write a camp entry)
Run it again after a release changes the zone data.
"""

import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
ZONES = os.path.join(ROOT, "data", "zones")
OUT = os.path.join(ROOT, "modules", "custom", "lua", "bots_camps_data.lua")

# (dump only) spawns closer than this to one another (yalms, flat) are shown as one group
GROUP = 70.0
# a spot: the camp's monster spawns within this of its middle (height counted twice: another floor is far)
SPOT_RADIUS = 45.0
# two spots of a camp (one party each) at least this far apart
SPOT_APART = 80.0
# a spot needs this many of the camp's monster spawns (fewer: a stray, not a camp)
MIN_SPAWNS = 3
# (2026-12-11) the open zones (fields, jungles, deserts): a camp there keeps up to SPOTS_OPEN spots
SPOTS_OPEN = 8
OPEN_ZONES = {
    "valkurm_dunes",
    "buburimu_peninsula",
    "la_theine_plateau",
    "konschtat_highlands",
    "tahrongi_canyon",
    "jugner_forest",
    "pashhow_marshlands",
    "meriphataud_mountains",
    "sauromugue_champaign",
    "rolanberry_fields",
    "batallia_downs",
    "qufim_island",
    "yuhtunga_jungle",
    "yhoator_jungle",
    "eastern_altepa_desert",
    "western_altepa_desert",
    "bibiki_bay",
    "the_sanctuary_of_zitah",
    "beaucedine_glacier",
    "east_ronfaure",
    "west_ronfaure",
    "north_gustaberg",
    "south_gustaberg",
    "east_sarutabaruta",
    "west_sarutabaruta",
    "carpenters_landing",
    "cape_teriggan",
    "xarcabard",
    # (2026-12-16, the Lv30-75 camps) the open areas of the higher levels
    "lufaise_meadows",
    "misareaux_coast",
    "attohwa_chasm",
    "uleguerand_range",
    "valley_of_sorrows",
    "wajaom_woodlands",
    "bhaflau_thickets",
    "caedarva_mire",
    "mount_zhayolm",
}
# aggressive monsters this close to a spot are its dangers (height counted twice)
DANGER_NEAR = 60.0
# a spot is left out when 3+ always-aggressive monsters this many levels over its own are near (or one 15+ over:
# Fuligo, Lv84, shows as Rotten_Jam beside Outer Horutoto's Lv23-26 Ghouls)
UNSAFE_OVER, UNSAFE_COUNT, UNSAFE_ONE = 5, 3, 15
# chain fillers this close to a spot count for it
FILL_NEAR = 80.0

TEMPLATE_SKIP = {
    "notorious",
    "event",
    "called",
    "battlefield",
    "fished",
}  # (template type: never a camp monster)
SPAWN_SKIP = {"scripted", "lottery"}  # (spawn type: not a steady spawn)
SPAWN_TIMED = {
    "at_night",
    "at_evening",
    "weather",
    "fog",
}  # (a danger that comes at times only)


def zone_id_of(mob_id):
    return (mob_id - 0x1000000) >> 12


def strip_variant(name):
    return re.sub(r"_(fished|VD)$", "", name)


def read_regions(folder):
    """region name -> list of (x, z) points of its outline"""
    out, cur, inpoly = {}, None, False
    path = os.path.join(folder, "regions.yaml")
    if not os.path.exists(path):
        return out
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = re.match(r"^  ([A-Za-z0-9_]+):\s*$", line)
            if m:
                cur, inpoly = m.group(1), False
                out[cur] = []
                continue
            if re.match(r"^    poly:", line):
                inpoly = True
                continue
            if re.match(r"^    \S", line):
                inpoly = False
                continue
            m = re.match(r"^      - \[([-\d.]+), ([-\d.]+), ([-\d.]+)\]", line)
            if m and inpoly and cur:
                out[cur].append(
                    (float(m.group(1)), float(m.group(2)), float(m.group(3)))
                )
    return out


def centroid(pts):
    return (
        sum(p[0] for p in pts) / len(pts),
        sum(p[1] for p in pts) / len(pts),
        sum(p[2] for p in pts) / len(pts),
    )


def read_zonelines(folder):
    """[(to zone, (x, y, z))]: where each zone line of this zone is"""
    out, to, frm = [], None, None
    path = os.path.join(folder, "zone.yaml")
    if not os.path.exists(path):
        return out
    inside = False
    with open(path, encoding="utf-8") as f:
        for line in f:
            if re.match(r"^\S", line):
                inside = line.startswith("zonelines:")
                continue
            if not inside:
                continue
            if re.match(r"^  \S", line):
                if to and frm:
                    out.append((to, frm))
                to, frm = None, None
                continue
            m = re.match(r"^    from:\s*\[([-\d.]+), ([-\d.]+), ([-\d.]+)\]", line)
            if m:
                frm = tuple(float(v) for v in m.groups())
            m = re.match(r"^    to:\s*(\S+)", line)
            if m:
                to = m.group(1)
    if to and frm:
        out.append((to, frm))
    return out


def read_mobs(folder):
    """templates: name -> dict(aggressive, links, skip, timed); spawns: [dict(id, name, template, lv, pos, timed)]"""
    templates, spawns = {}, []
    sec, cur, spawn = None, None, None
    path = os.path.join(folder, "mobs.yaml")
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = re.match(r"^([a-z_]+):", line)
            if m:
                sec = m.group(1)
                continue
            if sec == "templates":
                m = re.match(r"^  (\S+):\s*$", line)
                if m:
                    cur = templates.setdefault(
                        m.group(1),
                        dict(
                            aggressive=False,
                            links=False,
                            skip=False,
                            timed=None,
                            display=None,
                        ),
                    )
                    continue
                if cur is None:
                    continue
                m = re.match(r"^    type:\s*\[([^\]]*)\]", line)
                if m and TEMPLATE_SKIP & {t.strip() for t in m.group(1).split(",")}:
                    cur["skip"] = True
                m = re.match(r"^    display_name:\s*(\S+)", line)
                if m:
                    cur["display"] = m.group(1)
                m = re.match(r"^\s+aggressive:\s*(true|false)", line)
                if m:
                    cur["aggressive"] = m.group(1) == "true"
                m = re.match(r"^\s+links:\s*(true|false)", line)
                if m:
                    cur["links"] = m.group(1) == "true"
                m = re.match(r"^        type:\s*\[([^\]]*)\]", line)
                if m:
                    kinds = {t.strip() for t in m.group(1).split(",")}
                    if kinds & SPAWN_SKIP:
                        cur["skip"] = True
                    timed = kinds & SPAWN_TIMED
                    if timed:
                        cur["timed"] = sorted(timed)[0]
            elif sec == "spawns":
                m = re.match(r"^  (\d+):", line)
                if m:
                    spawn = dict(
                        id=int(m.group(1)),
                        template=None,
                        script=None,
                        region=None,
                        at=None,
                        lv=None,
                    )
                    spawns.append(spawn)
                    continue
                if spawn is None:
                    continue
                m = re.match(r"^    (template|script|region):\s*(\S+)", line)
                if m:
                    spawn[m.group(1)] = m.group(2)
                m = re.match(r"^    level:\s*\[(\d+),\s*(\d+)\]", line)
                if m:
                    spawn["lv"] = (int(m.group(1)), int(m.group(2)))
                m = re.match(r"^    at:\s*\[([-\d.]+), ([-\d.]+), ([-\d.]+)", line)
                if m:
                    spawn["at"] = tuple(float(v) for v in m.groups())
    return templates, spawns


def read_slots(path):
    """mob id -> its slot (the mobs.yaml 'slots:' members take turns in one spawn: one of them is up at a time)"""
    out, inside, n = {}, False, 0
    if not os.path.exists(path):
        return out
    with open(path, encoding="utf-8") as f:
        for line in f:
            if re.match(r"^\S", line):
                inside = line.startswith("slots:")
                continue
            if not inside:
                continue
            if re.match(r"^  - ", line):
                n += 1
            m = re.match(r"^\s+(\d+):", line)
            if m:
                out[int(m.group(1))] = (os.path.basename(os.path.dirname(path)), n)
    return out


PHOENIX_ZONES = os.path.join(ROOT, "modules", "phoenix", "data", "zones")


def read_zone(folder_name):
    folder = os.path.join(ZONES, folder_name)
    slots = read_slots(os.path.join(folder, "mobs.yaml"))
    for mid, key in read_slots(
        os.path.join(PHOENIX_ZONES, folder_name, "mobs.yaml")
    ).items():
        slots[mid] = ("phoenix",) + key
    regions = read_regions(folder)
    templates, raw = read_mobs(folder)
    spawns = []
    for s in raw:
        t = templates.get(s["template"] or "")
        if t is None or t["skip"] or s["lv"] is None:
            continue
        pos = None
        if s["region"] and regions.get(s["region"]):
            pos = centroid(regions[s["region"]])
        elif s["at"] and not (s["at"][0] == 1 and s["at"][2] == 1):
            pos = s["at"]
        if pos is None:
            continue
        name = s["script"] or t["display"] or strip_variant(s["template"])
        # live: the name the server gives the monster (mob:getName()): its template's display_name, else the template's
        # own name (Rock_Eater_KRT shows as Rock_Eater; Thread_Leech_OC, with none, as Thread_Leech_OC)
        spawns.append(
            dict(
                id=s["id"],
                name=name,
                live=t["display"] or s["template"],
                lv=s["lv"],
                pos=pos,
                aggressive=t["aggressive"],
                links=t["links"],
                timed=t["timed"],
                slot=slots.get(s["id"], s["id"]),
            )
        )
    zone_id = zone_id_of(raw[0]["id"]) if raw else None
    return dict(
        folder=folder_name, id=zone_id, spawns=spawns, zonelines=read_zonelines(folder)
    )


def flat(a, b):
    return math.hypot(a[0] - b[0], a[2] - b[2])


def near3(a, b):
    """distance with the height counted twice: in a dungeon another floor right above is far"""
    return math.sqrt((a[0] - b[0]) ** 2 + (a[2] - b[2]) ** 2 + (2 * (a[1] - b[1])) ** 2)


def spot_groups(points, first):
    """compact spots, densest first: the spawn with the most others within SPOT_RADIUS is a spot's middle, those
    spawns are its spot; again with the rest. A spot needs MIN_SPAWNS spawns, the camp's first monster among them, and
    stays SPOT_APART from the spots before it"""
    left = list(points)
    out, middles = [], []
    while True:
        best = None
        for p in left:
            if any(near3(p["pos"], m) < SPOT_APART for m in middles):
                continue
            around = [q for q in left if near3(q["pos"], p["pos"]) < SPOT_RADIUS]
            if (
                len(around) >= MIN_SPAWNS
                and any(q["name"] == first for q in around)
                and (best is None or len(around) > len(best[1]))
            ):
                best = (p, around)
        if best is None:
            return out
        middles.append(best[0]["pos"])
        out.append((best[0]["pos"], best[1]))
        for q in best[1]:
            left.remove(q)


def groups(points):
    """single-link groups of spawns closer than GROUP to one another"""
    left = list(points)
    out = []
    while left:
        g = [left.pop()]
        i = 0
        while i < len(g):
            near = [p for p in left if flat(p["pos"], g[i]["pos"]) < GROUP]
            for p in near:
                left.remove(p)
            g.extend(near)
            i += 1
        out.append(g)
    return out


def dump(folder_name):
    z = read_zone(folder_name)
    print(f"{folder_name}: zone {z['id']}, {len(z['spawns'])} steady spawns")
    by = {}
    for s in z["spawns"]:
        by.setdefault(s["name"], []).append(s)
    for name, ss in sorted(by.items(), key=lambda kv: min(s["lv"][0] for s in kv[1])):
        lo = min(s["lv"][0] for s in ss)
        hi = max(s["lv"][1] for s in ss)
        flags = (
            ("AGGRO " if ss[0]["aggressive"] else "")
            + ("links " if ss[0]["links"] else "")
            + (ss[0]["timed"] or "")
        )
        gs = sorted(groups(ss), key=len, reverse=True)
        where = ", ".join(
            f"{len(g)}@({centroid([p['pos'] for p in g])[0]:.0f},{centroid([p['pos'] for p in g])[2]:.0f})"
            for g in gs[:5]
        )
        print(f"  {name:24s} Lv{lo}-{hi:<3d} x{len(ss):<3d} {flags:20s} {where}")
    for to, frm in z["zonelines"]:
        print(f"  zoneline -> {to} at ({frm[0]:.0f},{frm[2]:.0f})")


def build_camp(c, z, problems):
    """one guide camp -> its table entry (None when our data has none of its monsters where the guide says)"""
    wanted = set(c["mobs"])
    main = [s for s in z["spawns"] if s["name"] in wanted]
    missing = sorted(wanted - {s["name"] for s in main})
    if missing:
        problems.append(f"{c['name']}: not in our data: {', '.join(missing)}")
    if not main:
        problems.append(
            f"{c['name']}: no camp written (none of its monsters spawns here)"
        )
        return None

    fills = set(c.get("fill") or [])
    spots = []
    # (a stray few, or none of the camp's first monster: a Snipper group is no Beach Pugil beach)
    for anchor, g in spot_groups(main, c["mobs"][0]):
        # anchor: the spawn point at the spot's middle, on the ground the monsters walk on
        mid = anchor
        fill_ids = sorted(
            s["id"]
            for s in z["spawns"]
            if s["name"] in fills and near3(s["pos"], mid) < FILL_NEAR
        )
        danger = {}
        for s in z["spawns"]:
            if (
                not s["aggressive"]
                or s["name"] in wanted
                or near3(s["pos"], mid) >= DANGER_NEAR
            ):
                continue
            d = danger.setdefault(
                s["name"],
                dict(lo=s["lv"][0], hi=s["lv"][1], n=0, timed=s["timed"], slots=set()),
            )
            d["lo"], d["hi"] = min(d["lo"], s["lv"][0]), max(d["hi"], s["lv"][1])
            d["slots"].add(s["slot"])
            d["n"] = len(d["slots"])
        hi = max(p["lv"][1] for p in g)
        # (a spawn slot counts once over all names: its goblin and its ghoul are never up together)
        strong = len(
            set().union(
                *[
                    d["slots"]
                    for d in danger.values()
                    if not d["timed"] and d["hi"] >= hi + UNSAFE_OVER
                ]
            )
        )
        huge = [
            n
            for n, d in danger.items()
            if not d["timed"] and d["hi"] >= hi + UNSAFE_ONE
        ]
        if strong >= UNSAFE_COUNT or huge:
            why = (
                ", ".join(huge)
                if huge
                else f"{strong} aggressive monsters {UNSAFE_OVER}+ levels over its own"
            )
            problems.append(
                f"{c['name']}: a spot left out, near ({anchor[0]:.0f}, {anchor[2]:.0f}): {why}"
            )
            continue
        # aggro: how many of its own monsters are aggressive (one per spawn slot)
        aggro = len({p["slot"] for p in g if p["aggressive"]})
        spots.append(
            dict(
                x=anchor[0],
                y=anchor[1],
                z=anchor[2],
                mid=mid,
                n=len(g),
                ids=sorted(p["id"] for p in g),
                fill=fill_ids,
                lo=min(p["lv"][0] for p in g),
                hi=hi,
                aggro=aggro,
                danger=danger,
            )
        )
    if not spots:
        problems.append(
            f"{c['name']}: no spot with {MIN_SPAWNS}+ of its monsters together, {c['mobs'][0]} among them"
        )
        return None

    line = None
    if c.get("near"):
        lines = [frm for to, frm in z["zonelines"] if to == c["near"]]
        if lines:
            line = lines[0]
        else:
            problems.append(f"{c['name']}: no zone line to {c['near']}")
    if line:
        spots.sort(key=lambda s: flat(s["mid"], line))
    else:
        spots.sort(key=lambda s: -s["n"])
    # (2026-12-11) the guides' party counts were retail's crowd; a bot world holds more parties. In the open
    # fields a camp keeps every spot our spawns give (80+ yalms apart, safe), up to SPOTS_OPEN; a dungeon keeps the
    # guides' count (its tunnels are cramped)
    keep = (
        max(c["parties"], min(len(spots), SPOTS_OPEN))
        if z["folder"] in OPEN_ZONES
        else c["parties"]
    )
    spots = spots[: max(1, keep)]
    live = sorted({p["live"] for p in main})
    return dict(
        zone=z["id"],
        folder=z["folder"],
        c=c,
        spots=spots,
        live=live,
        lo=min(s["lo"] for s in spots),
        hi=max(s["hi"] for s in spots),
    )


def lua_str(s):
    return "'" + str(s).replace("\\", "\\\\").replace("'", "\\'") + "'"


def lua_list(items):
    return "{ " + ", ".join(items) + " }" if items else "{}"


WEIGHT = {"standard": 3, "alternate": 1}


def write(camps):
    out = []
    out.append("-----------------------------------")
    out.append(
        "-- The bot parties' camp table (step 3 of the 2026-12-09 camp plan). GENERATED: do not edit by hand."
    )
    out.append("--   python modules/custom/tools/gen_bots_camps_data.py")
    out.append(
        "-- Camps: modules/custom/tools/bots_camps_guides.py (the era guides). Levels, spots and dangers: our"
    )
    out.append(
        "-- data/zones/*/mobs.yaml. A camp: zone id, name, guide (the guides' party levels, for the log), kind and"
    )
    out.append(
        "-- weight (standard 3, alternate 1), mobs / fill (names), live (the names the server gives its monsters,"
    )
    out.append(
        "-- mob:getName(): Thread_Leech_OC for Thread_Leech), lv (its monsters' levels at its spots), note, and"
    )
    out.append(
        "-- spots: one party each: x, y, z (a spawn point at its middle), n (its monster spawns), ids (their mob ids),"
    )
    out.append(
        "-- fill (chain filler ids near), lo / hi (their levels), aggro (how many of them are aggressive) and danger:"
    )
    out.append("-- { name, lowest Lv, highest Lv, count,")
    out.append(
        "-- when (nil: always; at_night, at_evening, weather, fog) } for each aggressive monster within"
    )
    out.append(
        f"-- {DANGER_NEAR:.0f} yalms. A spot: its monster spawns within {SPOT_RADIUS:.0f} yalms, spots {SPOT_APART:.0f}+ apart; height counts"
    )
    out.append("-- twice in these distances (another floor of a dungeon is far).")
    out.append("-----------------------------------")
    out.append("return {")
    for k in camps:
        c = k["c"]
        out.append("    {")
        out.append(
            f"        zone = {k['zone']}, name = {lua_str(c['name'])}, guide = {{ {c['guide'][0]}, {c['guide'][1]} }},"
        )
        out.append(
            f"        kind = {lua_str(c['kind'])}, weight = {WEIGHT[c['kind']]}, lv = {{ {k['lo']}, {k['hi']} }},"
        )
        out.append(f"        mobs = {lua_list([lua_str(m) for m in c['mobs']])},")
        out.append(f"        live = {lua_list([lua_str(m) for m in k['live']])},")
        out.append(
            f"        fill = {lua_list([lua_str(m) for m in c.get('fill') or []])},"
        )
        out.append(f"        note = {lua_str(c.get('note') or '')},")
        out.append("        spots = {")
        for s in k["spots"]:
            danger = []
            for name, d in sorted(s["danger"].items(), key=lambda kv: kv[1]["lo"]):
                when = lua_str(d["timed"]) if d["timed"] else "nil"
                danger.append(
                    f"{{ {lua_str(name)}, {d['lo']}, {d['hi']}, {d['n']}, {when} }}"
                )
            out.append(
                f"            {{ x = {s['x']:.1f}, y = {s['y']:.1f}, z = {s['z']:.1f}, n = {s['n']}, lo = {s['lo']}, hi = {s['hi']}, aggro = {s['aggro']},"
            )
            out.append(f"                ids = {lua_list([str(i) for i in s['ids']])},")
            out.append(
                f"                fill = {lua_list([str(i) for i in s['fill']])},"
            )
            out.append(f"                danger = {lua_list(danger)} }},")
        out.append("        },")
        out.append("    },")
    out.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")


def main():
    sys.path.insert(0, HERE)
    from bots_camps_guides import CAMPS

    zones, camps, problems = {}, [], []
    for c in CAMPS:
        if c["zone"] not in zones:
            zones[c["zone"]] = read_zone(c["zone"])
        k = build_camp(c, zones[c["zone"]], problems)
        if k:
            camps.append(k)
    write(camps)
    spots = sum(len(k["spots"]) for k in camps)
    print(
        f"{len(camps)} camps of {len(CAMPS)}, {spots} spots, in {len({k['zone'] for k in camps})} zones -> {OUT}"
    )
    for p in problems:
        print("  note: " + p)
    for k in camps:
        c = k["c"]
        print(
            f"  Lv{k['lo']:>2}-{k['hi']:<2} (guide {c['guide'][0]}-{c['guide'][1]}) {len(k['spots'])}/{c['parties']} spots "
            f"{c['kind']:9s} {c['name']}"
        )


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "dump":
        for zn in sys.argv[2:]:
            dump(zn)
    else:
        main()
