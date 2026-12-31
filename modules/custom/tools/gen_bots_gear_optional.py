#!/usr/bin/env python3
"""The bot players' gear tables for the four optional jobs (Dancer 19, Scholar 20, Geomancer 21, Rune Fencer 22).

  python gen_bots_gear_optional.py --server <server folder> --kit <kit folder> [check]

The bots' own tables (modules/custom/lua/bots_gear_data.lua, bots_gear_index.lua) know the era's 18 jobs. They are
NOT rebuilt here: this writes one file beside them, modules/custom/lua/bots_gear_optional.lua, which
bots_gear_more.lua lays over them when the server loads:

  data  = { DNC = { [slot] = { { item, level, score, price, two-handed }, ... } }, SCH = ..., GEO = ..., RUN = ... }
          the shopping lists, made exactly as the kit's crowds/bots/build_bots_gear.py makes them for the other jobs
          (auction house gear only: era, tradeable, with a fair price)
  index = { [item] = { [job id] = score } }
          for every piece bots_gear_index.lua already lists that one of the four jobs can wear: its score for that job
          (what a bot on the job keeps, wears and lots on). No new rows: a piece only these jobs wear (their artifact
          and relic armour) is not in the index, and bots go without it.

"check" also builds the 18 era jobs with the same inputs and says whether they equal bots_gear_data.lua as it is.
"""
import argparse
import importlib.util
import os
import re
import sys

OPTIONAL = ["DNC", "SCH", "GEO", "RUN"]          # job ids 19..22, in order
FIRST_ID = 19

# what each job wants (the kit's build_bots_gear.py has the other jobs' rows)
WEAPONS = {"DNC": [2], "SCH": [12, 11], "GEO": [11, 12], "RUN": [4, 3]}   # dagger; staff, club; club, staff; great sword, sword
ROLE = {"DNC": "melee", "SCH": "sch", "GEO": "geo", "RUN": "tank"}
WEIGHTS = {
    # a Scholar heals and nukes: between the healer's and the nuker's rows
    "sch": dict(INT=2.5, MND=2.5, MP=0.4, MATT=2, MACC=3, HEALING=1, CURE_POTENCY=3, ELEM=1, ENFEEBLE=1, ENHANCE=1, REFRESH=25,
                FASTCAST=3, CONSERVE_MP=2, DEF=0.3, HP=0.05),
    # a Geomancer: a nuker that stands nearer the fight
    "geo": dict(INT=3, MND=1, MP=0.4, MATT=3, MACC=3, ELEM=2, DARK=1, ENFEEBLE=1, REFRESH=25, FASTCAST=2, CONSERVE_MP=2, DEF=0.4,
                HP=0.05),
}
CASTER_ROLES = {"sch", "geo"}
SHIELD_JOBS = {"GEO"}                             # (a Rune Fencer, a Dancer and a Scholar carry none)
INDEX_BASE = 0.11                                 # what the index adds so that every wearable piece has a score


def load_kit_builder(kit):
    path = os.path.join(kit, "crowds", "bots", "build_bots_gear.py")
    spec = importlib.util.spec_from_file_location("build_bots_gear", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def extend(mod):
    """The four jobs in the kit builder's own tables (in this process only)."""
    era = list(mod.JOBS)
    mod.JOBS = era + OPTIONAL
    mod.WEAPONS.update(WEAPONS)
    mod.ROLE.update(ROLE)
    mod.WEIGHTS.update(WEIGHTS)
    mod.CASTER_WEAPON |= CASTER_ROLES
    mod.SHIELD_JOBS |= SHIELD_JOBS
    return era


def lua_lists(mod, data, jobs):
    out = []
    for job in jobs:
        out.append(f"        {job} = {{")
        for slot in sorted(data[job]):
            items = ", ".join(f"{{ {c['id']}, {c['level']}, {c['score']}, {c['price']}, {1 if c['two'] else 0} }}" for c in data[job][slot])
            out.append(f"            [{slot}] = {{ {items} }},")
        out.append("        },")
    return out


def era_file_lines(mod, data, era):
    """bots_gear_data.lua as the kit builder would write it now, for the comparison."""
    out = ["return {"]
    for job in era:
        out.append(f"    {job} = {{")
        for slot in sorted(data[job]):
            items = ", ".join(f"{{ {c['id']}, {c['level']}, {c['score']}, {c['price']}, {1 if c['two'] else 0} }}" for c in data[job][slot])
            out.append(f"        [{slot}] = {{ {items} }},")
        out.append("    },")
    out.append("}")
    return out


def index_ids(path):
    ids = []
    pat = re.compile(r"^\s*\[(\d+)\] = \{")
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = pat.match(line)
            if m:
                ids.append(int(m.group(1)))
    return ids


def index_scores(mod, equip, weapons, mods, ids):
    """[item] = { job id: score } for the pieces of the index a job of the four can wear."""
    out = {}
    for item_id in ids:
        item = equip.get(item_id)
        if not item or item["level"] < 1 or item["level"] > 75:
            continue
        wep = weapons.get(item_id)
        row = {}
        for n, job in enumerate(OPTIONAL):
            job_id = FIRST_ID + n
            if not mod.can_wear(item, job_id - 1):
                continue
            slot = item["slot"]
            if wep and slot & 1:
                if wep["skill"] not in WEAPONS[job]:
                    continue                      # (a weapon type the job's rules do not use)
            elif wep:
                continue                          # (ranged weapons and ammunition: not chosen by these tables)
            if item["shield"] > 0 and job not in SHIELD_JOBS:
                continue
            s = mod.score(item, job, weapons, mods)
            if wep and slot & 1 and wep["skill"] != WEAPONS[job][0]:
                s *= 0.8
            if item["shield"] > 0:
                s += mods.get(item_id, {}).get(mod.M["DEF"], 0) * 0.5
            if s < 0:
                continue
            row[job_id] = round(s + INDEX_BASE, 2)
        if row:
            out[item_id] = row
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--server", required=True)
    ap.add_argument("--kit", required=True)
    ap.add_argument("what", nargs="?", default="write")
    args = ap.parse_args()

    mod = load_kit_builder(args.kit)
    era = extend(mod)
    equip, weapons, mods, prices = mod.load(args.server, args.kit)
    data = mod.build(equip, weapons, mods, prices)

    lua_dir = os.path.join(args.server, "modules", "custom", "lua")
    if args.what == "check":
        with open(os.path.join(lua_dir, "bots_gear_data.lua"), encoding="utf-8") as f:
            now = [line.rstrip("\n") for line in f if not line.startswith("--")]
        same = now == era_file_lines(mod, data, era)
        print("the 18 era jobs built from today's inputs %s bots_gear_data.lua" % ("EQUAL" if same else "DIFFER FROM"))

    ids = index_ids(os.path.join(lua_dir, "bots_gear_index.lua"))
    scores = index_scores(mod, equip, weapons, mods, ids)

    out = ["-- Generated by modules/custom/tools/gen_bots_gear_optional.py from the server's item tables and the kit's ah_prices.json.",
           "-- Do not edit. The bots' gear for the optional jobs (Dancer 19, Scholar 20, Geomancer 21, Rune Fencer 22), laid over",
           "-- bots_gear_data.lua and bots_gear_index.lua by bots_gear_more.lua. The era's 18 jobs are not in this file.",
           "return {",
           "    data = {"]
    out += lua_lists(mod, data, OPTIONAL)
    out.append("    },")
    out.append("    index = {")
    for item_id in sorted(scores):
        row = ", ".join(f"[{job}] = {score}" for job, score in sorted(scores[item_id].items()))
        out.append(f"        [{item_id}] = {{ {row} }},")
    out.append("    },")
    out.append("}")

    for n, job in enumerate(OPTIONAL):
        picks = sum(len(v) for v in data[job].values())
        weapons_n = len(data[job].get(0, []))
        indexed = sum(1 for row in scores.values() if FIRST_ID + n in row)
        print(f"{job}: {picks} shopping picks ({weapons_n} weapons), {indexed} of {len(ids)} index pieces scored")

    if args.what == "check":
        return 0
    path = os.path.join(lua_dir, "bots_gear_optional.lua")
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    os.replace(tmp, path)
    print("wrote " + path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
