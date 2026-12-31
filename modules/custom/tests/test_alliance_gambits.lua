-- Alliances, the Gambits side (2026-12-13): what a rule may carry beside its conditions (scope, tactics gate, in turn,
-- fires on its own), eight conditions, the new targets and conditions, and how all of it reaches the engine, the store and
-- the editor. Old Rule Sets and old rule lines must read exactly as before, and a rule without the new fields must go
-- into the engine without a single new mark.
-- The real squad.lua, squad_rulesets.lua, squad_rulesets_store.lua, gambits_squad.lua and gambits_member.lua on the
-- stand-ins of test_squad_rule_notes.lua (its first section).
--   luajit test_alliance_gambits.lua <server folder>
local here = (arg[0] or ''):match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_rule_notes.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ 1%. a Stock set') or base:find('\n%-%- %-+ 1%. a Stock set'), 'test_squad_rule_notes.lua: the first section was not found')
local body = [==[
-- (2026-12-15) alliances switched on (squad.lua xi.squad.alliancesOn reads this): every alliance field needs it
xi.settings = xi.settings or {}
xi.settings.main = xi.settings.main or {}
xi.settings.main.SQUAD_ALLIANCES = 1

local function setOf(rules, job)
    return { format = R.SET_FORMAT, version = R.VERSION, id = 'x', name = 'X', job = job or 'WHM', num = 1, rules = rules }
end

local function problems(rule, job)
    return table.concat(R.setProblems(setOf({ rule }, job)) or {}, ' / ')
end

local function cure(more)
    local rule = { target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' } }
    for k, v in pairs(more or {}) do rule[k] = v end
    return rule
end

-- ---------------------------------------------------------------- 1. the numbers the engine and the scripts share
local gh = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.h')
local gc = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
local ah = readAll(SERVER .. '/src/map/ai/helpers/squad_alliance.h')
-- (2026-12-14, agreed with wildthing) the alliance work's own blocks: conditions 150-179, targets 40-49; upstream counts on from
-- 91 and 18
local ALLY_CONDS = { RULE_SCOPE = 150, TACTIC_IN = 151, TACTIC_NOT = 152, IN_TURN = 153, FREE_TWO_HOUR = 154, ENEMY_WATCH = 155,
                     ENEMY_EFFECTS = 156, ENEMY_KILL_NEXT = 157, NOT_FOUGHT = 158, READYING_MS_AOE = 159, CASTING_MA_AOE = 160,
                     HATE_LT_TANK = 161, MAIN_TANK_NOT_ON = 162 }
for name, number in pairs(ALLY_CONDS) do
    check(ai.c[name] == number, 'gambits.lua ai.c.' .. name)
    check(gh:match(name .. '%s*=%s*(%d+),') == tostring(number), 'gambits_container.h G_CONDITION::' .. name)
end
check(ai.t.MAIN_TANK == 40 and ai.t.OFF_TANK == 41, 'gambits.lua: the targets MAIN_TANK and OFF_TANK')
check(gh:match('MAIN_TANK%s*=%s*(%d+),') == '40' and gh:match('OFF_TANK%s*=%s*(%d+),') == '41', 'gambits_container.h: the same numbers')
-- the alliance work's ids are in its blocks, and nothing else is (an upstream id may be anything outside them)
for name, number in pairs(ai.c) do
    if type(number) == 'number' and number < ai.SUBJECT_STEP then
        check((number >= 150 and number <= 179) == (ALLY_CONDS[name] ~= nil), string.format('condition %s = %d: in the alliance block only if it is one', name, number))
    end
end
for name, number in pairs(ai.t) do
    if type(number) == 'number' then
        check((number >= 40 and number <= 49) == (name == 'MAIN_TANK' or name == 'OFF_TANK'), string.format('target %s = %d: the block', name, number))
        check(number < 64, string.format('target %s = %d: below 64 (AddGambit reads the bits above as role filters)', name, number))
    end
end
check(ah:match('HoldMelee%s*=%s*1,') and ah:match('HoldMagic%s*=%s*2,') and ah:match('HoldTwoHour%s*=%s*4,') and ah:match('Kiting%s*=%s*8,'),
      'squad_alliance.h: the gate bits of ALLY_GATES (INTERFACE.md section 4)')
check(ah:match('Party1%s*=%s*1,') and ah:match('Party3%s*=%s*3,') and ah:match('Alliance%s*=%s*4,'), 'squad_alliance.h: the scope numbers')
check(R.SCOPES.PARTY1 == 1 and R.SCOPES.PARTY2 == 2 and R.SCOPES.PARTY3 == 3 and R.SCOPES.ALLIANCE == 4, 'squad_rulesets.lua: the same scope numbers')
for _, var in ipairs({ 'ALLY_PARTY', 'ALLY_GATES', 'ALLY_TANK', 'ALLY_SUPPORT', 'ALLY_MB', 'ALLY_KILL', 'ALLY_SLEEP', 'ALLY_TACTICS',
                       'ALLY_TURN_STUN', 'ALLY_TURN_SLEEP', 'ALLY_TURN_RAISE', 'ALLY_TURN_2HR' }) do
    check(has(ah, '"' .. var .. '"'), 'squad_alliance.h reads ' .. var)
end

-- the party walks: the owner's own party, never again the player's (the one deliberate change for a single party: the same party)
local tickAt = assert(gc:find('auto CGambitsContainer::Tick', 1, true))
local tickEnd = assert(gc:find('auto CGambitsContainer::InRole', tickAt, true))
local tick = gc:sub(tickAt, tickEnd)
check(not has(tick, 'Master()->ForPartyWithTrusts'), 'Tick: no party target walks the player\'s party any more')
check(has(tick, 'for (auto* PMember : ScopeMembers(gambit, ally))'), 'Tick: the party targets walk the members the rule\'s scope means')
check(has(gc, 'PChar->ForPartyWithTrusts(fn);') and has(gc, 'PMaster->ForPartyWithTrusts(fn);'), 'ForOwnParty: a character\'s own party, a trust\'s master\'s')
check(has(gc, 'stored.scope_wide = RuleScopeWide(stored);'), 'the action\'s data decides once whether a scope may be wider (AddGambit)')
check(has(gc, 'if (gambit.scope_wide)\n        {\n            return al::ScopeOf(gambit.scope);\n        }\n\n        return al::Scope::Own;'),
      'ScopeMembers: a scope the data does not allow is the member\'s own party')
check(has(gc, 'xi::TargetType::PlayerAlliance | xi::TargetType::PlayerDead'), 'RuleScopeWide: the alliance flag, or the dead for Raise')
check(has(gc, 'if (!al::InPlay(gambit.tactics_in, gambit.tactics_not, ally.tactics))') and
      gc:find('if (!al::InPlay(gambit.tactics_in', 1, true) < gc:find('// (other trusts only need the reach under the retail area range', 1, true),
      'Tick: a rule out of play is skipped before its target and conditions')

check(has(gc, 'const bool flying  = PFoe->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::AllMiss) && squad::alliance::SwitchedOn();'),
      'NOT_IN_MELEE_REACH: a wyrm in the air (All Miss) is out of melee reach (with alliances switched on)')
local gs = readAll(SERVER .. '/modules/custom/lua/gambits_squad.lua')
check(has(gs, 'R.ALLY_COND_NAMES[name] and not (withAlly and R.allianceReady ~= nil and R.allianceReady())'),
      'gambits_squad.lua: the alliance conditions are offered only to an editor that says it knows them (catm "...a")')
-- (2026-12-14) the Stock sets' alliance conditions: a cap word of their own, and only to an editor that asks with "ab"
check(has(gs, 'R.ALLY_STOCK_NAMES[name] and not (withAlly2 and R.allyStockReady ~= nil and R.allyStockReady())') and
      has(gs, "words[#words + 1] = 'ally2'") and has(gs, "local allies2 = flags == 'jmfsohgab' or flags == 'jmfsohgwab'"),
      'gambits_squad.lua: NOT_FOUGHT, READYING_MS_AOE and CASTING_MA_AOE are offered only with cap ally2, to an editor asking "...ab"')
check(has(readAll(SERVER .. '/modules/custom/cpp/squad.cpp'), '"SquadAllianceStockEngine"'), 'squad.cpp registers SquadAllianceStockEngine')
-- (2026-12-14) the tank-relative hate condition: its own cap word, offered only to an editor asking "...abt", read by the engine
-- with the same choice of tank as the target MAIN_TANK
check(has(gs, 'R.ALLY_HATE_NAMES[name] and not (withAllyHate and R.allyHateReady ~= nil and R.allyHateReady())') and
      has(gs, "words[#words + 1] = 'allyhate1'") and has(gs, 'R.allyHateReady() and') and has(gs, "local allyHate = flags == 'jmfsohgabt' or flags == 'jmfsohgwabt'"),
      'gambits_squad.lua: HATE_LT_TANK is offered only with cap allyhate1, to an editor asking "...abt"')
check(has(readAll(SERVER .. '/modules/custom/cpp/squad.cpp'), '"SquadAllianceHateTankEngine"'), 'squad.cpp registers SquadAllianceHateTankEngine')
check(has(gc, 'case G_CONDITION::HATE_LT_TANK:') and has(gc, 'squad::alliance::HateBelowTank(selfIsTank, !tanks.empty(), mine, tank, high,') and
      has(gc, 'return IsMainTank(PMember, mainPlace, activeTank);') and has(gc, '!IsMainTank(PMember, mainPlace, activeTank)'),
      'HATE_LT_TANK: HateBelowTank, with the tank the target MAIN_TANK means (one IsMainTank for both)')
check(has(gc, 'case G_CONDITION::NOT_FOUGHT:') and has(gc, 'squad::alliance::NotFought(SomebodyFights(triggerTarget), KillTarget(ReadAlly()) == triggerTarget)'),
      'NOT_FOUGHT is SomebodyFights (a monster somebody attacks is never slept) and not the kill target')
check(has(gc, 'squad::alliance::IsAreaMove(PSkill->getAoe())'), 'READYING_MS_AOE reads the area of the loaded mob skill data')
check(has(gc, 'if (gambit.target_selector == G_TARGET::ENEMY_ADD && AreaSleepBlocked(PSpell, target, ally))'),
      'SpellBlocked: an area sleep on an add that would reach the fight is held (the safety the old sleep duty had)')
check(has(gc, 'potentialTargets = KeepAsleepAdd(reachYalms, ally);'), '"keep asleep <t>": the target of a sleep row on adds')
-- (2026-12-14) the hidden target overrides are named in the rule's status ("used 3 s ago on Fafnir (kill order)")
check(has(gc, 'return fmt::format("{} (kill order)", target->getName());') and has(gc, 'return fmt::format("{} (support pt{})", target->getName(), ally.support);')
      and has(gc, 'return fmt::format("{} (kept asleep)", target->getName());'), 'the rule status says the kill order, support or keep asleep moved its target')
check(xi.squad.ruleNotes.entry({ row = 2, state = 1, arg = 0, used = 3, target = 'Fafnir (kill order)' }) == '2:1:0:3:Fafnir (kill order)' and
      xi.squad.ruleNotes.entry({ row = 1, state = 1, arg = 0, used = 1, target = 'Mira (support pt2)' }) == '1:1:0:1:Mira (support pt2)', 'and the words reach the editor')
-- (2026-12-14, the owner) nothing acts before or outside the rules: the sleep duty that picked and cast a sleep itself is gone
check(not has(gc, 'SleepDuty') and not has(gh, 'SleepDuty') and not has(gc, 'GetBestAvailable(xi::SpellFamily::Sleep') and
      not has(gc, 'GetBestAvailable(xi::SpellFamily::FoeLullaby') and not has(gc, 'GetAvailable(xi::Spell::Repose'),
      'no engine code picks a sleep spell outside a rule (SleepDuty is deleted)')
-- (2026-12-17, the owner) "the main tank is not on this monster" is a condition the player sees; the hidden block is gone with plans
check(has(gc, 'al::SwitchedOn() && !UsesPlans(POwner) && gambit.category == al::Category::Hate') and has(gc, 'case G_CONDITION::MAIN_TANK_NOT_ON:') and
      has(gc, 'mine || std::ranges::none_of(tanks,'), 'a hate rule waits for its own conditions alone, and the condition asks whom the target Main tank means')
-- (2026-12-17, the owner) the player as the active tank: one source, alliance_stand.lua; the engine reads it for a player with plans
local _, asks = gc:gsub('ActingMainTanks%(PEnemy%)', '')
check(asks == 2 and has(gc, 'ActiveTank(POwner->GetBattleTarget())') and has(gc, 'al::IsOffTank(activeTank, PMember->id, mainPlace, place)') and
      has(gc, 'if (!UsesPlans(POwner))\n    {\n        return 0;\n    }\n\n    uint32 enemy = 0;'), 'both conditions and the targets Main tank and Off tank ask who the active tank of that monster is')
check(has(ah, '"ALLY_TANK_MOB"') and has(ah, '"ALLY_TANK_ID"') and has(readAll(SERVER .. '/modules/custom/lua/alliance_stand.lua'), 'ALLY_TANK_MOB = mob, ALLY_TANK_ID = tank'),
      'the two sides name the same values')
check(has(readAll(SERVER .. '/modules/custom/cpp/squad.cpp'), '"SquadMainTankNotOnEngine"'), 'squad.cpp registers SquadMainTankNotOnEngine')
-- (2026-12-17, audit 46) a sleep row ticked "Also out of combat" needs no tactic
check(has(gc, '(gambit.tactics_in != 0 || squad::alliance::SwitchedOn())'), 'the Stock sleep rows run for a sleeper that stands back')
-- (2026-12-17) "support ptN": the lowest HP of that party first
check(has(gc, 'if (ServedFirst(gambit, ally, a) != ServedFirst(gambit, ally, b))'), 'the target "lowest HP" serves the supported party first')
check(has(gc, 'role == squad::partyrole::MultiBase) && !UsesPlans(POwner);'), '"Party has a tank" with plans: the role Tank alone')
check(has(gc, 'AfterSleepOnAdd(gambit, target, now);') and has(gc, 'PAdd->SetLocalVar(al::VarSlept, POwner->id);'),
      'a sleep row\'s cast on an add sets ALLY_SLEPT')
-- (2026-12-17, the owner: keep trying) a sleep row leaves an add alone only when it is immune to that kind of sleep, by the flag the
-- game's own "completely resists" comes from; no mark and no count of failed casts
check(has(gc, 'PFoe->hasImmunity(dark ? xi::Immunity::DarkSleep : xi::Immunity::LightSleep)') and
      has(gc, '(dark ? xi::Mod::DARK_SLEEP_RES_RANK : xi::Mod::LIGHT_SLEEP_RES_RANK) - PFoe->getMod(xi::Mod::SLEEP_IMMUNOBREAK) >= NeverRank') and not has(gc, 'NoSleep') and not has(ah, 'NoSleep'),
      'the engine asks the immunity flag and the resistance rank of that kind of sleep')
check(has(gc, 'if (!UsesPlans(POwner))') and has(gc, 'm_AddTries[target->id] = at::RecordTry'), 'with plans three tries in a minute are no pause either')
check(has(gc, 'if (al::SwitchedOn() && !byKeepAsleep && RuleTurn(gambit) == al::Turn::Sleep && !gambit.actions.empty())'), 'keep asleep is exempt, and alliances switched off are the release')
-- (fix 5, review 3-A #2) the Cure / -na guard passes the member over and the row goes on; only in a formed alliance
check(has(gc, 'if (targetMatchAllPredicates && ally.party != 0 && HealComing(PFirst, potentialTarget))') and
      not has(gc, '    if (ally.party != 0 && target->objtype != TYPE_MOB && !IsRealAreaSpell(PSpell) &&'),
      'the Cure guard is on the candidates (alliance only), not on the row after its target was chosen')

-- the game data itself: Cure reaches the alliance, Curaga and Regen do not, Raise goes on the dead
local spells = readAll(SERVER .. '/data/spells.yaml')
local function targetsOf(name)
    return spells:match('\n  ' .. name .. ':\n.-\n    targets:%s*%[([^%]]*)%]') or ''
end
check(has(targetsOf('cure'), 'player_alliance') and has(targetsOf('haste'), 'player_alliance'), 'data: Cure and Haste reach the alliance')
check(not has(targetsOf('curaga'), 'player_alliance') and not has(targetsOf('regen'), 'player_alliance'), 'data: Curaga and Regen stay in the party')
check(has(targetsOf('raise'), 'player_dead'), 'data: Raise goes on the dead')

-- ---------------------------------------------------------------- 2. eight conditions
check(R.MAX_CONDS == 8, 'eight conditions a rule')
local eight = {}
for i = 1, 8 do eight[i] = { 'HPP_LT', 10 * i } end
check(problems({ target = 'PARTY', conds = eight, action = { 'family', 'CURE' } }) == '', 'eight are taken')
eight[9] = { 'HPP_LT', 95 }
check(problems({ target = 'PARTY', conds = eight, action = { 'family', 'CURE' } }):find('1-8 conditions', 1, true) ~= nil, 'nine are refused')
eight[9] = nil

-- ---------------------------------------------------------------- 3. the new fields: refused on an older map server, checked on this one
check(problems(cure()) == '', 'a rule as before - ' .. problems(cure()))
for _, more in ipairs({ { scope = 'ALLIANCE' }, { tactics = { 'air' } }, { notTactics = { 'cleave' } }, { turn = true }, { free2hr = true } }) do
    check(problems(cure(more)):find('updated map server', 1, true) ~= nil, 'an older map server refuses ' .. next(more))
end
check(problems({ target = 'MAIN_TANK', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' } }):find('updated map server', 1, true) ~= nil, 'and the target MAIN_TANK')
check(problems({ target = 'TARGET', cond = { 'ENEMY_WATCH', 'STUN' }, action = { 'spell', 'STUN' } }, 'BLM'):find('updated map server', 1, true) ~= nil, 'and ENEMY_WATCH')

SquadAllianceEngine = function() return 1 end
for _, more in ipairs({ { scope = 'ALLIANCE' }, { scope = 'PARTY2' }, { tactics = { 'air', 'cleave' } }, { notTactics = { 'cleave' } },
                        { tactics = { 'air' }, notTactics = { 'burn' } }, { turn = true }, { free2hr = true }, { turn = false } }) do
    check(problems(cure(more)) == '', next(more) .. ' is taken - ' .. problems(cure(more)))
end
for _, more in ipairs({ { scope = 'PARTY4' }, { scope = 4 }, { tactics = {} }, { tactics = { 'Air' } }, { tactics = { 'two words' } },
                        { tactics = { 'air' }, notTactics = { 'air' } }, { tactics = 'air' }, { turn = 1 }, { free2hr = 'yes' },
                        { notTactics = { 'averyveryverylongtacticname' } } }) do
    check(problems(cure(more)) ~= '', next(more) .. ' ' .. tostring(more[next(more)]) .. ' is refused')
end
check(problems({ target = 'SELF', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, scope = 'ALLIANCE' }):find('party target', 1, true) ~= nil,
      'a scope needs a party target')
for _, target in ipairs({ 'MAIN_TANK', 'OFF_TANK' }) do
    check(problems({ target = target, cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, scope = 'ALLIANCE' }) == '', target .. ' with a scope is taken')
end
for _, c in ipairs({ { 'ENEMY_WATCH', 'STUN' }, { 'ENEMY_EFFECTS', { 'CHAINSPELL', 'MANAFONT' } }, { 'ENEMY_EFFECTS', { 'CHAINSPELL' } }, { 'ENEMY_KILL_NEXT' } }) do
    local why = problems({ target = 'TARGET', cond = c, action = { 'spell', 'STUN' } }, 'BLM')
    check(why == '', c[1] .. ' is taken - ' .. why)
end
for _, c in ipairs({ { 'ENEMY_WATCH' }, { 'ENEMY_WATCH', 'stun' }, { 'ENEMY_EFFECTS', 'CHAINSPELL' }, { 'ENEMY_EFFECTS', {} },
                     { 'ENEMY_EFFECTS', { 'CHAINSPELL', 'MANAFONT', 'HASTE', 'SLOW' } }, { 'ENEMY_KILL_NEXT', 3 } }) do
    check(problems({ target = 'TARGET', cond = c, action = { 'spell', 'STUN' } }, 'BLM') ~= '', c[1] .. ' ' .. tostring(c[2]) .. ' is refused')
end

-- (2026-12-14, wildthing) ENMITY_ABOVE is gone (HATE_LT_TANK took its place): a stored set that still names it is refused as
-- any unknown condition, so R.load skips the whole set and says why
check(ai.c.ENMITY_ABOVE == nil and R.CONDITIONS.ENMITY_ABOVE == nil and R.ALLY_COND_NAMES.ENMITY_ABOVE == nil, 'ENMITY_ABOVE is gone')
check(problems({ target = 'TARGET', cond = { 'ENMITY_ABOVE', 80 }, action = { 'spell', 'STUN' } }, 'BLM'):find('unknown condition ENMITY_ABOVE', 1, true) ~= nil,
    'a rule with ENMITY_ABOVE is refused as an unknown condition')

-- (2026-12-14) the Stock sets' alliance conditions: refused on a map server without them, taken with it
for _, c in ipairs({ { 'NOT_FOUGHT' }, { 'READYING_MS_AOE' }, { 'CASTING_MA_AOE' } }) do
    check(problems({ target = 'ENEMY_ADD', cond = c, action = { 'family', 'SLEEP' } }, 'BLM'):find('updated map server', 1, true) ~= nil,
        c[1] .. ' needs the map server that has it')
end

SquadAllianceStockEngine = function() return 1 end
for _, c in ipairs({ { 'NOT_FOUGHT' }, { 'READYING_MS_AOE' }, { 'CASTING_MA_AOE' }, { 'NOT_FOUGHT', of = 'ENEMY' } }) do
    local why = problems({ target = 'ENEMY_ADD', conds = { c }, action = { 'family', 'SLEEP' } }, 'BLM')
    check(why == '', c[1] .. ' is taken - ' .. why)
end

check(problems({ target = 'ENEMY_ADD', cond = { 'NOT_FOUGHT', 3 }, action = { 'family', 'SLEEP' } }, 'BLM') ~= '', 'NOT_FOUGHT takes no value')

-- (2026-12-14) HATE_LT_TANK: refused on a map server without it, then a percent 1-100 with no subject, like HATE_LT
local nukeRow = function(c) return { target = 'TARGET', conds = { { 'NOT_SC_AVAILABLE' }, c }, action = { 'nuke' } } end
check(problems(nukeRow({ 'HATE_LT_TANK', 80 }), 'BLM'):find('updated map server', 1, true) ~= nil, 'HATE_LT_TANK needs the map server that has it')
SquadAllianceHateTankEngine = function() return 1 end
SquadMainTankNotOnEngine = function() return 1 end
for _, n in ipairs({ 1, 50, 80, 100 }) do
    local why = problems(nukeRow({ 'HATE_LT_TANK', n }), 'BLM')
    check(why == '', 'HATE_LT_TANK ' .. n .. ' is taken - ' .. why)
end
for _, c in ipairs({ { 'HATE_LT_TANK' }, { 'HATE_LT_TANK', 0 }, { 'HATE_LT_TANK', 101 }, { 'HATE_LT_TANK', 'much' }, { 'HATE_LT_TANK', 80, of = 'SELF' } }) do
    check(problems(nukeRow(c), 'BLM') ~= '', 'HATE_LT_TANK ' .. tostring(c[2]) .. (c.of and ' of SELF' or '') .. ' is refused')
end

-- (2026-12-17) who takes hate without being a tank, as the plan check asks (M.hateRows): the Stock rows ask for a tank themselves
do
    local GM2 = dofile('../lua/gambits_member.lua')
    local who = { getID = function() return 77 end }
    local RS = require('modules/custom/lua/squad_rulesets')
    local kept = RS.memberRules
    local function rows(...) RS.memberRules = { [77] = { ... } } return GM2.hateRows(who) end
    local plain = { target = 'TARGET', cond = { 'NOT_HAS_TOP_ENMITY' }, action = { 'ja', 'PROVOKE' } }
    check(rows(plain).any and rows(plain).loose == 'Provoke', 'a Provoke row that asks for nothing: named')
    for _, cond in ipairs({ { 'IN_ROLE_TANK', of = 'SELF' }, { 'NOT_PT_HAS_TANK' }, { 'MAIN_TANK_NOT_ON' } }) do
        local found = rows({ target = 'TARGET', conds = { { 'NOT_HAS_TOP_ENMITY' }, cond }, action = { 'ja', 'PROVOKE' } })
        check(found.any and found.loose == nil, cond[1] .. ': a hate row that minds the tank')
    end

    check(rows({ target = 'TARGET', cond = { 'ALWAYS' }, action = { 'nuke' } }).any == false, 'no hate row')
    -- (soak) a Shield Bash on a casting enemy is there to stop it: nothing to warn about, also in the sets that come with the game
    local bash = { target = 'TARGET', cond = { 'CASTING_MA' }, action = { 'ja', 'SHIELD_BASH' } }
    check(rows(bash).any and rows(bash).turns == nil and rows(bash).loose == nil, 'Shield Bash on a casting enemy: no row that takes the monster')
    check(rows({ target = 'TARGET', cond = { 'NOT_HAS_TOP_ENMITY' }, action = { 'ja', 'SHIELD_BASH' } }).turns == 'Shield Bash', 'Shield Bash for hate: named as before')
    -- (review) only what interrupts, and only a row that can run for nothing else
    for _, name in ipairs({ 'PROVOKE', 'ANIMATED_FLOURISH', 'FLASH' }) do
        local found = rows({ target = 'TARGET', cond = { 'CASTING_MA' }, action = { name == 'FLASH' and 'spell' or 'ja', name } })
        check(found.turns ~= nil and found.loose ~= nil, string.format('%s on a casting enemy stops nothing: named', name))
    end

    local either = { target = 'TARGET', conds = { { 'CASTING_MA' }, { 'NOT_HAS_TOP_ENMITY', orPrev = true } }, action = { 'ja', 'SHIELD_BASH' } }
    check(rows(either).turns == 'Shield Bash' and rows(either).loose == 'Shield Bash', 'Shield Bash "casting, or not the top of its hate": named')
    local both = { target = 'TARGET', conds = { { 'CASTING_MA' }, { 'READYING_MS', orPrev = true }, { 'NOT_HAS_TOP_ENMITY' } }, action = { 'ja', 'SHIELD_BASH' } }
    check(rows(both).turns == nil, 'Shield Bash "casting or readying a move", and more: not named')
    check(rows({ target = 'TARGET', conds = { { 'CASTING_MA', of = 'SELF' } }, action = { 'ja', 'SHIELD_BASH' } }).turns ~= nil, 'its own casting is no reason to interrupt: named')
    local sets = dofile('../lua/squad_default_sets.lua')
    local seen = 0
    for job, set in pairs(sets.alliance) do
        seen = seen + 1
        local found = rows(unpack(set.rules))
        check(found.turns == nil, string.format('Stock Alliance set %s: the check does not warn about its %s', tostring(job), tostring(found.turns)))
    end

    check(seen > 10, string.format('(all Stock Alliance sets: %d)', seen))
    RS.memberRules = {}
    check(GM2.hateRows(who) == nil, 'rules not known here: nothing to say')
    RS.memberRules = kept
end

-- at most 32 tactics a set
local many = {}
for i = 1, 33 do many[i] = cure({ id = 'r' .. i, tactics = { 't' .. i } }) end
check(table.concat(R.setProblems(setOf(many)), ' / '):find('at most 32 tactics', 1, true) ~= nil or #many > R.MAX_RULES, '33 tactics are refused (or 33 rules are)')

-- ---------------------------------------------------------------- 4. the tactics of a set as bits, in the order it first names them
local tacticSet = setOf({
    cure({ id = 'r1', tactics = { 'air', 'cleave' } }),
    cure({ id = 'r2', notTactics = { 'cleave' } }),
    cure({ id = 'r3', tactics = { 'burn' }, notTactics = { 'air' } }),
    cure({ id = 'r4' }),
})
local bits, count = R.tacticBits(tacticSet)
check(count == 3 and bits.air == 0 and bits.cleave == 1 and bits.burn == 2, 'air 0, cleave 1, burn 2')
check(R.tacticMask(bits, { 'air', 'cleave' }) == 3 and R.tacticMask(bits, { 'burn' }) == 4 and R.tacticMask(bits, nil) == 0, 'a rule\'s names as a mask')
check(R.tacticMask(bits, { 'unknown' }) == 0, 'a name the set does not carry is no bit')
local plainBits, plainCount = R.tacticBits(setOf({ cure() }))
check(plainCount == 0 and next(plainBits) == nil, 'a set without tactics names none')
check(R.effectsArg({ 'CHAINSPELL', 'MANAFONT' }) == xi.effect.CHAINSPELL + xi.effect.MANAFONT * 1024, 'two effects in one argument, 10 bits each')
check(R.effectsArg({}) == nil and R.effectsArg({ 'NOSUCHEFFECT' }) == nil, 'no effect, an unknown effect: nothing')

-- ---------------------------------------------------------------- 5. into the engine: marks only for a rule that asks for them
local function spawn(set, id, job)
    local t = entity(xi.objType.TRUST, { id = id, level = 75, job = job or xi.job.WHM, name = 'Mate' })
    t.master = owner
    t:setLocalVar('SQUAD_ID', 7)
    local saved = R.forMob
    R.forMob = function()
        return { num = 3, name = set.name, job = set.job, total = #set.rules,
                 rules = R.usableRules(set, { job = job or xi.job.WHM, level = 75, subJob = 0, subLevel = 0, owner = owner }) }
    end
    local ok, err = pcall(H.squadSpawn, t)
    R.forMob = saved
    check(ok, 'squadSpawn runs - ' .. tostring(err))
    return t
end

local function marksOf(gambit)
    local seen = {}
    local function walk(v)
        if type(v) == 'table' then
            if type(v[1]) == 'number' and type(v[2]) == 'number' then seen[v[1]] = v[2] end
            for _, x in pairs(v) do walk(x) end
        end
    end
    walk(gambit.condition)
    return seen
end

local MARKS = { ai.c.RULE_SCOPE, ai.c.TACTIC_IN, ai.c.TACTIC_NOT, ai.c.IN_TURN, ai.c.FREE_TWO_HOUR }
local plain = spawn(setOf({ cure(), cure({ id = 'r2', cond2 = { 'NOT_STATUS', 'HASTE' } }) }), 310)
check(#plain.gambits == 2, 'the plain rules went in - ' .. #plain.gambits)
for i, g in ipairs(plain.gambits) do
    local seen = marksOf(g)
    for _, mark in ipairs(MARKS) do
        check(seen[mark] == nil, string.format('a rule as before carries no mark (rule %d, condition %d)', i, mark))
    end
end
check(R.memberBits[310] == nil, 'a set without tactics leaves no bits for its member')

local gated = spawn(tacticSet, 311)
check(#gated.gambits == 4, 'the gated rules went in - ' .. #gated.gambits)
local m1, m2, m3, m4 = marksOf(gated.gambits[1]), marksOf(gated.gambits[2]), marksOf(gated.gambits[3]), marksOf(gated.gambits[4])
check(m1[ai.c.TACTIC_IN] == 3 and m1[ai.c.TACTIC_NOT] == nil, 'in: air, cleave = 3')
check(m2[ai.c.TACTIC_IN] == nil and m2[ai.c.TACTIC_NOT] == 2, 'not: cleave = 2')
check(m3[ai.c.TACTIC_IN] == 4 and m3[ai.c.TACTIC_NOT] == 1, 'in: burn = 4, not: air = 1')
check(m4[ai.c.TACTIC_IN] == nil and m4[ai.c.TACTIC_NOT] == nil, 'the rule without a gate has none')
check(R.memberBits[311] ~= nil and R.memberBits[311].burn == 2, 'the member\'s bits are noted for ALLY_TACTICS')

local flagged = spawn(setOf({
    cure({ id = 'r1', scope = 'ALLIANCE' }),
    cure({ id = 'r2', scope = 'PARTY2', turn = true }),
    { id = 'r3', target = 'SELF', cond = { 'HPP_LT', 30 }, action = { 'ja', 'BENEDICTION' }, free2hr = true },
    { id = 'r4', target = 'MAIN_TANK', cond = { 'HPP_LT', 60 }, action = { 'family', 'CURE' }, scope = 'ALLIANCE' },
}), 312)
check(#flagged.gambits == 4, 'the flagged rules went in - ' .. #flagged.gambits)
check(marksOf(flagged.gambits[1])[ai.c.RULE_SCOPE] == 4, 'scope alliance = 4')
check(marksOf(flagged.gambits[2])[ai.c.RULE_SCOPE] == 2 and marksOf(flagged.gambits[2])[ai.c.IN_TURN] == 1, 'scope party 2, in turn')
check(marksOf(flagged.gambits[3])[ai.c.FREE_TWO_HOUR] == 1, 'fires on its own')
check(flagged.gambits[4].target == ai.t.MAIN_TANK, 'the target Main tank')

local watch = spawn(setOf({
    { id = 'r1', target = 'TARGET', conds = { { 'ENEMY_WATCH', 'STUN' }, { 'ENEMY_EFFECTS', { 'CHAINSPELL', 'MANAFONT' } },
                                             { 'ENEMY_KILL_NEXT' }, { 'MPP_GTE', 10, of = 'SELF' } }, action = { 'spell', 'STUN' }, turn = true },
}, 'BLM'), 313, xi.job.BLM)
check(#watch.gambits == 1, 'the watchlist rule went in - ' .. #watch.gambits)
local w1 = watch.gambits[1] and marksOf(watch.gambits[1]) or {}
check(w1[ai.c.ENEMY_WATCH] == R.nameHash('STUN'), 'the watchlist by the number of its name')
check(w1[ai.c.ENEMY_EFFECTS] == xi.effect.CHAINSPELL + xi.effect.MANAFONT * 1024, 'the effects packed')
check(w1[ai.c.ENEMY_KILL_NEXT] == 0 and w1[ai.c.IN_TURN] == 1, 'the kill order, in turn')

-- a rule that asks for a mark an older engine does not have is left out (it must not run in every tactic)
SquadAllianceEngine = nil
local older = spawn(tacticSet, 314)
check(#older.gambits == 1, 'an older map server: only the rule without a gate goes in - ' .. #older.gambits)
SquadAllianceEngine = function() return 1 end

-- ---------------------------------------------------------------- 6. which tactics are on, as the member's own bits; the watchlists
local GM = dofile(SERVER .. '/modules/custom/lua/gambits_member.lua')
local on, lists, listened = { cleave = true, burn = true, other = true }, { stun = { 'absolute terror', 'Horrid Roar' } }, {}
xi.alliance = {
    tacticsOf = function() return on end,
    record = function() return { plan = { watchlists = lists } } end,
    controllerOf = function() return owner end,
    all = function() return { gated } end,
    listen = function(event, fn, key) listened[event] = { fn = fn, key = key } end,
}
check(GM.writeTactics(gated) == 6 and gated:getLocalVar('ALLY_TACTICS') == 6, 'cleave and burn on = bits 1 and 2 = 6 (a tactic its set does not name is no bit)')
on = {}
check(GM.writeTactics(gated) == 0, 'no tactic on = 0')
on = { air = true }
check(GM.writeTactics(plain) == 0, 'a member whose set names no tactic reads 0')
check(GM.usesTactic(gated, 'air') and GM.usesTactic(gated, 'Cleave') and not GM.usesTactic(gated, 'kite') and not GM.usesTactic(plain, 'air'),
      'which members\' sets name a tactic ("no rule uses air")')

GM.allyApply(gated, owner)
check(xi.alliance.tacticChecker == GM.usesTactic, 'the tactic checker is registered')
check(listened.tactics and listened.member and listened.watchlist and listened.plan and listened.tactics.key == 'gambits_member', 'it listens to tactics, member, watchlist and plan, with a key')
check(gated:getLocalVar('ALLY_TACTICS') == 1, 'the rules were built: air on = 1')
local stunVar = string.format('ALLY_WL_%d_%d', R.nameHash('STUN'), R.nameHash('ABSOLUTE_TERROR'))
local roarVar = string.format('ALLY_WL_%d_%d', R.nameHash('STUN'), R.nameHash('HORRID_ROAR'))
check(gated:getLocalVar(stunVar) == 1 and gated:getLocalVar(roarVar) == 1, 'the watchlist\'s names are on the member, as numbers')
lists = { stun = { 'horrid roar' } }
listened.watchlist.fn(owner)
check(gated:getLocalVar(stunVar) == 0 and gated:getLocalVar(roarVar) == 1, 'a name taken off the watchlist is taken off the member')
on = { air = true, burn = true }
listened.tactics.fn(owner, nil, { name = 'burn', on = true })
check(gated:getLocalVar('ALLY_TACTICS') == 5, 'a tactic called: the members get their bits anew')
check(xi.alliance.tacticWriter == GM.writeTactics, 'the writer of the built-in tactics is registered (alliance.lua calls it whenever it writes a member)')
-- (2026-12-14) the Stock rows on the built-in tactics: which rows are in play as the alliance's state changes, with the bits
-- the member's own set gives them (the engine's test: squad_alliance.h InPlay). Since the built-in Alliance set: the rows of the
-- Stock Alliance sets; the party Stock sets have no gated row at all (upstream's)
do
    for _, job in ipairs({ 'BLM', 'WHM', 'RDM', 'PLD', 'WAR', 'MNK', 'DRK', 'BRD', 'BLU', 'NIN' }) do
        local gatedRows = 0
        for _, rule in ipairs(R.stockSet(job).rules) do
            gatedRows = gatedRows + ((rule.tactics ~= nil or rule.notTactics ~= nil or rule.turn) and 1 or 0)
        end

        check(gatedRows == 0, string.format('the party Stock %s: no alliance row, no gate', job))
    end

    local stockBlm = R.stockSet('BLM', 'alliance')
    local bits = R.tacticBits(stockBlm)
    R.memberBits[gated:getID()] = bits
    local function inPlay(set, mask)
        local out = {}
        for _, rule in ipairs(set.rules) do
            local inM, notM = R.tacticMask(bits, rule.tactics), R.tacticMask(bits, rule.notTactics)
            local playing = (inM == 0 or bit.band(inM, mask) ~= 0) and bit.band(notM, mask) == 0
            if playing and (rule.tactics ~= nil or rule.notTactics ~= nil) then
                out[#out + 1] = rule.action[2] or rule.action[1]
            end
        end

        return table.concat(out, ' ')
    end

    on = {}
    check(inPlay(stockBlm, GM.writeTactics(gated)) == '', 'Stock Alliance BLM, a single party: no alliance row in play')
    on = { alliance = true }
    check(inPlay(stockBlm, GM.writeTactics(gated)) == 'STUN RERAISE', 'a formed alliance: the gated rows Stun and the /WHM Reraise are in play')
    -- (2026-12-16, the owner with wildthing) the sleep rows have no gate any more: they run whenever their own conditions hold
    local sleepRows, ungated = 0, 0
    for _, rule in ipairs(stockBlm.rules) do
        if rule.target == 'ENEMY_ADD' and type(rule.action) == 'table' and (rule.action[2] == 'SLEEP' or rule.action[2] == 'SLEEPGA') then
            sleepRows = sleepRows + 1
            ungated = ungated + ((rule.tactics == nil and rule.notTactics == nil and rule.turn == true and rule.ooc == true) and 1 or 0)
        end
    end

    check(sleepRows == 2 and ungated == 2, 'the Stock Alliance BLM\'s two sleep rows: no tactic gate, turn and ooc kept')
    -- (2026-12-16) every Stock set as shipped: no rule names sleepadds; the seven sleep rows on an add keep NOT_FOUGHT, the
    -- immunity check, "in turn" and "out of combat"
    local file = assert(io.open('../lua/squad_default_sets.lua', 'rb'))
    local text = file:read('*a')
    file:close()
    local adds, kept = 0, 0
    for line in string.gmatch(text, '[^\n]+') do
        if line:find("target = 'ENEMY_ADD'", 1, true) and (line:find("'SLEEP'", 1, true) or line:find("'SLEEPGA'", 1, true) or line:find("'FOE_LULLABY'", 1, true) or
            line:find("'HORDE_LULLABY'", 1, true) or line:find("'REPOSE'", 1, true)) then
            adds = adds + 1
            kept = kept + ((line:find('NOT_FOUGHT', 1, true) and line:find('NOT_IMMUNE_TO', 1, true) and line:find('turn = true', 1, true) and
                line:find('ooc = true', 1, true)) and 1 or 0)
        end
    end

    check(text:find('sleepadds', 1, true) == nil and adds == 7 and kept == 7, string.format('the Stock sets: no sleepadds; %d sleep rows on an add, %d keep their conditions', adds, kept))
    local stockWhm = R.stockSet('WHM', 'alliance')
    bits = R.tacticBits(stockWhm)
    R.memberBits[gated:getID()] = bits
    on = {}
    check(inPlay(stockWhm, GM.writeTactics(gated)) == 'RAISE PROTECTRA SHELLRA', 'Stock Alliance WHM, a single party: the Raise after the fight (not in an alliance), and Protectra / Shellra as before')
    on = { alliance = true }
    check(inPlay(stockWhm, GM.writeTactics(gated)) == 'CURE RAISE RAISE RAISE PROTECTRA SHELLRA RERAISE', 'a formed alliance: the main tank\'s Cure, the Raises in turn (a healer first after the fight; fix 5), the buffs that wait while the WHM is weak and Reraise; the old rows are out')
end

-- (2026-12-14, roles follow the rows) the roles a member can take, read from the rows its rules were last built from
do
    local sleepers = { spells = { 'SLEEP', 'SLEEP_II', 'SLEEPGA', 'FOE_LULLABY', 'REPOSE' }, families = { 'SLEEP', 'SLEEPGA', 'FOE_LULLABY', 'HORDE_LULLABY' },
                       abilities = {} }
    local stunners = { spells = { 'STUN', 'HEAD_BUTT' }, families = {}, abilities = { 'WEAPON_BASH', 'VIOLENT_FLOURISH' } }
    local raisers = { spells = { 'RAISE', 'RAISE_II' }, families = { 'RAISE' }, abilities = {} }
    local function build(set)
        R.memberRules[gated:getID()] = {}
        for _, rule in ipairs(set.rules) do
            R.gateMarks(gated, rule, {})
        end
    end

    check(xi.alliance.roleChecker == GM.canRole, 'the role checker is registered')
    R.memberRules[gated:getID()] = nil
    check(GM.canRole(gated, 'sleepers', sleepers) == nil, 'rules not noted: no answer (alliance.lua then asks what it can cast)')
    build(R.stockSet('BLM', 'alliance'))
    check(GM.canRole(gated, 'sleepers', sleepers) == true and GM.canRole(gated, 'stunners', stunners) == true and
          GM.canRole(gated, 'raisers', raisers) == false, 'the Stock Alliance Black Mage: a sleeper and a stunner by its rows, no raiser')
    build(R.stockSet('BLM'))
    check(GM.canRole(gated, 'sleepers', sleepers) == false and GM.canRole(gated, 'stunners', stunners) == false,
          'the party Stock Black Mage: neither (it gets the Stock Alliance set in a formed alliance)')
    build(setOf({ cure(), { target = 'TARGET', cond = { 'ALWAYS' }, action = { 'nuke' } } }, 'BLM'))
    check(GM.canRole(gated, 'sleepers', sleepers) == false and GM.canRole(gated, 'stunners', stunners) == false,
          'a hand-written set without a sleep or Stun row: neither, whatever spells it knows')
    build(setOf({ { target = 'PARTY_FALLEN', cond = { 'ALWAYS' }, action = { 'family', 'RAISE' } }, { on = false, target = 'ENEMY_ADD',
          cond = { 'ALWAYS' }, action = { 'family', 'SLEEP' } } }, 'WHM'))
    check(GM.canRole(gated, 'raisers', raisers) == true and GM.canRole(gated, 'sleepers', sleepers) == false, 'a Raise row makes a raiser; a sleep row switched off is none')
    R.memberRules[gated:getID()] = nil
    -- (fix 10) other rows asked instead of the member's own (alliance.lua A.noRuleLines: does the Stock Alliance set have one?)
    check(GM.canRole(gated, 'sleepers', sleepers, R.stockSet('BLM', 'alliance').rules) == true and
          GM.canRole(gated, 'sleepers', sleepers, R.stockSet('BLM').rules) == false and GM.canRole(gated, 'sleepers', sleepers) == nil,
          '(fix 10) given rows: the Stock Alliance Black Mage has a sleep row, the party Stock one none; the member\'s own rules untouched')
end

xi.alliance = nil
check(GM.writeTactics(gated) == 0, 'without the alliance module: 0, as before')

-- ---------------------------------------------------------------- 7. what the data lets an action reach (the editor greys the rest)
check(R.scopeWide({ 'family', 'CURE' }) == nil, 'an older map server cannot say')
SquadActionTargets = function(kind, id)
    if kind == 2 and id == xi.magic.spellFamily.CURE then return 1 + 2 + 4 + 8 + 16 end
    if kind == 0 and id == xi.magic.spell.RAISE then return 32 end
    if kind == 1 and id == xi.jobAbility.PROVOKE then return 4 end
    return 1 + 2
end
check(R.scopeWide({ 'family', 'CURE' }) == true and R.scopeWide({ 'spell', 'RAISE' }) == true, 'Cure reaches the alliance, Raise the dead')
check(R.scopeWide({ 'family', 'CURAGA' }) == false and R.scopeWide({ 'family', 'REGEN' }) == false and R.scopeWide({ 'ja', 'PROVOKE' }) == false,
      'Curaga, Regen, Provoke: the party only')
check(R.scopeWide({ 'curefit' }) == true and R.scopeWide({ 'ranged' }) == false, 'Cure to fit yes; a ranged attack no')
-- a rule with a scope its data does not allow is still a valid rule: the engine keeps it in its own party
check(problems({ target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURAGA' }, scope = 'ALLIANCE' }) == '', 'Curaga with a scope is saved (and ignored by the engine)')

-- ---------------------------------------------------------------- 8. the store keeps every field, old sets read the same
local St = dofile(SERVER .. '/modules/custom/lua/squad_rulesets_store.lua')
local old = setOf({ cure(), { id = 'r2', on = false, target = 'MELEE', exclude = { 'TANK' }, conds = { { 'NOT_STATUS', 'HASTE' }, { 'MPP_GTE', 30, of = 'SELF' } },
                              action = { 'spell', 'HASTE' }, retry = 5, level = 40, wake = true } })
local oldText = St.valueText(old)
check(not oldText:find('scope', 1, true) and not oldText:find('actics', 1, true) and not oldText:find('turn', 1, true) and not oldText:find('free2hr', 1, true),
      'an old set is written without a new field')
check(#R.setProblems(St.loadText('return ' .. oldText)) == 0, 'and read back, it passes')
local new = setOf({ cure({ id = 'r1', scope = 'ALLIANCE', tactics = { 'air', 'cleave' }, notTactics = { 'burn' }, turn = true, free2hr = true }),
                    { id = 'r2', target = 'PARTY', conds = eight, action = { 'family', 'CURE' } } })
local back = St.loadText('return ' .. St.valueText(new))
check(St.valueText(back) == St.valueText(new) and St.rev(back) == St.rev(new), 'a set with every new field and eight conditions is written and read back the same')
check(back.rules[1].scope == 'ALLIANCE' and back.rules[1].tactics[2] == 'cleave' and back.rules[1].notTactics[1] == 'burn' and back.rules[1].turn == true
      and back.rules[1].free2hr == true and #back.rules[2].conds == 8, 'field by field')
check(#R.setProblems(back) == 0, 'and it passes the checks - ' .. table.concat(R.setProblems(back), ' / '))

-- ---------------------------------------------------------------- 9. the editor's lines: old ones unchanged, the 27-field form (field 17: the gear set, v0.4.27)
local G = dofile(SERVER .. '/modules/custom/lua/gambits_squad.lua')
for _, line in ipairs({
    '1,PARTY,HPP_LT,50,,,f,CURE,',
    '0,MELEE-TANK,NOT_STATUS,HASTE,MPP_GTE,30,s,HASTE,5,40,mine',
    '1,TARGET,MB_AVAILABLE,,,,b,,',
    '1,PARTY,HPP_LT,50,MPP_GTE.S,30,f,CURE,,,,STATUS,SLEEP_I,HPP_GTE.E,20,w',
    '1,SELF,NOT_STATUS,PROTECT,,,f,PROTECTRA,,,,,,,,oe',
}) do
    local rule, why = G.decodeRule(line, 1)
    check(rule ~= nil, 'an old line is read: ' .. line .. ' - ' .. tostring(why))
    if rule then
        check(rule.scope == nil and rule.tactics == nil and rule.notTactics == nil and rule.turn == nil and rule.free2hr == nil, 'without a new field: ' .. line)
        check(G.encodeRule(rule, 1) == line, 'and written back the same: ' .. tostring(G.encodeRule(rule, 1)))
    end
end

-- (2026-12-14) HATE_LT_TANK in the editor's line: read, checked and written back the same
do
    local line = '1,TARGET,NOT_SC_AVAILABLE,,HATE_LT_TANK,60,n,,12'
    local rule, why = G.decodeRule(line, 1)
    check(rule ~= nil and G.encodeRule(rule, 1) == line, 'HATE_LT_TANK: an editor line round trip - ' .. tostring(why) .. ' ' .. tostring(rule and G.encodeRule(rule, 1)))
    local found = false
    for _, c in ipairs(rule and (rule.conds or { rule.cond, rule.cond2 }) or {}) do
        found = found or (type(c) == 'table' and c[1] == 'HATE_LT_TANK' and tonumber(c[2]) == 60)
    end
    check(found, 'with its percent')
    check(rule ~= nil and table.concat(R.setProblems(setOf({ rule }, 'BLM')) or {}, ' / ') == '', 'and passes the Rule Set checks')
end

local wide = { id = 'r1', on = true, target = 'TANK', scope = 'ALLIANCE', tactics = { 'air', 'cleave' }, notTactics = { 'burn' }, turn = true, free2hr = true,
               conds = { { 'HPP_LT', 60 }, { 'MPP_GTE', 20, of = 'SELF' }, { 'NOT_STATUS', 'SLEEP_I' }, { 'HPP_GTE', 5 }, { 'ENEMY_WATCH', 'STUN', of = nil },
                         { 'ENEMY_EFFECTS', { 'CHAINSPELL', 'MANAFONT' } } },
               action = { 'family', 'CURE' }, wake = true }
local wire = G.encodeRule(wide, 1)
check(wire == '1,TANK,HPP_LT,60,MPP_GTE.S,20,f,CURE,,,,NOT_STATUS,SLEEP_I,HPP_GTE,5,wtx,,,ENEMY_WATCH,STUN,ENEMY_EFFECTS,CHAINSPELL.MANAFONT,,,,,A,air.cleave-burn',
      'the 28 fields - ' .. tostring(wire))
local unwired, whyNot = G.decodeRule(wire or '', 1)
check(unwired ~= nil, 'and read back - ' .. tostring(whyNot))
if unwired then
    check(St.valueText(unwired) == St.valueText(wide), 'the same rule - ' .. St.valueText(unwired))
end

for rule, text in pairs({
    [cure({ id = 'r1', scope = 'PARTY3' })] = '1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,,,,,,,,,,,3,',
    [cure({ id = 'r1', notTactics = { 'cleave', 'burn' } })] = '1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,,,,,,,,,,,,-cleave-burn',
    [cure({ id = 'r1', turn = true })] = '1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,t,,,,,,,,,,,,',
}) do
    rule.on = true -- (a line always says on or off)
    check(G.encodeRule(rule, 1) == text, 'one new field: ' .. tostring(G.encodeRule(rule, 1)))
    local again = G.decodeRule(text, 1)
    check(again ~= nil and St.valueText(again) == St.valueText(rule), 'and back: ' .. text)
end

local fiveToEight = { id = 'r1', on = true, target = 'PARTY', conds = eight, action = { 'family', 'CURE' } }
local eightWire = G.encodeRule(fiveToEight, 1)
check(eightWire ~= nil and select(2, eightWire:gsub(',', ',')) == 27, 'eight conditions travel in 28 fields')
check(eightWire ~= nil and St.valueText(G.decodeRule(eightWire, 1)) == St.valueText(fiveToEight), 'and come back the same')

check(G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,t', 1) == nil, 'the new flags only with the 28 fields (an older form refuses them)')
check(G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,,,,,,,,,,9,', 1) == nil, 'an unknown scope is refused')
check(G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,,,,,,,,,,,Air', 1) == nil, 'a tactic that is not a lower-case word is refused')
check(G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,,,,,,,,', 1) == nil, 'a field count this server does not know is refused')
check(G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,,,,,,,,,3,', 1) == nil, 'the 26-field form of v0.4.26 is refused (field 17 is the gear set now)')
-- (v0.4.29) field 18 is upstream's start set; the 27 fields of before it are still read, with no start set
local old27 = '1,TANK,HPP_LT,60,MPP_GTE.S,20,f,CURE,,,,NOT_STATUS,SLEEP_I,HPP_GTE,5,wtx,,ENEMY_WATCH,STUN,ENEMY_EFFECTS,CHAINSPELL.MANAFONT,,,,,A,air.cleave-burn'
check(unwired ~= nil and St.valueText(G.decodeRule(old27, 1) or {}) == St.valueText(unwired), 'the 27-field form of before v0.4.29 is read the same')
local started = { id = 'r1', on = true, target = 'PARTY', scope = 'ALLIANCE', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, gss = 'Fast cast' }
local startWire = G.encodeRule(started, 1)
check(startWire == '1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,,Fast_cast,,,,,,,,,A,', 'the start set in field 18 of the 28 - ' .. tostring(startWire))
check(startWire ~= nil and St.valueText(G.decodeRule(startWire, 1) or {}) == St.valueText(started), 'and back the same')
check(G.encodeRule(cure({ scope = 'EVERYONE' }), 1) == nil and G.encodeRule(cure({ tactics = { 'Air' } }), 1) == nil, 'a rule the line cannot carry exactly is not sent')

-- a saved set comes through a save as it was: the header and two rules, one old and one with the new fields
local edit = G.assemble({ '0,-,WHM,2,Raid_healer;1,PARTY,HPP_LT,50,,,f,CURE,;' .. wire }, 1, false)
check(edit ~= nil and #edit.rules == 2 and edit.rules[2].scope == 'ALLIANCE' and edit.rules[1].scope == nil, 'a save with both kinds of rule')
check(edit ~= nil and #R.setProblems(setOf(edit.rules)) == 0, 'and the set passes - ' .. table.concat(edit and R.setProblems(setOf(edit.rules)) or {}, ' / '))

-- ---------------------------------------------------------------- 10. (2026-12-17) a sleep that did not hold
do
    xi.magic = xi.magic or {}
    xi.magic.spell = xi.magic.spell or { SLEEP = 253, SLEEP_II = 259, SLEEPGA = 273, SLEEPGA_II = 274, REPOSE = 98, FOE_LULLABY = 463,
                                         FOE_LULLABY_II = 471, HORDE_LULLABY = 376, HORDE_LULLABY_II = 377 }
    xi.effect = xi.effect or {}
    xi.effect.SLEEP_I, xi.effect.SLEEP_II, xi.effect.LULLABY = xi.effect.SLEEP_I or 2, xi.effect.SLEEP_II or 19, xi.effect.LULLABY or 193
    GM.SLEEP_KINDS = nil
    local said = {}
    xi.alliance = { say = function(m, line) said[#said + 1] = line end }
    local function ent(isMob, vars)
        local e = { vars = vars or {}, fx = {}, alive = true }
        function e:getLocalVar(k) return self.vars[k] or 0 end
        function e:setLocalVar(k, v) self.vars[k] = v end
        function e:isMob() return isMob end
        function e:isAlive() return self.alive end
        function e:hasStatusEffect(id) return self.fx[id] == true end
        e.mods = {}
        function e:getMod(id) return self.mods[id] or 0 end
        function e:getZoneID() return 1 end
        function e:getPacketName() return self.name or 'Skeleton_Sorcerer' end
        return e
    end
    local function spell(id) return { getID = function() return id end } end
    xi.immunity = { LIGHT_SLEEP = 0x800, DARK_SLEEP = 0x1000 }
    local s = xi.magic.spell
    local mob = ent(true)
    local immune = {}
    function mob:hasImmunity(id) return immune[id] == true end
    local plain, ally, duty = ent(false), ent(false, { ALLY_PARTY = 2 }), ent(false, { ALLY_SLEEP = 1 })
    check(GM.sleepResult(plain, mob, spell(s.SLEEP_II)) == nil, 'a plain party (no ALLY_PARTY, no sleep safety): nothing')
    check(GM.sleepResult(ally, mob, spell(s.CURE or 1)) == nil, 'a spell that is no sleep: nothing')
    for _ = 1, 10 do
        check(GM.sleepResult(ally, mob, spell(s.SLEEP_II)) == 'failed' and GM.sleepResult(duty, mob, spell(s.SLEEPGA)) == 'failed', 'a resist is a resist: they try again')
    end

    check(#said == 0, 'and nothing is said')
    immune[xi.immunity.DARK_SLEEP] = true
    check(GM.sleepResult(ally, mob, spell(s.SLEEP)) == 'immune' and GM.sleepResult(ally, mob, spell(s.SLEEP)) == 'immune' and #said == 1 and
          said[1] == 'The Skeleton Sorcerer is immune to Sleep', 'immune: said once: ' .. tostring(said[1]))
    check(GM.sleepResult(ally, mob, spell(s.REPOSE)) == 'failed', 'light sleeps still try (an undead add takes Repose and Lullaby)')
    immune[xi.immunity.LIGHT_SLEEP] = true
    check(GM.sleepResult(ally, mob, spell(s.FOE_LULLABY)) == 'immune' and said[2] == 'The Skeleton Sorcerer is immune to Repose and Lullaby', 'immune to both: said once for light')
    -- (2026-12-17, review) no flag, but a resistance rank at which it never lands: skeletons and dark sleep
    xi.mod = xi.mod or {}
    xi.mod.DARK_SLEEP_RES_RANK, xi.mod.LIGHT_SLEEP_RES_RANK, xi.mod.SLEEP_IMMUNOBREAK = 1166, 1165, 261
    local bones = ent(true)
    bones.name = 'Fallen_Major'
    function bones:hasImmunity() return false end
    bones.mods[1166] = 10
    check(GM.sleepResult(ally, bones, spell(s.SLEEP)) == 'failed', 'rank 10: it may land, try again')
    bones.mods[1166] = 11
    check(GM.sleepResult(ally, bones, spell(s.SLEEP)) == 'immune' and said[3] == 'The Fallen Major is immune to Sleep', 'rank 11: never, said once')
    check(GM.sleepResult(ally, bones, spell(s.REPOSE)) == 'failed', 'its rank for light sleep is its own')
    bones.mods[261] = 1
    check(GM.sleepResult(ally, bones, spell(s.SLEEP)) == 'failed', 'an immunobreak took one off: it may land')
    bones.mods[261] = 0
    -- the sleep rule left it alone: the engine notes it, the player is told once for this kind of monster
    local other = ent(true)
    other.name, other.mods[1165], other.hasImmunity = 'Fallen_Major', 11, bones.hasImmunity
    GetMobByID = function(id) return id == 0x1000000 + 4096 + 7 and other or nil end
    xi.bots = type(xi.bots) == 'table' and xi.bots or {}
    xi.bots.mobByTargid = function(who, targid) return GetMobByID(0x1000000 + who:getZoneID() * 4096 + targid) end -- (bots.lua)
    ally.vars.GAMBIT_NOSLEEP = 7 * 2
    GM.tellNoSleep(ally)
    check(#said == 3 and ally.vars.GAMBIT_NOSLEEP == 0, 'a second one of the same name: not said again')
    ally.vars.GAMBIT_NOSLEEP = 7 * 2 + 1
    GM.tellNoSleep(ally)
    GM.tellNoSleep(ally)
    check(#said == 4 and said[4] == 'The Fallen Major is immune to Repose and Lullaby', 'light sleep: said once')
    mob.fx[xi.effect.LULLABY] = true
    check(GM.sleepResult(ally, mob, spell(s.HORDE_LULLABY)) == 'landed', 'one that lands')
    -- (2026-12-17, the owner) Attack: by job, Melee, Ranged, Off
    local function mode(value, job, shoots)
        local a = GM.attackMode(value, job, shoots)
        return string.format('%s%s%s', a.mode, a.chosen and ' chosen' or '', a.rules and ' rules' or '')
    end

    check(mode(0, 11) == 'ranged rules' and mode(0, 17) == 'ranged rules', 'by job: a Ranger and a Corsair shoot')
    check(mode(0, 3) == 'off rules' and mode(0, 4) == 'off rules' and mode(0, 10) == 'off rules' and mode(0, 15) == 'off rules', 'by job: WHM, BLM, BRD, SMN neither')
    check(mode(0, 5) == 'melee rules' and mode(0, 6, true) == 'melee rules', 'by job: a Red Mage and a Thief hit, and the Thief\'s own Ranged attack rule shoots')
    check(mode(3, 6, true) == 'melee chosen' and mode(5, 6, true) == 'off chosen' and mode(4, 1) == 'ranged chosen rules', 'chosen: Melee and Off win over such a rule, Ranged shoots')
    check(mode(1, 1) == 'melee chosen' and mode(1, 11) == 'ranged chosen rules' and mode(2, 1, false) == 'off chosen' and mode(2, 1, true) == 'ranged chosen rules',
        'on and off of before: Melee (a Ranger: Ranged), Off (one that shot by a rule: Ranged)')
    -- (review) can it shoot: what the engine asks (range_state.cpp): an instrument in the ranged slot shoots nothing, also with something
    -- to throw in the other; a throwing weapon needs no ammunition
    local function shot(ranged, skillOf, ammo, ammoSkill)
        local e = { getEquipID = function(_, slot) return slot == xi.slot.RANGED and ranged or ammo end,
            getWeaponSkillType = function(_, slot) return slot == xi.slot.RANGED and skillOf or ammoSkill end }
        return GM.shotProblem(e)
    end

    local slotBefore, skillBefore = xi.slot, xi.skill
    xi.slot, xi.skill = { RANGED = 2, AMMO = 3 }, { WIND_INSTRUMENT = 42, ARCHERY = 25, MARKSMANSHIP = 26, THROWING = 27 }
    local sk = xi.skill
    check(shot(1, sk.THROWING, 0, 0) == nil and shot(0, 0, 2, sk.THROWING) == nil, 'a boomerang alone, a shuriken alone: it can throw')
    check(shot(1, sk.ARCHERY, 2, sk.ARCHERY) == nil and shot(1, sk.ARCHERY, 0, 0) == 'no ammunition', 'a bow: with arrows only')
    check(shot(1, sk.WIND_INSTRUMENT, 2, sk.THROWING) == 'no ranged weapon' and shot(0, 0, 2, sk.ARCHERY) == 'no ranged weapon' and
        shot(0, 0, 0, 0) == 'no ranged weapon', 'a flute, arrows alone, nothing: no ranged weapon')
    xi.slot, xi.skill = slotBefore, skillBefore
    -- in the rules put into its engine
    local put, hits, value, withRule = nil, nil, 0, false
    local quiet = setmetatable({}, { __index = function() return function() return 0 end end })
    local bot = setmetatable({ getID = function() return 21000009 end, getMainJob = function() return 1 end, getName = function() return 'Sten' end,
        addGambit = function(_, _, _, action) put[#put + 1] = action end }, { __index = quiet })
    local squadBefore, isBot = xi.squad, BotIsBot
    BotIsBot = function() return true end
    BotAutoAttack = function(_, on) hits = on end
    xi.squad = { plansOn = function() return true end, spawnRules = function(proxy)
        proxy:addGambit(0, {}, { 2, 0, 5 })
        if withRule then
            proxy:addGambit(0, {}, { 1, 0, 0 })
        end
    end }
    local leader = { getCharVar = function() return value end, getID = function() return 4 end }
    local function shots(v, rule)
        value, withRule, put, hits = v, rule, {}, nil
        pcall(GM.install, bot, leader)
        local n = 0
        for _, action in ipairs(put) do n = n + (action[1] == 1 and 1 or 0) end
        return n, hits, put[#put] ~= nil and put[#put][1] == 1
    end

    local n, hit, last = shots(4, false)
    check(n == 1 and hit == false and last, 'Ranged without such a rule: one shot rule, after all others; no hits')
    n, hit = shots(4, true)
    check(n == 1 and hit == false, 'Ranged with a rule that shoots: that rule alone, nothing doubles')
    n, hit = shots(3, true)
    check(n == 0 and hit == true, 'Melee: its Ranged attack rule is not put in, it hits')
    n, hit = shots(5, true)
    check(n == 0 and hit == false and #put == 1, 'Off: neither; its other rules stay')
    n, hit = shots(0, true)
    check(n == 1 and hit == true, 'by job, a Warrior with such a rule: hits and shoots')
    xi.squad, BotIsBot = squadBefore, isBot
    local dead = ent(true)
    dead.alive = false
    check(GM.sleepResult(ally, dead, spell(s.SLEEP), 1) == nil and GM.sleepResult(ally, ent(false), spell(s.SLEEP), 1) == nil, 'a dead monster or a player: nothing')
    -- (2026-12-14) the careful setting is gone: no damage samples, no careful var, no engine piece of it left
    check(GM.keepSample == nil, 'no damage samples are kept')
    local ahs0 = readAll(SERVER .. '/src/map/ai/helpers/squad_alliance.h')
    local gmSrc = readAll(SERVER .. '/modules/custom/lua/gambits_member.lua')
    check(not has(ahs0, 'ALLY_DMG') and not has(ahs0, 'ALLY_CAREFUL') and not has(ahs0, 'Careful') and not has(gc, 'Careful') and
          not has(gh, 'Careful') and not has(gmSrc, 'ALLY_DMG') and not has(gmSrc, 'WEAPONSKILL_USE'), 'careful: nothing of it in the engine or the listeners')
    check(not has(readAll(SERVER .. '/src/map/ai/helpers/gambits_rule_note.h'), '= 17,'), 'the rule state 17 (careful) is gone')
    local ahs = readAll(SERVER .. '/src/map/ai/helpers/squad_alliance.h')
    check(not has(ahs, 'ALLY_NOSLEEP'), 'squad_alliance.h: no mark, no 180 s')
    check(has(readAll(SERVER .. '/modules/custom/lua/gambits_member.lua'), "member:addListener('MAGIC_USE', 'ALLY_MAGIC_USE'"), 'every bot member judges its finished sleep casts')
end

realPrint(string.format('%d checks passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]
local chunk = assert((loadstring or load)(base:sub(1, cut) .. '\n' .. body, '@test_alliance_gambits.lua'))
chunk(...)
