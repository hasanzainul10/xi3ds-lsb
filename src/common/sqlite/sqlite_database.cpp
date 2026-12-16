/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

#include <common/sqlite/sqlite_database.h>

#include <common/database/libmariadb/libmariadb_result_set.h>
#include <common/settings.h>

#include "conncpp.hpp"

#include <algorithm>
#include <cctype>
#include <memory>
#include <string>
#include <variant>
#include <vector>

namespace
{

auto toValue(const db::BoundValue& bound) -> sql::Value
{
    using Kind = sql::Value::Kind;

    return std::visit(
        [](const auto& v) -> sql::Value
        {
            using T = std::decay_t<decltype(v)>;
            if constexpr (std::is_same_v<T, std::monostate>)
            {
                return {};
            }
            else if constexpr (std::is_same_v<T, std::string>)
            {
                return sql::Value{ Kind::Text, 0, 0.0, v };
            }
            else if constexpr (std::is_same_v<T, std::shared_ptr<db::BlobWrapper>>)
            {
                return sql::Value{ Kind::Blob, 0, 0.0, v ? std::string(v->data.get(), v->size) : std::string() };
            }
            else if constexpr (std::is_floating_point_v<T>)
            {
                return sql::Value{ Kind::Real, 0, static_cast<double>(v) };
            }
            else
            {
                // SQLite integers are signed 64-bit. A uint64 above that wraps, as it does in SQLite's own C API.
                return sql::Value{ Kind::Integer, static_cast<int64_t>(v) };
            }
        },
        bound);
}

auto toCell(const sql::Value& value) -> db::LibMariaDBResultSet::Cell
{
    switch (value.kind)
    {
        case sql::Value::Kind::Integer:
            return static_cast<int64>(value.integer);
        case sql::Value::Kind::Real:
            return value.real;
        case sql::Value::Kind::Text:
        case sql::Value::Kind::Blob:
            return value.bytes;
        default:
            return std::monostate{};
    }
}

class SqlitePreparedStatement final : public db::PreparedStatement
{
public:
    explicit SqlitePreparedStatement(std::unique_ptr<sql::PreparedStatement> statement)
    : statement_(std::move(statement))
    {
    }

    auto bind(int index, const db::BoundValue& value) -> void override
    {
        statement_->bind(index, toValue(value));
    }

    auto executeQuery(std::string_view query) -> std::unique_ptr<db::ResultSet> override
    {
        std::vector<std::string>        labels;
        std::vector<std::vector<sql::Value>> rows;
        statement_->run(&labels, &rows);

        auto schema = std::make_shared<db::ColumnSchema>();
        for (std::size_t i = 0; i < labels.size(); ++i)
        {
            schema->index.emplace(labels[i], i);

            // SQLite names a column as the table declares it. A query may
            // spell it differently, as MariaDB allows.
            std::string lower = labels[i];
            std::ranges::transform(lower, lower.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
            schema->index.emplace(std::move(lower), i);
        }
        schema->names = std::move(labels);

        std::vector<db::LibMariaDBResultSet::Row> cells;
        cells.reserve(rows.size());
        for (const auto& row : rows)
        {
            auto& out = cells.emplace_back();
            out.reserve(row.size());
            for (const auto& value : row)
            {
                out.push_back(toCell(value));
            }
        }

        return std::make_unique<db::LibMariaDBResultSet>(query, std::move(schema), std::move(cells));
    }

    auto executeUpdate(std::string_view query) -> std::unique_ptr<db::ResultSet> override
    {
        statement_->run(nullptr, nullptr);
        return std::make_unique<db::LibMariaDBResultSet>(static_cast<std::size_t>(statement_->rowsChanged()), query);
    }

    auto executeBulkUpdate(std::string_view query, const std::vector<db::BoundValue>& params) -> std::unique_ptr<db::ResultSet> override
    {
        const auto width = statement_->parameterCount();
        if (width == 0 || params.size() % width != 0)
        {
            throw std::runtime_error("bulk parameters are not a whole number of rows");
        }

        std::size_t affected = 0;
        for (std::size_t first = 0; first < params.size(); first += width)
        {
            for (std::size_t i = 0; i < width; ++i)
            {
                statement_->bind(static_cast<int>(i + 1), toValue(params[first + i]));
            }
            statement_->run(nullptr, nullptr);
            affected += static_cast<std::size_t>(statement_->rowsChanged());
        }

        return std::make_unique<db::LibMariaDBResultSet>(affected, query);
    }

private:
    std::unique_ptr<sql::PreparedStatement> statement_;
};

class SqliteConnection final : public db::Connection
{
public:
    explicit SqliteConnection(std::unique_ptr<sql::Connection> connection)
    : connection_(std::move(connection))
    {
    }

    auto prepare(std::string_view query) -> std::unique_ptr<db::PreparedStatement> override
    {
        const std::string text(query);
        return std::make_unique<SqlitePreparedStatement>(std::unique_ptr<sql::PreparedStatement>(connection_->prepareStatement(text.c_str())));
    }

    auto schema() -> std::string override
    {
        return connection_->getSchema();
    }

    auto version() -> std::string override
    {
        const std::unique_ptr<sql::DatabaseMetaData> meta(connection_->getMetaData());
        return meta->getDatabaseProductName() + " " + meta->getDatabaseProductVersion();
    }

    auto driverVersion() -> std::string override
    {
        const std::unique_ptr<sql::DatabaseMetaData> meta(connection_->getMetaData());
        return meta->getDriverName() + " " + meta->getDriverVersion();
    }

    // The file is local, so a failure is never a lost connection.
    auto isConnectionError(const std::exception&) const -> bool override
    {
        return false;
    }

private:
    std::unique_ptr<sql::Connection> connection_;
};

} // namespace

auto db::SqliteDatabase::createConnection() -> std::unique_ptr<Connection>
{
    // The shim reads the file name after the last '/' of the URL.
    const auto url = "tcp://localhost:0/" + settings::get<std::string>("network.SQL_DATABASE");
    return std::make_unique<SqliteConnection>(std::unique_ptr<sql::Connection>(sql::mariadb::get_driver_instance()->connect(url.c_str(), "", "")));
}
