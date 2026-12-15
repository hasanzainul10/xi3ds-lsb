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

// The part of MariaDB Connector/C++ that common/database.h uses, over
// SQLite. The XI_SQLITE build puts this header in place of the connector's,
// so the lite server needs no database server.
//
// Queries are written for MariaDB. PreparedStatement rewrites the few forms
// SQLite lacks, and the connection adds MariaDB's functions (NOW,
// UNIX_TIMESTAMP, CONCAT, ...). Times are UTC.

#pragma once

#include <cstdint>
#include <istream>
#include <memory>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

struct sqlite3;
struct sqlite3_stmt;

namespace sql
{

class SQLException : public std::runtime_error
{
public:
    using std::runtime_error::runtime_error;
};

// One column of a row, copied out of SQLite.
struct Value
{
    enum class Kind
    {
        Null,
        Integer,
        Real,
        Text,
        Blob,
    };

    Kind        kind = Kind::Null;
    int64_t     integer{};
    double      real{};
    std::string bytes; // Text and Blob
};

class ResultSetMetaData
{
public:
    explicit ResultSetMetaData(const std::vector<std::string>& labels);

    auto getColumnCount() const -> uint32_t;
    auto getColumnLabel(uint32_t column) const -> std::string; // 1-indexed
    auto getColumnName(uint32_t column) const -> std::string;  // 1-indexed

private:
    std::vector<std::string> labels_;
};

// Every row is read when the query runs, as the connector buffers them, so
// rowsCount() is known before next().
class ResultSet
{
public:
    ResultSet(std::vector<std::string> labels, std::vector<std::vector<Value>> rows);

    auto next() -> bool;
    auto rowsCount() const -> std::size_t;
    auto getMetaData() const -> ResultSetMetaData*;

    auto isNull(const char* column) const -> bool;
    auto getInt(const char* column) const -> int32_t;
    auto getUInt(const char* column) const -> uint32_t;
    auto getInt64(const char* column) const -> int64_t;
    auto getUInt64(const char* column) const -> uint64_t;
    auto getShort(const char* column) const -> int16_t;
    auto getByte(const char* column) const -> int8_t;
    auto getBoolean(const char* column) const -> bool;
    auto getDouble(const char* column) const -> double;
    auto getFloat(const char* column) const -> float;
    auto getString(const char* column) const -> std::string;

private:
    auto value(const char* column) const -> const Value&;

    std::vector<std::string>                labels_;
    std::unordered_map<std::string, size_t> index_;
    std::vector<std::vector<Value>>         rows_;
    std::size_t                             row_ = 0; // 1 is the first row
};

class PreparedStatement
{
public:
    PreparedStatement(sqlite3* db, const std::string& query);
    ~PreparedStatement();

    PreparedStatement(const PreparedStatement&)            = delete;
    PreparedStatement& operator=(const PreparedStatement&) = delete;

    // Parameters are 1-indexed. The wide types keep unsigned values whole:
    // the server passes uint8 to setByte.
    void setInt(int32_t index, int64_t value);
    void setUInt(int32_t index, int64_t value);
    void setShort(int32_t index, int64_t value);
    void setByte(int32_t index, int64_t value);
    void setBoolean(int32_t index, bool value);
    void setDouble(int32_t index, double value);
    void setFloat(int32_t index, double value);
    void setString(int32_t index, const std::string& value);
    void setBlob(int32_t index, std::istream* stream);

    auto executeQuery() -> ResultSet*;
    auto executeUpdate() -> int32_t;

    // For the db:: backend, which builds its own result sets.
    void bind(int32_t index, Value value);
    void run(std::vector<std::string>* labels, std::vector<std::vector<Value>>* rows);
    auto parameterCount() const -> std::size_t;
    auto rowsChanged() const -> int32_t;

private:

    sqlite3*           db_;
    sqlite3_stmt*      stmt_ = nullptr;
    std::string        query_;
    std::vector<Value> params_;
};

class DatabaseMetaData
{
public:
    auto getDatabaseProductName() const -> std::string;
    auto getDatabaseProductVersion() const -> std::string;
    auto getDriverName() const -> std::string;
    auto getDriverVersion() const -> std::string;
};

class Connection
{
public:
    explicit Connection(const std::string& path);
    ~Connection();

    Connection(const Connection&)            = delete;
    Connection& operator=(const Connection&) = delete;

    auto prepareStatement(const char* query) -> PreparedStatement*;
    auto getSchema() const -> std::string;
    auto getMetaData() const -> DatabaseMetaData*;

private:
    sqlite3*    db_ = nullptr;
    std::string path_;
};

// Rewrites a MariaDB query into SQLite's terms. Exposed for testing.
auto translateQuery(const std::string& query) -> std::string;

namespace mariadb
{

class Driver
{
public:
    // url is "tcp://host:port/schema"; schema is the SQLite file. The
    // login and password are not used.
    auto connect(const char* url, const char* login, const char* password) -> Connection*;
};

auto get_driver_instance() -> Driver*;

} // namespace mariadb

} // namespace sql
