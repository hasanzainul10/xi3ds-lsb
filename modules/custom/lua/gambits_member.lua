-----------------------------------
-- Unified gambits (2026-12-05): put a squad mate's rules into another member's gambit engine - a bot player in a real
-- player's party (bots_party.lua), or the player (gambits_player.lua, !gambits). The C++ engine is the squad mates' own
-- (CGambitsContainer, run for a character by CGambitCharController); the rules come from squad.lua's own rule build
-- (squadSpawn, exported as xi.squad.spawnRules), so a rule behaves the same on a squad mate, a bot and the player.
-----------------------------------
local M = {}

xi = xi or {}
xi.squad = xi.squad or {}
pcall(require, 'modules/custom/v2/member') -- (Squadmates V2 step 3) where a squad mate body's settings live

-- (moved from squad.lua, review #68 S5)
-- the record a gambit-engine member stands as in the squad's settings commands and the Gambits editor: a bot player of the
-- party (editor slot = its character id, 16000000 and up) or the player (slot 99, "me"); a bot's settings live under its
-- character id, as a mate's under its mate id. The player's own settings live under MEMBER_ID_ME: squad_mate ids are a
-- global auto-increment from 1, and so are player character ids, so the player's id would name a mate's settings.
xi.squad.MEMBER_SLOT_ME   = 99
xi.squad.MEMBER_SLOT_BOTS = 100
xi.squad.MEMBER_ID_ME     = 2000000000
xi.squad.memberId = function(entity, player)
    if player ~= nil and entity:getID() == player:getID() then
        return xi.squad.MEMBER_ID_ME
    end

    return entity:getID()
end

xi.squad.memberRecord = function(entity, slot, isMe) -- (a field: squad.lua is at the local limit)
    local jobs = { [entity:getMainJob()] = { level = entity:getMainLvl(), exp = 0 } }
    if entity:getSubJob() ~= 0 then
        jobs[entity:getSubJob()] = { level = entity:getSubLvl(), exp = 0 }
    end

    return
    {
        id = isMe and xi.squad.MEMBER_ID_ME or entity:getID(), slot = slot, name = entity:getName(),
        mjob = entity:getMainJob(), sjob = entity:getSubJob(), jobs = jobs, bot = not isMe, me = isMe, entity = entity,
    }
end

-- the bot players of the player's party and the player: { record, ... } (the Gambits editor lists them after the mates)
-- (2026-12-07, manual test: "!squad ruleset 104 7" stored nothing) every bot of the party is listed, in any zone and whether
-- its engine runs now or not (its settings live under its character id, so they can be changed while it is away). A bot's
-- slot is its character id: unique, never reused and the same in every session, so the editor's slot always names the
-- same bot (a numbered slot moved when another bot zoned or joined, and a freed number could name a newcomer).
-- (alliances, step A6) the characters of the player's party and, once an alliance is formed, the members the player
-- controls in its other parties, with { [character id] = party number } (alliance_plans.lua). Without an alliance, or
-- without that file: the party, as before.
xi.squad.partyWalk = function(player)
    local plans = type(rawget(xi, 'alliance')) == 'table' and xi.alliance.plans or nil
    if type(plans) == 'table' and type(plans.walk) == 'function' then
        return plans.walk(player)
    end

    return player:getParty() or {}, {}
end

xi.squad.extraMembers = function(player)
    local out = { xi.squad.memberRecord(player, xi.squad.MEMBER_SLOT_ME, true) }
    local bots = {}
    local walk, partyOf = xi.squad.partyWalk(player)
    for _, m in pairs(walk) do
        -- (bots only: another real character's id could name a mate's settings, and its engine reads its own as "me")
        -- (Squadmates V2 step 3) not the body of one of the player's own squad mates: its card is listed already, and
        -- its settings live on the card (xi.v2.member.settingsId), so a second entry would edit nothing
        local v2 = rawget(xi, 'v2')
        local ownerId = nil
        if type(v2) == 'table' and type(v2.member) == 'table' and type(v2.member.cardOf) == 'function' then
            ownerId = select(2, v2.member.cardOf(m))
        end

        -- A visitor's squad card is never an invited bot for another player to edit.
        if
            m:getID() ~= player:getID() and BotIsBot and BotIsBot(m:getID()) and
            ownerId ~= player:getID() and
            not (ownerId and v2.member.visitorOwner and v2.member.visitorOwner(m:getID()))
        then
            bots[#bots + 1] = m
        end
    end

    -- (alliances) party 1 first, then 2 and 3: the editor lists the members by party
    table.sort(bots, function(a, b)
        local partyA, partyB = partyOf[a:getID()] or 1, partyOf[b:getID()] or 1
        if partyA ~= partyB then
            return partyA < partyB
        end

        return a:getID() < b:getID()
    end)

    for _, m in ipairs(bots) do
        local record = xi.squad.memberRecord(m, m:getID(), false)
        record.party = partyOf[m:getID()] or 1
        out[#out + 1] = record
    end

    return out
end

-- a bot of the party (its name or its slot, the character id), or the player ("me" or slot 99), as such a record; nil otherwise
xi.squad.botMember = function(player, name)
    if type(name) ~= 'string' and type(name) ~= 'number' then
        return nil
    end

    local key = string.lower(tostring(name))
    for _, rec in ipairs(xi.squad.extraMembers(player)) do
        if
            tostring(rec.slot) == key or (not rec.me and string.lower(rec.name) == key) or (rec.me and key == 'me')
        then
            return rec
        end
    end

    return nil
end

-- a command named a bot (its slot, the character id) that is not in the player's party: says so, and true (nothing is stored)
-- (parity P2/P3) squad.lua asks this first for every "!squad reapply": a mate-body's card is rebuilt here
xi.squad.botAway = function(player, arg, action)
    if action == 'reapply' then
        -- (M is this file's table; the functions are near its end)
        local okR, handled = false, false
        if type(M) == 'table' and type(M.reapplyBodies) == 'function' then
            okR, handled = pcall(M.reapplyBodies, player, arg)
        end

        if okR and handled then
            return true
        end
    end

    local id = tonumber(arg or '')
    if
        id == nil or
        id < xi.squad.MEMBER_SLOT_BOTS or
        not (BotIsBot and BotIsBot(id)) or
        xi.squad.botMember(player, id) ~= nil
    then
        return false
    end

    player:printToPlayer(string.format('[Squad] That bot (%d) is not in your party: nothing was changed.', id), xi.msg.channel.SYSTEM_3)
    return true
end

-- The stand-in squad.lua's rule build (xi.squad.spawnRules = squadSpawn) works on: it answers like a squad mate of `leader`
-- (getMaster = the player, SQUAD_ID = its member id (M.memberId), so the player's squad settings for it - SQUAD_AI_<id>, SQUAD_SW_<id>,
-- SQUAD_RS_<id>_<job>, SQUAD_POS_<id> ... - apply as they do to a mate) and passes the rules and settings to the bot.
-- What only a trust has (mob mods, auto attack, listeners) is kept on the stand-in (`tuning`), never put on the bot; nothing
-- that changes the bot's own stats goes through.
local FORWARD =
{
    'getMainJob', 'getSubJob', 'getMainLvl', 'getSubLvl', 'getID', 'getName', 'getZoneID', 'isAlive', 'getPos', 'hasSpell',
    'getWeaponSkillType', 'addGambit', 'removeAllGambits', 'removeGambit', 'setTrustTPSkillSettings', 'getHP', 'getMaxHP',
    'getMP', 'getMaxMP', 'hasStatusEffect', 'isEngaged', 'getTarget', 'checkDistance', 'getAllegiance', 'getTP', 'getHPP', 'getMPP',
    'getPacketName',
}

-- the id the player's squad settings for member live under: its character id, or xi.squad.MEMBER_ID_ME for the player itself
-- (a player's character id can equal a mate's id); the character id when squad.lua is older
-- (Squadmates V2 step 3) a squad mate's body: its card's id (xi.v2.member.settingsId), so the card and the body read
-- one set of settings and nothing is copied between the two ids
function M.memberId(member, leader)
    local v2 = rawget(xi, 'v2')
    if type(v2) == 'table' and type(v2.member) == 'table' and type(v2.member.settingsId) == 'function' then
        return v2.member.settingsId(member, leader)
    end

    if type(xi.squad.memberId) == 'function' then
        return xi.squad.memberId(member, leader)
    end

    return member:getID()
end

function M.proxy(bot, leader)
    local id = M.memberId(bot, leader)
    -- (alliances, 2026-12-14) entity: the character itself, for what the stand-in does not forward (squad_rulesets.lua R.forMob
    -- asks which alliance it stands in)
    local proxy = { tuning = { mobMods = {} }, entity = bot }
    for _, name in ipairs(FORWARD) do
        proxy[name] = function(_, ...)
            return bot[name](bot, ...)
        end
    end

    function proxy:getMaster()
        return leader
    end

    function proxy:getLocalVar(key)
        if key == 'SQUAD_ID' then
            return id
        end

        return bot:getLocalVar(key)
    end

    function proxy:setLocalVar(key, value)
        -- (Gambits-only plan: roles only in Gambits) the party role chosen in Gambits is the bot's role, "by job" (0) too:
        -- there is no second role from !bots set any more
        if key == 'SQUAD_ID' then
            return
        end

        bot:setLocalVar(key, value)
    end

    function proxy:setMobMod(mod, value)
        self.tuning.mobMods[mod] = value
    end

    function proxy:getMobMod(mod)
        return self.tuning.mobMods[mod] or 0
    end

    function proxy:setAutoAttackEnabled(on)
        self.tuning.autoAttack = on
    end

    -- (2026-12-06) a squad mate's stat tuning (a Black Mage's stance: magic attack and accuracy, haste; a meal's stats): a
    -- character's stats come from its job, gear and real food, so this stays on the stand-in (intended, not reported)
    function proxy:addMod(mod, value)
        self.tuning.mods = self.tuning.mods or {}
        self.tuning.mods[mod] = (self.tuning.mods[mod] or 0) + value
    end

    function proxy:delMod(mod, value)
        self.tuning.mods = self.tuning.mods or {}
        self.tuning.mods[mod] = (self.tuning.mods[mod] or 0) - value
    end

    function proxy:timer(ms, fn)
        bot:timer(ms, function()
            fn(proxy)
        end)
    end

    -- (2026-12-06, parity audit gaps 3 and 7) the rule build's listeners: the engine asks a member to use an item or a Blood
    -- Pact or a pet command through them (SQUAD_ITEM_REQUEST, SQUAD_PACT_REQUEST, SQUAD_PET_REQUEST). A bot answers with its
    -- own handler (M.BOT_LISTENERS): a real item from its own bags, a pact of its own avatar, its own pet. Any other listener is reported (M.unsupported), never dropped
    -- without a word.
    function proxy:addListener(event, name, fn)
        -- (2026-12-06 review) the player's own gambits (!gambits): the bot handlers would swap a real Summoner's avatar for
        -- free and BotUseItem refuses a player; a player's Use item and Blood Pact rules stay their own (no action), as before
        -- (2026-12-14, Discord Quaiton) its pet command rules use the real abilities: player_pets.lua
        if not (type(BotIsBot) == 'function' and BotIsBot(bot:getID())) then
            if event == 'SQUAD_PET_REQUEST' then
                bot:removeListener(name)
                bot:addListener(event, name, require('modules/custom/lua/player_pets').onRequest)
            end

            return
        end

        local handler = M.BOT_LISTENERS[event]
        if handler == nil then
            M.unsupported(string.format('listener %s', tostring(event)))
            return
        end

        bot:removeListener(name)
        bot:addListener(event, name, handler)
    end

    -- (2026-12-06) a call the build makes that this stand-in does not know: reported once per name (map-server.log), then a
    -- no-op, so the build still finishes. A new squad feature that needs a member call shows up here instead of failing silently.
    setmetatable(proxy, { __index = function(_, key)
        M.unsupported(string.format('method %s', tostring(key)))
        return function()
            return 0
        end
    end })

    return proxy
end

local told = {}
function M.unsupported(what)
    if told[what] then
        return
    end

    told[what] = true
    print(string.format('[gambits] the squad rule build asked a bot member for %s, which the bot stand-in does not support (gambits_member.lua)', what))
end

-- an item of that id in the bot's main bag: its slot, or nil
local function itemSlot(bot, itemId)
    local ok, items = pcall(function()
        return bot:getItems(xi.inv.INVENTORY)
    end)

    for _, item in ipairs((ok and items) or {}) do
        local okI, id, slot = pcall(function()
            return item:getID(), item:getSlotID()
        end)

        if okI and id == itemId and slot then
            return slot
        end
    end

    return nil
end

-- the player who leads this bot's engine (GAMBIT_LEADER), or nil (none, or another bot): whose squad's unlocks an invited bot
-- uses (Squadmates V2, 2026-12-12)
function M.leaderOf(bot)
    local id = bot:getLocalVar('GAMBIT_LEADER')
    if id == 0 or id == bot:getID() or (type(BotIsBot) == 'function' and BotIsBot(id)) or type(GetPlayerByID) ~= 'function' then
        return nil
    end

    return GetPlayerByID(id)
end

M.ITEM_GAP = 5 -- seconds between two item uses of a bot's "Use item" rules

M.BOT_LISTENERS =
{
    -- "Use item" (squad_item_rule.lua for a mate): a bot uses the item from its own bag, as a player does, when it would do
    -- something now (the same test as for a mate: a status it cures is on, HP / MP missing, no Refresh yet)
    -- (Squadmates V2, 2026-12-12, the owner: every item) any item unlocked for the squad (custom/v2/items.lua), on the
    -- rule's target (gambits_container.cpp passes it last): itself, an enemy (an Anima), a party member. The game's own item
    -- use decides the rest (its check, the target, distance, zone, recast). The medicines and juices of the Classic lists
    -- need no unlock (they always could be used from its bag).
    SQUAD_ITEM_REQUEST = function(bot, itemId, ruleIndex, target)
        local used = false
        pcall(function()
            local itemRule = require('modules/custom/lua/squad_item_rule')
            local on = (target ~= nil and target.getID and target:getID() ~= bot:getID()) and target or bot
            local classic = itemRule.NAME_OF[itemId] ~= nil
            if classic and not itemRule.useful(on, itemId) then
                return
            end

            if not classic then
                local v2 = rawget(xi, 'v2')
                local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
                local owner = type(IT) == 'table' and (IT.bodyOwner(bot:getID()) or M.leaderOf(bot)) or nil
                -- (2026-12-12, the owner) world level 3: what its bag holds is enough (nothing is unlocked there)
                -- (2026-12-19, Discord jamiehavok) the same for a mate whose Supplies perk is off: nothing given to it is unlocked
                local bagOnly = type(IT) == 'table' and ((type(IT.levelThree) == 'function' and IT.levelThree()) or
                    (type(IT.ownBag) == 'function' and IT.ownBag(bot:getID())))
                if owner == nil or IT.why(itemId) ~= nil or not (bagOnly or IT.unlocked(owner, itemId)) then
                    return
                end
            end

            -- (a character's item use takes a moment, a squad mate's is at once: one use at a time, or a second Echo Drops
            -- went before the first one had worked)
            if os.time() - bot:getLocalVar('GAMBIT_ITEM_AT') < M.ITEM_GAP then
                return
            end

            local slot = itemSlot(bot, itemId)
            if not slot and type(BotUseItem) == 'function' then
                -- (2026-12-12, the owner: one supplies model) a squad mate's body with the "Supplies" perk, at levels 1 and 2:
                -- the item is issued now and kept from then on (squad_recruit_kit.lua K.supplyFor). Your traded juice and
                -- medicine are already in its bag (K.supplyMoveIn), so the counts are never read here (was M.useTraded).
                local kit = rawget(xi, 'recruits') and xi.recruits.kit
                if type(kit) == 'table' and type(kit.supplyFor) == 'function' and kit.supplyFor(bot, itemId) then
                    slot = itemSlot(bot, itemId)
                end
            end

            -- (2026-12-19, Discord blitz and Dation) an enemy out of the item's reach: it walks there first, then back to its place
            if slot and on ~= bot then
                local items = type(rawget(xi, 'v2')) == 'table' and rawget(xi.v2, 'items') or nil
                if type(items) == 'table' and type(items.ruleReach) == 'function' and not items.ruleReach(bot, on) then
                    return
                end
            end

            if slot and type(BotUseItem) == 'function' then
                if on ~= bot then
                    used = BotUseItem(bot:getID(), xi.inv.INVENTORY, slot, on:getID(), on:getTargID()) == true
                else
                    used = BotUseItem(bot:getID(), xi.inv.INVENTORY, slot) == true
                end
            end

            if used then
                bot:setLocalVar('GAMBIT_ITEM_AT', os.time())
            end
        end)
        bot:setLocalVar('SQUAD_ITEM_USED', used and 1 or 0)
    end,

    -- a Blood Pact rule: the bot's avatar uses the pact when it is the pact's avatar and the pact is ready. Another avatar
    -- out, or none: it calls the pact's avatar (as a squad Summoner borrows one for a rule, squad_summoner.lua), when it may
    -- (its level; with "Spells from scrolls" on, only an avatar it has the pact of; the MP of the summon and the pact; the
    -- pact's own timer: bots_pets.lua Pets.usePact), and the pact goes on the next pass.
    -- (2026-12-11, Gambits on bot bodies D) before, no avatar out made the rule wait for the bot's own call, which never came
    -- with avatar None; a Rage pact only in a fight, as for a mate. The avatar chosen in the Summoner section comes back
    -- after the pact (bots_pets.lua Pets.smnSettle, from BOT_PACT_AT).
    SQUAD_PACT_REQUEST = function(bot, aim, abilityId, ruleIndex)
        local accepted = false
        pcall(function()
            if type(BotAbility) ~= 'function' then
                return
            end

            local S = require('modules/custom/lua/squad_summoner')
            local pets = require('modules/custom/lua/bots_pets')
            -- (2026-12-13) the pact the rule means now: also Burst pact and the Weakness pacts, which no ability id stands for
            -- (a Classic mate chose them, a bot or a mate's body did nothing with such a rule)
            local prefs = pets.smnPrefs(bot)
            local name = S.rulePact(bot, nil, aim, abilityId, pets.avatarHas(bot), prefs and S.AVATARS[prefs.choice] or nil)
            local entry = name and S.PACTS[name] or nil
            if entry == nil then
                return
            end

            local kind = entry[2]
            if kind == 'rage' and pets.astralPact(bot, aim) ~= nil then
                return -- (Astral Flow is on: its pact comes first, Pets.fight; they share the timer)
            end

            if kind == 'rage' and not bot:isEngaged() then
                local leaderId = bot:getLocalVar('GAMBIT_LEADER')
                local leader = leaderId ~= 0 and type(GetPlayerByID) == 'function' and GetPlayerByID(leaderId) or nil
                if leader == nil or not leader:isEngaged() then
                    return
                end
            end

            accepted = pets.usePact(bot, aim, name, ruleIndex or 0)
            -- A live physical weakness rule still wants its avatar while Rage is on recast.
            -- Let Auto see the request even when the pact cannot fire on this pass.
            if abilityId == S.WEAK_IDS.WEAK_PHYSICAL and prefs and prefs.choice == 0 and aim then
                local st = xi.bots and xi.bots.state and xi.bots.state(bot:getID())
                if st then
                    st.smnPhysicalFoe = aim:getID()
                    st.smnPhysicalAvatar = entry[1]
                    st.smnPhysicalUntil = os.time() + S.PENDING_SECONDS
                end
            end
        end)

        bot:setLocalVar('SQUAD_PACT_ACCEPTED', accepted and 1 or 0)
    end,

    -- (Gambits-only plan) a pet command rule (Call, Fight, Heel, Reward, Repair, Release, Maneuver; squad_pet_rule.lua for a
    -- mate): the bot does it with its own pet (bots_pets.lua Pets.command) and answers at once in SQUAD_PET_DONE
    SQUAD_PET_REQUEST = function(bot, command)
        local ok, done = pcall(function()
            return require('modules/custom/lua/bots_pets').command(bot, command)
        end)

        if not ok then
            print(string.format('[gambits] %s: pet command failed: %s', bot:getName(), tostring(done)))
        end

        bot:setLocalVar('SQUAD_PET_DONE', (ok and done == true) and 1 or 0)
    end,
}

-- what the squad's rule builders put the rules into when squad.lua has no spawnRules (an older squad.lua): this bot's engine
function M.target(bot)
    local into = {}
    function into:addGambit(target, condition, action, retry)
        return bot:addGambit(target, condition, action, retry)
    end

    function into:setTrustTPSkillSettings(trigger, select, value)
        bot:setTrustTPSkillSettings(trigger, select, value)
    end

    setmetatable(into, { __index = function()
        return function()
            return 0
        end
    end })

    return into
end

-- A lone bot hunts under its own ID. A party White Mage stays back.
local function soloWhiteMage(bot, leader)
    if
        bot:getID() ~= leader:getID() or
        bot:getMainJob() ~= xi.job.WHM or
        type(BotIsBot) ~= 'function' or not BotIsBot(bot:getID()) or
        bot:getPartySize() > 1
    then
        return false
    end

    local v2 = rawget(xi, 'v2')
    return not (v2 and v2.member and v2.member.heldBy and v2.member.heldBy(bot))
end

-- the player's squad settings for this bot that the rule build reads: a change puts the rules in again
function M.settingsKey(leader, bot)
    local id = M.memberId(bot, leader)
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    R = okR and type(R) == 'table' and R or nil
    local rs = R and tonumber(leader:getCharVar(R.varName(id, bot:getMainJob()))) or 0
    -- (alliances, 2026-12-14) which set it runs (R.choice: the plan's choice, the Stock Alliance set in a formed alliance): an
    -- alliance formed or ended, or a plan loaded, puts its rules in again by itself
    local pick = R and type(R.choice) == 'function' and R.choice(leader, bot, id, bot:getMainJob()) or nil
    local chose = pick and string.format('%d/%d/%s/%s', pick.num, pick.hash, pick.kind, pick.plan and 'p' or '-') or '-'
    local vars = xi.squad.MEMBER_SETTING_VARS or {} -- (squad.lua: the list the rule build reads, kept next to it)
    -- (GAMBIT_REBUILD: !squad reapply / the editor's Apply now for this member)
    local parts = { tostring(rs), chose, tostring(bot:getLocalVar('GAMBIT_REBUILD')) }
    for _, prefix in ipairs(vars) do
        parts[#parts + 1] = tostring(tonumber(leader:getCharVar(prefix .. id)) or 0)
    end

    -- (2026-12-16, plans) a Position, Range or Attack a tactic or an order holds for it now (squad.lua xi.squad.settingNow): its
    -- rules go in again when one starts or ends
    for _, key in ipairs(type(xi.squad.settingNow) == 'function' and { 'pos', 'range', 'autoattack' } or {}) do
        parts[#parts + 1] = tostring(xi.squad.settingNow(leader, bot, key) or '-')
    end

    if soloWhiteMage(bot, leader) then
        parts[#parts + 1] = 'solo'
    end

    return table.concat(parts, ':')
end

-- (2026-12-12, Discord blitz) the Auto-attack setting on a character (BotAutoAttack, bots.cpp; bots only, never a player). A
-- squad mate's character follows it as a Trust does (tuned: what the rule build chose, by its job unless you chose). An
-- invited bot stops its normal attacks only when you chose Off for it.
-- (2026-12-17, the owner) with plans Attack has the values by job, melee, ranged, off: which normal attacks a member does. Weapon
-- skills, abilities and spells are not touched by it. value: 0 by job, 3 Melee, 4 Ranged, 5 Off; 1 and 2 are "on" and "off" of before:
-- on is Melee (a Ranger and a Corsair shot too then: Ranged), off ended the hits alone: Ranged for one whose rules shoot.
-- by job: Ranged for a Ranger and a Corsair, Off for WHM, BLM, BRD and SMN (a hit feeds the monster TP), Melee for the rest
-- -> { mode = 'melee' | 'ranged' | 'off', chosen = the player chose it, rules = its Ranged attack rules count }
M.SHOOTERS  = { [11] = true, [17] = true }
M.NO_SWINGS = { [3] = true, [4] = true, [10] = true, [15] = true }
function M.attackMode(value, jobId, shoots)
    if value == 4 or (value == 1 and M.SHOOTERS[jobId]) or (value == 2 and (shoots or M.SHOOTERS[jobId])) then
        return { mode = 'ranged', chosen = true, rules = true }
    elseif value == 1 or value == 3 then
        return { mode = 'melee', chosen = true, rules = false }
    elseif value == 2 or value == 5 then
        return { mode = 'off', chosen = true, rules = false }
    end

    return { mode = (M.SHOOTERS[jobId] and 'ranged') or (M.NO_SWINGS[jobId] and 'off') or 'melee', chosen = false, rules = true }
end

-- the value in force for this member (a tactic or an order first, then its own setting), or nil for one Attack is not read for here:
-- a player without plans, your own character
function M.attackValue(member, leader)
    if
        leader == nil or
        not (type(BotIsBot) == 'function' and BotIsBot(member:getID())) or
        type(xi.squad.plansOn) ~= 'function' or
        not xi.squad.plansOn(leader)
    then
        return nil
    end

    local now = type(xi.squad.settingNow) == 'function' and xi.squad.settingNow(leader, member, 'autoattack') or nil
    return now or leader:getCharVar('SQUAD_AUTOATK_' .. M.memberId(member, leader))
end

-- does one of its current rules shoot (a Ranged attack row that is on)?
function M.shootsByRule(member)
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    local rows = okR and type(R) == 'table' and type(R.memberRules) == 'table' and R.memberRules[member:getID()] or {}
    for _, rule in ipairs(rows) do
        local action = type(rule) == 'table' and rule.on ~= false and type(rule.action) == 'table' and rule.action[1] or nil
        if action == 'ranged' or action == 'shot' then
            return true
        end
    end

    return false
end

-- can it shoot? Asked as the engine does (range_state.cpp CanUseRangedAttack): what is in the ranged slot decides, the ammunition slot only
-- when that one is empty; a bow and a gun need ammunition, a throwing weapon none. An instrument in the ranged slot shoots nothing,
-- whatever is in the other one. -> nil, or what is missing
function M.shotProblem(member)
    local okR, ranged = pcall(member.getEquipID, member, xi.slot.RANGED)
    local slot = (okR and ranged == 0) and xi.slot.AMMO or xi.slot.RANGED
    local okS, skill = pcall(member.getWeaponSkillType, member, slot)
    if not okS or skill == xi.skill.THROWING then
        return nil
    elseif skill ~= xi.skill.ARCHERY and skill ~= xi.skill.MARKSMANSHIP then
        return 'no ranged weapon'
    end

    local okA, ammo = pcall(member.getEquipID, member, xi.slot.AMMO)
    return (slot == xi.slot.AMMO and 'no ranged weapon') or (okA and ammo == 0 and 'no ammunition') or nil
end

function M.autoAttack(member, leader, tuned)
    if type(rawget(_G, 'BotAutoAttack')) ~= 'function' or not (type(BotIsBot) == 'function' and BotIsBot(member:getID())) then
        return
    end

    local value = M.attackValue(member, leader)
    if value ~= nil then
        local shoots = M.shootsByRule(member)
        local melee = M.attackMode(value, member:getMainJob(), shoots).mode == 'melee'
        if
            value == 0 and not shoots and soloWhiteMage(member, leader) and
            xi.squad.settingNow(leader, member, 'autoattack') == nil
        then
            -- Only the default Stock set. Keep explicit orders and custom sets intact.
            local ok, rules = pcall(require, 'modules/custom/lua/squad_rulesets')
            if ok and type(rules) == 'table' and type(rules.choice) == 'function' then
                local pick = rules.choice(leader, member, M.memberId(member, leader), member:getMainJob())
                melee = pick.kind == 'stock' and pick.num == 0 and not pick.plan
            end
        end

        BotAutoAttack(member:getID(), melee)
        return
    end

    local on = tuned ~= false
    local v2 = rawget(xi, 'v2')
    local card = type(v2) == 'table' and type(v2.member) == 'table' and type(v2.member.cardOf) == 'function' and v2.member.cardOf(member)
    -- (2026-12-16, the plan menu: the same row for a bot player) with plans an invited bot follows Attack as a squadmate's
    -- character does: auto by its job, on, off
    local plansOn = type(xi.squad.plansOn) == 'function' and xi.squad.plansOn(leader)
    if not card and not on and not plansOn then
        -- (2026-12-17: Melee, 3, is on and Ranged and Off, 4 and 5, are off once plans are switched off again)
        local choice = leader:getCharVar('SQUAD_AUTOATK_' .. M.memberId(member, leader))
        on = choice ~= 2 and choice ~= 4 and choice ~= 5
    end

    BotAutoAttack(member:getID(), on)
end

-- (re)build the rules in member's engine: the squad's own rule build with member answering as a squad mate of leader
-- (memberId = its own character id); the job profile alone when squad.lua is older (no spawnRules). Returns true when built.
function M.install(member, leader)
    member:removeAllGambits()
    -- (alliances) the bits of the tactics its old set named are forgotten: the build below notes the new set's
    local okTac, RTac = pcall(require, 'modules/custom/lua/squad_rulesets')
    if okTac and type(RTac) == 'table' and type(RTac.memberBits) == 'table' then
        RTac.memberBits[member:getID()] = nil
        -- (2026-12-14) and its rows are noted anew: the roles it can take follow its rules (M.canRole)
        if type(RTac.memberRules) == 'table' then
            RTac.memberRules[member:getID()] = {}
        end
    end

    member:setTrustTPSkillSettings(ai.tp.ASAP, ai.s.HIGHEST, 0) -- (a weapon skill at 1000 TP, as before, unless the rules say more)
    local ok, err = pcall(function()
        if type(xi.squad.spawnRules) == 'function' then
            local proxy = M.proxy(member, leader)
            local count = 0
            local add = proxy.addGambit
            -- (2026-12-12, the owner: option 1) the items of its "Use item" rules: the Supplies perk keeps them in its bag from
            -- now on (squad_recruit_kit.lua K.wantItems), not only after a rule asked for one once
            local ruleItems = {}
            -- (2026-12-17, plans) Attack: a value the player chose wins over a Ranged attack rule (the plan check names it); by job none
            local value, shots = M.attackValue(member, leader), 0
            local attack = value ~= nil and M.attackMode(value, member:getMainJob(), true) or nil
            proxy.addGambit = function(self, target, condition, action, ...)
                if attack ~= nil and type(action) == 'table' and action[1] == ai.r.RATTACK then
                    if not attack.rules then
                        return nil
                    end

                    shots = shots + 1
                end

                count = count + 1
                -- (the action only: { ai.r.ITEM, ai.s.SPECIFIC, item id }, squad.lua; never a condition)
                if type(action) == 'table' and ai.r.ITEM ~= nil and action[1] == ai.r.ITEM and tonumber(action[3]) then
                    ruleItems[#ruleItems + 1] = tonumber(action[3])
                end

                -- (2026-12-14) your own character: these two do nothing there, so say so (once)
                if type(action) == 'table' and not (type(BotIsBot) == 'function' and BotIsBot(member:getID())) then
                    for kind, text in pairs({ ITEM = 'Use item', PACT = 'Blood Pact' }) do
                        if ai.r[kind] ~= nil and action[1] == ai.r[kind] then
                            pcall(require('modules/custom/lua/player_pets').tell, member, kind,
                                text .. ' rules work for squad mates and bots, not on your own character: those rules are skipped.')
                        end
                    end
                end

                return add(self, target, condition, action, ...)
            end

            xi.squad.spawnRules(proxy)
            -- (2026-12-17, plans) Attack Ranged and no rule that shoots: it shoots after all its rules (they go first, as Barrage does),
            -- every three seconds at most, as the Stock Ranger's row
            if attack ~= nil and shots == 0 and M.attackMode(value, member:getMainJob(), false).mode == 'ranged' then
                proxy:addGambit(ai.t.TARGET, { ai.c.ALWAYS, 0 }, { ai.r.RATTACK, 0, 0 }, 3)
            end

            -- (2026-12-12) "Ranged attack with <ammunition>" rules: custom/v2/ammo.lua puts it on when the engine asks
            local v2 = rawget(xi, 'v2')
            if type(v2) == 'table' and type(rawget(v2, 'ammo')) == 'table' then
                pcall(v2.ammo.listen, member)
            end

            local kit = rawget(xi, 'recruits') and xi.recruits.kit
            if #ruleItems > 0 and type(kit) == 'table' and type(kit.wantItems) == 'function' then
                pcall(kit.wantItems, member, ruleItems)
            end
            -- (roadmap M4) the combat distance the build chose, as a squad mate's TRUST_DISTANCE (+100 so a negative movement
            -- type fits; 0 = none chosen): bots_party.lua places the bot by it
            local dist = proxy.tuning.mobMods[xi.mobMod.TRUST_DISTANCE]
            member:setLocalVar('GAMBIT_DIST', dist ~= nil and dist + 100 or 0)
            M.autoAttack(member, leader, proxy.tuning.autoAttack)
            if member:getLocalVar('GAMBIT_TRACE') ~= 0 then
                print(string.format('[gambits] %s: %d rules put in (job %d, level %d)', member:getName(), count, member:getMainJob(), member:getMainLvl()))
            end

            -- (2026-12-10, Discord blitz) its preferred weapon skills, as a mate gets them when called (squad_ws_pref.lua;
            -- stored on the leader under the member's id). Put on the character itself, not the proxy. Only the list: the old
            -- squad_ws settings (skillchain roles) are not read for engine-run bots (#72).
            local okP, P = pcall(require, 'modules/custom/lua/squad_ws_pref')
            if okP and type(P) == 'table' and type(rawget(_G, 'SquadPreferWeaponSkillsChar')) == 'function' then
                P.apply(leader, member, M.memberId(member, leader), member:getMainJob())
            end

            return
        end

        xi.squad.profileFor(member:getMainJob(), member:getMainLvl(), member:getSubJob(), member:getSubLvl(), M.target(member))
    end)

    if not ok then
        print(string.format('[gambits] rules for %s failed: %s', member:getName(), tostring(err)))
    end

    -- (alliances) which tactics are on for the new rules, the plan's watchlists, and the sleep rows' report. (2026-12-14) Not
    -- with alliances switched off (xi.squad.alliancesOn): no ALLY_ var is written and no listener put on the member
    if xi.squad.alliancesOn() then
        local okAlly, errAlly = pcall(M.allyApply, member, leader)
        if not okAlly then
            print(string.format('[gambits] alliance settings for %s failed: %s', member:getName(), tostring(errAlly)))
        end
    end

    return ok
end

-----------------------------------
-- Alliances (2026-12-13; xi.alliance, modules/custom/lua/alliance.lua; the engine side is map/ai/helpers/squad_alliance.h)
--
-- A rule's tactics gate is two masks over the tactics its Rule Set names (squad_rulesets.lua R.tacticBits: bit numbers in
-- the order the set first names them, noted per member while its rules are built). Which tactics are on is the alliance's
-- state, by name; this file turns the names into the member's own bits and writes ALLY_TACTICS, whenever the rules are
-- built again and whenever a tactic is called. The plan's watchlists reach the engine as one local var per name:
-- "ALLY_WL_<hash of the watchlist's name>_<hash of the move's, spell's or ability's name>" (R.nameHash).
-----------------------------------
M.watchVars = M.watchVars or {} -- [member id] = { [local var] = true }: the watchlist vars written on it

-- the tactics on for this member, as the bits of its Rule Set's names (the built-in one, alliance, too)
function M.writeTactics(member)
    local ally = rawget(xi, 'alliance')
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    local bits = okR and type(R) == 'table' and type(R.memberBits) == 'table' and R.memberBits[member:getID()] or nil
    local mask = 0
    if bits ~= nil and type(ally) == 'table' and type(ally.tacticsOf) == 'function' then
        for name in pairs(ally.tacticsOf(member) or {}) do
            if bits[name] ~= nil then
                mask = mask + 2 ^ bits[name]
            end
        end
    end

    member:setLocalVar('ALLY_TACTICS', mask)
    return mask
end

-- the watchlists of the controller's working plan, on this member
function M.writeWatchlists(member, controller)
    local ally = rawget(xi, 'alliance')
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    local record = type(ally) == 'table' and type(ally.record) == 'function' and controller ~= nil and ally.record(controller) or nil
    local lists = record ~= nil and type(record.plan) == 'table' and type(record.plan.watchlists) == 'table' and record.plan.watchlists or {}
    local wanted = {}
    if okR and type(R) == 'table' then
        for listName, names in pairs(lists) do
            local listHash = R.nameHash(R.plainName(listName))
            for _, name in ipairs(type(names) == 'table' and names or {}) do
                local nameHash = R.nameHash(R.plainName(name))
                if listHash ~= nil and nameHash ~= nil then
                    wanted[string.format('ALLY_WL_%d_%d', listHash, nameHash)] = true
                end
            end
        end
    end

    local id = member:getID()
    for var in pairs(M.watchVars[id] or {}) do
        if not wanted[var] then
            member:setLocalVar(var, 0)
        end
    end

    for var in pairs(wanted) do
        member:setLocalVar(var, 1)
    end

    M.watchVars[id] = next(wanted) ~= nil and wanted or nil
end

-- does this member's Rule Set name the tactic in a gate? (xi.alliance.tacticUsed: "/p tactic air" answers "no rule uses air")
function M.usesTactic(member, name)
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    local bits = okR and type(R) == 'table' and type(R.memberBits) == 'table' and R.memberBits[member:getID()] or nil
    return bits ~= nil and bits[string.lower(tostring(name))] ~= nil
end

-- (2026-12-15) how many rows of this member's rules name the tactic: in play only while it is on, and not in play while it
-- is on (the Squads menu's Tactics view: "used by 6 rows on 3 members"). nil when its rules were not noted here
function M.tacticRows(member, name)
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    local rows = okR and type(R) == 'table' and type(R.memberRules) == 'table' and R.memberRules[member:getID()] or nil
    if rows == nil then
        return nil
    end

    local key = string.lower(tostring(name))
    local counts = { tactics = 0, notTactics = 0 }
    for _, rule in ipairs(rows) do
        for field in pairs(counts) do
            for _, named in ipairs(type(rule) == 'table' and type(rule[field]) == 'table' and rule[field] or {}) do
                if string.lower(tostring(named)) == key then
                    counts[field] = counts[field] + 1
                end
            end
        end
    end

    return counts.tactics, counts.notTactics
end

-- (2026-12-14, the owner: roles follow the rows) can this member take the raid role (alliance.lua A.AUTO: sleepers, stunners,
-- raisers) by its current rules: a row of one of the role's spells, spell families or abilities (a Raise row: any rule on a
-- fallen member)? nil when its rules were not noted (it was not built here). given: other rows to ask instead (fix 10: a
-- Stock Alliance set, alliance.lua A.noRuleLines)
function M.canRole(member, role, auto, given)
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    local rows = okR and type(R) == 'table' and type(R.memberRules) == 'table' and R.memberRules[member:getID()] or nil
    if given ~= nil then
        rows = given
    end

    if rows == nil or type(auto) ~= 'table' then
        return nil
    end

    local names = {}
    for _, key in ipairs({ 'spells', 'families', 'abilities' }) do
        for _, name in ipairs(auto[key] or {}) do
            names[string.format('%s:%s', key, name)] = true
        end
    end

    local kinds = { spell = 'spells', family = 'families', ja = 'abilities' }
    for _, rule in ipairs(rows) do
        local action = type(rule) == 'table' and rule.on ~= false and type(rule.action) == 'table' and rule.action or nil
        local key = action ~= nil and kinds[action[1]] ~= nil and string.format('%s:%s', kinds[action[1]], tostring(action[2])) or ''
        if names[key] then
            return true
        end

        if action ~= nil and role == 'raisers' and rule.target == 'PARTY_FALLEN' then
            return true
        end
    end

    return false
end

-- (2026-12-17, the owner: nothing blocks a hate rule, the check warns) the hate rows of this member's current rules: -> { any = it has
-- one, loose = the action of the first that asks neither for a tank nor who the main tank is on, turns = that of the first that does
-- not ask who the main tank is on }, nil when its rules are not known
M.HATE_ACTIONS = { PROVOKE = 'Provoke', SHIELD_BASH = 'Shield Bash', ANIMATED_FLOURISH = 'Animated Flourish', FLASH = 'Flash' }
M.HATE_ASKS    = { IN_ROLE_TANK = true, NOT_PT_HAS_TANK = true, MAIN_TANK_NOT_ON = true }
-- (2026-12-17, soak) a row that waits for the enemy's spell or move with an action that interrupts it is there to stop it, not to take the
-- monster (the Shield Bash on a casting enemy of the Paladin sets): nobody needs to be told about it. (review) Only Shield Bash of
-- the hate actions interrupts; and only when the row cannot run for anything else (joined by "or" with another condition it can)
M.INTERRUPTS   = { SHIELD_BASH = true }
M.STOPS_ENEMY  = { CASTING_MA = true, CASTING_MA_AOE = true, CASTING_DEBUFF = true, CASTING_ELEMENT_MA = true, CAST_ELE_MA_SELF = true, READYING_WS = true,
                   READYING_MS = true, READYING_MS_AOE = true, READYING_JA = true }
function M.onlyInterrupts(R, rule, action)
    if not M.INTERRUPTS[action] then
        return false
    end

    for _, group in ipairs(R.condGroups(R.condList(rule))) do
        local all = #group > 0
        for _, cond in ipairs(group) do
            local enemy = type(cond) == 'table' and (cond.of == nil or cond.of == 'TARGET' or cond.of == 'ENEMY')
            all = all and enemy and M.STOPS_ENEMY[cond[1]] == true
        end

        if all then
            return true
        end
    end

    return false
end

function M.hateRows(member)
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    local rows = okR and type(R) == 'table' and type(R.memberRules) == 'table' and R.memberRules[member:getID()] or nil
    if rows == nil then
        return nil
    end

    local out = { any = false, loose = nil }
    for _, rule in ipairs(rows) do
        local action = type(rule) == 'table' and rule.on ~= false and type(rule.action) == 'table' and rule.action or {}
        local name = M.HATE_ACTIONS[action[2] or '']
        if name ~= nil then
            local stops = M.onlyInterrupts(R, rule, action[2])
            local asks, asksMain = stops, stops
            for _, cond in ipairs(R.condList(rule)) do
                asks = asks or (type(cond) == 'table' and M.HATE_ASKS[cond[1]] == true)
                asksMain = asksMain or (type(cond) == 'table' and cond[1] == 'MAIN_TANK_NOT_ON')
            end

            out.any = true
            out.turns = out.turns or (not asksMain and name or nil)
            out.loose = out.loose or (not asks and name or nil)
        end
    end

    return out
end

-- (fix 11, regression 4) the rows of the set this member is given now (R.choice: the plan in use first, then its own choice,
-- then the built-in set), read from the store, not from the rules it runs: right after "plan load" those are still the
-- rules from before (they are built anew on its next pass). nil when the set cannot be read.
function M.chosenRules(member, controller)
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    if not okR or type(R) ~= 'table' or type(R.choice) ~= 'function' then
        return nil
    end

    local jobId = member:getMainJob()
    local pick = R.choice(controller, member, M.memberId(member, controller), jobId)
    local set = R.findChosen(pick.num, pick.hash, jobId, nil, true)
    if set == nil then
        set = R.stockSet(jobId, pick.kind)
    end

    return set ~= nil and set.rules or nil
end

-- everything above for one member whose rules were just built, and this file's listeners on the alliance (once)
function M.allyApply(member, leader)
    local ally = rawget(xi, 'alliance')
    if
        type(ally) == 'table' and
        type(ally.listen) == 'function' and
        M.listensTo ~= ally
    then
        M.listensTo = ally
        ally.tacticChecker = M.usesTactic
        -- (2026-12-15) and how many of its rows name a tactic (alliance_plans.lua, the panel's altu line)
        ally.tacticRows = M.tacticRows
        -- (the built-in tactic alliance: alliance.lua writes the member's state, then this its bits)
        ally.tacticWriter = M.writeTactics
        -- (and the raid roles read from rules: a sleeper is a member with a sleep row, A.ableTo)
        ally.roleChecker = M.canRole
        ally.tellNoSleep = M.tellNoSleep
        ally.attackNow = M.attackNow -- (the plan check: Attack against the rules and the weapon)
        ally.hateRows = M.hateRows -- (the plan check: who takes hate without being a tank, and a tank that cannot)
        -- (fix 11) and the rows of the set a member is given, for the lines after "plan load" (alliance.lua A.noRuleLines)
        ally.chosenRules = M.chosenRules
        -- a tactic was called (or the calls were reset, or the alliance ended): the members it reached get their bits anew
        local onTactics = function(controller, members)
            for _, m in ipairs(members or ally.all(controller)) do
                M.writeTactics(m)
            end
        end

        ally.listen('tactics', onTactics, 'gambits_member')
        -- a member came out or was registered: its tactics (a default set before it came) and the watchlists
        local onMember = function(controller, members, detail)
            if detail == 'left' then
                for _, m in ipairs(members or {}) do
                    M.watchVars[m:getID()] = nil
                end

                return
            end

            for _, m in ipairs(members or {}) do
                M.writeTactics(m)
                M.writeWatchlists(m, controller)
            end
        end

        ally.listen('member', onMember, 'gambits_member')
        -- a watchlist changed, or another plan was loaded
        local onLists = function(controller)
            for _, m in ipairs(ally.all(controller)) do
                M.writeWatchlists(m, controller)
            end
        end

        ally.listen('watchlist', onLists, 'gambits_member')
        ally.listen('plan', onLists, 'gambits_member')
    end

    M.writeTactics(member)
    if type(ally) == 'table' and type(ally.readRolesAgain) == 'function' then
        ally.readRolesAgain(member) -- (its rows changed: the roles read from them are read again at the next tick)
    end

    local controller = type(ally) == 'table' and type(ally.controllerOf) == 'function' and ally.controllerOf(member) or leader
    M.writeWatchlists(member, controller)

    -- a finished sleep cast on an immune monster is said (M.sleepResult)
    if type(BotIsBot) == 'function' and BotIsBot(member:getID()) then
        member:removeListener('ALLY_MAGIC_USE')
        member:addListener('MAGIC_USE', 'ALLY_MAGIC_USE', function(bot, target, spell, action)
            M.sleepResult(bot, target, spell)
        end)
    end
end

-- (2026-12-17, the owner: keep trying) A sleep row leaves an add alone only when the game says the add is immune to that kind of
-- sleep (dark: Sleep, Sleepga; light: Repose, the Lullabies), or when it can never land: its immunity flag, the same one that
-- makes a cast answer "completely resists" (scripts/data/status_effect_tables.lua isTargetImmune), or a resistance rank of 11 or
-- more, less what an immunobreak took off (scripts/combat/basic/magic_hit_rate.lua; skeletons). The engine asks the same before
-- the cast (gambits_container.cpp SleepNeverLands) and M.tellNoSleep says it. A cast that failed counts nothing. A finished cast
-- (MAGIC_USE) on such a monster is said too: the player's own "keep asleep <t>", or a member's older rule, may still cast it
M.SLEEP_NEVER_RANK  = 11
function M.sleepNeverLands(target, kind)
    if target:hasImmunity(kind == 'DARK' and xi.immunity.DARK_SLEEP or xi.immunity.LIGHT_SLEEP) then
        return true
    end

    local rank = target:getMod(kind == 'DARK' and xi.mod.DARK_SLEEP_RES_RANK or xi.mod.LIGHT_SLEEP_RES_RANK)
    return rank - target:getMod(xi.mod.SLEEP_IMMUNOBREAK) >= M.SLEEP_NEVER_RANK
end

-- said once for each kind of monster (its name) and of sleep to the player who leads the member, until the server starts again
M.SLEEP_TOLD = {}
function M.sayNoSleep(member, target, kind)
    local said = target:getLocalVar('ALLY_NOSLEEP_SAID')
    local bitOf = M.SLEEP_SAID_BIT[kind]
    if math.floor(said / bitOf) % 2 ~= 0 then
        return
    end

    target:setLocalVar('ALLY_NOSLEEP_SAID', said + bitOf)
    local ally = rawget(xi, 'alliance')
    if type(ally) ~= 'table' or type(ally.say) ~= 'function' then
        return
    end

    local leader = type(ally.controllerOf) == 'function' and ally.controllerOf(member) or nil
    local name = string.gsub(target:getPacketName(), '_', ' ')
    local key = string.format('%d:%s:%s', leader ~= nil and leader:getID() or 0, name, kind)
    if not M.SLEEP_TOLD[key] then
        M.SLEEP_TOLD[key] = true
        ally.say(member, string.format(M.SLEEP_LINE[kind], name))
    end
end

-- (bots.lua think) its sleep rule left a monster alone (GAMBIT_NOSLEEP, written by the engine: the targid x 2, and 1 for light)
function M.tellNoSleep(member)
    local noted = member:getLocalVar('GAMBIT_NOSLEEP')
    member:setLocalVar('GAMBIT_NOSLEEP', 0)
    local target = noted ~= 0 and xi.bots.mobByTargid(member, math.floor(noted / 2)) or nil
    if target ~= nil and target:isAlive() then
        M.sayNoSleep(member, target, noted % 2 == 0 and 'DARK' or 'LIGHT')
    end
end

M.SLEEP_SAID_BIT    = { DARK = 1, LIGHT = 2 }
M.SLEEP_LINE        = { DARK = 'The %s is immune to Sleep', LIGHT = 'The %s is immune to Repose and Lullaby' }

-- spell id -> 'DARK' | 'LIGHT' (built at the first sleep cast: xi.magic is loaded by then)
function M.sleepKinds()
    if M.SLEEP_KINDS == nil then
        local s = xi.magic.spell
        M.SLEEP_KINDS = {
            [s.SLEEP] = 'DARK', [s.SLEEP_II] = 'DARK', [s.SLEEPGA] = 'DARK', [s.SLEEPGA_II] = 'DARK',
            [s.REPOSE] = 'LIGHT', [s.FOE_LULLABY] = 'LIGHT', [s.FOE_LULLABY_II] = 'LIGHT', [s.HORDE_LULLABY] = 'LIGHT',
            [s.HORDE_LULLABY_II] = 'LIGHT',
        }
    end

    return M.SLEEP_KINDS
end

-- -> 'landed' | 'failed' (it tries again) | 'immune' | nil (not a sleep on a monster, or no group that uses sleep rules)
function M.sleepResult(member, target, spell)
    if spell == nil or target == nil or member == nil then
        return nil
    end

    local kind = M.sleepKinds()[spell:getID()]
    if kind == nil or not target:isMob() or not target:isAlive() then
        return nil
    end

    if member:getLocalVar('ALLY_PARTY') == 0 and member:getLocalVar('ALLY_SLEEP') == 0 then
        return nil
    end

    if
        target:hasStatusEffect(xi.effect.SLEEP_I) or
        target:hasStatusEffect(xi.effect.SLEEP_II) or
        target:hasStatusEffect(xi.effect.LULLABY)
    then
        return 'landed'
    elseif not M.sleepNeverLands(target, kind) then
        return 'failed'
    end

    M.sayNoSleep(member, target, kind)
    return 'immune'
end

-- (2026-12-17, the plan check) -> what Attack means for this member now: M.attackMode's table, value = the number kept, rule = it has a Ranged
-- attack rule, missing = why it cannot shoot; nil when Attack is not read for it
function M.attackNow(member, leader)
    local value = M.attackValue(member, leader)
    if value == nil then
        return nil
    end

    local rule = M.shootsByRule(member)
    local out = M.attackMode(value, member:getMainJob(), rule)
    out.value, out.rule, out.missing = value, rule, M.shotProblem(member)
    return out
end

-- (Squadmates V2, 2026-12-11, parity P2/P3) the mate-bodies in the player's party that play one of its squad mates' cards
-- (its own cards only): { { entity = bot, mateId = card id }, ... }
function M.mateBodies(player)
    local out = {}
    local v2 = rawget(xi, 'v2')
    if type(v2) ~= 'table' or type(v2.member) ~= 'table' or type(v2.member.cardOf) ~= 'function' then
        return out
    end

    for _, m in pairs(xi.squad.partyWalk(player)) do -- (alliances: its squad mates in the other parties too)
        if m:getID() ~= player:getID() and BotIsBot and BotIsBot(m:getID()) then
            local mateId, ownerId = v2.member.cardOf(m)
            if mateId and ownerId == player:getID() then
                out[#out + 1] = { entity = m, mateId = mateId }
            end
        end
    end

    return out
end

-- Apply a slot or all V2 cards immediately. Once handled, stop here so the legacy
-- per-Trust handler cannot disrupt the party or report that nobody is out.
function M.reapplyBodies(player, arg)
    local all = arg == nil or arg == '' or string.lower(tostring(arg)) == 'all'
    local slot = tonumber(arg or '')
    if not all and (slot == nil or slot >= xi.squad.MEMBER_SLOT_ME) then
        return false, 0
    end

    local mateId = nil
    if not all then
        for _, m in ipairs((GetSquad and GetSquad(player:getID())) or {}) do
            if m.slot == slot then
                mateId = m.id
            end
        end

        if mateId == nil then
            return false, 0
        end
    end

    -- (2026-12-18, Discord tealeah "Apply Not Working for Squad Mate") a job change on its card is looked at now as well: the
    -- rules were built again for the job it was still on, and "Apply needed" stayed
    local mates = {}
    for _, m in ipairs((GetSquad and GetSquad(player:getID())) or {}) do
        mates[m.id] = m
    end

    local recruits = rawget(xi, 'recruits')
    local names = {}
    for _, b in ipairs(M.mateBodies(player)) do
        if all or b.mateId == mateId then
            b.entity:setLocalVar('GAMBIT_REBUILD', b.entity:getLocalVar('GAMBIT_REBUILD') + 1)
            names[#names + 1] = b.entity:getName()
            if mates[b.mateId] ~= nil and type(recruits) == 'table' and type(recruits.lookNow) == 'function' then
                pcall(recruits.lookNow, player, mates[b.mateId])
            end
        end
    end

    if #names == 0 then
        return false, 0
    end

    player:printToPlayer(string.format('[Squad] %s take%s %s new settings now.', table.concat(names, ', '), #names == 1 and 's' or '',
        #names == 1 and 'its' or 'their'), xi.msg.channel.SYSTEM_3)
    return true, #names
end

return M
