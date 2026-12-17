"""Lists what changed in LSB that the 3DS side has to follow.

Reads the ledger in 3ds/PORTING.md. For each row, it shows the LSB commits
since the row's commit that touch its LSB sources. Then it lists the LSB
files this branch edits that upstream changed too: those need a careful
merge even when no row names them.

  python3 3ds/check_upstream.py origin/base
"""

import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def git(*args):
    """Output of a git command in the repository, as lines."""
    out = subprocess.run(['git', *args], cwd=ROOT, check=True,
                         capture_output=True, text=True).stdout
    return [line for line in out.splitlines() if line]


def ledger():
    """(piece, LSB sources, commit) of each row of PORTING.md's table."""
    rows = []
    with open(os.path.join(ROOT, '3ds', 'PORTING.md'),
              encoding='utf-8') as f:
        for line in f:
            cells = [c.strip() for c in line.strip().strip('|').split('|')]
            if len(cells) != 4 or not re.fullmatch(r'[0-9a-f]{7,40}',
                                                   cells[3]):
                continue
            rows.append((cells[0], re.findall(r'`([^`]+)`', cells[2]),
                         cells[3]))
    return rows


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    ref = sys.argv[1]

    stale = 0
    for piece, sources, commit in ledger():
        log = git('log', '--oneline', '--no-merges', f'{commit}..{ref}',
                  '--', *sources)
        if log:
            stale += 1
            print(f'{piece}: {len(log)} LSB commits since {commit}')
            for entry in log[:10]:
                print('    ' + entry)
            if len(log) > 10:
                print(f'    ... and {len(log) - 10} more')

    # The files this branch edits that exist in LSB, against where it
    # left LSB.
    base = git('merge-base', 'HEAD', ref)[0]
    edited = set(git('diff', '--name-only', '--diff-filter=M', base, 'HEAD'))
    both = [p for p in git('diff', '--name-only', base, ref) if p in edited]
    if both:
        print(f'\nEdited here and changed in LSB since {base[:10]}:')
        for path in both:
            print('    ' + path)

    print(f'\n{stale} ledger rows to re-read, {len(both)} edited files '
          'to merge with care')


if __name__ == '__main__':
    main()
