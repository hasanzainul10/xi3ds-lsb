"""Copies a server database from MariaDB into one SQLite file.

The lite server reads SQLite, so a small device needs no database server.
Values come from the running database, where the sql/ files' MySQL
variables are already resolved.

  python3 make_sqlite.py --host database --db xi3ds --out /w/xi.sqlite
"""

import argparse
import datetime
import decimal
import os
import re
import sqlite3

import pymysql

# MySQL compares text without regard to case (utf8mb4_general_ci), and the
# server relies on it, for names above all.
TEXT = 'TEXT COLLATE NOCASE'


def column_type(mysql_type):
    """The SQLite type for a MySQL column type."""
    t = mysql_type.lower()
    if re.match(r'(tiny|small|medium|big)?int\b', t) or t.startswith('bit'):
        return 'INTEGER'
    if re.match(r'(float|double|decimal|real)\b', t):
        return 'REAL'
    if re.match(r'(tiny|medium|long)?blob\b|(var)?binary\b', t):
        return 'BLOB'
    if re.match(r'(date|time|datetime|timestamp|year)\b', t):
        return 'TEXT'
    return TEXT


def default_clause(rest):
    """The DEFAULT part of a column definition, in SQLite's terms."""
    m = re.search(r"DEFAULT\s+('(?:[^']|'')*'|[^\s,]+)", rest, re.I)
    if not m:
        return ''
    value = m.group(1)
    if value.startswith('@'):
        # A session variable from the sql/ files: no real default.
        return ''
    if value.lower() in ('current_timestamp()', 'current_timestamp'):
        return ' DEFAULT CURRENT_TIMESTAMP'
    return ' DEFAULT ' + value


def index_columns(cols):
    """Column list of a KEY clause, without MySQL's prefix lengths."""
    return re.sub(r'`(\w+)`\(\d+\)', r'"\1"', cols).replace('`', '"')


def translate(create):
    """SQLite DDL for one SHOW CREATE TABLE result.

    Returns the CREATE TABLE statement and the CREATE INDEX statements.
    """
    name = re.search(r'CREATE TABLE `(\w+)`', create).group(1)
    columns, constraints, indexes = [], [], []
    auto_column = None
    primary = None
    lines = create.splitlines()[1:]
    for line in lines:
        line = line.strip().rstrip(',')
        m = re.match(r'`(\w+)`\s+(\S+(?:\s+unsigned)?)(.*)', line)
        if m:
            col, mysql_type, rest = m.groups()
            sql = f'"{col}" {column_type(mysql_type)}'
            # MySQL stores the time when NULL is written to a TIMESTAMP NOT
            # NULL column; SQLite would refuse the write.
            if (re.search(r'\bNOT NULL\b', rest, re.I) and
                    not mysql_type.lower().startswith('timestamp')):
                sql += ' NOT NULL'
            sql += default_clause(rest)
            if re.search(r'\bAUTO_INCREMENT\b', rest, re.I):
                auto_column = col
            columns.append([col, sql])
            continue
        m = re.match(r'PRIMARY KEY \((.*)\)', line)
        if m:
            primary = index_columns(m.group(1))
            continue
        m = re.match(r'(UNIQUE )?KEY `(\w+)` \((.*)\)', line)
        if m:
            unique, key, cols = m.groups()
            indexes.append(
                f'CREATE {"UNIQUE " if unique else ""}INDEX "{name}_{key}" '
                f'ON "{name}" ({index_columns(cols)})')
    if primary:
        if (auto_column and primary == f'"{auto_column}"'):
            for entry in columns:
                if entry[0] == auto_column:
                    entry[1] = (f'"{auto_column}" INTEGER PRIMARY KEY '
                                'AUTOINCREMENT')
        else:
            constraints.append(f'PRIMARY KEY ({primary})')
    body = ',\n  '.join([c[1] for c in columns] + constraints)
    return f'CREATE TABLE "{name}" (\n  {body}\n)', indexes


def sqlite_value(value):
    """A MariaDB value as SQLite stores it."""
    if isinstance(value, datetime.datetime):
        return value.strftime('%Y-%m-%d %H:%M:%S')
    if isinstance(value, datetime.date):
        return value.strftime('%Y-%m-%d')
    if isinstance(value, datetime.timedelta):
        total = int(value.total_seconds())
        return f'{total // 3600:02}:{total % 3600 // 60:02}:{total % 60:02}'
    if isinstance(value, decimal.Decimal):
        return float(value)
    if isinstance(value, set):
        return ','.join(sorted(value))
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--host', default='database')
    parser.add_argument('--port', type=int, default=3306)
    parser.add_argument('--user', default='xiadmin')
    parser.add_argument('--password', default='password')
    parser.add_argument('--db', default='xidb')
    parser.add_argument('--out', required=True)
    args = parser.parse_args()

    src = pymysql.connect(host=args.host, port=args.port, user=args.user,
                          password=args.password, database=args.db,
                          charset='utf8mb4')
    if os.path.exists(args.out):
        os.remove(args.out)
    dst = sqlite3.connect(args.out)
    dst.execute('PRAGMA journal_mode = OFF')
    dst.execute('PRAGMA synchronous = OFF')

    cur = src.cursor()
    cur.execute('SHOW FULL TABLES WHERE Table_type = "BASE TABLE"')
    tables = [row[0] for row in cur.fetchall()]
    rows_total = 0
    for table in tables:
        cur.execute(f'SHOW CREATE TABLE `{table}`')
        table_sql, index_sql = translate(cur.fetchone()[1])
        dst.execute(table_sql)
        cur.execute(f'SELECT * FROM `{table}`')
        width = len(cur.description)
        insert = (f'INSERT INTO "{table}" VALUES '
                  f'({", ".join("?" * width)})')
        while True:
            rows = cur.fetchmany(5000)
            if not rows:
                break
            dst.executemany(insert, [[sqlite_value(v) for v in row]
                                     for row in rows])
            rows_total += len(rows)
        for statement in index_sql:
            dst.execute(statement)
    triggers = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            'sqlite_triggers.sql')
    with open(triggers, encoding='utf-8') as f:
        dst.executescript(f.read())
    dst.commit()
    dst.execute('VACUUM')
    dst.execute('PRAGMA journal_mode = WAL')
    dst.close()
    size = os.path.getsize(args.out) >> 20
    print(f'{len(tables)} tables, {rows_total} rows, {size} MB')


if __name__ == '__main__':
    main()
