"""Writes scripts/globals/interaction/container_index.lua into a card folder.

The server loads the quest, mission and battlefield containers (about 1,250
files) for every zone at start, which takes over a minute and 18 MB on the
3DS. With this index it loads a zone's containers when the zone loads.

A container goes under each zone it names as xi.zone.NAME. One that builds
its zone keys in a loop, or names none, goes in "always" and loads at start.

  python3 make_container_index.py /w/card/xiserver
"""

import os
import re
import sys

ROOTS = ('battlefields', 'missions', 'quests')
DYNAMIC = re.compile(r'moghouseZones|for\s+\w+,\s*zone\w*\s+in|\[\s*zone(Id|ID)?\s*\]\s*=')


def zone_ids(root):
    """Zone names to ids, from the generated enum."""
    ids = {}
    path = os.path.join(root, 'scripts', 'enum', 'zone.codegen.lua')
    with open(path, encoding='utf-8') as f:
        for name, num in re.findall(r'^\s*([A-Z0-9_]+)\s*=\s*(\d+)', f.read(),
                                    re.M):
            ids[name] = int(num)
    return ids


def containers(root):
    """Require paths of the container files, as GetContainerFilenamesList."""
    out = []
    for sub in ROOTS:
        base = os.path.join(root, 'scripts', sub)
        for dirpath, _, names in os.walk(base):
            for name in names:
                if not name.endswith('.lua') or name == 'helpers.lua':
                    continue
                rel = os.path.relpath(os.path.join(dirpath, name), root)
                parts = rel.replace(os.sep, '/').split('/')
                if len(parts) == 4:
                    out.append('/'.join(parts)[:-4])
    return sorted(out)


def main():
    root = sys.argv[1]
    ids = zone_ids(root)
    always, zones = [], {}
    for path in containers(root):
        with open(os.path.join(root, path + '.lua'), encoding='utf-8',
                  errors='replace') as f:
            text = f.read()
        named = {ids[n] for n in re.findall(r'xi\.zone\.([A-Z0-9_]+)', text)
                 if n in ids}
        if not named or DYNAMIC.search(text):
            always.append(path)
        else:
            for zone in named:
                zones.setdefault(zone, []).append(path)

    lines = ['-- Written by 3ds/make_container_index.py.', 'return {',
             '    always = {']
    lines += ["        '%s'," % p for p in always]
    lines += ['    },', '    zones = {']
    for zone in sorted(zones):
        lines.append('        [%d] = {' % zone)
        lines += ["            '%s'," % p for p in zones[zone]]
        lines.append('        },')
    lines += ['    },', '}', '']
    out = os.path.join(root, 'scripts', 'globals', 'interaction',
                       'container_index.lua')
    with open(out, 'w', encoding='utf-8', newline='\n') as f:
        f.write('\n'.join(lines))
    print('container index: %d always, %d zones' % (len(always), len(zones)))


main()
