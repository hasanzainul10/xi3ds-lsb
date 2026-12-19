/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

#include "../lite_prof.h"
#include "conncpp.hpp"

#include <sqlite3.h>

#include <algorithm>
#include <cctype>
#include <cstring>
#include <ctime>
#include <iterator>
#include <mutex>
#include <regex>

#ifdef XI_3DS
#include <unistd.h>
#endif

namespace sql
{

namespace
{

auto lower(std::string s) -> std::string
{
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c)
                   { return static_cast<char>(std::tolower(c)); });
    return s;
}

// "YYYY-MM-DD HH:MM:SS", UTC, as SQLite's CURRENT_TIMESTAMP gives.
auto formatTime(std::time_t t) -> std::string
{
    std::tm tm{};
#ifdef _WIN32
    gmtime_s(&tm, &t);
#else
    gmtime_r(&t, &tm);
#endif
    char buf[32];
    std::strftime(buf, sizeof(buf), "%Y-%m-%d %H:%M:%S", &tm);
    return buf;
}

// Seconds since 1970 for "YYYY-MM-DD[ HH:MM:SS]" in UTC; 0 if it is not one.
auto parseTime(const char* text) -> int64_t
{
    int y = 0, mo = 0, d = 0, h = 0, mi = 0, s = 0;
    if (std::sscanf(text, "%d-%d-%d %d:%d:%d", &y, &mo, &d, &h, &mi, &s) < 3 || y < 1970)
    {
        return 0;
    }

    // Days from civil, after Howard Hinnant's algorithm.
    y -= mo <= 2;
    const int64_t era  = (y >= 0 ? y : y - 399) / 400;
    const int64_t yoe  = y - era * 400;
    const int64_t doy  = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    const int64_t doe  = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    const int64_t days = era * 146097 + doe - 719468;
    return days * 86400 + h * 3600 + mi * 60 + s;
}

void fnNow(sqlite3_context* ctx, int, sqlite3_value**)
{
    const auto now = formatTime(std::time(nullptr));
    sqlite3_result_text(ctx, now.c_str(), -1, SQLITE_TRANSIENT);
}

void fnUnixTimestamp(sqlite3_context* ctx, int argc, sqlite3_value** argv)
{
    if (argc == 0)
    {
        sqlite3_result_int64(ctx, std::time(nullptr));
        return;
    }
    if (sqlite3_value_type(argv[0]) == SQLITE_NULL)
    {
        sqlite3_result_null(ctx);
        return;
    }
    if (sqlite3_value_type(argv[0]) == SQLITE_INTEGER)
    {
        sqlite3_result_int64(ctx, sqlite3_value_int64(argv[0]));
        return;
    }
    const auto* text = reinterpret_cast<const char*>(sqlite3_value_text(argv[0]));
    sqlite3_result_int64(ctx, text ? parseTime(text) : 0);
}

void fnFromUnixtime(sqlite3_context* ctx, int, sqlite3_value** argv)
{
    if (sqlite3_value_type(argv[0]) == SQLITE_NULL)
    {
        sqlite3_result_null(ctx);
        return;
    }
    const auto text = formatTime(static_cast<std::time_t>(sqlite3_value_int64(argv[0])));
    sqlite3_result_text(ctx, text.c_str(), -1, SQLITE_TRANSIENT);
}

// DATEDIFF(a, b): whole days from b to a.
void fnDatediff(sqlite3_context* ctx, int, sqlite3_value** argv)
{
    const auto* a = reinterpret_cast<const char*>(sqlite3_value_text(argv[0]));
    const auto* b = reinterpret_cast<const char*>(sqlite3_value_text(argv[1]));
    if (!a || !b)
    {
        sqlite3_result_null(ctx);
        return;
    }
    sqlite3_result_int64(ctx, parseTime(a) / 86400 - parseTime(b) / 86400);
}

// CONCAT is NULL if any part is, as in MariaDB.
void fnConcat(sqlite3_context* ctx, int argc, sqlite3_value** argv)
{
    std::string out;
    for (int i = 0; i < argc; ++i)
    {
        if (sqlite3_value_type(argv[i]) == SQLITE_NULL)
        {
            sqlite3_result_null(ctx);
            return;
        }
        const auto* text = reinterpret_cast<const char*>(sqlite3_value_text(argv[i]));
        out.append(text, sqlite3_value_bytes(argv[i]));
    }
    sqlite3_result_text(ctx, out.c_str(), static_cast<int>(out.size()), SQLITE_TRANSIENT);
}

// FIELD(x, a, b, ...): the 1-based place of x in the list, 0 if absent.
void fnField(sqlite3_context* ctx, int argc, sqlite3_value** argv)
{
    for (int i = 1; i < argc; ++i)
    {
        if (sqlite3_value_type(argv[0]) != SQLITE_NULL && sqlite3_value_type(argv[i]) != SQLITE_NULL)
        {
            const auto* a = reinterpret_cast<const char*>(sqlite3_value_text(argv[0]));
            const auto* b = reinterpret_cast<const char*>(sqlite3_value_text(argv[i]));
            if (a && b && std::strcmp(a, b) == 0)
            {
                sqlite3_result_int(ctx, i);
                return;
            }
        }
    }
    sqlite3_result_int(ctx, 0);
}

// FIND_IN_SET(x, 'a,b,c'): the 1-based place of x in the list, 0 if absent.
void fnFindInSet(sqlite3_context* ctx, int, sqlite3_value** argv)
{
    const auto* needle = reinterpret_cast<const char*>(sqlite3_value_text(argv[0]));
    const auto* list   = reinterpret_cast<const char*>(sqlite3_value_text(argv[1]));
    if (!needle || !list)
    {
        sqlite3_result_null(ctx);
        return;
    }

    const auto  len   = std::strlen(needle);
    int         index = 1;
    const char* item  = list;
    while (true)
    {
        const char* end = std::strchr(item, ',');
        const auto  n   = end ? static_cast<size_t>(end - item) : std::strlen(item);
        if (n == len && std::strncmp(item, needle, len) == 0)
        {
            sqlite3_result_int(ctx, index);
            return;
        }
        if (!end)
        {
            break;
        }
        item = end + 1;
        ++index;
    }
    sqlite3_result_int(ctx, 0);
}

// SUBTIME(datetime, 'HH:MM:SS')
void fnSubtime(sqlite3_context* ctx, int, sqlite3_value** argv)
{
    const auto* when = reinterpret_cast<const char*>(sqlite3_value_text(argv[0]));
    const auto* span = reinterpret_cast<const char*>(sqlite3_value_text(argv[1]));
    int         h = 0, m = 0, s = 0;
    if (!when || !span || std::sscanf(span, "%d:%d:%d", &h, &m, &s) < 2)
    {
        sqlite3_result_null(ctx);
        return;
    }
    const auto text = formatTime(static_cast<std::time_t>(parseTime(when) - (h * 3600 + m * 60 + s)));
    sqlite3_result_text(ctx, text.c_str(), -1, SQLITE_TRANSIENT);
}

// PASSWORD(x): MariaDB's old hash, which the login server checks a stored
// password against when it is not bcrypt. A database the lite server made
// holds only bcrypt hashes, so this answers what no stored hash equals:
// an unknown name, whose stored hash is "", fails as with MariaDB.
void fnPassword(sqlite3_context* ctx, int, sqlite3_value**)
{
    sqlite3_result_text(ctx, "!", 1, SQLITE_STATIC);
}

void addFunctions(sqlite3* db)
{
    const int flags = SQLITE_UTF8;
    sqlite3_create_function(db, "NOW", 0, flags, nullptr, fnNow, nullptr, nullptr);
    sqlite3_create_function(db, "UNIX_TIMESTAMP", 0, flags, nullptr, fnUnixTimestamp, nullptr, nullptr);
    sqlite3_create_function(db, "UNIX_TIMESTAMP", 1, flags | SQLITE_DETERMINISTIC, nullptr, fnUnixTimestamp, nullptr, nullptr);
    sqlite3_create_function(db, "FROM_UNIXTIME", 1, flags | SQLITE_DETERMINISTIC, nullptr, fnFromUnixtime, nullptr, nullptr);
    sqlite3_create_function(db, "DATEDIFF", 2, flags | SQLITE_DETERMINISTIC, nullptr, fnDatediff, nullptr, nullptr);
    sqlite3_create_function(db, "CONCAT", -1, flags | SQLITE_DETERMINISTIC, nullptr, fnConcat, nullptr, nullptr);
    sqlite3_create_function(db, "FIELD", -1, flags | SQLITE_DETERMINISTIC, nullptr, fnField, nullptr, nullptr);
    sqlite3_create_function(db, "FIND_IN_SET", 2, flags | SQLITE_DETERMINISTIC, nullptr, fnFindInSet, nullptr, nullptr);
    sqlite3_create_function(db, "SUBTIME", 2, flags | SQLITE_DETERMINISTIC, nullptr, fnSubtime, nullptr, nullptr);
    sqlite3_create_function(db, "PASSWORD", 1, flags | SQLITE_DETERMINISTIC, nullptr, fnPassword, nullptr, nullptr);
}

// Indexes the lite server's own queries need and LSB's schema lacks. Loot
// names its items, and each name costs a scan of item_basic without one.
// Cards made before an index was added get it on their next start.
void addIndexes(sqlite3* db)
{
    sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS item_basic_name ON item_basic (name);", nullptr, nullptr, nullptr);
}

auto toInteger(const Value& v) -> int64_t
{
    switch (v.kind)
    {
        case Value::Kind::Integer:
            return v.integer;
        case Value::Kind::Real:
            return static_cast<int64_t>(v.real);
        case Value::Kind::Text:
        case Value::Kind::Blob:
            return std::strtoll(v.bytes.c_str(), nullptr, 10);
        default:
            return 0;
    }
}

auto toReal(const Value& v) -> double
{
    switch (v.kind)
    {
        case Value::Kind::Integer:
            return static_cast<double>(v.integer);
        case Value::Kind::Real:
            return v.real;
        case Value::Kind::Text:
        case Value::Kind::Blob:
            return std::strtod(v.bytes.c_str(), nullptr);
        default:
            return 0.0;
    }
}

auto toText(const Value& v) -> std::string
{
    switch (v.kind)
    {
        case Value::Kind::Integer:
            return std::to_string(v.integer);
        case Value::Kind::Real:
        {
            char buf[64];
            std::snprintf(buf, sizeof(buf), "%.17g", v.real);
            return buf;
        }
        case Value::Kind::Text:
        case Value::Kind::Blob:
            return v.bytes;
        default:
            return {};
    }
}

// Splits at the commas that are not inside brackets or quotes.
auto splitTopLevel(const std::string& s) -> std::vector<std::string>
{
    std::vector<std::string> parts;
    std::string              part;
    int                      depth = 0;
    char                     quote = 0;
    for (const char c : s)
    {
        if (quote)
        {
            quote = c == quote ? 0 : quote;
        }
        else if (c == '\'' || c == '"' || c == '`')
        {
            quote = c;
        }
        else if (c == '(')
        {
            ++depth;
        }
        else if (c == ')')
        {
            --depth;
        }
        else if (c == ',' && depth == 0)
        {
            parts.push_back(part);
            part.clear();
            continue;
        }
        part += c;
    }
    parts.push_back(part);
    return parts;
}

// Position of keyword (" ON ", " WHERE ", ...) outside brackets and quotes,
// ignoring case; npos if there is none.
auto findTopLevel(const std::string& s, const std::string& keyword, std::size_t from = 0) -> std::size_t
{
    const auto key   = lower(keyword);
    int        depth = 0;
    char       quote = 0;
    for (std::size_t i = from; i < s.size(); ++i)
    {
        const char c = s[i];
        if (quote)
        {
            quote = c == quote ? 0 : quote;
            continue;
        }
        if (c == '\'' || c == '"' || c == '`')
        {
            quote = c;
        }
        else if (c == '(')
        {
            ++depth;
        }
        else if (c == ')')
        {
            --depth;
        }
        else if (depth == 0 && lower(s.substr(i, key.size())) == key)
        {
            return i;
        }
    }
    return std::string::npos;
}

auto trimmed(const std::string& s) -> std::string
{
    const auto first = s.find_first_not_of(" \t\r\n");
    const auto last  = s.find_last_not_of(" \t\r\n");
    return first == std::string::npos ? "" : s.substr(first, last - first + 1);
}

// UPDATE t JOIN x USING (c) SET ... WHERE w   -> UPDATE t SET ... FROM x WHERE t.c = x.c AND (w)
// UPDATE t JOIN x [alias] ON cond SET ... WHERE w -> UPDATE t SET ... FROM x [alias] WHERE cond AND (w)
// Qualified targets in SET (t.col = ...) lose the table name, as SQLite wants.
auto rewriteUpdateJoin(const std::string& q) -> std::string
{
    static const std::regex head(R"(^\s*UPDATE\s+`?(\w+)`?\s+(?:INNER\s+)?JOIN\s+)", std::regex::icase);
    std::smatch             h;
    if (!std::regex_search(q, h, head))
    {
        return q;
    }

    const auto table = h[1].str();
    const auto rest  = q.substr(h.length(0));
    const auto set   = findTopLevel(rest, " SET ");
    if (set == std::string::npos)
    {
        return q;
    }
    const auto join  = rest.substr(0, set);
    auto       after = rest.substr(set + 5);

    std::string where;
    if (const auto w = findTopLevel(after, " WHERE "); w != std::string::npos)
    {
        where = after.substr(w + 7);
        after = after.substr(0, w);
    }

    std::string source;
    std::string condition;
    if (const auto u = findTopLevel(join, " USING "); u != std::string::npos)
    {
        source            = trimmed(join.substr(0, u));
        auto columns      = trimmed(join.substr(u + 7));
        columns           = columns.substr(1, columns.size() - 2); // drop the brackets
        const auto other  = source.substr(source.find_last_of(" `") == std::string::npos ? 0 : source.find_last_of(" `") + 1);
        for (const auto& c : splitTopLevel(columns))
        {
            const auto col = trimmed(c);
            condition += (condition.empty() ? "" : " AND ") + table + "." + col + " = " + other + "." + col;
        }
    }
    else if (const auto o = findTopLevel(join, " ON "); o != std::string::npos)
    {
        source    = trimmed(join.substr(0, o));
        condition = trimmed(join.substr(o + 4));
    }
    else
    {
        return q;
    }

    const std::regex qualified("\\b`?" + table + "`?\\.(`?\\w+`?\\s*=)");
    std::string      assigns;
    for (const auto& a : splitTopLevel(after))
    {
        assigns += (assigns.empty() ? "" : ", ") + std::regex_replace(trimmed(a), qualified, "$1", std::regex_constants::format_first_only);
    }

    auto out = "UPDATE " + table + " SET " + assigns + " FROM " + source + " WHERE " + condition;
    if (!where.empty())
    {
        out += " AND (" + where + ")";
    }
    return out;
}

// UPDATE t SET t.a = x WHERE ... -> UPDATE t SET a = x WHERE ...
auto rewriteQualifiedSet(const std::string& q) -> std::string
{
    static const std::regex head(R"(^\s*UPDATE\s+`?(\w+)`?\s+SET\s+)", std::regex::icase);
    std::smatch             h;
    if (!std::regex_search(q, h, head))
    {
        return q;
    }

    const auto       table = h[1].str();
    const auto       start = static_cast<std::size_t>(h.length(0));
    auto             end   = findTopLevel(q, " WHERE ", start);
    const std::regex qualified("(^|,)(\\s*)`?" + table + "`?\\.(`?\\w+`?\\s*=)", std::regex::icase);
    if (end == std::string::npos)
    {
        end = q.size();
    }
    // Only the targets of SET, which follow a comma or the start.
    std::string set;
    for (const auto& a : splitTopLevel(q.substr(start, end - start)))
    {
        set += (set.empty() ? "" : ",") + std::regex_replace(a, qualified, "$1$2$3", std::regex_constants::format_first_only);
    }
    return q.substr(0, start) + set + q.substr(end);
}

// DELETE t FROM t ... -> DELETE FROM t ...; and UPDATE/DELETE ... LIMIT n,
// which the amalgamation cannot parse, limits through rowid instead.
auto rewriteLimitedWrite(const std::string& q) -> std::string
{
    static const std::regex deleteFrom(R"(^\s*DELETE\s+`?(\w+)`?\s+FROM\s+`?(\w+)`?)", std::regex::icase);
    static const std::regex update(R"(^\s*UPDATE\s+`?(\w+)`?\s+SET\s+)", std::regex::icase);
    static const std::regex plainDelete(R"(^\s*DELETE\s+FROM\s+`?(\w+)`?\s+)", std::regex::icase);

    auto        s = std::regex_replace(q, deleteFrom, "DELETE FROM $2", std::regex_constants::format_first_only);
    const auto  l = findTopLevel(s, " LIMIT ");
    std::smatch m;
    if (l == std::string::npos || !(std::regex_search(s, m, update) || std::regex_search(s, m, plainDelete)))
    {
        return s;
    }

    const auto table = m[1].str();
    const auto w     = findTopLevel(s, " WHERE ");
    // The part from WHERE (or ORDER BY) through LIMIT moves into the subquery.
    auto       cut   = w != std::string::npos ? w : findTopLevel(s, " ORDER BY ");
    if (cut == std::string::npos)
    {
        cut = l;
    }
    return s.substr(0, cut) + " WHERE rowid IN (SELECT rowid FROM " + table + s.substr(cut) + ")";
}

// INSERT INTO t SET a = x, b = y [ON ...] -> INSERT INTO t (a, b) VALUES (x, y) [ON ...]
auto rewriteInsertSet(const std::string& q) -> std::string
{
    static const std::regex head(R"(^(\s*INSERT\s+(?:IGNORE\s+)?INTO\s+`?\w+`?)\s+SET\s+)", std::regex::icase);
    static const std::regex onClause(R"(\s+ON\s+DUPLICATE\s+KEY\s+UPDATE\b)", std::regex::icase);
    static const std::regex assignment(R"(^\s*(`?\w+`?)\s*=\s*([\s\S]*?)\s*$)");

    std::smatch h;
    if (!std::regex_search(q, h, head))
    {
        return q;
    }

    auto        rest = q.substr(h.length(0));
    std::string tail;
    std::smatch on;
    if (std::regex_search(rest, on, onClause))
    {
        tail = rest.substr(on.position(0));
        rest = rest.substr(0, on.position(0));
    }

    std::string columns;
    std::string values;
    for (const auto& part : splitTopLevel(rest))
    {
        std::smatch a;
        if (!std::regex_match(part, a, assignment))
        {
            return q;
        }
        columns += (columns.empty() ? "" : ", ") + a[1].str();
        values += (values.empty() ? "" : ", ") + a[2].str();
    }
    return h[1].str() + " (" + columns + ") VALUES (" + values + ")" + tail;
}

} // namespace

auto translateQuery(const std::string& query) -> std::string
{
    static const std::regex upsert(R"(\bON\s+DUPLICATE\s+KEY\s+UPDATE\b)", std::regex::icase);
    static const std::regex values(R"(\bVALUES\s*\(\s*`?(\w+)`?\s*\))", std::regex::icase);
    static const std::regex insertIgnore(R"(\bINSERT\s+IGNORE\b)", std::regex::icase);
    static const std::regex limit(R"(\bLIMIT\s+(\?|\d+)\s*,\s*(\?|\d+))", std::regex::icase);
    static const std::regex insertLimit(R"(^(\s*(?:INSERT|REPLACE)\b[\s\S]*?)\s+LIMIT\s+\d+\s*$)", std::regex::icase);
    static const std::regex startTransaction(R"(^\s*START\s+TRANSACTION\b)", std::regex::icase);
    static const std::regex forUpdate(R"(\s+FOR\s+UPDATE\b)", std::regex::icase);
    static const std::regex nowParens(R"(\bCURRENT_TIMESTAMP\s*\(\s*\d*\s*\))", std::regex::icase);
    static const std::regex ifCall(R"(\bIF\s*\()", std::regex::icase);
    static const std::regex greatest(R"(\bGREATEST\s*\()", std::regex::icase);
    static const std::regex least(R"(\bLEAST\s*\()", std::regex::icase);
    static const std::regex uuidHex(R"(\bREPLACE\s*\(\s*UUID\s*\(\s*\)\s*,\s*'-'\s*,\s*''\s*\))", std::regex::icase);
    static const std::regex dateAdd(R"(\bDATE_(ADD|SUB)\s*\(\s*([^,]+?)\s*,\s*INTERVAL\s+(\?|-?\d+)\s+(SECOND|MINUTE|HOUR|DAY|MONTH|YEAR)\s*\))", std::regex::icase);
    static const std::regex interval(R"(((?:\w+\s*\(\s*\))|CURRENT_TIMESTAMP)\s*([+-])\s*INTERVAL\s+(\?|-?\d+)\s+(SECOND|MINUTE|HOUR|DAY|MONTH|YEAR)\b)", std::regex::icase);

    std::string q = rewriteLimitedWrite(rewriteQualifiedSet(rewriteUpdateJoin(rewriteInsertSet(query))));

    // ON DUPLICATE KEY UPDATE a = VALUES(a) -> ON CONFLICT DO UPDATE SET a = excluded.a
    std::smatch m;
    if (std::regex_search(q, m, upsert))
    {
        const auto head = q.substr(0, m.position(0));
        const auto tail = q.substr(m.position(0) + m.length(0));
        q               = head + "ON CONFLICT DO UPDATE SET" + std::regex_replace(tail, values, "excluded.$1");
    }

    q = std::regex_replace(q, insertIgnore, "INSERT OR IGNORE");
    q = std::regex_replace(q, limit, "LIMIT $2 OFFSET $1");
    // MariaDB takes a LIMIT after an INSERT's values and ignores it.
    q = std::regex_replace(q, insertLimit, "$1");
    q = std::regex_replace(q, startTransaction, "BEGIN");
    q = std::regex_replace(q, forUpdate, "");
    q = std::regex_replace(q, nowParens, "CURRENT_TIMESTAMP");
    q = std::regex_replace(q, ifCall, "IIF(");
    q = std::regex_replace(q, greatest, "MAX(");
    q = std::regex_replace(q, least, "MIN(");
    q = std::regex_replace(q, uuidHex, "lower(hex(randomblob(16)))");

    // DATE_ADD(x, INTERVAL n DAY) and x - INTERVAL n DAY -> DATETIME(x, '+' || n || ' DAYs')
    std::string out;
    auto        begin = std::sregex_iterator(q.begin(), q.end(), dateAdd);
    auto        last  = q.cbegin();
    for (auto it = begin; it != std::sregex_iterator(); ++it)
    {
        const auto& d = *it;
        out.append(last, q.cbegin() + d.position(0));
        const auto sign = lower(d[1].str()) == "add" ? "+" : "-";
        out += "DATETIME(" + d[2].str() + ", '" + sign + "' || " + d[3].str() + " || ' " + d[4].str() + "s')";
        last = q.cbegin() + d.position(0) + d.length(0);
    }
    out.append(last, q.cend());
    q = std::regex_replace(out, interval, "DATETIME($1, '$2' || $3 || ' $4s')");

    return q;
}

ResultSetMetaData::ResultSetMetaData(const std::vector<std::string>& labels)
: labels_(labels)
{
}

auto ResultSetMetaData::getColumnCount() const -> uint32_t
{
    return static_cast<uint32_t>(labels_.size());
}

auto ResultSetMetaData::getColumnLabel(const uint32_t column) const -> std::string
{
    if (column == 0 || column > labels_.size())
    {
        throw SQLException("column index out of range: " + std::to_string(column));
    }
    return labels_[column - 1];
}

auto ResultSetMetaData::getColumnName(const uint32_t column) const -> std::string
{
    return getColumnLabel(column);
}

ResultSet::ResultSet(std::vector<std::string> labels, std::vector<std::vector<Value>> rows)
: labels_(std::move(labels))
, rows_(std::move(rows))
{
    // The first of two columns with one name wins, as in the connector.
    for (std::size_t i = 0; i < labels_.size(); ++i)
    {
        index_.emplace(labels_[i], i);
        index_.emplace(lower(labels_[i]), i);
    }
}

auto ResultSet::next() -> bool
{
    if (row_ < rows_.size())
    {
        ++row_;
        return true;
    }
    return false;
}

auto ResultSet::rowsCount() const -> std::size_t
{
    return rows_.size();
}

auto ResultSet::getMetaData() const -> ResultSetMetaData*
{
    return new ResultSetMetaData(labels_);
}

auto ResultSet::value(const char* column) const -> const Value&
{
    if (row_ == 0 || row_ > rows_.size())
    {
        throw SQLException("no current row");
    }
    auto it = index_.find(column);
    if (it == index_.end())
    {
        it = index_.find(lower(column));
    }
    if (it == index_.end())
    {
        throw SQLException(std::string("unknown column: ") + column);
    }
    return rows_[row_ - 1][it->second];
}

auto ResultSet::isNull(const char* column) const -> bool
{
    return value(column).kind == Value::Kind::Null;
}

auto ResultSet::getInt(const char* column) const -> int32_t
{
    return static_cast<int32_t>(toInteger(value(column)));
}

auto ResultSet::getUInt(const char* column) const -> uint32_t
{
    return static_cast<uint32_t>(toInteger(value(column)));
}

auto ResultSet::getInt64(const char* column) const -> int64_t
{
    return toInteger(value(column));
}

auto ResultSet::getUInt64(const char* column) const -> uint64_t
{
    return static_cast<uint64_t>(toInteger(value(column)));
}

auto ResultSet::getShort(const char* column) const -> int16_t
{
    return static_cast<int16_t>(toInteger(value(column)));
}

auto ResultSet::getByte(const char* column) const -> int8_t
{
    return static_cast<int8_t>(toInteger(value(column)));
}

auto ResultSet::getBoolean(const char* column) const -> bool
{
    return toInteger(value(column)) != 0;
}

auto ResultSet::getDouble(const char* column) const -> double
{
    return toReal(value(column));
}

auto ResultSet::getFloat(const char* column) const -> float
{
    return static_cast<float>(toReal(value(column)));
}

auto ResultSet::getString(const char* column) const -> std::string
{
    return toText(value(column));
}

namespace
{

// Modules make their own tables and columns in MariaDB's words at start.
// make_sqlite.py has made them already, so when the table or column is
// there the statement does nothing.
auto schemaThere(sqlite3* db, const std::string& query) -> bool
{
    static const std::regex createTable(R"(^\s*CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+`?(\w+)`?)", std::regex::icase);
    static const std::regex addColumn(R"(^\s*ALTER\s+TABLE\s+`?(\w+)`?\s+ADD\s+(?:COLUMN\s+)?IF\s+NOT\s+EXISTS\s+`?(\w+)`?)", std::regex::icase);

    std::smatch m;
    std::string sql;
    if (std::regex_search(query, m, createTable))
    {
        sql = "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?1";
    }
    else if (std::regex_search(query, m, addColumn))
    {
        sql = "SELECT 1 FROM pragma_table_info(?1) WHERE name = ?2";
    }
    else
    {
        return false;
    }

    sqlite3_stmt* stmt = nullptr;
    if (sqlite3_prepare_v2(db, sql.c_str(), -1, &stmt, nullptr) != SQLITE_OK)
    {
        return false;
    }
    const auto table  = m[1].str();
    const auto column = m.size() > 2 ? m[2].str() : std::string();
    sqlite3_bind_text(stmt, 1, table.c_str(), -1, SQLITE_TRANSIENT);
    if (!column.empty())
    {
        sqlite3_bind_text(stmt, 2, column.c_str(), -1, SQLITE_TRANSIENT);
    }
    const bool there = sqlite3_step(stmt) == SQLITE_ROW;
    sqlite3_finalize(stmt);
    return there;
}

} // namespace

PreparedStatement::PreparedStatement(sqlite3* db, const std::string& query)
: db_(db)
, query_(schemaThere(db, query) ? std::string("SELECT 1 WHERE 0") : translateQuery(query))
{
    if (sqlite3_prepare_v2(db_, query_.c_str(), -1, &stmt_, nullptr) != SQLITE_OK)
    {
        throw SQLException(std::string(sqlite3_errmsg(db_)) + " in: " + query_);
    }
    params_.resize(static_cast<std::size_t>(sqlite3_bind_parameter_count(stmt_)));
}

PreparedStatement::~PreparedStatement()
{
    sqlite3_finalize(stmt_);
}

void PreparedStatement::bind(const int32_t index, Value value)
{
    if (index < 1 || static_cast<std::size_t>(index) > params_.size())
    {
        throw SQLException("parameter index out of range: " + std::to_string(index) + " in: " + query_);
    }
    params_[index - 1] = std::move(value);
}

void PreparedStatement::setInt(const int32_t index, const int64_t value)
{
    bind(index, Value{ Value::Kind::Integer, value });
}

void PreparedStatement::setUInt(const int32_t index, const int64_t value)
{
    bind(index, Value{ Value::Kind::Integer, value });
}

void PreparedStatement::setShort(const int32_t index, const int64_t value)
{
    bind(index, Value{ Value::Kind::Integer, value });
}

void PreparedStatement::setByte(const int32_t index, const int64_t value)
{
    bind(index, Value{ Value::Kind::Integer, value });
}

void PreparedStatement::setBoolean(const int32_t index, const bool value)
{
    bind(index, Value{ Value::Kind::Integer, value ? 1 : 0 });
}

void PreparedStatement::setDouble(const int32_t index, const double value)
{
    bind(index, Value{ Value::Kind::Real, 0, value });
}

void PreparedStatement::setFloat(const int32_t index, const double value)
{
    bind(index, Value{ Value::Kind::Real, 0, value });
}

void PreparedStatement::setString(const int32_t index, const std::string& value)
{
    bind(index, Value{ Value::Kind::Text, 0, 0.0, value });
}

void PreparedStatement::setBlob(const int32_t index, std::istream* stream)
{
    std::string bytes((std::istreambuf_iterator<char>(*stream)), std::istreambuf_iterator<char>());
    bind(index, Value{ Value::Kind::Blob, 0, 0.0, std::move(bytes) });
}

void PreparedStatement::run(std::vector<std::string>* labels, std::vector<std::vector<Value>>* rows)
{
#ifdef XI_LITE
    const auto timerStart = std::chrono::steady_clock::now();
    struct Done
    {
        std::chrono::steady_clock::time_point start;
        const std::string&                    sql;
        ~Done()
        {
            const auto us = std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - start).count();
            liteprof::sqlCount++;
            liteprof::sqlMicros += static_cast<uint64_t>(us);
            if (us >= 100000)
            {
                liteprof::note("slow " + std::to_string(us / 1000) + "ms sql " + sql.substr(0, 160));
            }
        }
    } done{ timerStart, query_ };
#endif
    sqlite3_reset(stmt_);
    sqlite3_clear_bindings(stmt_);
    for (std::size_t i = 0; i < params_.size(); ++i)
    {
        const auto& p   = params_[i];
        const int   pos = static_cast<int>(i + 1);
        switch (p.kind)
        {
            case Value::Kind::Integer:
                sqlite3_bind_int64(stmt_, pos, p.integer);
                break;
            case Value::Kind::Real:
                sqlite3_bind_double(stmt_, pos, p.real);
                break;
            case Value::Kind::Text:
                sqlite3_bind_text(stmt_, pos, p.bytes.data(), static_cast<int>(p.bytes.size()), SQLITE_STATIC);
                break;
            case Value::Kind::Blob:
                sqlite3_bind_blob(stmt_, pos, p.bytes.data(), static_cast<int>(p.bytes.size()), SQLITE_STATIC);
                break;
            default:
                sqlite3_bind_null(stmt_, pos);
                break;
        }
    }

    const int columns = sqlite3_column_count(stmt_);
    if (labels)
    {
        for (int c = 0; c < columns; ++c)
        {
            labels->emplace_back(sqlite3_column_name(stmt_, c));
        }
    }

    int rc = 0;
    while ((rc = sqlite3_step(stmt_)) == SQLITE_ROW)
    {
        if (!rows)
        {
            continue;
        }
        std::vector<Value> row(static_cast<std::size_t>(columns));
        for (int c = 0; c < columns; ++c)
        {
            auto& v = row[c];
            switch (sqlite3_column_type(stmt_, c))
            {
                case SQLITE_INTEGER:
                    v.kind    = Value::Kind::Integer;
                    v.integer = sqlite3_column_int64(stmt_, c);
                    break;
                case SQLITE_FLOAT:
                    v.kind = Value::Kind::Real;
                    v.real = sqlite3_column_double(stmt_, c);
                    break;
                case SQLITE_TEXT:
                    v.kind = Value::Kind::Text;
                    v.bytes.assign(reinterpret_cast<const char*>(sqlite3_column_text(stmt_, c)), sqlite3_column_bytes(stmt_, c));
                    break;
                case SQLITE_BLOB:
                {
                    v.kind          = Value::Kind::Blob;
                    const auto* ptr = static_cast<const char*>(sqlite3_column_blob(stmt_, c));
                    v.bytes.assign(ptr ? ptr : "", sqlite3_column_bytes(stmt_, c));
                    break;
                }
                default:
                    break;
            }
        }
        rows->push_back(std::move(row));
    }

    if (rc != SQLITE_DONE)
    {
        const std::string error = sqlite3_errmsg(db_);
        sqlite3_reset(stmt_);
        throw SQLException(error + " in: " + query_);
    }
    sqlite3_reset(stmt_);
}

auto PreparedStatement::parameterCount() const -> std::size_t
{
    return params_.size();
}

auto PreparedStatement::rowsChanged() const -> int32_t
{
    return sqlite3_changes(db_);
}

auto PreparedStatement::executeQuery() -> ResultSet*
{
    std::vector<std::string>        labels;
    std::vector<std::vector<Value>> rows;
    run(&labels, &rows);
    return new ResultSet(std::move(labels), std::move(rows));
}

auto PreparedStatement::executeUpdate() -> int32_t
{
    run(nullptr, nullptr);
    return sqlite3_changes(db_);
}

auto DatabaseMetaData::getDatabaseProductName() const -> std::string
{
    return "SQLite";
}

auto DatabaseMetaData::getDatabaseProductVersion() const -> std::string
{
    return sqlite3_libversion();
}

auto DatabaseMetaData::getDriverName() const -> std::string
{
    return "xi sqlite shim";
}

auto DatabaseMetaData::getDriverVersion() const -> std::string
{
    return sqlite3_libversion();
}

#ifdef XI_3DS
namespace
{
// On the 3DS every server runs in one process. They share one handle, which
// SQLITE_THREADSAFE=1 serializes, and EXCLUSIVE locking keeps WAL's index in
// memory, as the 3DS has no mmap.
struct Shared
{
    std::mutex mutex;
    sqlite3*   db    = nullptr;
    int        users = 0;
};

auto shared() -> Shared&
{
    static Shared s;
    return s;
}

// SQLite makes a relative name absolute with the working directory, which
// on the 3DS starts with a device ("sdmc:/3ds/..."), and its path code
// cannot take that. A path from "/" is on the default device, the SD card.
auto absolutePath(const std::string& path) -> std::string
{
    if (path.empty() || path[0] == '/' || path.find(':') != std::string::npos)
    {
        return path;
    }
    char cwd[512];
    if (!getcwd(cwd, sizeof(cwd)))
    {
        return path;
    }
    std::string dir = cwd;
    if (const auto colon = dir.find(':'); colon != std::string::npos)
    {
        dir = dir.substr(colon + 1);
    }
    if (dir.empty() || dir.back() != '/')
    {
        dir += '/';
    }
    return dir + path;
}
} // namespace

Connection::Connection(const std::string& path)
: path_(path)
{
    auto&                 s = shared();
    const std::lock_guard lock(s.mutex);
    if (!s.db)
    {
        // One process holds the file, so it needs no file locks, which the
        // 3DS does not have: SQLite's "unix-none" layer takes none.
        if (sqlite3_open_v2(absolutePath(path).c_str(), &s.db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, "unix-none") != SQLITE_OK)
        {
            const std::string error = s.db ? std::string(sqlite3_errmsg(s.db)) + " (errno " + std::to_string(sqlite3_system_errno(s.db)) + ")" : "out of memory";
            sqlite3_close(s.db);
            s.db = nullptr;
            throw SQLException("cannot open " + path + ": " + error);
        }
        sqlite3_busy_timeout(s.db, 5000);
        sqlite3_exec(s.db, "PRAGMA locking_mode = EXCLUSIVE; PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;", nullptr, nullptr, nullptr);
        addFunctions(s.db);
        addIndexes(s.db);
    }
    ++s.users;
    db_ = s.db;
}

Connection::~Connection()
{
    auto&                 s = shared();
    const std::lock_guard lock(s.mutex);
    if (--s.users == 0)
    {
        sqlite3_close_v2(s.db);
        s.db = nullptr;
    }
}
#else
Connection::Connection(const std::string& path)
: path_(path)
{
    if (sqlite3_open_v2(path.c_str(), &db_, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nullptr) != SQLITE_OK)
    {
        const std::string error = db_ ? sqlite3_errmsg(db_) : "out of memory";
        sqlite3_close(db_);
        db_ = nullptr;
        throw SQLException("cannot open " + path + ": " + error);
    }

    // Several servers share the file; WAL lets one write while others read.
    sqlite3_busy_timeout(db_, 5000);
    sqlite3_exec(db_, "PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;", nullptr, nullptr, nullptr);
    addFunctions(db_);
    addIndexes(db_);
}

Connection::~Connection()
{
    sqlite3_close_v2(db_);
}
#endif

auto Connection::prepareStatement(const char* query) -> PreparedStatement*
{
    return new PreparedStatement(db_, query);
}

auto Connection::getSchema() const -> std::string
{
    return path_;
}

auto Connection::getMetaData() const -> DatabaseMetaData*
{
    return new DatabaseMetaData();
}

namespace mariadb
{

auto Driver::connect(const char* url, const char*, const char*) -> Connection*
{
    std::string path = url;
    if (const auto slash = path.find('/', path.find("://") == std::string::npos ? 0 : path.find("://") + 3); slash != std::string::npos)
    {
        path = path.substr(slash + 1);
    }
    return new Connection(path);
}

auto get_driver_instance() -> Driver*
{
    static Driver driver;
    return &driver;
}

} // namespace mariadb

} // namespace sql
