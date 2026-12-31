-----------------------------------
-- XI: Forever Offline: Pankration, phase 0 (2026-12-12). Opens Gate: The Pit (_1e9) in Aht Urhgan Whitegate.
-- Phoenix does not run Pankration, so modules/phoenix/lua/zones/npc_visibility.lua makes this door untargetable and
-- gives it an empty script. This file loads after Phoenix (see modules/init.txt), so its overrides win.
-- The door's event and destination are the core script's (scripts/zones/Aht_Urhgan_Whitegate/npcs/_1e9.lua). They are
-- repeated here because Phoenix's empty override sits between the core script and this one, so super does nothing.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('pankration_door')

m:addOverride('xi.zones.Aht_Urhgan_Whitegate.Zone.onInitialize', function(zone)
    super(zone)

    for _, door in ipairs(zone:queryEntitiesByName('_1e9')) do
        door:setUntargetable(false)
    end
end)

m:addOverride('xi.zones.Aht_Urhgan_Whitegate.npcs._1e9.onTrigger', function(player, npc)
    player:startEvent(133)
end)

m:addOverride('xi.zones.Aht_Urhgan_Whitegate.npcs._1e9.onEventFinish', function(player, csid, option, npc)
    if csid == 133 and option == 1 then
        player:setPos(-600, 0, 40, 254, xi.zone.THE_COLOSSEUM)
    end
end)

return m
