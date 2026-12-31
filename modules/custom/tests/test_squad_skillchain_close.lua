-- "A skillchain is open" and "a partner is ready to close" (gambits_container.cpp) look at the weapon skills that would close.
-- Source checks; the behaviour is in scripts/tests/modules/squad_skillchain_rules.lua (xi_test).
--   luajit test_squad_skillchain_close.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_skillchain_close.lua <server folder>')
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

local open = gc:match('case G_CONDITION::SC_AVAILABLE:(.-)case G_CONDITION::NOT_SC_AVAILABLE:') or ''
check(open:find('GetStartTime() + 3s < timer::now()', 1, true) ~= nil, 'the server\'s 3 s before a weapon skill can close')
check(open:find('ClosesWith(resonanceOf(PSCEffect), triggerTarget, ruleWeaponSkill(gambit))', 1, true) ~= nil and
      open:find('GetTier() > 0', 1, true) == nil, 'open = one of this member\'s weapon skills closes it, an opening as well as a formed one')

local partner = gc:match('auto CGambitsContainer::PotentialCloserReady(.-)\n}\n') or ''
check(partner:find('other.ClosesWith(resonance, target, named)', 1, true) ~= nil, 'a partner by rules: its closing rule\'s weapon skill closes this one')
check(partner:find('!other.ClosesWith(resonance, target, 0)', 1, true) ~= nil, 'a partner by its settings: one of its weapon skills closes this one')

print(string.format('squad_skillchain_close: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
