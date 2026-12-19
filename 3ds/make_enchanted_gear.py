"""Writes the list of gear with an enchantment for the 3DS card.

hardcore_wardrobe.lua lets Mog Wardrobe 8 take every piece of gear that has
charges (Exp rings, warp rings and so on). On a full server it finds them by
loading every named item. The 3DS server loads items on first use and keeps
them, so that search would fill its memory. This script reads the same rows
from the card's database and writes them as
modules/custom/lua/hardcore_enchanted_gear.lua, which hardcore_wardrobe.lua
uses when it is there.

Usage: python3 make_enchanted_gear.py /w/card/xiserver
"""

import os
import sqlite3
import sys


def main():
    root = sys.argv[1]
    db = sqlite3.connect(os.path.join(root, 'xi.sqlite'))
    ids = [row[0] for row in db.execute(
        'SELECT itemId FROM item_equipment JOIN item_usable USING (itemId) '
        'WHERE maxCharges > 0 ORDER BY itemId')]
    out = os.path.join(root, 'modules', 'custom', 'lua',
                       'hardcore_enchanted_gear.lua')
    with open(out, 'w', encoding='utf-8', newline='\n') as f:
        f.write('-- Made by 3ds/make_enchanted_gear.py from the card\'s '
                'database.\nreturn {\n')
        for start in range(0, len(ids), 10):
            f.write('    ' + ', '.join(str(i) for i in ids[start:start + 10])
                    + ',\n')
        f.write('}\n')
    print(f'{len(ids)} pieces of gear with an enchantment')


if __name__ == '__main__':
    main()
