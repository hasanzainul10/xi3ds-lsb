-----------------------------------
-- XI: Forever Offline (2026-12-14, Quaiton: "toau mog locker expansion failed ... did not increase with trade")
--
-- Fubruhn quotes the fee for the next Mog Locker expansion from a table that is one step off: at 40 slots he asks for
-- 3 Imperial Gold Pieces, while the trade (and retail) takes 2. Players hand over what he asked and nothing happens.
-- Retail fees: 30->40 = 4 Mythril, 40->50 = 2 Gold, 50->60 = 3, 60->70 = 5, 70->80 = 10.
-- Only the quoted fee changes here; the trade itself is Phoenix's.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('xifo_mog_locker_fee')

local fee = { [30] = 4, [40] = 2, [50] = 3, [60] = 5, [70] = 10, [80] = 0 }

m:addOverride('xi.zones.Aht_Urhgan_Whitegate.npcs.Fubruhn.onTrigger', function(player, npc)
    if player:getCurrentMission(xi.mission.log_id.TOAU) >= xi.mission.id.toau.PRESIDENT_SALAHEEM then
        local accessType = xi.moghouse.getMogLockerAccessType(player)
        local expiry     = xi.moghouse.getMogLockerExpiryTimestamp(player)

        if expiry == nil then
            expiry     = xi.moghouse.unlockMogLocker(player)
            accessType = xi.moghouse.setMogLockerAccessType(player, xi.moghouse.lockerAccessType.ALZAHBI)
        end

        local size = player:getContainerSize(xi.inv.MOG_LOCKER)
        player:startEvent(600, expiry, accessType, xi.moghouse.MOGLOCKER_ALZAHBI_VALID_DAYS, size,
            fee[size] or 0, 2, 3, xi.moghouse.MOGLOCKER_ALLAREAS_VALID_DAYS)
    else
        player:startEvent(600)
    end
end)

return m
