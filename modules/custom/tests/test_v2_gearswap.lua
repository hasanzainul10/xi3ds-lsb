-----------------------------------
-- Stand-in tests for modules/custom/v2/gearswap.lua (gear swaps stage 3, 2026-12-14): the three layers on a squad
-- mate's body (its outfit, its mode's set, the running rule's set). No game needed.
--   luajit modules/custom/tests/test_v2_gearswap.lua   (from the server root)
-----------------------------------
local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print('FAIL  ' .. name .. (detail ~= nil and ('  -- ' .. tostring(detail)) or '')) end
end

local EQUIPPED, HEALING = 5, 33
xi = { itemState = { EQUIPPED = EQUIPPED }, msg = { channel = { SYSTEM_3 = 121 } }, effect = { HEALING = HEALING } }
local BOTS, PLAYERS, TOLD, CARD = {}, {}, {}, {}
function BotIsBot(id) return BOTS[id] == true end
function GetPlayerByID(id) return PLAYERS[id] end
function GetReadOnlyItem(id) return { getName = function() return 'item_' .. id end } end
package.loaded['modules/custom/v2/member'] = true
xi.v2 = { member = { cardOf = function(e) local c = CARD[type(e) == 'number' and e or e.id]; if c then return c[1], c[2] end return nil end } }

-- the player's sets, by name (squad_gearsets.lua G.find)
local SETS = {}
package.loaded['modules/custom/lua/squad_gearsets'] = {
    find = function(_, job, name) local s = SETS[job .. ':' .. string.lower(name)]; return s and { name = name, items = s } or nil end,
}
local S = dofile('modules/custom/v2/gearswap.lua')

local TWO_HANDED = { [17000] = true }
local clock = 1000
local realTime = os.time
os.time = function() return clock end

local function entity(id, isBot)
    local e = { id = id, worn = {}, bag = {}, vars = {}, cvars = {}, job = 3, cannot = {}, tp = 0, engaged = false, effects = {}, party = {} }
    if isBot then BOTS[id] = true else PLAYERS[id] = e end
    function e:getID() return self.id end
    function e:getName() return 'E' .. self.id end
    function e:getMainJob() return self.job end
    function e:getCharVar(k) return self.cvars[k] or 0 end
    function e:getEquipID(slot) return self.worn[slot] or 0 end
    function e:isEngaged() return self.engaged end
    function e:hasStatusEffect(x) return self.effects[x] == true end
    function e:getParty() return self.party end
    function e:getItemCount(item) local n = 0 for _, it in ipairs(self.bag) do if it.id == item then n = n + 1 end end return n end
    function e:findItems(item)
        local out = {}
        for _, it in ipairs(self.bag) do
            if it.id == item then out[#out + 1] = { getLocationID = function() return it.loc end, state = function() return it.worn and EQUIPPED or 0 end } end
        end
        return out
    end
    function e:canEquipItem(item) return not self.cannot[item] end
    function e:equipItem(item, loc, slot)
        for _, it in ipairs(self.bag) do
            if it.id == item and not it.worn and it.loc == loc then
                if self.worn[slot] then self:unequipItem(slot) end
                it.worn, self.worn[slot] = slot, item
                if slot <= 2 then self.tp = 0 end
                if slot == 0 and TWO_HANDED[item] and self.worn[1] then self:unequipItem(1) end
                -- Native EquipArmor removes a conflicting hat or cloak only on success.
                if slot == 5 and (item == 15100 or item == 15201) then
                    self:unequipItem(4)
                elseif slot == 4 and (self.worn[5] == 15100 or self.worn[5] == 15201) then
                    self:unequipItem(5)
                end
                return
            end
        end
    end
    function e:unequipItem(slot)
        for _, it in ipairs(self.bag) do if it.worn == slot then it.worn = nil end end
        if slot <= 2 and self.worn[slot] then self.tp = 0 end
        self.worn[slot] = nil
    end
    function e:add(item, loc) self.bag[#self.bag + 1] = { id = item, loc = loc or 0 } end
    function e:printToPlayer(text) TOLD[#TOLD + 1] = text end
    return e
end

local me = entity(5, false)
local bot = entity(16000500, true)
CARD[bot.id] = { 31, 5 }
bot.party = { me, bot }
local OUTFIT = { [0] = 16500, [1] = 12300, [4] = 12432, [13] = 13514 } -- sword, shield, cap, ring
local mate = { id = 31, mjob = 3 }
xi.recruits = { mateRow = function(ownerId, mateId) return (ownerId == 5 and mateId == 31) and mate or nil end,
    kit = { wearing = function() local o = {} for k, v in pairs(OUTFIT) do o[k] = v end return o end } }
for slot, id in pairs(OUTFIT) do bot:add(id); bot:equipItem(id, 0, slot) end
-- what it carries for its sets
for _, id in ipairs({ 17000, 12500, 12600, 15000, 13600 }) do bot:add(id) end
SETS['3:cure'] = { [0] = 17000, [4] = 12500, [15] = 15000 } -- staff, hat, a cape (the outfit has no cape)
SETS['3:tp'] = { [5] = 12600 }                              -- a body piece
SETS['3:rest'] = { [4] = 12500, [13] = 13600 }
SETS['3:savage'] = { [0] = 17000, [5] = 12600 }

local GEAR_SET = {} -- what the engine was told: [gambit id] = number
function SetGambitGearSet(e, id, n) GEAR_SET[id] = n; return e == bot end
local BUSY = false
function SquadActionBusy() return BUSY end
local function wears(t) for slot = 0, 15 do if (bot.worn[slot] or 0) ~= (t[slot] or 0) then return false, slot end end return true end

print('== nothing set up: nothing happens')
S.tick(bot)
check('a body without sets is left alone', wears(OUTFIT) and S.before(bot, 'ma', 3, 1) == false and S.after(bot) == false and not S.acting(bot))
check('someone else gets nothing', S.rule(me, '1_1_1', 'Cure') == false and S.apply(me) == nil)

print('== a rule\'s set')
S.rules(bot, nil)
check('the rule gets a number, and the engine is told', S.rule(bot, '3_1_1', 'Cure') == true and GEAR_SET['3_1_1'] == 1)
check('another rule with the same set shares the number; another set gets the next', S.rule(bot, '4_1_1', 'cure') and GEAR_SET['4_1_1'] == 1
    and S.rule(bot, '5_1_1', 'Savage') and GEAR_SET['5_1_1'] == 2)
check('no name, no rule id: nothing', S.rule(bot, '6_1_1', nil) == false and S.rule(bot, '', 'Cure') == false)
bot.tp = 1200
check('before a Cure: its set is on', S.before(bot, 'ma', 3, 1) == true and S.acting(bot))
check('staff, hat and cape on; the two-handed staff took the shield off; the ring stays',
    wears({ [0] = 17000, [4] = 12500, [15] = 15000, [13] = 13514 }))
check('a weapon change empties the TP', bot.tp == 0)
BUSY = true
clock = clock + 5
S.tick(bot)
check('while it casts the set stays on', S.acting(bot) and bot.worn[0] == 17000)
BUSY = false
S.tick(bot)
check('the cast is over (the map server says so): the outfit is back, the cape is off again', not S.acting(bot) and wears(OUTFIT))
S.before(bot, 'ma', 3, 1)
S.tick(bot)
check('just asked for and not started yet: the set stays for a moment', S.acting(bot))
check('refused by the engine: off at once', S.after(bot) == true and wears(OUTFIT))
BUSY = true
S.before(bot, 'ma', 3, 1)
clock = clock + S.HOLD_SECONDS
S.tick(bot)
check('whatever the map server says: off after HOLD_SECONDS', not S.acting(bot) and wears(OUTFIT))
BUSY = false
SquadActionBusy, GEAR_SET.keep = nil, SquadActionBusy
S.before(bot, 'ma', 3, 1)
clock = clock + 10
S.tick(bot)
check('a map server that cannot say: it waits for HOLD_SECONDS', S.acting(bot))
clock = clock + S.HOLD_SECONDS
S.tick(bot)
check('and then takes it off', not S.acting(bot) and wears(OUTFIT))
SquadActionBusy = GEAR_SET.keep
check('a number no rule has: nothing', S.before(bot, 'ma', 3, 9) == false and S.before(bot, 'ma', 3, 0) == false)

print('== a weapon skill\'s set never changes a weapon')
bot.tp = 1500
S.before(bot, 'ws', 42, 2)
check('the body piece is on, the sword stays, the TP too', bot.worn[5] == 12600 and bot.worn[0] == 16500 and bot.tp == 1500)
S.after(bot)
check('and the body piece comes off (the outfit has none)', wears(OUTFIT))

print('== Lock weapons on the mate')
me.cvars[S.LOCK_VAR .. 31] = 1
bot.tp = 800
S.before(bot, 'ma', 3, 1)
check('the Cure set without its staff: hat and cape only, TP kept', bot.worn[0] == 16500 and bot.worn[1] == 12300 and bot.worn[4] == 12500 and bot.worn[15] == 15000 and bot.tp == 800)
S.after(bot)
me.cvars[S.LOCK_VAR .. 31] = nil

print('== the mode\'s set')
S.rules(bot, { fight = 'TP', rest = 'Rest', idle = nil })
S.rule(bot, '3_1_1', 'Cure')
S.tick(bot)
check('idle, and Idle has no set: its outfit', wears(OUTFIT))
me.engaged = true
S.tick(bot)
check('its party fights: Fighting, though it stands back', S.modeOf(bot) == 'fight' and bot.worn[5] == 12600)
S.before(bot, 'ma', 3, 1)
check('a rule\'s set goes over the mode\'s: staff, hat, cape, and the TP set\'s body piece stays', bot.worn[0] == 17000 and bot.worn[4] == 12500 and bot.worn[5] == 12600)
S.after(bot)
check('after the Cure: back to the fight set, not to the bare outfit', bot.worn[0] == 16500 and bot.worn[1] == 12300 and bot.worn[4] == 12432 and bot.worn[5] == 12600 and bot.worn[15] == nil)
S.before(bot, 'ma', 3, 1)
me.engaged = false
S.after(bot)
check('the fight ended during the cast: Idle afterwards, the fight set is off', wears(OUTFIT))
bot.effects[HEALING] = true
S.tick(bot)
check('it rests: the Rest set', S.modeOf(bot) == 'rest' and bot.worn[4] == 12500 and bot.worn[13] == 13600)
bot.effects[HEALING] = nil
S.tick(bot)
check('it stands up: its outfit, the outfit\'s own ring and cap back', wears(OUTFIT))
local layered = S.layer(bot, me, 31, { [0] = 16500 })
check('the kit\'s question: the outfit with the mode\'s set over it (idle: nothing)', layered[0] == 16500 and layered[5] == nil)
me.engaged = true
S.tick(bot)
layered = S.layer(bot, me, 31, { [0] = 16500 })
check('... and in a fight the TP set\'s piece', layered[5] == 12600 and layered[0] == 16500)
me.engaged = false
S.tick(bot)

print('== pieces it cannot wear or does not carry')
bot.cannot[12500] = true
S.before(bot, 'ma', 3, 1)
check('a piece above its level: that slot keeps the outfit\'s, the rest goes on', bot.worn[4] == 12432 and bot.worn[0] == 17000 and #TOLD == 0)
S.after(bot)
bot.cannot[12500] = nil
SETS['3:cure'][6] = 14000 -- (gloves it does not carry)
TOLD = {}
S.before(bot, 'ma', 3, 1); S.after(bot)
S.before(bot, 'ma', 3, 1); S.after(bot)
check('a piece it does not carry: its player is told once', #TOLD == 1 and TOLD[1]:find('does not carry item 14000', 1, true) ~= nil, TOLD[1])
check('and everything is back', wears(OUTFIT))
SETS['3:cure'][6] = nil

-- (2026-12-19, Discord Yurial) a piece of the outfit itself that is not in the bag yet: the kit's matter, no line about a set
TOLD, OUTFIT[6] = {}, 14001
S.before(bot, 'ma', 3, 1); S.after(bot)
check('a piece of its outfit it does not have yet: no line', #TOLD == 0, TOLD[1])
OUTFIT[6] = nil

print('== what the kit must hand out')
local used = S.setsFor(bot)
check('the sets of its modes and of its rules', table.concat(used.modes, ',') == 'TP,Rest' and table.concat(used.rules, ',') == 'Cure')
check('a body with nothing: none', #S.setsFor(entity(16000777, true)).modes == 0)

print('== a set\'s piece that takes a slot of the layer under it away (2026-12-15, the owner: a cloak over a hat)')
-- the game's own rules, from squad.lua's item details: 15100 is a cloak (it takes the head), 17000 is two-handed
local INFO = { [15100] = { valid = true, rslot = 2 ^ 4 }, [17000] = { valid = true, skill = 12 }, [12300] = { valid = true, shield = 1 },
    [16500] = { valid = true, skill = 3 }, [12432] = { valid = true }, [12500] = { valid = true }, [12600] = { valid = true }, [13514] = { valid = true } }
function GetSquadItemInfo(id) return INFO[id] or { valid = true } end
function squadSubConflict(main, sub)
    if sub == nil or not sub.valid then return nil end
    return (main and main.skill == 12 and (sub.shield or 0) ~= 0) and 'a two-handed weapon takes both hands' or nil
end
bot:add(15100)
SETS['3:refresh'] = { [5] = 15100 }
SETS['3:staffonly'] = { [0] = 17000 }
SETS['3:hat'] = { [4] = 12500 }
local out = S.overlay({ [0] = 16500, [1] = 12300, [4] = 12432, [13] = 13514 }, { [5] = 15100 })
check('overlay: the cloak empties the head of the layer under it', out[5] == 15100 and out[4] == nil and out[0] == 16500 and out[13] == 13514)
out = S.overlay({ [5] = 15100, [13] = 13514 }, { [4] = 12500 })
check('overlay: a hat over a cloak takes the cloak away', out[4] == 12500 and out[5] == nil)
out = S.overlay({ [0] = 16500, [1] = 12300 }, { [0] = 17000 })
check('overlay: a two-handed Main empties the Sub under it', out[0] == 17000 and out[1] == nil)
out = S.overlay({ [0] = 17000 }, { [1] = 12300 })
check('overlay: a shield over a two-handed Main is left out', out[0] == 17000 and out[1] == nil)
out = S.overlay({ [4] = 12432 }, { [4] = 12500, [5] = 15100 })
check('overlay: what a set itself names is the set\'s own business (resolved when it is saved)', out[4] == 12500 and out[5] == 15100)
out = S.overlay({ [4] = 12432 }, {})
check('overlay: an empty set changes nothing', out[4] == 12432)
S.forget(bot.id)
S.rules(bot, { idle = 'Refresh' })
bot.cannot = {}
S.tick(bot)
check('idle with the cloak set: the cloak is on and the outfit\'s hat is off', bot.worn[5] == 15100 and bot.worn[4] == nil and bot.worn[0] == 16500 and bot.worn[1] == 12300)
local layer = S.layer(bot, me, 31, { [0] = 16500, [1] = 12300, [4] = 12432, [13] = 13514 })
check('the kit is told the same: no hat while the cloak set is the mode\'s', layer[5] == 15100 and layer[4] == nil)
S.tick(bot); S.tick(bot)
check('and it stays so at every later look (no to and fro)', bot.worn[5] == 15100 and bot.worn[4] == nil)
me.engaged = true
S.tick(bot)
check('a fight (no set for Fighting): the hat is back, the cloak is off', bot.worn[4] == 12432 and bot.worn[5] == nil)
me.engaged = false
S.tick(bot)
S.rule(bot, '9_1_1', 'StaffOnly')
S.before(bot, 'ma', 3, 1)
check('a rule\'s two-handed staff over the outfit\'s shield: staff on, Sub empty, cloak still on', bot.worn[0] == 17000 and bot.worn[1] == nil and bot.worn[5] == 15100)
S.after(bot)
check('afterwards sword and shield again, under the Idle set', bot.worn[0] == 16500 and bot.worn[1] == 12300 and bot.worn[5] == 15100 and bot.worn[4] == nil)
S.rules(bot, nil)
S.tick(bot)
print('== a change while the mate is out (2026-12-15, the owner: an Idle set chosen in Gambits never went on)')
PLAYERS[bot.id] = bot
local NOW = 0
xi.recruits.kit.now = function(b) NOW = NOW + 1; return not b.engaged end
check('before: no set, its outfit', bot.worn[5] ~= 15100 and bot.worn[4] == 12432)
local toldN = S.changed(me, { idle = 'Refresh' }, function(mateId, job) return mateId == 31 and job == 3 end)
check('the body that runs the Rule Set is told', toldN == 1)
S.tick(bot)
check('at its next think the Idle set is on (the kit handed the pieces out first)', bot.worn[5] == 15100 and bot.worn[4] == nil and NOW == 1)
S.tick(bot)
check('once: the kit is not asked at every think', NOW == 1)
check('a body that runs another Rule Set is not told', S.changed(me, { idle = 'Hat' }, function() return false end) == 0)
S.tick(bot)
check('and keeps its set', bot.worn[5] == 15100)
check('another player\'s change tells nobody', S.changed(entity(6, false), { idle = 'Hat' }) == 0)
SETS['3:refresh'] = { [4] = 12500 }
S.changed(me)
S.tick(bot)
check('the set itself was saved with other pieces: worn at the next think', bot.worn[4] == 12500 and bot.worn[5] ~= 15100)
SETS['3:mp'] = SETS['3:refresh']; SETS['3:refresh'] = nil
S.changed(me, nil, nil, { old = 'refresh', new = 'MP' })
S.tick(bot)
check('renamed: it follows the new name', bot.worn[4] == 12500 and table.concat(S.setsFor(bot).modes, ',') == 'MP')
bot.engaged = true
S.changed(me, {}, function() return true end)
S.tick(bot)
check('"No change" chosen in a fight: it waits for the fight to end', bot.worn[4] == 12500)
bot.engaged = false
S.tick(bot)
check('then its outfit again', bot.worn[4] == 12432 and #S.setsFor(bot).modes == 0)
xi.recruits.kit.now = nil
PLAYERS[bot.id] = nil
S.tick(bot)
GetSquadItemInfo, squadSubConflict = nil, nil
print('== a Level Sync (2026-12-16, Discord blitz): a level 75 mate at 30 with level 75 pieces in its sets')
local LV = { [15200] = 75, [15201] = 75, [17001] = 75, [15202] = 10 }
function GetSquadItemInfo(id)
    return { valid = true, level = LV[id] or 1, rslot = id == 15201 and 2 ^ 4 or 0, skill = id == 17001 and 12 or 3, shield = id == 12300 and 1 or 0 }
end
function squadSubConflict(main, sub)
    return (main and main.skill == 12 and sub and (sub.shield or 0) ~= 0) and 'a two-handed weapon takes both hands' or nil
end
TWO_HANDED[17001] = true
for _, id in ipairs({ 15200, 15201, 17001, 15202 }) do bot:add(id) end
local hadCan = bot.canEquipItem
bot.level, bot.own = 30, 75
function bot:getJobLevel() return self.own end
function bot:canEquipItem(item, chk) return not self.cannot[item] and (not chk or (LV[item] or 1) <= self.level) end
SETS['3:high'] = { [0] = 17001, [4] = 15200, [15] = 15202 } -- staff and hat for 75, a cape for 10
SETS['3:cloak'] = { [5] = 15201 }
local function lay(scaling)
    xi.settings = { map = { DISABLE_GEAR_SCALING = not scaling } }
    S.forget(bot.id); S.rules(bot, nil); S.rule(bot, '9_3_1', 'High')
end
lay(true)
S.before(bot, 'ma', 3, 1)
check('scaling on: the level 75 set goes on at 30', bot.worn[0] == 17001 and bot.worn[1] == nil and bot.worn[4] == 15200 and bot.worn[15] == 15202)
S.after(bot)
check('and the outfit is back', wears(OUTFIT))
bot.own = 60
S.before(bot, 'ma', 3, 1)
check('scaling on, but above its OWN level: left out, the shield and the hat stay', bot.worn[0] == 16500 and bot.worn[1] == 12300 and bot.worn[4] == 12432 and bot.worn[15] == 15202)
S.after(bot); bot.own = 75
lay(false)
S.before(bot, 'ma', 3, 1)
check('scaling off: only the piece for 30 goes on, the shield and the hat stay', bot.worn[0] == 16500 and bot.worn[1] == 12300 and bot.worn[4] == 12432 and bot.worn[15] == 15202)
S.after(bot)
xi.settings = nil
S.rules(bot, { idle = 'Cloak' }); S.tick(bot)
check('no setting to read: as off. The cloak is left out and the hat stays on', bot.worn[4] == 12432 and bot.worn[5] == nil)
bot.level = 75
S.rules(bot, { idle = 'Cloak' }); S.tick(bot)
check('at its own level the cloak goes on and the hat comes off', bot.worn[5] == 15201 and bot.worn[4] == nil)
S.rules(bot, nil); S.tick(bot)
bot.canEquipItem, bot.getJobLevel = hadCan, nil
print('== missing or refused covering pieces')
do
    local body = entity(16000831, true)
    local base = { [0] = 16500, [1] = 12300, [4] = 12432 }
    for slot, item in pairs(base) do
        body:add(item)
        body:equipItem(item, 0, slot)
    end

    local function kept()
        return body.worn[0] == 16500 and body.worn[1] == 12300 and body.worn[4] == 12432 and body.worn[5] == nil
    end

    body.tp = 1200
    local target = S.overlay({ [0] = 16500, [1] = 12300, [4] = 12432 }, { [0] = 17001, [5] = 15201 })
    check('the two-handed weapon and cloak cover the underlying slots', not target[1] and not target[4])
    check('missing set pieces leave the shield and hat alone', S.put(body, me, base, target) == 0 and kept() and body.tp == 1200)
    S.put(body, me, base, base)
    body:add(17001)
    body:add(15201)
    local equip = body.equipItem
    body.equipItem = function(self, id, loc, slot)
        if id ~= 17001 and id ~= 15201 then
            equip(self, id, loc, slot)
        end
    end
    check('a native refusal leaves covered slots equipped', S.put(body, me, base, target) == 0 and kept())
    body.equipItem = equip
    S.put(body, me, base, target)
    check('equipping both replacements removes the conflicts', body.worn[0] == 17001 and body.worn[5] == 15201 and not body.worn[1] and not body.worn[4])
    S.put(body, me, base, base)
    check('the original outfit returns', kept())
end

GetSquadItemInfo, squadSubConflict = nil, nil
print('== a set for the start of a cast only (2026-12-15, the owner: Fast Cast > switch > Cure Potency)')
local LISTEN = {}
function bot:addListener(event, id, fn) LISTEN[event] = { id = id, fn = fn } end
function bot:removeListener(id) for ev, l in pairs(LISTEN) do if l.id == id then LISTEN[ev] = nil end end end
bot:add(12700); bot:add(12510)
SETS['3:fc'] = { [4] = 12510, [6] = 12700 }       -- a Fast Cast hat and Fast Cast gloves
SETS['3:cure'] = { [4] = 12500, [15] = 15000 }    -- a Cure Potency hat and a cape
S.forget(bot.id)
S.rules(bot, nil)
check('the body listens for the start of a cast and of a shot', LISTEN.MAGIC_START ~= nil and LISTEN.RANGE_START ~= nil)
GEAR_SET = {}
check('a rule with both sets is told to the engine', S.rule(bot, '9_2_1', 'Cure', 'FC') == true and GEAR_SET['9_2_1'] == 1)
check('the same pair again is the same number', S.rule(bot, '9_2_2', 'cure', 'fc') == true and GEAR_SET['9_2_2'] == 1)
check('the same set without a start set is another', S.rule(bot, '9_2_3', 'Cure') == true and GEAR_SET['9_2_3'] == 2)
check('a start set alone is a rule\'s set too', S.rule(bot, '9_2_4', nil, 'FC') == true and GEAR_SET['9_2_4'] == 3)
check('neither: nothing', S.rule(bot, '9_2_5', nil, nil) == false)
check('the kit hands out the pieces of both', table.concat(S.setsFor(bot).rules, ',') == 'Cure,FC')
BUSY = false
S.before(bot, 'ma', 3, 1)
check('before the cast: the start set over the rule\'s set (the Fast Cast hat and gloves, the Cure set\'s cape)',
    bot.worn[4] == 12510 and bot.worn[6] == 12700 and bot.worn[15] == 15000 and bot.worn[0] == 16500)
LISTEN.MAGIC_START.fn(bot)
check('the cast has begun: the Cure Potency hat is on, the Fast Cast gloves are off, the cape stays', bot.worn[4] == 12500 and bot.worn[6] == nil and bot.worn[15] == 15000)
check('said once: a second start changes nothing', S.started(bot) == false)
BUSY = true; clock = clock + 2
S.tick(bot)
check('while it casts: still the rule\'s set', bot.worn[4] == 12500 and bot.worn[15] == 15000)
BUSY = false
S.tick(bot)
check('it has landed: the outfit again', wears(OUTFIT))
S.before(bot, 'ma', 3, 3)
check('a start set alone: on before the cast', bot.worn[4] == 12510 and bot.worn[6] == 12700 and bot.worn[15] == nil)
LISTEN.MAGIC_START.fn(bot)
check('and off as the cast begins: the outfit lands the spell', wears(OUTFIT))
S.after(bot)
S.before(bot, 'ma', 3, 1)
S.after(bot)
check('a cast that was refused: both sets off at once', wears(OUTFIT))
S.before(bot, 'ma', 3, 1)
BUSY = true; clock = clock + 2
LISTEN.MAGIC_START = nil
S.tick(bot)
check('no word from the map server: its next think takes the start set off', bot.worn[4] == 12500 and bot.worn[6] == nil)
BUSY = false
S.tick(bot)
S.before(bot, 'ja', 16, 1)
check('an ability has no start of its own: the rule\'s set only', bot.worn[4] == 12500 and bot.worn[6] == nil)
S.after(bot)
check('an ability with a start set alone: nothing is worn', S.before(bot, 'ja', 16, 3) == false and wears(OUTFIT))
S.before(bot, 'ra', 0, 1)
check('a ranged attack has one (Snapshot)', bot.worn[6] == 12700)
S.started(bot)
check('and it comes off as the aim begins', bot.worn[6] == nil and bot.worn[4] == 12500)
S.after(bot)
PLAYERS[bot.id] = bot
SETS['3:quick'] = SETS['3:fc']; SETS['3:fc'] = nil
S.changed(me, nil, nil, { old = 'FC', new = 'Quick' })
PLAYERS[bot.id] = nil
S.tick(bot)
S.before(bot, 'ma', 3, 1)
check('the start set was renamed while it is out: the rule follows', bot.worn[6] == 12700 and table.concat(S.setsFor(bot).rules, ',') == 'Cure,Quick')
S.after(bot)
S.rules(bot, nil)
SETS['3:cure'] = { [0] = 17000, [4] = 12500, [15] = 15000 }
bot.addListener, bot.removeListener = nil, nil
print('== another job, a new stay')
bot.job = 4
S.tick(bot)
check('its job changed: the sets of the job before are not its own', S.before(bot, 'ma', 3, 1) == false and #S.setsFor(bot).rules == 0)
bot.job = 3
S.forget(bot.id)
check('forgotten: nothing left', S.before(bot, 'ma', 3, 1) == false and not S.acting(bot))

print('== saved hand positions')
do
    package.loaded['modules/module_utils'] = true
    for _, name in ipairs({ 'bots_gear', 'bots_inventory', 'bots_craft', 'bots_party', 'bots_live' }) do
        package.loaded[string.format('modules/custom/lua/%s', name)] = {}
    end
    dofile('modules/custom/lua/squad_recruit_kit.lua')
    local main, sub = 16448, 16480
    local saved = { [0] = main, [1] = sub }
    local body = entity(16000832, true)
    CARD[body.id] = { 31, 5 }
    mate.mjob, mate.equip, body.job = 6, { [6] = saved }, 6
    body:add(main, 8)
    body:add(sub, 10)
    body:equipItem(sub, 10, 0)
    body:equipItem(main, 8, 1)
    S.rules(body, { idle = 'NoWeapons' })
    SETS['6:noweapons'] = { [4] = 12432 }
    body:add(12432)
    body.engaged = true
    body.tp = 1200
    S.apply(body)
    check('an engaged body keeps its pair and TP', body.worn[0] == sub and body.worn[1] == main and body.tp == 1200)
    body.engaged = false
    local equip = body.equipItem
    body.equipItem = function(self, id, loc, slot)
        if id ~= sub or slot ~= 1 then
            equip(self, id, loc, slot)
        end
    end
    S.tick(body)
    check('refusal rolls the pair back and unrelated slots still apply', body.worn[0] == sub and body.worn[1] == main and body.worn[4] == 12432)
    body.equipItem = equip
    check('idle restores both saved hands in one pass', S.apply(body) == 2 and body.worn[0] == main and body.worn[1] == sub)
    check('rechecking is stable and uses only the two original copies', S.apply(body) == 0 and body:getItemCount(main) == 1 and body:getItemCount(sub) == 1)
    check('the saved card stays unchanged', saved[0] == main and saved[1] == sub and saved[4] == nil)
end

os.time = realTime
print(string.format('test_v2_gearswap: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
