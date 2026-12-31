-- (2026-11-30, Cove) !squad spells locked: the real squad_spells_locked.lua with stand-ins for the engine.
--   luajit test_squad_spells_locked.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_spells_locked.lua <server root>')
package.path = SERVER .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

-- a tiny spell list: Cure II (WHM 11: automatic), Raise (WHM 25), Holy (WHM 50: later), Fire (BLM 13, RDM 19),
-- Head Butt (BLU 12/... ignored), Teleport-Holla (WHM 36, no scroll)
package.loaded['modules/custom/lua/core_spell_data'] = { SPELL = {
    CURE_II        = { id = 2,   lv = { [3] = 11 } },
    RAISE          = { id = 12,  lv = { [3] = 25, [5] = 38 } },
    HOLY           = { id = 21,  lv = { [3] = 50 } },
    FIRE           = { id = 144, lv = { [4] = 13, [5] = 19 } },
    HEAD_BUTT      = { id = 623, lv = { [16] = 12 } },
    COCOON         = { id = 547, lv = { [16] = 8 } },
    METALLIC_BODY  = { id = 637, lv = { [16] = 18 } },
    TELEPORT_HOLLA = { id = 120, lv = { [3] = 36 } },
} }
SquadScrollSpell = function(itemId)
    local spell = itemId - 4608
    if spell == 120 or spell > 512 then return nil end -- no scroll for these
    return { spell = spell, name = 'x' }
end

local said = {}
local ctx = {
    say = function(_, text) said[#said + 1] = text end,
    pretty = function(n) return (n:gsub('_', ' '):gsub('(%a)(%w*)', function(a, b) return a:upper() .. b end)) end,
    jobNames = { [3] = 'WHM', [4] = 'BLM', [5] = 'RDM', [16] = 'BLU' },
    spellKey = 60000,
    levelsFor = function(mate) return mate.lvl, mate.sjob or 0, mate.slvl or 0 end,
}

local locked = dofile(SERVER .. '/modules/custom/lua/squad_spells_locked.lua')
local squad = {
    { mjob = 3, lvl = 40, sjob = 5, slvl = 20 },   -- WHM40/RDM20
    { mjob = 16, lvl = 40 },                        -- BLU (learns from monsters)
}

locked(nil, squad, {}, ctx)
local text = table.concat(said, '\n')
check(text:find('WHM %(lv 40%): Raise') ~= nil, 'Raise listed for WHM 40: ' .. text)
check(text:find('Teleport') == nil, 'no scroll, not listed')
check(text:find('Cure II') == nil, 'below 18 is automatic')
check(text:find('RDM %(lv 20%): Fire') ~= nil, 'Fire for the RDM support job (19)')
check(text:find('Metallic') == nil and text:find('Head Butt') == nil, 'blue magic left out')
check(text:find('1 more') ~= nil, 'Holy counted for later')

said = {}
locked(nil, squad, { [60012] = true, [60144] = true }, ctx)
text = table.concat(said, '\n')
check(text:find('Raise') == nil and text:find('Fire') == nil, 'learned spells are not listed')
check(text:find('Nothing is locked') ~= nil, 'says nothing is locked now')

said = {}
locked(nil, {}, {}, ctx)
check(said[1] == 'You have no squad mates yet.', 'empty squad')

-- (2026-12-01, Hasuko) the level-up line: a spell at 18+ only once its scroll was given (scrolls on)
local mod = dofile(SERVER .. '/modules/custom/lua/squad_spells_locked.lua')
local whm = { getMainJob = function() return 3 end }
local shown = mod.levelUpShown(whm, { 'cure_ii', 'raise', 'holy', 'not_a_spell' }, true, { [60021] = true }, 60000)
check(table.concat(shown, ',') == 'cure_ii,holy,not_a_spell', 'level-up line: ' .. table.concat(shown, ','))
check(#mod.levelUpShown(whm, { 'raise' }, false, {}, 60000) == 1, 'scrolls off: everything named')

-- (2026-12-02, Hasuko) out-of-era spells left out (sql/spell_list.sql content_tag), lines that fit the chat (no name cut
-- off), and nothing counted above the era's level cap. Run from the server root so the spell list is found.
package.loaded['modules/custom/lua/core_spell_data'] = nil
local many = { BOOST_STR = { id = 479, lv = { [3] = 30 } }, HOLY_II = { id = 22, lv = { [3] = 95 } } }
local names = { 'BATTLEFIELD_ELEGY', 'CARNAGE_ELEGY', 'VALOR_MINUET_III', 'VALOR_MINUET_IV', 'SWORD_MADRIGAL',
    'BLADE_MADRIGAL', 'ARMYS_PAEON_IV', 'ARMYS_PAEON_V', 'MAGES_BALLAD_II', 'ADVANCING_MARCH', 'VICTORY_MARCH',
    'SHEEPFOE_MAMBO', 'DRAGONFOE_MAMBO', 'HUNTERS_PRELUDE', 'ARCHERS_PRELUDE', 'QUICK_ETUDE', 'LEARNED_ETUDE' }
for i, n in ipairs(names) do many[n] = { id = 400 + i, lv = { [10] = 20 + i } } end
package.loaded['modules/custom/lua/core_spell_data'] = { SPELL = many }
squadContentOn = function(tag) return tag ~= 'abyssea' end
local fresh = dofile(SERVER .. '/modules/custom/lua/squad_spells_locked.lua')
said = {}
fresh(nil, { { mjob = 3, lvl = 75 }, { mjob = 10, lvl = 75 } }, {}, { say = ctx.say, pretty = ctx.pretty, spellKey = 60000,
    jobNames = { [3] = 'WHM', [10] = 'BRD' }, levelsFor = ctx.levelsFor })
text = table.concat(said, '\n')
check(text:find('Boost') == nil, 'Abyssea spell (Boost-STR) left out: ' .. text)
local longest = 0
for _, line in ipairs(said) do longest = math.max(longest, #line) end
check(longest <= 118, 'every line fits the chat (longest ' .. longest .. ')')
check(text:find('Battlefield Elegy,') ~= nil and text:find('Learned Etude') ~= nil, 'whole names, first and last')
check(text:find('more of their') == nil, 'Holy II (95) is above the cap: not counted')

-- (2026-12-02, Hasuko) the Squads menu's window: one mate's locked spells as sheet lines
said = {}
fresh.sheet(nil, { mjob = 3 }, 40, 10, 20, { [60021] = true }, { say = ctx.say, jobNames = { [3] = 'WHM', [10] = 'BRD' }, spellKey = 60000 })
text = table.concat(said, '\n')
check(text:find('squadsheet:lockedspell|battlefield_elegy', 1, true) == nil, 'support job BRD 20: an elegy at 21 is later, not now: ' .. text)
check(said[#said]:match('^squadsheet:lockedlater|%d+$') ~= nil, 'ends with the later count')
said = {}
fresh.sheet(nil, { mjob = 10 }, 30, 0, 0, {}, { say = ctx.say, jobNames = { [10] = 'BRD' }, spellKey = 60000 })
check(table.concat(said, '\n'):find('squadsheet:lockedspell|battlefield_elegy|21|BRD', 1, true) ~= nil, 'BRD 30: the elegy at 21 is listed')
check(table.concat(said, '\n'):find('boost', 1, true) == nil, 'no Abyssea spell in the sheet')

-- (2026-12-18, Discord Kupo Nut) a mate out as a New body: a spell the character knows (body:hasSpell) is learned, so it
-- is neither "missing" in the profile nor locked in the list; a Classic mate (no body) as before
package.loaded['modules/custom/lua/core_spell_data'] = { SPELL = {
    RAISE = { id = 12, lv = { [3] = 25 } },
    HOLY  = { id = 21, lv = { [3] = 30 } },
} }
squadContentOn = nil
local knows = { [12] = true }
local body = { getID = function() return 16000020 end, getObjType = function() return 1 end,
    hasSpell = function(_, id) return knows[id] == true end }
local owner = { getID = function() return 21 end, getParty = function(self) return { self, body } end }
xi = { objType = { TRUST = 4 }, squad = {}, v2 = { member = { cardOf = function(e)
    if e == body then return 7, 21 end
    return nil
end } } }
local withBody = dofile(SERVER .. '/modules/custom/lua/squad_spells_locked.lua')
said = {}
withBody.sheet(owner, { id = 7, mjob = 3 }, 40, 0, 0, {}, { say = ctx.say, jobNames = { [3] = 'WHM' }, spellKey = 60000 })
text = table.concat(said, '\n')
check(text:find('lockedspell|raise', 1, true) == nil and text:find('lockedspell|holy|30|WHM', 1, true) ~= nil,
    'sheet, a body: Raise it knows is not missing, Holy is: ' .. text)
said = {}
withBody.sheet(owner, { id = 8, mjob = 3 }, 40, 0, 0, {}, { say = ctx.say, jobNames = { [3] = 'WHM' }, spellKey = 60000 })
check(table.concat(said, '\n'):find('lockedspell|raise', 1, true) ~= nil, 'sheet, a Classic mate (no body): Raise as before')
said = {}
withBody(owner, { { id = 7, mjob = 3, lvl = 40 } }, {}, ctx)
text = table.concat(said, '\n')
check(text:find('Raise') == nil and text:find('Holy') ~= nil, 'locked, only the body on WHM: Raise left out: ' .. text)
said = {}
withBody(owner, { { id = 7, mjob = 3, lvl = 40 }, { id = 8, mjob = 3, lvl = 40 } }, {}, ctx)
check(table.concat(said, '\n'):find('Raise') ~= nil, 'locked, a Classic WHM too: Raise still locked for it')

-- One V2 character knows a spell without the squad having the corresponding scroll.
package.loaded['modules/custom/lua/core_spell_data'] = { SPELL = {
    DIA_II        = { id = 24, lv = { [3] = 36, [5] = 31 } },
    GRAVITY       = { id = 216, lv = { [5] = 21 } },
    FIRE          = { id = 144, lv = { [4] = 13, [5] = 19 } },
    KURAYAMI_ICHI = { id = 347, lv = { [13] = 19 } },
} }
knows = { [24] = true, [216] = true, [144] = true, [347] = true }
said = {}
withBody.sheet(owner, { id = 7, mjob = 5 }, 40, 4, 20, {}, ctx)
check(#said == 1 and said[1] == 'squadsheet:lockedlater|0|0|2|dia_ii,gravity',
    'personal RDM spells are distinct from the shared list, Fire is automatic on the support job')
said = {}
withBody.sheet(owner, { id = 7, mjob = 5 }, 75, 3, 37, { [60144] = true, [60216] = true }, ctx)
check(#said == 1 and said[1] == 'squadsheet:lockedlater|0|0|1|dia_ii',
    'a spell reached by both jobs counts once, shared scrolls never count')
said = {}
withBody.sheet(owner, { id = 7, mjob = 13 }, 25, 0, 0, {}, ctx)
check(#said == 1 and said[1] == 'squadsheet:lockedlater|0|0|1|kurayami_ichi', 'personal ninjutsu is reported')
knows[347] = nil
said = {}
withBody.sheet(owner, { id = 7, mjob = 13 }, 25, 0, 0, {}, ctx)
check(#said == 2 and said[1]:find('lockedspell|kurayami_ichi', 1, true) and said[2] == 'squadsheet:lockedlater|0|1|0|',
    'a genuinely missing spell appears as a locked row and the server reports the row count')
said = {}
withBody.sheet(owner, { id = 8, mjob = 13 }, 25, 0, 0, {}, ctx)
check(#said == 2 and said[2] == 'squadsheet:lockedlater|0', 'the Classic response is unchanged')
do
    -- New jobs wait for town on some worlds. An active body still plays its old jobs.
    package.loaded['modules/custom/lua/core_spell_data'].SPELL.ASPIR = { id = 247, lv = { [4] = 25 } }
    local card = { id = 7, mjob = 13, lvl = 25 }
    local job, level, sub, subLevel, zone = 5, 31, 4, 15, 100
    function owner:getZoneID()
        return 100
    end

    function body:getZoneID()
        return zone
    end

    function body:getMainJob()
        return job
    end

    function body:getMainLvl()
        return level
    end

    function body:getSubJob()
        return sub
    end

    function body:getSubLvl()
        return subLevel
    end

    local shared = { [60024] = true }
    said = {}
    withBody.sheet(owner, card, 25, 0, 0, shared, ctx)
    check(#said == 1 and said[1] == 'squadsheet:lockedlater|1|0|1|gravity',
        'RDM31/BLM15 has personal Gravity, automatic Fire, shared Dia II and future Aspir')
    said = {}
    withBody(owner, { card }, shared, ctx)
    check(said[1]:find('Nothing is locked', 1, true) and said[2] and said[2]:find('1 more', 1, true),
        'the locked command also follows the active jobs')
    said = {}
    withBody.sheet(owner, card, 25, 0, 0, { [60024] = true, [60216] = true }, ctx)
    check(#said == 1 and said[1] == 'squadsheet:lockedlater|1|0|0|', 'a newly shared spell leaves the personal count')
    job, level, sub, subLevel = 13, 18, 0, 0
    said = {}
    withBody.sheet(owner, card, 25, 0, 0, shared, ctx)
    check(#said == 1 and said[1] == 'squadsheet:lockedlater|1|0|0|', 'at synced NIN18 the scroll is for later')
    level = 19
    said = {}
    withBody.sheet(owner, card, 25, 0, 0, shared, ctx)
    check(#said == 2 and said[1]:find('lockedspell|kurayami_ichi|19|', 1, true), 'at NIN19 the scroll is missing')
    knows[347] = true
    said = {}
    withBody.sheet(owner, card, 25, 0, 0, shared, ctx)
    check(#said == 1 and said[1] == 'squadsheet:lockedlater|0|0|1|kurayami_ichi', 'a personally learned spell stays personal')
    zone = 101
    said = {}
    withBody.sheet(owner, card, 25, 0, 0, shared, ctx)
    check(#said == 2 and said[2] == 'squadsheet:lockedlater|0', 'a body in another zone uses the same fallback as an absent mate')
    check(card.mjob == 13 and card.lvl == 25 and shared[60216] == nil, 'no card or shared unlock is changed')
    owner.getZoneID, body.getZoneID, body.getMainJob = nil, nil, nil
end
local sample = {}
for i = 1, 4 do
    sample[string.format('SPELL_%d', i)] = { id = i, lv = { [5] = 20 } }
    knows[i] = true
end

package.loaded['modules/custom/lua/core_spell_data'] = { SPELL = sample }
said = {}
withBody.sheet(owner, { id = 7, mjob = 5 }, 31, 0, 0, {}, ctx)
check(#said == 1 and said[1] == 'squadsheet:lockedlater|0|0|4|spell_1,spell_2,spell_3',
    'at most three examples, all four spells counted, in stable order')
sample[string.rep('A', 120)] = { id = 5, lv = { [5] = 20 } }
knows[5] = true
said = {}
withBody.sheet(owner, { id = 7, mjob = 5 }, 31, 0, 0, {}, ctx)
check(#said == 1 and said[1] == 'squadsheet:lockedlater|0|0|5|', 'omit examples that would overflow the chat line')
xi = nil

io.write(('squad_spells_locked: %d passed, %d failed\n'):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
