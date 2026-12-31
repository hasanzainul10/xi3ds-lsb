import mariadb

# XI: Forever Offline, PS2 door (from Project Crystal's 067 of the same name): the client version and expansions
# the PlayOnline lobby stores with a session. The map and search servers read them to tell an older client
# (the 2010 PS2 build) from today's. A session xi_connect writes leaves both empty.


def migration_name():
    return "Adding client_version and client_expansions to accounts_sessions"


def check_preconditions(cur):
    return


def needs_to_run(cur):
    cur.execute("SHOW COLUMNS FROM accounts_sessions LIKE 'client_version'")
    if not cur.fetchone():
        return True
    return False


def migrate(cur, db):
    try:
        cur.execute("ALTER TABLE accounts_sessions \
                ADD COLUMN IF NOT EXISTS `client_version` varchar(16) NOT NULL DEFAULT '' AFTER `version_mismatch`, \
                ADD COLUMN IF NOT EXISTS `client_expansions` int(10) unsigned NOT NULL DEFAULT '0' AFTER `client_version`;")
        db.commit()
    except mariadb.Error as err:
        print("Something went wrong: {}".format(err))
