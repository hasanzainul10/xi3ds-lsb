"""Optional jobs (2026-12-25): the gear of Geomancer and Rune Fencer at the level 75 cap, from one list.

Seekers of Adoulin's own sets are level 99. These are new items in empty places of the game's item table (the kit makes
the game files; the looks are the existing models): artifact armour (level 52-60), its +1 (74, Limbus) and relic armour
(71-75, Dynamis). Names differ from the level 99 originals on purpose.

Writes, from GEAR below:
  modules/custom/sql/optional_jobs_gear.sql          the items and their modifiers (listed in modules/init.txt)
  modules/custom/tests/optional_jobs_gear_data.lua   the same list for scripts/tests/modules/optional_jobs_gear.lua
  and, with a path as argument, a Markdown table for people.
Run from the server folder:  python modules/custom/tools/gen_optional_jobs_gear.py [table.md]
"""
import os
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))

# NoAuction | CanEquip | NoSale | NoDelivery | Ex | Rare, as the other jobs' artifact armour
FLAGS = 64 + 2048 + 4096 + 8192 + 16384 + 32768
JOBS = {"GEO": 1 << 20, "RUN": 1 << 21}
SLOTS = {"head": 16, "body": 32, "hands": 64, "legs": 128, "feet": 256}
# modifier name -> (id, how it reads in the table)
MODS = {
    "DEF": (1, "DEF {v}"), "HP": (2, "HP +{v}"), "MP": (5, "MP +{v}"), "STR": (8, "STR +{v}"), "DEX": (9, "DEX +{v}"),
    "VIT": (10, "VIT +{v}"), "AGI": (11, "AGI +{v}"), "INT": (12, "INT +{v}"), "MND": (13, "MND +{v}"),
    "ACC": (25, "Accuracy +{v}"), "MEVA": (31, "Magic Evasion +{v}"), "ENMITY": (27, "Enmity +{v}"), "MATT": (28, "Magic Attack +{v}"), "EVA": (68, "Evasion +{v}"),
    "DIVINE": (111, "Divine skill +{v}"), "ENHANCE": (113, "Enhancing skill +{v}"), "ENFEEBLE": (114, "Enfeebling skill +{v}"),
    "ELEM": (115, "Elemental skill +{v}"), "DARK": (116, "Dark skill +{v}"), "GEOMANCY_SKILL": (123, "Geomancy skill +{v}"),
    "HANDBELL_SKILL": (124, "Handbell skill +{v}"), "DMGPHYS": (161, "Physical damage taken {p} %"),
    "SPELLINTERRUPT": (168, "Spell interruption -{v} %"), "INDI_DURATION": (960, "Indi spells +{v} s"),
    "SWORDPLAY": (1008, "Swordplay starts {s} higher"), "VALIANCE_VALLATION_DURATION": (1010, "Vallation and Valiance +{v} s"),
    "GAMBIT_DURATION": (1018, "Gambit +{v} s"), "FULL_CIRCLE": (1025, "Full Circle returns {f} % more MP"),
    "BOLSTER_EFFECT": (1028, "Bolster +{v} s"), "PFLUG": (1011, "Pflug +{v}"),
    "LIFE_CYCLE_EFFECT": (1029, "Life Cycle gives the luopan {l} % more HP"), "CARDINAL_CHANT_BONUS": (1132, "Cardinal Chant +{v} %"),
}

# (item id, job, set, name as shown, slot, level, model, {modifier: value})
GEAR = [
    # Geomancer: artifact (model 308)
    (24348, "GEO", "AF", "Geomancer's Mitaines", "hands", 52, 308, {"DEF": 13, "MP": 15, "MND": 3, "GEOMANCY_SKILL": 5}),
    (24349, "GEO", "AF", "Geomancer's Sandals", "feet", 54, 308, {"DEF": 11, "MP": 12, "INT": 2, "HANDBELL_SKILL": 5}),
    (24350, "GEO", "AF", "Geomancer's Galero", "head", 56, 308, {"DEF": 17, "MP": 15, "INT": 4, "ELEM": 5, "CARDINAL_CHANT_BONUS": 10}),
    (24351, "GEO", "AF", "Geomancer's Pants", "legs", 58, 308, {"DEF": 27, "MP": 20, "MND": 2, "SPELLINTERRUPT": 10}),
    (24352, "GEO", "AF", "Geomancer's Tunic", "body", 60, 308, {"DEF": 38, "MP": 20, "INT": 2, "MND": 2, "DARK": 10, "LIFE_CYCLE_EFFECT": 12}),
    # Geomancer: relic (model 310)
    (24353, "GEO", "Relic", "Lodestone Mitaines", "hands", 71, 310, {"DEF": 14, "MP": 20, "INT": 3, "MND": 3, "FULL_CIRCLE": 1}),
    (24354, "GEO", "Relic", "Lodestone Sandals", "feet", 72, 310, {"DEF": 13, "MP": 20, "AGI": 3, "ENFEEBLE": 7}),
    (24355, "GEO", "Relic", "Lodestone Pants", "legs", 73, 310, {"DEF": 27, "HP": 15, "MP": 15, "INT": 4, "INDI_DURATION": 15}),
    (24356, "GEO", "Relic", "Lodestone Tunic", "body", 74, 310, {"DEF": 38, "HP": 15, "MP": 20, "INT": 3, "MND": 3, "MATT": 3, "GEOMANCY_SKILL": 5}),
    (24357, "GEO", "Relic", "Lodestone Galero", "head", 75, 310, {"DEF": 16, "HP": 10, "MP": 10, "MND": 5, "BOLSTER_EFFECT": 30}),
    # Geomancer: artifact +1 (model 308)
    (24358, "GEO", "AF+1", "Geomancer's Mitaines +1", "hands", 74, 308, {"DEF": 14, "MP": 20, "MND": 5, "GEOMANCY_SKILL": 7}),
    (24359, "GEO", "AF+1", "Geomancer's Sandals +1", "feet", 74, 308, {"DEF": 12, "MP": 17, "INT": 4, "HANDBELL_SKILL": 7}),
    (24360, "GEO", "AF+1", "Geomancer's Galero +1", "head", 74, 308, {"DEF": 18, "MP": 20, "INT": 6, "ELEM": 7, "CARDINAL_CHANT_BONUS": 15}),
    (24361, "GEO", "AF+1", "Geomancer's Pants +1", "legs", 74, 308, {"DEF": 28, "MP": 25, "MND": 4, "SPELLINTERRUPT": 12}),
    (24362, "GEO", "AF+1", "Geomancer's Tunic +1", "body", 74, 308, {"DEF": 39, "MP": 25, "INT": 4, "MND": 4, "DARK": 12, "LIFE_CYCLE_EFFECT": 13}),
    # Rune Fencer: artifact (model 338)
    (24363, "RUN", "AF", "Runeist's Mitons", "hands", 52, 338, {"DEF": 15, "HP": 12, "DEX": 3, "AGI": 3, "ENHANCE": 10}),
    (24364, "RUN", "AF", "Runeist's Bandeau", "head", 54, 338, {"DEF": 20, "HP": 12, "AGI": 4, "ENMITY": 2}),
    (24365, "RUN", "AF", "Runeist's Bottes", "feet", 56, 338, {"DEF": 14, "HP": 10, "AGI": 3, "EVA": 5, "MEVA": 5, "PFLUG": 5}),
    (24366, "RUN", "AF", "Runeist's Trousers", "legs", 58, 338, {"DEF": 32, "HP": 12, "VIT": 3, "DIVINE": 10}),
    (24367, "RUN", "AF", "Runeist's Coat", "body", 60, 338, {"DEF": 42, "HP": 20, "STR": 3, "VIT": 3, "ENMITY": 3, "VALIANCE_VALLATION_DURATION": 10}),
    # Rune Fencer: relic (model 339)
    (24368, "RUN", "Relic", "Sigil Mitons", "hands", 71, 339, {"DEF": 16, "HP": 15, "DEX": 4, "ACC": 5, "SWORDPLAY": 1}),
    (24369, "RUN", "Relic", "Sigil Bandeau", "head", 72, 339, {"DEF": 20, "HP": 20, "VIT": 4, "ENMITY": 4}),
    (24370, "RUN", "Relic", "Sigil Bottes", "feet", 73, 339, {"DEF": 15, "HP": 15, "AGI": 4, "EVA": 7, "MEVA": 7}),
    (24371, "RUN", "Relic", "Sigil Trousers", "legs", 74, 339, {"DEF": 30, "HP": 20, "VIT": 4, "DMGPHYS": -300}),
    (24372, "RUN", "Relic", "Sigil Coat", "body", 75, 339, {"DEF": 43, "HP": 30, "STR": 4, "VIT": 4, "ENMITY": 4, "GAMBIT_DURATION": 10}),
    # Rune Fencer: artifact +1 (model 338)
    (24373, "RUN", "AF+1", "Runeist's Mitons +1", "hands", 74, 338, {"DEF": 16, "HP": 17, "DEX": 5, "AGI": 5, "ENHANCE": 12}),
    (24374, "RUN", "AF+1", "Runeist's Bandeau +1", "head", 74, 338, {"DEF": 21, "HP": 17, "AGI": 6, "ENMITY": 3}),
    (24375, "RUN", "AF+1", "Runeist's Bottes +1", "feet", 74, 338, {"DEF": 15, "HP": 15, "AGI": 5, "EVA": 7, "MEVA": 7, "PFLUG": 7}),
    (24376, "RUN", "AF+1", "Runeist's Trousers +1", "legs", 74, 338, {"DEF": 33, "HP": 17, "VIT": 5, "DIVINE": 12}),
    (24377, "RUN", "AF+1", "Runeist's Coat +1", "body", 74, 338, {"DEF": 43, "HP": 25, "STR": 5, "VIT": 5, "ENMITY": 4, "VALIANCE_VALLATION_DURATION": 12}),
    # (2026-12-26, the owner: relic +1 "for all four", as the other jobs have theirs from Sagheera) relic +1 (level 75):
    # the relic piece a little better, its special value kept. Geomancer (model 310)
    (24378, "GEO", "Relic+1", "Lodestone Mitaines +1", "hands", 75, 310, {"DEF": 15, "MP": 25, "INT": 4, "MND": 4, "FULL_CIRCLE": 1}),
    (24379, "GEO", "Relic+1", "Lodestone Sandals +1", "feet", 75, 310, {"DEF": 14, "MP": 25, "AGI": 4, "ENFEEBLE": 8}),
    (24380, "GEO", "Relic+1", "Lodestone Pants +1", "legs", 75, 310, {"DEF": 28, "HP": 20, "MP": 20, "INT": 5, "INDI_DURATION": 18}),
    (24381, "GEO", "Relic+1", "Lodestone Tunic +1", "body", 75, 310, {"DEF": 39, "HP": 20, "MP": 25, "INT": 4, "MND": 4, "MATT": 4, "GEOMANCY_SKILL": 6}),
    (24382, "GEO", "Relic+1", "Lodestone Galero +1", "head", 75, 310, {"DEF": 17, "HP": 15, "MP": 15, "MND": 6, "BOLSTER_EFFECT": 30}),
    # Rune Fencer (model 339)
    (24383, "RUN", "Relic+1", "Sigil Mitons +1", "hands", 75, 339, {"DEF": 17, "HP": 20, "DEX": 5, "ACC": 6, "SWORDPLAY": 1}),
    (24384, "RUN", "Relic+1", "Sigil Bandeau +1", "head", 75, 339, {"DEF": 21, "HP": 25, "VIT": 5, "ENMITY": 5}),
    (24385, "RUN", "Relic+1", "Sigil Bottes +1", "feet", 75, 339, {"DEF": 16, "HP": 20, "AGI": 5, "EVA": 8, "MEVA": 8}),
    (24386, "RUN", "Relic+1", "Sigil Trousers +1", "legs", 75, 339, {"DEF": 31, "HP": 25, "VIT": 5, "DMGPHYS": -300}),
    (24387, "RUN", "Relic+1", "Sigil Coat +1", "body", 75, 339, {"DEF": 44, "HP": 35, "STR": 5, "VIT": 5, "ENMITY": 5, "GAMBIT_DURATION": 12}),
]


# (2026-12-26, the owner: "for RUN you have the Beorc Sword, and there is a comparable weapon for GEO") The artifact
# weapons at level 40, as the era's jobs have theirs. The Rune Fencer's Beorc Sword and the Geomancer's Dowser's Wand are
# the game's own items (item level 109 in Seekers of Adoulin, not to be had on this server otherwise): the same items,
# given the level and the strength of a level 40 weapon. What made them theirs is kept, small: the sword's Magic Attack
# Bonus, Evasion and Parrying, the wand's INT, MND and Magic Attack Bonus. The Dancer's War Hoop is level 40 already.
# (item id, job, name, level, skill, damage type, delay, damage, slot, {modifier: value})
WEAPON_MODS = {"MATT": (28, '"Magic Atk. Bonus"+{v}'), "EVA": (68, "Evasion+{v}"), "PARRY": (110, "Parrying skill +{v}"),
               "INT": (12, "INT+{v}"), "MND": (13, "MND+{v}"), "MACC": (30, "Magic Accuracy+{v}"), "GEO": (961, "Geomancy+{v}"),
               "MP": (5, "MP+{v}"), "HANDBELL": (124, "Handbell skill +{v}"), "ENM": (27, "Enmity+{v}"),
               "PDT": (161, "Physical damage taken {p}%")}
WEAPONS = [
    (20776, "RUN", "Beorc Sword", 40, 4, 2, 480, 52, 1, {"MATT": 2, "EVA": 4, "PARRY": 3}),
    (21124, "GEO", "Dowser's Wand", 40, 11, 3, 216, 13, 3, {"INT": 2, "MND": 2, "MATT": 2}),
    # (2026-12-26, the owner after Discord: "a relic Idris", "the same way as the relics") The Geomancer's relic weapon. The
    # game has the chain already, five clubs in a row (item level 109-119): Trial Wand, three Nodal Wands, Idris. They
    # follow Mjollnir's five (Relic Maul 1 / 999, Battering Maul 1, Dynamis Maul 30, Gullintani 57, Mjollnir 57): only
    # the last one has what makes it Idris, and less of it: Geomancy +2 (the real one: +10, which more than doubles an
    # aura at level 75) and the luopan takes 15 % less damage (geomancer.lua spawnLuopan; the real one: 25 %).
    (21066, "GEO", "Trial Wand", 75, 11, 3, 999, 1, 3, {}),
    (21067, "GEO", "Nodal Wand", 75, 11, 3, 280, 1, 3, {}),
    (21068, "GEO", "Nodal Wand", 75, 11, 3, 280, 21, 3, {}),
    (21069, "GEO", "Nodal Wand", 75, 11, 3, 280, 40, 3, {}),
    (21070, "GEO", "Idris", 75, 11, 3, 280, 40, 3, {"INT": 5, "MND": 5, "MACC": 5, "GEO": 2}),
    # (2026-12-26, the owner: "fix ... the RUN weapon") The Rune Fencer's relic weapon, Epeolatry, the same way: the game's
    # five great swords in a row (Trial Blade, three Lexeme Blades, Epeolatry), after Ragnarok's five (Relic Blade
    # 1 / 999, Gilded Blade 1, Dynamis Blade 80, Valhalla 86, Ragnarok 86 / 431). The real one: Enmity +18 and physical
    # damage taken -25 %. A Rune Fencer of level 75 already takes less than a Paladin, so little of it: +5 and -5 %.
    (20749, "RUN", "Trial Blade", 75, 4, 2, 999, 1, 1, {}),
    (20750, "RUN", "Lexeme Blade", 75, 4, 2, 489, 1, 1, {}),
    (20751, "RUN", "Lexeme Blade", 75, 4, 2, 489, 80, 1, {}),
    (20752, "RUN", "Lexeme Blade", 75, 4, 2, 489, 90, 1, {}),
    (20753, "RUN", "Epeolatry", 75, 4, 2, 489, 90, 1, {"ENM": 5, "PDT": -500}),
    # (2026-12-26, the owner: "and the GEO bell") The game's Filiae Bell (level 99 there, from a quest in Adoulin) at
    # level 70, from Guslam (optional_jobs_artifact.lua): the step between the Matre Bell (level 1) and the cap. No
    # Geomancy + on a bell: only the highest value on one item counts, and that is Idris'.
    (21461, "GEO", "Filiae Bell", 70, 45, 0, 999, 0, 4, {"MP": 30, "HANDBELL": 15}),
]
# description lines that are no modifier of the item
WEAPON_EXTRA = {21070: ["Luopan: Damage taken -15%"]}


def weapon_words(mods):
    return " ".join(WEAPON_MODS[m][1].format(v=v, p=v // 100) for m, v in mods.items())


def weapon_sql():
    lines = ["", "-- The artifact weapons at level 40: the game's own Beorc Sword and Dowser's Wand, brought down from item level 109."]
    for item, job, name, level, skill, kind, delay, dmg, slot, mods in WEAPONS:
        lines.append("UPDATE `item_equipment` SET `level` = %d, `ilevel` = 0, `jobs` = %d, `slot` = %d WHERE `itemId` = %d;" % (level, JOBS[job], slot, item))
        lines.append("UPDATE `item_weapon` SET `ilvl_skill` = 0, `ilvl_parry` = 0, `ilvl_macc` = 0, `delay` = %d, `dmg` = %d WHERE `itemId` = %d;" % (delay, dmg, item))
        lines.append("DELETE FROM `item_mods` WHERE `itemId` = %d;" % item)
        lines.append("DELETE FROM `item_latents` WHERE `itemId` = %d;" % item)
        if not mods:
            lines.append("-- %s: DMG:%d Delay:%d" % (name, dmg, delay))
            continue
        lines.append("INSERT INTO `item_mods` (`itemId`,`modId`,`value`) VALUES %s;  -- %s: DMG:%d Delay:%d %s" % (
            ", ".join("(%d,%d,%d)" % (item, WEAPON_MODS[m][0], v) for m, v in mods.items()), name, dmg, delay, weapon_words(mods)))
    return "\n".join(lines) + "\n"


def client():
    """What the kit writes into the game's item files (optional_jobs_gear.py there): every piece and weapon by id."""
    import json
    sets = {("GEO", "AF"): "geomancy", ("GEO", "AF+1"): "geomancy", ("GEO", "Relic"): "bagua",
            ("RUN", "AF"): "runeist", ("RUN", "AF+1"): "runeist", ("RUN", "Relic"): "futhark",
            ("GEO", "Relic+1"): "bagua", ("RUN", "Relic+1"): "futhark"}
    # the item of Seekers of Adoulin whose icon and look each piece borrows: head, body, hands, legs, feet
    donors = {"geomancy": (27786, 27926, 28066, 28206, 28346), "bagua": (26664, 26840, 27016, 27192, 27368),
              "runeist": (27787, 27927, 28067, 28207, 28347), "futhark": (26666, 26842, 27018, 27194, 27370)}
    order = ["head", "body", "hands", "legs", "feet"]
    armour = []
    for item, job, kind, name, slot, level, model, mods in GEAR:
        texts = [MODS[m][1].format(v=v, p="%+d" % (v // 100), s=3 * v, f=10 * v, l=10 * (v - 10)) for m, v in mods.items()]
        armour.append({"id": item, "name": name, "job": job, "slot": slot, "level": level,
                       "donor": donors[sets[(job, kind)]][order.index(slot)], "text": texts})
    weapons = [{"id": item, "name": name, "job": job, "level": level, "delay": delay, "dmg": dmg,
                "text": (["DMG:%d Delay:%d" % (dmg, delay)] if dmg else []) + [WEAPON_MODS[m][1].format(v=v, p=v // 100) for m, v in mods.items()] + WEAPON_EXTRA.get(item, [])}
               for item, job, name, level, skill, kind, delay, dmg, slot, mods in WEAPONS]
    return json.dumps({"armour": armour, "weapons": weapons}, indent=1) + "\n"


def key(name):
    return name.lower().replace("'", "").replace(" ", "_")


def words(mods):
    out = []
    for mod, value in mods.items():
        out.append(MODS[mod][1].format(v=value, p="%+d" % (value // 100), s=3 * value, f=10 * value, l=10 * (value - 10)))
    return ", ".join(out)


def sql():
    ids = ", ".join(str(row[0]) for row in GEAR)
    lines = [
        "-- GENERATED by modules/custom/tools/gen_optional_jobs_gear.py: edit that file, not this one.",
        "-- Optional jobs (2026-12-25): Geomancer's and Rune Fencer's gear at the level 75 cap. Artifact armour (level 52-60),",
        "-- its +1 (74) and relic armour (71-75) as items of their own in empty places of the item table; the looks are the",
        "-- existing models (Geomancer 308 and 310, Rune Fencer 338 and 339; the game files come from the kit).",
        "-- Flags as the other jobs' artifact armour: NoAuction, CanEquip, NoSale, NoDelivery, Ex, Rare (%d)." % FLAGS,
        "",
    ]
    for item, job, _, name, slot, level, model, _ in GEAR:
        k = key(name)
        lines.append("REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) "
                     "VALUES (%d,0,'%s','%s','%s',6,1,%d,0,0);" % (item, k, k, name.replace("'", "''"), FLAGS))
        lines.append("REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) "
                     "VALUES (%d,'%s',%d,0,%d,%d,0,0,%d,0,0,0);" % (item, k, level, JOBS[job], model, SLOTS[slot]))
    lines += ["", "DELETE FROM `item_mods` WHERE `itemId` IN (%s);" % ids, "INSERT INTO `item_mods` (`itemId`,`modId`,`value`) VALUES"]
    rows = []
    for item, _, _, name, _, _, _, mods in GEAR:
        rows.append("    " + ", ".join("(%d,%d,%d)" % (item, MODS[m][0], v) for m, v in mods.items()) + "  -- " + name + ": " + words(mods))
    body = []
    for i, row in enumerate(rows):
        head, _, tail = row.partition("  -- ")
        body.append(head + ("," if i < len(rows) - 1 else ";") + "  -- " + tail)
    return "\n".join(lines + body) + "\n"


def lua():
    out = ["-- GENERATED by modules/custom/tools/gen_optional_jobs_gear.py: edit that file, not this one.",
           "-- Geomancer's and Rune Fencer's level 75 gear, for scripts/tests/modules/optional_jobs_gear.lua.",
           "return", "{"]
    for item, job, kind, name, slot, level, model, mods in GEAR:
        out.append("    { id = %d, job = '%s', set = '%s', name = \"%s\", key = '%s', slot = '%s', level = %d, model = %d, mods = { %s } }," % (
            item, job, kind, name, key(name), slot, level, model, ", ".join("%s = %d" % kv for kv in mods.items())))
    out.append("}")
    return "\n".join(out) + "\n"


def table():
    out = []
    for job, title in (("GEO", "Geomancer"), ("RUN", "Rune Fencer")):
        for kind, source in (("AF", "artifact"), ("Relic", "relic"), ("AF+1", "artifact +1"), ("Relic+1", "relic +1")):
            out += ["", "### %s, %s" % (title, source), "", "| Del | Namn | Nivå | Värden |", "|---|---|---|---|"]
            for item, j, k, name, slot, level, model, mods in GEAR:
                if j == job and k == kind:
                    out.append("| %s | %s | %d | %s |" % (slot, name, level, words(mods)))
    return "\n".join(out) + "\n"


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


if __name__ == "__main__":
    assert len({row[0] for row in GEAR}) == len(GEAR), "an item id is used twice"
    write(os.path.join(ROOT, "modules", "custom", "sql", "optional_jobs_gear.sql"), sql() + weapon_sql())
    write(os.path.join(ROOT, "modules", "custom", "tools", "optional_jobs_gear_client.json"), client())
    write(os.path.join(ROOT, "modules", "custom", "tests", "optional_jobs_gear_data.lua"), lua())
    if len(sys.argv) > 1:
        write(sys.argv[1], table())
    print("items: %d (ids %d-%d)" % (len(GEAR), min(r[0] for r in GEAR), max(r[0] for r in GEAR)))
