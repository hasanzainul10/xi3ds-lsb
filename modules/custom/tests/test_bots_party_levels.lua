-- (2026-12-09) bots_hunt.lua: the monsters a bot party of 3+ takes, run on the real code (cut out of the file, as
-- test_bots_rest_rules.lua does). Exp goes by the party's HIGHEST member (decent challenge or harder to it), safety by
-- its guard (the lower of its tank and its healer: at most GUARD_CAP over) and its weakest member (at most LOW_CAP over).
-- (Caps lowered after the 14:44 session: for six, guard +3 and weakest +5; were +6 and +8.)
--   luajit test_bots_party_levels.lua <server root>
local root = assert(arg[1], 'usage: test_bots_party_levels.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n')
    end
end

local function cut(text, from, to, name)
    local a = assert(text:find(from), name .. ': start not found')
    local _, b = text:find(to, a)
    assert(b, name .. ': end not found')
    return text:sub(a, b)
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt = HT.text(root)
local code = cut(hunt, 'local LEVEL_CAP = ', 'function H%.partyLevels%(party, h%).-\nend\n', 'level rules')
local load = assert((loadstring or load)([[
local H, CHECK_FLOOR, TANK_JOBS, HEAL_JOBS, jobOf = ...
]] .. code .. '\nreturn levelRange, partyFit', '=bots_hunt.lua level rules'))

local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK' }
local H = {}
local levelRange, partyFit = load(H, 3, { PLD = 1, NIN = 1, WAR = 2 }, { WHM = 1, RDM = 2 }, function(b)
    return b.job
end)

-- /check by level difference (about the game's at these levels): 3 decent challenge ... 7 incredibly tough
local function checkOf(diff)
    if diff <= -6 then return 1 elseif diff <= -4 then return 2 elseif diff <= -1 then return 3 elseif diff == 0 then return 4
    elseif diff <= 2 then return 5 elseif diff <= 4 then return 6 end
    return 7
end

local function bot(job, lvl)
    return {
        job = job, lvl = lvl,
        isAlive = function() return true end,
        getMainLvl = function(self) return self.lvl end,
        checkDifficulty = function(self, mob) return checkOf(mob.lvl - self.lvl) end,
    }
end

local function mob(lvl)
    return { lvl = lvl, getMainLvl = function(self) return self.lvl end }
end

local function fits(party, levels, lvl)
    local weakest = party[1]
    for _, m in ipairs(party) do
        if m.lvl < weakest.lvl then weakest = m end
    end

    return partyFit(weakest, mob(lvl), #party, weakest.lvl, levels) ~= nil
end

-- 1. Example: a Lv11 with five Lv14s (the tank and the healer Lv14)
local p1 = { bot('THF', 11), bot('WAR', 14), bot('WHM', 14), bot('BLM', 14), bot('RDM', 14), bot('MNK', 14) }
local L1 = H.partyLevels(p1)
check(L1 and L1.low == 11 and L1.high == 14 and L1.guard == 14, '1. its levels: lowest 11, highest 14, guard 14', L1 and (L1.low .. ' ' .. L1.high .. ' ' .. L1.guard))
check(L1 and L1.cap == 16, '1. at most Lv16 (weakest 11 + 5; tank 14 + 3 = 17)', L1 and L1.cap)
local lo, hi = levelRange(11, 6, L1)
check(hi == 16, '1. the level window goes up to 16', hi)
check(not fits(p1, L1, 10), '1. a Lv10 monster: easy prey to its Lv14s (little or no exp)')
check(fits(p1, L1, 13) and fits(p1, L1, 15) and fits(p1, L1, 16), '1. Lv13 to Lv16 fit')
check(not fits(p1, L1, 17), '1. Lv17 is too much for its Lv11')
check(fits(p1, nil, 11) and not fits(p1, nil, 18), '1. before: by its Lv11 only, Lv11 fit and Lv18 did not')

-- 2. the tank is the low one: the monsters go by it
local p2 = { bot('WAR', 11), bot('WHM', 14), bot('THF', 14), bot('BLM', 14), bot('RDM', 14), bot('MNK', 14) }
local L2 = H.partyLevels(p2)
check(L2 and L2.guard == 11 and L2.cap == 14, '2. a Lv11 tank: guard 11, at most Lv14', L2 and (L2.guard .. ' ' .. L2.cap))

-- 3. a Paladin tanks before a Warrior; the healer counts too
local p3 = { bot('WAR', 16), bot('PLD', 13), bot('WHM', 15), bot('BLM', 15), bot('THF', 15), bot('MNK', 15) }
local L3 = H.partyLevels(p3)
check(L3 and L3.guard == 13 and L3.cap == 16, '3. the Paladin Lv13 is the guard (the Warrior Lv16 is not): at most Lv16', L3 and (L3.guard .. ' ' .. L3.cap))

-- 4. no tank, no healer: the weakest member is the guard
local p4 = { bot('THF', 12), bot('BLM', 15), bot('MNK', 15) }
local L4 = H.partyLevels(p4)
check(L4 and L4.guard == 12 and L4.cap == 12, '4. three with no tank: guard 12, at most Lv12 (12 + 0)', L4 and (L4.guard .. ' ' .. L4.cap))

-- 5. too spread out for both rules: the weakest member's /check again (relax)
local p5 = { bot('WAR', 8), bot('WHM', 17), bot('BLM', 17), bot('THF', 17), bot('MNK', 17), bot('RDM', 17) }
local L5 = H.partyLevels(p5)
check(L5 and L5.relax == true and L5.cap == 11, '5. a Lv8 tank with Lv17s: at most Lv11, relaxed', L5 and (tostring(L5.relax) .. ' ' .. L5.cap))
check(fits(p5, L5, 10) and not fits(p5, L5, 12), '5. Lv10 fits (decent or harder to the Lv8), Lv12 does not')

-- 6. fewer than 3 standing, or a Level Sync party: nil (as before)
check(H.partyLevels({ bot('WAR', 14), bot('WHM', 14) }) == nil, '6. two members: nil')
check(H.partyLevels(p1, { sync = true }) == nil, '6. a Level Sync party: nil')
local dead = bot('MNK', 30); dead.isAlive = function() return false end
local L6 = H.partyLevels({ bot('WAR', 14), bot('WHM', 14), bot('THF', 14), dead })
check(L6 and L6.high == 14, '6. a fallen member does not count', L6 and L6.high)

-- 7. (2026-12-09) why this spot: the camp finder's note for the CAMP line (H.noteCamp)
assert((loadstring or load)('local H = ...\n' .. cut(hunt, 'H%.campWhy = {}', 'function H%.noteCamp.-\nend\n', 'noteCamp'), '=noteCamp'))(H)
local crab = { getName = function() return 'Snipper' end, getMainLvl = function() return 19 end }
H.noteCamp(103, { x = 1, z = 2 }, { fit = 14, draw = 'higher', from = 18, to = 20, low = 15, tries = 1 }, crab, 120, 0, 80, true)
local w = H.campWhy[#H.campWhy]
check(w and w.text == 'beside Snipper Lv19, the 4-in-10 draw for tougher ones: Lv18-20 (the lowest it fits: Lv15), 14 monsters fit it in the zone, 1 try, 80+ yalms from other camps, no aggressive monster near',
    '7. a clean spot: its monster, the level group drawn, tries, spacing', w and w.text)
H.noteCamp(103, { x = 1, z = 2 }, { fit = 3, draw = 'lowest', from = 15, to = 17, low = 15, tries = 24 }, crab, 41.6, 2, 80, false)
w = H.campWhy[#H.campWhy]
check(w and w.text:find('the lowest it fits: Lv15-17, 3 monsters fit it in the zone, 24 tries, no clear spot: the best one, 41 yalms from the nearest camp (wanted 80), 2 aggressive near', 1, true),
    '7. no clear spot: the best of its tries, and why it is not clear', w and w.text)

io.write(string.format('%d passed, %d failed\n', passed, failed))
if failed > 0 then os.exit(1) end
