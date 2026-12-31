-- (Squadmates V2, 2026-12-11, "Gambits on bot bodies" A-E) what a squad mate's body does with its card's Gambits settings,
-- run on the real bots_pets.lua, gambits_member.lua, squad_summoner.lua and squad_item_rule.lua with stand-ins for the map
-- server: a Summoner / Beastmaster bot, its player (char vars) and the bot calls (BotAbility, spawnPet ...).
--   A  the Summoner section: avatar (a fixed one, None), normal attacks off, between pulls, the chosen avatar back
--   C  Use item: an item it does not carry is issued by the kit (the Supplies perk) and used from its bag
--   D  Blood Pact rule: no avatar out calls the pact's avatar; a Rage pact only in a fight; one switch per hold
--   E  Reward: the real ability with Pet Food in the ammo slot
-- An invited bot nobody set anything for plays as before (the defaults). Reads and writes nothing on disk.
--   luajit test_v2_body_gambits.lua <server root>
local SERVER = assert(arg[1], 'usage: test_v2_body_gambits.lua <server root>')
package.path = SERVER .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local logs = {}
local realPrint = print
print = function(s) logs[#logs + 1] = tostring(s) end

-- ---------------------------------------------------------------- the world
xi = {
    job = { WAR = 1, WHM = 3, BST = 9, SMN = 15 },
    petId = { CARBUNCLE = 8, IFRIT = 10, TITAN = 11, LEVIATHAN = 12, GARUDA = 13, SHIVA = 14, RAMUH = 15, FENRIR = 9 },
    magic = { spell = { CARBUNCLE = 296, IFRIT = 297, TITAN = 298, LEVIATHAN = 299, GARUDA = 300, SHIVA = 301, RAMUH = 302, FENRIR = 297 } },
    jobAbility = { REWARD = 78, PUNCH = 520, CLAW = 568, AERIAL_ARMOR = 571, HEALING_RUBY = 513 },
    recast = { ABILITY = 1 },
    animation = { HEALING = 33 },
    zoneMisc = { PET = 1 },
    inv = { INVENTORY = 0 },
    slot = { AMMO = 3 },
    effect = { SILENCE = 6, REFRESH = 43 },
    msg = { channel = { SYSTEM_3 = 29 } },
    settings = { main = {} },
    bots = { scrollsOn = function() return false end },
    job_utils = { summoner = { getBaseMPCost = function() return 10 end }, beastmaster = { petFoodData = { [17016] = {}, [17017] = {} } } },
    squad = {},
}
xi.v2 = { member = { settingsId = function(entity) return entity.card or entity:getID() end } }
ai = { tp = { ASAP = 0 }, s = { HIGHEST = 0 } }

local clock = 100000
os.time = function() return clock end -- (the files ask os.time())

local players, abilities, spawned = {}, {}, {}
function GetPlayerByID(id) return players[id] end
function BotIsBot(id) return id >= 16000000 end
function BotAbility(id, abilityId, target) abilities[#abilities + 1] = { id = id, ability = abilityId, target = target }; return true end
function BotUseItem() return true end
function GetAbility(id) return { getRecastID = function() return id end } end
function GetSpell() return { getMPCost = function() return 7 end, getLevel = function() return 1 end } end

package.preload['scripts/items/flask_of_echo_drops'] = function()
    return { onItemUse = function(target) target.cured = (target.cured or 0) + 1 end }
end
package.preload['modules/custom/lua/squad_spell_jobs_data'] = function() return {} end

local Pets = dofile(SERVER .. '/modules/custom/lua/bots_pets.lua')
local GM = dofile(SERVER .. '/modules/custom/lua/gambits_member.lua')
local S = require('modules/custom/lua/squad_summoner')
local meds = require('modules/custom/lua/squad_meds')
-- (the real v2/member.lua came in with the modules: its card lookup is the stand-in's, a body knows its card)
xi.v2.member.settingsId = function(entity) return entity.card or entity:getID() end

local function player(id)
    local p = { id = id, cv = {}, said = {}, engaged = false }
    function p:getID() return self.id end
    function p:getCharVar(k) return self.cv[k] or 0 end
    function p:setCharVar(k, v) self.cv[k] = v end
    function p:isEngaged() return self.engaged end
    function p:printToPlayer(text) self.said[#self.said + 1] = text end
    players[id] = p
    return p
end

local function bot(opts)
    local b = { id = opts.id or 16000020, job = opts.job or xi.job.SMN, level = opts.level or 75, vars = {}, mp = opts.mp or 500,
                maxMp = opts.maxMp or 500, items = opts.items or {}, ammo = 0, engaged = opts.engaged or false, effects = {},
                card = opts.card, attacks = 0 }
    function b:getID() return self.id end
    function b:getName() return 'Body' end
    function b:getPacketName() return 'Body' end
    function b:getMainJob() return self.job end
    function b:getMainLvl() return self.level end
    function b:getLocalVar(k) return self.vars[k] or 0 end
    function b:setLocalVar(k, v) self.vars[k] = v end
    function b:getMP() return self.mp end
    function b:getAnimation() return self.animation or 0 end
    function b:canUseMisc(flag) return flag == xi.zoneMisc.PET and not self.noPets end
    function b:getMaxMP() return self.maxMp end
    function b:getMPP() return math.floor(self.mp * 100 / math.max(1, self.maxMp)) end
    function b:delMP(n) self.mp = self.mp - n end
    function b:getHP() return 500 end
    function b:getMaxHP() return 1000 end
    function b:isEngaged() return self.engaged end
    function b:isDead() return false end
    function b:isAlive() return true end
    function b:hasRecast() return false end
    function b:hasSpell() return true end
    function b:hasStatusEffect(id) return self.effects[id] == true end
    function b:getTarget() return nil end
    function b:getGambitsEnabled() return true end
    function b:getPet() return self.pet end
    function b:spawnPet(petId)
        local name
        for n, v in pairs(xi.petId) do if v == petId and n ~= 'FENRIR' then name = n end end
        spawned[#spawned + 1] = name
        self.pet = { name = name or tostring(petId), hpp = 100, target = nil }
        function self.pet:getName() return self.name end
        function self.pet:getID() return 900 end
        function self.pet:isAlive() return self.hpp > 0 end
        function self.pet:getHPP() return self.hpp end
        function self.pet:getMaxHP() return 1000 end
        function self.pet:addHP() self.hpp = 100 end
        function self.pet:getTarget() return self.target end
        function self.pet:getPetID() return petId end
    end
    function b:despawnPet() self.pet = nil end
    function b:petAttack() self.attacks = self.attacks + 1 end
    function b:getItems() return self.items end
    function b:getEquipID() return self.ammo end
    function b:equipItem(id, _, slot) if slot == xi.slot.AMMO then self.ammo = id end end
    return b
end

local function item(id, req)
    return { getID = function() return id end, getSlotID = function() return 1 end, getReqLvl = function() return req or 1 end }
end

local function target()
    return { getID = function() return 777 end, isAlive = function() return true end }
end

local owner = player(4)
local CARD = 7

-- ---------------------------------------------------------------- A: the Summoner section
do
    -- a fixed avatar: Garuda is the one it calls
    local b = bot({ card = CARD })
    b.vars.GAMBIT_LEADER = owner:getID()
    owner.cv[S.choiceVar(CARD)] = 5 -- (S.AVATARS[5] = GARUDA)
    Pets.fight(b, {}, target())
    check(b.pet ~= nil and b.pet.name == 'GARUDA', 'A: the avatar chosen on its card (Garuda) is the one it calls (' .. tostring(b.pet and b.pet.name) .. ')')
    check(b.attacks == 1, 'A: with normal attacks on, the avatar is sent at the enemy')

    -- normal attacks off: not sent
    owner.cv[S.settingsVar(CARD)] = S.packSettings({ engage = false })
    local b2 = bot({ card = CARD })
    b2.vars.GAMBIT_LEADER = owner:getID()
    Pets.fight(b2, {}, target())
    check(b2.pet ~= nil and b2.attacks == 0, 'A: normal attacks off: the avatar is out but not sent at the enemy')
    owner.cv[S.settingsVar(CARD)] = nil

    -- None: no avatar of its own
    owner.cv[S.choiceVar(CARD)] = S.NONE
    local b3 = bot({ card = CARD })
    b3.vars.GAMBIT_LEADER = owner:getID()
    Pets.fight(b3, {}, target())
    check(b3.pet == nil, 'A: avatar None: it calls no avatar of its own')

    -- None after a pact: sent home once the pact is a few seconds old
    b3:spawnPet(xi.petId.GARUDA)
    b3.vars.BOT_PACT_AT = clock - 2
    Pets.fight(b3, {}, target())
    check(b3.pet ~= nil, 'A: avatar None: the avatar called for a pact stays while the pact is fresh')
    b3.vars.BOT_PACT_AT = clock - Pets.PACT_GRACE - 1
    Pets.fight(b3, {}, target())
    check(b3.pet == nil, 'A: avatar None: ... and goes home after it')

    -- the fixed avatar back after a borrowed pact (between fights, the switch hold over)
    owner.cv[S.choiceVar(CARD)] = 5
    local b4 = bot({ card = CARD })
    b4.vars.GAMBIT_LEADER = owner:getID()
    b4:spawnPet(xi.petId.IFRIT)
    local st = { smnFightAt = clock - 30 }
    local mp = b4.mp
    Pets.idle(b4, st)
    check(b4.pet ~= nil and b4.pet.name == 'GARUDA', 'A: between fights its chosen avatar (Garuda) comes back after a borrowed one')
    check(b4.mp == mp - 7, 'A: ... and the summon costs its MP')

    -- between pulls: release
    owner.cv[S.settingsVar(CARD)] = S.packSettings({ between = 1 })
    Pets.idle(b4, { smnFightAt = clock - 30 })
    check(b4.pet == nil, 'A: between pulls "release": the avatar goes once the fight is a few seconds over')
    b4:spawnPet(xi.petId.GARUDA)
    Pets.idle(b4, { smnFightAt = clock - 2 })
    check(b4.pet ~= nil, 'A: ... not right after the fight')

    -- release when MP is under half
    owner.cv[S.settingsVar(CARD)] = S.packSettings({ between = 2 })
    b4.mp = 400
    Pets.idle(b4, { smnFightAt = clock - 30 })
    check(b4.pet ~= nil, 'A: between pulls "when MP is low": kept with MP over half')
    b4.mp = 100
    Pets.idle(b4, { smnFightAt = clock - 30 })
    check(b4.pet == nil, 'A: ... released with MP under half')

    -- (2026-12-21) no resting line of a Summoner's own any more: test_bots_rest_first.lua
    check(Pets.keepsAvatarUp == nil, 'A rest: "Rest between fights" alone decides')
    b4.pet = nil
    owner.cv[S.settingsVar(CARD)] = nil
    owner.cv[S.choiceVar(CARD)] = nil

    -- an invited bot nobody set anything for: Auto, as before (its own pick for its level)
    local invited = bot({ id = 16000099 })
    invited.vars.GAMBIT_LEADER = owner:getID()
    check(Pets.smnPrefs(invited).choice == 0 and Pets.smnPrefs(invited).settings.engage == true and Pets.smnPrefs(invited).settings.between == 0,
        'A: a bot with no Summoner settings reads the defaults (Auto, attacks on, keep it)')
    Pets.fight(invited, {}, target())
    check(invited.pet ~= nil and invited.attacks == 1, 'A: ... and calls and sends its avatar as before')

    -- a bot led by another bot, or by nobody: no settings read
    local alone = bot({ id = 16000098 })
    check(Pets.smnPrefs(alone) == nil, 'A: a bot with no player leading it reads no Summoner settings')
    alone.vars.GAMBIT_LEADER = 16000097
    check(Pets.smnPrefs(alone) == nil, 'A: ... nor one led by another bot')
    check(Pets.smnPrefs(bot({ job = xi.job.WAR, card = CARD })) == nil, 'A: not a Summoner: nothing to read')
end

-- A manual command owns the choice briefly. The card and the spell's MP cost stay intact.
do
    local b = bot({ card = CARD })
    b.vars.GAMBIT_LEADER = owner:getID()
    local old, better = owner.cv[S.choiceVar(CARD)], S.betterAvatar
    owner.cv[S.choiceVar(CARD)] = 0
    S.betterAvatar = function() return 'IFRIT' end
    b:spawnPet(xi.petId.IFRIT)
    if type(Pets.orderAvatar) ~= 'function' then
        check(false, 'a V2 Summoner can take a temporary avatar order')
    else
        local initial = b.mp
        b.noPets = true
        check(not Pets.orderAvatar(b, 1) and b.pet.name == 'IFRIT' and b.mp == initial, 'no swap in a zone that blocks pets')
        b.noPets = false
        b.animation = xi.animation.HEALING
        check(not Pets.orderAvatar(b, 1) and b.pet.name == 'IFRIT' and b.mp == initial, 'no swap while resting')
        b.animation = 0
        check(Pets.orderAvatar(b, S.indexOf('CARBUNCLE')) and b.pet.name == 'CARBUNCLE', 'the ordered avatar replaces Ifrit')
        local mp = b.mp
        check(mp == initial - S.summonCost('CARBUNCLE') and Pets.orderAvatar(b, 1) and b.mp == mp, 'one charge, no resummon')
        local st = {}
        for _ = 1, 4 do
            clock = clock + S.SWAP_SECONDS
            Pets.smnSettle(b, st, Pets.smnPrefs(b), target())
        end
        check(b.pet.name == 'CARBUNCLE' and b.mp == mp and owner.cv[S.choiceVar(CARD)] == 0, 'Auto does not fight a temporary order')
        check(not Pets.usePact(b, b, 'AERIAL_ARMOR', 1) and b.pet.name == 'CARBUNCLE' and b.mp == mp, 'a different avatar pact also waits')
        b.vars.GAMBIT_LEADER = player(257):getID()
        check(Pets.smnPrefs(b).choice == 0, 'an existing order does not follow a bot into a new party')
        b.vars.GAMBIT_LEADER = owner:getID()
        clock = clock + S.MANUAL_SECONDS
        Pets.smnSettle(b, st, Pets.smnPrefs(b), target())
        check(b.pet.name == 'IFRIT', 'Auto resumes after the order expires')
    end
    owner.cv[S.choiceVar(CARD)], S.betterAvatar = old, better
end

-- ---------------------------------------------------------------- D: Blood Pact rules
do
    local pact = GM.BOT_LISTENERS.SQUAD_PACT_REQUEST
    local b = bot({ card = CARD })
    b.vars.GAMBIT_LEADER = owner:getID()
    local mp = b.mp
    abilities = {}
    pact(b, b, xi.jobAbility.AERIAL_ARMOR)
    check(b.pet ~= nil and b.pet.name == 'GARUDA' and b.vars.SQUAD_PACT_ACCEPTED == 0, 'D: no avatar out: a Garuda pact calls Garuda (the pact goes next pass)')
    check(b.mp == mp - 7 and #abilities == 0, 'D: ... paying the summon, no pact yet')
    pact(b, b, xi.jobAbility.AERIAL_ARMOR)
    check(b.vars.SQUAD_PACT_ACCEPTED == 1 and #abilities == 1 and abilities[1].ability == xi.jobAbility.AERIAL_ARMOR, 'D: ... then the pact goes')
    check(b.vars.BOT_PACT_AT == clock, 'D: ... and the time of the pact is kept (the chosen avatar comes back after it)')

    -- another avatar's pact: not while Garuda may still be using hers, then at once (no switch hold)
    pact(b, b, xi.jobAbility.HEALING_RUBY)
    check(b.pet.name == 'GARUDA' and b.vars.SQUAD_PACT_ACCEPTED == 0, 'D: a second switch while the first pact is on its way is refused')
    clock = clock + S.PENDING_SECONDS
    pact(b, b, xi.jobAbility.HEALING_RUBY)
    check(b.pet.name == 'CARBUNCLE', 'D: ... then it switches')

    -- Rage only in a fight
    clock = clock + S.SWAP_SECONDS + 1
    local b2 = bot({ card = CARD })
    b2.vars.GAMBIT_LEADER = owner:getID()
    pact(b2, target(), xi.jobAbility.PUNCH)
    check(b2.pet == nil and b2.vars.SQUAD_PACT_ACCEPTED == 0, 'D: a Rage pact out of a fight does nothing')
    owner.engaged = true
    pact(b2, target(), xi.jobAbility.PUNCH)
    check(b2.pet ~= nil and b2.pet.name == 'IFRIT', 'D: ... in its player\'s fight it calls Ifrit for it')
    owner.engaged = false
end

-- ---------------------------------------------------------------- (2026-12-13) pacts chosen when the rule fires, and Auto after a pact
do
    local pact = GM.BOT_LISTENERS.SQUAD_PACT_REQUEST
    local had = { xi.element, xi.mod, xi.data, xi.combat }
    xi.element = { FIRE = 1, ICE = 2, WIND = 3, EARTH = 4, THUNDER = 5, WATER = 6, LIGHT = 7, DARK = 8 }
    xi.mod = { SLASH_SDT = 49, PIERCE_SDT = 50, IMPACT_SDT = 51 }
    xi.data = { element = { dataTable = {} } }
    for name, id in pairs(xi.element) do
        xi.mod[name .. '_RES_RANK'] = 190 + id
        xi.data.element.dataTable[id] = { 0, 0, 0, 0, 0, 190 + id, 0, 0 }
    end

    local window = {}
    xi.combat = { magicBurst = { getMagicBurstTier = function(_, element) return window[element] or 0 end } }
    for i, name in ipairs({ 'FIRE_IV', 'STONE_IV', 'WATER_IV', 'AERO_IV', 'BLIZZARD_IV', 'THUNDER_IV' }) do
        xi.jobAbility[name] = 600 + i
    end

    local function enemy(id, mods)
        local e = target()
        e.getID = function() return id end
        e.getMod = function(_, m) return mods[m] or 0 end
        return e
    end

    local crab = enemy(801, { [192] = -3, [195] = -3, [191] = -2, [196] = 2 }) -- (ice and lightning weakest)
    local bird = enemy(802, { [xi.mod.PIERCE_SDT] = 2500 })
    local plain = enemy(803, {})
    local function summoner(choice)
        owner.cv[S.choiceVar(CARD)] = choice
        local b = bot({ card = CARD, engaged = true })
        b.vars.GAMBIT_LEADER = owner:getID()
        abilities = {}
        return b
    end

    local b = summoner(S.NONE)
    pact(b, crab, S.WEAK_IDS.WEAK_ELEMENT)
    check(b.pet ~= nil and b.pet.name == 'SHIVA', 'weakness pact (element) on a crab: calls Shiva (' .. tostring(b.pet and b.pet.name) .. ')')
    pact(b, crab, S.WEAK_IDS.WEAK_ELEMENT)
    check(b.vars.SQUAD_PACT_ACCEPTED == 1 and abilities[1].ability == xi.jobAbility.BLIZZARD_IV, '... and uses Blizzard IV')

    b = summoner(S.NONE)
    pact(b, plain, S.WEAK_IDS.WEAK_PHYSICAL)
    check(b.pet == nil and b.vars.SQUAD_PACT_ACCEPTED == 0, 'weakness pact (physical), no such weakness: nothing, the next rule goes')
    pact(b, bird, S.WEAK_IDS.WEAK_PHYSICAL)
    pact(b, bird, S.WEAK_IDS.WEAK_PHYSICAL)
    check(#abilities == 1 and abilities[1].ability == xi.jobAbility.CLAW, '... a bird: Claw (the piercing Rage these stand-ins know)')

    b = summoner(S.NONE)
    pact(b, plain, 0)
    check(b.pet == nil, 'burst pact with no window open: nothing')
    window[xi.element.FIRE] = 1
    pact(b, plain, 0)
    pact(b, plain, 0)
    check(b.pet ~= nil and b.pet.name == 'IFRIT' and abilities[1] and abilities[1].ability == xi.jobAbility.FIRE_IV, 'burst pact in a fire window: Ifrit, Fire IV')

    b = summoner(S.NONE)
    b.hasRecast = function() return true end
    pact(b, crab, S.WEAK_IDS.WEAK_ELEMENT)
    check(b.pet == nil and b.mp == 500, 'the pact is not ready: no avatar is called for it yet')

    -- Auto: the avatar a rule borrowed goes back when a switch is allowed
    b = summoner(0)
    local st = {}
    Pets.fight(b, st, crab)
    check(b.pet.name == 'SHIVA', 'Auto on a crab: Shiva')
    clock = clock + S.SWAP_SECONDS + 1
    Pets.fight(b, st, crab)
    pact(b, b, xi.jobAbility.AERIAL_ARMOR)
    pact(b, b, xi.jobAbility.AERIAL_ARMOR)
    check(b.pet.name == 'GARUDA' and b.vars.SQUAD_PACT_ACCEPTED == 1, '... a rule borrows Garuda')
    clock = clock + 20
    Pets.fight(b, st, crab)
    check(b.pet.name == 'GARUDA', '... within the switch hold she stays')
    clock = clock + S.SWAP_SECONDS
    b.mp = 3
    Pets.fight(b, st, crab)
    check(b.pet.name == 'GARUDA', '... too little MP for the summon: not now')
    b.mp = 500
    Pets.fight(b, st, crab)
    check(b.pet.name == 'SHIVA', '... then Shiva comes back in the same fight')
    clock = clock + S.SWAP_SECONDS + 1
    Pets.swapTo(b, 'RAMUH', true)
    clock = clock + S.SWAP_SECONDS + 1
    Pets.fight(b, st, crab)
    check(b.pet.name == 'RAMUH', 'Auto, an avatar just as good is out: it stays')

    owner.cv[S.choiceVar(CARD)] = nil
    xi.element, xi.mod, xi.data, xi.combat = had[1], had[2], had[3], had[4]
end
-- ---------------------------------------------------------------- E: Reward
do
    local b = bot({ job = xi.job.BST, level = 30, items = { item(4151), item(17017, 50), item(17016, 12) } })
    b:spawnPet(20)
    abilities = {}
    check(Pets.reward(b) == true and b.ammo == 17016 and abilities[1].ability == xi.jobAbility.REWARD,
        'E: Reward: the best Pet Food for its level goes in the ammo slot and the real ability is used')
    local b2 = bot({ job = xi.job.BST, level = 30, items = { item(4151) } })
    b2:spawnPet(20)
    abilities = {}
    check(Pets.reward(b2) == false and #abilities == 0, 'E: no Pet Food: no Reward')
    local b3 = bot({ job = xi.job.BST, level = 10, items = { item(17016, 1) } })
    b3:spawnPet(20)
    check(Pets.reward(b3) == false, 'E: under level 12: no Reward')
    local b4 = bot({ job = xi.job.BST, level = 30 })
    b4.ammo = 17016
    b4:spawnPet(20)
    abilities = {}
    check(Pets.reward(b4) == true and #abilities == 1, 'E: Pet Food already in the ammo slot: used as it is')
end

-- ---------------------------------------------------------------- C: Use item
-- (2026-12-12, one supplies model) an item it does not carry is issued by the kit (squad_recruit_kit.lua K.supplyFor: the
-- "Supplies" perk, levels 1 and 2) and used from its bag; your traded counts are moved into its bag by the kit, never read here
do
    local use = GM.BOT_LISTENERS.SQUAD_ITEM_REQUEST
    local asked, allow = {}, true
    xi.recruits = { kit = { supplyFor = function(bot, id)
        asked[#asked + 1] = id
        if not allow then
            return false
        end

        bot.items[#bot.items + 1] = item(id)
        return true
    end } }

    local b = bot({ job = xi.job.WHM, card = CARD })
    b.vars.GAMBIT_LEADER = owner:getID()
    b.effects[xi.effect.SILENCE] = true
    owner.cv[meds.varName(CARD, 4151)] = 2
    use(b, 4151)
    check(b.vars.SQUAD_ITEM_USED == 1 and asked[1] == 4151, 'C: an item it does not carry is issued by the kit and used from its own bag')
    check(owner.cv[meds.varName(CARD, 4151)] == 2 and b.cured == nil, 'C: ... the counts on you are never read or used here (no stand-in use)')
    use(b, 4151)
    check(b.vars.SQUAD_ITEM_USED == 0, 'C: ... and not again within the item gap')

    -- the perk off, level 3, an invited bot: the kit gives nothing, nothing is used, no line to the player
    clock = clock + 10
    allow = false
    local said = #owner.said
    local invited = bot({ id = 16000099, job = xi.job.WHM })
    invited.vars.GAMBIT_LEADER = owner:getID()
    invited.effects[xi.effect.SILENCE] = true
    use(invited, 4151)
    check(invited.vars.SQUAD_ITEM_USED == 0 and #owner.said == said, 'C: nothing issued: nothing used, nothing said')

    -- carried in its own bag: used, the kit is not asked
    clock = clock + 10
    allow, asked = true, {}
    local b2 = bot({ job = xi.job.WHM, card = CARD, items = { item(4151) } })
    b2.vars.GAMBIT_LEADER = owner:getID()
    b2.effects[xi.effect.SILENCE] = true
    use(b2, 4151)
    check(b2.vars.SQUAD_ITEM_USED == 1 and #asked == 0, 'C: an item it carries is used from its own bag, the kit is not asked')

    -- (Squadmates V2, 2026-12-12, every item) an item unlocked for the squad, on the rule's target (an Anima on the enemy)
    clock = clock + 10
    local unlocked = { [5261] = true }
    xi.v2.items = {
        why = function() return nil end,
        unlocked = function(o, id) return o == owner and unlocked[id] == true end,
        bodyOwner = function() return owner end,
    }
    local calls, realUse = {}, BotUseItem
    BotUseItem = function(...) calls[#calls + 1] = { ... }; return true end
    local enemy = { getID = function() return 17000001 end, getTargID = function() return 321 end }
    local b3 = bot({ job = xi.job.WAR, card = CARD, items = { item(5261) } })
    b3.vars.GAMBIT_LEADER = owner:getID()
    use(b3, 5261, 1, enemy)
    check(b3.vars.SQUAD_ITEM_USED == 1 and calls[1] and calls[1][4] == 17000001 and calls[1][5] == 321,
        'C: an unlocked item is used on the rule\'s target (an Anima on the enemy: its id and index go to BotUseItem)')
    clock = clock + 10
    unlocked[5261] = nil
    local b4 = bot({ job = xi.job.WAR, card = CARD, items = { item(5261) } })
    b4.vars.GAMBIT_LEADER = owner:getID()
    use(b4, 5261, 1, enemy)
    check(b4.vars.SQUAD_ITEM_USED == 0 and #calls == 1, 'C: ... not unlocked for the squad: not used, even when it carries one')
    -- (2026-12-12, the owner) world level 3: what its bag holds is enough
    clock = clock + 10
    xi.v2.items.levelThree = function() return true end
    local b4b = bot({ job = xi.job.WAR, card = CARD, items = { item(5261) } })
    b4b.vars.GAMBIT_LEADER = owner:getID()
    use(b4b, 5261, 1, enemy)
    check(b4b.vars.SQUAD_ITEM_USED == 1 and #calls == 2, 'C: world level 3: carried, not unlocked: used (its bag decides)')
    -- (2026-12-19) out of the item's reach: nothing used, no item gap (asked again on the next pass); in reach: used
    clock = clock + 10
    local reach, asks = false, 0
    xi.v2.items.ruleReach = function(_, on) asks = asks + 1 return on == enemy and reach end
    local b4c = bot({ job = xi.job.WAR, card = CARD, items = { item(5261) } })
    b4c.vars.GAMBIT_LEADER = owner:getID()
    use(b4c, 5261, 1, enemy)
    check(b4c.vars.SQUAD_ITEM_USED == 0 and #calls == 2 and b4c.vars.GAMBIT_ITEM_AT == nil, 'C: out of reach: it walks, nothing used yet')
    reach = true
    use(b4c, 5261, 1, enemy)
    check(b4c.vars.SQUAD_ITEM_USED == 1 and #calls == 3 and asks == 2, 'C: ... in reach: used')
    use(b4c, 5261, 1, enemy)
    check(asks == 2, 'C: ... within the item gap: it does not walk')
    xi.v2.items.ruleReach = nil
    table.remove(calls)
    xi.v2.items.levelThree = nil
    table.remove(calls)
    -- (2026-12-19, Discord jamiehavok) the Supplies perk off: the same for that mate
    clock = clock + 10
    local b4c = bot({ job = xi.job.WAR, card = CARD, items = { item(5261) } })
    b4c.vars.GAMBIT_LEADER = owner:getID()
    xi.v2.items.ownBag = function(id) return id == b4c:getID() end
    use(b4c, 5261, 1, enemy)
    check(b4c.vars.SQUAD_ITEM_USED == 1 and #calls == 2, 'C: the Supplies perk off: carried, not unlocked: used')
    xi.v2.items.ownBag = nil
    table.remove(calls)
    clock = clock + 10
    local b5 = bot({ job = xi.job.WHM, card = CARD, items = { item(4151) } })
    b5.vars.GAMBIT_LEADER = owner:getID()
    b5.effects[xi.effect.SILENCE] = true
    use(b5, 4151, 1, b5)
    check(b5.vars.SQUAD_ITEM_USED == 1 and calls[2] and calls[2][4] == nil, 'C: on itself: no target given to BotUseItem')
    BotUseItem, xi.v2.items = realUse, nil

    -- no kit (a server without recruits): as an invited bot
    clock = clock + 10
    xi.recruits = nil
    local b3 = bot({ job = xi.job.WHM, card = CARD })
    b3.vars.GAMBIT_LEADER = owner:getID()
    b3.effects[xi.effect.SILENCE] = true
    use(b3, 4151)
    check(b3.vars.SQUAD_ITEM_USED == 0, 'C: no kit: nothing used')
end

-- ---------------------------------------------------------------- F: one Save (plans, cap savenow1)
-- (2026-12-16) a save in the Gambits editor reaches every member that runs the set at once, where it stands: the bodies of
-- the player's squadmates, the bots of the party and the player (with !gambits on). Members on another set are not touched,
-- nobody is called again or sent off (a cast under way goes on). Real gambits_squad.lua and gambits_member.lua; the Rule Set
-- choice (squad_rulesets.lua R.choice / R.findChosen) and the store are stand-ins.
do
    local SETS = { [5] = { num = 5, id = 'set-five', job = 'WHM', rules = {} }, [6] = { num = 6, id = 'set-six', job = 'WHM', rules = {} } }
    local picks = {} -- [member id] = set number its choice names (0 = Stock)
    local R = { MAX_RULES = 32 }
    function R.load() return { byNum = SETS, list = { SETS[5], SETS[6] } } end
    function R.idHash(id) return #id end
    function R.varName(id, job) return string.format('SQUAD_RS_%s_%s', tostring(id), tostring(job)) end
    function R.hashVarName(id, job) return string.format('SQUAD_RSH_%s_%s', tostring(id), tostring(job)) end
    function R.choice(_, _, mateId) return { num = picks[mateId] or 0, hash = 0, kind = 'stock' } end
    function R.findChosen(num, _, _, store) if (num or 0) <= 0 then return nil, nil end return (store or R.load()).byNum[num], nil end
    package.loaded['modules/custom/lua/squad_rulesets'] = R
    package.loaded['modules/custom/lua/squad_rulesets_store'] = { rev = function() return '3' end, recover = function() return {} end }
    package.loaded['modules/custom/lua/gambits_member'] = GM
    xi.objType = { PC = 1, TRUST = 2 }
    local plansOn = true
    xi.squad.plansOn = function() return plansOn end
    local G = dofile(SERVER .. '/modules/custom/lua/gambits_squad.lua')
    G.capsMore, G.capsMore2, G.caps = function() return '-' end, function() return '-' end, function() return 'live' end
    G.assemble = function() return { op = 'save', num = 5, rules = {} } end
    local saving = SETS[5]
    G.save = function() return saving end
    local dismissed = 0
    SquadDismissMate = function() dismissed = dismissed + 1 end

    local realCardOf = xi.v2.member.cardOf
    xi.v2.member.cardOf = function(e) if e.card then return e.card, 4 end return nil, nil end

    local me = player(4)
    local lines = {}
    me.printToPlayer = function(_, text) lines[#lines + 1] = text end
    me.vars, me.gambitsOn = {}, true
    function me:getName() return 'Leader' end
    function me:getMainJob() return xi.job.WHM end
    function me:getMainLvl() return 75 end
    function me:getSubJob() return 0 end
    function me:getSubLvl() return 0 end
    function me:getZoneID() return 100 end
    function me:getObjType() return xi.objType.PC end
    function me:getLocalVar(k) return self.vars[k] or 0 end
    function me:setLocalVar(k, v) self.vars[k] = v end
    function me:getGambitsEnabled() return self.gambitsOn end

    local function member(id, name, card)
        local b = bot({ id = id, job = xi.job.WHM, card = card })
        function b:getName() return name end
        function b:getSubJob() return 0 end
        function b:getSubLvl() return 0 end
        function b:getZoneID() return 100 end
        function b:getObjType() return xi.objType.PC end
        b.casting = true -- (a cast under way)
        return b
    end

    local mira, wabu, tol = member(16000101, 'Mirabody', 7), member(16000102, 'Wabubody', 8), member(16000103, 'Tolbody', 9)
    local botX, botY = member(16000201, 'Botx'), member(16000202, 'Boty')
    local party = { me, mira, wabu, tol, botX, botY }
    function me:getParty() return party end
    function me:getPartyWithTrusts() return party end
    GetSquad = function() return { { id = 7, slot = 1, name = 'Mira', mjob = xi.job.WHM }, { id = 8, slot = 2, name = 'Wabu', mjob = xi.job.WHM },
                                   { id = 9, slot = 3, name = 'Tol', mjob = xi.job.WHM }, { id = 10, slot = 4, name = 'Home', mjob = xi.job.WHM } } end
    -- Mira, Wabu, Botx and you run set 5; Tol runs set 6, Boty the Stock set; Home is not out
    picks[7], picks[8], picks[9], picks[10] = 5, 5, 6, 5
    picks[botX:getID()], picks[xi.squad.MEMBER_ID_ME] = 5, 5

    local keyBefore = GM.settingsKey(me, mira)
    local function rebuilt(e) return e:getLocalVar('GAMBIT_REBUILD') end

    lines = {}
    G.handle(me, 'w 11 1 1 data')
    check(lines[1] == 'GSQ|11|ok|5|3|set-five', 'F: the save answers ok as before (' .. tostring(lines[1]) .. ')')
    check(lines[2] == 'GSQ|11|now|4|Mira,Wabu,Leader,Botx', 'F: then the now line names who took it, in the editor\'s order (' .. tostring(lines[2]) .. ')')
    check(#lines == 2, 'F: two lines, nothing else said')
    check(rebuilt(mira) == 1 and rebuilt(wabu) == 1 and rebuilt(botX) == 1 and rebuilt(me) == 1,
        'F: every body, bot and you running the set rebuild where they stand')
    check(rebuilt(tol) == 0 and rebuilt(botY) == 0, 'F: a body on another set and a bot on the Stock set are not rebuilt')
    check(GM.settingsKey(me, mira) ~= keyBefore, 'F: the rebuild key notices the save (the engine puts the rules in again)')
    check(mira.casting and botX.casting and dismissed == 0, 'F: nobody is sent off or called again; a cast under way is not cut')

    -- the same last part again (a lost answer): the same two lines, no second rebuild
    lines = {}
    G.handle(me, 'w 11 1 1 data')
    check(lines[1] == 'GSQ|11|ok|5|3|set-five' and lines[2] == 'GSQ|11|now|4|Mira,Wabu,Leader,Botx' and rebuilt(mira) == 1,
        'F: a repeated last part gets ok and now again, without another rebuild')

    -- you with !gambits off: not running anything
    me.gambitsOn = false
    lines = {}
    G.handle(me, 'w 12 1 1 data')
    check(lines[2] == 'GSQ|12|now|3|Mira,Wabu,Botx' and rebuilt(me) == 1, 'F: you with !gambits off are not counted nor rebuilt')
    me.gambitsOn = true

    -- nobody runs it: count 0, still said
    saving = { num = 12, id = 'set-new', job = 'WHM', rules = {} }
    lines = {}
    G.handle(me, 'w 13 1 1 data')
    check(lines[2] == 'GSQ|13|now|0|-', 'F: nobody runs a new set: now with 0 (' .. tostring(lines[2]) .. ')')

    -- one user
    saving = SETS[6]
    lines = {}
    G.handle(me, 'w 14 1 1 data')
    check(lines[2] == 'GSQ|14|now|1|Tol' and rebuilt(tol) == 1 and rebuilt(mira) == 2, 'F: one user (' .. tostring(lines[2]) .. ')')

    -- the now line's length: 0, 1, 2, 6 and 17 users with 15-letter names, a long token
    local long = {}
    for i = 1, 17 do
        long[i] = string.format('Abcdefghijklm%02d', i)
    end

    for _, n in ipairs({ 0, 1, 2, 6, 17 }) do
        local names = {}
        for i = 1, n do
            names[i] = long[i]
        end

        local f = G.nowLine('1234567890', n, names)
        local line = table.concat({ 'GSQ', f[1], f[2], tostring(f[3]), f[4] }, '|')
        local shown, more = 0, 0
        for name in string.gmatch(f[4], '[^,]+') do
            local base, plus = string.match(name, '^(.-)%+(%d+)$')
            if plus then
                more = tonumber(plus)
                shown = shown + (base ~= '' and 1 or 0)
            elseif name ~= '-' then
                shown = shown + 1
            end
        end

        check(#line <= 140 and f[3] == n and shown + more == n and (n == 0 or shown >= 1),
            string.format('F: now line with %d users: %d bytes, %d named + %d (%s)', n, #line, shown, more, line))
    end

    check(G.nowLine('1', 17, long)[4]:find('%+%d+$') ~= nil, 'F: 17 users: the rest counted as +k')

    -- switched off (or a Classic player): the release's save answer and hello, nobody rebuilt
    plansOn = false
    saving = SETS[5]
    local before = rebuilt(mira)
    lines = {}
    G.handle(me, 'w 15 1 1 data')
    check(#lines == 1 and lines[1] == 'GSQ|15|ok|5|3|set-five' and rebuilt(mira) == before, 'F off: only the ok, nobody rebuilt')
    lines = {}
    G.handle(me, 'hello 16')
    check(#lines == 1 and lines[1]:find('^GSQ|16|hello|') ~= nil, 'F off: hello without a savenow1 caps line')
    plansOn = true
    lines = {}
    G.handle(me, 'hello 17')
    check(lines[1] == 'GSQ|17|caps|savenow1' and lines[2]:find('^GSQ|17|hello|') ~= nil, 'F: hello with plans: caps savenow1 before it')
    -- (2026-12-16, speed) chan1 on the same line when the map server takes the addon channel packet
    rawset(xi, 'addonChannel', { version = 1 })
    lines = {}
    G.handle(me, 'hello 18')
    check(lines[1] == 'GSQ|18|caps|savenow1,chan1', 'F: with the addon channel: caps savenow1,chan1')
    plansOn = false
    lines = {}
    G.handle(me, 'hello 19')
    check(#lines == 1 and lines[1]:find('^GSQ|19|hello|') ~= nil, 'F off: no caps line, also with the addon channel')
    plansOn = true
    rawset(xi, 'addonChannel', nil)

    -- (2026-12-18, the owner's client test of dev) a caps list longer than one reply goes out on several caps lines, each
    -- within 140 bytes, every word once and in order, all before the hello line (a 146-byte line was dropped before)
    local words = {}
    for i = 1, 30 do
        words[#words + 1] = string.format('capword%02d', i)
    end

    local capsBefore = G.capsMore2
    G.capsMore2 = function() return table.concat(words, ',') end
    plansOn = false
    lines = {}
    G.handle(me, 'hello 20')
    local got, longest, hello = {}, 0, 0
    for n, line in ipairs(lines) do
        longest = math.max(longest, #line)
        local list = line:match('^GSQ|20|caps|(.+)$')
        if list then
            for word in list:gmatch('[^,]+') do
                got[#got + 1] = word
            end
        elseif line:find('^GSQ|20|hello|') then
            hello = n
        end
    end

    check(#lines >= 3 and longest <= 140 and hello == #lines and table.concat(got, ',') == table.concat(words, ','),
        string.format('a long caps list: %d lines, the longest %d bytes, every word once, the hello line last', #lines, longest))
    G.capsMore2 = capsBefore
    plansOn = true

    -- "Use for <member>" (!squad ruleset <slot> <num>, R.select writes SQUAD_RS_<id>_<job>; S2 writes the plan, which R.choice
    -- reads): the rebuild key changes, so the body takes the new choice where it stands without a call or a bump from here
    local keyUse = GM.settingsKey(me, mira)
    me.cv[R.varName(7, xi.job.WHM)] = 6
    check(GM.settingsKey(me, mira) ~= keyUse, 'F: Use for (the hand choice) changes the rebuild key by itself')
    me.cv[R.varName(7, xi.job.WHM)] = nil
    picks[7] = 6
    check(GM.settingsKey(me, mira) ~= keyUse, 'F: ... and so does the plan\'s choice (R.choice)')

    xi.v2.member.cardOf = realCardOf
    package.loaded['modules/custom/lua/squad_rulesets'] = nil
    package.loaded['modules/custom/lua/squad_rulesets_store'] = nil
end

print = realPrint
for _, l in ipairs(logs) do
    if l:find('failed', 1, true) or l:find('error', 1, true) then
        io.write('log: ', l, '\n')
    end
end
io.write(string.format('test_v2_body_gambits: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
