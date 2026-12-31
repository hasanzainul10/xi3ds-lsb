-- The Gambits editor's plan facts (2026-12-16, plans: cap savenow1, PROTOCOL-plans1.md 4.8 and the G1 contract): "!gsq pln <n>
-- <num>" answers the plan in use (name, 1 for General), the plans whose members run set num (plan format 2's per-job gambits,
-- version 1's rs), the plan's tactic names ('.' between, more lines when long), then end with the count of the lines before
-- it. Number 0 (the Stock set, the Stock Alliance set, an unsaved set): no plans. Without plans: an unknown request, as on
-- the release. The real alliance_plans.lua (alliance_plans_prelude.lua) and gambits_squad.lua; the Rule Set store is a
-- stand-in.
--   luajit test_gambits_pln.lua <server root>
local root = assert(arg[1], 'usage: test_gambits_pln.lua <server root>')
local T = dofile(root .. '/modules/custom/tests/alliance_plans_prelude.lua')(root)
local plans, check = T.plans, T.check

local SETS = { [5] = { num = 5, id = 'set-five', job = 'WHM' }, [6] = { num = 6, id = 'set-six', job = 'BLM' } }
local R = { MAX_RULES = 32 }
function R.load() return { byNum = SETS, list = { SETS[5], SETS[6] } } end
function R.idHash(id) return #id * 1000 + string.byte(id, 5) end
package.loaded['modules/custom/lua/squad_rulesets'] = R
package.loaded['modules/custom/lua/squad_rulesets_store'] = { recover = function() return {} end }
local G = dofile(root .. '/modules/custom/lua/gambits_squad.lua')
local H5, H6 = R.idHash('set-five'), R.idHash('set-six')

local player, c = T.world({
    { name = 'Mira', job = 'WHM', sub = 'BLM', pt = 1 }, { name = 'Paku', job = 'BLM', sub = 'WHM', pt = 1 },
})
c.plan = nil

local function ask(line)
    player.lines = {}
    G.handle(player, line)
    return player.lines
end

local function fields(line)
    local out = {}
    for f in string.gmatch(line .. '|', '([^|]*)|') do
        out[#out + 1] = f
    end

    return out
end

-- the answer's plu names, ptc names and whether end counts every line before it and each line fits
local function read(lines)
    local plu, ptc, fit = {}, {}, true
    for _, line in ipairs(lines) do
        fit = fit and #line <= 140
        local f = fields(line)
        if f[3] == 'plu' then
            plu[#plu + 1] = f[4]
        elseif f[3] == 'ptc' then
            for name in string.gmatch(f[4], '[^%.]+') do
                ptc[#ptc + 1] = name
            end
        end
    end

    local last = fields(lines[#lines] or '')
    return plu, ptc, last[3] == 'end' and tonumber(last[4]) == #lines - 1 and fit
end

-- plans saved before: Kirin of plan format 1 (a place's rs only), Byakko on set 6, Suzaku on a set 5 that was replaced
-- (another id check number), and another character's plan on set 5
local store = plans.readStore()
local function slot(name, job, fields1)
    local s = { name = name, job = job }
    for k, v in pairs(fields1) do
        s[k] = v
    end

    return s
end

local function v1(owner, name, s)
    store.entries[#store.entries + 1] = { owner = owner, name = name, saved = 1, plan = { lineup = { { s.name }, {}, {} },
        slots = { [1] = { [1] = s }, [2] = {}, [3] = {} }, tactics = {} } }
end

v1(4, 'kirin', slot('mira', 'WHM', { rs = { num = 5, hash = H5, job = 'WHM', name = 'My WHM' } }))
v1(4, 'byakko', slot('paku', 'BLM', { gambits = { BLM = { num = 6, hash = H6, job = 'BLM', name = 'Nukes' } } }))
v1(4, 'suzaku', slot('mira', 'WHM', { rs = { num = 5, hash = H5 + 1, job = 'WHM', name = 'Old' } }))
v1(9, 'theirs', slot('mira', 'WHM', { rs = { num = 5, hash = H5, job = 'WHM', name = 'My WHM' } }))
assert(plans.writeStore(store))

-- ================================================================ number 0: the plan in use, no plans, end
local lines = ask('pln 21 0')
check(lines[1] == 'GSQ|21|pln|general|1', 'pln: General is in use, made at the first ask (' .. tostring(lines[1]) .. ')')
local plu, ptc, ends = read(lines)
check(#plu == 0 and ends, 'number 0: no plu line; end counts every line before it')
check(#ptc == 0 and #lines == 2, 'no tactics: no ptc line (pln, end)')

-- ================================================================ set 5: General (the plan in use, changed now) and Kirin (version 1)
local live = plans.working(player)
for _, s in pairs(live.slots[1]) do
    if s.name == 'mira' then
        s.gambits = { WHM = { num = 5, hash = H5, job = 'WHM', name = 'My WHM' } }
    end
end

live.tactics = { pull = { about = 'x', on = {} }, burst = { about = 'y', on = {} } }
lines = ask('pln 22 5')
plu, ptc, ends = read(lines)
table.sort(plu)
check(table.concat(plu, ' ') == 'general kirin', 'set 5: the plan in use (as it is now) and the plan of format 1 (rs): ' .. table.concat(plu, ' '))
check(table.concat(ptc, ' ') == 'burst pull' and ends, 'the plan\'s tactic names, in name order; end counts every line')

-- ================================================================ set 6: Byakko only (any job)
plu = read(ask('pln 23 6'))
check(table.concat(plu, ' ') == 'byakko', 'set 6 (BLM): only Byakko (' .. table.concat(plu, ' ') .. ')')

-- an unknown number: no plans
plu, _, ends = read(ask('pln 24 9'))
check(#plu == 0 and ends, 'a number that names no set: no plans')

-- ================================================================ many tactics: more ptc lines, each within 140 bytes
live.tactics = {}
for i = 1, 32 do
    live.tactics[string.format('tacticnumber%02d', i)] = { about = '', on = {} }
end

lines = ask('pln 1234567890 0')
plu, ptc, ends = read(lines)
local ptcLines = 0
for _, line in ipairs(lines) do
    ptcLines = ptcLines + (line:find('|ptc|', 1, true) and 1 or 0)
end

check(#ptc == 32 and ptcLines >= 2 and ends, string.format('32 tactics: %d names on %d ptc lines, each within 140 bytes', #ptc, ptcLines))

-- ================================================================ no plans: an unknown request, as on the release
T.plansOn = false
lines = ask('pln 25 5')
check(#lines == 1 and lines[1] == 'GSQ|25|err|badreq|unknown request', 'a Classic player (or the switch off): unknown request')
T.plansOn = nil

T.done()
