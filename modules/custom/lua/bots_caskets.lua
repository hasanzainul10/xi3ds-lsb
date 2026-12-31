-----------------------------------
-- Normal and extra Treasure Caskets for solo bots and bot-only groups.
-- Player-owned groups do not use this controller.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/caskets')
local m = Module:new('bots_caskets')
local C = {}
local pending, serial = {}, 0
local resumeUntil = {}
local PREFIX = '[bots-caskets]'
local function now() return GetSystemTime() end
local function isBot(entity)
    return entity and type(BotIsBot) == 'function' and BotIsBot(entity:getID())
end
local function activeBot(entity)
    return isBot(entity) and (type(BotIsOnline) ~= 'function' or BotIsOnline(entity:getID()))
end
local function group(bot)
    if not isBot(bot) then return nil end
    local list, seen = { bot }, { [bot:getID()] = true }
    for _, member in pairs(bot:getAlliance() or {}) do
        if member:getObjType() == xi.objType.PC then
            if not isBot(member) then return nil end
            if not seen[member:getID()] then
                list[#list + 1], seen[member:getID()] = member, true
            end
        end
    end
    table.sort(list, function(a, b) return a:getID() < b:getID() end)
    return list
end
local function valid(job)
    local npc = job.npc
    if now() >= job.spawn + 180 then return false end
    if npc:getLocalVar(PREFIX .. 'SERIAL') ~= job.serial
        or npc:getLocalVar(PREFIX .. 'DONE') ~= 0 then return false end
    if job.extra then
        return npc:getLocalVar('GONE') == 0 and npc:getLocalVar('PARTYID') == job.owner
            and npc:getLocalVar('OPENED') == (job.opened and 1 or 0)
    end
    return npc:getLocalVar('[caskets]SPAWNTIME') == job.spawn
        and npc:getLocalVar('[caskets]PARTYID') == job.owner
        and npc:getLocalVar('[caskets]SPAWNSTATUS') == (job.opened and 2 or 1)
end
local function unsafe(list, job)
    local workerPresent = not job.worker
    for _, member in ipairs(list) do
        if member:getID() == job.worker then
            workerPresent = activeBot(member) and member:getZoneID() == job.zone
        end
        for _, mob in pairs(member:getNotorietyList()) do
            if mob:isAlive() and mob:isEngaged() then return true end
        end
        local hp = member:getHP()
        if member:isEngaged() or (job.hp and job.hp[member:getID()] and hp < job.hp[member:getID()]) then return true end
        if member:getID() == job.worker and (member:isDead() or member:hasPreventActionEffect()) then return true end
    end
    return not workerPresent
end
local function pursuing(list, states)
    for _, member in ipairs(list) do
        local st = states and states[member:getID()]
        local h = st and st.hunt
        local target = h and h.target and GetMobByID(h.target)
        if target and target:isAlive() and target:getZoneID() == member:getZoneID() then return true end
    end
    return false
end
local function resume(list)
    for _, member in ipairs(list) do resumeUntil[member:getID()] = now() + 5 end
end
local function release(job, delay)
    if job.worker then BotStop(job.worker) end
    job.worker, job.ready, job.approached, job.hp, job.moveAt, job.deadline = nil, nil, nil, nil, nil, nil
    if job.extra and job.opened and now() < job.spawn + 180 then
        job.npc:setLocalVar('OPENED', 0)
        job.npc:setAnimationSub(4)
        job.opened = nil
    end
    job.retry = now() + delay
end
local function finish(job)
    local npc = job.npc
    npc:clearTimerQueue()
    if job.extra then job.remove(npc); return end
    npc:setUntargetable(true)
    npc:entityAnimationPacket(xi.animationString.STATUS_DISAPPEAR)
    local stamp = job.serial
    npc:timer(2000, function(chest)
        if chest:getLocalVar(PREFIX .. 'SERIAL') ~= stamp then return end
        chest:setAnimationSub(0, false)
        chest:setStatus(xi.status.DISAPPEAR)
        chest:resetLocalVars()
    end)
end
local bulk = {}
for _, name in ipairs({ 'HANDFUL_OF_STONE_ARROWHEADS', 'HANDFUL_OF_BONE_ARROWHEADS', 'HANDFUL_OF_BRONZE_BOLT_HEADS',
    'HANDFUL_OF_MYTHRIL_BOLT_HEADS', 'HANDFUL_OF_DARKSTEEL_BOLT_HEADS', 'HANDFUL_OF_SILVER_ARROWHEADS',
    'BAG_OF_YAGUDO_FLETCHINGS', 'HANDFUL_OF_PLATINUM_ARROWHEADS' }) do
    if xi.item[name] then bulk[xi.item[name]] = true end
end
-- Keep future-level gear for the current job; do not score unfamiliar Rare/Ex items
-- against the auction-house gear list, which is not a complete equipment catalogue.
local function unusableEquipment(bot, id)
    local flags = GetItemFlagsByID(id)
    if bit.band(flags, bit.bor(xi.itemFlag.RARE, xi.itemFlag.EXCLUSIVE)) == 0 then return false end
    if type(GetReadOnlyItem) ~= 'function' then return false end
    local item = GetReadOnlyItem(id)
    if not item or not (item:isType(xi.itemType.ARMOR) or item:isType(xi.itemType.WEAPON)) then return false end
    for slot = 0, 15 do
        if bot:getEquipID(slot) == id then return false end
    end
    return bot:canEquipItem(id, false) == false
end
local function rewards(worker, list, job)
    local npc = job.npc
    -- Claim the completion before giving anything. Errors must never cause a second payout.
    npc:setLocalVar(PREFIX .. 'DONE', 1)
    local obtained, discarded = 0, 0
    local ok, err = pcall(function()
        local temporary = job.temporary or (not job.extra and npc:getLocalVar('[caskets]LOOT_TYPE') == 1)
        for slot = 1, temporary and 3 or 4 do
            local key = (job.extra and '' or '[caskets]') .. (temporary and 'TEMP' or 'ITEM') .. slot
            local item = npc:getLocalVar(key)
            if item > 0 then
                local taken = false
                local rare = bit.band(GetItemFlagsByID(item), xi.itemFlag.RARE) ~= 0
                for _, recipient in ipairs(list) do
                    if activeBot(recipient) and not recipient:isDead() and recipient:getZoneID() == job.zone then
                        if temporary then
                            if not recipient:hasItem(item, xi.inv.TEMP_ITEMS) and recipient:addTempItem(item) then taken = true end
                        elseif recipient:getFreeSlotsCount() > 0 and not (rare and recipient:hasItem(item))
                            and not unusableEquipment(recipient, item) then
                            if recipient:addItem(item, not job.extra and bulk[item] and 33 or 1) then taken = true end
                        end
                    end
                    if taken then break end
                end
                npc:setLocalVar(key, 0)
                if taken then obtained = obtained + 1 else discarded = discarded + 1 end
            end
        end
        if npc:getLocalVar('[caskets]GIL_PAID') == 0 then
            local gil = npc:getLocalVar(job.extra and 'GIL' or '[caskets]GIL')
            npc:setLocalVar('[caskets]GIL_PAID', 1)
            if gil > 0 then worker:addGil(gil) end
        end
    end)
    finish(job)
    if not ok then print('[bots-caskets] reward error; chest consumed without retry: ' .. tostring(err)) end
    print(string.format('[bots-caskets] %s emptied a casket: %d item slots received, %d discarded', worker:getName(), obtained, discarded))
end
m:addOverride('xi.caskets.spawnCasket', function(player, mob, x, y, z, r)
    local list = player and group(player)
    if not list then return super(player, mob, x, y, z, r) end
    local zone = mob:getZone()
    local zoneId = player:getZoneID()
    for owner, jobs in pairs(pending[zoneId] or {}) do
        for id, entry in pairs(jobs) do
            if not valid(entry) then jobs[id] = nil end
        end
        if not next(jobs) then pending[zoneId][owner] = nil end
    end
    local before = {}
    for _, npc in ipairs(zone:queryEntitiesByName('Treasure_Casket')) do
        before[npc:getID()] = { npc:getLocalVar('[caskets]SPAWNSTATUS'), npc:getLocalVar('[caskets]SPAWNTIME') }
    end
    local since = now()
    local result = super(player, mob, x, y, z, r)
    for _, npc in ipairs(zone:queryEntitiesByName('Treasure_Casket')) do
        local previous = before[npc:getID()]
        local spawn = npc:getLocalVar('[caskets]SPAWNTIME')
        if npc:getLocalVar('[caskets]SPAWNSTATUS') == 1 and spawn >= since
            and npc:getLocalVar('[caskets]PARTYID') == player:getLeaderID()
            and (npc:getLocalVar('[caskets]ITEMS_SET') == 1 or npc:getLocalVar('[caskets]LOOT_TYPE') == 1)
            and (not previous or previous[1] == 0 or previous[2] ~= spawn) then
            serial = serial + 1
            npc:setLocalVar(PREFIX .. 'SERIAL', serial)
            npc:setLocalVar(PREFIX .. 'DONE', 0)
            local zoneId, owner = player:getZoneID(), player:getLeaderID()
            pending[zoneId] = pending[zoneId] or {}
            pending[zoneId][owner] = pending[zoneId][owner] or {}
            pending[zoneId][owner][npc:getID()] = { npc = npc, zone = zoneId, owner = owner, spawn = spawn, serial = serial, retry = 0 }
        end
    end
    return result
end)
-- Called by extra_caskets.lua only after a successful native dynamic spawn.
-- Keep its actual loot and removal callback so the zone cap and ghost fix work.
function C.trackExtra(player, npc, remove, temporary)
    if not group(player) then return false end
    serial = serial + 1
    npc:setLocalVar(PREFIX .. 'SERIAL', serial)
    npc:setLocalVar(PREFIX .. 'DONE', 0)
    local zoneId, owner = player:getZoneID(), player:getLeaderID()
    pending[zoneId] = pending[zoneId] or {}
    pending[zoneId][owner] = pending[zoneId][owner] or {}
    pending[zoneId][owner][npc:getID()] = { npc = npc, zone = zoneId, owner = owner,
        spawn = now(), serial = serial, retry = 0, extra = true, temporary = temporary, remove = remove }
    return true
end
function C.tick(bot, states)
    local zone = pending[bot:getZoneID()]
    local jobs = zone and zone[bot:getLeaderID()]
    if not jobs or not next(jobs) then
        if zone then zone[bot:getLeaderID()] = nil end
        return false
    end
    local list = group(bot)
    if not list then
        for id, job in pairs(jobs) do release(job, 5); jobs[id] = nil end
        return false
    end
    if pursuing(list, states) then
        for _, entry in pairs(jobs) do
            if entry.worker then release(entry, 5) end
        end
        return false
    end
    if now() < (resumeUntil[bot:getID()] or 0) then return false end
    local job
    for id, entry in pairs(jobs) do
        if not valid(entry) then jobs[id] = nil
        elseif entry.worker then job = entry; break
        elseif now() >= entry.retry and (not job or entry.spawn < job.spawn) then job = entry end
    end
    if not job then return false end
    if unsafe(list, job) then release(job, 5); return false end
    -- Any member can release a stalled worker, even if its own brain is no longer ticking.
    if job.deadline and now() >= job.deadline then
        release(job, 180); resume(list); return false
    end
    if not job.worker then
        -- Nearest eligible member takes the chest; the other bots hold position.
        local nearest, distance
        for _, member in ipairs(list) do
            if activeBot(member) and not member:isDead() and member:getZoneID() == job.zone and not member:hasPreventActionEffect()
                and not (xi.bots.isCasting and xi.bots.isCasting(member)) then
                local d = member:checkDistance(job.npc)
                if not nearest or d < distance then nearest, distance = member, d end
            end
        end
        if not nearest or distance > 40 then job.retry = now() + 5; return false end
        job.worker, job.approachUntil, job.hp = nearest:getID(), now() + 30, {}
        job.deadline = now() + 50
        for _, member in ipairs(list) do job.hp[member:getID()] = member:getHP(); BotStop(member:getID()) end
        BotHeal(job.worker, false)
    end
    if bot:getID() ~= job.worker then return true end
    if now() >= job.approachUntil and not job.approached then release(job, 180); resume(list); return false end
    if bot:checkDistance(job.npc) > 3 then
        if job.approached then release(job, 5); return false end
        if not job.moveAt or now() >= job.moveAt then
            local p = job.npc:getPos()
            job.moveAt = now() + 3
            if not BotMoveTo(job.worker, p.x, p.y, p.z) then release(job, 180); resume(list); return false end
        end
        return true
    end
    BotStop(job.worker)
    if not BotHeal(job.worker, false) then release(job, 5); return false end
    bot:lookAt(job.npc:getPos())
    if not job.approached then
        job.approached = true
        job.ready = now() + (not job.extra and job.npc:getLocalVar('[caskets]LOCKED') == 1 and math.random(8, 15) or math.random(1, 3))
        return true
    end
    if now() < job.ready then return true end
    -- Recheck eligibility after the delay and immediately before changing the chest.
    if not valid(job) or not group(bot) or bot:getLeaderID() ~= job.owner then jobs[job.npc:getID()] = nil; return false end
    if not job.opened then
        if job.extra then
            job.npc:setLocalVar('OPENED', 1)
        else
            xi.caskets.prepareTemporaryDrops(job.npc, job.zone)
            job.npc:setLocalVar('[caskets]LOCKED', 0)
            job.npc:setLocalVar('[caskets]SPAWNSTATUS', 2)
        end
        job.npc:setAnimationSub(1)
        job.opened, job.ready = true, now() + 1
        return true
    end
    rewards(bot, list, job)
    jobs[job.npc:getID()] = nil
    resume(list)
    return false -- Continue the normal brain on the very same tick.
end
xi.bots = xi.bots or {}
xi.bots.caskets = C
return m
