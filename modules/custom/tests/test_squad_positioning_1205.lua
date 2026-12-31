-- Squad positioning (2026-12-05, Discord Art-Machine "SQUADDIES: Stricter position behavior"; report
-- C:\xifo-dev\reports\squad-positioning-investigation-2026-12-05.md). Owner decisions D1-D3, D5-D7 (D4 dropped):
--   D1 a squad mate's spells reach max(range, 20) + 6 (Blue magic's short spells keep theirs)
--   D2 its self-centred area spells cover 20 yalms, buff songs and rolls 26
--   D3 no walking up to the player for an area spell in a fight
--   D5 on its way to its spot only the support rules act; back out to its distance after 1 s when the monster came to it
--   D6 "Melee off" stands at 15 yalms (was MID_RANGE = 6)
--   D7 a squad Geomancer's party Indi aura reaches 20 yalms
-- Most of it is C++: checked here in the sources (the reach formulas also in src/test/tests/gambits_reach_tests.cpp).
--   luajit test_squad_positioning_1205.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_positioning_1205.lua <server folder>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r\n', '\n')) end
local function has(text, needle) return text:find(needle, 1, true) ~= nil end

local reachH  = readAll(SERVER .. '/src/map/ai/helpers/gambits_reach.h')
local magicSt = readAll(SERVER .. '/src/map/ai/states/magic_state.cpp')
local battle  = readAll(SERVER .. '/src/map/entities/battle_entity.cpp')
local trustC  = readAll(SERVER .. '/src/map/ai/controllers/trust_controller.cpp')
local trustH  = readAll(SERVER .. '/src/map/ai/controllers/trust_controller.h')
local gambC   = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
local gambH   = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.h')
local auraC   = readAll(SERVER .. '/src/map/status_effect_container.cpp')
local squad   = readAll(SERVER .. '/modules/custom/lua/squad.lua')
local space   = readAll(SERVER .. '/modules/custom/lua/squad_space.lua')
local magAoe  = readAll(SERVER .. '/scripts/combat/basic/magic_aoe.lua')
local abiAoe  = readAll(SERVER .. '/scripts/combat/basic/ability_aoe.lua')

-- D1 ------------------------------------------------------------------------------------------------------------------
check(has(reachH, 'constexpr float SquadLongRangeFrom = 15.0f;') and has(reachH, 'constexpr float SquadCastFloor     = 20.0f;') and
    has(reachH, 'constexpr float SquadExtraReach    = 6.0f;'), 'D1: the squad range constants')
check(has(reachH, 'return range >= SquadLongRangeFrom ? std::max(range, SquadCastFloor) + SquadExtraReach : range;'), 'D1: SquadSpellRange')
-- the same formula in Lua, on the ranges the spell list has (repository sql/spell_list.sql)
local function squadRange(r) return r >= 15 and math.max(r, 20) + 6 or r end
check(squadRange(20) == 26, 'D1: normal magic 20 -> 26')
check(squadRange(16) == 26, 'D1: Foe Requiem, Horde Lullaby, ninjutsu 16 -> 26')
check(squadRange(12) == 12 and squadRange(5) == 5 and squadRange(3) == 3, 'D1: Blue magic keeps 3-12')
check(has(magicSt, 'gambits::reach::SquadSpellRange(m_PSpell->getRange())') and has(magicSt, 'battleutils::PlaysBySquadRules(m_PEntity)'),
    'D1: the cast check uses the squad range for a squad mate only')
check(has(reachH, 'const float castable = SquadSpellRange(spell->range)'), 'D1: the rules count members out to the same range')
check(has(trustC, 'ca::Reach(gambits::reach::SquadSpellRange(PSpell->getRange())'), 'D1: a chat request walks no further than the squad range')

-- D2 ------------------------------------------------------------------------------------------------------------------
check(has(reachH, 'constexpr float SquadAreaRadius    = 20.0f;') and has(reachH, 'constexpr float SquadSongReach     = 26.0f;'), 'D2: 20 and 26')
check(has(reachH, '(validTargets & TargetSelf) != 0 && (validTargets & TargetEnemy) == 0'), 'D2: only spells around oneself, never on an enemy')
check(has(battle, 'aoeType == xi::SpellAoe::Radial && PActionTarget == this && battleutils::PlaysBySquadRules(this)'),
    'D2: the cast covers the widened area, around the squad caster only')
check(has(gambC, 'constexpr float kSquadSongReach = gambits::reach::SquadSongReach;') and has(gambC, 'gambits::reach::SquadAreaSpellRadius(squadMate'),
    'D2: the rules use the same radius')
check(has(magAoe, 'songRadius = math.max(songRadius, 26)'), 'D2: buff songs 26 (magic_aoe.lua)')
check(has(abiAoe, 'rollRadius = math.max(rollRadius, 26)'), 'D2: rolls 26 (ability_aoe.lua)')

-- D3 ------------------------------------------------------------------------------------------------------------------
check(has(trustC, 'if (PMaster->PAI->IsEngaged() || POwner->PAI->IsEngaged())\n    {\n        return 0.0f;\n    }'), 'D3: no step-in in a fight')
check(has(trustC, 'const bool fightBegan = radius <= 0.0f'), 'D3: a step-in under way when the fight begins casts at once')
check(has(trustC, 'return gambits::reach::SquadAreaSpellRadius(true, true, false, false'), 'D3: out of a fight, the gather uses the 20-yalm area')

-- D5 ------------------------------------------------------------------------------------------------------------------
check(has(gambH, 'bool OutOfPlace = false;'), 'D5: the gate flag')
check(has(gambC, 'if (OutOfPlace && squadMate && !supportOnly && !wakeOnly && !IsSupportGambit(gambit, hpRules))'), 'D5: only support rules while out of place')
check(has(trustC, 'm_GambitsContainer->OutOfPlace = false;') and has(trustC, 'm_GambitsContainer->OutOfPlace = PTrust->GetLocalVar("SQUAD_ID") != 0 && !flanking'),
    'D5: set each combat tick, reset first')
check(has(trustC, 'trustDistance != TRUST_MOVEMENT_TYPE::MELEE') and has(trustH, 'OutOfPlaceYalms = { 3.0f }'), 'D5: melee mates are never held; 3-yalm threshold')
local gateAt, declumpAt = trustC:find('m_GambitsContainer->OutOfPlace = PTrust', 1, true), trustC:find('Declump(PMaster, PTarget);', 1, true)
check(gateAt ~= nil and declumpAt ~= nil and gateAt < declumpAt, 'D5: taken before the declump (its sidesteps never count)')
check(has(trustC, '(squadMate && tooClose) ? std::chrono::milliseconds(1000) : std::chrono::milliseconds(3000)'), 'D5: back out after 1 s, drifting out keeps 3 s')
check(has(trustC, 'if (AttackedByAnyFoe(POwner, PTarget))'), 'D4 dropped: a mate with a monster on it still stands still')

-- D6 ------------------------------------------------------------------------------------------------------------------
check(has(squad, 'SQUAD_MELEE_OFF_YALMS = 15'), 'D6: 15 yalms')
local _, offUses = squad:gsub('setMobMod%(xi%.mobMod%.TRUST_DISTANCE, SQUAD_MELEE_OFF_YALMS%)', '')
-- (owner, 2026-12-07) the call no longer moves a mate with attacks off (Range alone decides); the other place is the dead !squad sw branch
check(offUses == 0, 'D6: nothing moves a mate for attacks off any more (the old !squad sw body is gone too), got ' .. offUses)
check(not squad:find('== 0 then\n%s*[%w:]+setMobMod%(xi%.mobMod%.TRUST_DISTANCE, xi%.trust%.movementType%.MID_RANGE%)'),
    'D6: no melee-off MID_RANGE (6 yalms) left (the Bard\'s own job default stays)')
check(has(space, 'S.cure   = 23'), 'healer cure-reach step-in follows the new reach (23)')

-- D7 ------------------------------------------------------------------------------------------------------------------
check(has(auraC, 'const float allyRange  = squadIndi ? std::max(aura_range, gambits::reach::SquadAreaRadius) : aura_range;'), 'D7: 20-yalm party aura')
check(has(auraC, 'distance(m_POwner->loc.p, PMember->loc.p) <= allyRange + PMember->modelHitboxSize'), 'D7: used for the party')
check(has(auraC, 'distance(m_POwner->loc.p, PTarget->loc.p) <= aura_range + PTarget->modelHitboxSize'), 'D7: the enemy aura keeps 6')

-- magic_aoe.lua run on stand-ins: the widened song, other casters unchanged -------------------------------------------
do
    xi = { combat = {}, magic = { aoe = { NONE = 0, RADIAL = 1, PIANISSIMO = 5 }, spellGroup = { SONG = 5, BLUE = 3 }, spellFamily = {} },
           effect = {}, trait = {}, mod = {}, element = { NONE = 0 }, aoeType = {} }
    xi.combat.magicAoE = {}
    local ok = pcall(dofile, SERVER .. '/scripts/combat/basic/magic_aoe.lua')
    check(ok and type(xi.combat.magicAoE.calculateTypeAndRadius) == 'function', 'magic_aoe.lua loads on stand-ins')
    if ok then
        xi.combat.magicAoE.calculateSongRadius = function() return 10 end
        local function caster(trust, squadMate)
            return { isPC = function() return not trust end, isTrust = function() return trust end, hasStatusEffect = function() return false end,
                     getLocalVar = function() return squadMate and 1 or 0 end, getMod = function() return 0 end, hasTrait = function() return false end,
                     delStatusEffect = function() end, playsBySquadRules = function() return trust and squadMate end }
        end
        local song = { getAoE = function() return 5 end, getRadius = function() return 10 end, getSpellFamily = function() return 0 end,
                       getSpellGroup = function() return 5 end, getID = function() return 394 end }
        local r = xi.combat.magicAoE.calculateTypeAndRadius(caster(true, true), song)
        check(r[2] == 26, 'a squad Bard\'s song: 26, got ' .. tostring(r[2]))
        r = xi.combat.magicAoE.calculateTypeAndRadius(caster(false, false), song)
        check(r[2] == 10, 'a player Bard: 10')
    end
end

print(string.format('test_squad_positioning_1205: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
