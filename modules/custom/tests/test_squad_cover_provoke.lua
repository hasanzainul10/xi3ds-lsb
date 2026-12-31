-- squad.lua (2026-12-02 Discord reports): a covering piece and the slot it covers are never worn together (Tetsu: a mate
-- wore a cloak and a hat at once), and the default Warrior Provoke only fires for a mate that should hold hate
-- (tealeah / Sinjuro: a THF/WAR provoked whenever the PLD held hate). squadOutfitFix and squadCoverOff are cut out of
-- squad.lua and run on stand-ins; the Provoke rules and the equip command are read from the source.
--   luajit test_squad_cover_provoke.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_cover_provoke.lua <server folder>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local f = assert(io.open(SERVER .. '/modules/custom/lua/squad.lua', 'rb')); local source = f:read('*a'):gsub('\r\n', '\n'); f:close()
local function cut(from, to)
    local a = assert(source:find(from, 1, true), from)
    local b = assert(source:find(to, a + 1, true), to)
    assert(loadstring(source:sub(a, b - 1), from))()
end

ITEMS = {}
function hasBit(mask, n) return math.floor((mask or 0) / (2 ^ n)) % 2 == 1 end
function GetSquadItemInfo(id) return ITEMS[id] or { valid = false } end
function squadGearIsRare() return false end
function squadSubConflict() return nil end
cut('function squadOutfitFix(', '-- (2026-11-22, the user: with the launcher')

local HEAD, BODY, HANDS, FEET = 4, 5, 6, 8
local HAT, CLOAK, VEST, ROBE, GLOVES, BOOTS = 101, 102, 103, 104, 105, 106
ITEMS = {
    [HAT]    = { valid = true, name = 'hat', slot = 2 ^ HEAD, rslot = 0 },
    [CLOAK]  = { valid = true, name = 'vermillion_cloak', slot = 2 ^ BODY, rslot = 2 ^ HEAD },
    [VEST]   = { valid = true, name = 'leather_vest', slot = 2 ^ BODY, rslot = 0 },
    [ROBE]   = { valid = true, name = 'suit', slot = 2 ^ BODY, rslot = 2 ^ HANDS + 2 ^ FEET },
    [GLOVES] = { valid = true, name = 'gloves', slot = 2 ^ HANDS, rslot = 0 },
    [BOOTS]  = { valid = true, name = 'boots', slot = 2 ^ FEET, rslot = 0 },
}

-- T1: !squad equip
local off = squadCoverOff({ [HEAD] = HAT, [BODY] = VEST }, BODY, ITEMS[CLOAK])
check(#off == 1 and off[1].slot == HEAD and off[1].covers == true, 'a cloak put on takes off the hat (it covers the head)')
off = squadCoverOff({ [BODY] = CLOAK }, HEAD, ITEMS[HAT])
check(#off == 1 and off[1].slot == BODY and off[1].covers == false, 'a hat put on takes off the cloak (the cloak covers the head)')
off = squadCoverOff({ [HEAD] = HAT, [BODY] = VEST }, BODY, ITEMS[VEST])
check(#off == 0, 'an ordinary body piece takes nothing off')
off = squadCoverOff({ [HANDS] = GLOVES, [FEET] = BOOTS, [HEAD] = HAT }, BODY, ITEMS[ROBE])
check(#off == 2 and off[1].slot == HANDS and off[2].slot == FEET, 'a suit takes off hands and feet, not the head')
off = squadCoverOff({ [BODY] = CLOAK }, BODY, ITEMS[VEST])
check(#off == 0, 'replacing the cloak itself takes nothing else off')
off = squadCoverOff({}, HEAD, ITEMS[HAT])
check(#off == 0 and squadCoverOff(nil, HEAD, ITEMS[HAT])[1] == nil, 'nothing worn: nothing to take off')
check(source:find('local okCv, covers = pcall(squadCoverOff, wornNow, slotIndex, info)', 1, true) ~= nil
    and source:find('SetSquadEquip(mate.id, mate.mjob, c.slot, 0)', 1, true) ~= nil, '!squad equip (and the Gear view) takes them off and says so')

-- T2: a call leaves out a covered piece of a saved outfit
local outfit, fixed = squadOutfitFix({ [HEAD] = HAT, [BODY] = CLOAK }, false)
check(fixed and outfit[HEAD] == nil and outfit[BODY] == CLOAK, 'saved cloak + hat: the hat is left off, the cloak stays')
outfit, fixed = squadOutfitFix({ [HEAD] = HAT, [BODY] = VEST }, false)
check(not fixed and outfit[HEAD] == HAT and outfit[BODY] == VEST, 'hat + vest: as before')
outfit, fixed = squadOutfitFix({ [BODY] = ROBE, [HANDS] = GLOVES, [FEET] = BOOTS, [HEAD] = HAT }, false)
check(fixed and outfit[HANDS] == nil and outfit[FEET] == nil and outfit[HEAD] == HAT, 'a suit: hands and feet left off, the hat stays')
check(source:find('or a piece another piece covers, like a hat under a cloak', 1, true) ~= nil, 'the call\'s note names it')

-- P1: the default Warrior Provoke
-- (owner, 2026-12-07, the sweep) the built-in job lists are gone from squad.lua: the rule is a row of the Stock Warrior
local defaultsFile = assert(io.open(SERVER .. '/modules/custom/lua/squad_default_sets.lua', 'rb'))
local defaults = defaultsFile:read('*a'):gsub('\r\n', '\n')
defaultsFile:close()
local a = assert(defaults:find('WAR = {', 1, true))
local war = defaults:sub(a, defaults:find('MNK = {', a, true))
check(not source:find("addJA(mob, 5, 'PROVOKE'", 1, true), 'squad.lua has no built-in Provoke rule any more')
check(war:find("cond = { 'NOT_HAS_TOP_ENMITY' }, cond2 = { 'NOT_PT_HAS_TANK' }, action = { 'ja', 'PROVOKE' }", 1, true) ~= nil, 'Provoke when there is no tank in the party')
check(war:find("conds = { { 'NOT_HAS_TOP_ENMITY' }, { 'IN_ROLE_TANK', of = 'SELF' } }, action = { 'ja', 'PROVOKE' }", 1, true) ~= nil, 'or when the mate is the tank itself')

-- S: a Summoner no longer uses Astral Flow by itself (Discord Seinto: on Promyvion's Memory Receptacles, flagged notorious)
local sf = assert(io.open(SERVER .. '/modules/custom/lua/squad_summoner.lua', 'rb')); local smn = sf:read('*a'):gsub('\r\n', '\n'); sf:close()
check(not smn:find('target:isNM() and target:getHPP() <= 70', 1, true) and not smn:find('SQUAD_AF_', 1, true), 'no automatic Astral Flow on a notorious monster')
check(not smn:find('mob:addStatusEffect(afId', 1, true), 'the Summoner code never puts Astral Flow on by itself')
check(smn:find("elseif fighting and mob:getLocalVar('SMN_AF_USED') == 0 and st.sent == nil and", 1, true) ~= nil,
    'once Astral Flow is on ("2hr" in party chat, a Gambits rule), the avatar\'s Astral pact still follows')

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
