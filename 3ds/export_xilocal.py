"""Copies xilocal and every archive it needs into one folder for the client.

The client (xi-on-anything, built by its tools/build_3ds.py) links the lite
servers from this folder alone: xilocal.h, the archives under lib/, and
link.txt, the modules' objects, then the archives in the order the link
takes them, then the linker flags xilocal needs. A module registers itself
from a static object that nothing refers to, so from an archive the link
would drop it: its object goes to obj/ and is linked whole. The order and
flags come from xiserver's link in build.ninja, less what only xiserver
uses. The archives and objects lose their debug information
(arm-none-eabi-strip, when it is on the PATH): the client's link does not
need it, and it is most of their size.

  python3 export_xilocal.py /w/build-3ds /w/xilocal-out
"""

import os
import re
import shutil
import subprocess
import sys


def link_line(build_dir):
    """LINK_LIBRARIES and LINK_FLAGS of xiserver.elf in build.ninja."""
    with open(os.path.join(build_dir, 'build.ninja'), encoding='utf-8') as f:
        text = f.read()
    block = re.search(r'^build xiserver/xiserver\.elf:.*?(?=^\S|\Z)', text,
                      re.M | re.S).group(0)
    libs = re.search(r'^  LINK_LIBRARIES = (.*)$', block, re.M).group(1)
    flags = re.search(r'^  LINK_FLAGS = (.*)$', block, re.M).group(1)
    return libs.split(), flags.split()


def module_objects(build_dir, out):
    """The modules' objects that build.ninja builds, copied to obj/ in out."""
    with open(os.path.join(build_dir, 'build.ninja'), encoding='utf-8') as f:
        text = f.read()
    found = []
    for rel in sorted(set(re.findall(
            r'^build (src/map/CMakeFiles/xi_map_lib\.dir/__/__/modules/'
            r'\S+\.o):', text, re.M))):
        name = 'obj/' + rel.split('/modules/', 1)[1]
        os.makedirs(os.path.dirname(os.path.join(out, name)), exist_ok=True)
        shutil.copy(os.path.join(build_dir, rel), os.path.join(out, name))
        found.append(name)
    return found


def main():
    build_dir, out = sys.argv[1], sys.argv[2]
    libs, flags = link_line(build_dir)
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(os.path.join(out, 'lib'))

    objects = module_objects(build_dir, out)
    order = []
    for item in libs:
        if not item.endswith('.a'):
            continue  # -lctru, -lm: the client links its own
        path = item if os.path.isabs(item) else os.path.join(build_dir, item)
        name = os.path.basename(path)
        if name not in os.listdir(os.path.join(out, 'lib')):
            shutil.copy(path, os.path.join(out, 'lib', name))
        order.append('lib/' + name)
    wraps = [f for f in flags if f.startswith('-Wl,--wrap=')]
    strip = shutil.which('arm-none-eabi-strip')
    if strip:
        for name in os.listdir(os.path.join(out, 'lib')):
            subprocess.run([strip, '--strip-debug',
                            os.path.join(out, 'lib', name)], check=True)
        for name in objects:
            subprocess.run([strip, '--strip-debug', os.path.join(out, name)],
                           check=True)

    src = os.path.dirname(os.path.abspath(__file__))
    shutil.copy(os.path.join(src, 'xilocal', 'xilocal.h'), out)
    with open(os.path.join(out, 'link.txt'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(objects + order + wraps) + '\n')
    size = sum(os.path.getsize(os.path.join(out, 'lib', n))
               for n in os.listdir(os.path.join(out, 'lib')))
    print(f'{len(objects)} module objects, {len(order)} archives '
          f'({size >> 20} MB), {len(wraps)} flags in {out}')


if __name__ == '__main__':
    main()
