"""Optional jobs (2026-12-25): writes modules/custom/data/optional_jobs/{abilities,traits,spells}.yaml.

Scholar and Dancer (content tag sch_dnc, main.ENABLE_SCH_DNC) and Geomancer and Rune Fencer (content tag geo_run,
main.ENABLE_GEO_RUN) as jobs of their own, without Wings of the Goddess or Seekers of Adoulin. The patch moves the
jobs' own abilities, trait ranks and spells of level 75 or lower from the expansion's tag to the job pair's tag.
Things tagged abyssea (Dual Wield for Dancer, Embrava, Kaustra, Tactical Parry) keep their tag and stay off.

It also holds the level-75 balance changes that are data (see BALANCE below). Run from the server folder:
    python modules/custom/tools/gen_optional_jobs_data.py
"""
import os
import re

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))
OUT = os.path.join(ROOT, "modules", "custom", "data", "optional_jobs")
MAX_LEVEL = 75

# job -> (the expansion tag it carries in the core data, the tag it gets)
JOBS = {"dnc": ("wotg", "sch_dnc"), "sch": ("wotg", "sch_dnc"), "geo": ("soa", "geo_run"), "run": ("soa", "geo_run")}

# Level-75 balance, data part (the balance report of 2026-12-25)
ABILITY_LEVELS = {("dnc", "curing_waltz_iii"): 50}   # level 50 until the December 2010 update lowered it to 45
# Geomancer's two signature debuffs come down from above the cap: spell -> level
SPELL_LEVELS = {"indi_frailty": 70, "geo_frailty": 74, "indi_malaise": 72, "geo_malaise": 75}
# (2026-12-26, the owner: "the spells we moved in level: look over their MP cost") A Geomancy spell's MP follows its
# level: about 1.8 MP a level for an Indi spell (Indi-Vex 70: 136, Indi-Frailty 76: 147, Indi-Malaise 88: 174) and twice
# that for its Geo spell (Geo-Vex 74: 273, Geo-Frailty 80: 294, Geo-Malaise 92: 348). Moved down six to seventeen levels,
# the four spells kept the price of their old level. What they cost at the new one, by the same line:
SPELL_MP = {"indi_frailty": 136, "geo_frailty": 273, "indi_malaise": 140, "geo_malaise": 276}
# Rune Fencer: no changes to its skill ranks or traits. On 2026-12-25 its evasion, great sword and (for one round) parry
# ranks were lowered and its Accuracy Bonus left out, after fights that showed it stronger than a Paladin and several damage
# dealers. A reference at level 99 with the core's own values (2026-12-26) showed that this IS the job's place in the
# original: it takes less physical damage than a Paladin with a plain shield, and with its runes it deals what a Warrior
# does. The owner chose the original relation, so everything was put back.
# (2026-12-26, the owner: "fix the merits") Mending Halation and Radial Arcana are merit abilities (group 2), but the
# core's data only names their merit and leaves out the "merit" kind the other jobs' merit abilities carry (Rayke,
# Battuta, Saber Dance ...): a Geomancer of level 75 had both without a merit point spent.
MERIT_ABILITIES = {("geo", "mending_halation"), ("geo", "radial_arcana")}
SKILL_RANKS = {}
TRAITS_LEFT_OUT = set()


def lines(name):
    with open(os.path.join(ROOT, "data", name), encoding="utf-8") as f:
        return f.read().splitlines()


def abilities():
    out, job, name, cur = {}, None, None, None
    for l in lines("abilities.yaml"):
        m = re.match(r"  ([a-z_]+):\s*$", l)
        if m:
            job = m[1]
            continue
        m = re.match(r"    ([a-z_0-9]+):\s*$", l)
        if m and job in JOBS:
            name, cur = m[1], {}
            out.setdefault(job, []).append((name, cur))
            continue
        m = re.match(r"      ([a-z_]+):\s*([^#]*?)\s*(#.*)?$", l)
        if m and cur is not None and job in JOBS:
            cur[m[1]] = m[2]
    rows = {}
    for job, items in out.items():
        old, new = JOBS[job]
        for name, c in items:
            if c.get("content") != old:
                continue
            if "level" in c and int(c["level"]) > MAX_LEVEL:
                continue
            patch = {"content": new}
            if (job, name) in ABILITY_LEVELS:
                patch["level"] = ABILITY_LEVELS[(job, name)]
            if (job, name) in MERIT_ABILITIES:
                patch["add_type"] = "[merit]"
            rows.setdefault(job, []).append((name, patch))
    return rows


def traits():
    rows, trait, in_jobs, job = {}, None, False, None
    for l in lines("traits.yaml"):
        m = re.match(r"  ([a-z_0-9]+):\s*$", l)
        if m:
            trait, in_jobs, job = m[1], False, None
            continue
        if re.match(r"    jobs:\s*$", l):
            in_jobs = True
            continue
        if re.match(r"    [a-z_]+:", l):
            in_jobs = False
            continue
        m = re.match(r"      ([a-z]{3}):\s*$", l)
        if m and in_jobs:
            job = m[1]
            continue
        m = re.match(r"        (\d+):\s*\{level:\s*(\d+),\s*content:\s*([a-z_]+)\}", l)
        if m and in_jobs and job in JOBS and m[3] == JOBS[job][0] and int(m[2]) <= MAX_LEVEL and (trait, job) not in TRAITS_LEFT_OUT:
            rows.setdefault(trait, {}).setdefault(job, []).append(int(m[1]))
    return rows


def spells():
    rows, name, cur, order = [], None, None, []
    for l in lines("spells.yaml"):
        m = re.match(r"  ([a-z_0-9]+):\s*$", l)
        if m:
            name, cur = m[1], {}
            order.append((name, cur))
            continue
        m = re.match(r"    ([a-z_]+):\s*([^#]*?)\s*(#.*)?$", l)
        if m and cur is not None:
            cur[m[1]] = m[2]
    for name, c in order:
        jobs = dict((j, int(v)) for j, v in re.findall(r"([a-z]{3}):\s*(\d+)", c.get("jobs", "")))
        for job, (old, new) in JOBS.items():
            if job not in jobs or c.get("content") != old:
                continue
            level = SPELL_LEVELS.get(name, jobs[job]) if job == "geo" else jobs[job]
            if level > MAX_LEVEL:
                continue
            others = sorted(j for j in jobs if j not in JOBS)
            if others:
                # a spell other jobs share keeps its expansion tag: retagging it would open it for them too
                print("SKIPPED %s (%s %d): also %s under %s" % (name, job, jobs[job], ", ".join(others), old))
                continue
            patch = "content: %s" % new
            if job == "geo" and name in SPELL_LEVELS:
                patch += ", jobs: {geo: %d}" % SPELL_LEVELS[name]
                patch += ", mp_cost: %d" % SPELL_MP[name]
            rows.append((name, patch))
            break
    return rows


def spell_list_changes():
    """(2026-12-26) The game keeps its own copy of every spell's level and MP and lists a spell by it. For the spells
    moved in level: what the game's file says now and what it has to say (the kit writes it: optional_jobs_gear.py)."""
    import json
    out, name, entry = [], None, {}
    for l in lines("spells.yaml"):
        m = re.match(r"  ([a-z_0-9]+):\s*$", l)
        if m:
            name, entry = m[1], {}
            continue
        if name in SPELL_LEVELS:
            for field, pattern in (("id", r"\bid:\s*(\d+)"), ("mp", r"\bmp_cost:\s*(\d+)"), ("level", r"\bjobs:\s*\{geo:\s*(\d+)\}")):
                m = re.search(pattern, l)
                if m and field not in entry:
                    entry[field] = int(m[1])
            if len(entry) == 3 and not entry.get("done"):
                entry["done"] = True
                out.append({"name": name, "id": entry["id"], "job": 21, "level": [entry["level"], SPELL_LEVELS[name]],
                            "mp": [entry["mp"], SPELL_MP[name]]})
    assert len(out) == len(SPELL_LEVELS), "a moved spell was not found in data/spells.yaml"
    path = os.path.join(ROOT, "modules", "custom", "tools", "optional_jobs_spells_client.json")
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(json.dumps({"spells": sorted(out, key=lambda row: row["id"])}, indent=1) + "\n")


def write(name, body):
    os.makedirs(OUT, exist_ok=True)
    head = ("# Generated by modules/custom/tools/gen_optional_jobs_data.py: edit that file, not this one.\n"
            "# Optional jobs: Scholar and Dancer open with main.ENABLE_SCH_DNC (content tag sch_dnc), Geomancer and\n"
            "# Rune Fencer with main.ENABLE_GEO_RUN (content tag geo_run), without their expansions.\n\n")
    with open(os.path.join(OUT, name), "w", encoding="utf-8", newline="\n") as f:
        f.write(head + body)


def main():
    ab = abilities()
    body = "abilities:\n"
    for job in JOBS:
        body += "  %s:\n" % job
        for name, patch in ab.get(job, []):
            body += "    %s: {%s}\n" % (name, ", ".join("%s: %s" % kv for kv in patch.items()))
    write("abilities.yaml", body)

    tr = traits()
    body = "traits:\n"
    for trait, jobs in tr.items():
        body += "  %s:\n    jobs:\n" % trait
        for job, ranks in jobs.items():
            body += "      %s: {%s}\n" % (job, ", ".join("%d: {content: %s}" % (r, JOBS[job][1]) for r in ranks))
    write("traits.yaml", body)

    sp = spells()
    body = "spells:\n" + "".join("  %s: {%s}\n" % row for row in sp)
    write("spells.yaml", body)
    spell_list_changes()

    skills_path = os.path.join(OUT, "skills.yaml")
    if SKILL_RANKS:
        body = "skills:\n  ranks:\n" + "".join("    %s: {%s}\n" % (s, ", ".join("%s: %s" % kv for kv in r.items())) for s, r in SKILL_RANKS.items())
        write("skills.yaml", body)
    elif os.path.exists(skills_path):
        os.remove(skills_path)  # (an empty patch would wipe every rank)

    print("abilities: " + ", ".join("%s %d" % (j, len(ab.get(j, []))) for j in JOBS))
    print("trait ranks: " + ", ".join("%s %d" % (j, sum(len(v[j]) for v in tr.values() if j in v)) for j in JOBS))
    print("spells: %d" % len(sp))


if __name__ == "__main__":
    main()
