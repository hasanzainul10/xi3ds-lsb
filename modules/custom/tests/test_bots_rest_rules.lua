-- Two bot fixes, run on the real code (the functions are cut out of the files, as test_bots_synth_state.lua does):
-- 1. xi.bots.isCasting (bots.lua) compared getCurrentAction() with xi.action.MAGIC_CASTING, which does not exist
--    (the value is xi.action.category.MAGIC_CASTING = 30), so it never saw a bot casting: a party healer that stood
--    up to cure was sat down again by the party's rest step, mid-cast ("casting is interrupted", over and over).
-- 2. A party rests until everyone is at 95% HP and 90% MP (bots_hunt.lua). MP counted for every bot with any: a
--    Monk/Thief with 2 MP from Bastokan Knuckles stood at 1 of 2, which resting never refills for those jobs, and its
--    party sat for good. MP now counts only when the main or support job casts, and a party rest ends after 5 minutes.
--   luajit test_bots_rest_rules.lua <server root>
local root = assert(arg[1], 'usage: test_bots_rest_rules.lua <server root>')
local passed = 0
local failed = 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()

    return (text:gsub('\r\n', '\n'))
end

-- the text from the first match of `from` to the end of the first match of `to` after it
local function cut(text, from, to, name)
    local a = assert(text:find(from), name .. ': start not found')
    local _, b = text:find(to, a)
    assert(b, name .. ': end not found')

    return text:sub(a, b)
end

local function compile(code, name)
    return assert((loadstring or load)(code, '=' .. name))
end

-- 1. isCasting, with the real enum (scripts/enum/action.lua)
xi = { bots = {}, action = {} }
compile(readAll(root .. '/scripts/enum/action.lua'), 'action.lua')()
local bots = readAll(root .. '/modules/custom/lua/bots.lua')
compile(cut(bots, 'xi%.bots%.isCasting = function%(bot%)', '\nend\n', 'isCasting'), 'bots.lua isCasting')()

local function acting(state)
    return {
        getCurrentAction = function()
            return state
        end,
    }
end

check(xi.action.category.MAGIC_CASTING == 30, '1. the core says 30 for casting (xi.action.category.MAGIC_CASTING)')
check(xi.bots.isCasting(acting(30)) == true, '2. a bot casting (state 30) is seen as casting')
check(xi.bots.isCasting(acting(1)) == false, '3. a bot attacking (state 1) is not')
check(xi.bots.isCasting(acting(0)) == false, '4. a bot doing nothing (state 0) is not')

-- 2. the rest rules: whose MP counts, when a party sits down and gets up
local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt = HT.text(root)
local brain = {}
local consts = cut(hunt, 'local REST_BELOW_HP', 'local REST_UNTIL_MP = %d+', 'rest constants')
local rules = cut(hunt, 'function H%.usesMP%(m%)', '\nlocal function rested%(list%).-\nend\n', 'rest rules')
local loadRules = compile('local H = ...\n' .. consts .. '\n' .. rules .. '\nreturn needsRest, rested, REST_MAX', 'bots_hunt.lua rest rules')
local needsRest, rested, restMax = loadRules(brain)

local function member(job, subJob, subLvl, mp, maxMp)
    return {
        getMainJob = function()
            return job
        end,

        getSubJob = function()
            return subJob
        end,

        getSubLvl = function()
            return subLvl
        end,

        getHPP = function()
            return 100
        end,

        getMaxMP = function()
            return maxMp
        end,

        getMPP = function()
            return math.floor(mp * 100 / maxMp)
        end,
    }
end

local mnkThf = member(2, 6, 9, 1, 2)      -- Monk/Thief, 2 MP from its knuckles, at 1
local whm    = member(3, 0, 0, 120, 130)  -- White Mage, 92% MP
local whmLow = member(3, 0, 0, 40, 130)   -- White Mage, 30% MP
local mnkWhm = member(2, 3, 9, 5, 24)     -- Monk/White Mage, 20% MP

check(brain.usesMP(mnkThf) == false, '5. a MNK/THF with 2 MP from gear: its MP does not count')
check(brain.usesMP(whm) == true, '6. a White Mage: its MP counts')
check(brain.usesMP(mnkWhm) == true, '7. a MNK/WHM (it casts with its support job): its MP counts')
check(rested({ mnkThf, whm }) == true, '8. that Monk and a White Mage at 92%: the party is rested (it gets up)')
check(needsRest(nil, { mnkThf, whm }) == false, '9. ... and does not sit down for the Monk\'s MP')
check(needsRest(nil, { mnkThf, whmLow }) == true, '10. a White Mage at 30% MP: the party sits')
check(rested({ whmLow }) == false, '11. ... and stays down until she is back up')

-- the rest step itself (H.think): it ends after REST_MAX seconds whatever is left
local step = cut(hunt, '\n    if h%.phase == \'rest\' then\n', '\n        return\n    end\n', 'rest step')
local restStep = compile('local h, party, t, bot, id, rested, pets, REST_MAX = ...\n' .. step, 'bots_hunt.lua rest step')
local healed = {}
local said = {}
local realPrint = print

BotHeal = function(id, on)
    healed[#healed + 1] = on

    return true
end

print = function(line)
    said[#said + 1] = line
end

local stuck = member(3, 0, 0, 10, 130) -- a member that never gets back up (MP stuck at 7%)
local leader = {
    getName = function()
        return 'Leader'
    end,
}
local h = { phase = 'rest' }

restStep(h, { stuck }, 1000, leader, 1, rested, nil, restMax)
check(h.phase == 'rest' and healed[#healed] == true, '12. resting, a member still low: it rests on')
restStep(h, { stuck }, 1000 + restMax - 1, leader, 1, rested, nil, restMax)
check(h.phase == 'rest', '13. ... still resting just before 5 minutes')
restStep(h, { stuck }, 1000 + restMax, leader, 1, rested, nil, restMax)
check(h.phase == 'find' and healed[#healed] == false and h.restSince == nil, '14. after 5 minutes: it gets up and goes on')
check(said[1] ~= nil and said[1]:find('rested 5 minutes') ~= nil, '15. ... and says so in the log')
print = realPrint

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
