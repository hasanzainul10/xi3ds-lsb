"""Writes data/stamp.txt into a card folder.

The lite server reads hundreds of YAML files at each start, and opening a
file costs the 3DS tens of milliseconds. With a stamp, the server keeps
what each file held in cache/server.pack under the stamp, and later starts
open none of them (src/map/data/yaml/read.h, namespace snapshot).

The stamp is a hash of every file under data/ and modules/, so any change
to them gives a new one. Run this again after changing those files on a
card, or delete data/stamp.txt.

  python3 make_data_stamp.py /w/card/xiserver
"""

import hashlib
import os
import sys

STAMP = os.path.join('data', 'stamp.txt')


def stamp(card):
    """The hash of the card's data and module files, as hex."""
    digest = hashlib.sha256()
    for top in ('data', 'modules'):
        root = os.path.join(card, top)
        for folder, dirs, files in os.walk(root):
            dirs.sort()
            for name in sorted(files):
                path = os.path.join(folder, name)
                rel = os.path.relpath(path, card).replace(os.sep, '/')
                if rel == STAMP.replace(os.sep, '/'):
                    continue
                with open(path, 'rb') as f:
                    body = f.read()
                digest.update(rel.encode('utf-8') + b'\0')
                digest.update(len(body).to_bytes(8, 'little'))
                digest.update(body)
    return digest.hexdigest()


def main():
    """Writes the stamp of the card folder given."""
    if len(sys.argv) != 2:
        sys.exit('usage: make_data_stamp.py <card folder>')
    card = sys.argv[1]
    value = stamp(card)
    with open(os.path.join(card, STAMP), 'w', encoding='ascii',
              newline='\n') as f:
        f.write(value + '\n')
    print('data stamp', value)


if __name__ == '__main__':
    main()
