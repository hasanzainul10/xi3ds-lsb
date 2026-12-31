#!/usr/bin/env python3
"""Generate modules/custom/lua/squad_ws_data.lua: the damage numbers of every weapon skill script, for a squad mate's body
that chooses its "Best" weapon skill by the damage it would do (XI: Forever Offline, 2026-12-16, Discord Yurial; read by
modules/custom/v2/wsrank.lua).

Sources (all inside this repository, read only):
  data/weapon_skills.yaml                       the id, skill and skill level of each weapon skill (by its script name)
  scripts/actions/weaponskills/<name>.lua       params.numHits, params.ftpMod, params.<stat>_wsc, params.multiHitfTP and the
                                                kind (which xi.weaponskills.do...Weaponskill it calls). The
                                                USE_ADOULIN_WEAPON_SKILL_CHANGES blocks are skipped: that setting is false.
  modules/era/lua/actions/weaponskills/*.lua    the era overrides (m:addOverride('xi.actions.weaponskills.<name>...')), kept
                                                apart under `era` with the expansion that switches them on (Module:new(...,
                                                xi.pre(xi.expansion.<TAG>))): they apply when xi.pre(<TAG>) is true

Output:
  D.WS[id] = { name, skill, level, kind, hits, ftp = { 1000, 2000, 3000 }, wsc = { str = .., dex = .. }, multi, slot,
               era = { tag, kind, hits, ftp, wsc, multi, slot } or nil }
    kind  physical | ranged | magical | hp (a share of the user's HP: Spirits Within) | none (no damage the scorer can count)
    slot  'ranged' for a magical weapon skill of archery or marksmanship (its damage comes from the ranged weapon)
  D.UNPARSED = { 'name: what', ... }   what the generator could not read (an expression for a stat share, a script it does
                                       not know); the scorer treats a missing value as 0

Run:  python tools/core_files/gen_squad_ws_data.py            write modules/custom/lua/squad_ws_data.lua
      python tools/core_files/gen_squad_ws_data.py --check    exit 1 when the file on disk differs from what the scripts give
      python tools/core_files/gen_squad_ws_data.py --root <server tree>   (default: this repository)
"""

import argparse
import glob
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_ROOT = os.path.dirname(os.path.dirname(HERE))
OUT_REL = os.path.join("modules", "custom", "lua", "squad_ws_data.lua")
STATS = ("str", "dex", "vit", "agi", "int", "mnd", "chr")
NUM = r"-?\d+(?:\.\d+)?"


def read_yaml_ids(root):
    """{ name: { id, skill, level } } from data/weapon_skills.yaml (a flat two-level map; no yaml module needed)."""
    out = {}
    current = None
    with open(os.path.join(root, "data", "weapon_skills.yaml"), encoding="utf-8") as f:
        for line in f:
            m = re.match(r"^  ([a-z0-9_]+):\s*(#.*)?$", line)
            if m:
                current = m.group(1)
                out[current] = {}
                continue
            m = re.match(r"^    (id|skill|level):\s*([A-Za-z0-9_]+)", line)
            if m and current is not None:
                value = m.group(2)
                out[current][m.group(1)] = int(value) if value.isdigit() else value
    return {name: v for name, v in out.items() if "id" in v}


def strip_adoulin(text):
    """Removes every `if ...USE_ADOULIN_WEAPON_SKILL_CHANGES then ... end` block (to the `end` at the same indent)."""
    lines = text.split("\n")
    out = []
    skip_indent = None
    for line in lines:
        if skip_indent is not None:
            if re.match(r"^" + re.escape(skip_indent) + r"end\b", line):
                skip_indent = None
            continue
        m = re.match(r"^(\s*)if\s+.*USE_ADOULIN_WEAPON_SKILL_CHANGES.*then\s*$", line)
        if m:
            skip_indent = m.group(1)
            continue
        out.append(line)
    return "\n".join(out)


def strip_comments(text):
    return re.sub(r"--[^\n]*", "", text)


def number(text):
    """A plain number, or one fraction of two numbers (1474 / 256); None for anything else."""
    text = text.strip()
    if re.fullmatch(NUM, text):
        return float(text)
    m = re.fullmatch(r"(%s)\s*/\s*(%s)" % (NUM, NUM), text)
    if m and float(m.group(2)) != 0:
        return float(m.group(1)) / float(m.group(2))
    return None


def parse_body(name, body, problems):
    """The numbers of one onUseWeaponSkill body (Adoulin blocks and comments already removed)."""
    entry = {"hits": 1, "ftp": None, "wsc": {}, "multi": False, "kind": None, "slot": None}

    m = re.search(r"\b\w*[pP]arams\.numHits\s*=\s*(\S+)", body)
    if m:
        if re.fullmatch(r"\d+", m.group(1)):
            entry["hits"] = int(m.group(1))
        else:
            problems.append(f"{name}: numHits is an expression ({m.group(1)}), 1 used")

    m = re.search(r"\b\w*[pP]arams\.ftpMod\s*=\s*\{([^}]*)\}", body)
    if m is None:
        # a script that reads its own fTP (Spirits Within: xi.weaponskills.fTP(tp, { .. }) on the HP)
        m = re.search(r"xi\.weaponskills\.fTP\(\s*tp\s*,\s*\{([^}]*)\}", body)
    if m:
        parts = [p.strip() for p in m.group(1).split(",") if p.strip()]
        values = [number(p) for p in parts]
        if len(values) == 3 and all(v is not None for v in values):
            entry["ftp"] = values
        else:
            problems.append(f"{name}: ftpMod not three numbers ({m.group(1).strip()})")

    for stat in STATS:
        for m in re.finditer(r"\b\w*[pP]arams\.%s_wsc\s*=\s*([^\n]+?)(?=\s+\w*[pP]arams\.|\s*$)" % stat, body, re.M):
            value = m.group(1).strip()
            if number(value) is not None:
                entry["wsc"][stat] = number(value)
            else:
                problems.append(f"{name}: {stat}_wsc is an expression ({value}), 0 used")

    if re.search(r"\b\w*[pP]arams\.multiHitfTP\s*=\s*true", body):
        entry["multi"] = True

    if "doPhysicalWeaponskill" in body:
        entry["kind"] = "physical"
    elif "doRangedWeaponskill" in body:
        entry["kind"] = "ranged"
    elif "doMagicWeaponskill" in body:
        entry["kind"] = "magical"
        if re.search(r"params\.skill\s*=\s*xi\.skill\.(ARCHERY|MARKSMANSHIP)", body):
            entry["slot"] = "ranged"
    elif re.search(r"getHP\(\)", body) and entry["ftp"] is not None:
        entry["kind"] = "hp"
    else:
        entry["kind"] = "none"

    if entry["kind"] in ("physical", "ranged", "magical") and entry["ftp"] is None:
        problems.append(f"{name}: no ftpMod found, 1.0 used")
        entry["ftp"] = [1.0, 1.0, 1.0]
    return entry


def onuse_body(text):
    m = re.search(r"onUseWeaponSkill\s*=\s*function\s*\(", text)
    return text[m.end():] if m else ""


def read_scripts(root, problems):
    out = {}
    for path in sorted(glob.glob(os.path.join(root, "scripts", "actions", "weaponskills", "*.lua"))):
        name = os.path.splitext(os.path.basename(path))[0]
        with open(path, encoding="utf-8") as f:
            text = strip_comments(strip_adoulin(f.read()))
        body = onuse_body(text)
        if not body:
            problems.append(f"{name}: no onUseWeaponSkill")
            continue
        out[name] = parse_body(name, body, problems)
    return out


def read_era(root, problems):
    out = {}
    for path in sorted(glob.glob(os.path.join(root, "modules", "era", "lua", "actions", "weaponskills", "*.lua"))):
        with open(path, encoding="utf-8") as f:
            text = strip_comments(strip_adoulin(f.read()))
        m = re.search(r"Module:new\([^,]+,\s*xi\.pre\(xi\.expansion\.([A-Z_]+)\)\)", text)
        if m is None:
            problems.append(f"{os.path.basename(path)}: no xi.pre(xi.expansion.<TAG>) module, skipped")
            continue
        tag = m.group(1)
        pieces = re.split(r"m:addOverride\('xi\.actions\.weaponskills\.([a-z0-9_]+)\.onUseWeaponSkill'", text)
        for i in range(1, len(pieces), 2):
            name, body = pieces[i], pieces[i + 1]
            entry = parse_body(name + " (era)", body, problems)
            entry["tag"] = tag
            out[name] = entry
    return out


def lua_num(x):
    s = ("%.4f" % x).rstrip("0").rstrip(".")
    return s if s not in ("", "-0") else "0"


def lua_entry(e):
    parts = [f"kind = '{e['kind']}'", f"hits = {e['hits']}"]
    if e["ftp"] is not None:
        parts.append("ftp = { %s }" % ", ".join(lua_num(v) for v in e["ftp"]))
    if e["wsc"]:
        parts.append("wsc = { %s }" % ", ".join(f"{k} = {lua_num(e['wsc'][k])}" for k in STATS if k in e["wsc"]))
    if e["multi"]:
        parts.append("multi = true")
    if e["slot"]:
        parts.append(f"slot = '{e['slot']}'")
    return parts


def render(ids, scripts, era, problems):
    lines = [
        "-----------------------------------",
        "-- GENERATED by tools/core_files/gen_squad_ws_data.py from scripts/actions/weaponskills/*.lua, the era overrides in",
        "-- modules/era/lua/actions/weaponskills/*.lua and data/weapon_skills.yaml. Do not edit by hand: run the script again.",
        "-- `python tools/core_files/gen_squad_ws_data.py --check` says whether this file is current.",
        "--",
        "--   D.WS[id] = { name, skill, level, kind, hits, ftp = { at 1000, 2000, 3000 TP }, wsc = { str = .., ... }, multi, slot, era }",
        "--     kind   physical | ranged | magical | hp (a share of the user's HP) | none (no damage to count)",
        "--     multi  true: the fTP counts on every hit (params.multiHitfTP), else on the first hit only",
        "--     slot   'ranged': a magical weapon skill of archery / marksmanship",
        "--     era    the same fields from the era override, in effect when xi.pre(xi.expansion[era.tag]) is true",
        "--   The USE_ADOULIN_WEAPON_SKILL_CHANGES values are left out (that setting is false).",
        "--   D.UNPARSED   what the generator could not read; a missing value counts as 0 (a stat share) or 1 (hits)",
        "-- Nothing loads this file by itself: modules/custom/v2/wsrank.lua reads it with require.",
        "-----------------------------------",
        "local D = {}",
        "D.WS = {}",
    ]
    for name in sorted(scripts, key=lambda n: ids.get(n, {}).get("id", 99999)):
        info = ids.get(name)
        if info is None:
            problems.append(f"{name}: not in data/weapon_skills.yaml, left out")
            continue
        e = scripts[name]
        parts = [f"name = '{name}'"]
        if "skill" in info:
            parts.append(f"skill = '{info['skill']}'")
        if isinstance(info.get("level"), int):
            parts.append(f"level = {info['level']}")
        parts += lua_entry(e)
        if name in era:
            ee = era[name]
            parts.append("era = { tag = '%s', %s }" % (ee["tag"], ", ".join(lua_entry(ee))))
        lines.append("D.WS[%d] = { %s }" % (info["id"], ", ".join(parts)))
    for name in sorted(era):
        if name not in scripts:
            problems.append(f"{name}: era override without a base script, left out")
    lines.append("D.UNPARSED = {")
    for p in problems:
        lines.append("    '%s'," % p.replace("\\", "\\\\").replace("'", "\\'"))
    lines.append("}")
    lines.append("return D")
    return "\n".join(lines) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=DEFAULT_ROOT)
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args()

    problems = []
    ids = read_yaml_ids(args.root)
    scripts = read_scripts(args.root, problems)
    era = read_era(args.root, problems)
    text = render(ids, scripts, era, problems)
    out = os.path.join(args.root, OUT_REL)
    if args.check:
        current = open(out, encoding="utf-8").read() if os.path.exists(out) else ""
        if current != text:
            print(f"{OUT_REL} is out of date: run tools/core_files/gen_squad_ws_data.py")
            return 1
        print(f"{OUT_REL} is current")
        return 0
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    kinds = {}
    for e in scripts.values():
        kinds[e["kind"]] = kinds.get(e["kind"], 0) + 1
    print(f"wrote {OUT_REL}: {len(scripts)} scripts, {len(era)} era overrides, kinds {kinds}")
    for p in problems:
        print("  not parsed: " + p)
    return 0


if __name__ == "__main__":
    sys.exit(main())
