-----------------------------------
-- Mounts (XI: Forever Offline, 2026-11-28)
--
-- Retail's /mount system (Seekers of Adoulin) is in the server; here every mount is EARNED through classic content
-- (the user's list, see claude/NOTE-mounts-plan-2026-11-28.md). A mount is the key item "<name> companion"
-- (3072 + mount - 1); it then shows in the game's Mounts menu.
-- Riding follows the chocobo rules (level 20, Chocobo License, mount areas, no enmity, 30 min): those checks are in
-- C++ (packets/c2s/0x01a_action.cpp). Squad mates keep up while you ride (entities/battle_entity.cpp UpdateSpeed).
--
-- Sources:
--   drops (rolled for each of your characters that gets the kill credit, once per source):
--     Beetle 8% all beetles, Coeurl 5% all coeurls, Goobbue 5% all goobbues, Red Raptor 1% all raptors,
--     Crab 3% all crabs, Bomb 5% all bombs, Red Crab / Sheep / Morbol 15% from their families' NMs,
--     Crawler 10% from Awd Goggie, Adamantoise 50% from Adamantoise and Aspidochelone
--   kill count: Golden Bomb after 200 bombs
--   battlefields (15% per win): Buffalo (Holy Cow, Horns of War, Hostile Herbivores),
--     Dhalmel (Charming Trio, Harem Scarem, Royale Ramble); Fenrir: The Moonlit Path (or already knowing Fenrir)
--   milestones (checked when you log in or change areas): Raptor nation rank 3, Noble Chocobo rank 10, Tiger Ranger
--     unlocked, Byakko Zilart done (Awakening), Omega Chains of Promathia done (Dawn), Phuabo all three Promyvions
--     (The Mothercrystals), Moogle rank 10 + Zilart + two jobs at 75
--   Magic Pot: your first Garrison won.  Doll: talking to a Doll Festival moogle during the festival.
--   Spectral Chair: 20 online Tetra Master matches in the XIFO app (the hub's reports, counted by the launcher in the
--     char var TM_PVP). It is also in the hardcore pool below.
--   Hardcore (Iron / Steel / Silver / Randomized): each 10-level milestone on a job also gives one random out-of-era
--     mount you don't have (Tulfaire, War Machine, Xzomit, ...). Those are hardcore only.
--   Randomized characters: every source above gives a random mount they don't have yet (any mount) instead.
--   Forever crab (2026-11-29): the Bubble Crab mount repainted by the launcher (purple, a crystal on the claw, a design on
--     the back): XI: Forever Offline's beta gift. Every character gets it once at log in (everyone is a beta tester),
--     and !betagifts gives it again if it's missing. Not random for Randomized characters, not dropped by crabs.
-- Bots never get mounts. !mounts lists yours and how to get the rest.
-----------------------------------
require('modules/module_utils')
pcall(require, 'scripts/globals/hobbies/chocobo_raising/whistle')

local m = Module:new('xifo_mounts')

-- (2026-11-29, the user) every mount is called with the Chocobo Whistle and uses a charge (C++: 0x01a_action.cpp), and
-- a whistle charge costs 500 gil at the stables (Phoenix / retail: 400)
local WHISTLE_PRICE = 500
if xi.chocoboRaising and xi.chocoboRaising.whistle then
    xi.chocoboRaising.whistle.pricePerCharge = WHISTLE_PRICE
end

xi.xifoMounts = xi.xifoMounts or {}
local M = xi.xifoMounts

local KI_BASE = 3071 -- key item = KI_BASE + mount id (Raptor 2 -> 3073 ... Bubble Crab 39 -> 3110); Chocobo 0 is 3072

-- mount id -> display name
M.NAMES =
{
    [2] = 'Raptor', [3] = 'Tiger', [4] = 'Crab', [5] = 'Red Crab', [6] = 'Bomb', [7] = 'Sheep', [8] = 'Morbol',
    [9] = 'Crawler', [10] = 'Fenrir', [11] = 'Beetle', [12] = 'Moogle', [13] = 'Magic Pot', [14] = 'Tulfaire',
    [15] = 'War Machine', [16] = 'Xzomit', [17] = 'Hippogryph', [18] = 'Spectral Chair', [19] = 'Spheroid',
    [20] = 'Omega', [21] = 'Coeurl', [22] = 'Goobbue', [23] = 'Raaz', [24] = 'Levitus', [25] = 'Adamantoise',
    [26] = 'Dhalmel', [27] = 'Doll', [28] = 'Golden Bomb', [29] = 'Buffalo', [30] = 'Wivre', [31] = 'Red Raptor',
    [32] = 'Iron Giant', [33] = 'Byakko', [34] = 'Noble Chocobo', [35] = 'Ixion', [36] = 'Phuabo', [37] = 'Craklaw',
    [38] = 'Alicorn', [39] = 'Forever Crab',
}

-- out of era: hardcore milestone rolls only
M.LATER = { 14, 15, 16, 17, 18, 19, 23, 24, 30, 32, 35, 37, 38 }

-- every mount a Randomized character can roll
M.ALL = {}
for id = 2, 38 do -- (39, the Forever crab, is a gift, never rolled)
    M.ALL[#M.ALL + 1] = id
end

-- how each era mount is earned (for !mounts)
M.HOW =
{
    [2]  = 'reach rank 3 in your nation',
    [3]  = 'unlock Ranger',
    [4]  = 'crabs (3%)',
    [5]  = 'crab NMs (15%)',
    [6]  = 'bombs (5%)',
    [7]  = 'sheep and ram NMs (15%)',
    [8]  = 'morbol NMs (15%)',
    [9]  = 'Awd Goggie in Crawlers\' Nest (10%)',
    [10] = 'win The Moonlit Path',
    [11] = 'beetles (8%)',
    [12] = 'rank 10, the Zilart missions and two jobs at level 75',
    [13] = 'win your first Garrison',
    [18] = 'play 20 online Tetra Master matches in the XIFO app',
    [20] = 'finish the Chains of Promathia missions',
    [21] = 'coeurls (5%)',
    [22] = 'goobbues (5%)',
    [25] = 'Adamantoise or Aspidochelone (50%)',
    [26] = 'Charming Trio, Harem Scarem or Royale Ramble at Balga\'s Dais (15%)',
    [27] = 'visit a Doll Festival moogle during the festival',
    [28] = 'defeat 200 bombs',
    [29] = 'Holy Cow, Horns of War or Hostile Herbivores (15%)',
    [31] = 'raptors (1%)',
    [33] = 'finish the Zilart missions',
    [34] = 'reach rank 10 in your nation',
    [36] = 'clear all three Promyvions',
    [39] = 'the XI: Forever Offline beta gift (!betagifts)',
}
M.ORDER = { 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 18, 20, 21, 22, 25, 26, 27, 28, 29, 31, 33, 34, 36, 39 }

-- family drops: family id -> { { mount, chance in % }, ... }
local FAMILY = xi.mobFamily or {}
M.FAMILY_DROPS =
{
    [FAMILY.BEETLE  or 182] = { { 11, 8 } },
    [FAMILY.COEURL  or 43]  = { { 21, 5 } },
    [FAMILY.GOOBBUE or 144] = { { 22, 5 } },
    [FAMILY.RAPTOR  or 129] = { { 31, 1 } },
    [FAMILY.CRAB    or 11]  = { { 4, 3 } },
    [FAMILY.BOMB    or 22]  = { { 6, 5 } },
}
local BOMB_FAMILY = FAMILY.BOMB or 22
local BOMB_KILLS  = 200
M.TETRA_PVP_MATCHES = 20

-- NM drops by monster name
local function nmList(names, mount, chance)
    local t = {}
    for _, name in ipairs(names) do
        t[name] = { mount, chance }
    end
    return t
end

M.NM_DROPS = {}
for _, t in ipairs({
    nmList({ 'Wake_Warder_Wanda', 'Tegmine', 'Krabkatoa', 'Sunderclaw', 'Duke_Decapod', 'Emperor_Arthro', 'King_Arthro',
        'Cargo_Crab_Colin', 'Cancer', 'Koura', 'Megapod_Megalops', 'Ferrocrab', 'Petrocrab', 'Bloody_Coffin',
        'Krabimanjaro', 'Aquarius', 'Ayapec', 'Blue_Bascinet', 'Heike_Crab', 'Metal_Shears' }, 5, 15),
    nmList({ 'Rambukk', 'Rampaging_Ram', 'Steelfleece_Baldarich', 'Tammuz', 'Bloodtear_Baldurf', 'Ironhorn_Baldurno',
        'Lumbering_Lambert', 'Amaltheia', 'Flockbock', 'Bolster', 'Prickly_Sheep', 'Stray_Mary', 'Slumbering_Samwell',
        'Padfoot', 'Bubbly_Bernie', 'Carnero' }, 7, 15),
    nmList({ 'Carousing_Celine', 'Morbolger', 'Toxic_Tamlyn', 'Drooling_Daisy', 'Voluptuous_Vivian', 'Rose_Garden',
        'Voluptuous_Vilma' }, 8, 15),
    nmList({ 'Awd_Goggie' }, 9, 10),
    nmList({ 'Adamantoise', 'Aspidochelone' }, 25, 50),
}) do
    for name, v in pairs(t) do
        M.NM_DROPS[name] = v
    end
end

-- NM drops only count outside Nyzul Isle, Dynamis and battlefield copies (the field NMs the user picked)
local NM_ZONES_SKIPPED =
{
    [xi.zone.NYZUL_ISLE or 77] = true,
}

-- battlefields (bcnm id -> { mount, chance })
M.BATTLEFIELDS =
{
    [644] = { 29, 15 }, -- Holy Cow (Bearclaw Pinnacle)
    [11]  = { 29, 15 }, -- Horns of War (Horlais Peak)
    [4]   = { 29, 15 }, -- Hostile Herbivores (Horlais Peak)
    [105] = { 26, 15 }, -- Charming Trio (Balga's Dais)
    [106] = { 26, 15 }, -- Harem Scarem (Balga's Dais)
    [112] = { 26, 15 }, -- Royale Ramble (Balga's Dais)
    [224] = { 10, 100 }, -- The Moonlit Path (Full Moon Fountain): Fenrir
}

local VAR_SRC  = '[Mount]S'     -- .. source key: that source has paid (one mount per source)
local VAR_BOMB = '[Mount]Bombs' -- bombs defeated
local VAR_MS   = '[Mount]MS'    -- .. job: the highest hardcore milestone paid with a mount

-----------------------------------
-- helpers
-----------------------------------
local function say(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

-- the launcher switch (settings main.MOUNTS, 1 = on, the default; a missing setting counts as on)
M.enabled = function()
    local v = xi.settings and xi.settings.main and xi.settings.main.MOUNTS
    return v == nil or v == true or (type(v) == 'number' and v ~= 0)
end

local function isBot(player)
    if player:getCharVar('[Bot]Started') ~= 0 then
        return true
    end

    return BotIsBot ~= nil and BotIsBot(player:getID()) and true or false
end

local function hardcoreMode(player)
    local H = xi.hardcore
    if H and type(H.mode) == 'function' then
        local ok, mode = pcall(H.mode, player)
        if ok and type(mode) == 'number' then
            return mode, H
        end
    end

    return 0, H
end

local function isRandomized(player)
    local mode, H = hardcoreMode(player)
    return mode ~= 0 and H ~= nil and mode == H.RANDOM
end

M.ki = function(mount)
    return KI_BASE + mount
end

M.has = function(player, mount)
    return player:hasKeyItem(KI_BASE + mount)
end

local function unowned(player, list)
    local out = {}
    for _, id in ipairs(list) do
        if not M.has(player, id) then
            out[#out + 1] = id
        end
    end
    return out
end

-- gives the mount (no source bookkeeping). Returns true if a new mount was added.
M.give = function(player, mount, why)
    if not M.enabled() or M.has(player, mount) then
        return false
    end

    local ki = KI_BASE + mount
    player:addKeyItem(ki)

    local ID = zones and zones[player:getZoneID()]
    if ID and ID.text and ID.text.KEYITEM_OBTAINED then
        player:messageSpecial(ID.text.KEYITEM_OBTAINED, ki)
    end

    say(player, string.format('New mount: %s%s! Ride it from the Mounts menu or with /mount (level 20 and a Chocobo License needed).',
        M.NAMES[mount] or ('mount ' .. mount), why and (' (' .. why .. ')') or ''))
    return true
end

-- a source pays once. Randomized characters get a random mount they don't have instead of the set one.
M.earn = function(player, source, mount, why)
    if not M.enabled() or isBot(player) or player:getCharVar(VAR_SRC .. source) ~= 0 then
        return false
    end

    local target = mount
    if isRandomized(player) then
        local pool = unowned(player, M.ALL)
        if #pool == 0 then
            player:setCharVar(VAR_SRC .. source, 1)
            return false
        end
        target = pool[math.random(#pool)]
        why = (why and (why .. ', ') or '') .. 'fate picked it'
    elseif M.has(player, mount) then
        player:setCharVar(VAR_SRC .. source, 1)
        return false
    end

    player:setCharVar(VAR_SRC .. source, 1)
    return M.give(player, target, why)
end

local function roll(chance)
    return chance >= 100 or math.random(10000) <= chance * 100
end

local function done(player, log, id)
    if log == nil or id == nil then
        return false
    end

    local ok, result = pcall(function()
        return player:hasCompletedMission(log, id)
    end)
    return ok and result == true
end

-----------------------------------
-- milestones (log in / change areas)
-----------------------------------
M.checkMilestones = function(player)
    if not M.enabled() or isBot(player) then
        return
    end

    local L     = xi.mission.log_id
    local Z     = xi.mission.id.zilart or {}
    local C     = xi.mission.id.cop or {}
    local rank  = player:getRank(player:getNation())
    local zilart = done(player, L.ZILART, Z.AWAKENING)

    if rank >= 3 then
        M.earn(player, 'Rank3', 2, 'rank 3')
    end

    if rank >= 10 then
        M.earn(player, 'Rank10', 34, 'rank 10')
    end

    if player:hasJob(xi.job.RNG) then
        M.earn(player, 'Ranger', 3, 'Ranger')
    end

    if zilart then
        M.earn(player, 'Zilart', 33, 'the Zilart missions')
    end

    if done(player, L.COP, C.DAWN) then
        M.earn(player, 'CoP', 20, 'Chains of Promathia')
    end

    if done(player, L.COP, C.THE_MOTHERCRYSTALS) then
        M.earn(player, 'Promyvion', 36, 'the Promyvions')
    end

    if xi.magic and xi.magic.spell and xi.magic.spell.FENRIR and player:hasSpell(xi.magic.spell.FENRIR) then
        M.earn(player, 'Fenrir', 10, 'Fenrir')
    end

    if player:getCharVar('TM_PVP') >= M.TETRA_PVP_MATCHES then
        M.earn(player, 'TetraPvP', 18, M.TETRA_PVP_MATCHES .. ' online Tetra Master matches')
    end

    if rank >= 10 and zilart then
        local at75 = 0
        for job = 1, 22 do
            if player:getJobLevel(job) >= 75 then
                at75 = at75 + 1
            end
        end

        if at75 >= 2 then
            M.earn(player, 'Moogle', 12, 'rank 10, Zilart and two level 75 jobs')
        end
    end
end

M.FOREVER_CRAB = 39
local VAR_FCRAB = '[Mount]FCrab'

-- the Forever crab: once per character (a character that lost it gets it back with !betagifts)
M.giveForeverCrab = function(player, force)
    if isBot(player) or not M.enabled() or M.has(player, M.FOREVER_CRAB) then
        return false
    end
    if not force and player:getCharVar(VAR_FCRAB) ~= 0 then
        return false
    end

    player:setCharVar(VAR_FCRAB, 1)
    return M.give(player, M.FOREVER_CRAB, 'a gift for the XI: Forever Offline beta')
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)

    if not zoning then
        player:timer(6000, function(p)
            pcall(M.giveForeverCrab, p)
        end)
    end

    if zoning and not isBot(player) then                 -- (riding into a new area: the mates join you mounted)
        player:timer(2000, function(p)
            pcall(M.rideLoop, p)
        end)
    end

    player:timer(4000, function(p)
        local ok, err = pcall(M.checkMilestones, p)
        if not ok then
            print('[mounts] milestones: ' .. tostring(err))
        end
    end)

    return result
end)

-----------------------------------
-- drops
-----------------------------------
m:addOverride('xi.mob.onMobDeathEx', function(mob, player, isKiller, isWeaponSkillKill)
    super(mob, player, isKiller, isWeaponSkillKill)

    local ok, err = pcall(function()
        if not M.enabled() or player == nil or not player:isPC() or mob:getMaster() ~= nil or isBot(player) then
            return
        end

        local family = mob:getFamily()

        -- Golden Bomb: count bombs
        if family == BOMB_FAMILY and player:getCharVar(VAR_SRC .. 'GoldenBomb') == 0 then
            local n = player:getCharVar(VAR_BOMB) + 1
            player:setCharVar(VAR_BOMB, n)
            if n >= BOMB_KILLS then
                M.earn(player, 'GoldenBomb', 28, BOMB_KILLS .. ' bombs')
            end
        end

        local drops = M.FAMILY_DROPS[family]
        if drops then
            for _, d in ipairs(drops) do
                local source = 'Drop' .. d[1]
                if player:getCharVar(VAR_SRC .. source) == 0 and roll(d[2]) then
                    M.earn(player, source, d[1], 'it dropped from ' .. mob:getName():gsub('_', ' '))
                end
            end
        end

        local nm = M.NM_DROPS[mob:getName()]
        if nm and not NM_ZONES_SKIPPED[mob:getZoneID()] and player:getBattlefieldID() < 0 then
            local source = 'NM' .. nm[1]
            if player:getCharVar(VAR_SRC .. source) == 0 and roll(nm[2]) then
                M.earn(player, source, nm[1], 'it dropped from ' .. mob:getName():gsub('_', ' '))
            end
        end
    end)

    if not ok then
        print('[mounts] drop: ' .. tostring(err))
    end
end)

-----------------------------------
-- battlefields
-----------------------------------
local function battlefieldWin(player, battlefield)
    local ok, err = pcall(function()
        if player == nil or not player:isPC() or isBot(player) or battlefield == nil then
            return
        end

        local entry = M.BATTLEFIELDS[battlefield:getID()]
        if not entry then
            return
        end

        local source = entry[1] == 10 and 'Fenrir' or ('BF' .. entry[1])
        if player:getCharVar(VAR_SRC .. source) == 0 and roll(entry[2]) then
            M.earn(player, source, entry[1], 'battlefield reward')
        end
    end)

    if not ok then
        print('[mounts] battlefield: ' .. tostring(err))
    end
end

m:addOverride('Battlefield.onBattlefieldWin', function(self, player, battlefield)
    super(self, player, battlefield)
    battlefieldWin(player, battlefield)
end)

m:addOverride('BattlefieldQuest.onBattlefieldWin', function(self, player, battlefield)
    super(self, player, battlefield)
    battlefieldWin(player, battlefield)
end)

-----------------------------------
-- Garrison: the first one you win
-----------------------------------
m:addOverride('xi.garrison.handleLootRolls', function(levelCap, players)
    super(levelCap, players)

    for _, player in ipairs(players or {}) do
        pcall(M.earn, player, 'Garrison', 13, 'your first Garrison')
    end
end)

-----------------------------------
-- Doll Festival: visiting a festival moogle
-----------------------------------
if xi.dollFestival and type(xi.dollFestival.moogleTrigger) == 'function' then
    m:addOverride('xi.dollFestival.moogleTrigger', function(player, npc)
        super(player, npc)

        if xi.dollFestival.isActive and xi.dollFestival.isActive() then
            player:timer(8000, function(p)
                pcall(M.earn, p, 'Doll', 27, 'the Doll Festival')
            end)
        end
    end)
end

-----------------------------------
-- hardcore milestones: one random out-of-era mount per 10 levels on a job
-----------------------------------
m:addOverride('xi.player.onPlayerLevelUp', function(player)
    super(player)

    local ok, err = pcall(function()
        local mode, H = hardcoreMode(player)
        if not M.enabled() or mode == 0 or H == nil or isBot(player) then
            return
        end

        local step = H.MILESTONE_STEP or 10
        local top  = H.MILESTONE_TOP or 70
        local job  = player:getMainJob()
        local reached = math.min(top, math.floor(player:getJobLevel(job) / step) * step)
        local paid = player:getCharVar(VAR_MS .. job)
        if reached < step or reached <= paid then
            return
        end

        player:setCharVar(VAR_MS .. job, reached)
        for _ = paid + step, reached, step do
            local pool = unowned(player, M.LATER)
            if #pool == 0 then
                break
            end
            M.give(player, pool[math.random(#pool)], 'level ' .. reached .. ' milestone')
        end
    end)

    if not ok then
        print('[mounts] milestone: ' .. tostring(err))
    end
end)

-----------------------------------
-- (2026-12-02, Dallan's tip) squad mates ride along: while you ride, every mate of yours that is not fighting, resting or
-- busy sits on a chocobo (xi.animation.CHOCOBO), and gets off when you do or when it goes into a fight. They keep your
-- pace through battle_entity.cpp UpdateSpeed: a mounted trust uses its master's speed, not the players' mount speed.
-- One check a second while you ride; it stops by itself when you are off.
-----------------------------------
local RIDE_CHECK_MS = 1000

local function rideAlong(player)
    local mounted = player:hasStatusEffect(xi.effect.MOUNTED)
    for _, mate in ipairs(player:getPartyWithTrusts() or {}) do
        if mate:getObjType() == xi.objType.TRUST then
            local master = mate:getMaster()
            if master ~= nil and master:getID() == player:getID() then
                local anim = mate:getAnimation()
                -- (2026-12-03) not a mate in a Cipher look (squad_ciphers.lua): that body is a Trust's own model, and nobody has
                -- seen one on a chocobo. It keeps your pace on foot instead (battle_entity.cpp UpdateSpeed).
                if mounted and mate:isAlive() and not mate:isEngaged() and anim == xi.animation.NONE
                    and mate:getLocalVar('SQUAD_CIPHER') == 0
                then
                    mate:setAnimation(xi.animation.CHOCOBO)
                elseif anim == xi.animation.CHOCOBO and (not mounted or mate:isEngaged() or not mate:isAlive()) then
                    mate:setAnimation(xi.animation.NONE)
                end
            end
        end
    end
    return mounted
end

function M.rideLoop(player)
    if player == nil or player:getLocalVar('[Mounts]RideLoop') == 1 then
        return
    end
    player:setLocalVar('[Mounts]RideLoop', 1)
    local function step(p)
        local ok, still = pcall(rideAlong, p)
        if ok and still then
            p:timer(RIDE_CHECK_MS, step)
        else
            if not ok then
                print('[mounts] ride along: ' .. tostring(still))
            end
            p:setLocalVar('[Mounts]RideLoop', 0)
        end
    end
    step(player)
end

-----------------------------------
-- (2026-12-18, Discord Hasuko: "rented a rental chocobo, expected squad to mount up as with /mount") The ride-along
-- started only from /mount (xi.player.onPlayerMount, below) and from riding into a new area. A rental chocobo, a
-- chocobo whistle and the chocobo companion give the Mounted effect without it, so the mates ran behind on foot. It
-- starts from the effect itself now, however you got on (M.rideLoop runs once per player whoever starts it).
-----------------------------------
m:addOverride('xi.effects.mounted.onEffectGain', function(target, effect)
    super(target, effect)

    local ok, err = pcall(function()
        if target ~= nil and target:isPC() and not isBot(target) then
            target:timer(500, function(p)
                pcall(M.rideLoop, p)
            end)
        end
    end)

    if not ok then
        print('[mounts] ride along (effect): ' .. tostring(err))
    end
end)

-----------------------------------
-- switched off: only chocobos can be ridden (the mounts you have stay, for when it's on again)
-----------------------------------
m:addOverride('xi.player.onPlayerMount', function(player)
    super(player)

    if not isBot(player) then
        player:timer(500, function(p)
            pcall(M.rideLoop, p)
        end)
    end

    if M.enabled() then
        return
    end

    local effect = player:getStatusEffect(xi.effect.MOUNTED)
    if effect and effect:getPower() ~= (xi.mount and xi.mount.CHOCOBO or 0) then
        player:delStatusEffectSilent(xi.effect.MOUNTED)
        say(player, 'Mounts are turned off on this world (launcher switch). Only chocobos can be ridden.')
    end
end)

-----------------------------------
-- !mounts
-----------------------------------
local cmd = {}
cmd.cmdprops = { permission = 0, parameters = '' }

cmd.onTrigger = function(player)
    if not M.enabled() then
        say(player, 'Mounts are turned off on this world (launcher switch). Chocobos can still be ridden.')
        return
    end

    local have, missing = {}, {}
    for id = 2, 39 do
        if M.has(player, id) then
            -- (2026-12-05, Hyperion) the game's own /mount knows the Forever crab by its client name
            have[#have + 1] = id == M.FOREVER_CRAB and (M.NAMES[id] .. ' (/mount "Bubble Crab")') or M.NAMES[id]
        end
    end

    for _, id in ipairs(M.ORDER) do
        if not M.has(player, id) and M.HOW[id] then
            missing[#missing + 1] = M.NAMES[id] .. ': ' .. M.HOW[id]
        end
    end

    say(player, string.format('Mounts (%d): %s', #have, #have > 0 and table.concat(have, ', ') or 'none yet'))
    if not player:hasKeyItem(xi.keyItem.CHOCOBO_LICENSE) then
        say(player, 'You need a Chocobo License (and level 20) to ride any of them.')
    end
    if not player:hasItem(15533) and not player:hasItem(23875) then
        say(player, 'Mounts are called with a Chocobo Whistle (one charge a ride): raise and register a chocobo at a stable to get one.')
    end

    if isRandomized(player) then
        say(player, 'Randomized: every source gives you a random mount you don\'t have yet.')
    end

    for i, line in ipairs(missing) do
        if i > 12 then
            say(player, string.format('... and %d more.', #missing - 12))
            break
        end
        say(player, line)
    end

    local mode = hardcoreMode(player)
    if mode ~= 0 then
        say(player, 'Hardcore: every 10 levels on a job also gives a random rare mount.')
    end
end

xi.module.registerCommand('mounts', cmd)

return m
