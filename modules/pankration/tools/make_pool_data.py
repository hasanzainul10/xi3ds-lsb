#!/usr/bin/env python3
"""Writes modules/pankration/lua/pankration_pools.lua: what the Pit needs to put a reflector's monster on the field.

  python modules/pankration/tools/make_pool_data.py        (from the server folder; needs PyYAML)

A soul reflector holds only a monster pool ID. Mob pools live in data/zones/*/mobs.yaml (template id = pool ID), which
Lua can't read at run time, so this copies the few fields a Pit monster uses: its model, size, hitbox and move list.
Only standard looks (monsters, not dressed people) are kept. Also writes the computer monsters' pools: ordinary
monsters of common, Pit-legal species. Run it again after a pool change in the yaml files.

It also writes modules/pankration/lua/pankration_pool_groups.lua: the pools of each ecosystem (data/ecosystems.yaml,
by each template's species), for the special ladder's family weeks (pankration_special.lua).
"""
import glob
import os

import yaml

SERVER = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
OUT = os.path.join(SERVER, "modules", "pankration", "lua", "pankration_pools.lua")
GROUPS_OUT = os.path.join(SERVER, "modules", "pankration", "lua", "pankration_pool_groups.lua")

# The ecosystems a family week can pick (the kinds of monster the Pit had).
FAMILY_ECOSYSTEMS = ("amorph", "aquan", "arcana", "beast", "bird", "demon", "dragon", "lizard", "plantoid", "undead",
                     "vermin")

# Species the computer picks its monsters from (ordinary wildlife that can fight in the Pit, in era).
OPPONENT_SPECIES = {
    "rabbit", "sheep", "crab", "pugil", "bat", "worm", "leech", "tiger", "bird", "scorpion", "slime", "bomb",
    "funguar", "yellow_bee", "fly", "spider", "beetle", "hill_lizard", "mandragora", "treant", "morbol", "ahriman",
    "dhalmel", "raptor", "goobbue", "crawler", "ladybug", "coeurl", "manticore", "colibri", "flytrap",
    "opo-opo", "ram", "buffalo", "cockatrice", "wamoura", "lynx", "marid", "apkallu", "puk",
}


# Areas added after Pankration (Sept 2007): their monsters are not picked by the computer. Wings of the Goddess and
# later zones end in _s, _d, _u or _v, or are listed here by the start of their folder name.
LATER_ZONE_SUFFIXES = ("_s", "_d", "_u", "_u1", "_u2", "_u3", "_v")
LATER_ZONE_PREFIXES = (
    "abyssea_", "escha_", "reisenjima", "walk_of_echoes", "outer_rakaznar", "rakaznar_", "rala_waterways",
    "cirdas_caverns", "yorcia_weald", "dho_gates", "woh_gates", "moh_gates", "sih_gates", "ceizak_battlegrounds",
    "foret_de_hennetiel", "yahse_hunting_grounds", "morimar_basalt_fields", "marjami_ravine", "kamihr_drifts",
    "mount_kamihr", "eastern_adoulin", "western_adoulin", "mog_garden", "leafallia", "celennia_memorial_library",
    "everbloom_hollow", "ruhotz_silvermines", "desuetia_empyreal_paradox", "maquette_", "diorama_",
    "abdhaljs_isle_purgonorgo", "ghoyus_reverie", "feretory", "hazhalm_testing_grounds", "provenance",
)


def species_ecosystems():
    """Species key -> ecosystem key, from data/ecosystems.yaml."""
    with open(os.path.join(SERVER, "data", "ecosystems.yaml"), encoding="utf-8") as handle:
        data = yaml.safe_load(handle) or {}
    found = {}
    for ecosystem, body in (data.get("ecosystems") or {}).items():
        for family in ((body or {}).get("families") or {}).values():
            for species in ((family or {}).get("species") or {}):
                found[species] = ecosystem
    return found


def write_rows(handle, numbers):
    row = []
    for number in numbers:
        row.append("%d," % number)
        if len(row) == 12:
            handle.write("        %s\n" % " ".join(row))
            row = []
    if row:
        handle.write("        %s\n" % " ".join(row))


def main():
    pools, opponents = {}, set()
    ecosystem_of = species_ecosystems()
    groups = {key: set() for key in FAMILY_ECOSYSTEMS}
    for path in sorted(glob.glob(os.path.join(SERVER, "data", "zones", "*", "mobs.yaml"))):
        zone = os.path.basename(os.path.dirname(path))
        in_era = not zone.endswith(LATER_ZONE_SUFFIXES) and not zone.startswith(LATER_ZONE_PREFIXES)
        with open(path, encoding="utf-8") as handle:
            data = yaml.safe_load(handle) or {}
        for template in (data.get("templates") or {}).values():
            pool = template.get("id")
            render = ((template.get("attributes") or {}).get("render") or {})
            look = render.get("look") or {}
            if not pool or look.get("type") != "standard" or not look.get("model") or pool in pools:
                continue
            pools[pool] = (look["model"], render.get("model_size", 0), render.get("hitbox", 0), template.get("skill_list_id", 0))
            kinds = template.get("type") or []
            if in_era and template.get("species") in OPPONENT_SPECIES and "notorious" not in kinds:
                opponents.add(pool)
            ecosystem = ecosystem_of.get(template.get("species"))
            if ecosystem in groups:
                groups[ecosystem].add(pool)

    with open(OUT, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("-----------------------------------\n")
        handle.write("-- XI: Forever Offline: Pankration. Made by modules/pankration/tools/make_pool_data.py from\n")
        handle.write("-- data/zones/*/mobs.yaml; don't edit by hand. Per pool: { model, model size, hitbox, skill list }.\n")
        handle.write("-----------------------------------\n")
        handle.write("xi = xi or {}\nxi.pankration = xi.pankration or {}\n\n")
        handle.write("xi.pankration.pools =\n{\n")
        for pool in sorted(pools):
            model, size, hitbox, skills = pools[pool]
            handle.write("    [%d] = { %d, %d, %d, %d },\n" % (pool, model, size, hitbox, skills))
        handle.write("}\n\n")
        handle.write("-- Pools the computer picks its monsters from.\n")
        handle.write("xi.pankration.opponentPools =\n{\n")
        row = []
        for pool in sorted(opponents):
            row.append("%d," % pool)
            if len(row) == 12:
                handle.write("    %s\n" % " ".join(row))
                row = []
        if row:
            handle.write("    %s\n" % " ".join(row))
        handle.write("}\n")
    print("%d pools, %d computer monster pools -> %s" % (len(pools), len(opponents), OUT))

    with open(GROUPS_OUT, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("-----------------------------------\n")
        handle.write("-- XI: Forever Offline: Pankration. Made by modules/pankration/tools/make_pool_data.py from\n")
        handle.write("-- data/ecosystems.yaml and data/zones/*/mobs.yaml; don't edit by hand. The pools of each ecosystem.\n")
        handle.write("-----------------------------------\n")
        handle.write("xi = xi or {}\nxi.pankration = xi.pankration or {}\n\n")
        handle.write("xi.pankration.ecosystemPools =\n{\n")
        for key in FAMILY_ECOSYSTEMS:
            handle.write("    %s =\n    {\n" % key)
            write_rows(handle, sorted(groups[key]))
            handle.write("    },\n")
        handle.write("}\n")
    print("%s -> %s" % (", ".join("%s %d" % (key, len(groups[key])) for key in FAMILY_ECOSYSTEMS), GROUPS_OUT))


if __name__ == "__main__":
    main()
