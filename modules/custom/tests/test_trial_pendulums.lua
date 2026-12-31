-- luajit modules/custom/tests/test_trial_pendulums.lua .  (offline)
local root = (arg[1] or '.') .. '/scripts/'
local n, checks = 0, 0
local function ids()
    return setmetatable({}, { __index = function(t, key)
        n = n + 1
        rawset(t, key, n)
        return n
    end })
end
xi = {
    zone = ids(), item = ids(), keyItem = ids(), questLog = ids(), fameArea = ids(),
    quest = { id = { outlands = ids(), windurst = ids(), otherAreas = ids(), sandoria = ids() } },
    questStatus = { QUEST_AVAILABLE = 0, QUEST_ACCEPTED = 1, QUEST_COMPLETED = 2 },
}
zones = setmetatable({}, { __index = function() return { text = ids() } end })
dofile(root .. 'globals/npc_util.lua')
local function check(ok, what)
    checks = checks + 1
    assert(ok, what)
end
local function player(free, refuse)
    local p = { held = {}, items = {}, vars = {}, trial = 1 }
    function p:getZoneID() return 1 end
    function p:getFreeSlotsCount() return free end
    function p:addItem(item)
        if refuse then return nil end
        self.items[type(item) == 'table' and item.id or item] = true
        return true
    end
    function p:messageSpecial() end
    function p:startEvent(id) self.event = id end
    function p:hasItem(id) return self.items[id] end
    function p:hasKeyItem(id) return self.held[id] end
    function p:addKeyItem(id) self.held[id] = true end
    function p:getQuestStatus(log)
        if log == xi.questLog.WINDURST then return 1 end
        return self.trial
    end
    function p:getFameLevel() return 0 end
    function p:getCharVar(key) return self.vars[key] or 0 end
    function p:setCharVar(key, value) self.vars[key] = value end
    return p
end

local wind = dofile(root .. 'zones/Rabao/npcs/Agado-Pugado.lua')
local p = player(1)
p.vars.CarbuncleDebacleProgress = 6
p.items[xi.item.WIND_PENDULUM] = true
wind.onTrigger(p)
check(p.event == 107, 'an already accepted Trial by Wind still offers its lost fork')
wind.onEventFinish(p, 107, 0)
check(p:hasKeyItem(xi.keyItem.TUNING_FORK_OF_WIND) and p.vars.CarbuncleDebacleProgress == 6, 'fork only')
wind.onTrigger(p)
check(p.event == 88, 'holding the fork restores the AF reminder')
p.held = { [xi.keyItem.WHISPER_OF_GALES] = true }
wind.onTrigger(p)
check(p.event == 88, 'a held whisper never gets a second fork')
p.trial, p.held = 0, {}
wind.onTrigger(p)
check(p.event == 88, 'no early trial start')
p.trial, p.items = 1, {}
wind.onTrigger(p)
check(p.event == 87, 'missing pendulum retains priority')

for _, row in ipairs({
    { wind, 86, 87, 'CarbuncleDebacleProgress', 6, xi.item.WIND_PENDULUM },
    { dofile(root .. 'zones/Mhaura/npcs/Ripapa.lua'), 10022, 10023, 'CarbuncleDebacleProgress', 3, xi.item.LIGHTNING_PENDULUM },
    { dofile(root .. 'zones/Northern_San_dOria/npcs/Gulmama.lua'), 713, 712, 'ClassReunionProgress', 5, xi.item.ICE_PENDULUM },
}) do
    for _, event in ipairs({ row[2], row[3] }) do
        local interrupted = player(0, true)
        interrupted.vars[row[4]] = row[5] - 1
        interrupted.items[row[6]] = true
        interrupted.addItem = function() error('duplicate pendulum') end
        row[1].onEventFinish(interrupted, event, 0)
        check(interrupted.vars[row[4]] == row[5], 'held pendulum recovers interrupted event ' .. event)
        for _, failure in ipairs({ 'none', 'full', 'refused' }) do
            local user = player(failure == 'full' and 0 or 1, failure == 'refused')
            local step = event == row[2] and row[5] - 1 or row[5]
            user.vars[row[4]] = step
            row[1].onEventFinish(user, event, 0)
            check(user.vars[row[4]] == (failure == 'none' and row[5] or step), 'progress on ' .. event .. ' ' .. failure)
            check((user:hasItem(row[6]) == true) == (failure == 'none'), 'pendulum on ' .. event .. ' ' .. failure)
        end
    end
end
print('Trial and AF checks passed', checks)
