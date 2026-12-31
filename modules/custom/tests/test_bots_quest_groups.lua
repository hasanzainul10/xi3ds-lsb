-- Quest groups (bots_quests.lua). (2026-12-11)
local root = arg and arg[1] or '.'
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1; print('FAIL: ' .. label) end
end

xi = xi or {}
local players = {}
GetPlayerByID = function(id) return players[id] end
BotChat, BotMoveTo, BotHeal, BotIsMoving = function() end, function() end, function() end, function() return false end
local Q = dofile(root .. '/modules/custom/lua/bots_quests.lua')
local state = {}
Q.setup(state, {}, {})

local function bot(id, job, lvl)
    local b = { getID = function() return id end, getMainJob = function() return job end, getMainLvl = function() return lvl end,
                isAlive = function() return true end, getName = function() return 'B' .. id end }
    players[id] = b
    return b
end
local item = { file = 'quests/sandoria/Lizard_Skins.lua', name = 'Lizard Skins', giver = { x = 0, y = 0, z = 0, zone = 230 } }
local other = { file = 'quests/sandoria/Other.lua', name = 'Other', giver = { x = 0, y = 0, z = 0, zone = 230 } }

-- a leader waiting with room, on the same quest
local lead = bot(1, 1, 20)
state[1] = { quest = { phase = 'talk', item = item, group = { want = 2 } } }
local b2 = bot(2, 6, 22)
check(Q.groupToJoin(b2, { item = item }) == lead, 'a bot on the same quest, 2 levels apart: it joins the waiting one')
check(Q.groupToJoin(b2, { item = other }) == nil, '... not one on another quest')
local b3 = bot(3, 6, 27)
check(Q.groupToJoin(b3, { item = item }) == nil, '... not 7 levels apart')
state[2] = { quest = { phase = 'with', groupWith = 1, item = item } }
check(#Q.joined(1) == 1, 'the leader counts the one that joined')
local b4 = bot(4, 1, 19)
state[4] = { quest = { phase = 'with', groupWith = 1, item = item } }
check(Q.groupToJoin(bot(5, 1, 20), { item = item }) == nil, 'a full group (2 wanted, 2 joined): no more')
state[1].quest.group = nil
check(Q.groupToJoin(bot(6, 1, 20), { item = item }) == nil, 'a leader no longer waiting: nobody joins it')

-- the wish
local hardN, hardAll, easyN = 0, true, 0
for _ = 1, 200 do
    local n, hard = Q.groupWish(bot(7, 1, 20))
    hardAll = hardAll and hard and n >= 1 and n <= 2
    local m = Q.groupWish(bot(8, 1, 8))
    easyN = easyN + (m > 0 and 1 or 0)
end
check(hardAll, 'a Lv20 Warrior: a hard errand, always 1 or 2 more wanted')
check(easyN > 30 and easyN < 120, 'a Lv8 Warrior: company now and then (' .. easyN .. ' of 200)')
check(select(2, Q.groupWish(bot(9, 4, 8))) == true, 'a Lv8 Black Mage: a hard one (it does not melee)')
check(Q.groupWish(bot(10, 9, 30)) == 0, 'a Beastmaster: its pet is its company')

print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
