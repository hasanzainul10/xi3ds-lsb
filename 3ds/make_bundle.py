"""Packs a card folder's Lua files into one bundle, xi.bundle.

On the 3DS each file opened on the SD card costs a fraction of a second, and
the map server reads about 1,600 scripts as it starts. The server opens the
bundle once and reads each script from it (3ds/xiserver/bundle.c).

Layout, little-endian:
  "XIB1", entry count (u32)
  entries, sorted by hash: FNV-1a 64-bit hash of the path (u64),
                           offset (u32), size (u32)
  the files' bytes
Paths are relative to the card folder, with "/" ("scripts/globals/x.lua").

  python3 make_bundle.py /w/card/xiserver
"""

import os
import struct
import sys

FOLDERS = ('scripts', 'modules', 'settings')


def fnv1a64(text):
    """The FNV-1a 64-bit hash of a path, as bundle.c computes it."""
    h = 0xcbf29ce484222325
    for byte in text.encode('utf-8'):
        h ^= byte
        h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return h


def main():
    root = sys.argv[1]
    files = []
    for folder in FOLDERS:
        for base, _, names in os.walk(os.path.join(root, folder)):
            for name in names:
                if name.endswith('.lua'):
                    full = os.path.join(base, name)
                    rel = os.path.relpath(full, root).replace(os.sep, '/')
                    files.append((fnv1a64(rel), rel, full))
    files.sort()
    hashes = [f[0] for f in files]
    if len(set(hashes)) != len(hashes):
        sys.exit('two paths share a hash: rename one')

    header = 8 + 16 * len(files)
    entries, blobs, offset = [], [], header
    for h, _, full in files:
        with open(full, 'rb') as f:
            data = f.read()
        entries.append(struct.pack('<QII', h, offset, len(data)))
        blobs.append(data)
        offset += len(data)

    out = os.path.join(root, 'xi.bundle')
    with open(out, 'wb') as f:
        f.write(b'XIB1' + struct.pack('<I', len(files)))
        f.write(b''.join(entries))
        f.write(b''.join(blobs))
    print(f'{len(files)} files, {offset >> 20} MB in {out}')


if __name__ == '__main__':
    main()
