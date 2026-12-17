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
The bundle also holds two files of its own. xi.bundle.files lists every
path, one a line, so the server finds its start scripts without walking the
card's folders (luautils.cpp). xi.bundle.stamp is a hash of every path and
its bytes: the server keys the bytecode it keeps of each script on it
(3ds/xilocal/bytecode.cpp).

  python3 make_bundle.py /w/card/xiserver
"""

import hashlib
import os
import struct
import sys

FOLDERS = ('scripts', 'modules', 'settings')
STAMP = 'xi.bundle.stamp'
LIST = 'xi.bundle.files'


def fnv1a64(text):
    """The FNV-1a 64-bit hash of a path, as bundle.c computes it."""
    h = 0xcbf29ce484222325
    for byte in text.encode('utf-8'):
        h ^= byte
        h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return h


def read_scripts(root):
    """(hash, path, bytes) for every Lua file of FOLDERS under root."""
    files = []
    for folder in FOLDERS:
        for base, _, names in os.walk(os.path.join(root, folder)):
            for name in names:
                if name.endswith('.lua'):
                    full = os.path.join(base, name)
                    rel = os.path.relpath(full, root).replace(os.sep, '/')
                    with open(full, 'rb') as f:
                        files.append((fnv1a64(rel), rel, f.read()))
    return files


def own_files(files):
    """The stamp and the path list, as (hash, path, bytes)."""
    stamp = hashlib.sha256()
    paths = []
    for _, rel, data in sorted(files, key=lambda f: f[1]):
        stamp.update(rel.encode('utf-8') + b'\0' + data + b'\0')
        paths.append(rel)
    listing = ''.join(p + '\n' for p in paths).encode('utf-8')
    return [(fnv1a64(STAMP), STAMP, stamp.hexdigest().encode('ascii')),
            (fnv1a64(LIST), LIST, listing)]


def main():
    """Writes xi.bundle into the card folder named on the command line."""
    root = sys.argv[1]
    files = read_scripts(root)
    files += own_files(files)
    files.sort()
    hashes = [f[0] for f in files]
    if len(set(hashes)) != len(hashes):
        sys.exit('two paths share a hash: rename one')

    header = 8 + 16 * len(files)
    entries, offset = [], header
    for h, _, data in files:
        entries.append(struct.pack('<QII', h, offset, len(data)))
        offset += len(data)

    out = os.path.join(root, 'xi.bundle')
    with open(out, 'wb') as f:
        f.write(b'XIB1' + struct.pack('<I', len(files)))
        f.write(b''.join(entries))
        f.write(b''.join(data for _, _, data in files))
    print(f'{len(files)} files, {offset >> 20} MB in {out}')


if __name__ == '__main__':
    main()
