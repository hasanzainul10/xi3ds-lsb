-- (2026-12-12) a bot alone rests more (H.needsRest / H.rested), and the night monsters (H.nightNow / nightStrong /
-- nightRisk, bots_night_data.lua) (Bogy, a night ghost, killed 27 bots at camps chosen in the day).
local root = arg and arg[1] or '.'
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1; print('FAIL: ' .. label) end
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt = HT.text(root)
local function slice(from, to)
    local a = hunt:find(from, 1, true)
    local b = hunt:find(to, a, true)
    assert(a and b, 'not found: ' .. from)
    return hunt:sub(a, b - 1)
end

xi = { effect = { POISON = 3 } }
local H = {}
-- the rest rule
local rest = slice('function H.usesMP(m)', '-- (2026-12-04) a mage with nothing to shoot')
assert((loadstring or load)('local H, REST_BELOW_HP, REST_BELOW_MP, REST_UNTIL_HP, REST_UNTIL_MP = ...\n' .. rest, '=rest'))(H, 55, 40, 95, 90)
local function body(job, hp, mp, poison)
    return { getMainJob = function() return job end, getSubJob = function() return 0 end, getSubLvl = function() return 0 end,
             getMaxMP = function() return job == 4 and 100 or 0 end, getHPP = function() return hp end, getMPP = function() return mp end,
             hasStatusEffect = function(_, e) return poison and e == 3 end }
end
local THF, BLM = 6, 4
check(H.needsRest(nil, { body(THF, 67, 0) }) == true, 'alone at 67% HP (the Lv7 Thief that pulled again): it rests')
check(H.needsRest(nil, { body(THF, 96, 0) }) == false, 'alone at 96%: it pulls')
check(H.needsRest(nil, { body(THF, 100, 0, true) }) == true, 'alone and poisoned: it waits it out')
check(H.rested({ body(THF, 97, 0) }) == false, 'alone: rested at 100% only')
check(H.rested({ body(THF, 100, 0) }) == true, '... at 100%: done')
check(H.rested({ body(BLM, 100, 92) }) == false, 'a Black Mage alone: MP to 100% too')
check(H.rested({ body(THF, 100, 0, true) }) == false, '... and not while poisoned')
local six = {}
for i = 1, 6 do six[i] = body(THF, 67, 0) end
check(H.needsRest(nil, six) == false, 'a party at 67%: as before (it rests under 55%)')

-- the night
local night = slice('H.NIGHT_AHEAD = 2', 'H.NODE_ROAM = 15')
assert((loadstring or load)('local H = ...\n' .. night, '=night'))(H)
local hour = 12
VanadielHour = function() return hour end
H.nightData = { [103] = { { -700, 163, 28, 29, 'Bogy', 'at_night' }, { 0, 0, 10, 12, 'Ghost', 'at_evening' } } }
hour = 12
check(H.nightRisk(103, { x = -756, z = 210 }, 25) == nil, 'noon: the Bogy spot is fine')
hour = 18
check(H.nightRisk(103, { x = -756, z = 210 }, 25) ~= nil, '18:00, night at 20:00: the Bogy spot is not (where the party died)')
hour = 2
check(H.nightRisk(103, { x = -756, z = 210 }, 25) ~= nil, '2:00: still night')
hour = 4
check(H.nightRisk(103, { x = -756, z = 210 }, 25) == nil, '4:00: day again')
hour = 21
check(H.nightRisk(103, { x = -756, z = 210 }, 30) == nil, 'a party it does not outlevel by enough? the level asked for (30) is over the Bogy: fine')
check(H.nightRisk(103, { x = -500, z = 210 }, 25) == nil, '200 yalms away: fine')
hour = 17
check(#H.nightStrong(103, 1) == 1, '17:00: the evening Ghost counts, not yet the Bogy')

print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
