-----------------------------------
-- Squadmates V2: control and perks (Squadmates V2 design, sections 3.2 and 3.3; step 3)
--
-- Behaviour code never asks "is this a squad mate?". It asks one of two closed lists instead:
--   * control: who decides over something of this member (3.2). xi.v2.member.control(entity, what) -> 'owner' | 'self'
--       gear   who chooses what it wears             squad mate: its owner (an outfit per job)   invited bot: itself
--       away   what it does when not in your party   squad mate: rests until called              invited bot: lives its life
--     Each is a SETTING per squad mate from the start (design 3.2: autonomy comes later without a rewrite): on its owner,
--     SQUAD_AUTOG_<mate id> (gear) and SQUAD_AUTOL_<mate id> (away), 0 = the owner decides (the default), 1 = itself.
--     Nothing sets them yet (no menu); they are named like every per-mate setting, so backups and co-op visits carry them.
--   * perks: comforts a squad mate gets (3.3). xi.v2.member.perk(entity, name) -> true | false
--     World options: the launcher's own switch per perk (2026-12-14), from an older launcher the preset "Squadmate
--     comforts" (all on) or "Normal rules" (all off but M.IN_EVERY_PRESET), and a GM's setting per perk (M.worldOn). Always OFF for everyone who is not a squad mate's body. A name not on the list is false, with
--     one line in the log.
--   * entry waivers (alliances): what is not asked of any AI member, bot or squadmate, entering content with you.
--     xi.v2.member.waived(name) -> true | false, per preset in M.WAIVERS (or the launcher's own switch, when it names one),
--     a GM's setting as for a perk.
-- And where its settings live: xi.v2.member.settingsId(entity, leader) -> the id the leader's SQUAD_*_<id> settings for
-- this member are stored under: a squad mate's card (squad_mate.id), so the card and the body read ONE set of
-- settings (no copy between the mate id and the character id any more); otherwise as before (the character id, or the
-- player's own id, xi.squad.memberId).
--
-- This is the ONE file that knows which bodies are squad mates (the recruit record, squad_recruits.lua):
-- modules/custom/tests/test_v2_boundaries.lua refuses the question anywhere else in V2 code.
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.member = xi.v2.member or {}
local M = xi.v2.member

M.CONTROL =
{
    gear = 'SQUAD_AUTOG_',
    away = 'SQUAD_AUTOL_',
    -- (2026-12-14, design 3.2 "Job: you choose") a job asked of it in chat changes its squad record (bot_job_request.lua)
    job  = 'SQUAD_AUTOJ_',
}

-- design 3.3, in the order of its table
M.PERKS =
{
    supplies      = true, -- food, juice, medicine, the items its Use item rules ask for, ammunition, ninja tools, cards and jugs are free (world levels 1-2)
    sharedGear    = true, -- one collection, worn by many
    spells        = true, -- all by level, or one scroll teaches the squad
    maxSkills     = true, -- skills at their maximum (laid over its own, never written)
    keepLevel     = true, -- a fall costs exp, never a level
    -- (2026-12-20, the owner) "callBack" (back after a fall when you call it) is retired: a call releases every fallen member
    -- now (call_timer.lua T.releaseOnCall). A saved callBack in perks_config.lua or a GM's [V2]Perk_callBack is never read
    fastRest      = true, -- rests fast
    noShare       = true, -- takes no share of gil and drops
    ownerMerits   = true, -- yours replace its own (3.4)
    ownerProgress = true, -- your limit breaks, quested weapon skills and open jobs (laid over, never written)
    jobAnywhere   = true, -- changes jobs anywhere
    levelLimit    = true, -- never above your level
    noAfflictor   = true, -- (2026-12-14, Discord Jaymz) the Curse in Beadeaux spares it, as it spared a trust (late/beadeaux_squad_curse.lua)
    unseen        = true, -- (2026-12-11) monsters don't notice it, as a trust (a fight it is in counts it as before)
}

-- (step 4) every perk off at once, whatever the world says: the twin tests (design 4.5.2, tests/test_v2_twins.lua)
M.allOff = M.allOff or false

-- (step 5) the perks are WORLD options (design 3.3). Two presets; the world's preset comes from the launcher
-- (modules/custom/lua/perks_config.lua, written at every PLAY: { preset = 'comforts' | 'normal' }, read once when the
-- server starts, so a change takes effect at the next PLAY as the other world rules do). A GM may set one perk apart
-- from the preset (!recruit perk <name> on | off | preset): the server variable '[V2]Perk_<name>', 1 on, 2 off, 0 the
-- preset. Without a config file the world is on "Squadmate comforts" (the suggested default).
M.PRESETS =
{
    comforts = 'Squadmate comforts',
    normal   = 'Normal rules',
}
M.CHOSEN = 'chosen' -- M.preset() when some of the launcher's switches are on and some are off
M.session = M.session or {}
-- (2026-12-13, Discord Yenkei) which gear a squad mate may wear is the world's gear mode and nothing else: all gear, the
-- gear you gave the squad, or Squad bags (its own bag; squad_recruit_kit.lua asks K.levelThree first). With "Normal rules"
-- a trade still unlocked gear for the squad, but no squad mate's body ever put it on. Only a GM's own setting turns it off.
M.IN_EVERY_PRESET = { sharedGear = true }
-- (2026-12-14, alliances) entry waivers: what is not asked of an AI member (a squadmate's body or a bot player) when it
-- comes into content with you (modules/custom/lua/alliance_entry.lua; loaded only with SQUAD_ALLIANCES on). Perks of the
-- same two presets, with a GM's own setting each (!recruit perk <name> on | off | preset; on = waived), but asked with
-- M.waived, never M.perk: they hold for bots as for squadmates, and they keep a value under "Normal rules". The values are
-- the owner's decision "for now" (a bot cannot earn story access yet); changing what a preset waives is one value here.
--   allianceStory       Dynamis: the area's own entry check (entry_era.lua checkEntryRequirements: the Vial of Shrouded
--                       Sand, the Hydra Corps key items, the slivers, Chains of Promathia "Darkness Named"). A battlefield
--                       in a formed alliance: the content's own checkRequirements (missions, quests, key items; not Limbus).
--                       Not waived: the member stays outside and you are told why.
--   allianceLimbusKeys  Limbus in a formed alliance: the Cosmo-Cleanse and the card. Not waived: a member without them
--                       waits outside, and gets its Cosmo-Cleanse at Sagheera when you get yours (allianceFree decides
--                       whether it pays and waits).
--   allianceFree        a member's own gil and own wait: no Cosmo-Cleanse price or wait, and its own Dynamis wait does
--                       not keep it out. Not waived: it pays with its own gil, and its own wait keeps it out.
M.WAIVERS =
{
    allianceStory      = { comforts = true, normal = true  },
    allianceLimbusKeys = { comforts = true, normal = true  },
    allianceFree       = { comforts = true, normal = false },
}
M.WAIVER_ORDER = { 'allianceStory', 'allianceLimbusKeys', 'allianceFree' }
M.CONFIG_PATH = M.CONFIG_PATH or 'modules/custom/lua/perks_config'
M.PERK_VAR = '[V2]Perk_'

-- (2026-12-14, the owner; Discord tealeah) the launcher has a switch per perk: perks_config.lua perks = { <name> = true |
-- false }. The preset is then only a word for how they stand, and a GM's own setting holds until the next PLAY (kept in
-- memory, M.session): one kept in the world would leave a switch in the launcher that does nothing. Without perks in the
-- file (an older launcher) everything is as before, the GM's settings in the world's variables too.
local preset = nil
local chosen = nil
-- (2026-12-11, Hurami) the launcher's switch "Monsters notice squad mates" (perks_config.lua notice = true): the perk
-- "unseen" is then off whatever the preset says; a GM's own setting for the perk still comes first
local notice = false

M.preset = function()
    if preset == nil then
        local ok, cfg = pcall(require, M.CONFIG_PATH)
        local want = ok and type(cfg) == 'table' and cfg.preset or nil
        preset = M.PRESETS[want] and want or 'comforts'
        notice = ok and type(cfg) == 'table' and cfg.notice == true
        chosen = ok and type(cfg) == 'table' and type(cfg.perks) == 'table' and cfg.perks or nil
        if chosen then
            local on, off = 0, 0
            for name in pairs(M.PERKS) do
                if chosen[name] == true then
                    on = on + 1
                elseif chosen[name] == false then
                    off = off + 1
                end
            end

            preset = (off == 0 and 'comforts') or (on == 0 and 'normal') or 'chosen'
        end
    end

    return preset
end

-- (tests, and the GM command's "preset" answer) read the config file again
M.reload = function()
    preset, chosen = nil, nil
    M.session = {}
    package.loaded[M.CONFIG_PATH] = nil
    return M.preset()
end

-- (step 5b, performance) a GM's settings are read from the database at most every M.OVERRIDE_KEEP_S seconds per perk:
-- GetServerVariable is one SQL query, and a perk is asked at every pass of every body and at every share of the loot.
-- !recruit perk (R.setPerk) forgets them at once, so a GM's change is never late.
M.OVERRIDE_KEEP_S = M.OVERRIDE_KEEP_S or 10
M.reads = M.reads or 0 -- (!recruit perf: database reads for perks)
local overrides = {} -- [name] = { value, until }

M.forget = function()
    overrides = {}
end

-- does the launcher have a switch per perk? (a GM's own setting then holds until the next PLAY)
M.perPerk = function()
    M.preset()
    return chosen ~= nil
end

-- (GM, !recruit perk) want: 'on' | 'off' | 'preset'
M.setOverride = function(name, want)
    if M.perPerk() then
        M.session[name] = (want == 'on' or want == 'off') and want or nil
        return true
    end

    if type(SetServerVariable) ~= 'function' then
        return false
    end

    SetServerVariable(M.PERK_VAR .. name, (want == 'on' and 1) or (want == 'off' and 2) or 0)
    M.forget() -- (step 5b: the kept answers go, so the change counts at once)
    return true
end

-- what a GM set for one perk: 'on' | 'off' | nil (the launcher's choice)
M.override = function(name)
    if M.perPerk() then
        return M.session[name]
    end

    if type(GetServerVariable) ~= 'function' then
        return nil
    end

    local now = os.time()
    local kept = overrides[name]
    local v = (kept and now < kept[2]) and kept[1] or nil
    if v == nil then
        local ok, read = pcall(GetServerVariable, M.PERK_VAR .. tostring(name))
        v = ok and tonumber(read) or 0
        overrides[name] = { v, now + M.OVERRIDE_KEEP_S }
        M.reads = M.reads + 1
    end

    return (v == 1 and 'on') or (v == 2 and 'off') or nil
end

-- is this perk on in this world (for a squad mate's body)?
M.worldOn = function(name)
    if not M.PERKS[name] then
        return false
    end

    local own = M.override(name)
    if own ~= nil then
        return own == 'on'
    end

    local on = M.preset() == 'comforts' or M.IN_EVERY_PRESET[name] == true
    if name == 'unseen' and notice then
        return false
    end

    if chosen then
        -- (a perk the launcher does not name is on: the squad's gear, "Monsters don't notice it" (notice), a newer server's)
        return chosen[name] ~= false
    end

    return on
end

local warned = {}

local function recruits()
    local r = rawget(xi, 'recruits')
    return type(r) == 'table' and r or nil
end

-- the card a body is built from: mate id and owner id, or nil (not a squad mate's body). entity: a character in the
-- world, or a character id (a bot that is offline: the roster). Every function below takes either.
M.cardOf = function(entity)
    if entity == nil then
        return nil
    end

    local okI, id = true, entity
    if type(entity) ~= 'number' then
        okI, id = pcall(entity.getID, entity)
    end

    local R = recruits()
    if not okI or not R or type(R.mateOf) ~= 'function' or type(R.ownerOf) ~= 'function' then
        return nil
    end

    local okM, mateId = pcall(R.mateOf, id)
    local okO, ownerId = pcall(R.ownerOf, id)
    mateId = okM and tonumber(mateId) or nil
    ownerId = okO and tonumber(ownerId) or nil
    if not mateId or mateId == 0 or not ownerId or ownerId == 0 then
        return nil
    end

    return mateId, ownerId
end

-- the player who holds this character: a squad mate's body, or one whose card is still to come (a recruit's first
-- pass) or whose release is still being settled (its things going back). -> owner id | nil
M.heldBy = function(entity)
    if entity == nil then
        return nil
    end

    local okI, id = true, entity
    if type(entity) ~= 'number' then
        okI, id = pcall(entity.getID, entity)
    end

    local R = recruits()
    if not okI or not R or type(R.ownerOf) ~= 'function' then
        return nil
    end

    local ok, ownerId = pcall(R.ownerOf, id)
    ownerId = ok and tonumber(ownerId) or nil
    return (ownerId and ownerId ~= 0) and ownerId or nil
end

-- A visiting card is marked at enlistment, including after a passport is renumbered.
-- Keep its claim while the visitor is between zones. A local second window has no such mark.
M.visitorOwner = function(id)
    local R = recruits()
    local entry = R and type(R.loadState) == 'function' and R.loadState()[id] or nil
    if
        entry and entry.g == 1 and entry.off ~= 1 and
        (entry.owner or 0) > 0 and (entry.mate or 0) > 0
    then
        return entry.owner, entry.on
    end

    return nil
end

-- In an ordinary party a visitor's own member follows the visitor and uses that card's Gambits.
-- A claimed member with no matching player present waits instead of following the host.
M.visitorController = function(bot)
    local id, name = M.visitorOwner(bot:getID())
    if not id then
        return false, nil
    end

    local owner = GetPlayerByID(id)
    local coop = rawget(xi, 'coop')
    if
        owner == nil or BotIsBot(id) or
        not (coop and coop.isGuest and coop.isGuest(owner)) or
        (name and name ~= '' and name ~= string.gsub(owner:getName(), '[^%a]', ''))
    then
        return true, nil
    end

    for _, member in pairs(bot:getParty() or {}) do
        if member:getID() == id then
            return true, owner
        end
    end

    return true, nil
end

-- is this the one the camp sends out to pull? camp.pullerBot: a character's id, camp.puller: the card id of a Classic
-- squad mate. A camp that names nobody: yes, whoever has the monster on it
M.isCampPuller = function(camp, entity)
    if camp.pullerBot then
        return camp.pullerBot == entity:getID()
    end

    return (camp.puller or 0) == 0 or entity:getLocalVar('SQUAD_ID') == camp.puller
end

M.settingsId = function(entity, leader)
    local mateId, ownerId = M.cardOf(entity)
    if mateId and (leader == nil or leader:getID() == ownerId) then
        return mateId
    end

    if type(entity) == 'number' then
        return entity
    end

    local squad = rawget(xi, 'squad')
    if type(squad) == 'table' and type(squad.memberId) == 'function' then
        return squad.memberId(entity, leader)
    end

    return entity:getID()
end

M.control = function(entity, what)
    local prefix = M.CONTROL[what]
    if not prefix then
        if not warned['control ' .. tostring(what)] then
            warned['control ' .. tostring(what)] = true
            print(string.format('[v2] xi.v2.member.control: "%s" is not on the control list (modules/custom/v2/member.lua)', tostring(what)))
        end

        return 'self'
    end

    local ownerId = M.heldBy(entity)
    if not ownerId then
        return 'self'
    end

    local mateId = M.cardOf(entity)
    if not mateId then
        return 'owner' -- (no card yet, or its release is being settled: no setting to read, its owner holds it)
    end

    -- (an owner who is not in the world: its choice cannot be read now, so the default, its owner decides)
    local owner = type(GetPlayerByID) == 'function' and GetPlayerByID(ownerId) or nil
    local ok, own = pcall(function()
        return owner and owner:getCharVar(prefix .. mateId) or 0
    end)

    return (ok and own == 1) and 'self' or 'owner'
end

M.perk = function(entity, name)
    if not M.PERKS[name] then
        if not warned['perk ' .. tostring(name)] then
            warned['perk ' .. tostring(name)] = true
            print(string.format('[v2] xi.v2.member.perk: "%s" is not on the perk list (modules/custom/v2/member.lua)', tostring(name)))
        end

        return false
    end

    if M.allOff or not M.worldOn(name) then
        return false
    end

    return M.heldBy(entity) ~= nil
end

-- (2026-12-19, Discord Euthice: "I have it selected to prevent squadmates from leveling down, but they just did when
-- dying") asked by the game at a fall that would cost a level (charutils.cpp DelExperiencePoints, through
-- luautils::KeepsLevelOnFall): true = the perk "Never lose a level" holds for this body, so the game takes the exp it
-- has in its level and keeps the level. The squad record is charged as before (squad_recruits.lua R.chargeFall).
-- False for every character that is not a squad mate's body, and with the perk off: the game's own rule.
M.keepsLevel = function(entity)
    local ok, on = pcall(M.perk, entity, 'keepLevel')
    return ok and on == true
end

-- is this entry rule waived for every AI member in this world (M.WAIVERS)? A GM's own setting first, then the preset.
-- A name not on the list is false (not waived), with one line in the log
M.waived = function(name)
    local values = M.WAIVERS[name]
    if values == nil then
        local key = string.format('waiver %s', tostring(name))
        if not warned[key] then
            warned[key] = true
            print(string.format('[v2] xi.v2.member.waived: "%s" is not on the waiver list (modules/custom/v2/member.lua)', tostring(name)))
        end

        return false
    end

    local own = M.override(name)
    if own ~= nil then
        return own == 'on'
    end

    -- (v0.4.27: the launcher's switch per perk) a waiver the launcher names (perks_config.lua perks) is its own switch; one it
    -- does not name follows the preset, and with the launcher's own choices ("chosen") the "Squadmate comforts" value
    local word = M.preset()
    if chosen ~= nil and type(chosen[name]) == 'boolean' then
        return chosen[name]
    end

    if values[word] == nil then
        word = 'comforts'
    end

    return values[word] == true
end

return M
