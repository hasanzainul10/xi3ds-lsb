"""Cuts a card's dialogue file down to the squad's own lines.

squad_pack.lua loads bots_dialogue_data.lua when the first squad mate is
called and reads only its squad section. The rest is for the world bots and
the crowds, which the 3DS server is built without. The whole file takes
about 1.5 MB of Lua memory to load, which the 3DS may not have in a zone.

The card's copy is rewritten only. A card whose module list (the second
argument, under modules/) has the bots or the crowds keeps the whole file.
Run it before make_bundle.py.

  python3 make_squad_dialogue.py /w/card/xiserver init_3ds.txt
"""

import os
import re
import sys

FILE = os.path.join('modules', 'custom', 'lua', 'bots_dialogue_data.lua')
USERS = re.compile(r'\b(bots\w*|crowds\w*)\.(lua|cpp)\b')


def squad_section(text):
    """The lines of the file's top-level squad table."""
    found = re.search(r'^    squad = \{\n.*?^    \},\n', text, re.S | re.M)
    if not found:
        sys.exit(f'{FILE} has no squad section')
    return found.group(0)


def main():
    root, init = sys.argv[1:3]
    path = os.path.join(root, FILE)
    if not os.path.exists(path):
        print('no dialogue file on this card')
        return
    with open(os.path.join(root, 'modules', init), encoding='utf-8') as f:
        listed = [line.split('#')[0].strip() for line in f]
    if any(USERS.search(line) or line == 'custom/lua' for line in listed):
        print('the bots are on this card, so the dialogue file stays whole')
        return
    with open(path, encoding='utf-8') as f:
        text = f.read()
    with open(path, 'w', encoding='utf-8', newline='\n') as f:
        f.write('-- Made by 3ds/make_squad_dialogue.py: the squad section '
                'only.\nreturn {\n' + squad_section(text) + '}\n')
    print(f'dialogue file: {len(text)} -> {os.path.getsize(path)} bytes')


if __name__ == '__main__':
    main()
