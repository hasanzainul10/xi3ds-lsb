-- The condition "Timer: every n seconds" (gambits_container.cpp) counts from the last time the rule acted.
-- Source checks; the behaviour is in scripts/tests/modules/squad_rule_timer.lua (xi_test).
--   luajit test_squad_rule_timer.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_rule_timer.lua <server folder>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

local f = assert(io.open(string.format('%s/src/map/ai/helpers/gambits_container.cpp', SERVER), 'rb'))
local gc = f:read('*a'):gsub('\r\n', '\n')
f:close()

local timer = gc:match('case G_CONDITION::TIMER:(.-)case G_CONDITION::JA_ON_COOLDOWN:') or ''
check(timer:find('dryRun || !hasCondition(gambit, G_CONDITION::RANDOM)', 1, true) ~= nil, 'looking at a rule does not start its timer (only a rule with a chance rolls once per interval)')
check(timer:find('timerKey(gambit, triggerTarget)', 1, true) ~= nil, 'the timer is kept for each party member')

local tick = gc:match('auto CGambitsContainer::Tick(.-)\n}\n') or ''
check(tick:find('StartTimer(gambit, PTimed)', 1, true) ~= nil, 'a rule that acted starts its timer')
check((gc:match('auto CGambitsContainer::RuleWeaponSkillNow(.-)\n}\n') or ''):find('StartTimer(', 1, true) ~= nil, 'so does a weapon skill rule used right after Sneak Attack')

check((gc:match('void CGambitsContainer::StartTimer(.-)\n}\n') or ''):find('m_timerOfCast = ', 1, true) ~= nil and gc:find('void CGambitsContainer::CastFinished', 1, true) ~= nil,
    'a spell starts it at the end of the cast: an interrupted one does not')

print(string.format('squad_rule_timer: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
