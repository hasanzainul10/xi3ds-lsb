import mariadb

# XI: Forever Offline, PS2 door: the two tables behind the PlayOnline lobby's API (src/world/lobby_api.h).
# They hold player data, so dbtool never imports sql/accounts_pol.sql or sql/chars_pol.sql over an
# existing database (both are in its protected list); this makes them where they are missing.

TABLES = {
    "accounts_pol": """
        CREATE TABLE IF NOT EXISTS `accounts_pol` (
          `pol_id` bigint(20) unsigned NOT NULL,
          `accid` int(10) unsigned NOT NULL,
          `created` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
          PRIMARY KEY (`pol_id`),
          UNIQUE KEY `accid` (`accid`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci""",
    "chars_pol": """
        CREATE TABLE IF NOT EXISTS `chars_pol` (
          `charid` int(10) unsigned NOT NULL,
          `content_id` int(10) unsigned NOT NULL,
          PRIMARY KEY (`charid`),
          UNIQUE KEY `content_id` (`content_id`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci""",
}


def migration_name():
    return "Adding accounts_pol and chars_pol (PlayOnline accounts and content ids of the PS2 door)"


def check_preconditions(cur):
    return


def _missing(cur):
    missing = []
    for table in TABLES:
        cur.execute("SHOW TABLES LIKE '{}'".format(table))
        if cur.fetchone() is None:
            missing.append(table)
    return missing


def needs_to_run(cur):
    return len(_missing(cur)) > 0


def migrate(cur, db):
    try:
        for table in _missing(cur):
            cur.execute(TABLES[table])
        db.commit()
    except mariadb.Error as err:
        print("Something went wrong: {}".format(err))
