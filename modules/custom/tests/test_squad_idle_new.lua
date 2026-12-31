-- The squad option Idle (!squad idle) for New squadmates: a calm emote now and then while you stand still. The bots' emotes
-- (bots_social.lua) ask the squad (squad.lua xi.squad.idleEmote) through the V2 party services (v2/party.lua).
--   luajit test_squad_idle_new.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_idle_new.lua <server folder>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

local clock = 100000
os.time = function()
    return clock
end

local emotes = {}
xi = { emote = { BOW = 1, WAVE = 8, JOY = 11, STAGGER = 18, SIGH = 19, THINK = 32, HURRAY = 43 }, emoteMode = { MOTION = 2 },
       objType = { PC = 1 }, animation = { NONE = 0, HEALING = 33 }, bots = { isCasting = function() return false end } }

local function char(id, name, bot)
    local c = { id = id, vars = {}, charVars = {}, engaged = false, anim = 0, x = 0, bot = bot }
    c.getID = function() return id end
    c.getName = function() return name end
    c.getObjType = function() return 1 end
    c.isAlive = function() return true end
    c.isDead = function() return false end
    c.isEngaged = function() return c.engaged end
    c.getZoneID = function() return 100 end
    c.getZone = function() return nil end
    c.getPos = function() return { x = c.x, y = 0, z = 0 } end
    c.getHPP = function() return 100 end
    c.getMainLvl = function() return 10 end
    c.getMainJob = function() return 1 end
    c.getAnimation = function() return c.anim end
    c.getLocalVar = function(_, key) return c.vars[key] or 0 end
    c.setLocalVar = function(_, key, value) c.vars[key] = value end
    c.getCharVar = function(_, key) return c.charVars[key] or 0 end
    c.timer = function() end
    return c
end

local you, mate, guest = char(1, 'You', false), char(2, 'Lina', true), char(3, 'Guest', true)
local party = { you, mate, guest }
for _, member in ipairs(party) do
    member.getParty = function() return party end
end

GetPlayerByID = function(id) return party[id] end
GetPlayerByName = function() return nil end
BotIsBot = function(id) return party[id].bot end
BotIsMoving = function() return false end
BotEmote = function(id) emotes[#emotes + 1] = { id = id, at = clock } end
xi.recruits = { mateOf = function(id) return id == 2 and 7 or nil end, ownerOf = function(id) return id == 2 and 1 or nil end }

-- the option and "how long have you stood still" as squad.lua has them
SQUAD_IDLEFUN = { EMOTE_AFTER = 20, EMOTE_GAP = { 30, 90 }, on = function(master) return master:getCharVar('SQUAD_IDLE_OFF') ~= 1 end }
SQUAD_IDLEREST = { playerStill = function(master, now)
    if master.vars.SQUAD_STILL_AT == nil or master.x ~= master.stoodAt then
        master.vars.SQUAD_STILL_AT, master.stoodAt = now, master.x
    end

    return now - master.vars.SQUAD_STILL_AT >= 5
end }
SQUAD_F18 = { partyFighting = function() return false end }

package.preload['modules/custom/v2/party'] = function()
    return assert(loadfile(string.format('%s/modules/custom/v2/party.lua', SERVER)))() or true
end

-- the squad's own part, as it stands in squad.lua
local f = assert(io.open(string.format('%s/modules/custom/lua/squad.lua', SERVER), 'rb'))
local squad = f:read('*a'):gsub('\r\n', '\n')
f:close()
local service = squad:match('\n(SQUAD_IDLE_CALM = .-\n)')
local from = squad:find('\nxi.squad.idleEmote = function', 1, true)
xi.squad = {}
if service ~= nil and from ~= nil then
    assert(loadstring(string.format('%s%s', service, squad:sub(from, select(2, squad:find('\nend\n', from, true))))))()
end

local social = assert(loadfile(string.format('%s/modules/custom/lua/bots_social.lua', SERVER)))()
social.setup({})
local st = { [2] = {}, [3] = {} }
local function run(seconds)
    emotes = {}
    for _ = 1, seconds do
        clock = clock + 1
        social.tick(mate, st[2])
        social.tick(guest, st[3])
    end

    return emotes
end

check(#run(18) == 0, 'nothing in the first 20 seconds you stand still')
local done = run(600)
check(#done >= 5 and #done <= 20, string.format('then one every 30 to 90 seconds (%d in 10 minutes)', #done))
local own, gap = true, true
for i, e in ipairs(done) do
    own = own and e.id == 2
    gap = gap and (i == 1 or e.at - done[i - 1].at >= 30)
end

check(#done > 0 and own, 'only your squadmate, not an invited bot player')
check(gap, 'never closer than 30 seconds')

you.charVars.SQUAD_IDLE_OFF = 1
check(#run(600) == 0, '!squad idle off: none')
you.charVars.SQUAD_IDLE_OFF = 0
guest.engaged = true
check(#run(600) == 0, 'none while a party member fights')
guest.engaged = false
mate.anim = 33
check(#run(600) == 0, 'none while it rests')
mate.anim = 0
emotes = {}
for _ = 1, 300 do
    you.x = you.x + 3
    clock = clock + 1
    social.tick(mate, st[2])
end

check(#emotes == 0, 'none while you walk')
check(#run(600) > 0, 'and again once you stand still')

print(string.format('squad_idle_new: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
