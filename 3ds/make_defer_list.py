"""Writes scripts/deferred_globals.lua into a card folder.

The map server runs all 268 scripts/globals files at start. Many read zone
ID tables while they load, and on the 3DS that took about 40 s. The lite
server runs a listed file the first time a script reads one of the xi
tables it fills (luautils.cpp, xiLiteDeferGlobal).

A file is listed when every top-level statement is a local, a require, or
an assignment into an xi table the file creates itself
("xi.name = xi.name or {}"). A table is kept off the list if any file that
is not listed creates or fills it, as that file would make the table
before the listed ones run. The folders in START_DIRS always run at start
(luautils.cpp, globalScriptDirs), so their tables are kept too.

Modules load after the globals and patch their tables, for instance
xi.spells.enhancing.spellPTable, which only exists once that file ran. So
a table is also kept if a Lua module in the card's module list (the second
argument, under modules/) reads it outside a function, or names it in a
string such as an override's path.

  python3 make_defer_list.py /w/card/xiserver init_3ds.txt
"""

import os
import re
import sys

TOKEN = re.compile(
    r'''
    (?P<comment>--\[(?P<eq>=*)\[.*?\](?P=eq)\]|--[^\n]*)
  | (?P<lstr>\[(?P<eq2>=*)\[.*?\](?P=eq2)\])
  | (?P<str>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')
  | (?P<name>[A-Za-z_]\w*)
  | (?P<num>0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][+-]?\d+)?)
  | (?P<op>\.\.\.|\.\.|==|~=|<=|>=|::|[-+*/%^#<>=(){}\[\];:,.])
  | (?P<nl>\n)
  | (?P<ws>[ \t\r]+)
''', re.S | re.X)

START_DIRS = ('enum', 'utils', 'data', 'combat')

# Tokens after which a line at column 0 still continues the statement.
CONTINUES = {'=', ',', '..', 'and', 'or', '(', '{', '+', '-', '*', '/'}
OPENS = {'function', 'repeat', 'if', 'for', 'while', '(', '{', '['}
CLOSES = {'end', 'until', ')', '}', ']'}


def statements(text):
    """Yields the tokens of each top-level statement of a Lua file.

    A statement starts at column 0 outside any block, unless the line before
    ends in an operator. LSB's formatter keeps nested code indented.
    """
    depth = 0
    tokens = []
    prev = None
    # The "do" of a for or while loop opens no block of its own.
    loop_header = False
    for match in TOKEN.finditer(text):
        kind = match.lastgroup
        if kind in ('comment', 'ws', 'nl'):
            continue
        token = match.group()
        if kind in ('str', 'lstr'):
            token = '<str>'
        start = match.start()
        at_col0 = start == 0 or text[start - 1] == '\n'
        if depth == 0 and at_col0 and tokens and prev not in CONTINUES:
            yield tokens
            tokens = []
        if kind == 'name' and token == 'do':
            if loop_header:
                loop_header = False
            else:
                depth += 1
        elif kind not in ('str', 'lstr'):
            if token in ('for', 'while'):
                loop_header = True
            if token in OPENS:
                depth += 1
            elif token in CLOSES:
                depth -= 1
        tokens.append(token)
        prev = token
    if depth != 0:
        raise ValueError(f'blocks do not close (depth {depth})')
    if tokens:
        yield tokens


def classify(tokens):
    """Returns (kind, table) for one statement: own, fill, plain or other."""
    if tokens[0] in ('local', 'require'):
        return 'plain', None
    if tokens[:5] == ['xi', '=', 'xi', 'or', '{']:
        return 'plain', None
    if tokens[0] == 'function' and tokens[1:3] == ['xi', '.']:
        return 'fill', tokens[3]
    if tokens[:2] == ['xi', '.'] and len(tokens) > 3:
        table = tokens[2]
        if tokens[3] == '=':
            if tokens[4:7] == ['xi', '.', table]:
                return 'own', table
            return 'other', table
        if tokens[3] in ('.', '[') and '=' in tokens:
            if '(' not in tokens[3:tokens.index('=')]:
                return 'fill', table
    return 'other', None


def scan(root):
    """Returns {file: (tables it creates, tables it fills, deferrable)}."""
    files = {}
    base = os.path.join(root, 'scripts', 'globals')
    for folder, _, names in os.walk(base):
        for name in sorted(names):
            if not name.endswith('.lua'):
                continue
            path = os.path.join(folder, name)
            rel = os.path.relpath(path, root).replace(os.sep, '/')
            with open(path, encoding='utf-8', errors='replace') as f:
                text = f.read()
            own, fills, ok = set(), set(), True
            try:
                parsed = list(statements(text))
            except ValueError as error:
                print(f'{rel}: {error}, runs at start')
                parsed, ok = [], False
                own = set(re.findall(r'^xi\.(\w+)', text, re.M))
            for tokens in parsed:
                kind, table = classify(tokens)
                if kind == 'own':
                    own.add(table)
                elif kind == 'fill':
                    fills.add(table)
                elif kind == 'other':
                    ok = False
                    if table:
                        own.add(table)
            files[rel] = (own, fills, ok and own and fills <= own)
    return files


def module_files(root, listing):
    """Returns the Lua files the module list names, folders walked."""
    path = os.path.join(root, 'modules', listing)
    if not os.path.exists(path):
        return []
    found = []
    with open(path, encoding='utf-8', errors='replace') as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            entry = os.path.join(root, 'modules', line)
            if os.path.isdir(entry):
                for folder, _, names in os.walk(entry):
                    found += [os.path.join(folder, n) for n in names
                              if n.endswith('.lua')]
            elif entry.endswith('.lua') and os.path.exists(entry):
                found.append(entry)
    return found


def module_tables(root, listing):
    """Returns the xi tables the listed modules touch while they load."""
    tables = set()
    for path in module_files(root, listing):
        with open(path, encoding='utf-8', errors='replace') as f:
            text = f.read()
        tables |= set(re.findall(r'[\'"]xi\.(\w+)', text))
        # Blocks still open, and how many of them are functions.
        stack = []
        functions = 0
        loop_header = False
        names = []
        for match in TOKEN.finditer(text):
            kind = match.lastgroup
            if kind in ('comment', 'ws', 'nl', 'str', 'lstr'):
                continue
            token = match.group()
            names = (names + [token])[-3:]
            if token == 'do':
                if loop_header:
                    loop_header = False
                else:
                    stack.append('do')
            elif token in ('for', 'while'):
                loop_header = True
                stack.append(token)
            elif token in OPENS:
                stack.append(token)
                functions += token == 'function'
            elif token in CLOSES and stack:
                functions -= stack.pop() == 'function'
            if functions == 0 and names[:2] == ['xi', '.'] and \
                    kind == 'name':
                tables.add(token)
    return tables


def start_tables(root):
    """Returns the xi tables that the start folders' files touch."""
    tables = set()
    for sub in START_DIRS:
        for folder, _, names in os.walk(os.path.join(root, 'scripts', sub)):
            for name in names:
                if not name.endswith('.lua'):
                    continue
                path = os.path.join(folder, name)
                with open(path, encoding='utf-8', errors='replace') as f:
                    tables |= set(re.findall(r'^xi\.(\w+)', f.read(), re.M))
    return tables


def main():
    """Writes the list for the card folder given on the command line."""
    root = sys.argv[1]
    listing = sys.argv[2] if len(sys.argv) > 2 else 'init.txt'
    files = scan(root)
    kept = start_tables(root) | module_tables(root, listing)
    for own, fills, ok in files.values():
        if not ok:
            kept |= own | fills
    listed = {rel: sorted(own) for rel, (own, _, ok) in files.items()
              if ok and not own & kept}
    out = os.path.join(root, 'scripts', 'deferred_globals.lua')
    with open(out, 'w', encoding='utf-8', newline='\n') as f:
        f.write('-- Made by 3ds/make_defer_list.py. Global scripts the lite '
                'server runs\n-- the first time one of their xi tables '
                'is read.\nreturn {\n')
        for rel in sorted(listed):
            tables = ', '.join(f"'{t}'" for t in listed[rel])
            f.write(f"    ['{rel}'] = {{ {tables} }},\n")
        f.write('}\n')
    print(f'{len(listed)} of {len(files)} global scripts run on first use')


if __name__ == '__main__':
    main()
