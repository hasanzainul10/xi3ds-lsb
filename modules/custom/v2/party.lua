-----------------------------------
-- Squadmates V2: the party services (Squadmates V2 design, sections 4.2 and 4.3)
--
-- modules/custom/v2 is V2's own home. Invited bots are on V2 from the first day, so bot code (bots.lua, bots_*.lua,
-- bot_*.lua) and every file in this folder reach the squad's shared party services ONLY through xi.v2.party, never
-- through xi.squad directly. What a party with V1 squad mates and invited bots needs in common stays one copy in the
-- squad files; this table is the door to it, and SHARED below is the whole list:
--   the camp and who pulls      campInfo, campApply, campRestOn, campKeep, campNextPull, campPullStop,
--                               campDragSpot, campPullEnd
--   who answers a request       lineTaken, requestsOn, requestTaken, requestClaim, requestRelease, requestRead (the words of a line)
--   passing on chat             onBotSay, shell, tellMate (2026-12-23: its own player's tell to a squadmate's character is
--                               the squad chat's to answer, as party chat is: modules/custom/lua/squad_tell.lua)
--   a Rule Set into rules       spawnRules, profileFor, profileFromRules
--   a Blue Mage's blue magic    blueSet, blueLearn
--   how a mate looks            lookOf
--   towns                       townWait
--   idle life                   idleEmote (the squad option Idle, !squad idle)
--   gear given to a squad mate  gearOffer, gearTaken (2026-12-12: Classic's rules, the "you keep the item" switch too)
--   exp paid into a record      grantExp (step 3, the owner 2026-12-11: a squadmate body earns by the squad's rules,
--                               with the squad's level-up lines; modules/custom/v2/body.lua)
-- (Attack and party orders, xi.bots.squadOrder / partyOrder, are bot code already.)
--
-- Loaded by the bot files: require('modules/custom/v2/party') (not through init.txt, so there is one copy).
-- A name is looked up in xi.squad when it is used, so the load order does not matter and a world without the squad
-- module simply gets nil (as the old "xi.squad and xi.squad.x" checks did). A name that is not on the list also gives
-- nil, with one line in the log: adding to the list is a decision (modules/custom/tests/test_v2_boundaries.lua checks
-- that V2 code uses no other name, no closed V1 part and never asks whether a member is a squad mate).
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}

xi.v2.SHARED =
{
    campInfo         = true,
    campApply        = true,
    campRestOn       = true,
    campKeep         = true, -- (2026-12-12) the camp's upkeep without a Trust mate
    campNextPull     = true, -- (2026-12-12) the puller's next monster, by the camp's rules (who is ready, Next pull at)
    campPullStop     = true, -- (2026-12-12) give this pull up: too far, or the camp is attacked
    campDragSpot     = true, -- (2026-12-12) where to run to bring in a monster that stopped short
    campPullEnd      = true,
    lineTaken        = true,
    requestsOn       = true,
    alliancesOn      = true, -- (2026-12-14) the master switch of alliances (squad.lua): bots.lua, bots_party.lua, pace.lua ask it
    requestsMore     = true, -- (2026-12-14) "!sqreq more": bots.lua asks it before a Teleport in party chat costs the shout's price (G11)
    requestTaken     = true,
    requestClaim     = true, -- (2026-12-12) a bot took it: no Classic squad mate casts it too
    requestRelease   = true,
    requestRead      = true,
    onBotSay         = true,
    shell            = true,
    spawnRules       = true,
    profileFor       = true,
    profileFromRules = true,
    blueSet          = true, -- (2026-12-12) the set its owner chose (!squad blu)
    blueLearn        = true, -- (2026-12-12) what it learns from a monster goes to its owner's squad
    lookOf           = true, -- (2026-12-12) the look its owner chose (!squad lockstyle)
    townWait         = true, -- (2026-12-12) it goes home instead of into a town (!squad town on)
    idleEmote        = true, -- (2026-12-17) a calm emote while its player stands still: whose turn it is, by the squad's option Idle
    gearOffer        = true, -- (2026-12-12) gear offered to a squad mate: stays with the giver, or is used up
    gearTaken        = true, -- (2026-12-12) that gear was used up: it is the squad's now
    grantExp         = true,
    command          = true, -- (2026-12-14) !squad for a job asked in chat: the record changes as from the menu (bot_job_request.lua)
    jobAllowed       = true, -- (2026-12-14) whether !squad job / sub would take a job: a request is checked whole first
    tellMate         = true, -- (2026-12-23) a tell from its own player to a squadmate's character: the squad's chat answers it (bots_chat.lua)
}

local warned = {}

xi.v2.party = setmetatable({}, {
    __index = function(_, name)
        if not xi.v2.SHARED[name] then
            if not warned[name] then
                warned[name] = true
                print(string.format('[v2] xi.v2.party.%s is not a shared party service (modules/custom/v2/party.lua)', tostring(name)))
            end

            return nil
        end

        local squad = rawget(xi, 'squad')
        return type(squad) == 'table' and squad[name] or nil
    end,

    __newindex = function(_, name)
        error('xi.v2.party is read only (' .. tostring(name) .. '): the services live in the squad files', 2)
    end,
})
