"""New Year (modules/custom/lua/new_year.lua): the walking routes of the lucky creature families, one per field zone.
GENERATED output: modules/custom/lua/new_year_routes.lua. Run from the server folder:
    python modules/custom/tools/gen_new_year_routes.py

Retail gave no routes (the families wandered), so these are ours: each route is up to 10 points taken from the zone's
own placed monsters and NPCs (data/zones/<zone>/mobs.yaml and npcs.yaml) and the bot parties' camp spots
(bots_camps_data.lua), which are on the ground. Water and cave
dwellers are left out, and so are spots far above or below most of the zone's spawns (caves, cliff tops). From the
spawn nearest the middle, the next point is the nearest one at least MIN_HOP yalms on, so the family walks a chain of
short hops and then back to the start. new_year.lua snaps each point to the walking map in game, and !newyear route
shows them so they can be checked.
"""
import math
import os
import re
import statistics

HERE = os.path.dirname(os.path.abspath(__file__))
SERVER = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
OUT = os.path.join(SERVER, "modules", "custom", "lua", "new_year_routes.lua")

# zone folder in data/zones -> the script name new_year.lua hooks (xi.zones.<name>.Zone.onInitialize)
ZONES = [
    ("west_ronfaure", "West_Ronfaure"), ("east_ronfaure", "East_Ronfaure"),
    ("north_gustaberg", "North_Gustaberg"), ("south_gustaberg", "South_Gustaberg"),
    ("west_sarutabaruta", "West_Sarutabaruta"), ("east_sarutabaruta", "East_Sarutabaruta"),
    ("la_theine_plateau", "La_Theine_Plateau"), ("konschtat_highlands", "Konschtat_Highlands"),
    ("tahrongi_canyon", "Tahrongi_Canyon"), ("valkurm_dunes", "Valkurm_Dunes"),
    ("buburimu_peninsula", "Buburimu_Peninsula"), ("jugner_forest", "Jugner_Forest"),
    ("pashhow_marshlands", "Pashhow_Marshlands"), ("meriphataud_mountains", "Meriphataud_Mountains"),
    ("batallia_downs", "Batallia_Downs"), ("rolanberry_fields", "Rolanberry_Fields"),
    ("sauromugue_champaign", "Sauromugue_Champaign"), ("qufim_island", "Qufim_Island"),
    ("beaucedine_glacier", "Beaucedine_Glacier"), ("xarcabard", "Xarcabard"),
    ("the_sanctuary_of_zitah", "The_Sanctuary_of_ZiTah"), ("eastern_altepa_desert", "Eastern_Altepa_Desert"),
    ("western_altepa_desert", "Western_Altepa_Desert"), ("yhoator_jungle", "Yhoator_Jungle"),
    ("yuhtunga_jungle", "Yuhtunga_Jungle"),
]

SKIP = re.compile(r"fish|crab|pugil|leech|bat|bats|elemental|ghost|skeleton|doll|weapon|crawler|mimic|"
                  r"worm|sea_|ooze|jelly|uragnite|cockatrice_of|_nm|^[A-Z][a-z]+_[A-Z][a-z]+_[A-Z]", re.I)
MAX_POINTS = 10
MIN_HOP = 70.0
NPC_SKIP = re.compile(r"door|gate|zone|_line|bridge|lift|elevator|cave|tunnel|grotto|_qm|^qm|\?\?\?|tower|"
                      r"telepoint|crag|dial|rock|stone|geyser|cermet|spring", re.I)


def zone_id(folder):
    with open(os.path.join(SERVER, "data", "zones", folder, "mobs.yaml"), encoding="utf-8") as f:
        for line in f:
            m = re.match(r"^  (\d{8}):", line)
            if m:
                return (int(m.group(1)) >> 12) & 0x1FF
    raise SystemExit("no mob ids in " + folder)


AT = re.compile(r"^\s+at:\s+\[(-?[\d.]+),\s*(-?[\d.]+),\s*(-?[\d.]+)")
NAME = re.compile(r"^\s+(template|script|display_name):\s+(.+)$")


def yaml_points(path):
    """(x, y, z) of each entity with a real position in a zone's mobs.yaml or npcs.yaml, minus SKIP names."""
    out, name = [], ""
    if not os.path.exists(path):
        return out
    with open(path, encoding="utf-8") as f:
        for line in f:
            if re.match(r"^  \d{8}:", line):
                name = ""
                continue
            m = NAME.match(line)
            if m and not name:
                name = m.group(2).strip()
                continue
            m = AT.match(line)
            if not m:
                continue
            x, y, z = float(m.group(1)), float(m.group(2)), float(m.group(3))
            if (x, y, z) in ((0.0, 0.0, 0.0), (1.0, 1.0, 1.0)) or SKIP.search(name) or NPC_SKIP.search(name):
                continue
            out.append((x, y, z))
    return out


def camp_points(zid):
    """The bot parties' camp spots (bots_camps_data.lua): checked field spots."""
    out = []
    path = os.path.join(SERVER, "modules", "custom", "lua", "bots_camps_data.lua")
    zone = None
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = re.search(r"zone = (\d+),", line)
            if m:
                zone = int(m.group(1))
            m = re.search(r"\{ x = (-?[\d.]+), y = (-?[\d.]+), z = (-?[\d.]+),", line)
            if m and zone == zid:
                out.append((float(m.group(1)), float(m.group(2)), float(m.group(3))))
    return out


def spawn_points():
    pts = {}
    for folder, _ in ZONES:
        zid = zone_id(folder)
        base = os.path.join(SERVER, "data", "zones", folder)
        pts[zid] = yaml_points(os.path.join(base, "mobs.yaml")) + yaml_points(os.path.join(base, "npcs.yaml")) + camp_points(zid)
    return pts


def route(points):
    ys = sorted(p[1] for p in points)
    lo, hi = ys[int(len(ys) * 0.15)], ys[int(len(ys) * 0.85)]
    ground = [p for p in points if lo - 5 <= p[1] <= hi + 5]
    mx = statistics.median(p[0] for p in ground)
    mz = statistics.median(p[2] for p in ground)
    cur = min(ground, key=lambda p: (p[0] - mx) ** 2 + (p[2] - mz) ** 2)
    out = [cur]
    while len(out) < MAX_POINTS:
        far = [p for p in ground if all(math.dist((p[0], p[2]), (q[0], q[2])) >= MIN_HOP for q in out)]
        if not far:
            break
        cur = min(far, key=lambda p: math.dist((p[0], p[2]), (cur[0], cur[2])))
        out.append(cur)
    return out


def main():
    pts = spawn_points()
    lines = [
        "-----------------------------------",
        "-- New Year: the lucky creature families' walking routes, one per field zone. GENERATED: do not edit by hand.",
        "--   python modules/custom/tools/gen_new_year_routes.py",
        "-- Points are the zone's own placed monsters and NPCs and the bot camps (ground, not caves or water); new_year.lua snaps them to the",
        "-- walking map. NOT FROM RETAIL CAPTURES: retail recorded no routes. Check them in game with !newyear route.",
        "-----------------------------------",
        "return {",
    ]
    for folder, script in ZONES:
        zid = zone_id(folder)
        r = route(pts.get(zid, []))
        lines.append("    [%d] = { script = '%s', points = {" % (zid, script))
        for x, y, z in r:
            lines.append("        { %.3f, %.3f, %.3f }," % (x, y, z))
        lines.append("    } },")
    lines.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("wrote %s (%d zones)" % (OUT, len(ZONES)))


if __name__ == "__main__":
    main()
