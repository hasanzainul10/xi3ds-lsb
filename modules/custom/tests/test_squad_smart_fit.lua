-- "Regen to fit" and "Curaga to fit" (squad_smart.lua S.regenFit, S.curagaFit), 2026-12-26. No game, no database: the module with
-- small stand-ins and the real scripts/globals/spells/enhancing_spell.lua; the Curaga table is compared with the spell scripts.
--   luajit modules/custom/tests/test_squad_smart_fit.lua <server root>
local ROOT = arg and arg[1] or '.'
local passed, failed = 0, 0
local function check(c, label)
    if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end
end
local function readAll(path)
    local f = io.open(path, 'rb')
    if not f then return '' end
    local s = f:read('*a')
    f:close()
    return (s:gsub('\r\n', '\n'))
end

-- ---------------------------------------------------------------- stand-ins: a number for every name asked for
local function names(start)
    local n = start
    return setmetatable({}, { __index = function(t, k) n = n + 1 rawset(t, k, n) return n end })
end
local clock = 1000
os.time = function() return clock end
xi = {
    mod = names(0), skill = names(0), effect = names(0), merit = names(0), jp = names(0), effectFlag = { ERASABLE = 2 }, objType = { PC = 1 },
    job = { WHM = 3, RDM = 5, SCH = 20 }, magic = { spell = names(100), spellGroup = { WHITE = 1 } },
    settings = { main = { CURE_POWER = 1 } },
}
utils = { clamp = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end }
local E, SP, M = xi.effect, xi.magic.spell, xi.mod
local _ = SP.CURE_VI
dofile(ROOT .. '/scripts/globals/spells/enhancing_spell.lua')

local levels = {}
local radius = 10
GetSpell = function(id)
    return { getLevel = function(_, job) return (levels[id] or {})[job] or 0 end, getSpellGroup = function() return 1 end, getSkillType = function() return 1 end,
             getRadius = function() return radius end, getCastTime = function() return 2000 end, getElement = function() return 7 end }
end
local W, D, H = 3, 5, 20
for name, l in pairs({
    REGEN = { [W] = 21, [D] = 21, [H] = 18 }, REGEN_II = { [W] = 44, [H] = 37 }, REGEN_III = { [W] = 66, [H] = 59 }, REGEN_IV = { [W] = 86 },
    CURAGA = { [W] = 16 }, CURAGA_II = { [W] = 31 }, CURAGA_III = { [W] = 51 }, CURAGA_IV = { [W] = 71 }, CURAGA_V = { [W] = 91 },
}) do
    levels[SP[name]] = l
end

local nextId, party = 0, {}
local function entity(t)
    nextId = nextId + 1
    local e = { id = nextId, job = t.job or 1, lvl = t.lvl or 75, sub = t.sub or 0, mob = t.mob, hp = t.hp or 1000, max = t.max or 1000, x = t.x or 0,
                zone = 1, effects = {}, vars = {}, on = {}, mods = {}, merits = {} }
    function e:getID() return self.id end
    function e:isMob() return self.mob == true end
    function e:isPet() return false end
    function e:getObjType() return 1 end
    function e:getZoneID() return self.zone end
    function e:getHP() return self.hp end
    function e:getMaxHP() return self.max end
    function e:getMod(m) return self.mods[m] or 0 end
    function e:getMerit(m) return self.merits[m] or 0 end
    function e:getJobPointLevel() return 0 end
    function e:getStat() return 90 end
    function e:getSkillLevel() return 256 end
    function e:hasSpell() return true end
    function e:getMainJob() return self.job end
    function e:getMainLvl() return self.lvl end
    function e:getSubJob() return self.sub end
    function e:getSubLvl() return math.floor(self.lvl / 2) end
    function e:hasStatusEffect(id) return self.effects[id] ~= nil end
    function e:getPartyWithTrusts() return party end
    function e:checkDistance(o) return math.abs(self.x - o.x) end
    function e:getLocalVar(n) return self.vars[n] or 0 end
    function e:setLocalVar(n, v) self.vars[n] = v end
    function e:addListener(event, _, fn) self.on[event] = fn end
    party[#party + 1] = not t.mob and e or nil
    return e
end

local S = dofile(ROOT .. '/modules/custom/lua/squad_smart.lua')
local function spells(caster, target, kind, value) -- as the map server asks: 1, 2, 3 ... until 0
    local out, n = {}, 1
    while n < 20 do
        local id = S.spell(caster, target, S.arg(kind, value), n)
        if id == 0 then break end
        for name, sid in pairs(SP) do
            if sid == id then out[#out + 1] = name end
        end
        n = n + 1
    end

    return table.concat(out, ' ')
end

-- ---------------------------------------------------------------- the Curaga table is the spell scripts'
for index, name in ipairs({ 'curaga', 'curaga_ii', 'curaga_iii', 'curaga_iv', 'curaga_v' }) do
    local text, tier = readAll(ROOT .. '/scripts/actions/spells/white/' .. name .. '.lua'), S.CURAGA_TIERS[index]
    check(tier.spell == name:upper() and tonumber(text:match('local minCure = (%d+)')) == tier.min, name .. ': the lowest heal')
    local rows = { { 0, tonumber(text:match('local divisor = ([%d%.]+)')), tonumber(text:match('local constant = ([%d%.]+)')) } }
    for over, div, const in text:gmatch('power > (%d+) then%s+divisor =%s+([%d%.]+)%s+constant = ([%d%.]+)') do
        rows[#rows + 1] = { tonumber(over), tonumber(div), tonumber(const) }
    end

    table.sort(rows, function(a, b) return a[1] > b[1] end)
    local same = #rows == #tier.rows
    for i, row in ipairs(rows) do
        for n = 1, 3 do same = same and row[n] == (tier.rows[i] or {})[n] end
    end

    check(same, name .. ': every row (above, divisor, constant)')
    check(text:find('getCurePowerOld(caster)', 1, true) ~= nil and text:find('final + (final * (target:getMod(xi.mod.CURE_POTENCY_RCVD) / 100))', 1, true) ~= nil,
        name .. ': the classic power, the received bonus last')
end
check(readAll(ROOT .. '/scripts/globals/magic.lua'):find('return power / 2 / divisor + constant', 1, true) ~= nil
    or readAll(ROOT .. '/scripts/globals/magic.lua'):find('power / 2) / divisor + constant', 1, true) ~= nil, 'magic.lua getBaseCureOld is power / 2 / divisor + constant')

-- ---------------------------------------------------------------- Regen to fit
local whm = entity({ job = W })
local tank = entity({ max = 1500, hp = 1500 })
local FIT = S.KIND.REGENFIT
local est = S.regenEstimates(whm, tank)
check(#est == 5 and est[1].heals == 125 and est[2].heals == 240 and est[3].heals == 400, 'Regen 125, II 240, III 400 HP - ' .. est[1].heals .. ' ' .. est[2].heals .. ' ' .. est[3].heals)
check(spells(whm, tank, FIT) == '', 'full HP: nothing')
tank.hp = 1500 - 113
check(spells(whm, tank, FIT) == '', 'missing 113: smaller than Regen, even with 10 %')
tank.hp = 1500 - 114
check(spells(whm, tank, FIT) == 'REGEN', 'missing 114: Regen')
tank.hp = 1500 - 300
check(spells(whm, tank, FIT) == 'REGEN_II REGEN', 'missing 300: Regen II, and Regen when that one is not ready')
tank.hp = 700
check(spells(whm, tank, FIT) == 'REGEN_III REGEN_II REGEN', 'missing 800: Regen III is the highest at 75 (IV is learned at 86)')
local rdm, sch = entity({ job = D }), entity({ job = H })
check(spells(rdm, tank, FIT) == 'REGEN', 'a Red Mage has only Regen')
check(spells(sch, tank, FIT) == 'REGEN_III REGEN_II REGEN', 'a Scholar needs no Addendum for it')
check(spells(entity({ job = 1 }), tank, FIT) == '', 'a Warrior has none')
tank.effects[E.REGEN] = true
check(spells(whm, tank, FIT) == '', 'has Regen: passed over')
tank.effects[E.REGEN] = nil
tank.effects[E.CURSE_II] = true
check(spells(whm, tank, FIT) == '', 'a zombie: nothing helps')
tank.effects[E.CURSE_II] = nil
tank.hp = 0
check(spells(whm, tank, FIT) == '', 'fallen: nothing')
check(spells(whm, entity({ mob = true, hp = 1 }), FIT) == '', 'a monster: nothing')
tank.hp = 1500 - 240
whm.merits[xi.merit.REGEN_EFFECT] = 5
check(S.regenEstimates(whm, tank)[2].heals == 340 and spells(whm, tank, FIT) == 'REGEN', 'merits make it bigger: 340 does not fit 240')
whm.merits = {}
whm.mods[M.REGEN_DURATION] = 60
check(S.regenEstimates(whm, tank)[2].heals == 480, 'twice the time, twice the HP')
whm.mods = {}
-- one that did not take waits, as in Keep buffs up
tank.hp = 700
check(whm.on.MAGIC_USE ~= nil, 'it watches how its casts end')
whm.on.MAGIC_USE(whm, tank, { getID = function() return SP.REGEN_III end })
check(spells(whm, tank, FIT) == '', 'it did not take: left alone for a while')
clock = clock + S.BUFF_WAIT
check(spells(whm, tank, FIT) == 'REGEN_III REGEN_II REGEN', '... 30 seconds')
tank.effects[E.REGEN] = true
whm.on.MAGIC_USE(whm, tank, { getID = function() return SP.REGEN_III end })
tank.effects[E.REGEN] = nil
check(spells(whm, tank, FIT) ~= '', 'it took and ran out: cast again at once')

-- ---------------------------------------------------------------- Curaga to fit
local AGA = S.KIND.CURAGAFIT
party, clock = {}, clock + 1000
whm = entity({ job = W })
local a, b, c, d = entity({ max = 1500 }), entity({ max = 1400 }), entity({}), entity({})
local function hurt(...) -- how much each of the five is missing
    for i, missing in ipairs({ ... }) do party[i].hp = party[i].max - missing end
end
-- MND 90, VIT 90, Healing 256: power 3 x 90 + 90 + 3 x 51 = 513
local e = S.curagaEstimates(whm, a)
check(e[1].heals == 94 and e[2].heals == 196 and e[3].heals == 394 and e[4].heals == 666 and e[5].heals == 826, 'Curaga 94, II 196, III 394, IV 666, V 826 - '
    .. e[1].heals .. ' ' .. e[2].heals .. ' ' .. e[3].heals .. ' ' .. e[4].heals .. ' ' .. e[5].heals)
hurt(0, 0, 0, 0, 0)
check(spells(whm, a, AGA, 3) == '', 'nobody hurt: nothing')
hurt(0, 900, 300, 0, 0)
check(spells(whm, a, AGA, 3) == '', 'two hurt, three asked for: nothing')
check(spells(whm, a, AGA, 2) == 'CURAGA_II CURAGA', 'two asked for: the second one is missing 300, so Curaga II, not IV')
hurt(180, 900, 700, 250, 0)
check(spells(whm, a, AGA, 3) == 'CURAGA_II CURAGA', 'three: the third is missing 250')
check(spells(whm, a, AGA, 2) == 'CURAGA_IV CURAGA_III CURAGA_II CURAGA', 'two: the second is missing 700')
check(spells(whm, a, AGA, 4) == 'CURAGA_II CURAGA', 'four: the fourth is missing 180, and Curaga II gives 196 (up to 198 fits)')
hurt(60, 900, 700, 60, 60)
check(spells(whm, a, AGA, 3) == '', 'the third is missing 60: smaller than Curaga')
hurt(0, 900, 900, 900, 900)
b.x = 11
check(spells(whm, a, AGA, 4) == '' and spells(whm, a, AGA, 3) ~= '', 'one stands 11 yalms from the middle: not counted')
b.x = 10
check(spells(whm, a, AGA, 4) ~= '', '... at 10 it is')
b.x, a.x = 30, 30
check(spells(whm, whm, AGA, 3) == '' and spells(whm, c, AGA, 2) ~= '' and spells(whm, a, AGA, 2) ~= '' and spells(whm, a, AGA, 3) == '', 'two groups: each middle counts its own')
a.x, b.x = 0, 0
b.hp = 0
check(spells(whm, a, AGA, 4) == '', 'a fallen member is not counted')
b.hp, b.zone = 100, 2
check(spells(whm, a, AGA, 4) == '', '... nor one in another area')
b.zone, b.effects[E.CURSE_II] = 1, true
check(spells(whm, a, AGA, 4) == '', '... nor a zombie')
b.effects = {}
check(spells(whm, a, AGA, 4) ~= '', '... and now it is')
check(spells(rdm, a, AGA, 2) == '' and spells(whm, entity({ mob = true }), AGA, 2) == '', 'a Red Mage has no Curaga; a monster gets none')
check(spells(whm, a, AGA, 1) == '' and spells(whm, a, AGA, 7) == '' and spells(whm, a, AGA, 0) == '', 'one, seven or no number: nothing')
hurt(0, 400, 400, 400, 0)
whm.effects[E.DIVINE_SEAL] = true
check(spells(whm, a, AGA, 3) == 'CURAGA_II CURAGA', 'Divine Seal doubles: Curaga II gives 392')
whm.effects = {}
check(spells(whm, a, AGA, 3) == 'CURAGA_III CURAGA_II CURAGA', 'without it Curaga III')
whm.lvl = 40
check(spells(whm, a, AGA, 3) == 'CURAGA_II CURAGA', 'a level 40 White Mage: what it has')

-- ---------------------------------------------------------------- the Rule Set checks, the editor's wire format, the map server
ai = { t = {}, c = {}, r = {}, s = { SQUAD_PICK = 21 } }
local gs, rs = readAll(ROOT .. '/modules/custom/lua/gambits_squad.lua'), readAll(ROOT .. '/modules/custom/lua/squad_rulesets.lua')
local cpp, sq = readAll(ROOT .. '/src/map/ai/helpers/gambits_container.cpp'), readAll(ROOT .. '/modules/custom/cpp/squad.cpp')
check(gs:find("l = 'regenfit', q = 'curagafit'", 1, true) ~= nil and gs:find("regenfit = 'l', curagafit = 'q'", 1, true) ~= nil
    and gs:find("words[#words + 1] = 'smart4'", 1, true) ~= nil, 'the editor protocol: kinds l and q, cap smart4')
check(rs:find("regenfit = false, curagafit = 'hurt'", 1, true) ~= nil, 'squad_rulesets.lua knows both')
check(sq:find('"SquadSmartFitEngine"', 1, true) ~= nil, 'xi_map registers SquadSmartFitEngine')
check(tonumber(cpp:match('PickKindCuragaFit%s*= (%d+);')) == S.KIND.CURAGAFIT, 'the engine\'s number for Curaga to fit is the module\'s')

io.write(string.format('test_squad_smart_fit: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
