//
// The Besieged map in the region menu, contributed by Ranyxia.
//
//   LandSandBoat sends fixed values for Besieged. This fills in what
//   scripts/globals/siege.lua knows (xi.siege.map): who has the Astral
//   Candescence, and the orders, strength, level, mirrors and prisoners of
//   the three armies.
//
//   No core files are changed. Without this module everything else in
//   Besieged works the same, only the map always shows peace.
//

#include "map/utils/moduleutils.h"

#include "common/logging.h"
#include "common/lua.h"
#include "map/packets/basic.h"
#include "map/packets/s2c/0x05e_conquest.h"

#include <array>
#include <cmath>
#include <cstddef>
#include <optional>
#include <utility>

namespace
{

// Holder and city orders, followed by orders, forces, level, mirrors and
// prisoners for each army. Reject partial snapshots during a Lua reload.
constexpr std::array<uint32, 17> fieldMaxima{
    3, 3, 7, 255, 15, 15, 15, 7, 255, 15, 15, 15, 7, 255, 15, 15, 15
};
using MapValues = std::array<uint32, fieldMaxima.size()>;

auto readMap() -> std::optional<MapValues>
{
    const auto xiTable = ::lua["xi"].get<sol::optional<sol::table>>();
    if (!xiTable)
    {
        return std::nullopt;
    }

    const auto siege = xiTable->get<sol::optional<sol::table>>("siege");
    if (!siege)
    {
        return std::nullopt;
    }

    const auto map = siege->get<sol::optional<sol::protected_function>>("map");
    if (!map || !map->valid())
    {
        return std::nullopt;
    }

    const auto result = (*map)();
    if (!result.valid())
    {
        const sol::error err = result;
        ShowErrorFmt("besieged_map: {}", err.what());
        return std::nullopt;
    }

    if (result.return_count() != 1 || result.get_type() != sol::type::table)
    {
        return std::nullopt;
    }

    const auto table = result.get<sol::table>();
    MapValues  values{};
    for (std::size_t i = 0; i < values.size(); ++i)
    {
        const auto value = table.raw_get<sol::optional<double>>(i + 1);
        if (!value || !std::isfinite(*value) || *value < 0 || *value > fieldMaxima[i] || std::trunc(*value) != *value)
        {
            return std::nullopt;
        }

        values[i] = static_cast<uint32>(*value);
    }

    return values;
}

} // namespace

class BesiegedMapModule : public CPPModule
{
    void OnInit() override
    {
    }

    void OnPushPacket(CCharEntity*, const std::unique_ptr<CBasicPacket>& packet) override
    {
        using Data = GP_SERV_COMMAND_CONQUEST::PacketData;
        if (packet->getType() != std::to_underlying(PacketS2C::GP_SERV_COMMAND_CONQUEST) ||
            packet->getSize() != sizeof(GP_SERV_HEADER) + sizeof(Data))
        {
            return;
        }

        const auto map = readMap();
        if (!map)
        {
            return;
        }

        auto&       besieged = packet->ref<decltype(Data::Besieged)>(sizeof(GP_SERV_HEADER) + offsetof(Data, Besieged));
        const auto& v        = *map;

        besieged.Overview.AstralCandescence = v[0];
        besieged.Overview.AlZahbiOrders     = v[1];
        besieged.Overview.MamookOrders      = v[2];
        besieged.Overview.MamookLevel       = v[4];
        besieged.Overview.HalvungOrders     = v[7];
        besieged.Overview.HalvungLevel      = v[9];
        besieged.Overview.ArrapagoOrders    = v[12];
        besieged.Overview.ArrapagoLevel     = v[14];

        const auto fill = [&v](auto& army, const std::size_t first)
        {
            army.Orders    = v[first];
            army.Forces    = v[first + 1];
            army.Level     = v[first + 2];
            army.Mirrors   = v[first + 3];
            army.Prisoners = v[first + 4];
        };

        fill(besieged.MamookStronghold, 2);
        fill(besieged.HalvungStronghold, 7);
        fill(besieged.ArrapagoStronghold, 12);
    }
};

REGISTER_CPP_MODULE(BesiegedMapModule);
