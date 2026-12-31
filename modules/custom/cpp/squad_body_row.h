// Both full ownership saves and first-call character creation use this row format.
// The caller owns the transaction. A failed insert must roll back all of it.
#pragma once

#include "common/database.h"
#include "common/lua.h"

#include <stdexcept>
#include <string>

namespace squadbody
{

inline auto number(const sol::table& entry, const char* key) -> uint32
{
    const sol::optional<double> value = entry[key].get<sol::optional<double>>();
    if (value && *value > 0)
    {
        return static_cast<uint32>(*value);
    }
    return 0;
}

inline auto text(const sol::table& entry, const char* key) -> std::string
{
    const sol::optional<std::string> value = entry[key].get<sol::optional<std::string>>();
    return value.value_or(std::string());
}

inline void insert(uint32 charId, const sol::table& e)
{
    if (!db::preparedStmt("INSERT INTO squad_body (body_charid, owner_charid, recruited_at, called, name, mjob, mlvl, sjob, "
                          "slvl, weaponskills, mate_id, built, set_aside, snapshot, guest, owner_seen, mate_look, owner_name, "
                          "mate_name, strip, bag, give_back, give_to, recruited) "
                          "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                          charId,
                          number(e, "owner"),
                          number(e, "at"),
                          number(e, "out"),
                          text(e, "name"),
                          number(e, "mj"),
                          number(e, "ml"),
                          number(e, "sj"),
                          number(e, "sl"),
                          text(e, "ws"),
                          number(e, "mate"),
                          number(e, "built"),
                          number(e, "off"),
                          text(e, "snap"),
                          number(e, "g"),
                          number(e, "seen"),
                          number(e, "lk"),
                          text(e, "on"),
                          text(e, "mn"),
                          number(e, "strip"),
                          number(e, "bag"),
                          number(e, "give"),
                          number(e, "gto"),
                          number(e, "rec")))
    {
        throw std::runtime_error("squad_body: a row could not be written");
    }
}

} // namespace squadbody
