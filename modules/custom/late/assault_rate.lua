-----------------------------------
-- XI: Forever Offline: Assault point rate (2026-12-04, Kusa7: "so we can rank up assaults quicker"; Hurami: yes)
--
-- RULES > "Assault points" (main.ASSAULT_POINT_RATE, 1 = retail) multiplies what a finished Assault gives each
-- member: the Assault points for that area (the 100 on entry and the rest at the Rune of Release) and the promotion
-- points that count toward the next Assault rank (1 a clear, 5 for a first clear). The game's own award runs first,
-- unchanged; the extra is added on top for each member, with one line saying how much.
-- Steel and Silver characters keep their own fixed rules: they get 1x unless their profile sets this key.
-----------------------------------
require('modules/module_utils')
local m = Module:new('xifo_assault_rate')

-- (2026-12-27, Phoenix 478049c5) The game no longer has xi.assault.instance (an instance is its zone and its name now),
-- but Phoenix's own Assault limits (modules/phoenix/lua/quests/assault_limits.lua) still walk that table at server start.
-- Without it that step stops with an error, and the start steps of everything loaded after it are skipped with it: the
-- promotion limit itself, Phoenix's Anniversary Ring quest and our crafting torques. An empty table lets the step
-- finish. Phoenix's mission limits do not use it (they go by the mission), so the limits stay as Phoenix has them.
-- This can go once Phoenix has ported its module.
if xi.assault ~= nil and xi.assault.instance == nil then
    xi.assault.instance = {}
end

local function rateFor(player)
    local H = xi.hardcore
    if H and H.mode then
        if H.rateFor then
            local ok, own = pcall(H.rateFor, player, 'main.ASSAULT_POINT_RATE')
            if ok and tonumber(own) then
                return tonumber(own)
            end
        end

        local ok, mode = pcall(H.mode, player)
        if ok and H.OWN_RATES and H.OWN_RATES[mode] then
            return 1
        end
    end

    local rate = tonumber(xi.settings.main.ASSAULT_POINT_RATE) or 1
    return math.max(1, math.min(rate, 10))
end

m:addOverride('xi.assault.runeReleaseFinish', function(player, csid, option, npc, exitZone)
    if not (csid == 100 and option == 1) then
        return super(player, csid, option, npc, exitZone)
    end

    -- what each member had before the award
    local area = xi.assault.missionToArea and xi.assault.missionToArea[player:getCurrentAssault()] or nil
    local instance = player:getInstance()
    local members = {}
    if instance then
        for _, member in pairs(instance:getChars()) do
            members[#members + 1] =
            {
                who   = member,
                done  = member:getLocalVar('AssaultPointsAwarded') ~= 0,
                pts   = area and member:getAssaultPoint(area) or 0,
                promo = member:getCharVar('AssaultPromotion'),
            }
        end
    end

    local result = super(player, csid, option, npc, exitZone)

    for _, before in ipairs(members) do
        local member = before.who
        local rate = rateFor(member)
        if not before.done and rate > 1 and member:getLocalVar('AssaultPointsAwarded') ~= 0 then
            local extraPts, extraPromo = 0, 0
            if area then
                local got = member:getAssaultPoint(area) - before.pts + 100 -- (the 100 given on entry are part of the award)
                if got > 0 then
                    extraPts = math.floor(got * (rate - 1))
                    if extraPts > 0 then
                        member:addAssaultPoint(area, extraPts)
                    end
                end
            end

            local promo = member:getCharVar('AssaultPromotion') - before.promo
            if promo > 0 then
                extraPromo = math.floor(promo * rate + 0.5) - promo
                if extraPromo > 0 then
                    member:setVar('AssaultPromotion', member:getCharVar('AssaultPromotion') + extraPromo)
                end
            end

            if extraPts > 0 or extraPromo > 0 then
                member:printToPlayer(string.format('Assault point rate x%g: %d more Assault points, %d more promotion points.',
                    rate, extraPts, extraPromo), xi.msg.channel.SYSTEM_3)
            end
        end
    end

    return result
end)

return m
