#!/usr/bin/env python3
"""Generate modules/custom/lua/squad_rewards_data.lua (squad bags level 3, D23).

Lists the Rare and/or Ex gear that the server's own quest scripts give, each tied to the
quest that gives it, so a mate can buy a copy into its bag once the owner has completed
that quest. Price = item level x 500 gil (worked out at runtime).

Shapes read (scripts/quests, scripts/zones, scripts/globals, scripts/battlefields):
  1. local quest = Quest:new(xi.questLog.X, xi.quest.id.area.NAME) ... quest.reward = { ... xi.item.Y ... }
  2. npcUtil.completeQuest(player, xi.questLog.X, xi.quest.id.area.NAME, { ... xi.item.Y ... })
  3. helper params: questId = xi.quest.id.area.NAME, handAFId / optionalArtifact1/2 / reward = xi.item.Y
     (Borghertz: the hands, plus the two coffer AF pieces of that set)
  4. old NPC scripts: player:completeQuest(xi.questLog.X, xi.quest.id.area.NAME) with
     npcUtil.giveItem / player:addItem of xi.item.Y within a few lines (same handler)

Only items that are in item_equipment (equippable) and have FLAG_RARE or FLAG_EX in item_basic; (2026-12-18) and plain
(neither) gear from a quest that is not repeatable (its script never says "repeat" or calls delQuest), unless an NPC shop
sells it (a `stock = { ... }` table in a script that opens a shop).

(2026-12-04, D24) Tiers for the job quests. A job's AF quests can only be done on that job, so "the player completed
that quest" would make the player level every job. Instead every row from a job quest gets a tier, and a tier opens for
ALL jobs once the player has completed ANY quest of that tier:
  af1 / af2 / af3   the jobs' first / second / third AF quest (AF_QUESTS below, written by hand and checked here:
                    every name must exist, and a job's AF2 must be the quest its Borghertz quest asks for)
  bh                any Borghertz quest (the hands, and the two coffer AF pieces tied to it) - completed, not started
Rows from other quests (rings, nation quests ...) keep the rule "that quest completed". The tier quests go to
squad_rewards_tiers.lua.
Run:  python gen_squad_rewards.py <server root>      (writes the Lua files, prints a summary)
      python gen_squad_rewards.py <server root> --check   (exit 1 when a file is stale)
"""
import os
import re
import sys

FLAG_EX = 16384
FLAG_RARE = 32768
NEAR_LINES = 12
RANK = {"reward": 0, "npcUtil": 1, "params": 2, "old": 3}

RE_ITEM = re.compile(r"xi\.item\.([A-Z0-9_]+)")
RE_QNEW = re.compile(r"Quest:new\(\s*xi\.questLog\.([A-Z_]+)\s*,\s*xi\.quest\.id\.([A-Za-z]+)\.([A-Z0-9_]+)\s*\)")
RE_NPCQ = re.compile(r"npcUtil\.completeQuest\(\s*[A-Za-z_]+\s*,\s*xi\.questLog\.([A-Z_]+)\s*,\s*xi\.quest\.id\.([A-Za-z]+)\.([A-Z0-9_]+)\s*,")
RE_OLDQ = re.compile(r":completeQuest\(\s*xi\.questLog\.([A-Z_]+)\s*,\s*xi\.quest\.id\.([A-Za-z]+)\.([A-Z0-9_]+)\s*\)")
RE_PARAMQ = re.compile(r"questId\s*=\s*xi\.quest\.id\.([A-Za-z]+)\.([A-Z0-9_]+)")
RE_PARAMI = re.compile(r"(?:handAFId|optionalArtifact\d|rewardItem|reward)\s*=\s*xi\.item\.([A-Z0-9_]+)")
RE_GIVE = re.compile(r"(?:npcUtil\.giveItem\(\s*[A-Za-z_]+\s*,|:addItem\()\s*(?:\{\s*)?xi\.item\.([A-Z0-9_]+)")

# (D24) job -> (quest area, AF1, AF2, AF3). Checked against the scripts in check_af(); a wrong name stops the run.
AF_QUESTS = {
    "WAR": ("bastok", "THE_DOORMAN", "THE_TALEKEEPERS_TRUTH", "THE_TALEKEEPERS_GIFT"),
    "MNK": ("bastok", "GHOSTS_OF_THE_PAST", "THE_FIRST_MEETING", "TRUE_STRENGTH"),
    "WHM": ("sandoria", "MESSENGER_FROM_BEYOND", "PRELUDE_OF_BLACK_AND_WHITE", "PIEUJES_DECISION"),
    "BLM": ("windurst", "THE_THREE_MAGI", "RECOLLECTIONS", "THE_ROOT_OF_THE_PROBLEM"),
    "RDM": ("sandoria", "THE_CRIMSON_TRIAL", "ENVELOPED_IN_DARKNESS", "PEACE_FOR_THE_SPIRIT"),
    "THF": ("windurst", "THE_TENSHODO_SHOWDOWN", "AS_THICK_AS_THIEVES", "HITTING_THE_MARQUISATE"),
    "PLD": ("sandoria", "SHARPENING_THE_SWORD", "A_BOYS_DREAM", "UNDER_OATH"),
    "DRK": ("bastok", "DARK_LEGACY", "DARK_PUPPET", "BLADE_OF_EVIL"),
    "BST": ("jeuno", "WINGS_OF_GOLD", "SCATTERED_INTO_SHADOW", "A_NEW_DAWN"),
    "BRD": ("jeuno", "PAINFUL_MEMORY", "THE_REQUIEM", "THE_CIRCLE_OF_TIME"),
    "RNG": ("windurst", "SIN_HUNTING", "FIRE_AND_BRIMSTONE", "UNBRIDLED_PASSION"),
    "SAM": ("outlands", "THE_SACRED_KATANA", "YOMI_OKURI", "A_THIEF_IN_NORG"),
    "NIN": ("outlands", "TWENTY_IN_PIRATE_YEARS", "I_LL_TAKE_THE_BIG_BOX", "TRUE_WILL"),
    "DRG": ("sandoria", "A_CRAFTSMANS_WORK", "CHASING_QUOTAS", "KNIGHT_STALKER"),
    "SMN": ("windurst", "THE_PUPPET_MASTER", "CLASS_REUNION", "CARBUNCLE_DEBACLE"),
    "BLU": ("ahtUrhgan", "BEGINNINGS", "OMENS", "TRANSFORMATIONS"),
    "COR": ("ahtUrhgan", "EQUIPPED_FOR_ALL_OCCASIONS", "NAVIGATING_THE_UNFRIENDLY_SEAS", "AGAINST_ALL_ODDS"),
    "PUP": ("ahtUrhgan", "THE_WAYWARD_AUTOMATON", "OPERATION_TEATIME", "PUPPETMASTER_BLUES"),
    "DNC": ("jeuno", "THE_UNFINISHED_WALTZ", "THE_ROAD_TO_DIVADOM", "COMEBACK_QUEEN"),
    "SCH": ("crystalWar", "ON_SABBATICAL", "DOWNWARD_HELIX", "SEEING_BLOOD_RED"),
}
RE_BH_JOB = re.compile(r"requiredJobId\s*=\s*xi\.job\.([A-Z]+)")
RE_BH_REQ = re.compile(r"requiredQuestId\s*=\s*xi\.quest\.id\.([A-Za-z]+)\.([A-Z0-9_]+)")


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def balanced(text, start):
    """text[start] is '{' or '('; return the substring up to its matching close."""
    pairs = {"{": "}", "(": ")"}
    opener = text[start]
    closer = pairs[opener]
    depth = 0
    for i in range(start, len(text)):
        c = text[i]
        if c == opener:
            depth += 1
        elif c == closer:
            depth -= 1
            if depth == 0:
                return text[start:i + 1]
    return text[start:]


def load_items(root):
    items = {}
    for m in re.finditer(r"^\s*([A-Z0-9_]+)\s*=\s*(\d+)\s*,", read(os.path.join(root, "scripts", "enum", "item.lua")), re.M):
        items.setdefault(m.group(1), int(m.group(2)))
    return items


def load_quests(root):
    """area -> {NAME: id}, and log name -> number, area name -> log number."""
    logs = {}
    for m in re.finditer(r"^\s*([A-Z_]+)\s*=\s*(\d+)\s*,", read(os.path.join(root, "scripts", "enum", "quest_log.codegen.lua")), re.M):
        logs[m.group(1)] = int(m.group(2))
    text = read(os.path.join(root, "scripts", "globals", "quests.lua"))
    area_log = {}
    for m in re.finditer(r"\[xi\.questLog\.([A-Z_]+)\]\s*=\s*'([A-Za-z]+)'", text):
        area_log[m.group(2)] = logs[m.group(1)]
    ids = {}
    start = text.find("xi.quest.id =")
    block = balanced(text, text.index("{", start))
    for m in re.finditer(r"\[xi\.quest\.area\[xi\.questLog\.([A-Z_]+)\]\]\s*=\s*\{", block):
        area = None
        for a, n in area_log.items():
            if n == logs[m.group(1)]:
                area = a
        body = balanced(block, m.end() - 1)
        ids[area] = {k: int(v) for k, v in re.findall(r"^\s*([A-Z0-9_]+)\s*=\s*(\d+)\s*,", body, re.M)}
    return logs, area_log, ids


def load_sql(root):
    flags_sym = {}
    basic = {}
    for line in open(os.path.join(root, "sql", "item_basic.sql"), encoding="utf-8", errors="replace"):
        m = re.match(r"SET @([A-Z0-9_]+)\s*=\s*(\d+);", line)
        if m:
            flags_sym[m.group(1)] = int(m.group(2))
            continue
        if not line.startswith("INSERT INTO `item_basic`"):
            continue
        m = re.match(r"INSERT INTO `item_basic` VALUES \((\d+),\d+,'((?:[^'\\]|\\.)*)',", line)
        if not m:
            continue
        # flags is the 8th column: split after the name columns
        rest = line[m.end():]
        parts = re.findall(r"'(?:[^'\\]|\\.)*'|[^,()]+", rest)
        # rest = sortname, name_jp, type, stackSize, flags, aH, BaseSell
        if len(parts) < 7:
            continue
        expr = parts[4].strip()
        value = 0
        for tok in re.split(r"\s*\|\s*", expr):
            tok = tok.strip()
            if tok.startswith("@"):
                value |= flags_sym.get(tok[1:], 0)
            elif tok.isdigit():
                value |= int(tok)
        basic[int(m.group(1))] = (m.group(2), value)
    equip = {}
    for line in open(os.path.join(root, "sql", "item_equipment.sql"), encoding="utf-8", errors="replace"):
        # itemId, name, level, ilevel, jobs, MId, shieldSize, scriptType, slot, ...
        m = re.match(r"INSERT INTO `item_equipment` VALUES \((\d+),'(?:[^'\\]|\\.)*',(\d+),(\d+),(\d+),\d+,\d+,\d+,(\d+),", line)
        if m:
            equip[int(m.group(1))] = (int(m.group(2)), int(m.group(3)), int(m.group(4)), int(m.group(5)))
    return basic, equip


def title_of(path, const):
    head = read(path).splitlines()[:6]
    for line in head[1:4]:
        m = re.match(r"^--\s+(\S.*\S)\s*$", line)
        if m and not m.group(1).startswith("-") and "!" not in m.group(1) and ":" not in m.group(1):
            return m.group(1)
    return const.replace("_", " ").title()


def scan(root, items, area_log, ids):
    found = {}  # itemId -> (log, quest, title, how, file)

    dists = {}  # itemId -> line distance of an "old" match (nearer wins)

    def add(item_name, log, area, qname, how, path, title=None, dist=0):
        if item_name not in items or area not in ids or qname not in ids[area]:
            return
        iid = items[item_name]
        rel = os.path.relpath(path, root).replace("\\", "/")
        entry = (log, ids[area][qname], title or qname.replace("_", " ").title(), how, rel)
        old = found.get(iid)
        # the quest that hands the item out wins over a helper's coffer list, which wins over the heuristic; within the
        # heuristic the nearer completeQuest wins, then the lower entry
        key = (RANK[how], dist, entry)
        if old is None or key < (RANK[old[3]], dists.get(iid, 0), old):
            found[iid] = entry
            dists[iid] = dist

    dirs = [os.path.join(root, "scripts", d) for d in ("quests", "zones", "globals", "battlefields")]
    for d in dirs:
        for base, _, files in os.walk(d):
            for fn in files:
                if not fn.endswith(".lua"):
                    continue
                path = os.path.join(base, fn)
                text = read(path)
                if "xi.item." not in text or "quest" not in text.lower():
                    continue
                # 1. Quest:new + quest.reward
                qn = RE_QNEW.search(text)
                if qn and "quest.reward" in text:
                    log = area_log.get(qn.group(2))
                    title = title_of(path, qn.group(3)) if os.sep + "quests" + os.sep in path else None
                    for m in re.finditer(r"quest\.reward\s*=\s*\{", text):
                        for it in RE_ITEM.findall(balanced(text, m.end() - 1)):
                            add(it, log, qn.group(2), qn.group(3), "reward", path, title)
                # 2. npcUtil.completeQuest(..., { item = ... })
                for m in RE_NPCQ.finditer(text):
                    call = balanced(text, text.index("(", m.start()))
                    for it in RE_ITEM.findall(call):
                        add(it, area_log.get(m.group(2)), m.group(2), m.group(3), "npcUtil", path)
                # 3. helper params
                pq = RE_PARAMQ.search(text)
                if pq and "params" in text:
                    title = title_of(path, pq.group(2)) if os.sep + "quests" + os.sep in path else None
                    for it in RE_PARAMI.findall(text):
                        add(it, area_log.get(pq.group(1)), pq.group(1), pq.group(2), "params", path, title)
                # 4. old NPC scripts: each item handed out goes to the NEAREST completeQuest line within NEAR_LINES
                # (2026-12-05: Chumimi.lua gives Wizard's Sabots 4 lines above Recollections' completeQuest and 8 lines
                # below The Three Magi's; "any quest within 12 lines" took the lower quest id, The Three Magi)
                lines = text.splitlines()
                quests = []
                for i, line in enumerate(lines):
                    m = RE_OLDQ.search(line)
                    if m and "npcUtil.completeQuest" not in line:
                        quests.append((i, m))
                if quests:
                    for j, line in enumerate(lines):
                        g = RE_GIVE.search(line)
                        if not g:
                            continue
                        near = [(abs(i - j), i, m) for i, m in quests if abs(i - j) <= NEAR_LINES]
                        if near:
                            dist, _i, m = min(near, key=lambda x: (x[0], x[1]))
                            add(g.group(1), area_log.get(m.group(2)), m.group(2), m.group(3), "old", path, dist=dist)
    return found


def borghertz(root):
    """job -> ((area, quest), (area, AF quest it asks for)) from the Borghertz helper params."""
    out = {}
    for base, _, files in os.walk(os.path.join(root, "scripts", "quests")):
        for fn in files:
            if not fn.endswith(".lua"):
                continue
            text = read(os.path.join(base, fn))
            if "BorghertzQuests:new" not in text:
                continue
            q, j, r = RE_PARAMQ.search(text), RE_BH_JOB.search(text), RE_BH_REQ.search(text)
            if q and j and r:
                out[j.group(1)] = ((q.group(1), q.group(2)), (r.group(1), r.group(2)))
    return out


def tiers_of(root, area_log, ids):
    """(log, quest) -> tier, and tier -> sorted [(log, quest)], after checking AF_QUESTS against the scripts."""
    problems = []
    bh = borghertz(root)
    by_quest = {}
    for job, (area, *names) in sorted(AF_QUESTS.items()):
        for n, name in enumerate(names, 1):
            if area not in ids or name not in ids[area]:
                problems.append("%s AF%d: no quest xi.quest.id.%s.%s" % (job, n, area, name))
                continue
            by_quest[(area_log[area], ids[area][name])] = "af%d" % n
        if job in bh and bh[job][1] != (area, names[1]):
            problems.append("%s: its Borghertz quest asks for %s.%s, the table says AF2 = %s.%s" % (
                job, bh[job][1][0], bh[job][1][1], area, names[1]))
    for job, ((area, name), _req) in bh.items():
        if area in ids and name in ids[area]:
            by_quest[(area_log[area], ids[area][name])] = "bh"
        else:
            problems.append("%s Borghertz: no quest xi.quest.id.%s.%s" % (job, area, name))
    if problems:
        raise SystemExit("AF table does not match the scripts:\n  " + "\n  ".join(problems))
    lists = {}
    for key, tier in by_quest.items():
        lists.setdefault(tier, []).append(key)
    return by_quest, {t: sorted(v) for t, v in lists.items()}, bh


def tiers_lua(lists):
    out = [
        "-----------------------------------",
        "-- GENERATED by modules/custom/tools/gen_squad_rewards.py. Do not edit.",
        "-- Squad bags level 3 (D24): the job quests of each tier, { log, quest }. A tier opens for every job once the",
        "-- player has completed any one of its quests (af1/af2/af3: the jobs' AF quests; bh: the Borghertz quests).",
        "-----------------------------------",
        "return",
        "{",
    ]
    for tier in ("af1", "af2", "af3", "bh"):
        out.append("    %s = { %s }," % (tier, ", ".join("{ %d, %d }" % k for k in lists.get(tier, []))))
    out.append("}")
    return "\n".join(out) + "\n"


def lua_str(s):
    return "'" + s.replace("\\", "\\\\").replace("'", "\\'") + "'"


RE_STOCK = re.compile(r"\bstock\s*=\s*\{")
RE_REPEAT = re.compile(r"repeat|delQuest\(", re.I)


def shop_items(root, items):
    """(2026-12-18) item ids an NPC shop sells: the xi.item names inside the `stock = { ... }` tables of the scripts that
    open a shop (xi.shop.*). Bought there by anyone, so not a quest reward to buy a copy of."""
    out = set()
    for d in ("zones", "globals"):
        for base, _, files in os.walk(os.path.join(root, "scripts", d)):
            for fn in files:
                if not fn.endswith(".lua"):
                    continue
                text = read(os.path.join(base, fn))
                if "xi.shop." not in text:
                    continue
                for m in RE_STOCK.finditer(text):
                    for it in RE_ITEM.findall(balanced(text, m.end() - 1)):
                        if it in items:
                            out.add(items[it])
    # (review) the guild shops are data, not scripts that open a shop: every xi.item they list is sold there
    guild = os.path.join(root, "scripts", "data", "guild_shops.lua")
    if os.path.exists(guild):
        for it in RE_ITEM.findall(read(guild)):
            if it in items:
                out.add(items[it])
    return out


def repeatable(root, rel, cache):
    """(2026-12-18) a quest script that can be done again (it says "repeat", or takes the quest back with delQuest): its
    plain gear is had again by doing it again, so it is not listed"""
    if rel not in cache:
        path = os.path.join(root, *rel.split("/"))
        cache[rel] = bool(RE_REPEAT.search(read(path))) if os.path.exists(path) else False
    return cache[rel]


def build(root):
    items = load_items(root)
    logs, area_log, ids = load_quests(root)
    basic, equip = load_sql(root)
    found = scan(root, items, area_log, ids)
    by_quest, lists, _bh = tiers_of(root, area_log, ids)
    sold = shop_items(root, items)
    again = {}
    rows = []
    for iid in sorted(found):
        if iid not in equip or iid not in basic:
            continue
        name, flags = basic[iid]
        # (2026-12-18, Discord Kupo Nut: Traveler's Hat, Monk's Headgear, Justice Badge ... missing) equippable gear a quest
        # gives is listed whatever its Rare/Ex flags; plain (neither) gear only from a quest done once and not sold in a shop
        if not (flags & (FLAG_RARE | FLAG_EX)) and (iid in sold or repeatable(root, found[iid][4], again)):
            continue
        level, _ilevel, jobs, slot = equip[iid]
        log, qid, title, how, rel = found[iid]
        rows.append((iid, name, level, jobs, flags & FLAG_RARE != 0, flags & FLAG_EX != 0, log, qid, title, how, rel, slot))
    out = [
        "-----------------------------------",
        "-- GENERATED by modules/custom/tools/gen_squad_rewards.py. Do not edit.",
        "-- Squad bags level 3 (D23): gear that the server's own quest scripts give (Rare/Ex; plain gear from a quest done",
        "-- once and not sold in a shop).",
        "-- [itemId] = { log, quest, level, jobs, rare, ex, 'quest title', 'item name', 'tier' or nil, slot }",
        "-- tier (D24): af1 / af2 / af3 / bh = a job quest; bought once ANY quest of that tier is completed",
        "-- (squad_rewards_tiers.lua). No tier (nil): that quest itself must be completed.",
        "-- slot: item_equipment.slot, the equipment slots as bits (1 main, 2 sub, 4 ranged, 8 ammo, 16 head, ...).",
        "-----------------------------------",
        "return",
        "{",
    ]
    for r in rows:
        iid, name, level, jobs, rare, ex, log, qid, title, how, rel, slot = r
        tier = by_quest.get((log, qid))
        out.append("    [%d] = { %d, %d, %d, %d, %s, %s, %s, %s, %s, %d }, -- %s: %s" % (
            iid, log, qid, level, jobs, "true" if rare else "false", "true" if ex else "false",
            lua_str(title), lua_str(name.replace("_", " ")), lua_str(tier) if tier else "nil", slot, how, rel))
    out.append("}")
    return "\n".join(out) + "\n", rows, found, tiers_lua(lists), by_quest


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    root = sys.argv[1]
    text, rows, found, tiers_text, by_quest = build(root)
    lua_dir = os.path.join(root, "modules", "custom", "lua")
    outputs = {os.path.join(lua_dir, "squad_rewards_data.lua"): text, os.path.join(lua_dir, "squad_rewards_tiers.lua"): tiers_text}
    if "--check" in sys.argv:
        for target, want in outputs.items():
            cur = open(target, encoding="utf-8").read() if os.path.exists(target) else ""
            if cur != want:
                print("stale: %s (run gen_squad_rewards.py)" % os.path.basename(target))
                return 1
        print("up to date: %d items" % len(rows))
        return 0
    for target, want in outputs.items():
        with open(target, "w", encoding="utf-8", newline="\n") as f:
            f.write(want)
    hows, tiers = {}, {}
    for r in rows:
        hows[r[9]] = hows.get(r[9], 0) + 1
        t = by_quest.get((r[6], r[7]), "own quest")
        tiers[t] = tiers.get(t, 0) + 1
    plain = sum(1 for r in rows if not r[4] and not r[5])
    print("quest-given items seen: %d; gear written: %d (plain: %d) %s; by tier %s" % (len(found), len(rows), plain, hows, tiers))
    return 0


if __name__ == "__main__":
    sys.exit(main())
