"""New Year, phase 3 (modules/custom/lua/new_year_cards.lua): the Tenshodo card hunt's Overturned Soil spots.
GENERATED output: modules/custom/lua/new_year_cards_data.lua. Run from the server folder:
    python modules/custom/tools/gen_new_year_cards.py

The 2005 card hunt's NPCs are already in the zone data of its 12 zones (24 Overturned Soil and 3 Goblin Riders each),
but without positions. Retail's spots were not recorded, so these are ours: up to 24 spots per zone, spread out (each
the farthest from the others) and at least MIN_APART yalms apart, from the same ground points as the New Year routes (gen_new_year_routes.py). !newyear soil
shows them in game so they can be checked.
"""
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_new_year_routes as routes  # noqa: E402

SERVER = routes.SERVER
OUT = os.path.join(SERVER, "modules", "custom", "lua", "new_year_cards_data.lua")

ZONES = [
    ("west_ronfaure", "West_Ronfaure"), ("south_gustaberg", "South_Gustaberg"),
    ("east_sarutabaruta", "East_Sarutabaruta"), ("la_theine_plateau", "La_Theine_Plateau"),
    ("konschtat_highlands", "Konschtat_Highlands"), ("tahrongi_canyon", "Tahrongi_Canyon"),
    ("jugner_forest", "Jugner_Forest"), ("pashhow_marshlands", "Pashhow_Marshlands"),
    ("meriphataud_mountains", "Meriphataud_Mountains"), ("batallia_downs", "Batallia_Downs"),
    ("rolanberry_fields", "Rolanberry_Fields"), ("sauromugue_champaign", "Sauromugue_Champaign"),
]
SPOTS = 24
MIN_APART = 40.0


def npc_ids(folder, display):
    ids, cur = [], None
    with open(os.path.join(SERVER, "data", "zones", folder, "npcs.yaml"), encoding="utf-8") as f:
        for line in f:
            m = re.match(r"^  (\d{8}):", line)
            if m:
                cur = int(m.group(1))
                continue
            if re.match(r"^\s+display_name:\s+%s\s*$" % re.escape(display), line):
                ids.append(cur)
    return ids


def spots(points):
    """Spread out over the zone: each next spot is the ground point farthest from the spots so far."""
    ys = sorted(p[1] for p in points)
    lo, hi = ys[int(len(ys) * 0.15)], ys[int(len(ys) * 0.85)]
    ground = [p for p in points if lo - 5 <= p[1] <= hi + 5]
    mx = sum(p[0] for p in ground) / len(ground)
    mz = sum(p[2] for p in ground) / len(ground)
    out = [min(ground, key=lambda p: (p[0] - mx) ** 2 + (p[2] - mz) ** 2)]
    while len(out) < SPOTS:
        best, gap = None, 0.0
        for p in ground:
            d = min(math.dist((p[0], p[2]), (q[0], q[2])) for q in out)
            if d > gap:
                best, gap = p, d
        if best is None or gap < MIN_APART:
            break
        out.append(best)
    return out


def main():
    allpts = routes.spawn_points()
    lines = [
        "-----------------------------------",
        "-- New Year: the Tenshodo card hunt's Overturned Soil and Goblin Riders. GENERATED: do not edit by hand.",
        "--   python modules/custom/tools/gen_new_year_cards.py",
        "-- soils / riders: the npc ids in the zone data (no positions there); spots: ours, from the zone's ground points.",
        "-- NOT FROM RETAIL CAPTURES: retail's soil spots were not recorded. Check them in game with !newyear soil.",
        "-----------------------------------",
        "return {",
    ]
    for folder, script in ZONES:
        zid = routes.zone_id(folder)
        soils = npc_ids(folder, "Overturned Soil")
        riders = npc_ids(folder, "Goblin Rider")
        sp = spots(allpts.get(zid, []))
        lines.append("    [%d] = { script = '%s'," % (zid, script))
        lines.append("        soils = { %s }," % ", ".join(str(i) for i in soils))
        lines.append("        riders = { %s }," % ", ".join(str(i) for i in riders))
        lines.append("        spots = {")
        for x, y, z in sp:
            lines.append("            { %.3f, %.3f, %.3f }," % (x, y, z))
        lines.append("        },")
        lines.append("    },")
        print("%-24s soils %2d riders %d spots %2d" % (folder, len(soils), len(riders), len(sp)))
    lines.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("wrote " + OUT)


if __name__ == "__main__":
    main()
