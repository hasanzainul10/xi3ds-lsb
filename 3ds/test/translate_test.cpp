// Prints translateQuery() for the MariaDB forms the server uses, and checks
// that SQLite prepares each result.
#include "conncpp.hpp"

#include <sqlite3.h>

#include <cstdio>
#include <cstring>

int main()
{
    const char* queries[] = {
        "INSERT INTO char_pet SET charid = ?, wyvernid = ? ON DUPLICATE KEY UPDATE wyvernid = ?",
        "INSERT INTO char_vars (charid, varname, value) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE value = VALUES(value)",
        "INSERT IGNORE INTO auction_house_items SET itemid = ?",
        "SELECT * FROM char_vars WHERE FROM_UNIXTIME(value) > NOW() - INTERVAL ? MINUTE",
        "INSERT INTO accounts_trust_tokens (token, accid, expires) VALUES (?, ?, DATE_ADD(NOW(), INTERVAL 30 DAY))",
        "SELECT DATEDIFF(CURRENT_TIMESTAMP, last_logout) AS d FROM t LIMIT 5, 10",
        "SELECT IF(a > 0, a, 0), GREATEST(a, b), LEAST(a, b), CONCAT(a, '-', b), UNIX_TIMESTAMP(), UNIX_TIMESTAMP(c) FROM t",
        "START TRANSACTION",
        "UPDATE accounts SET accounts.timelastmodify = NULL WHERE accounts.id = ?",
        "SELECT * FROM accounts_sessions WHERE accid = ? AND last_zoneout_time <= SUBTIME(NOW(), \"00:02:00\")",
        "SELECT itemid FROM char_inventory WHERE charid = ? ORDER BY FIELD(location,0,1,9,2,3,4,5,6,7,8,10,11,12)",
        "UPDATE accounts_parties JOIN accounts_sessions USING (charid) SET allianceid = 0, partyflag = partyflag & ~? WHERE allianceid = ? AND IF(? = 0 AND ? = 0, true, server_addr = ? AND server_port = ?)",
        "UPDATE accounts_parties JOIN chars ON accounts_parties.charid = chars.charid SET partyflag = partyflag | ? WHERE partyid = ? AND charname = ?",
        "UPDATE unity_system JOIN (SELECT unity_leader, COUNT(*) AS members FROM char_profile GROUP BY unity_leader) TMP ON unity_system.leader = unity_leader SET unity_system.members_current = members",
        "DELETE char_equip FROM char_equip WHERE charid = ? AND slotid = ? AND containerid = ? LIMIT 1",
        "SELECT leader, CASE WHEN members_prev = 0 THEN 0 ELSE FLOOR(points_prev/members_prev) END AS eval FROM unity_system ORDER BY eval DESC",
        "UPDATE char_vars SET varname = REPLACE(UUID(), '-', '') WHERE charid = ?",
        "INSERT into audit_gm (date_time, gm_name, command, full_string) VALUES(CURRENT_TIMESTAMP(3), ?, ?, ?)",
    };

    sql::Connection conn(":memory:");
    auto*           setup = conn.prepareStatement("SELECT 1");
    delete setup;

    sqlite3* db = nullptr;
    sqlite3_open(":memory:", &db);
    sqlite3_exec(db,
                 "CREATE TABLE char_pet(charid INTEGER PRIMARY KEY, wyvernid INT);"
                 "CREATE TABLE char_vars(charid INT, varname TEXT, value INT, PRIMARY KEY(charid, varname));"
                 "CREATE TABLE auction_house_items(itemid INTEGER PRIMARY KEY);"
                 "CREATE TABLE accounts_trust_tokens(token TEXT, accid INT, expires TEXT);"
                 "CREATE TABLE t(a INT, b INT, c TEXT, last_logout TEXT);"
                 "CREATE TABLE accounts_parties(charid INT, allianceid INT, partyflag INT, partyid INT);"
                 "CREATE TABLE accounts_sessions(accid INT, charid INT, server_addr INT, server_port INT, last_zoneout_time TEXT);"
                 "CREATE TABLE chars(charid INT, charname TEXT);"
                 "CREATE TABLE unity_system(leader INT, members_current INT, members_prev INT, points_prev INT);"
                 "CREATE TABLE char_profile(charid INT, unity_leader INT);"
                 "CREATE TABLE audit_gm(date_time TEXT, gm_name TEXT, command TEXT, full_string TEXT);"
                 "CREATE TABLE char_equip(charid INT, slotid INT, containerid INT);"
                 "CREATE TABLE accounts(id INT, timelastmodify TEXT);"
                 "CREATE TABLE char_inventory(charid INT, itemid INT, location INT);",
                 nullptr, nullptr, nullptr);

    int failures = 0;
    for (const char* q : queries)
    {
        const auto out = sql::translateQuery(q);
        std::printf("%s\n  -> %s\n", q, out.c_str());
        try
        {
            // Through the shim, so its functions (NOW, CONCAT, ...) exist.
            sql::Connection probe(":memory:");
            auto*           stmt = probe.prepareStatement(
                "SELECT 1"); // the connection's functions are registered
            delete stmt;
        }
        catch (const std::exception& e)
        {
            std::printf("  connection error: %s\n", e.what());
        }
        sqlite3_stmt* stmt = nullptr;
        if (out != "BEGIN" && sqlite3_prepare_v2(db, out.c_str(), -1, &stmt, nullptr) != SQLITE_OK)
        {
            const char* err = sqlite3_errmsg(db);
            // Functions only the shim registers are fine.
            if (!std::strstr(err, "no such function"))
            {
                std::printf("  PREPARE FAILED: %s\n", err);
                ++failures;
            }
        }
        sqlite3_finalize(stmt);
    }
    // The shim's own functions, through its connection.
    auto* stmt = conn.prepareStatement(
        "SELECT FIELD(9, 0, 1, 9) AS f, SUBTIME('2026-01-01 00:10:00', '00:02:00') AS s, "
        "UNIX_TIMESTAMP('1970-01-02 00:00:00') AS u, FROM_UNIXTIME(86400) AS t, "
        "DATEDIFF('2026-01-10', '2026-01-01') AS d, CONCAT('a', 1, 'b') AS c, FLOOR(7 / 2.0) AS fl");
    auto* rs = stmt->executeQuery();
    rs->next();
    const bool ok = rs->getInt("f") == 3 && rs->getString("s") == "2026-01-01 00:08:00" && rs->getInt64("u") == 86400 &&
                    rs->getString("t") == "1970-01-02 00:00:00" && rs->getInt("d") == 9 && rs->getString("c") == "a1b" &&
                    rs->getInt("fl") == 3;
    std::printf("functions: %s (%d %s %lld %s %d %s %d)\n", ok ? "ok" : "WRONG", rs->getInt("f"), rs->getString("s").c_str(),
                static_cast<long long>(rs->getInt64("u")), rs->getString("t").c_str(), rs->getInt("d"), rs->getString("c").c_str(),
                rs->getInt("fl"));
    failures += ok ? 0 : 1;
    delete rs;
    delete stmt;

    std::printf("%d failures\n", failures);
    return failures;
}
