-----------------------------------
-- The Curse in Beadeaux and squad mates (XI: Forever Offline, 2026-12-14; Discord Jaymz)
--
-- The Afflictors curse every character that comes near (scripts/zones/Beadeaux/Zone.lua). A trust is no character and was
-- never hit; a New squad mate is one, walks where you walk, and was slowed and left behind. With the perk noAfflictor
-- (on with "Squadmate comforts", off with "Normal rules") they pass it over. You and invited bots are cursed as before.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('beadeaux_squad_curse')

m:addOverride('xi.zones.Beadeaux.Zone.onTriggerAreaEnter', function(player, triggerArea)
    local members = xi.v2 ~= nil and xi.v2.member or nil
    if members ~= nil and members.perk(player, 'noAfflictor') then
        return
    end

    super(player, triggerArea)
end)

return m
