"""Writes modules/custom/lua/travel_data.lua: what a member needs to work out a real trip (realistic travel).

Read by travel_route.lua together with gates_data.lua (the zone lines, both sides, from the kit's build_gates_data.py).
This file adds, per area and per kind of travel, everything the zone lines do not say:
  * zones:      name, type (city / outdoors / dungeon / ...) and whether riding is allowed (zone.yaml misc `mount`),
                after the module data patches the server applies (modules/init.txt order, JSON merge-patch); and the
                content an area belongs to (see content_of), so an area of an expansion the server has off is no stop;
  * homepoints: every Home Point crystal (scripts/globals/homepoint.lua), by its index (the teleport bit);
  * guides:     every Survival Guide (scripts/globals/teleports/survival_guide_map.lua), by its menu index;
  * outposts:   the regional outposts (scripts/globals/conquest.lua) with where the warp puts you
                (scripts/globals/teleports.lua), and the nation teleporters (NPCs calling xi.conquest.teleporterOnTrigger)
                plus the Lower Jeuno Outpost Warper (modules/custom/late/op_warp_jeuno.lua);
  * renters:    the Chocobo Renters (scripts/globals/rental_chocobo.lua, their NPCs from npcs.yaml): level, and for a
                town renter the field spot the chocobo takes you to;
  * ships:      boat, airship, barge and Manaclipper legs. The direction of each leg is HAND-LISTED below (SHIPS):
                the run names in zone.yaml do not read consistently. The schedule (every, offset, boarding end,
                landing) is read from the departure port's run, as src/map/transports/ship_handler.cpp and voyage.h
                read it.
Zone lines behind a door or an event that checks something are the hand entries `gate` of travel_mesh_hand.txt
(gen_travel_mesh.py), not this file. Monsters are left out on purpose: travel times are distance
and fast travel only.

It needs PyYAML (tools/requirements.txt). Run it, from any folder, with the Python that has PyYAML installed, without
-I unless PyYAML is in that Python's own site-packages (with several Pythons on one PC, e.g. 3.12 with PyYAML and 3.14
without: the 3.12 one):
    <python with PyYAML> modules/custom/tools/gen_travel_data.py
Run it again after a release changes the zone or travel data. It prints the counts and any check that failed.
"""

import copy
import glob
import os
import re
import sys

import yaml

try:
    LOADER = yaml.CSafeLoader
except AttributeError:  # no LibYAML: slower, same result
    LOADER = yaml.SafeLoader

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
OUT = os.path.join(ROOT, "modules", "custom", "lua", "travel_data.lua")

# ---------------------------------------------------------------------------------------------------------- hand lists
# Boat and airship legs, by hand for the direction. Each entry: the port you board in and the run there
# (whose docked phase is the boarding), the port you land in and the run there (whose dock is where you land), and
# the pass the player must hold (airship, kazham: ctx fields; barge, manaclipper: a ticket key item, see
# travel_route.lua route.TICKETS). A ferry inside one area (the Carpenters' Landing barges, whose three landings are
# separate parts of the area, and the Bibiki Bay Manaclipper to Purgonorgo Isle) gives the landing spot instead of a
# run: scripts/globals/barge.lua arrivalPos and Bibiki_Bay/Zone.lua. Left out on purpose:
#   * the Manaclipper's round tour (manaclip_bibiki_tours: back where it started);
#   * scenery ships (runs with no docked phase: the airships over Ronfaure, Gustaberg, Sarutabaruta, Batallia,
#     Rolanberry, Sauromugue; Norg's boat; the pirate ships; Arrapago and Sea'lion's Den).
# fmt: off
SHIPS = [
    # (board in,              run there,                  land in,                 run there,                 pass)
    ('port_san_doria',        'sandoria_jeuno_airship',   'port_jeuno',            'jeuno_sandoria_airship',  'airship'),
    ('port_jeuno',            'jeuno_sandoria_airship',   'port_san_doria',        'sandoria_jeuno_airship',  'airship'),
    ('port_bastok',           'bastok_jeuno_airship',     'port_jeuno',            'jeuno_bastok_airship',    'airship'),
    ('port_jeuno',            'jeuno_bastok_airship',     'port_bastok',           'bastok_jeuno_airship',    'airship'),
    ('port_windurst',         'windurst_jeuno_airship',   'port_jeuno',            'jeuno_windurst_airship',  'airship'),
    ('port_jeuno',            'jeuno_windurst_airship',   'port_windurst',         'windurst_jeuno_airship',  'airship'),
    ('kazham',                'kazham_jeuno_airship',     'port_jeuno',            'jeuno_kazham_airship',    'kazham'),
    ('port_jeuno',            'jeuno_kazham_airship',     'kazham',                'kazham_jeuno_airship',    'kazham'),
    ('selbina',               'selbina_mhaura_boat',      'mhaura',                'mhaura_selbina_boat',     None),
    ('mhaura',                'mhaura_selbina_boat',      'selbina',               'selbina_mhaura_boat',     None),
    ('mhaura',                'mhaura_whitegate_boat',    'aht_urhgan_whitegate',  'whitegate_mhaura_boat',   'permit'),
    ('aht_urhgan_whitegate',  'whitegate_mhaura_boat',    'mhaura',                'mhaura_whitegate_boat',   None),
    ('aht_urhgan_whitegate',  'whitegate_nashmau_boat',   'nashmau',               'nashmau_whitegate_boat',  None),
    ('nashmau',               'nashmau_whitegate_boat',   'aht_urhgan_whitegate',  'whitegate_nashmau_boat',  None),
    ('carpenters_landing',    'barge_south_central',      'carpenters_landing',    (-137.275, -1.964, 60.265),  'barge'),
    ('carpenters_landing',    'barge_south_north',        'carpenters_landing',    (-303.166, -1.971, 504.964), 'barge'),
    ('carpenters_landing',    'barge_north_central',      'carpenters_landing',    (-137.275, -1.964, 60.265),  'barge'),
    ('carpenters_landing',    'barge_central_south_day',  'carpenters_landing',    (230.621, -1.987, -530.240), 'barge'),
    ('carpenters_landing',    'barge_central_south_night', 'carpenters_landing',   (230.621, -1.987, -530.240), 'barge'),
    ('bibiki_bay',            'manaclip_bibiki_purgonorgo', 'bibiki_bay',          (-393.358, -3.0, -387.582),  'manaclipper'),
    ('bibiki_bay',            'manaclip_purgonorgo_bibiki', 'bibiki_bay',          (489.763, -3.003, 708.851),  None),
]

# Plain names: the scripts/zones folder name with these fixes (the folder names drop apostrophes).
NAME_FIX = [
    ("San dOria", "San d'Oria"), ("RuLude", "Ru'Lude"), ("ZiTah", "Zi'Tah"), ("RuAun", "Ru'Aun"),
    ("RoMaeve", "Ro'Maeve"), ("PsoXja", "Pso'Xja"), ("VeLugannon", "Ve'Lugannon"), ("RuAvitau", "Ru'Avitau"),
    ("HuXzoi", "Hu'Xzoi"), ("AlTaieu", "Al'Taieu"), ("FeiYin", "Fei'Yin"), ("QuBia", "Qu'Bia"),
    ("LaLoff", "La'Loff"), ("RuHmet", "Ru'Hmet"), ("Ifrits", "Ifrit's"), ("Dragons Aery", "Dragon's Aery"),
    ("Behemoths", "Behemoth's"), ("Carpenters", "Carpenters'"), ("Delkfutts", "Delkfutt's"),
    ("Crawlers", "Crawlers'"), ("Sealions", "Sea Lion's"), ("dOraguille", "d'Oraguille"), ("Heavens", "Heaven's"),
    ("the Sanctuary", "The Sanctuary"), ("Ordelles", "Ordelle's"), ("Kings", "King's"), ("Ranperres", "Ranperre's"),
]

# fmt: on


# ------------------------------------------------------------------------------------------------------ data loading
def load_yaml(path):
    with open(path, encoding="utf-8") as f:
        return yaml.load(f, Loader=LOADER) or {}


def merge_patch(target, patch):
    """RFC 7386 JSON merge-patch, as src/map/data/yaml/merge.cpp applies module data (lists are replaced whole)."""
    if not isinstance(patch, dict):
        return copy.deepcopy(patch)
    if not isinstance(target, dict):
        target = {}
    for k, v in patch.items():
        if v is None:
            target.pop(k, None)
        else:
            target[k] = merge_patch(target.get(k), v)
    return target


def module_roots():
    """The module data folders, in modules/init.txt order (merge.cpp getDataModulePaths)."""
    roots = []
    with open(os.path.join(ROOT, "modules", "init.txt"), encoding="utf-8") as f:
        for line in f:
            t = line.strip()
            if not t or t.startswith("#"):
                continue
            parts = t.replace("\\", "/").split("/")
            if "data" in parts:
                r = os.path.join(ROOT, "modules", *parts)
            else:
                r = os.path.join(ROOT, "modules", parts[0], "data")
            if r not in roots:
                roots.append(r)
    return roots


ROOTS = module_roots()


def merged(rel):
    path = os.path.join(ROOT, "data", rel)
    doc = load_yaml(path) if os.path.exists(path) else {}
    for r in ROOTS:
        p = os.path.join(r, rel)
        if os.path.exists(p):
            doc = merge_patch(doc, load_yaml(p))
    return doc


def zone_ids():
    doc = load_yaml(os.path.join(ROOT, "data", "enums", "zone.yaml"))
    return {str(k): int(v) for k, v in (doc.get("values") or {}).items()}


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as f:
        return f.read()


def zone_of(enum_name, ids):
    """xi.zone.SOUTHERN_SAN_DORIA -> 230."""
    z = ids.get(enum_name.lower())
    if z is None:
        raise SystemExit("unknown zone %s" % enum_name)
    return z


# ------------------------------------------------------------------------------------------------------------ parts
def content_of(folder):
    """The content tag of an area ('wotg', 'cop', ...), or None. Areas carry no tag: the server gates each NPC by its
    own (npcs.yaml `content`, luautils.cpp IsContentEnabled: main.RESTRICT_CONTENT and ENABLE_<TAG>). An area is an
    expansion's when at least a quarter of its NPCs carry that tag (base areas have a few later NPCs each)."""
    npcs = merged(os.path.join("zones", folder, "npcs.yaml")).get("npcs") or {}
    rows = npcs.values() if isinstance(npcs, dict) else npcs
    tags = {}
    for row in rows:
        tag = row.get("content") if isinstance(row, dict) else None
        if tag:
            tags[tag.lower()] = tags.get(tag.lower(), 0) + 1
    if not tags:
        return None
    tag = max(sorted(tags), key=tags.get)
    return tag if tags[tag] * 4 >= len(rows) else None


def zones(ids):
    folders = {}
    sdir = os.path.join(ROOT, "scripts", "zones")
    for name in os.listdir(sdir):
        # Promyvion-Holla, Southern_San_dOria_[S]: promyvion_holla, southern_san_doria_s
        folders[re.sub(r"[^a-z0-9]+", "_", name.lower()).strip("_")] = name
    out = {}
    for folder in sorted(os.listdir(os.path.join(ROOT, "data", "zones"))):
        if folder not in ids or not os.path.exists(
            os.path.join(ROOT, "data", "zones", folder, "zone.yaml")
        ):
            continue
        doc = merged(os.path.join("zones", folder, "zone.yaml"))
        types = doc.get("type") or []
        misc = doc.get("misc") or []
        name = folders.get(folder, folder).replace("_", " ")
        for a, b in NAME_FIX:
            name = name.replace(a, b)
        name = re.sub(r"\[S\]", "(S)", name)
        out[ids[folder]] = {
            "key": folder,
            "name": name,
            "type": types[0] if types else "none",
            "ride": "mount" in misc,
            "content": content_of(folder),
        }
    return out


def homepoints(ids):
    src = read("scripts/globals/homepoint.lua")
    pat = re.compile(
        r"\[\s*(\d+)\]\s*=\s*\{\s*group\s*=\s*(\d+),\s*fee\s*=\s*(\d+),\s*dest\s*=\s*\{\s*([-\d.]+),\s*"
        r"([-\d.]+),\s*([-\d.]+),\s*(\d+),\s*xi\.zone\.(\w+)\s*\}"
    )
    out = {}
    for m in pat.finditer(src):
        out[int(m.group(1))] = {
            "zone": zone_of(m.group(8), ids),
            "x": float(m.group(4)),
            "y": float(m.group(5)),
            "z": float(m.group(6)),
        }
    return out


def guides(ids):
    src = read("scripts/globals/teleports/survival_guide_map.lua")
    pat = re.compile(
        r"\[(\d+)\]\s*=\s*\{\s*zoneId\s*=\s*xi\.zone\.(\w+),\s*group\s*=\s*(\d+),.*?groupIndex\s*=\s*(\d+),"
        r"\s*posX\s*=\s*([-\d.]+),\s*posY\s*=\s*([-\d.]+),\s*posZ\s*=\s*([-\d.]+)",
        re.S,
    )
    out = {}
    for m in pat.finditer(src):
        out[int(m.group(1))] = {
            "zone": zone_of(m.group(2), ids),
            "group": int(m.group(3)),
            "index": int(m.group(4)),
            "x": float(m.group(5)),
            "y": float(m.group(6)),
            "z": float(m.group(7)),
        }
    return out


def npc_positions(zone_folder_scripts, script_names):
    """{ script name: [ (x, y, z), ... ] } for NPCs of one zone, from data/zones/<zone>/npcs.yaml."""
    out = {}
    path = os.path.join(ROOT, "data", "zones", zone_folder_scripts, "npcs.yaml")
    if not os.path.exists(path):
        return out
    cur_script = None
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = re.match(r"^\s+script:\s*(\S+)", line)
            if m:
                cur_script = m.group(1)
                continue
            m = re.match(r"^\s+at:\s*\[\s*([-\d.]+),\s*([-\d.]+),\s*([-\d.]+)", line)
            if m and cur_script in script_names:
                out.setdefault(cur_script, []).append(
                    (float(m.group(1)), float(m.group(2)), float(m.group(3)))
                )
                cur_script = None
            elif re.match(r"^  \d+:", line):
                cur_script = None
    return out


def npcs_calling(func, ids):
    """[(zone id, script name, (x, y, z))] for every NPC script under scripts/zones that calls `func`."""
    out = []
    for path in glob.glob(os.path.join(ROOT, "scripts", "zones", "*", "npcs", "*.lua")):
        with open(path, encoding="utf-8", errors="replace") as f:
            if func not in f.read():
                continue
        folder = os.path.basename(os.path.dirname(os.path.dirname(path)))
        script = os.path.splitext(os.path.basename(path))[0]
        z = ids.get(folder.lower())
        if z is None:
            continue
        pos = npc_positions(folder.lower(), {script}).get(script) or []
        for p in pos:
            out.append((z, script, p))
    return sorted(out)


def outposts(ids):
    regions = {
        str(k): int(v)
        for k, v in (
            load_yaml(os.path.join(ROOT, "data", "enums", "region.yaml")).get("values")
            or {}
        ).items()
    }
    conquest = read("scripts/globals/conquest.lua")
    lvl = {}
    for m in re.finditer(
        r"\[xi\.region\.(\w+)\]\s*=\s*\{\s*zone\s*=\s*xi\.zone\.(\w+),.*?lvl\s*=\s*(\d+)",
        conquest,
    ):
        lvl[regions[m.group(1).lower()]] = (zone_of(m.group(2), ids), int(m.group(3)))
    tele = read("scripts/globals/teleports.lua")
    block = tele[tele.index("local outpostDestinations") :]
    block = block[: block.index("\n}")]
    out = {}
    for m in re.finditer(
        r"\[xi\.region\.(\w+)\]\s*=\s*\{\s*([-\d.]+),\s*([-\d.]+),\s*([-\d.]+),\s*(\d+),\s*(\d+)\s*\}",
        block,
    ):
        r = regions[m.group(1).lower()]
        zone = int(m.group(6))
        level = lvl.get(r, (zone, 0))[1]
        out[r] = {
            "zone": zone,
            "x": float(m.group(2)),
            "y": float(m.group(3)),
            "z": float(m.group(4)),
            "lvl": level,
            "key": m.group(1).lower(),
        }
    return out


def spell_teleports():
    """The six Teleport spells: where each puts you (scripts/globals/teleports.lua) and the gate crystal it asks of you
    (scripts/globals/spells/enhancing_teleport.lua checks it)."""
    crystals = {"YHOAT": "YHOATOR", "ALTEP": "ALTEPA"}
    tele = read("scripts/globals/teleports.lua")
    keys = read("scripts/enum/key_item.codegen.lua")
    out = {}
    for name in ("HOLLA", "DEM", "MEA", "YHOAT", "ALTEP", "VAHZL"):
        m = re.search(
            r"\[ids\.%s\]\s*=\s*\{\s*([-\d.]+),\s*([-\d.]+),\s*([-\d.]+),\s*\d+,\s*(\d+)\s*\}"
            % name,
            tele,
        )
        crystal = "%s_GATE_CRYSTAL" % crystals.get(name, name)
        if not re.search(r"\b%s\b" % crystal, keys):
            raise SystemExit("no key item %s" % crystal)
        out[name] = {
            "zone": int(m.group(4)),
            "x": float(m.group(1)),
            "y": float(m.group(2)),
            "z": float(m.group(3)),
            "needs": crystal,
        }
    return out


def teleporters(ids):
    nations = {"SANDORIA": 0, "BASTOK": 1, "WINDURST": 2}
    out = []
    for z, script, p in npcs_calling("xi.conquest.teleporterOnTrigger", ids):
        folder = [
            f
            for f in os.listdir(os.path.join(ROOT, "scripts", "zones"))
            if ids.get(f.lower()) == z
        ][0]
        src = read(os.path.join("scripts", "zones", folder, "npcs", script + ".lua"))
        m = re.search(r"teleporterNation\s*=\s*xi\.nation\.(\w+)", src)
        out.append(
            {
                "nation": nations[m.group(1)],
                "zone": z,
                "x": p[0],
                "y": p[1],
                "z": p[2],
                "npc": script,
            }
        )
    jeuno = None
    src = read("modules/custom/late/op_warp_jeuno.lua")
    mz = re.search(r"local ZONE\s*=\s*(\d+)", src)
    ma = re.search(
        r"local AT\s*=\s*\{\s*x\s*=\s*([-\d.]+),\s*y\s*=\s*([-\d.]+),\s*z\s*=\s*([-\d.]+)",
        src,
    )
    if mz and ma:
        jeuno = {
            "zone": int(mz.group(1)),
            "x": float(ma.group(1)),
            "y": float(ma.group(2)),
            "z": float(ma.group(3)),
        }
    return out, jeuno


def renters(ids):
    src = read("scripts/globals/rental_chocobo.lua")
    info = {}
    pat = re.compile(
        r"\[xi\.zone\.(\w+)\]\s*=\s*\{\s*levelReq\s*=\s*(\d+),.*?past\s*=\s*(\w+)\s*,\s*pos\s*=\s*"
        r"(nil|\{\s*([-\d.]+),\s*([-\d.]+),\s*([-\d.]+),\s*\d+,\s*xi\.zone\.(\w+)\s*\})"
    )
    for m in pat.finditer(src):
        if (
            m.group(3) == "true"
        ):  # the [S] areas (Wings of the Goddess, allied notes): out of this era's routes
            continue
        z = zone_of(m.group(1), ids)
        out = None
        if m.group(4) != "nil":
            out = {
                "zone": zone_of(m.group(8), ids),
                "x": float(m.group(5)),
                "y": float(m.group(6)),
                "z": float(m.group(7)),
            }
        info[z] = {"level": int(m.group(2)), "out": out, "spots": []}
    for z, _script, p in npcs_calling("xi.rentalChocobo.renterOnTrigger", ids):
        if z in info:
            info[z]["spots"].append(p)
    return info


def ships(ids):
    runs = {}
    for folder in {s[0] for s in SHIPS}:
        doc = merged(os.path.join("zones", folder, "zone.yaml"))
        for name, run in ((doc.get("transport") or {}).get("runs") or {}).items():
            runs[(folder, name)] = run
    out, problems = [], []
    for frm, frun, to, trun, pass_ in SHIPS:
        r = runs.get((frm, frun))
        ferry = isinstance(
            trun, tuple
        )  # a ferry inside one area: trun is the landing spot
        t = None if ferry else runs.get((to, trun))
        if not r or not (ferry or t):
            problems.append(
                "ship %s/%s -> %s/%s: run not found" % (frm, frun, to, trun)
            )
            continue
        every, offset, disembark = (
            int(r["every"]),
            int(r["offset"]),
            int(r["disembark"]),
        )
        # boarding ends at the end of the docked phase (ship_handler.cpp registerVoyage, phases counted from 0)
        cursor, boarding_ends = 0, None
        for ph in r["phases"]:
            cursor += int(ph.get("seconds") or 0)
            if ph.get("state") == "docked":
                boarding_ends = cursor
                break
        voyage = (disembark + every - boarding_ends) % every  # voyage.h duration()
        depart = (offset + boarding_ends) % every  # cycle second the ship leaves
        land = (depart + voyage) % every
        # check: it lands while the ship at the other end is arriving or docked (its run's first two phases)
        t_first = (
            0
            if ferry
            else int(t["phases"][0].get("seconds") or 0)
            + int(t["phases"][1].get("seconds") or 0)
        )
        if not ferry and (
            int(t["every"]) != every or (land - int(t["offset"])) % every > t_first
        ):
            problems.append(
                "ship %s -> %s: lands at %d of %d, outside %s run %s (offset %s)"
                % (frm, to, land, every, to, trun, t["offset"])
            )
        d = r["dock"]
        a = trun if ferry else t["dock"]
        kind = "boat"
        for word, name in (
            ("airship", "airship"),
            ("barge", "barge"),
            ("manaclip", "Manaclipper"),
        ):
            if word in frun:
                kind = name
        out.append(
            {
                "from": ids[frm],
                "to": ids[to],
                "every": every,
                "depart": depart,
                "voyage": voyage,
                "pass": pass_,
                "x": d[0],
                "y": d[1],
                "z": d[2],
                "ax": a[0],
                "ay": a[1],
                "az": a[2],
                "run": frun,
                "kind": kind,
            }
        )
    return out, problems


def gates_lines():
    """{ area: [to, ...] } from gates_data.lua (only to check the hand lists against)."""
    txt = read("modules/custom/lua/gates_data.lua")
    out, cur = {}, None
    for line in txt.splitlines():
        m = re.match(r"\s+\[(\d+)\] = \{ -- (\S+)", line)
        if m:
            cur = int(m.group(1))
            out[cur] = []
            continue
        m = re.search(r"to = (\d+)", line)
        if m and cur is not None:
            out[cur].append(int(m.group(1)))
    return out


# ------------------------------------------------------------------------------------------------------------ output
def lua_num(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        s = "%.3f" % v
        return s.rstrip("0").rstrip(".") if "." in s else s
    return v


def lua_str(s):
    return "'" + str(s).replace("\\", "\\\\").replace("'", "\\'") + "'"


def fields(d, keys):
    parts = []
    for k in keys:
        if k not in d or d[k] is None:
            continue
        v = d[k]
        if isinstance(v, str):
            parts.append("%s = %s" % (k, lua_str(v)))
        else:
            parts.append("%s = %s" % (k, lua_num(v)))
    return ", ".join(parts)


def write(data, path):
    L = [
        "-- GENERATED by modules/custom/tools/gen_travel_data.py. Do not edit by hand: change the script",
        "-- (its hand list SHIPS) or the server data, then run it (see its header for which Python):",
        "--     <python with PyYAML> modules/custom/tools/gen_travel_data.py",
        "-- Read by travel_route.lua (realistic travel), beside gates_data.lua (the zone lines). Layout:",
        "--   zones[id]      = { key, name, type, ride }        type: city / outdoors / dungeon / dynamis / instanced / none;",
        "--                                                      ride: chocobos and mounts allowed (zone misc `mount`)",
        "--   homepoints[i]  = { zone, x, y, z }                 i: the Home Point index (homepoint.lua, the teleport bit)",
        "--   guides[i]      = { zone, group, index, x, y, z }   i: the Survival Guide menu index (survival_guide_map.lua)",
        "--   outposts[r]    = { zone, x, y, z, lvl, key }       r: the conquest region; x, y, z: where the warp puts you",
        "--   teleports[s]   = { zone, x, y, z, needs }          s: a Teleport spell; needs: the gate crystal (key item)",
        "--   teleporters    = { { nation, zone, x, y, z, npc } } the outpost teleporters in the nation cities",
        "--   jeunoWarper    = { zone, x, y, z }                 the Lower Jeuno Outpost Warper (main.JEUNO_OP_WARP)",
        "--   renters[zone]  = { level, out = { zone, x, y, z } or nil, spots = { { x, y, z } } }",
        "--                    out: a town renter sends you, mounted, to that field spot; nil: you ride off where you are",
        "--   ships          = { { from, to, kind, pass, every, depart, voyage, x, y, z, ax, ay, az, run } }",
        "--                    leaves `from` at cycle second `depart` (Earth seconds since 1009810800, mod every), lands",
        "--                    `voyage` seconds later; x, y, z: the dock you board at; ax, ay, az: where you land",
        "local d = {}",
        "",
        "d.zones =",
        "{",
    ]
    for z, v in sorted(data["zones"].items()):
        L.append("    [%d] = { %s }," % (z, fields(v, ["key", "name", "type", "ride"] + (["content"] if v["content"] else []))))
    L += ["}", "", "d.homepoints =", "{"]
    for i, v in sorted(data["homepoints"].items()):
        L.append("    [%d] = { %s }," % (i, fields(v, ["zone", "x", "y", "z"])))
    L += ["}", "", "d.guides =", "{"]
    for i, v in sorted(data["guides"].items()):
        L.append(
            "    [%d] = { %s },"
            % (i, fields(v, ["zone", "group", "index", "x", "y", "z"]))
        )
    L += ["}", "", "d.outposts =", "{"]
    for r, v in sorted(data["outposts"].items()):
        L.append(
            "    [%d] = { %s }," % (r, fields(v, ["zone", "x", "y", "z", "lvl", "key"]))
        )
    L += ["}", "", "d.teleports =", "{"]
    for k, v in sorted(data["teleports"].items()):
        L.append("    %s = { %s }," % (k, fields(v, ["zone", "x", "y", "z", "needs"])))
    L += ["}", "", "d.teleporters =", "{"]
    for v in data["teleporters"]:
        L.append("    { %s }," % fields(v, ["nation", "zone", "x", "y", "z", "npc"]))
    L.append("}")
    if data["jeuno"]:
        L += [
            "",
            "d.jeunoWarper = { %s }" % fields(data["jeuno"], ["zone", "x", "y", "z"]),
        ]
    L += ["", "d.renters =", "{"]
    for z, v in sorted(data["renters"].items()):
        out = (
            ("{ %s }" % fields(v["out"], ["zone", "x", "y", "z"]))
            if v["out"]
            else "nil"
        )
        spots = ", ".join(
            "{ x = %s, y = %s, z = %s }" % (lua_num(p[0]), lua_num(p[1]), lua_num(p[2]))
            for p in v["spots"]
        )
        L.append(
            "    [%d] = { level = %d, out = %s, spots = { %s } },"
            % (z, v["level"], out, spots)
        )
    L += ["}", "", "d.ships =", "{"]
    for v in data["ships"]:
        L.append(
            "    { %s },"
            % fields(
                v,
                [
                    "from",
                    "to",
                    "kind",
                    "pass",
                    "every",
                    "depart",
                    "voyage",
                    "x",
                    "y",
                    "z",
                    "ax",
                    "ay",
                    "az",
                    "run",
                ],
            )
        )
    L += ["}", "", "return d", ""]
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(L))


def main():
    ids = zone_ids()
    gl = gates_lines()
    data = {
        "zones": zones(ids),
        "homepoints": homepoints(ids),
        "guides": guides(ids),
        "outposts": outposts(ids),
        "teleports": spell_teleports(),
    }
    data["teleporters"], data["jeuno"] = teleporters(ids)
    data["renters"] = renters(ids)
    data["ships"], problems = ships(ids)
    # checks
    for z in data["renters"]:
        if not data["renters"][z]["spots"]:
            problems.append("renter area %d: no renter NPC position found" % z)
    for i, h in data["homepoints"].items():
        if h["zone"] not in data["zones"]:
            problems.append("home point %d: area %d has no zone.yaml" % (i, h["zone"]))
    for s in data["ships"]:
        if s["from"] not in gl or s["to"] not in gl:
            problems.append("ship %s: a port has no zone line" % s["run"])
    if len(data["teleporters"]) != 3:
        problems.append(
            "expected 3 nation teleporters, found %d" % len(data["teleporters"])
        )
    write(data, OUT)
    print("wrote %s" % os.path.relpath(OUT, ROOT))
    print(
        "  zones %d (riding %d), home points %d, survival guides %d, outposts %d, teleporters %d%s"
        % (
            len(data["zones"]),
            sum(1 for v in data["zones"].values() if v["ride"]),
            len(data["homepoints"]),
            len(data["guides"]),
            len(data["outposts"]),
            len(data["teleporters"]),
            ", Jeuno warper" if data["jeuno"] else "",
        )
    )
    print("  renter areas %d, ships %d" % (len(data["renters"]), len(data["ships"])))
    for p in problems:
        print("  CHECK: " + p)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
