-- "Keep buffs up" and "Weaken enemy" (squad_smart.lua S.keepBuffs, S.weaken), 2026-12-26. No game, no database: the module with
-- small stand-ins, its tables compared with the spell scripts, the Rule Set checks and the editor's wire format.
--   luajit modules/custom/tests/test_squad_smart_keep.lua <server root>
local ROOT = arg and arg[1] or '.'
local LUA = ROOT .. '/modules/custom/lua'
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
local immune, rank, nullTier = {}, {}, {}
xi = {
    mod = names(0), skill = names(0), effect = names(0), effectFlag = { ERASABLE = 2 }, objType = { PC = 1 },
    job = { WHM = 3, BLM = 4, RDM = 5, SCH = 20 }, magic = { spell = names(100) }, settings = { main = { CURE_POWER = 1 } },
    data = { statusEffect = {
        isTargetImmune = function(_, effect) return immune[effect] == true end,
        isEffectNullified = function(_, effect, tier) return (nullTier[effect] or -1) >= tier end,
        getAssociatedResistanceRankModifier = function(effect) return effect end,
    } },
}
local E, SP = xi.effect, xi.magic.spell
local _ = SP.CURE_VI -- (a low number, as in the game)
local levels, castTime = {}, 3000
GetSpell = function(id)
    return { getLevel = function(_, job) return (levels[id] or {})[job] or 0 end, getElement = function() return 1 end, getCastTime = function() return castTime end }
end
local function level(name, t) levels[SP[name]] = t end
local W, B, D, H = 3, 4, 5, 20
level('HASTE', { [W] = 40, [D] = 48 }) level('REFRESH', { [D] = 41 }) level('REGEN', { [W] = 21, [D] = 21, [H] = 18 }) level('REGEN_II', { [W] = 44, [H] = 37 })
level('PROTECT', { [W] = 7, [D] = 7, [H] = 10 }) level('PROTECT_IV', { [W] = 63, [D] = 63, [H] = 66 }) level('PROTECT_V', { [W] = 76 })
level('SHELL', { [W] = 17, [D] = 17, [H] = 20 }) level('PROTECTRA', { [W] = 7 }) level('PROTECTRA_V', { [W] = 75 }) level('SHELLRA', { [W] = 17 })
level('PHALANX', { [D] = 33 }) level('STONESKIN', { [W] = 28, [D] = 34, [H] = 44 }) level('BLINK', { [W] = 19, [D] = 23, [H] = 29 })
level('RERAISE', { [W] = 25, [H] = 35 }) level('FIRESTORM', { [H] = 44 })
level('DIA', { [W] = 3, [D] = 1 }) level('DIA_II', { [W] = 36, [D] = 31 }) level('BIO', { [B] = 10, [D] = 10 }) level('SLOW', { [W] = 13, [D] = 13 })
level('SLOW_II', { [D] = 75 }) level('PARALYZE', { [W] = 4, [D] = 6 }) level('BLIND', { [B] = 4, [D] = 8 }) level('GRAVITY', { [D] = 21 }) level('POISON', { [D] = 5 })

local nextId = 0
local function entity(t)
    nextId = nextId + 1
    local e = { id = nextId, job = t.job or 0, lvl = t.lvl or 75, sub = t.sub or 0, mob = t.mob, maxmp = t.mp or 100, effects = {}, vars = {}, on = {}, engaged = true, hp = 1000, unlearned = {} }
    function e:getID() return self.id end
    function e:isMob() return self.mob == true end
    function e:isEngaged() return self.engaged end
    function e:getHP() return self.hp end
    function e:getMaxMP() return self.maxmp end
    function e:getMod(m) return rank[m] or 0 end
    function e:getObjType() return 1 end
    function e:hasSpell(id) return not self.unlearned[id] end
    function e:getMainJob() return self.job end
    function e:getMainLvl() return self.lvl end
    function e:getSubJob() return self.sub end
    function e:getSubLvl() return math.floor(self.lvl / 2) end
    function e:hasStatusEffect(id) return self.effects[id] ~= nil end
    function e:getStatusEffect(id)
        local left = self.effects[id]
        return left and { getDuration = function() return left == 0 and 0 or 60000 end, getTimeRemaining = function() return left end } or nil
    end
    function e:getLocalVar(n) return self.vars[n] or 0 end
    function e:setLocalVar(n, v) self.vars[n] = v end
    function e:addListener(event, _, fn) self.on[event] = fn end
    return e
end

package.path = ''
local S = dofile(LUA .. '/squad_smart.lua')
package.loaded['modules/custom/lua/squad_smart'] = S
local spellName = {}
for _, list in ipairs({ S.BUFFS, S.WEAKEN }) do for _, b in ipairs(list) do for _, n in ipairs(b.spells) do spellName[SP[n]] = n end end end
local function ask(caster, target, kind, value)
    local out = {}
    for n = 1, 20 do
        local id = S.spell(caster, target, S.arg(kind, value), n)
        if id == 0 then break end
        out[n] = spellName[id] or tostring(id)
    end
    return table.concat(out, ' ')
end
local function is(got, want, label) check(got == want, label .. ': "' .. got .. '", wanted "' .. want .. '"') end
local K = S.KIND
local function cast(caster, target, name) caster.on.MAGIC_USE(caster, target, { getID = function() return SP[name] end }) end

-- ---------------------------------------------------------------- the tables
do
    local bits, all = 0, {}
    for _, b in ipairs(S.BUFFS) do check(not all[b.bit], 'bit once ' .. b.name) all[b.bit] = true bits = bits + b.bit end
    check(bits == S.BUFFS_ALL and #S.BUFFS == 16, 'sixteen buffs fill the mask')
    bits = 0
    for _, w in ipairs(S.WEAKEN) do bits = bits + w.bit check(#w.spells == #w.tiers, w.name .. ': a tier for every spell') end
    check(bits == S.WEAKEN_ALL, 'seven enfeebles fill the mask')
    local en = readAll(ROOT .. '/scripts/globals/spells/enfeebling_spell.lua')
    local eh = readAll(ROOT .. '/scripts/globals/spells/enhancing_spell.lua')
    for _, w in ipairs(S.WEAKEN) do
        for i, n in ipairs(w.spells) do
            local tier, effect
            if w.name == 'DIA' or w.name == 'BIO' then
                local dir = w.name == 'DIA' and 'white' or 'black'
                local text = readAll(ROOT .. '/scripts/actions/spells/' .. dir .. '/' .. n:lower() .. '.lua')
                tier, effect = text:match('local tier%s*=%s*(%d+)'), w.effect
            else
                effect, tier = en:match('%[xi%.magic%.spell%.' .. n .. '%s*%]%s*=%s*{%s*xi%.effect%.([%w_]+),%s*(%d+)')
            end
            check(tonumber(tier) == w.tiers[i] and effect == w.effect, n .. ': effect and tier as its script - ' .. tostring(effect) .. ' ' .. tostring(tier))
        end
    end
    for _, b in ipairs(S.BUFFS) do
        for _, n in ipairs(b.spells) do
            local effect = eh:match('%[xi%.magic%.spell%.' .. n .. '%s*%]%s*=%s*{%s*%d+,%s*xi%.effect%.([%w_]+)')
            local known = false
            for _, e in ipairs(b.effects) do known = known or e == effect end
            check(effect == nil and (b.name == 'RERAISE' or b.name == 'KLIMAFORM') or known, n .. ' gives one of its effects - ' .. tostring(effect))
        end
    end
end

-- ---------------------------------------------------------------- Keep buffs up
do
    local rdm, war, whm = entity({ job = D }), entity({ mp = 0 }), entity({ job = W })
    is(ask(rdm, rdm, K.BUFFS, 4 + 8 + 1), 'HASTE PROTECT_IV SHELL', 'missing all three, the highest tier each')
    war.effects[E.HASTE] = 60000
    is(ask(rdm, war, K.BUFFS, 4 + 8 + 1), 'PROTECT_IV SHELL', 'one that is on is left out')
    is(ask(rdm, war, K.BUFFS, 2), '', 'no Refresh for a member without MP')
    is(ask(rdm, whm, K.BUFFS, 2), 'REFRESH', 'Refresh for one with MP')
    whm.effects[E.SUBLIMATION_ACTIVATED] = 60000
    is(ask(rdm, whm, K.BUFFS, 2), '', '... not over a Sublimation, which refuses it')
    is(ask(rdm, war, K.BUFFS, 256 + 512), '', 'Phalanx and Stoneskin are for the caster itself')
    is(ask(rdm, rdm, K.BUFFS, 256 + 512), 'PHALANX STONESKIN', '... and cast there')
    is(ask(whm, whm, K.BUFFS, 4 + 32), 'PROTECTRA_V PROTECT_IV', 'Protectra before Protect')
    rdm.lvl = 40
    is(ask(rdm, rdm, K.BUFFS, 1 + 4), 'PROTECT', 'no Haste yet at 40, and the Protect of that level')
    rdm.lvl = 75
    rdm.unlearned[SP.PROTECT_IV] = true
    is(ask(rdm, rdm, K.BUFFS, 4), 'PROTECT', 'an unlearned tier is left out')
    is(ask(rdm, entity({ mob = true }), K.BUFFS, 4), '', 'never on a monster')
    is(ask(rdm, rdm, K.BUFFS, 0), '', 'nothing ticked')
    -- a Scholar needs Addendum: White for Reraise only
    local sch = entity({ job = H })
    is(ask(sch, sch, K.BUFFS, 4 + 16 + 512 + 16384 + 32768), 'PROTECT_IV REGEN_II STONESKIN FIRESTORM', 'a Scholar without the Addendum')
    sch.effects[E.ADDENDUM_WHITE] = 60000
    is(ask(sch, sch, K.BUFFS, 32768), 'RERAISE', '... and with it')
    sch.effects[E.VOIDSTORM] = 60000
    is(ask(sch, sch, K.BUFFS, 16384), '', 'another storm counts')
    -- Refresh early: the cast time + 2 s
    war.effects[E.HASTE] = 4900
    is(ask(rdm, war, K.BUFFS, 1), '', 'about to run out, without the tick: wait')
    is(ask(rdm, war, K.BUFFS_EARLY, 1), 'HASTE', 'with it: cast')
    war.effects[E.HASTE] = 5100
    is(ask(rdm, war, K.BUFFS_EARLY, 1), '', 'not yet')
    war.effects[E.HASTE] = 0
    is(ask(rdm, war, K.BUFFS_EARLY, 1), '', 'one without an end is left alone')
    -- a buff that did not take is left for a while on that member
    war.effects[E.HASTE] = nil
    cast(rdm, war, 'HASTE')
    is(ask(rdm, war, K.BUFFS, 1 + 8), 'SHELL', 'did not take: the next one')
    local other = entity({})
    is(ask(rdm, other, K.BUFFS, 1), 'HASTE', '... on that member only')
    clock = clock + S.BUFF_WAIT
    is(ask(rdm, war, K.BUFFS, 1), 'HASTE', '... and tried again later')
    war.effects[E.HASTE] = 60000
    cast(rdm, war, 'HASTE')
    war.effects[E.HASTE] = nil
    is(ask(rdm, war, K.BUFFS, 1), 'HASTE', 'one that took and is gone: at once')
end

-- ---------------------------------------------------------------- Weaken enemy
do
    local rdm, whm, mob = entity({ job = D }), entity({ job = W }), entity({ mob = true })
    local ALL = 127 - 2
    is(ask(rdm, mob, K.WEAKEN, ALL), 'DIA_II SLOW_II PARALYZE BLIND GRAVITY POISON', 'a Red Mage, the fixed order')
    is(ask(whm, mob, K.WEAKEN, ALL), 'DIA_II SLOW PARALYZE', 'a White Mage has three')
    is(ask(rdm, mob, K.WEAKEN, 3), '', 'Dia and Bio together: refused')
    is(ask(rdm, whm, K.WEAKEN, 1), '', 'never on a member')
    mob.effects[E.DIA] = 60000
    is(ask(rdm, mob, K.WEAKEN, 1 + 4), 'SLOW_II', 'Dia is on')
    mob.effects[E.DIA] = nil
    mob.effects[E.SLEEP_I] = 60000
    is(ask(rdm, mob, K.WEAKEN, ALL), 'SLOW_II PARALYZE BLIND GRAVITY', 'asleep: nothing that wakes it')
    mob.effects[E.SLEEP_I] = nil
    immune[E.SLOW] = true
    is(ask(rdm, mob, K.WEAKEN, 4 + 8), 'PARALYZE', 'immune to Slow')
    immune[E.SLOW] = nil
    rank[E.SLOW] = 11
    is(ask(rdm, mob, K.WEAKEN, 4 + 8), 'PARALYZE', 'a resistance at which it never lands')
    xi.settings.main.ENABLE_IMMUNOBREAK = true
    is(ask(rdm, mob, K.WEAKEN, 4 + 8), 'SLOW_II PARALYZE', '... unless an immunobreak can lower it')
    xi.settings.main.ENABLE_IMMUNOBREAK = nil
    rank[E.SLOW] = 10
    is(ask(rdm, mob, K.WEAKEN, 4 + 8), 'SLOW_II PARALYZE', 'very resistant: still tried')
    rank[E.SLOW] = nil
    nullTier[E.DIA] = 4
    is(ask(rdm, mob, K.WEAKEN, 1 + 4), 'SLOW_II', 'a stronger Bio stops Dia II')
    nullTier[E.DIA] = 2
    is(ask(rdm, mob, K.WEAKEN, 1 + 4), 'DIA_II SLOW_II', 'a weaker one does not')
    nullTier[E.DIA] = nil

    -- resists: pause (the default), keep, leave
    local function slow(mode) return S.weakenValue(4 + 8, mode) end
    cast(rdm, mob, 'SLOW_II')
    is(ask(rdm, mob, K.WEAKEN, slow(0)), 'SLOW_II PARALYZE', 'one resist: tried again')
    cast(rdm, mob, 'SLOW_II')
    is(ask(rdm, mob, K.WEAKEN, slow(0)), 'PARALYZE', 'two: paused')
    is(ask(rdm, mob, K.WEAKEN, slow(2)), 'PARALYZE', 'two: left')
    is(ask(rdm, mob, K.WEAKEN, slow(1)), 'SLOW_II PARALYZE', 'keep trying')
    is(ask(whm, mob, K.WEAKEN, slow(0)), 'SLOW PARALYZE', 'counted for each mate')
    is(ask(rdm, entity({ mob = true }), K.WEAKEN, slow(0)), 'SLOW_II PARALYZE', '... and each monster')
    clock = clock + 59
    is(ask(rdm, mob, K.WEAKEN, slow(0)), 'PARALYZE', 'still paused at 59 s')
    clock = clock + 1
    is(ask(rdm, mob, K.WEAKEN, slow(0)), 'SLOW_II PARALYZE', 'one try after 60 s')
    is(ask(rdm, mob, K.WEAKEN, slow(2)), 'PARALYZE', '... but not when it was to be left')
    cast(rdm, mob, 'SLOW_II')
    is(ask(rdm, mob, K.WEAKEN, slow(0)), 'PARALYZE', 'resisted again: paused again at once')
    clock = clock + 60
    mob.effects[E.SLOW] = 60000
    cast(rdm, mob, 'SLOW_II')
    mob.effects[E.SLOW] = nil
    cast(rdm, mob, 'SLOW_II')
    is(ask(rdm, mob, K.WEAKEN, slow(0)), 'SLOW_II PARALYZE', 'one that landed starts the count over')
    -- the fight's end
    cast(rdm, mob, 'SLOW_II')
    is(ask(rdm, mob, K.WEAKEN, slow(2)), 'PARALYZE', 'left for this fight')
    mob.on.DISENGAGE(mob)
    clock = clock + 5
    is(ask(rdm, mob, K.WEAKEN, slow(2)), 'PARALYZE', 'a short break is the same fight')
    mob.on.DISENGAGE(mob)
    mob.engaged = false
    clock = clock + S.FIGHT_GAP
    is(ask(rdm, mob, K.WEAKEN, slow(2)), 'SLOW_II PARALYZE', 'a long one is not')
    mob.engaged = true
    cast(rdm, mob, 'SLOW_II') cast(rdm, mob, 'SLOW_II')
    is(ask(rdm, mob, K.WEAKEN, slow(2)), 'PARALYZE', 'the next fight counts for itself')
    mob.on.DEATH(mob)
    is(ask(rdm, mob, K.WEAKEN, slow(2)), 'SLOW_II PARALYZE', 'and is gone when the monster falls')
    -- a killing blow is no resist
    mob.hp = 0
    cast(rdm, mob, 'DIA_II') cast(rdm, mob, 'DIA_II')
    mob.hp = 1000
    is(ask(rdm, mob, K.WEAKEN, 1), 'DIA_II', 'a cast that killed it counts nothing')
end

-- ---------------------------------------------------------------- the Rule Set checks and the wire format
do
    check(S.validWeaken(13) and S.validWeaken(127 - 2 + 256) and not S.validWeaken(0) and not S.validWeaken(128) and not S.validWeaken(3) and not S.validWeaken(384),
        'the values of Weaken enemy')
    check(S.validBuffMask(1) and S.validBuffMask(65535) and not S.validBuffMask(65536) and not S.validBuffMask(1.5), 'the values of Keep buffs up')
    local k, v = S.split(S.arg(K.BUFFS_EARLY, 65535))
    check(k == 6 and v == 65535, 'kind and value come out of the argument again')
    local rs = readAll(LUA .. '/squad_rulesets.lua')
    local gs = readAll(LUA .. '/gambits_squad.lua')
    local sq = readAll(LUA .. '/squad.lua')
    local gc = readAll(ROOT .. '/src/map/ai/helpers/gambits_container.cpp')
    check(rs:find("keepbuffs = 'smart', weaken = 'smart'", 1, true) ~= nil, 'squad_rulesets.lua knows the two actions')
    check(gs:find("u = 'keepbuffs', d = 'weaken'", 1, true) ~= nil and gs:find("words[#words + 1] = 'smart3'", 1, true) ~= nil, 'the editor protocol: kinds u and d, cap smart3')
    check(sq:find('return { ai.r.MA, ai.s.SQUAD_PICK, smart.arg(pick, value) }', 1, true) ~= nil, 'squad.lua maps both to SQUAD_PICK')
    for name, kind in pairs({ PickKindBuffs = K.BUFFS, PickKindWeaken = K.WEAKEN, PickKindBuffsEarly = K.BUFFS_EARLY }) do
        check(tonumber(gc:match('constexpr uint32 ' .. name .. '%s*= (%d+);')) == kind, 'gambits_container.cpp has the same number for ' .. name)
    end
    check(readAll(ROOT .. '/modules/custom/cpp/squad.cpp'):find('"SquadSmartKeepEngine"', 1, true) ~= nil, 'xi_map registers SquadSmartKeepEngine')
end

io.write(string.format('\ntest_squad_smart_keep: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
