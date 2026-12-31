-----------------------------------
-- Gambits-only plan, phase 2c: pet commands as Rule Set rows (XI: Forever Offline).
--
-- A rule { 'pet', COMMAND } of a squad mate's Rule Set (squad_rulesets.lua R.PET_COMMANDS; gambits.lua ai.pet) decides WHEN
-- something is done with the mate's pet. The engine (G_REACTION::PET) asks this file through the listener SQUAD_PET_REQUEST
-- (squad.lua squadSpawn); this file only carries the command out, by the game's rules, and answers in the mate's local var
-- SQUAD_PET_DONE (1 = done: the rule's wait starts; 0 = not now).
--
--   CALL      the pet comes out: a Beastmaster's jug pet (level 3: out of a jug in its bag), a Dragoon's wyvern, a
--             Puppetmaster's automaton (her setup: frame, head, attachments). Never in a cutscene or while you ride (the
--             automaton). (owner, 2026-12-07) How soon a fallen pet comes back is the rule's own wait (the Stock sets: 120 s),
--             not a wait of the squad's; a Call may name the jug pet (a Beastmaster) or the avatar (a Summoner).
--   FIGHT     the pet is sent at the mate's enemy (Fight / Deploy); a pet on another enemy is sent over.
--   HEEL      the pet stops fighting and comes back (Heel / Retrieve).
--   REWARD    a Beastmaster tends its pet (what Reward does; level 3: pet food from its bag); how often is the rule's wait.
--   REPAIR    a Puppetmaster repairs her automaton (level 15); how often is the rule's wait.
--   RELEASE   the pet is sent away (Leave / Dismiss / Deactivate).
--   MANEUVER  a Puppetmaster uses the next missing maneuver of her setup (which ones: her puppet setup; when: the rule), or
--             the maneuver the rule names.
--
-- Which pet and how it is built are settings, not rules: the jug of its level (or its bag), !squad puppet for the automaton.
-- A Summoner's avatar: Call (the avatar of its Summoner settings; Auto = the one the enemy is weakest to), Fight, Heel and
-- Release. With a pet command in its set the Summoner settings no longer call, send or release the avatar by themselves;
-- an avatar a Blood Pact needs is still called for it.
-- (owner, 2026-12-07: pet behaviour wholly in Gambits) a mate with a set (its own or the Stock set) gets its pet ONLY from
-- these commands (local var SQUAD_PET_BYRULES = 1): the squad's own pet loops (squad.lua petTick, squad_puppet.lua PU.tick)
-- decide nothing for it, also when the set holds no pet command. They still run for a mate with no set at all (no Stock
-- sets file) and on an older map server.
-- This file defines no globals; squad.lua loads it with require.
-----------------------------------
local P = {}

P.COMMANDS = { CALL = 1, FIGHT = 2, HEEL = 3, REWARD = 4, REPAIR = 5, RELEASE = 6, MANEUVER = 7 }
P.JOB = { BST = 9, DRG = 14, SMN = 15, PUP = 18 }

local function hasPet(mob)
    local fn = rawget(_G, 'SquadHasPet')
    if type(fn) == 'function' then
        local ok, has = pcall(fn, mob)
        return ok and has == true
    end

    local ok, pet = pcall(function() return mob:getPet() end)
    return ok and pet ~= nil
end

local function petOf(mob)
    local ok, pet = pcall(function() return mob:getPet() end)
    return ok and pet or nil
end

local function squadSteps()
    local steps = type(xi) == 'table' and type(xi.squad) == 'table' and xi.squad.petRule or nil
    return type(steps) == 'table' and steps or nil
end

local function puppet()
    local PU = rawget(_G, 'SQUAD_PUPPET')
    return type(PU) == 'table' and PU or nil
end

-- (owner, 2026-12-07) the engine's number is command + 16 * index for a named command (squad_rulesets.lua R.petArg): the
-- jug pet or avatar a Call names, the element a Maneuver names. Returns command, name (or nil).
P.WHICH_STEP = 16
P.JUGS = { 'COURIER_CARRIE', 'HARE_FAMILIAR', 'SHEEP_FAMILIAR', 'CRAB_FAMILIAR', 'TIGER_FAMILIAR', 'FLOWERPOT_BILL', 'FLYTRAP_FAMILIAR',
           'LIZARD_FAMILIAR', 'MAYFLY_FAMILIAR', 'EFT_FAMILIAR', 'BEETLE_FAMILIAR', 'ANTLION_FAMILIAR', 'MITE_FAMILIAR', 'KEENEARED_STEFFI',
           'LULLABY_MELODIA', 'FLOWERPOT_BEN', 'SABER_SIRAVARDE', 'SHELLBUSTER_OROB', 'COLDBLOOD_COMO', 'VORACIOUS_AUDREY', 'AMBUSHER_ALLIE',
           'PANZER_GALAHAD', 'LIFEDRINKER_LARS', 'CHOPSUEY_CHUCKY', 'AMIGO_SABOTENDER' }
P.AVATARS = { 'CARBUNCLE', 'IFRIT', 'TITAN', 'LEVIATHAN', 'GARUDA', 'SHIVA', 'RAMUH', 'FENRIR', 'DIABOLOS' }
function P.split(arg)
    arg = tonumber(arg) or 0
    local command, index = arg % P.WHICH_STEP, math.floor(arg / P.WHICH_STEP)
    if index == 0 then
        return command, nil
    elseif command == P.COMMANDS.CALL then
        return command, index > 100 and P.AVATARS[index - 100] or P.JUGS[index]
    elseif command == P.COMMANDS.MANEUVER then
        return command, (index >= 1 and index <= 8) and index or nil
    end

    return command, nil
end

-- the command for this mate; returns true when something was done. command: the engine's number (P.split)
function P.run(mob, command)
    local which
    command, which = P.split(command)
    local job = mob:getMainJob()
    local master = mob:getMaster()
    if master == nil then
        return false
    end

    -- a Summoner's avatar: called by its Summoner settings' choice, released by squad_summoner.lua (its own bookkeeping)
    if job == P.JOB.SMN then
        local S = type(xi) == 'table' and type(xi.squad) == 'table' and xi.squad.summoner or nil
        if type(S) ~= 'table' then
            return false
        end

        if command == P.COMMANDS.CALL then
            local has = type(xi.squad.avatarHas) == 'function' and xi.squad.avatarHas(master) or nil
            local target = mob:getTarget()
            return type(S.ruleCall) == 'function'
                and S.ruleCall(mob, master, (target ~= nil and target:isAlive()) and target or nil, GetSystemTime(), has, which) == true
        elseif command == P.COMMANDS.RELEASE then
            if not hasPet(mob) then
                return false
            end

            S.release(mob, 'a pet command')
            return true
        elseif command ~= P.COMMANDS.FIGHT and command ~= P.COMMANDS.HEEL then
            return false
        end
    end

    if command == P.COMMANDS.CALL then
        if hasPet(mob) then
            return false
        end

        if job == P.JOB.PUP then
            local PU = puppet()
            return PU ~= nil and type(PU.ruleCall) == 'function' and PU.ruleCall(master, mob, true) == true
        end

        -- (the rule's own wait paces it: byRule; a Beastmaster's Call may name its jug pet)
        local steps = squadSteps()
        return steps ~= nil and type(steps.call) == 'function' and steps.call(mob, { byRule = true, jug = which }) == true
    elseif command == P.COMMANDS.FIGHT then
        local target = mob:getTarget()
        if not hasPet(mob) or target == nil or not target:isAlive() then
            return false
        end

        local pet = petOf(mob)
        local petTarget = pet and pet:getTarget() or nil
        if petTarget ~= nil and petTarget:getID() == target:getID() then
            return false -- (already on it)
        end

        if petTarget == nil and type(rawget(_G, 'SquadPetAttack')) == 'function' then
            pcall(SquadPetAttack, mob, target) -- (an idle pet)
        else
            pcall(function() mob:petAttack(target) end) -- (a pet on another enemy)
        end

        return true
    elseif command == P.COMMANDS.HEEL then
        local pet = petOf(mob)
        if pet == nil or pet:getTarget() == nil then
            return false
        end

        local ok = pcall(function() mob:petRetreat() end)
        return ok
    elseif command == P.COMMANDS.REWARD then
        local steps = squadSteps()
        return job == P.JOB.BST and steps ~= nil and type(steps.tend) == 'function' and steps.tend(mob, true, true) == true
    elseif command == P.COMMANDS.REPAIR then
        local PU = puppet()
        return job == P.JOB.PUP and PU ~= nil and type(PU.ruleRepair) == 'function' and PU.ruleRepair(master, mob, nil, true) == true
    elseif command == P.COMMANDS.RELEASE then
        if not hasPet(mob) then
            return false
        end

        local PU = puppet()
        if job == P.JOB.PUP and PU ~= nil and type(PU.recall) == 'function' then
            PU.recall(mob, 3)
            return true
        end

        local ok = pcall(function() mob:despawnPet() end)
        return ok
    elseif command == P.COMMANDS.MANEUVER then
        local PU = puppet()
        return job == P.JOB.PUP and PU ~= nil and type(PU.ruleManeuver) == 'function' and PU.ruleManeuver(master, mob, which) == true
    end

    return false
end

-- the listener's entry: never lets an error out, always answers
function P.onRequest(mob, command)
    local ok, done = pcall(P.run, mob, tonumber(command) or 0)
    if not ok then
        print('[squad] pet command failed: ' .. tostring(done))
    end

    mob:setLocalVar('SQUAD_PET_DONE', (ok and done == true) and 1 or 0)
end

return P
