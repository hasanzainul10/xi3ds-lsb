-- What the ready-made Rule Sets (squad_default_sets.lua, made from the Gambits editor's Stock sets) do where a player saw them
-- do something else than they say. Both the party and the alliance sets.
--   luajit test_squad_stock_basics.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_stock_basics.lua <server folder>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

local function read(path)
    local f = assert(io.open(string.format('%s/%s', SERVER, path), 'rb'))
    local text = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return text
end

local data = assert(loadfile(string.format('%s/modules/custom/lua/squad_default_sets.lua', SERVER)))()

-- every condition of a rule: { name, value, of = subject }
local function conditions(rule)
    local out = {}
    for _, cond in ipairs(rule.conds or { rule.cond, rule.cond2 }) do
        out[#out + 1] = cond
    end

    return out
end

local function has(rule, name)
    for _, cond in ipairs(conditions(rule)) do
        if cond[1] == name then
            return cond
        end
    end

    return nil
end

local function find(set, kind, name)
    for _, rule in ipairs(set.rules) do
        if rule.action[1] == kind and (name == nil or rule.action[2] == name) then
            return rule
        end
    end

    return nil
end

-- the attack spells of the Blue Mage set at a level, in their order
local ATTACKS = { DISSEVERMENT = 72, HYSTERIC_BARRAGE = 69, FRENETIC_RIP = 63, JET_STREAM = 38, UPPERCUT = 38, SCREWDRIVER = 26, BLUDGEON = 18,
                  HEAD_BUTT = 12, BATTLE_DANCE = 12, POWER_ATTACK = 4, SPROUT_SMACK = 4 }
local function attacksAt(set, level)
    local out = {}
    for _, rule in ipairs(set.rules) do
        local below = has(rule, 'LVL_LT')
        if
            rule.action[1] == 'spell' and
            ATTACKS[rule.action[2]] ~= nil and
            rule.turn == nil and
            level >= (rule.level or 1) and
            (below == nil or level < below[2])
        then
            out[#out + 1] = rule.action[2]
        end
    end

    return table.concat(out, ' ')
end

for kind, sets in pairs({ party = data.sets, alliance = data.alliance }) do
    check(has(find(sets.BLM, 'nuke'), 'NOT_SC_AVAILABLE') == nil, string.format('%s: the Black Mage nukes also after somebody\'s weapon skill', kind))
    for _, rule in ipairs(sets.COR.rules) do
        if rule.action[2] == 'DOUBLE_UP' and has(rule, 'ROLL_BELOW') then
            check(has(rule, 'ROLL_NOT_LUCKY') ~= nil, string.format('%s: the Corsair stops on the lucky number', kind))
        end
    end

    check(find(sets.BST, 'pet', 'CALL').ooc == true, string.format('%s: the Beastmaster calls its pet before the fight', kind))
    check(find(sets.DRG, 'pet', 'CALL').ooc == true, string.format('%s: the Dragoon calls its wyvern before the fight', kind))
    check(find(sets.SMN, 'pact', 'HASTEGA').target == 'PARTY', string.format('%s: Hastega for any party member without Haste', kind))
    check(attacksAt(sets.BLU, 75) == 'DISSEVERMENT HYSTERIC_BARRAGE', string.format('%s: the Blue Mage at 75: %s', kind, attacksAt(sets.BLU, 75)))
    check(attacksAt(sets.BLU, 70) == 'HYSTERIC_BARRAGE FRENETIC_RIP', string.format('%s: ... at 70: %s', kind, attacksAt(sets.BLU, 70)))
    check(attacksAt(sets.BLU, 65) == 'FRENETIC_RIP JET_STREAM', string.format('%s: ... at 65: %s', kind, attacksAt(sets.BLU, 65)))
    check(attacksAt(sets.BLU, 50) == 'JET_STREAM UPPERCUT', string.format('%s: ... at 50: %s', kind, attacksAt(sets.BLU, 50)))
end

-- the spells of those rules are among the ones a Blue Mage sets by itself, before the weaker attack spells
for _, path in ipairs({ 'modules/custom/lua/bots_party.lua', 'modules/custom/lua/squad.lua' }) do
    local list = read(path):match('BLUE_PREFER = (%b{})') or ''
    for name, level in pairs(ATTACKS) do
        local at, weaker = list:find(string.format("'%s'", name), 1, true), list:find("'JET_STREAM'", 1, true) or 0
        check(at ~= nil and (level <= 38 or at < weaker), string.format('%s sets %s', path, name))
    end
end

-- ---------------------------------------------------------------- the basic rows of four jobs: when they act, and when not
-- what is true now: w.self, w.enemy, w.member = { status = { NAME = true }, immune = { NAME = true }, casting, dispellable, mpp }
local TESTS = {
    NOT_STATUS    = function(who, value) return not (who.status or {})[value] end,
    MPP_GTE       = function(who, value) return (who.mpp or 100) >= value end,
    CASTING_MA    = function(who) return who.casting == true end,
    DISPELLABLE   = function(who) return who.dispellable == true end,
    NOT_IMMUNE_TO = function(who, value) return not (who.immune or {})[value.immunity] end,
}
local TARGETS = { SELF = 'self', TARGET = 'enemy', MELEE = 'member' }
local function acts(rule, w)
    for _, cond in ipairs(conditions(rule)) do
        local who = cond.of == 'SELF' and w.self or cond.of == 'ENEMY' and w.enemy or w[TARGETS[rule.target]]
        if not assert(TESTS[cond[1]], cond[1])(who or {}, cond[2]) then
            return false
        end
    end

    return true
end

-- the place of a job's first row for an action, but not a row "in turn" of an alliance
local function place(set, kind, name)
    for i, rule in ipairs(set.rules) do
        if rule.action[1] == kind and rule.action[2] == name and rule.turn == nil then
            return i, rule
        end
    end

    return nil
end

local function count(set, name)
    local n = 0
    for _, rule in ipairs(set.rules) do
        n = n + (rule.action[2] == name and 1 or 0)
    end

    return n
end

local NOBODY = { status = {} }
local ON = { HASTE = { status = { HASTE = true } }, BARRAGE = { status = { BARRAGE = true } } }
for kind, sets in pairs({ party = data.sets, alliance = data.alliance }) do
    local at, rule = place(sets.WHM, 'family', 'HASTE')
    check(at ~= nil, string.format('%s: the White Mage has a Haste row', kind))
    if at then
        local lastCure = 0
        for i, other in ipairs(sets.WHM.rules) do
            lastCure = other.action[2] == 'CURE' and i or lastCure
        end

        check(rule.target == 'MELEE' and rule.include[1] == 'TANK' and not rule.ooc, string.format('%s: ... for the melee and the tank, in a fight', kind))
        check(at > lastCure, string.format('%s: ... below every Cure', kind))
        check(acts(rule, { self = { mpp = 50 }, member = NOBODY }), string.format('%s: ... with 50 %% MP, for one without Haste', kind))
        check(not acts(rule, { self = { mpp = 49 }, member = NOBODY }), string.format('%s: ... not with less MP: that is for the Cures', kind))
        check(not acts(rule, { self = {}, member = ON.HASTE }), string.format('%s: ... not for one that has Haste', kind))
    end

    local silenceAt, silence = place(sets.RDM, 'spell', 'SILENCE')
    local dispelAt, dispel = place(sets.RDM, 'spell', 'DISPEL')
    check(silenceAt ~= nil and dispelAt ~= nil, string.format('%s: the Red Mage has a Silence and a Dispel row', kind))
    if silenceAt and dispelAt then
        check(place(sets.RDM, 'family', 'CURE') < silenceAt and silenceAt < dispelAt and dispelAt < place(sets.RDM, 'family', 'DIA'),
            string.format('%s: ... after the Cure, before Dia; Silence first', kind))
        check(acts(silence, { enemy = { casting = true } }), string.format('%s: Silence on an enemy that casts', kind))
        check(not acts(silence, { enemy = {} }), string.format('%s: ... not on one that does not', kind))
        check(not acts(silence, { enemy = { casting = true, status = { SILENCE = true } } }), string.format('%s: ... not again while it is silenced', kind))
        check(not acts(silence, { enemy = { casting = true, immune = { SILENCE = true } } }), string.format('%s: ... not on an immune one', kind))
        check(acts(dispel, { enemy = { dispellable = true } }), string.format('%s: Dispel when there is a buff to remove', kind))
        check(not acts(dispel, { enemy = {} }), string.format('%s: ... not without one', kind))
        check(not acts(dispel, { enemy = { dispellable = true, immune = { DISPEL = true } } }), string.format('%s: ... not on an immune one', kind))
    end

    for family, status in pairs({ SLOW = 'SLOW', PARALYZE = 'PARALYSIS' }) do
        local _, spell = place(sets.RDM, 'family', family)
        local label = string.format('%s: Red Mage %s', kind, family)
        check(acts(spell, { enemy = {} }), label .. ' on a susceptible enemy')
        check(not acts(spell, { enemy = { immune = { [family] = true } } }), label .. ' skips an immune enemy')
        check(not acts(spell, { enemy = { status = { [status] = true } } }), label .. ' skips an active effect')
        check(acts(spell, { enemy = { immune = { SILENCE = true } } }), label .. ' ignores unrelated immunity')
    end

    local barrageAt, barrage = place(sets.RNG, 'ja', 'BARRAGE')
    check(barrageAt ~= nil, string.format('%s: the Ranger has a Barrage row', kind))
    if barrageAt then
        check(barrageAt < place(sets.RNG, 'ranged'), string.format('%s: ... before the shot it is for', kind))
        check(not barrage.ooc and barrage.retry == nil, string.format('%s: ... in a fight, on every recast', kind))
        check(acts(barrage, { self = NOBODY }) and not acts(barrage, { self = ON.BARRAGE }), string.format('%s: ... not while it is on', kind))
    end

    local stunAt, stun = place(sets.DRK, 'spell', 'STUN')
    check(stunAt ~= nil, string.format('%s: the Dark Knight has a Stun row of its own', kind))
    if stunAt then
        check(stunAt < place(sets.DRK, 'ja', 'ARCANE_CIRCLE'), string.format('%s: ... before its own abilities', kind))
        check(acts(stun, { enemy = { casting = true } }) and not acts(stun, { enemy = {} }), string.format('%s: ... on an enemy that casts only', kind))
        check(not acts(stun, { enemy = { casting = true, immune = { STUN = true } } }), string.format('%s: ... not on an immune one', kind))
        check((stun.notTactics or {})[1] == (kind == 'alliance' and 'alliance' or nil), string.format('%s: ... in a formed alliance the Stun in turn does it', kind))
    end

    check(count(sets.DRK, 'STUN') == (kind == 'alliance' and 2 or 1) and count(sets.RDM, 'SILENCE') == 1, string.format('%s: no row twice', kind))
    for job, set in pairs(sets) do
        check(#set.rules <= 32, string.format('%s: %s has %d rules (32 at most)', kind, job, #set.rules))
    end
end

-- the jobs learn them, by the server's own data
local spells, abilities = string.format('\n%s', read('data/spells.yaml')), read('data/abilities.yaml')
for _, row in ipairs({ { 'haste', 'whm', 40 }, { 'dispel', 'rdm', 32 }, { 'silence', 'rdm', 18 }, { 'stun', 'drk', 37 } }) do
    local jobs = spells:match(string.format('\n  %s:\n.-jobs:%%s+(%%b{})', row[1])) or ''
    check(tonumber(jobs:match(string.format('%s: (%%d+)', row[2]))) == row[3], string.format('%s: %s %d (%s)', row[1], row[2], row[3], jobs))
end

check(abilities:match('\n    barrage:\n.-level:%s+(%d+)') == '30', 'barrage: level 30')

print(string.format('squad_stock_basics: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
