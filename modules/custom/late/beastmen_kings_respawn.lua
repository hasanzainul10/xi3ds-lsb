-----------------------------------
-- XI: Forever Offline (2026-12-12, Sethy: "Diamond Quadav is spawning every 1 minute after death")
--
-- Yagudo Avatar, Orcish Overlord and Diamond Quadav take turns with their king (Tzee Xicu, Bakgodek, Za'Dha): after
-- enough defeats the game picks the king, switches the first one off with DisallowRespawn and gives the king the
-- 21 to 24 hour wait. DisallowRespawn only sets a flag. The respawn the first one was given a moment earlier, when
-- it fell, stays in the area's list, and the list does not look at the flag: the first one came back as well, after
-- whatever wait it last had. That is a day in the base game. Here it can be a minute: Phoenix's
-- pxi_timed_nm_respawn_persistence.lua restores a saved wait at each server start with a floor of 60 seconds, and
-- that restored wait is the one the list used. From the seventh defeat the king is picked every time, so the first
-- one came back a minute after every defeat and the king's turn never counted.
--
-- When the king is picked, the first one's respawn is taken out of the list as well (setRespawnTime(0) does both:
-- no respawn, nothing waiting). The king's own script switches it back on when the king falls.
-- The counter tells who was picked, as in Phoenix's file: the game raises it only when the first one goes again.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('xifo_beastmen_kings_respawn')

local kings =
{
    -- { zone script folder, zone enum key, id key, file name, counter }
    { 'Castle_Oztroja',  'CASTLE_OZTROJA',  'YAGUDO_AVATAR',   'Yagudo_Avatar',   '[PH]Tzee_Xicu_the_Manifest' },
    { 'Monastic_Cavern', 'MONASTIC_CAVERN', 'ORCISH_OVERLORD', 'Orcish_Overlord', '[PH]Overlord_Bakgodek' },
    { 'Qulun_Dome',      'QULUN_DOME',      'DIAMOND_QUADAV',  'Diamond_Quadav',  '[PH]Za_Dha_Adamantking' },
}

for _, king in ipairs(kings) do
    local zoneName, zoneKey, idKey, mobName, counter = king[1], king[2], king[3], king[4], king[5]

    m:addOverride(string.format('xi.zones.%s.mobs.%s.onMobDespawn', zoneName, mobName), function(mob)
        local before = GetServerVariable(counter)

        super(mob)

        local ok, problem = pcall(function()
            local ID = zones[xi.zone[zoneKey]]
            -- (the quest copies of these monsters have other ids and never respawn)
            if ID and ID.mob and mob:getID() == ID.mob[idKey] and GetServerVariable(counter) == before then
                mob:setRespawnTime(0)
            end
        end)
        if not ok then
            print('[beastmen_kings_respawn] ' .. mobName .. ': ' .. tostring(problem))
        end
    end)
end

return m
