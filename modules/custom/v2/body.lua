-----------------------------------
-- Squadmates V2: exp paid into the record (Squadmates V2 design, sections 5.1 and 9.1; step 3)
--
-- A squad mate's body is a character in its owner's party, so the game gives it its share of a kill like any party
-- member (charutils DistributeExperiencePoints). That share is NOT kept on the character any more: it is paid straight
-- into the squad mate's record (its squad row), by the squad's own rules, as a Classic squad mate's is (the owner,
-- 2026-12-11): the owner's exp rate, a module's cut of a monster's exp, the owner's level cap, and the squad's
-- level-up lines, new spells and Level Sync (xi.v2.party.grantExp = squad.lua grantSquadExp). The share itself is the
-- game's for a party member, with the squad's rule that below level 12 bots do not split it (squad.lua's override of
-- xi.experiencePoints.calculate, which runs first). The character gets 0 for the kill, and the body is built from the
-- record again at once when its level changed (xi.recruits.rebuild; else at its next pass).
--
-- (2026-12-12, Discord Zathura) its share is worked out with its owner's bonuses too, as a Classic squad mate's always was
-- (squad.lua memberForMate): the exp ring (without using it up), Signet and Sanction, the Rhapsodies, exp gear and food.
--
-- At the top (its own job at level 75) the kill is the game's again: the body earns limit points for its own
-- merits (design 3.4: a squad mate always has merits of its own).
-- Fields and Grounds pages: B.page (fov_no_buffs.lua). Not yet: exp from other scripts (quests) still reaches only the
-- character, so it is not in the record (step 7).
-----------------------------------
require('modules/module_utils')
require('modules/custom/v2/party')
require('modules/custom/v2/member')
-----------------------------------
local m = Module:new('v2_body')

xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.body = xi.v2.body or {}
local B = xi.v2.body

B.MAX_LEVEL = 75

-- the owner's exp rate, as the squad pays its mates (squad.lua awardSquadExp)
local function rateOf(owner)
    local rate = tonumber(xi.settings and xi.settings.map and xi.settings.map.EXP_RATE) or 1
    if xi.hardcore and type(xi.hardcore.rateFor) == 'function' then
        local ok, own = pcall(xi.hardcore.rateFor, owner, 'map.EXP_RATE')
        if ok and tonumber(own) then
            rate = tonumber(own)
        end
    end

    return rate
end

-- A limit break holds a mate's level. Its record still banks exp to one short of the next
-- level in AddSquadExp, just as it does for Ventures. Only a job at 75 earns limit points.
-- (2026-12-12) pay exp into the record through fn (the squad's own payment), then build the body again when its level
-- changed. false, and nothing paid: it is at the top.
-- (2026-12-18, Discord Albe: "level 49 with 4 level 75 squad members, they do not gain limit points"; tealeah: still
-- in v0.5.0) "At the top" was asked of the level it plays at. Since "Level: never above yours" a mate of 75 with an
-- owner of 49 plays at 49, which is under the owner's cap: its share was paid into a record that is 75 and can take
-- nothing, and the character got 0, so no limit points ever (v0.4.29 put it on limit points, but nothing arrived to
-- count). A mate whose own job is at the top level is at the top whatever level it plays at.
B.atTop = function(_, member)
    local played = tonumber(member:getMainLvl()) or 0
    if played >= B.MAX_LEVEL then
        return true
    end

    local ok, own = pcall(function() return member:getJobLevel(member:getMainJob()) end)
    return ok and (tonumber(own) or 0) >= B.MAX_LEVEL
end

B.record = function(owner, member, fn)
    if B.atTop(owner, member) then
        return false
    end

    local before = member:getMainLvl()
    fn()
    local R = rawget(xi, 'recruits')
    if type(R) == 'table' and type(R.rebuild) == 'function' then
        pcall(R.rebuild, member, before)
    end

    return true
end

-- (2026-12-12, Discord blitz) a Fields or Grounds page its owner finished: gain is what a squad mate of its level gets. At the
-- top it goes to the body itself, for its limit points, as a kill does.
B.page = function(owner, member, mateId, gain)
    local grant = xi.v2.party.grantExp
    if gain <= 0 or type(grant) ~= 'function' then
        return false
    end

    if not B.record(owner, member, function()
        grant(owner, member, mateId, gain)
    end) then
        member:addExp(gain)
    end

    return true
end

-- -> the exp paid into the record (0 when nothing was paid and the game keeps the share)
B.pay = function(member, mob, result)
    local mateId, ownerId = xi.v2.member.cardOf(member)
    local grant = xi.v2.party.grantExp
    local owner = mateId and type(GetPlayerByID) == 'function' and GetPlayerByID(ownerId) or nil
    if not owner or type(grant) ~= 'function' then
        return 0
    end

    local gain = math.max(math.floor((tonumber(result.exp) or 0) * rateOf(owner)), 0)
    local sharePct = mob and mob:getLocalVar('EXP_SHARE_PCT') or 0
    if sharePct > 0 and not result.expShared then
        gain = math.floor(gain * sharePct / 100)
    end

    if gain <= 0 then
        return 0
    end

    -- (at the top: its own limit points, by the game's rules)
    return B.record(owner, member, function()
        grant(owner, member, mateId, gain)
    end) and gain or 0
end

-- (2026-12-12, Discord Zathura) the owner's bonuses. What the calculation asks of the body is answered by the body, except:
--   the exp ring (Dedication)     the owner's, as a copy: the owner's own ring is not used up by it. (2026-12-13, Discord
--                                 Leith Valkyrian) never more than was left in it before the kill, as for the owner
--   Signet, Sanction              the owner's or its own
--   the Rhapsodies                the owner's or its own
--   exp gear, food and rolls      the better of the two (a roll is on both: it counts once)
local RHAPSODIES = {}
for _, name in ipairs({ 'WHITE', 'UMBER', 'AZURE', 'CRIMSON', 'EMERALD', 'MAUVE' }) do
    local id = xi.keyItem and xi.keyItem['RHAPSODY_IN_' .. name]
    if id then
        RHAPSODIES[id] = true
    end
end

local function ask(entity, method, ...)
    local ok, value = pcall(function(...)
        return entity[method](entity, ...)
    end, ...)
    return ok and value or nil
end

local function ringOf(player)
    local ring = xi.effect and ask(player, 'getStatusEffect', xi.effect.DEDICATION)
    if not ring then
        return nil
    end

    return tonumber(ask(ring, 'getPower')), tonumber(ask(ring, 'getSubPower'))
end

-- the ring an owner had when its own share of a kill was worked out: that may have used the ring up, and the squad
-- still earns with it on that kill
B.rings = B.rings or {} -- [owner id] = { mob = id, power = n, left = the bonus left in it, at = os.time() }

B.noteRing = function(player, mob)
    local id = player:getID()
    local power, left = ringOf(player)
    B.rings[id] = power and { mob = ask(mob, 'getID'), power = power, left = left, at = os.time() } or nil
end

local function ringFor(owner, mob)
    local noted = B.rings[owner:getID()]
    if noted and noted.mob ~= nil and noted.mob == ask(mob, 'getID') and os.time() - noted.at <= 3 then
        return noted.power, noted.left
    end

    return ringOf(owner)
end

B.withOwner = function(owner, member, mob)
    local power, left = ringFor(owner, mob)
    local ring = power and
    {
        getPower    = function() return power end,
        getSubPower = function() return left or 1000000000 end,
        setSubPower = function() end,
    } or nil

    local answers =
    {
        getStatusEffect = function(_, effect, ...)
            if ring and effect == xi.effect.DEDICATION then
                return ring
            end

            return member:getStatusEffect(effect, ...)
        end,

        delStatusEffect = function(_, effect, ...)
            if ring and effect == xi.effect.DEDICATION then
                return false
            end

            return member:delStatusEffect(effect, ...)
        end,

        hasStatusEffect = function(_, effect, ...)
            if (effect == xi.effect.SIGNET or effect == xi.effect.SANCTION) and ask(owner, 'hasStatusEffect', effect) then
                return true
            end

            return member:hasStatusEffect(effect, ...)
        end,

        hasKeyItem = function(_, id, ...)
            if RHAPSODIES[id] and ask(owner, 'hasKeyItem', id) then
                return true
            end

            return member:hasKeyItem(id, ...)
        end,

        getMod = function(_, mod, ...)
            local own = member:getMod(mod, ...)
            if mod == xi.mod.EXP_BONUS then
                return math.max(tonumber(own) or 0, tonumber(ask(owner, 'getMod', mod)) or 0)
            end

            return own
        end,
    }

    return setmetatable({}, {
        __index = function(_, key)
            if answers[key] then
                return answers[key]
            end

            local value = member[key]
            if type(value) == 'function' then
                return function(_, ...)
                    return value(member, ...)
                end
            end

            return value
        end,
    })
end

-- the share of a kill: a squad mate's body with its owner's bonuses, when its owner is in the monster's area
local toldShare = false
B.share = function(calc, member, mob, data)
    local mateId, ownerId = xi.v2.member.cardOf(member)
    local owner = mateId and type(GetPlayerByID) == 'function' and GetPlayerByID(ownerId) or nil
    if not owner then
        pcall(B.noteRing, member, mob)
        return calc(member, mob, data)
    end

    if ask(owner, 'getZoneID') ~= ask(mob, 'getZoneID') then
        return calc(member, mob, data)
    end

    local ok, result = pcall(function()
        return calc(B.withOwner(owner, member, mob), mob, data)
    end)
    if ok then
        return result
    end

    if not toldShare then
        toldShare = true
        print('[v2] a share with the owner\'s exp bonuses failed (' .. tostring(result) .. '); using its own')
    end

    return calc(member, mob, data)
end

-- (2026-12-13, Discord blitz) its place in an EXP chain. The game counts a chain on only when a kill gives the character exp
-- (charutils AddExperiencePoints), and a body gets 0: it stayed at chain 1 (+20%, and the longest time limit) while its owner
-- went on. So it is counted here, by the game's rules: a kill that starts a chain makes it 1, each one in time adds 1. The
-- game still keeps the time limit (data.chainActive), from the window worked out here.
B.chains = {}
B.chainData = function(member, data)
    local number = xi.v2.member.cardOf(member) and data.chainActive and B.chains[member:getID()] or nil
    if not number then
        return data
    end

    local own = {}
    for key, value in pairs(data) do
        own[key] = value
    end

    own.chainNumber = number
    return own
end

B.chainCount = function(member, data, result)
    if type(result) ~= 'table' or not xi.v2.member.cardOf(member) then
        return
    end

    if result.chainActive then
        B.chains[member:getID()] = math.max(tonumber(data.chainNumber) or 0, 1) + 1
    elseif (tonumber(result.chainWindow) or 0) > 0 then
        B.chains[member:getID()] = 1
    end
end

m:addOverride('xi.experiencePoints.calculate', function(member, mob, data)
    data = B.chainData(member, data)
    local result = B.share(super, member, mob, data)
    B.chainCount(member, data, result)
    if type(result) ~= 'table' or (tonumber(result.exp) or 0) <= 0 then
        return result
    end

    local ok, paid = pcall(B.pay, member, mob, result)
    if not ok then
        print('[v2] exp into the record: ' .. tostring(paid))
        return result
    end

    if (paid or 0) <= 0 then
        return result
    end

    local kept = {}
    for key, value in pairs(result) do
        kept[key] = value
    end

    kept.exp = 0 -- (the record has it; its place in the chain: B.chainCount)
    return kept
end)

return m
