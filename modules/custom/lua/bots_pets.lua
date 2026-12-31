-----------------------------------
-- FFXI Offline: bot players - pets. Used by bots.lua and bots_hunt.lua (not listed in init.txt).
--
-- A bot on a pet job has its pet out when it fights, in the field (never in town):
--   Dragoon       its wyvern
--   Beastmaster   a jug pet for its level (pets_data.lua); the pet is tended when it is hurt (as Reward does)
--   Summoner      an avatar for its level; it uses a Blood Pact: Rage when it can (the real ability: MP and
--                 the Blood Pact timer apply), and the avatar is released while the bot rests (it costs MP)
--   Puppetmaster  its automaton (the Harlequin head and frame, as the job quest gives)
-- A bot loses its pet when it changes area (it has no game window to carry it over): it calls it again at camp.
-----------------------------------
local Pets = {}

local BST, DRG, SMN, PUP = 9, 14, 15, 18
local RETRY      = 45    -- seconds between two tries to call a pet
local BP_EVERY   = 20    -- seconds between two Blood Pact tries (the server's own timer decides)
local TEND_EVERY = 90    -- seconds between two times a Beastmaster tends its pet
local SUMMON_MPP = 50    -- a Summoner needs this much MP (%) to call its avatar

local okData, data = pcall(require, 'modules/custom/lua/pets_data')
if not okData or type(data) ~= 'table' then
    print('[bots] pets are off: pets_data.lua could not be loaded: ' .. tostring(data))
    data = nil
end

local function now()
    return os.time()
end

local function petOf(bot)
    local ok, pet = pcall(function()
        return bot:getPet()
    end)
    return ok and pet or nil
end

function Pets.hasPetJob(bot)
    local job = bot:getMainJob()
    return job == BST or job == DRG or job == SMN or job == PUP
end

-- A Puppetmaster's automaton: a random frame and head, chosen once per bot and kept ([Bot]Puppet), the way a
-- player settles on a build. Bots unlock the job without doing the quest, so the parts are unlocked here.
local FRAMES = { 'HARLEQUIN', 'VALOREDGE', 'SHARPSHOT', 'STORMWAKER' }
local HEADS  = { 'HARLEQUIN', 'VALOREDGE', 'SHARPSHOT', 'STORMWAKER', 'SOULSOOTHER', 'SPIRITREAVER' }

-- its attachments, by frame (item ids from sql/item_puppet.sql; names in item_basic aren't unique, so ids):
-- what a player of that build would fit first. The game refuses ones the head and frame have no element room for.
local ATTACH = {
    VALOREDGE  = { 8449, 8545, 8451, 8450, 8453, 8546, 8577, 8454, 8641, 8609, 8610, 8643 },            -- tank
    HARLEQUIN  = { 8449, 8450, 8451, 8453, 8513, 8514, 8577, 8641, 8673, 8545, 8546, 8456 },            -- all-round
    SHARPSHOT  = { 8514, 8450, 8451, 8453, 8513, 8577, 8641, 8517, 8673, 8456, 8528, 8519 },            -- ranged
    STORMWAKER = { 8482, 8481, 8485, 8673, 8641, 8609, 8675, 8483, 8497, 8643, 8610, 8486 },            -- magic
}
local attachedKey = {}

-- how many it wants fitted by now: a couple at the start, all twelve by the 70s
local function attachCount(level)
    return math.min(12, 2 + math.floor(level / 7))
end

local function pupLevel(bot)
    return bot:getMainJob() == xi.job.PUP and bot:getMainLvl() or bot:getSubLvl()
end

local function frameOf(bot)
    local build = bot:getCharVar('[Bot]Puppet')
    return FRAMES[math.floor(build / 10)] or 'HARLEQUIN'
end

-- the attachments of its list that it owns, in its order
local function owned(bot, frame)
    local out = {}
    for _, id in ipairs(ATTACH[frame] or ATTACH.HARLEQUIN) do
        if bot:hasAttachment(id) then
            out[#out + 1] = id
        end
    end

    return out
end

-- the launcher's "spells from scrolls" switch also covers attachments: on = a Puppetmaster buys them (buyAttachments,
-- in town); off = it gets the ones for its level by itself, more as it levels
local function mustBuy()
    return xi.bots and xi.bots.scrollsOn and xi.bots.scrollsOn() or false
end

-- fits what it owns (BotSetAttachments, bots.cpp), up to its count for its level; again only when that changes
local function fitAttachments(bot, frame)
    if not BotSetAttachments then
        return
    end

    if not mustBuy() then
        local list, n = ATTACH[frame] or ATTACH.HARLEQUIN, attachCount(pupLevel(bot))
        for i = 1, math.min(n, #list) do
            if not bot:hasAttachment(list[i]) then
                bot:unlockAttachment(list[i])
            end
        end
    end

    local have = owned(bot, frame)
    local key = frame .. ':' .. attachCount(pupLevel(bot)) .. ':' .. #have
    if attachedKey[bot:getID()] == key then
        return
    end

    attachedKey[bot:getID()] = key
    BotSetAttachments(bot:getID(), have, attachCount(pupLevel(bot)))
end

-- (spells from scrolls on) in town now and then: a Summoner goes and fights for an avatar pact it doesn't have yet,
-- the way a player does the avatar fights (about 1 in 4 visits once it is ready; the elementals from 20, Fenrir from
-- 60). Off, it has every avatar for its level. Returns the avatar's name when it won one.
function Pets.avatarFights(bot)
    if not (xi.bots and xi.bots.scrollsOn and xi.bots.scrollsOn()) or bot:getMainJob() ~= SMN or not data or not data.PACT_FIGHTS then
        return nil
    end

    if math.random() > 0.25 or not (xi.magic and type(xi.magic.spell) == 'table') then
        return nil
    end

    for _, fight in ipairs(data.PACT_FIGHTS) do
        local sid = xi.magic.spell[fight[1]]
        local cop = fight[1] ~= 'DIABOLOS' or not (xi.settings and xi.settings.main and xi.settings.main.ENABLE_COP == 0)
        if sid and cop and bot:getMainLvl() >= fight[2] and not bot:hasSpell(sid) then
            bot:addSpell(sid, { silentLog = true })
            return fight[1]:sub(1, 1) .. fight[1]:sub(2):lower()
        end
    end

    return nil
end

-- (switch on) in town now and then (with its gear shopping, bots.lua): a Puppetmaster buys the next attachments on its list it
-- doesn't own yet, up to its count for its level, when it can spare the gil (about the shop price; keeps half its
-- gil). They are fitted the next time it calls its automaton. Returns how many it bought.
function Pets.buyAttachments(bot)
    if not mustBuy() or (bot:getMainJob() ~= xi.job.PUP and bot:getSubJob() ~= xi.job.PUP) then
        return 0
    end

    local frame = frameOf(bot)
    local want = attachCount(pupLevel(bot)) - #owned(bot, frame)
    local bought = 0
    for _, id in ipairs(ATTACH[frame] or ATTACH.HARLEQUIN) do
        if bought >= math.min(want, 2) then
            break
        end

        if not bot:hasAttachment(id) then
            local okP, price = pcall(function()
                return GetItemByID(id):getBasePrice()
            end)
            price = (okP and tonumber(price) and price > 0) and price or 1500
            if bot:getGil() < price * 2 then
                break -- (saves up for this one before the next)
            end

            bot:delGil(price)
            bot:unlockAttachment(id)
            bought = bought + 1
        end
    end

    return bought
end

-- the owner and the puppet setup of the squad mate this character is (squad_recruit_kit.lua K.puppet), or nil
local function squadPuppet(bot)
    local kit = xi.recruits and xi.recruits.kit or nil
    if kit == nil or kit.puppet == nil then
        return nil
    end

    return kit.puppet(bot)
end

-- true for a squad mate's Puppetmaster whose owner has the automatons switched off (!squad puppet off): none is called, and
-- one that is out goes away (bots_party.lua P.upkeep)
function Pets.automatonOff(bot)
    if bot:getMainJob() ~= xi.job.PUP then
        return false
    end

    local owner = squadPuppet(bot)
    return owner ~= nil and not SQUAD_PUPPET.rules(owner).on
end

local function automatonReady(bot)
    return pcall(function()
        if bot:getAutomatonName() == '' then
            -- (2026-12-26) 288 is Mk.IV (data/pets.yaml, the automaton names; the xi.petName list went with the pet tables)
            bot:setPetName(xi.petType.AUTOMATON, 288)
        end

        -- (unified gambits) an animator in the ranged slot: the game refuses a maneuver without one (automaton.lua
        -- onManeuverCheck). The job quest gives a player its Animator; a bot unlocks the job without the quest, so it is given
        -- one, once ([Bot]Animator: a bot that sells it gets no second one), and wears it whenever the slot has no animator
        -- (sub skill 10 / 11; the fishing rod comes off for it)
        local subSkill = bot:getWeaponSubSkillType(xi.slot.RANGED)
        if subSkill ~= 10 and subSkill ~= 11 then
            if
                not bot:hasItem(xi.item.ANIMATOR, xi.inv.INVENTORY) and
                bot:getCharVar('[Bot]Animator') == 0
            then
                bot:setCharVar('[Bot]Animator', 1)
                bot:addItem(xi.item.ANIMATOR)
            end

            if bot:hasItem(xi.item.ANIMATOR, xi.inv.INVENTORY) then
                bot:equipItem(xi.item.ANIMATOR, xi.inv.INVENTORY, xi.slot.RANGED)
            end
        end

        -- (2026-12-10, recruits) an enlisted squad mate's automaton is the squad setup of that mate (frame, head and
        -- attachments: squad_recruit_kit.lua asks squad_puppet.lua), not a bot's own build
        if xi.recruits and xi.recruits.kit and xi.recruits.kit.automaton and xi.recruits.kit.automaton(bot) then
            return
        end

        local build = bot:getCharVar('[Bot]Puppet')
        if build == 0 then
            build = math.random(1, #FRAMES) * 10 + math.random(1, #HEADS)
            bot:setCharVar('[Bot]Puppet', build)
        end

        local frame = FRAMES[math.floor(build / 10)] or 'HARLEQUIN'
        local head = HEADS[build % 10] or 'HARLEQUIN'
        for _, item in ipairs({ frame .. '_FRAME', head .. '_HEAD' }) do
            if xi.item[item] and not bot:hasAttachment(xi.item[item]) then
                bot:unlockAttachment(xi.item[item])
            end
        end

        if bot:getAutomatonFrame() ~= xi.automaton.frame[frame] then
            bot:setAutomatonFrame(xi.automaton.frame[frame])
        end

        if bot:getAutomatonHead() ~= xi.automaton.head[head] then
            bot:setAutomatonHead(xi.automaton.head[head])
        end

        fitAttachments(bot, frame)
    end)
end

-- (Gambits-only plan, unified gambits) which avatar a Summoner bot calls: the one a rule names, else the one the enemy is
-- weakest to, else one for its level: the squad Summoner's own choice (squad_summoner.lua S.allowed, S.bestFor), so a bot
-- and a mate on the same Rule Set call the same avatar. Returns the pet id and the avatar's name, or nil.
-- (spells from scrolls on) has(name): the bot won the pact with that avatar; nil = every avatar its level allows (the same
-- shape as the squad's xi.squad.avatarHas)
local function avatarHas(bot)
    if
        xi.bots and
        xi.bots.scrollsOn and
        xi.bots.scrollsOn(bot) and -- (2026-12-14: a squad mate's own player's rule)
        xi.magic and
        type(xi.magic.spell) == 'table'
    then
        return function(name)
            local sid = xi.magic.spell[name]
            return sid ~= nil and bot:hasSpell(sid)
        end
    end

    return nil
end
Pets.avatarHas = avatarHas -- (gambits_member.lua: the avatars a Blood Pact rule may take)

local function avatarOrder(bot, S)
    local index = bot:getLocalVar('SMN_ORDER')
    if
        S.AVATARS[index] and
        now() < bot:getLocalVar('SMN_MANUAL_UNTIL') and
        bot:getLocalVar('SMN_ORDER_LEADER') == bot:getLocalVar('GAMBIT_LEADER')
    then
        return index
    end

    return nil
end

-- (Squadmates V2, 2026-12-11, "Gambits on bot bodies" A) the Summoner section of Gambits for a Summoner bot: what its player
-- chose for it in that section (squad_summoner.lua, char vars on the player under the bot's settings id, which is the card's
-- id for a squad mate's body: SQUAD_AVATAR_<id>, SQUAD_SMN_<id>). Read here, so a body plays its card's Summoner section:
--   avatar        0 Auto (the enemy's weakness), 1-8 and 11 that avatar, 9 keep the one out, 10 None (one only for a pact)
--   normal attacks off: the avatar is not sent at the enemy (its Blood Pacts still go)
--   between pulls  1 release, 2 release when its MP is under half, 0 keep it out
-- A Rule Set's Blood Pact rule may borrow another avatar (as for a mate: the rule is the permission); a fixed avatar comes
-- back afterwards. A bot nobody chose anything for reads the defaults (Auto, attacks on, keep it), as it played before.
-- Returns { S = squad_summoner, choice = n, settings = t } or nil (not a Summoner, no player leading it).
function Pets.smnPrefs(bot)
    if bot:getMainJob() ~= SMN then
        return nil
    end

    local okS, S = pcall(require, 'modules/custom/lua/squad_summoner')
    if not okS or type(S) ~= 'table' or type(S.getSettings) ~= 'function' then
        return nil
    end

    local leaderId = bot:getLocalVar('GAMBIT_LEADER')
    if leaderId == 0 or leaderId == bot:getID() or (type(BotIsBot) == 'function' and BotIsBot(leaderId)) then
        return nil
    end

    local leader = type(GetPlayerByID) == 'function' and GetPlayerByID(leaderId) or nil
    if leader == nil then
        return nil
    end

    local id = bot:getID()
    local v2 = rawget(xi, 'v2')
    if type(v2) == 'table' and type(v2.member) == 'table' and type(v2.member.settingsId) == 'function' then
        id = v2.member.settingsId(bot, leader)
    end

    local choice = avatarOrder(bot, S) or tonumber(leader:getCharVar(S.choiceVar(id))) or 0
    return { S = S, choice = choice, settings = S.getSettings(leader, id) }
end

-- the avatar out now (its name: 'GARUDA'), or nil
local function avatarOut(bot)
    local pet = petOf(bot)
    if pet == nil then
        return nil
    end

    local ok, name = pcall(function()
        return string.upper(pet:getName())
    end)

    return ok and name or nil
end

-- (2026-12-21) the game takes no pet here (a town): a player cannot call one either. Every pet job
local function petZone(bot)
    local ok, allowed = pcall(function()
        return bot:canUseMisc(xi.zoneMisc.PET)
    end)

    return not ok or allowed ~= false
end

local function seated(bot)
    local ok, sits = pcall(function()
        return bot:getAnimation() == xi.animation.HEALING
    end)

    return ok and sits == true
end

-- (2026-12-21, the owner: a Blood Pact rule never went with Rest between fights at 100) up from its rest for a pact, as the engine
-- stands a member up for a spell (gambit_char_controller.cpp StandUpIfWaking). Asked only when everything else allows the pact:
-- one that cannot go leaves it seated. false: not up yet, it is asked again
local function rise(bot)
    if not seated(bot) then
        return true
    end

    BotHeal(bot:getID(), false)
    return not seated(bot)
end

-- (2026-12-21, Discord tealeah) "release" in party chat: its avatar stays away until then (Pets.orderRelease)
local function released(bot)
    return now() < bot:getLocalVar('SMN_RELEASED_UNTIL')
end

-- (A, D) a Summoner bot sends its avatar away and calls name instead (or calls it when none is out): only an avatar its
-- level allows (with "Spells from scrolls" on, one it has the pact of), paying the summon's MP, and at most one switch per
-- squad_summoner.lua S.SWAP_SECONDS. force: not held by the switch time (a Rule Set's pact, whose timer decides: Pets.usePact;
-- back to the chosen avatar after one). up: a resting one stands up for it (a pact); else it stays seated and nothing is called.
-- Returns true when name is out now.
-- A new manual name may override release for this attempt. The caller clears
-- the hold only after the order succeeds.
function Pets.swapTo(bot, name, force, up, manualOrder)
    local okS, S = pcall(require, 'modules/custom/lua/squad_summoner')
    if not okS or type(S) ~= 'table' or name == nil then
        return false
    end

    if avatarOut(bot) == name then
        return true
    end

    if (not manualOrder and released(bot)) or (not up and seated(bot)) or not petZone(bot) then
        return false
    end

    local t = now()
    if (not force and t < bot:getLocalVar('BOT_PACT_SWAP_AT')) or not S.allowed(name, bot:getMainLvl(), avatarHas(bot)) or not xi.petId[name] then
        return false
    end

    local cost = S.summonCost(name)
    if bot:getMP() < cost or not rise(bot) then
        return false
    end

    bot:setLocalVar('BOT_PACT_SWAP_AT', t + (S.SWAP_SECONDS or 45))
    local ok = pcall(function()
        if petOf(bot) then
            bot:despawnPet()
        end

        bot:spawnPet(xi.petId[name])
    end)

    if ok and petOf(bot) then
        bot:delMP(cost)
        return true
    end

    return false
end

-- Use the same temporary party order as a Classic mate. Leave the saved card intact.
function Pets.orderAvatar(bot, index)
    local prefs = Pets.smnPrefs(bot)
    if
        not prefs or
        bot:getAnimation() == xi.animation.HEALING or
        not bot:canUseMisc(xi.zoneMisc.PET) or
        Pets.pactWaiting(bot, prefs.S) or
        now() < bot:getLocalVar('BOT_PACT_SENT_AT') + prefs.S.PENDING_SECONDS
    then
        return false
    end

    if not Pets.swapTo(bot, prefs.S.AVATARS[index], true, false, true) then
        return false
    end

    bot:setLocalVar('SMN_RELEASED_UNTIL', 0)
    bot:setLocalVar('SMN_ORDER', index)
    bot:setLocalVar('SMN_ORDER_LEADER', bot:getLocalVar('GAMBIT_LEADER'))
    bot:setLocalVar('SMN_MANUAL_UNTIL', now() + prefs.S.MANUAL_SECONDS)
    return true
end

-- (2026-12-21, Discord tealeah: "/p all release" did nothing) the party chat order "release" to a living Summoner, as for a
-- Classic mate (squad_summoner.lua S.orderRelease): the avatar goes home and none comes for S.RELEASE_SECONDS, not for a rule
-- either; naming an avatar ends it sooner. true when an avatar went home
function Pets.orderRelease(bot, st)
    if bot:getMainJob() ~= SMN or petOf(bot) == nil then
        return false
    end

    local S = require('modules/custom/lua/squad_summoner')
    bot:setLocalVar('SMN_RELEASED_UNTIL', now() + S.RELEASE_SECONDS)
    bot:setLocalVar('SMN_ORDER', 0)
    bot:setLocalVar('SMN_MANUAL_UNTIL', 0)
    bot:setLocalVar('BOT_PACT_WAIT', 0)
    bot:despawnPet()
    if st ~= nil then
        st.petNext, st.petTarget = 0, nil
    end

    return true
end

-- (2026-12-21) its player says "stop": the pet stops too (every pet job; before, it fought on alone)
function Pets.heel(bot, st)
    local pet = Pets.hasPetJob(bot) and petOf(bot) or nil
    if st ~= nil then
        st.petTarget = nil
    end

    if pet == nil or pet:getTarget() == nil then
        return false
    end

    bot:petRetreat()
    return true
end

-- (2026-12-21, the owner's DEV test: Shiva's Sleepga on an add, and a second later Shiva woke it) after a pact on a monster the
-- game sends the avatar at it (petskill_state.cpp Update: "Re-engage the target after blood pact"), asleep or not, and the next
-- order to attack its Summoner's target came up to ten seconds later. An avatar that fights a sleeping monster lets go of it
-- for its Summoner's own target (awake or not: that one the group fights), or comes back. With normal attacks off, or a Rule Set
-- that decides the pet, it only comes back. Returns true when it did something.
function Pets.offSleeper(bot, pet)
    local foe = pet:getTarget()
    if foe == nil or not require('modules/custom/lua/squad_summoner').asleep(foe) then
        return false
    end

    local st = xi.bots.state(bot:getID()) or {}
    local own = now() <= (st.petFightAt or 0) + 3 and st.petFoe or nil
    if foe:getID() == own then
        return false
    end

    local prefs = Pets.smnPrefs(bot)
    local mob = own ~= nil and not Pets.byRules(bot) and (prefs == nil or prefs.settings.engage) and GetMobByID(own) or nil
    if mob ~= nil and mob:isAlive() then
        bot:petAttack(mob)
    else
        bot:petRetreat()
    end

    return true
end

-- the end of a pact, for Pets.offSleeper: at the signal itself (an avatar that was fighting swings again in that very tick), and
-- a moment later (one that was not is sent at the monster only after the signal: ai_container.h ForceChangeState)
local function watchPactEnd(pet)
    local function look(entity)
        local master = entity:getMaster()
        if master ~= nil and entity:isAlive() then
            Pets.offSleeper(master, entity)
        end
    end

    pet:addListener('WEAPONSKILL_STATE_EXIT', 'BOT_PACT_END', function(entity)
        pcall(look, entity)
        entity:timer(1, function(later)
            pcall(look, later)
        end)
    end)
end

-- a pact is on its way: its avatar was called and the rule still asks for it (Pets.usePact). Nothing else switches then.
function Pets.pactWaiting(bot, S)
    local t = now()
    return
        bot:getLocalVar('BOT_PACT_WAIT') ~= 0 and
        t < bot:getLocalVar('BOT_PACT_WAIT_AT') + S.PENDING_SECONDS and
        t < bot:getLocalVar('BOT_PACT_WAIT_FROM') + S.INTENT_SECONDS
end

-- (2026-12-21) its avatar was called for a pact that has not gone yet, or a pact went a moment ago: it does not sit down (bots.lua)
function Pets.pactBusy(bot)
    if bot:getMainJob() ~= SMN then
        return false
    end

    return now() < bot:getLocalVar('BOT_PACT_AT') + Pets.PACT_GRACE or
        Pets.pactWaiting(bot, require('modules/custom/lua/squad_summoner'))
end

-- a Summoner bot uses the Blood Pact `name` on aim: at once when its avatar is out, else it calls that avatar and the pact goes
-- on a later pass. The game's own Blood Pact timer says how often (no switch hold), so two pacts with two avatars must not swap
-- back and forth: the avatar called for one pact stays until that pact has gone (ruleIndex: an earlier rule may take over), and
-- a pact that cannot go in S.INTENT_SECONDS is left alone as long again. Returns true when the pact was used.
-- (2026-12-21, Discord mark devlin / tealeah: avatars called and sent away without a pact)
--  * the Summoner itself must be within 20 yalms of the target (ability_state.cpp PetSkillDistanceCheck): further off no avatar
--    is called and nothing is sent;
--  * a pact is sent only once its avatar can use it (S.avatarReady: free, and in the pact's reach); an avatar too far from the
--    enemy is sent in, as for a Classic mate. Until then the pact waits, and no other rule changes the avatar;
--  * a pact asked for S.PENDING_SECONDS in a row that never started its recast was refused by the game (no line of sight,
--    amnesia): it is left alone for S.INTENT_SECONDS, and no other avatar is called for a pact in that time (the game refuses
--    the Summoner, not the avatar). Before, each refusal counted as sent, and the next rule took the avatar.
local function waitForPact(bot, id, aim, ruleIndex, t)
    bot:setLocalVar('BOT_PACT_WAIT', id)
    bot:setLocalVar('BOT_PACT_WAIT_RULE', ruleIndex)
    bot:setLocalVar('BOT_PACT_WAIT_FROM', t)
    bot:setLocalVar('BOT_PACT_WAIT_AT', t)
    bot:setLocalVar('BOT_PACT_WAIT_AIM', aim ~= nil and aim:getID() or 0)
end

local function giveUpPact(bot, id, S, t)
    bot:setLocalVar('BOT_PACT_WAIT', 0)
    bot:setLocalVar('BOT_PACT_SENT', 0)
    bot:setLocalVar('BOT_PACT_GAVEUP', id)
    bot:setLocalVar('BOT_PACT_GAVEUP_UNTIL', t + S.INTENT_SECONDS)
end

-- the server's own measure: 20 yalms between the middles, plus both sizes
local function summonerInReach(bot, aim, S)
    if aim == nil or aim:getID() == bot:getID() then
        return true
    end

    local okD, dist = pcall(function()
        return bot:checkDistance(aim)
    end)
    local okS, sizes = pcall(function()
        return bot:getHitboxSize() + aim:getHitboxSize()
    end)

    return not okD or type(dist) ~= 'number' or
        dist <= 20 + ((okS and type(sizes) == 'number' and sizes > 0) and sizes or S.REACH_MARGIN)
end

-- (2026-12-21, the owner's DEV test: two Summoners with a Hastega rule both used it) an area pact for the party belongs to one
-- Summoner of the party at a time, as for Classic mates (squad_summoner.lua S.reserve, kept on the party's leader). Asked for each
-- time the pact is on its way, held WARD_HOLD seconds after the last time: by then it has landed, and another one's rule only asks
-- again when somebody still lacks the effect. false: another Summoner is at it
Pets.WARD_HOLD = 10

local function wardHolder(bot)
    local ok, leader = pcall(function()
        return bot:getPartyLeader()
    end)
    if ok and leader ~= nil then
        return leader
    end

    local id = bot:getLocalVar('GAMBIT_LEADER')
    return id ~= 0 and type(GetPlayerByID) == 'function' and GetPlayerByID(id) or nil
end

local function reserveWard(bot, S, name, t)
    if S.PACTS[name][4] ~= 'party' then
        return true
    end

    local ok, mine = pcall(function()
        local holder = wardHolder(bot)
        return holder == nil or S.reserve(holder, S.wardKey(name), bot:getID(), t, Pets.WARD_HOLD)
    end)

    return not ok or mine
end

local function freeWard(bot, S, name)
    if S.PACTS[name][4] == 'party' then
        pcall(function()
            S.unreserve(wardHolder(bot), S.wardKey(name), bot:getID())
        end)
    end
end

function Pets.usePact(bot, aim, name, ruleIndex)
    local S = require('modules/custom/lua/squad_summoner')
    local id, avatar, t = xi.jobAbility[name], S.PACTS[name][1], now()
    -- (2026-12-21, the owner's DEV test: Garuda came for Hastega, and it never went) an area pact for the party (Hastega, Earthen
    -- Ward ...) is used on the Summoner itself: the game refuses any other target, and its area is counted from the avatar. The
    -- rule's own target (a party member without Haste) only says that it is wanted
    if S.PACTS[name][4] == 'party' then
        aim = bot
    end

    if released(bot) or not summonerInReach(bot, aim, S) or not S.merited(name, bot) then
        return false
    end

    local order = S.AVATARS[avatarOrder(bot, S)]
    if order and order ~= avatar then
        return false
    end

    -- (2026-12-13) not ready yet: no avatar is called for it either (two rules for two avatars sent them back and forth)
    if
        bot:hasRecast(xi.recast.ABILITY, GetAbility(id):getRecastID()) or
        (bot:getLocalVar('BOT_PACT_GAVEUP') == id and t < bot:getLocalVar('BOT_PACT_GAVEUP_UNTIL'))
    then
        return false
    end

    local waitsFor = bot:getLocalVar('BOT_PACT_WAIT')
    if waitsFor == id then
        bot:setLocalVar('BOT_PACT_WAIT_AT', t)
        if t >= bot:getLocalVar('BOT_PACT_WAIT_FROM') + S.INTENT_SECONDS then
            giveUpPact(bot, id, S, t)
            return false
        end
    elseif Pets.pactWaiting(bot, S) and ruleIndex >= bot:getLocalVar('BOT_PACT_WAIT_RULE') then
        return false
    end

    local cost = S.pactCost(bot, name)
    if avatarOut(bot) ~= avatar then
        -- (the avatar that is out may still be on its way to use the last pact)
        if
            t >= bot:getLocalVar('BOT_PACT_REFUSED_UNTIL') and
            t >= bot:getLocalVar('BOT_PACT_SENT_AT') + S.PENDING_SECONDS and
            bot:getMP() >= S.summonCost(avatar) + cost and
            reserveWard(bot, S, name, t)
        then
            if Pets.swapTo(bot, avatar, true, true) then
                waitForPact(bot, id, aim, ruleIndex, t)
            else
                freeWard(bot, S, name)
            end
        end

        return false
    end

    -- (sent, asked again ever since, and still no recast: refused)
    local again = bot:getLocalVar('BOT_PACT_SENT') == id and t < bot:getLocalVar('BOT_PACT_AT') + S.PENDING_SECONDS
    if again and t >= bot:getLocalVar('BOT_PACT_SENT_AT') + S.PENDING_SECONDS then
        bot:setLocalVar('BOT_PACT_REFUSED_UNTIL', t + S.INTENT_SECONDS)
        giveUpPact(bot, id, S, t)
        return false
    end

    if bot:getMP() < cost or not reserveWard(bot, S, name, t) then
        return false
    end

    local pet = petOf(bot)
    local ready, why = S.avatarReady(pet, name, aim)
    if not ready then
        if waitsFor ~= id then
            waitForPact(bot, id, aim, ruleIndex, t)
        end

        if S.PACTS[name][4] == 'enemy' and why ~= 'busy' then
            pcall(function()
                local foe = pet:getTarget()
                if foe == nil or foe:getID() ~= aim:getID() then
                    bot:petAttack(aim)
                    bot:setLocalVar('BOT_PACT_SENT_IN', 1)
                end
            end)
        end

        return false
    end

    if S.PACTS[name][4] == 'enemy' then
        pcall(watchPactEnd, pet)
    end

    if not rise(bot) or not BotAbility(bot:getID(), id, aim) then
        return false
    end

    if not again then
        bot:setLocalVar('BOT_PACT_SENT', id)
        bot:setLocalVar('BOT_PACT_SENT_AT', t)
    end

    bot:setLocalVar('BOT_PACT_AT', t)
    bot:setLocalVar('BOT_PACT_WAIT', 0)
    return true
end

-- (2026-12-21, Discord mark devlin: "keeps summoning and releasing the avatar") an avatar was called for a pact, and its rule
-- stopped asking: the summon itself took the MP below the rule's own "MP >= 60 %". The rule's conditions were true when it
-- chose the pact, so the pact still goes, as for a Classic mate (squad_summoner.lua progressIntent), while its target is there.
-- target: the enemy it fights, or nil out of a fight
function Pets.finishPact(bot, target)
    local id = bot:getLocalVar('BOT_PACT_WAIT')
    if bot:getMainJob() ~= SMN or id == 0 or now() <= bot:getLocalVar('BOT_PACT_WAIT_AT') then
        return -- (none waits, or its rule asked this second)
    end

    local S = require('modules/custom/lua/squad_summoner')
    if not Pets.pactWaiting(bot, S) then
        bot:setLocalVar('BOT_PACT_WAIT', 0)
        return
    end

    local name
    for pact in pairs(S.PACTS) do
        if xi.jobAbility[pact] == id then
            name = pact
        end
    end

    local aimId, aim = bot:getLocalVar('BOT_PACT_WAIT_AIM'), nil
    if target ~= nil and target:getID() == aimId then
        aim = target
    elseif bot:getID() == aimId then
        aim = bot
    else
        for _, member in pairs(bot:getParty() or {}) do
            if member:getID() == aimId and member:getZoneID() == bot:getZoneID() then
                aim = member
            end
        end

        -- (2026-12-21, the owner's DEV test: Mira went back and forth between Shiva and Diabolos, and no Sleepga came) an add: the
        -- rules ask only every other second, and in the second between the pact was dropped here and the chosen avatar called back.
        -- In a fight, while the add still fights somebody; not one that sleeps by now
        if aim == nil and target ~= nil then
            local add = GetMobByID(aimId)
            if add ~= nil and add:isAlive() and add:getTarget() ~= nil and not S.asleep(add) then
                aim = add
            end
        end
    end

    if name == nil or aim == nil or not aim:isAlive() then
        bot:setLocalVar('BOT_PACT_WAIT', 0) -- (its target is gone: the avatar may change again)
        return
    end

    Pets.usePact(bot, aim, name, bot:getLocalVar('BOT_PACT_WAIT_RULE'))
end

local function avatarFor(bot, which, target)
    local lvl, has = bot:getMainLvl(), avatarHas(bot)
    local okS, S = pcall(require, 'modules/custom/lua/squad_summoner')
    if okS and type(S) == 'table' and type(S.allowed) == 'function' then
        if which ~= nil then
            if not S.allowed(which, lvl, has) then
                return nil
            end

            return xi.petId[which], which
        end

        -- (A) the avatar chosen in its Summoner section
        local prefs = Pets.smnPrefs(bot)
        local fixed = prefs and S.AVATARS[prefs.choice] or nil
        if fixed ~= nil and S.allowed(fixed, lvl, has) then
            return xi.petId[fixed], fixed
        end

        local best = (target ~= nil and target:isAlive()) and S.bestFor(target, lvl, has) or nil
        if best ~= nil and xi.petId[best] ~= nil then
            return xi.petId[best], best
        end
    end

    local petId = data.avatarFor(lvl, has)
    return petId, data.avatarName(petId)
end

-- calls its pet now (which: the jug pet or avatar a rule names; target: the enemy, for a Summoner's choice). A Summoner pays
-- the summon's MP, as a squad Summoner does (squad_summoner.lua S.summon). Returns true when the pet came out; false and a
-- wait in seconds when it could not (nil: try again soon).
-- byRule: a Rule Set's Call (2026-12-09 test: a Titan rule waited minutes for MP) - as for a squad Summoner, only the
-- summon's own MP is needed then; the bot's own choice to call keeps SUMMON_MPP in reserve
local function callPet(bot, which, target, byRule)
    if released(bot) or not petZone(bot) then
        return false
    end

    local job, lvl = bot:getMainJob(), bot:getMainLvl()
    local petId, cost
    if job == DRG then
        petId = xi.petId and xi.petId.WYVERN
    elseif job == BST then
        -- (a named jug pet that needs a higher level: no pet, as for a mate)
        petId = data.jugFor(lvl)
        if which ~= nil then
            petId = data.jugByName(which, lvl)
        end
    elseif job == SMN then
        if bot:getMaxMP() == 0 or (not byRule and bot:getMPP() < SUMMON_MPP) then
            return false
        end

        local name
        petId, name = avatarFor(bot, which, target)
        local okC, mp = pcall(function()
            return GetSpell(xi.magic.spell[name]):getMPCost()
        end)

        cost = okC and tonumber(mp) or 0
        if bot:getMP() < cost then
            return false
        end
    elseif job == PUP then
        if Pets.automatonOff(bot) then
            return false
        elseif not automatonReady(bot) then
            return false, 3600
        end

        -- (2026-12-26) the automaton is the Harlequin Frame in the pet data (xi.petId.AUTOMATON before, the same id 69);
        -- the game raises the frame the bot's own automaton has
        petId = xi.petId and (xi.petId.HARLEQUIN_FRAME or xi.petId.AUTOMATON)
    end

    if not petId then
        return false
    end

    local ok, err = pcall(function()
        bot:spawnPet(petId)
    end)
    if not ok then
        print(string.format('[bots] %s could not call its pet (%s): %s', bot:getName(), tostring(petId), tostring(err)))
        return false, 3600
    end

    if cost ~= nil and cost > 0 then
        bot:delMP(cost)
    end

    return petOf(bot) ~= nil
end

-- (Gambits-only plan: pet behaviour wholly in Gambits) true while the engine runs this bot with a Rule Set that decides its
-- pet, as squad.lua decides for a mate: a Beastmaster, Dragoon or Puppetmaster with any set (SQUAD_PET_BYRULES, also when
-- the set holds no pet command: then it has no pet), a Summoner whose set holds pet commands (squad_summoner.lua
-- petByRules). Then this file calls, sends and tends nothing by itself; the rules do it through Pets.command.
function Pets.byRules(bot)
    if not bot:getGambitsEnabled() or bot:getLocalVar('SQUAD_HAS_SET') ~= 1 then
        return false
    end

    if bot:getMainJob() == SMN then
        return bot:getLocalVar('SQUAD_PET_RULES') > 0
    end

    return bot:getLocalVar('SQUAD_PET_BYRULES') == 1
end

-- calls its pet when it has none (st: the table the fight keeps its timers in)
function Pets.ensure(bot, st, target)
    if not data or not Pets.hasPetJob(bot) or bot:isDead() or petOf(bot) or released(bot) then
        return -- (after "release" it is no failed try: the avatar comes when the minute is over)
    end

    local t = now()
    if t < (st.petNext or 0) then
        return
    end

    -- (A) avatar None in its Summoner section: no avatar of its own (one comes only for a Blood Pact rule)
    local prefs = Pets.smnPrefs(bot)
    if prefs ~= nil and prefs.choice == prefs.S.NONE then
        return
    end

    st.petNext = t + RETRY
    st.petTarget = nil
    local _, wait = callPet(bot, nil, target)
    if wait ~= nil then
        st.petNext = t + wait
    end
end

-- the maneuvers a squad mate's character keeps up: those of its puppet setup (elements 1-8; {} = switched off there). nil: no
-- squad mate
function Pets.setupManeuvers(bot)
    local _, setup = squadPuppet(bot)
    return setup and setup.maneuvers
end

-- the squad preset for the automaton of a bot (its build) or of your own character (the frame and head it has on; with that
-- frame and another head, the frame's first preset)
local function presetOf(bot, puppet)
    local frame, head = string.lower(frameOf(bot)), nil
    if bot:getCharVar('[Bot]Puppet') == 0 then
        for name, part in pairs(puppet.FRAMES) do
            frame = part.id == bot:getAutomatonFrame() and name or frame
        end

        for name, part in pairs(puppet.HEADS) do
            head = part.id == bot:getAutomatonHead() and name or head
        end
    end

    local first = nil
    for _, key in ipairs(puppet.PRESET_ORDER) do
        local preset = puppet.PRESETS[key]
        if preset.frame == frame then
            if preset.head == head then
                return key
            end

            first = first or key
        end
    end

    return first
end

-- the next maneuver a Puppetmaster wants: the one a rule names (1-8, squad_puppet.lua PU.ELEMENTS), else the next one missing
-- from its squad setup, else from the squad preset of its automaton (PU.PRESETS: a Valoredge bot keeps Fire, Thunder, Wind up
-- as a melee mate does)
local function nextManeuver(bot, puppet, element)
    if element ~= nil then
        return element
    end

    local wanted, have = Pets.setupManeuvers(bot), {}
    if wanted == nil then
        local preset = presetOf(bot, puppet)
        if preset == nil then
            return nil
        end

        wanted = puppet.presetWanted(preset).maneuvers
    end

    for e, name in ipairs(puppet.ELEMENTS) do
        have[e] = bot:countEffect(xi.effect[string.format('%s_MANEUVER', string.upper(name))])
    end

    return puppet.nextManeuver(wanted, have)
end
Pets.nextManeuver = nextManeuver -- (player_pets.lua: your own character's Maneuver rules)

Pets.REWARD_LEVEL = 12

-- the best Pet Food for its level in its main bag: item id, or nil
local function petFoodFor(bot)
    local foods = xi.job_utils and xi.job_utils.beastmaster and xi.job_utils.beastmaster.petFoodData
    if type(foods) ~= 'table' then
        return nil
    end

    local ok, items = pcall(function()
        return bot:getItems(xi.inv.INVENTORY)
    end)

    local best, lvl = nil, bot:getMainLvl()
    for _, item in ipairs((ok and items) or {}) do
        local okI, id = pcall(function()
            return item:getID()
        end)

        -- getReqLvl is for gear only: on a crystal or food it reads past the item and crashes the map server (pcall
        -- cannot catch that). Pet Food is gear, so its level is asked only once the ID says it is Pet Food.
        if okI and foods[id] ~= nil then
            local okL, req = pcall(function()
                return item:getReqLvl()
            end)

            if okL and (tonumber(req) or 0) <= lvl and (best == nil or id > best) then
                best = id
            end
        end
    end

    return best
end

-- (2026-12-11, Gambits on bot bodies E) a Beastmaster bot's Reward is the real ability now, as a player's: Pet Food in the
-- ammo slot (the best for its level from its bag is put there when none is), its recast, its own healing (MND, Reward gear).
-- Before, the pet got 30 % of its HP for nothing. No Pet Food: no Reward (the rule waits; trade it Pet Food).
-- A recast or a failed equipment/action request waits. Only a bot without
-- usable supplies or the ability qualifies for the existing fallback.
function Pets.reward(bot)
    if bot:getMainLvl() < Pets.REWARD_LEVEL or type(BotAbility) ~= 'function' or not xi.jobAbility or not xi.jobAbility.REWARD then
        return false
    end

    local okR, onRecast = pcall(function()
        return bot:hasRecast(xi.recast.ABILITY, GetAbility(xi.jobAbility.REWARD):getRecastID())
    end)
    if not okR then
        return false
    end

    if onRecast then
        return false, 'recast'
    end

    local foods = xi.job_utils and xi.job_utils.beastmaster and xi.job_utils.beastmaster.petFoodData or {}
    local function usableAmmo()
        -- Use the same level check as Beastmaster's checkReward after sync.
        if xi.equipment and type(xi.equipment.getUsableEquipID) == 'function' then
            return xi.equipment.getUsableEquipID(bot, xi.slot.AMMO)
        end

        return bot:getEquipID(xi.slot.AMMO)
    end

    local okA, inAmmo = pcall(usableAmmo)

    if not (okA and foods[inAmmo] ~= nil) then
        local food = petFoodFor(bot)
        if food == nil then
            return false
        end

        local okE, equipped = pcall(function()
            bot:equipItem(food, xi.inv.INVENTORY, xi.slot.AMMO)
            -- equipItem is void even when the swap is refused.
            return usableAmmo()
        end)
        if not okE or equipped ~= food then
            return false, 'retry'
        end
    end

    -- (on itself: the ability's script feeds the pet)
    if not BotAbility(bot:getID(), xi.jobAbility.REWARD, bot) then
        return false, 'retry'
    end

    return true
end

-- (review of #88) a Beastmaster bot tends its pet: the real Reward when it carries Pet Food and has the level; else the
-- tending it had before (30 % of the pet's HP), since no bot buys Pet Food yet and a trust's tending is free. Without this
-- every Beastmaster bot (hunting alone, in your party, a mate-body) stopped healing its pet.
-- The free tending keeps Reward's pace: never while Reward is recharging, and at most once per TEND_EVERY (90 s, Reward's
-- recast) by itself, so a Reward rule that fires often does not heal the pet faster than Reward could.
function Pets.tend(bot, pet)
    local done, why = Pets.reward(bot)
    if done then
        return true
    end

    local t = now()
    if why == 'recast' or why == 'retry' or t < bot:getLocalVar('BOT_PET_TEND_AT') then
        return false
    end

    local ok = pcall(function()
        pet:addHP(math.floor(pet:getMaxHP() * 0.3))
    end)
    if ok then
        bot:setLocalVar('BOT_PET_TEND_AT', t + TEND_EVERY)
    end

    return ok
end

-- petAttack has no success result. petutils::AttackTarget silently ignores
-- a pet that cannot act. Confirm the target before starting a rule wait.
local function sendPet(bot, target)
    local id = target:getID()
    bot:petAttack(target)
    local pet = petOf(bot)
    local foe = pet and pet:getTarget()
    return foe ~= nil and foe:getID() == id
end

-- (Gambits-only plan, unified gambits) a pet command rule of the bot's Rule Set (squad_pet_rule.lua for a squad mate): the
-- engine asks through SQUAD_PET_REQUEST (gambits_member.lua). The same commands as a mate's, carried out the way this file
-- handles a bot's pet. command: the engine's number (squad_pet_rule.lua P.split). Returns true when something was done.
function Pets.command(bot, command)
    if not data or not Pets.hasPetJob(bot) or bot:isDead() then
        return false
    end

    local petRule = require('modules/custom/lua/squad_pet_rule')
    local commands = petRule.COMMANDS
    local which
    command, which = petRule.split(command)
    local job, pet = bot:getMainJob(), petOf(bot)
    local target = bot:getTarget()
    if target ~= nil and not target:isAlive() then
        target = nil
    end

    if command == commands.CALL then
        -- (2026-12-21) a Summoner resting in a fight let its avatar go for its MP (bots.lua fightPause): none until it is up again
        local st = job == SMN and xi.bots ~= nil and type(xi.bots.state) == 'function' and xi.bots.state(bot:getID()) or nil
        if type(st) == 'table' and st.restFight ~= nil then
            return false
        end

        return pet == nil and callPet(bot, which, target, true) == true
    elseif command == commands.FIGHT then
        if pet == nil or target == nil then
            return false
        end

        local petTarget = pet:getTarget()
        if petTarget ~= nil and petTarget:getID() == target:getID() then
            return false
        end

        return sendPet(bot, target)
    elseif command == commands.HEEL then
        if pet == nil or pet:getTarget() == nil then
            return false
        end

        bot:petRetreat()
        return true
    elseif command == commands.RELEASE then
        if pet == nil then
            return false
        end

        bot:despawnPet()
        return true
    elseif command == commands.REWARD then
        if job ~= BST or pet == nil or pet:getHPP() == 0 or pet:getHPP() >= 100 then
            return false
        end

        return Pets.tend(bot, pet)
    end

    if job ~= PUP or pet == nil then
        return false
    end

    -- Repair and the maneuvers: as for a squad Puppetmaster (squad_puppet.lua: Repair at level 15 restores PU.REPAIR_PART of
    -- the automaton's HP; a maneuver is the real ability, not while Overloaded or with a high overload chance)
    local puppet = rawget(_G, 'SQUAD_PUPPET')
    if type(puppet) ~= 'table' then
        return false
    end

    if command == commands.REPAIR then
        if
            bot:getMainLvl() < puppet.REPAIR_LEVEL or
            pet:getHPP() == 0 or
            pet:getHPP() >= 100
        then
            return false
        end

        pet:addHP(math.floor(pet:getMaxHP() * puppet.REPAIR_PART))
        return true
    elseif command == commands.MANEUVER then
        local e = nextManeuver(bot, puppet, which)
        if
            e == nil or
            bot:hasStatusEffect(xi.effect.OVERLOAD) or
            bot:getOverloadChance(e - 1) > puppet.OVERLOAD_CAP
        then
            return false
        end

        local abilityId = puppet.maneuverAbility(e)
        if bot:hasRecast(xi.recast.ABILITY, GetAbility(abilityId):getRecastID()) then
            return false
        end

        return BotAbility(bot:getID(), abilityId, bot) == true
    end

    return false
end

-- Astral Flow is on and the avatar's Astral Flow pact can still be paid (it takes all MP, so it goes once): then it comes
-- before every other pact on the enemy, as for a Classic Summoner (squad_summoner.lua plan). Returns the pact's name, or nil.
function Pets.astralPact(bot, target)
    if bot:getMainJob() ~= SMN or not bot:hasStatusEffect(xi.effect.ASTRAL_FLOW) then
        return nil
    end

    local S = require('modules/custom/lua/squad_summoner')
    local name = avatarOut(bot)
    if S.ASTRAL[name or ''] == nil then
        local _, wanted = avatarFor(bot, nil, target)
        name = S.astralAvatar(target, bot:getMainLvl(), avatarHas(bot), wanted)
    end

    local pact = S.ASTRAL[name or '']
    if pact == nil or bot:getMP() < S.pactCost(bot, pact) then
        return nil
    end

    return pact
end

Pets.RULES_FIRST = 3 -- seconds of a fight before a Summoner with a Rule Set calls its own avatar

-- one fighting turn: the pet is out, it goes for the target, and the job's own pet actions
function Pets.fight(bot, st, target)
    if not data or not Pets.hasPetJob(bot) or not target then
        return
    end

    st.petFightAt, st.petFoe = now(), target:getID()
    -- (Gambits-only plan) its Rule Set decides the pet (Pets.byRules): nothing of its own here. With a set the built-in Rage
    -- choice is gone too, as for a mate (squad.lua SQUAD_HAS_SET): the set's Blood Pact rules decide the pacts.
    -- Only the pact of an Astral Flow that is on goes in any case.
    local astral = Pets.astralPact(bot, target)
    if astral ~= nil and now() >= bot:getLocalVar('BOT_PACT_AT') + require('modules/custom/lua/squad_summoner').PENDING_SECONDS then
        Pets.usePact(bot, target, astral, 0)
    else
        Pets.finishPact(bot, target)
    end

    if Pets.byRules(bot) then
        return
    end

    -- (2026-12-21, the owner's DEV test: an avatar came and was gone the same second) a Summoner with no avatar out leaves the first
    -- seconds to its rules: one that calls an avatar for its pact (Hastega ...) would only send the chosen one away again
    if
        bot:getMainJob() == SMN and
        petOf(bot) == nil and
        bot:getGambitsEnabled() and
        bot:getLocalVar('SQUAD_HAS_SET') == 1
    then
        if st.petRulesTarget ~= target:getID() then
            st.petRulesTarget, st.petRulesUntil = target:getID(), now() + Pets.RULES_FIRST
        end

        if now() < st.petRulesUntil then
            return
        end
    end

    Pets.ensure(bot, st, target)
    local pet = petOf(bot)
    if not pet then
        return
    end

    local t = now()
    local tid = target:getID()
    -- (2026-12-21) put to sleep by somebody else while its avatar fought it (not one it is sent to for a pact)
    if bot:getMainJob() == SMN and not Pets.pactWaiting(bot, require('modules/custom/lua/squad_summoner')) then
        pcall(Pets.offSleeper, bot, pet)
    end

    -- (A) its Summoner section: the chosen avatar back after a borrowed pact, Auto's weakness switch, None's release
    local prefs = Pets.smnPrefs(bot)
    if prefs ~= nil then
        st.smnFightAt = t
        if Pets.smnSettle(bot, st, prefs, target) then
            return
        end

        pet = petOf(bot)
        if not pet then
            return
        end
    end

    -- Renew a confirmed order every 10 s. A refused one can retry next turn.
    -- (A) not with normal attacks turned off in its Summoner section: only its Blood Pacts reach the enemy
    if prefs ~= nil and not prefs.settings.engage then
        st.petTarget = tid
        -- (2026-12-21) one sent in for the reach of a pact comes back after it
        if
            bot:getLocalVar('BOT_PACT_SENT_IN') == 1 and
            not Pets.pactWaiting(bot, prefs.S) and
            t >= bot:getLocalVar('BOT_PACT_AT') + Pets.PACT_GRACE
        then
            bot:setLocalVar('BOT_PACT_SENT_IN', 0)
            pcall(function()
                bot:petRetreat()
            end)
        end
    elseif st.petTarget ~= tid or t >= (st.petOrderAt or 0) then
        local ok, engaged = pcall(sendPet, bot, target)
        st.petTarget, st.petOrderAt = tid, t + (ok and engaged and 10 or 1)
    end

    local job = bot:getMainJob()
    -- (2026-12-06) a Rule Set with Blood Pact rules decides the pacts (the engine asks through gambits_member.lua): one
    -- controller for the avatar, so no Rage pact of its own then
    local hasSet = bot:getGambitsEnabled() and bot:getLocalVar('SQUAD_HAS_SET') == 1
    if
        job == SMN and
        not hasSet and
        bot:getLocalVar('SQUAD_PACT_RULES') == 0 and
        t >= (st.bpNext or 0)
    then
        st.bpNext = t + BP_EVERY
        local okId, pid = pcall(function()
            return pet:getPetID()
        end)
        local pact = okId and data.rageFor(pid, bot:getMainLvl()) or nil
        if pact and BotAbility then
            BotAbility(bot:getID(), pact, target)
        end
    elseif job == BST and t >= (st.tendNext or 0) then
        local okHp, hpp = pcall(function()
            return pet:getHPP()
        end)
        if okHp and hpp and hpp > 0 and hpp < 50 then
            st.tendNext = t + TEND_EVERY
            pcall(Pets.tend, bot, pet)
        end
    end
end

-- (A) the Summoner section's avatar choice, once a borrowed pact is over (PACT_GRACE seconds after the bot's last Blood Pact):
-- avatar None sends the avatar home; a fixed avatar (1-8) comes back; Auto switches to the avatar a new enemy is clearly weak
-- to (as squad_summoner.lua's plan for a mate). target: the enemy, or nil between fights. Returns true when it did something.
Pets.PACT_GRACE = 8

function Pets.smnSettle(bot, st, prefs, target)
    local S, current = prefs.S, avatarOut(bot)
    if current == nil or now() - bot:getLocalVar('BOT_PACT_AT') < Pets.PACT_GRACE or Pets.pactWaiting(bot, S) then
        return false -- (its last pact may still be going off, or the avatar was called for one that has not gone yet)
    end

    if prefs.choice == S.NONE then
        bot:despawnPet()
        return true
    end

    local fixed = S.AVATARS[prefs.choice]
    if fixed ~= nil then
        return fixed ~= current and Pets.swapTo(bot, fixed, true)
    end

    -- (2026-12-13, as squad_summoner.lua's plan) Auto looks at the enemy again after a rule borrowed another avatar, and not
    -- before a switch is allowed: an avatar borrowed for one pact stayed out for the whole fight
    local swapAt = bot:getLocalVar('BOT_PACT_SWAP_AT')
    if prefs.choice == 0 and target ~= nil and now() >= swapAt then
        -- Raven: Auto would pay for Shiva at 45 seconds and the piercing rule for Carbuncle
        -- again at 60. Keep the matching avatar only while that rule still asks on this foe.
        if st.smnPhysicalFoe == target:getID() and st.smnPhysicalAvatar == current and now() < st.smnPhysicalUntil then
            return false
        end

        local seen = string.format('%d:%d:%d', target:getID(), bot:getLocalVar('BOT_PACT_AT'), swapAt)
        if st.smnSeen ~= seen then
            local best = S.betterAvatar(target, bot:getMainLvl(), avatarHas(bot), current)
            if best ~= nil then
                return Pets.swapTo(bot, best) -- (not now, too little MP: it looks again)
            end

            st.smnSeen = seen
        end
    end

    return false
end

-- (A) every think out of a fight while it plays with its player (bots.lua): the Summoner section's "between pulls" (release, or
-- release when its MP is under half, a few seconds after the fight) and its avatar choice (smnSettle)
function Pets.idle(bot, st)
    if bot:getMainJob() == SMN and petOf(bot) == nil then
        st.petNoneAt = now() -- (out of a fight with no avatar: one that is out later was called out of a fight, Pets.rest)
    end

    Pets.finishPact(bot, nil)

    if bot:getMainJob() ~= SMN or petOf(bot) == nil or Pets.byRules(bot) then
        return
    end

    local prefs = Pets.smnPrefs(bot)
    if prefs == nil or now() - (st.smnFightAt or 0) < prefs.S.IDLE_RELEASE then
        return
    end

    local between = prefs.settings.between
    local low = bot:getMaxMP() > 0 and bot:getMP() * 2 < bot:getMaxMP()
    local pactDone = now() - bot:getLocalVar('BOT_PACT_AT') >= Pets.PACT_GRACE and not Pets.pactWaiting(bot, prefs.S)
    if (between == 1 or (between == 2 and low)) and pactDone then
        bot:despawnPet()
        st.petNext, st.petTarget = 0, nil
        return
    end

    Pets.smnSettle(bot, st, prefs, nil)
end

-- resting: an avatar costs MP every tick, so a Summoner lets it go
-- (2026-12-21, the owner: the player's own rest setting decides, no hidden lines) Pets.keepsAvatarUp is gone: a Summoner with an
-- avatar out stood up until its MP was under 25 or 50 %, whatever "Rest between fights" said. Now that setting alone says when it
-- sits (bots.lua xi.bots.restRules), as for every job; "Between pulls" says what the avatar does while no rest is due
-- (2026-12-17, review) rulesFirst: its rules run while it sits (bots.lua xi.bots.restRules). With a rule that calls an avatar
-- between fights it let the avatar go, sat, stood up to call it, sat again ...: an avatar its rules called since the last fight is
-- kept, it sits with it (st.petKept)
function Pets.rest(bot, st, rulesFirst)
    st.petKept = nil
    if bot:getMainJob() == SMN and petOf(bot) then
        local calledBetween = st.petNoneAt ~= nil and (st.petFightAt or 0) < st.petNoneAt
        if rulesFirst and calledBetween and Pets.byRules(bot) then
            st.petKept = true
            return
        end

        pcall(function()
            bot:despawnPet()
        end)
        st.petNext, st.petTarget = 0, nil
    end
end

return Pets
