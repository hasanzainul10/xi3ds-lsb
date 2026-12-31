-- luajit modules/custom/tests/test_trial_whispers.lua .  (no live server)
local root = (arg[1] or '.') .. '/scripts/'
local sequence = 0
local function ids()
    return setmetatable({}, { __index = function(t, k)
        sequence = sequence + 1
        rawset(t, k, sequence)
        return sequence
    end })
end

xi =
{
    zone = ids(), item = ids(), keyItem = ids(), title = ids(), questStatus = ids(), nation = ids(),
    questLog = ids(), quest = { id = { windurst = ids(), bastok = ids(), outlands = ids(), otherAreas = ids(), sandoria = ids() } },
    fameArea = ids(), job = ids(), battlefield = { id = ids() }, magic = { spell = ids() },
    settings = { main = { GIL_RATE = 1 } },
}
zones = setmetatable({}, { __index = function() return { text = ids() } end })
Quest = {}
function Quest:new() return setmetatable({}, { __index = self }) end
function Quest:event(n) return n end
function Quest:progressEvent(n) return n end
function Quest:complete(p) p:completeQuest() end
function Quest:setTimedVar(p) p.timer = true end
function JstMidnight() return 101 end
function NextJstDay() return 101 end
dofile(root .. 'globals/npc_util.lua')

local checks = 0
local function check(ok, why)
    assert(ok, why)
    checks = checks + 1
end

local function makePlayer(key, free, refuse)
    local p = { key = key, rewards = 0, completed = 0, writes = 0 }
    function p:delKeyItem(k) assert(self.key == k) self.key = nil end
    function p:getFreeSlotsCount() return free end
    function p:hasJob() return true end
    function p:getZoneID() return 1 end
    function p:messageSpecial() end
    function p:addItem(item)
        self.writes = self.writes + 1
        if refuse then return nil end
        self.item = type(item) == 'table' and item.id or item
        self.rewards = self.rewards + 1
        return true
    end
    function p:getGil() return self.gil or 100 end
    function p:addGil(n)
        assert(n == 10000 or n == 15000)
        if refuse then return end
        self.gil = self:getGil() + n
        self.rewards = self.rewards + 1
    end
    function p:hasSpell(id) return self.spell == id or self.known end
    function p:addSpell(id)
        assert(id)
        if refuse then return end
        self.spell = id
        self.rewards = self.rewards + 1
    end
    function p:messageText() end
    function p:getNation() return -1 end
    function p:addKeyItem(id) if not refuse then self.extra = id end end
    function p:hasKeyItem(k) return self.key == k or self.extra == k end
    function p:addFame() end
    function p:addTitle() end
    function p:completeQuest() self.completed = self.completed + 1 end
    function p:setCharVar() self.timer = true end
    return p
end

local trials =
{
    { 'quests/bastok/Trial_by_Earth',                  252, 'TREMORS', xi.zone.PORT_BASTOK },
    { 'quests/outlands/Trial_by_Fire',                 273, 'FLAMES',  xi.zone.KAZHAM },
    { 'zones/Norg/npcs/Edal-Tahdal',                   112, 'TIDES' },
    { 'zones/Mhaura/npcs/Ripapa',                    10019, 'STORMS' },
    { 'zones/Northern_San_dOria/npcs/Gulmama',         709, 'FROST' },
    { 'zones/Rabao/npcs/Agado-Pugado',                 69, 'GALES' },
}
for _, row in ipairs(trials) do
    local path, cs, key, zone = row[1], row[2], xi.keyItem['WHISPER_OF_' .. row[3]], row[4]
    local script = dofile(root .. path .. '.lua')
    local finish = zone and script.sections[2][zone].onEventFinish[cs] or script.onEventFinish
    for _, option in ipairs({ 0, -1, 7, 1073741824 }) do
        local p = makePlayer(key, 1)
        finish(p, cs, option)
        check(p.key == key and p.writes == 0 and not p.timer and p.rewards == 0 and p.completed == 0, path .. ' cancel')
    end
    for free = 0, 1 do
        local p = makePlayer(key, free, true)
        finish(p, cs, 1)
        check(p.key == key and not p.timer and p.rewards == 0 and p.completed == 0, path .. ' grant failed')
    end
    for option = 5, 6 do
        local p = makePlayer(key, 0, true)
        finish(p, cs, option)
        check(p.key == key and not p.timer and p.completed == 0, path .. ' void grant failed ' .. option)
    end
    local known = makePlayer(key, 0)
    known.known = true
    finish(known, cs, 6)
    check(known.key == key and known.rewards == 0, path .. ' duplicate spell')
    for option = 1, 6 do
        local p = makePlayer(key, option < 5 and 1 or 0)
        finish(p, cs, option)
        check(not p.key and p.timer and p.rewards == 1 and p.completed == 1, path .. ' reward ' .. option)
        if option <= 4 then check((p.item or 0) > 0, path .. ' item') end
        finish(p, cs, option)
        check(p.rewards == 1 and p.completed == 1, path .. ' stale callback')
    end
end

local moon = dofile(root .. 'quests/windurst/The_Moonlit_Path.lua')
local reward = moon.sections[2][xi.zone.WINDURST_WATERS].onEventFinish[846]
local moonKey = xi.keyItem.WHISPER_OF_THE_MOON
local bauble = xi.keyItem.MOON_BAUBLE
local win = moon.sections[2][xi.zone.FULL_MOON_FOUNTAIN].onEventFinish[32001]
for _, failed in ipairs({ false, true }) do
    local postFight = makePlayer(bauble, 0, failed)
    function postFight:getLocalVar() return xi.battlefield.id.MOONLIT_PATH end
    win(postFight, 32001, 0)
    check(postFight:hasKeyItem(failed and bauble or moonKey), 'win retains bauble until the moon whisper is present')
    check(not postFight:hasKeyItem(failed and moonKey or bauble), 'win only exchanges one key item')
end
for option = 6, 8 do
    local failed = makePlayer(moonKey, 0, true)
    local failedKey = failed.hasKeyItem
    function failed:hasKeyItem(id) return id == xi.keyItem.TRAINERS_WHISTLE or failedKey(self, id) end
    reward(failed, 846, option)
    check(failed.key == moonKey and failed.completed == 0, 'moon failed grant ' .. option)
    -- (a reward the menu does not offer: the pact without Summoner, the mount without the Trainer's Whistle)
    if option > 6 then
        local hidden = makePlayer(moonKey, 0)
        function hidden:hasJob() return false end
        reward(hidden, 846, option)
        check(hidden.key == moonKey and hidden.rewards == 0 and hidden.completed == 0, 'moon hidden ' .. option)
    end
    local granted = makePlayer(moonKey, 0)
    local hasKey = granted.hasKeyItem
    function granted:hasKeyItem(id) return id == xi.keyItem.TRAINERS_WHISTLE or hasKey(self, id) end
    reward(granted, 846, option)
    check(not granted.key and granted.completed == 1, 'moon granted ' .. option)
end
local exchange = moon.sections[2][xi.zone.WINDURST_WATERS].onEventFinish[844]
local p = makePlayer(nil, 1)
local held, refuse, removed = {}, false, 0
function p:hasKeyItem(id) return held[id] end
function p:addKeyItem(id) if not refuse then held[id] = true end end
function p:delKeyItem(id) held[id] = nil removed = removed + 1 end
for _, row in ipairs(trials) do held[xi.keyItem['WHISPER_OF_' .. row[3]]] = true end
local flames = xi.keyItem.WHISPER_OF_FLAMES
held[flames] = nil
exchange(p, 844, 0)
check(not held[bauble] and removed == 0, 'all six must still be held at confirmation')
held[flames], refuse = true, true
exchange(p, 844, 0)
check(not held[bauble] and removed == 0, 'failed bauble grant keeps whispers')
refuse = false
exchange(p, 844, 1)
check(not held[bauble] and removed == 0, 'cancel preserves all six')
exchange(p, 844, 0)
check(held[bauble] and removed == 6, 'successful exchange')
for _, row in ipairs(trials) do held[xi.keyItem['WHISPER_OF_' .. row[3]]] = true end
exchange(p, 844, 0)
check(held[bauble] and removed == 6, 'duplicate exchange preserves new whispers')
print('Trial whisper checks passed', checks)
