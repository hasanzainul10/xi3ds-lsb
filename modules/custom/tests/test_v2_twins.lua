-- (Squadmates V2 step 4, design 4.5.2) One behaviour: every V2 behaviour test runs twice, once with invited bots and
-- once with the same bots as squad mates' bodies, ALL PERKS OFF (v2_twin_prelude.lua). The two runs must give the same
-- results, except where the control list (design 3.2: who chooses its gear, where it is when not in your party) says
-- they may differ: such a check is listed in CONTROL with its reason.
--   luajit test_v2_twins.lua <server root>
-- Runs each test in a process of its own with the interpreter that runs this file (cwd: the server root).
local SERVER = assert(arg[1], 'usage: test_v2_twins.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local LUA = arg[-1] or 'luajit'
local ROOT = SERVER:gsub('\\', '/')
local PRELUDE = ROOT .. '/modules/custom/tests/v2_twin_prelude.lua'

-- the V2 behaviour tests: what a bot does in a party (its rules, pets, rest, senses, supplies, gear, chains, sleep ...)
local TESTS =
{
    'test_bots_caster_rules.lua',
    'test_bots_chain.lua',
    'test_bots_gear_fill.lua',
    'test_bots_items_like_mates.lua',
    'test_bots_pet_rules.lua',
    'test_bots_rest_rules.lua',
    'test_bots_rule_subjects.lua',
    'test_bots_senses.lua',
    'test_bots_sleep.lua',
    'test_bots_supplies.lua',
    'test_bots_synth_state.lua',
    'test_bot_offer_tells.lua',
    'test_squad_bot_slots.lua',
    'test_unified_review.lua',
}

-- [test file .. '|' .. check text] = why the squad mate's result may differ: only the control list (design 3.2)
local CONTROL = {}

local function run(mode, test, perks)
    local chunk = string.format("V2_TWIN='%s'; V2_TWIN_ROOT='%s'; V2_TWIN_PERKS='%s'; dofile('%s')", mode, ROOT, perks or 'off', PRELUDE)
    local cmd = string.format('"%s" -e "%s" "%s" "%s" 2>&1', LUA, chunk, ROOT .. '/modules/custom/tests/' .. test, ROOT)
    if package.config:sub(1, 1) == '\\' then
        cmd = '"' .. cmd .. '"' -- (cmd.exe: the whole line in quotes once more)
    end

    local p = io.popen(cmd)
    local out = p:read('*a')
    p:close()
    local fails, summary = {}, nil
    local answers, asked = {}, {}
    for line in out:gmatch('[^\r\n]+') do
        local what = line:match('^FAIL:?%s+(.*)$')
        if what then
            fails[#fails + 1] = what
        end

        local k, v = line:match('^ANSWER ([%w%._]+)=(.*)$')
        if k then
            answers[k] = v
        end

        if line:match('^TWIN:') then
            for q, n in line:gmatch('(%a+)=(%d+)') do
                asked[q] = tonumber(n)
            end
        end

        local a, b = line:match('(%d+) passed, (%d+) failed')
        if a then
            summary = { tonumber(a), tonumber(b) }
        end
    end

    return summary, fails, out, answers, asked
end

-- 1. the member questions themselves (v2_twin_api.lua): with every perk off a squad mate's body answers every perk as
-- an invited bot does, and reads the same settings; only the control list may answer otherwise
local function api(perks)
    local _, _, outB, aB = run('bot', '../tests/v2_twin_api.lua', perks)
    local _, _, outM, aM = run('mate', '../tests/v2_twin_api.lua', perks)
    return aB, aM, outB, outM
end

do
    local aB, aM, outB = api('off')
    local n = 0
    for k, vB in pairs(aB) do
        n = n + 1
        local vM = aM[k]
        if k:match('^control%.') then
            check(vB == 'self' and vM == 'owner', string.format('api: %s: an invited bot decides itself, a squad mate\'s owner does by default (bot %s, squad mate %s)', k, tostring(vB), tostring(vM)))
        elseif k == 'settingsId' then
            check(vB == vM, string.format('api: settings are read under the same id (bot %s, squad mate %s)', tostring(vB), tostring(vM)))
        else
            check(vB == vM and vB == 'false', string.format('api: %s is off for both (bot %s, squad mate %s)', k, tostring(vB), tostring(vM)))
        end
    end

    check(n == 14 + 2 + 1, string.format('api: every perk, both controls and the settings id answered (%d) %s', n, n == 0 and outB:sub(1, 300) or ''))
    -- (the twin can tell: with the perks on, a squad mate's body answers otherwise)
    local pB, pM = api('on')
    local differ = 0
    for k, v in pairs(pB) do
        if k:match('^perk%.') and pM[k] ~= v then
            differ = differ + 1
        end
    end

    check(differ == 13, string.format('api: with the perks on all 13 perks answer otherwise for a squad mate (%d): the twin tells them apart', differ))
end

-- (step 5) the world on the preset "Normal rules": a squad mate's body answers as with every perk off, but for the gear
-- (2026-12-13: the world's gear mode alone decides what it may wear)
do
    local aB, aM = api('normal')
    local same = 0
    for k, v in pairs(aB) do
        if k:match('^perk%.') and aM[k] == v and v == 'false' then
            same = same + 1
        end
    end

    check(same == 12, string.format('api: Normal rules: 12 of 13 perks off for a squad mate, as for an invited bot (%d)', same))
    check(aB['perk.sharedGear'] == 'false' and aM['perk.sharedGear'] == 'true', 'api: Normal rules: the squad\'s gear stays on for a squad mate')
end

-- 2. the behaviour tests, twice each
local differences = {}
local reached = { cardOf = 0, heldBy = 0, settingsId = 0, control = 0, perk = 0 }
local JIT_ONLY = { ['test_squad_bot_slots.lua'] = true } -- (uses loadstring: run under LuaJIT, as the server does)
for _, test in ipairs(TESTS) do
    if JIT_ONLY[test] and rawget(_G, 'jit') == nil then
        io.write(string.format('  %-34s (LuaJIT only: skipped here)\n', test))
        goto continue
    end

    local sb, fb, outB = run('bot', test)
    local sm, fm, _, _, askedM = run('mate', test)
    for q in pairs(reached) do
        reached[q] = reached[q] + (askedM[q] or 0)
    end
    check(sb ~= nil, test .. ': runs as invited bots' .. (sb and '' or (' -- ' .. outB:sub(1, 300))))
    check(sm ~= nil, test .. ': runs as squad mates\' bodies')
    if sb and sm then
        local inBot, inMate = {}, {}
        for _, f in ipairs(fb) do inBot[f] = true end
        for _, f in ipairs(fm) do inMate[f] = true end
        local same = sb[1] == sm[1] and sb[2] == sm[2]
        for f in pairs(inMate) do
            if not inBot[f] then
                same = false
                differences[#differences + 1] = test .. ': only as a squad mate: ' .. f
                check(CONTROL[test .. '|' .. f] ~= nil, test .. ': a squad mate\'s body does not do what a bot does: ' .. f)
            end
        end

        for f in pairs(inBot) do
            if not inMate[f] then
                same = false
                differences[#differences + 1] = test .. ': only as a bot: ' .. f
                check(CONTROL[test .. '|' .. f] ~= nil, test .. ': a bot does not do what a squad mate\'s body does: ' .. f)
            end
        end

        check(sb[1] + sb[2] == sm[1] + sm[2], string.format('%s: the same checks ran (bot %d, squad mate %d)', test, sb[1] + sb[2], sm[1] + sm[2]))
        io.write(string.format('  %-34s bot %3d passed %2d failed | squad mate %3d passed %2d failed%s\n', test, sb[1], sb[2],
            sm[1], sm[2], same and '' or '  <- differs'))
    end

    ::continue::
end

for _, d in ipairs(differences) do
    io.write('  difference: ', d, '\n')
end

-- what the behaviour tests reach today (told, not checked: a test that never asks proves only that nothing else asks,
-- which test_v2_boundaries.lua holds; step 5 adds behaviour that asks)
io.write(string.format('  reached as squad mates: cardOf %d, heldBy %d, settingsId %d, control %d, perk %d\n', reached.cardOf,
    reached.heldBy, reached.settingsId, reached.control, reached.perk))

print(string.format('test_v2_twins: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
