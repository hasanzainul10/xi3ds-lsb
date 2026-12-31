-----------------------------------
-- FFXI Offline: bot players (step 4.1 + 4.2 roster). The C++ side is modules/custom/cpp/bots.cpp; the roster and
-- town life are in bots_life.lua, hunting in bots_hunt.lua, personalities + crafting + HELM + auction house in bots_craft.lua,
-- quests + nation missions in bots_quests.lua (launcher: CONFIG > Rates > "Bot players", "Bot roster", "Bots online").
--
-- Bots are real characters (own accounts, accounts from 21000000, characters from 16000000; your squad mates are not touched). A bot plays
-- through the same packets a game client sends, so to the server - and to your game - it is a real player:
-- white name, /check, /sea, party list, real exp and claims.
--
-- In game (any of your characters):
--   !bots                         roster status (how many, how many online, in this area)
--   !bots list                    every bot and who is online
--   !bots online <0-1500>           how many are on at a time, right now (the launcher value is used again at the next PLAY)
--   !bots on / off                the roster logs in / everyone logs out (until the next PLAY)
--   !bots hunt <Name>             send a bot out hunting now (to watch it: !bots where <Name>)
--   !bots where <Name>            which area a bot is in, its level, what it is doing, its personality and gil
--   !bots craft|gather|market|fish <Name>   send a bot to craft / gather (HELM) / visit the auction house / fish now
--   !bots quest <Name> [mission]  send a bot on a quest (or its next nation mission) now
--   !bots news                    what the bots did while you were away (levels, ranks, crafts, new jobs)
--   !bots growth off|realistic|fast   how fast they grow while you are away (until the next PLAY)
--   !bots create <Name> [race] [job]   a new bot standing next to you
--                                 race: humem humef elvm elvf tarum taruf mithra galka   job: WAR MNK WHM BLM RDM THF
--   !bots login <Name|all>        log a bot in where it was last     !bots logout <Name|all>
--   !bots come <Name>             the bot comes to you (same area: it runs; other area: it teleports)
--   !bots say <Name> <text>       the bot says something
--   !bots invite <Name>           the bot sends YOU a party invite (answer with /join); it then makes you the leader
--   !bots party                   the bot players in your party and the Rule Set each one uses
--   !bots gambit <Name> <num|off> a Rule Set (Gambits) of the bot's job while it is in your party (the Squads menu's Bots tab)
--   !bots set <Name> role auto|tank|melee|mage|ranged   /   range job|melee|mid|far   (while it is in your party)
-- When you change area, a following bot comes after you about 5 seconds later.
-- Party: invite a bot as you invite anyone (/pcmd add Name), or !bots invite Name. Trusts (your squad) and players
-- cannot share a party: dismiss the squad first. It accepts, follows you, and attacks what you attack.
-- In party chat: "follow" / "stay" / "attack" (your target) / "stop".
-----------------------------------
require('modules/module_utils')
require('modules/custom/v2/party') -- (Squadmates V2) xi.v2.party: the squad's shared party services, the only way in
require('modules/custom/v2/arena') -- (Squadmates V2, 2026-12-12) xi.v2.arena: in a battlefield with you
require('modules/custom/v2/pace') -- (Squadmates V2, 2026-12-13) xi.v2.pace: keeps up with you
require('modules/custom/v2/words') -- (Squadmates V2, 2026-12-12) xi.v2.words: one reading of a party chat line
require('modules/custom/v2/requests') -- (Squadmates V2) xi.v2.requests: what you ask for in party chat
require('modules/custom/v2/chain') -- (Squadmates V2, 2026-12-26) xi.v2.chain: "elemental seal then sleepga"
require('modules/custom/lua/call_timer') -- (2026-12-19) xi.callTimer: the call/death timer, the time a member travels to you
pcall(require, 'modules/custom/lua/nav_guard') -- (xi.navguard: keeps units out of walls, nav_guard.lua)
-----------------------------------
local m = Module:new('bot_players') -- (module names need 5+ letters)

xi.bots = xi.bots or {}

-- (2026-12-23, Discord Hasuko "Squad no longer responds to squad attack") the monster with this targid in who's area, or nil. A
-- monster made while the server runs (Horro's slimes, Garrison ...) has a targid from 0x700 to 0x8FF, and its id is 0x100
-- further on (zone_entities.cpp AssignDynamicTargIDandLongID). With zone * 4096 + targid as the id, those from 0x800 on were
-- not found (or another one was): the order was dropped at the next turn, once an area had made 256 of them since the
-- server started. In an instance GetMobByID wants the instance, and reads the targid itself from the low 12 bits.
-- (not who:getEntity(targid): that one crashes the server for somebody who is between two areas)
xi.bots.mobByTargid = function(who, targid)
    if type(targid) ~= 'number' or targid <= 0 then
        return nil
    end

    local base = 0x1000000 + who:getZoneID() * 4096
    local ok, instance = pcall(function()
        return who:getInstance()
    end)

    if ok and instance ~= nil then
        -- (on the way in it has its instance already, but is still in the area before it: not a monster of the instance then)
        local mob = GetMobByID(base + targid, instance)
        return mob ~= nil and mob:getZoneID() == who:getZoneID() and mob or nil
    end

    return GetMobByID(base + targid + (targid >= 0x700 and 0x100 or 0))
end

-- an attack (or stand-up) packet while casting cancels the spell, so a casting bot is left alone until it is out
xi.bots.isCasting = function(bot)
    -- a synthesis (bots_craft.lua) is a state getCurrentAction does not know: asked then, it logs
    -- "getCurrentAction: Unhandled State". A bot that is synthesizing is not casting.
    local synthUntil = xi.bots.synthUntil and xi.bots.synthUntil[bot:getID()]
    if synthUntil and os.time() < synthUntil then
        return false
    end

    local ok, action = pcall(function()
        return bot:getCurrentAction()
    end)
    -- the number is xi.action.category.MAGIC_CASTING (30): xi.action.MAGIC_CASTING does not exist, so this was never
    -- true and a healer standing up to cure was sat down again mid-cast ("casting is interrupted")
    local casting = (xi.action and xi.action.category and xi.action.category.MAGIC_CASTING) or 30
    return ok and action == casting
end

-- (2026-12-17, soak) It fights target from now on (st: the table the fight keeps its state in). Sent at a second monster while it
-- fought a first one it could stay on the first for good: the attack went out once, the server refuses one from
-- xi.bots.ENGAGE_REACH yalms on (or right after a fight), and being engaged, on the old monster, counted as done. Now only
-- the monster the server really has it engaged on counts (bot:getTarget() is the server's own: it changes with the attack,
-- no client has to answer).
--   * too far: nothing is sent, it has to walk there first (its place in the fight brings it: BotFollow, casterTurn)
--   * the same monster again after xi.bots.ATTACK_EVERY seconds at the earliest, so two monsters in turn do not make it
--     turn to and fro every second
--   * nothing while it casts, or is stunned or asleep
-- st.attacking: the monster it fights, or was sent at.
xi.bots.ENGAGE_REACH = 30 -- (player_controller.cpp CPlayerController::Engage)
xi.bots.ATTACK_EVERY = 3
-- (2026-12-18, Discord koaka_koala "disengages between targets") an attack sent while it is engaged on nothing (the moment after a
-- fight, when the server refuses it) goes again after ATTACK_RETRY s, the first RETRY_FAST times; then every ATTACK_EVERY s
xi.bots.ATTACK_RETRY, xi.bots.RETRY_FAST = 1, 2
xi.bots.attackTurn = function(bot, st, target)
    local id, foe, now = bot:getID(), target:getID(), os.time()
    local on = bot:isEngaged() and bot:getTarget() or nil
    if on ~= nil then
        st.attacking = on:getID()
        if st.attacking == foe then
            return
        end
    end

    local tries = st.attackTries or {}
    st.attackTries = tries
    if
        now < (tries[foe] or 0) or
        xi.bots.isCasting(bot) or
        bot:hasPreventActionEffect() or
        bot:checkDistance(target) >= xi.bots.ENGAGE_REACH
    then
        return
    end

    for other, at in pairs(tries) do
        if now >= at then
            tries[other] = nil
        end
    end

    -- (2026-12-18, Discord koaka_koala) engaged on nothing (a fight just ended, the server may refuse the first ones): again a
    -- second later, the first few times. Engaged on another monster: every ATTACK_EVERY s, as before (no turning to and fro)
    local free = on == nil
    -- (review) counted per monster asked for, whether or not the server took the attack (st.attacking is set only then)
    st.attackRetries = (free and st.attackRetryFoe == foe) and (st.attackRetries or 0) + 1 or 0
    st.attackRetryFoe = foe
    local fast = free and st.attackRetries < (xi.bots.RETRY_FAST or 0)
    tries[foe] = now + (fast and xi.bots.ATTACK_RETRY or xi.bots.ATTACK_EVERY)
    BotHeal(id, false)
    if BotAttack(id, target) then
        st.attacking = foe
    end
end

-- Thief bots (THF main or sub, like squad mates): Sneak Attack from behind the monster (THF 15), Trick Attack from
-- right behind whoever the monster is fighting (THF 30). Called in place of the plain melee follow; returns true
-- when it moved the bot itself (the caller then skips its BotFollow).
local thiefSpots = {}

-- Physical Trick Attack only. Prefer an assigned tank in the thief's party
-- when one is in position. Keep the original anchor if no such tank exists.
xi.bots.trickAnchor = function(bot, target, current)
    if not current or current:getID() == bot:getID() or not bot.getPartyWithTrusts then
        return current
    end

    local best, nearest
    for _, member in pairs(bot:getPartyWithTrusts() or {}) do
        if member:getID() ~= bot:getID() and member:isAlive() and member:getZoneID() == bot:getZoneID() then
            if xi.bots.campTank(member) then
                local d = target:checkDistance(member)
                if d >= 0.5 and d <= 3.5 then
                    if member:getID() == current:getID() then
                        return current
                    end

                    if not best or d < nearest or (d == nearest and member:getID() < best:getID()) then
                        best, nearest = member, d
                    end
                end
            end
        end
    end

    return best or current
end

-- battleutils::getAvailableTrickAttackChar checks both bearings from the
-- monster. A tank can still be nearby after stepping out of that line.
local function trickLine(bot, target, receiver)
    local delta = math.abs(target:getWorldAngle(bot) - target:getWorldAngle(receiver))
    return math.min(delta, 256 - delta) <= 8
end

-- where a thief stands: 1 = right behind the target (Sneak Attack), 2 = behind the designated tank or the current target (Trick Attack:
-- that one between it and the target), 3 = your Trick Attack partner (between the target and you). nil when there is none.
local function thiefSpot(bot, target, kind, leader, receiver)
    local tp = target:getPos()
    if kind == 1 then
        local rad = (tp.rot / 256) * 2 * math.pi + math.pi
        return { x = tp.x + math.cos(2 * math.pi - rad) * 1.2, y = tp.y, z = tp.z + math.sin(2 * math.pi - rad) * 1.2 }
    end

    local anchor = kind == 2 and (receiver or target:getTarget()) or leader
    if
        anchor == nil or not anchor:isAlive() or anchor:getID() == bot:getID() or anchor:getZoneID() ~= bot:getZoneID()
    then
        return nil
    end

    local kp    = anchor:getPos()
    local apart = math.sqrt((kp.x - tp.x) ^ 2 + (kp.z - tp.z) ^ 2)
    if apart < 0.5 or apart > 25 then
        return nil
    end

    if kind == 2 then
        if apart > 3.5 then
            return nil -- (the tank is not next to it)
        end

        -- The movement engine can stop 0.15 short of the requested spot.
        local gap = math.min(0.7, 3.8 - apart)
        local step = gap / apart
        return { x = kp.x + (kp.x - tp.x) * step, y = kp.y, z = kp.z + (kp.z - tp.z) * step, trick = math.min(0.5, gap - 0.05) }
    end

    -- (!squad position <bot> ta) your partner: 1.2 yalms from the target towards you, so you stand behind it
    return { x = tp.x + (kp.x - tp.x) * 1.2 / apart, y = tp.y, z = tp.z + (kp.z - tp.z) * 1.2 / apart }
end

-- partner: the Trick Attack partner spot, which is close to the player on purpose (bots.cpp: players do not push it aside)
local function thiefMove(bot, spot, partner)
    local id = bot:getID()
    local last = thiefSpots[id]
    local moved = not last or not last.x or (last.x - spot.x) ^ 2 + (last.z - spot.z) ^ 2 > (spot.trick and 0.15 ^ 2 or 1)
    if moved or not BotIsMoving(id) then
        thiefSpots[id] = { x = spot.x, z = spot.z, ja = last and last.ja }
        if type(BotCombatMoveTo) == 'function' then
            -- Normal melee spacing (1.25) can push this spot sideways.
            -- Try the line with the smaller combat gap before searching nearby.
            if spot.trick and BotCombatMoveTo(id, spot.x, spot.y, spot.z, false, spot.trick) then
                return
            end

            BotCombatMoveTo(id, spot.x, spot.y, spot.z, partner == true)
        else
            BotMoveTo(id, spot.x, spot.y, spot.z)
        end
    end
end

-- (2026-12-10, Discord Frost; the owner: bots too) !squad position <bot> tank: as a squad mate (squad_position.h
-- BehindTankSpot), the bot stands on the line from the monster through the one it attacks, beyond it: a caster at its
-- distance (at least 1.5 yalms past the tank), a melee bot at its swing's distance on the tank's side. False (its usual
-- place) when the monster is on this bot, on nobody, or on someone over 18 yalms away.
xi.bots.behindTankSpot = function(tp, kp, radius, melee)
    local dx, dz = kp.x - tp.x, kp.z - tp.z
    local d = math.sqrt(dx * dx + dz * dz)
    if d < 0.1 or d > 18 then
        return nil
    end

    local r = melee and radius or math.max(radius, d + 1.5)
    return { x = tp.x + dx * r / d, y = kp.y, z = tp.z + dz * r / d }
end

xi.bots.behindTankTurn = function(bot, target, radius, melee)
    if bot:getLocalVar('SQUAD_POSITION') ~= 4 or not bot:getGambitsEnabled() or type(BotMoveTo) ~= 'function' then
        return false
    end

    local tank = target:getTarget()
    if tank == nil or tank:getID() == bot:getID() or not tank:isAlive() or tank:getZoneID() ~= bot:getZoneID() then
        return false
    end

    local spot = xi.bots.behindTankSpot(target:getPos(), tank:getPos(), radius, melee)
    if spot == nil then
        return false
    end

    if xi.bots.isCasting(bot) then
        return true -- (it keeps its spot while it casts)
    end

    thiefMove(bot, spot)
    return true
end

-- (2026-12-19, Discord idontwannaknow "NIN and COR stand outside the fight") !squad position <bot> behind, as a Classic mate
-- (squad_position.h ArcOffset, BehindSpot): an arc behind the monster, each member at a place of its own in it: straight behind,
-- 30 degrees to either side, 60, 75; those that fight up close about 2 yalms out, those that stay back at their own distance in
-- an arc of theirs. Before, there was one single place 1.2 yalms behind it: the first member took it and the others stood
-- where they were, and for one that stays back "behind" did nothing. No way to its place: the next one in the arc that is
-- free, then the next one at all, and with none its usual place round the monster (again after `rest` s).
-- radius: the yalms one that stays back keeps (nil: up close). -> true when this places it
xi.bots.BEHIND = { offsets = { 0, 30, -30, 60, -60, 75, -75 }, clear = 25, melee = 2, least = 1.2, margin = 0.6, slack = 1, slackBack = 2,
                   every = 2, rest = 5, tank = 18, gaps = { 0.5, 0 } }
local behindSpots = {}

local function farApart(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

-- its place in the arc among the leader's members that stand behind this monster, up close or back, in the party's order: 1, 2 ...;
-- and the Trick Attack partner's line to the player, if one fights there (only the partner stands in it)
local function behindIndex(bot, foe, leader, melee)
    local index, line, found = 1, false, false
    local members = leader ~= nil and type(leader.getParty) == 'function' and leader:getParty() or {}
    for _, member in ipairs(members) do
        local pos = member:getLocalVar('SQUAD_POSITION')
        if member:getID() == bot:getID() then
            found = true
        elseif (pos == 1 or pos == 2) and member:isAlive() then
            local its = member:getTarget()
            local up = not (xi.bots.staysBack and xi.bots.staysBack(member))
            if its ~= nil and its:getID() == foe and up == melee then
                if pos == 2 then
                    line = line or melee
                elseif not found then
                    index = index + 1
                end
            end
        end
    end

    return index, line
end

xi.bots.behindTurn = function(bot, target, leader, radius)
    if bot:getLocalVar('SQUAD_POSITION') ~= 1 or type(BotCombatMoveTo) ~= 'function' then
        return false
    end

    local B, id, melee = xi.bots.BEHIND, bot:getID(), radius == nil
    local tank = target:getTarget()
    if
        (tank ~= nil and tank:getID() == id) or -- (it faces us: no getting behind it)
        (not melee and type(BotFoesOn) == 'function' and BotFoesOn(id) > 0) -- (one that stays back stands still then: casterTurn)
    then
        behindSpots[id] = nil
        return false
    elseif xi.bots.isCasting(bot) then
        return true
    end

    local now, foe, tp, me = os.time(), target:getID(), target:getPos(), bot:getPos()
    local index, line = behindIndex(bot, foe, leader, melee)
    local s = behindSpots[id]
    if s == nil or s.foe ~= foe or s.index ~= index or s.line ~= line then
        s = { foe = foe, index = index, line = line, at = 0, fails = 0 }
        behindSpots[id] = s
    end

    if now < (s.restUntil or 0) then
        return false
    end

    local reach
    if melee then
        -- (inside its swing's reach, and not inside a large monster)
        local ok, range = pcall(function() return bot:getMeleeRange(target) end)
        reach = ok and type(range) == 'number' and range or 3
        local okSize, size = pcall(function() return target:getHitboxSize() end)
        radius = math.max(B.melee, (okSize and type(size) == 'number' and size or 0) + 0.8)
        radius = math.max(B.least, math.min(radius, reach - B.margin))
    end

    local back = (tp.rot / 256) * 2 * math.pi + math.pi
    local arc = B.offsets
    if line then
        local lp = leader:getPos()
        local off = math.deg(-math.atan2(lp.z - tp.z, lp.x - tp.x) - back)
        arc = {}
        for _, o in ipairs(B.offsets) do
            if math.abs((o - off + 180) % 360 - 180) >= B.clear then
                arc[#arc + 1] = o
            end
        end
    end

    local function spot(k)
        local a = -(back + math.rad(arc[k]))
        return { x = tp.x + math.cos(a) * radius, z = tp.z + math.sin(a) * radius }
    end

    local k = math.min(s.k or index, #arc)
    local mine, moving = spot(k), BotIsMoving(id)
    -- Slot tolerance can extend past the edge of melee range.
    if farApart(me, mine) <= (melee and B.slack or B.slackBack) and (not melee or bot:checkDistance(target) <= reach) then
        s.fails = 0
        return true
    elseif now - s.at < B.every then
        return true
    end

    local same = s.goal ~= nil and farApart(s.goal, mine) <= 1
    if same and moving then
        return true
    elseif same then
        s.fails = s.fails + 1 -- (it walked there and did not get there)
        if s.fails >= 2 then
            s.fails, k = 0, k % #arc + 1
        end
    end

    for _, gap in ipairs(B.gaps) do
        for n = 0, #arc - 1 do
            local at = (k - 1 + n) % #arc + 1
            local p = spot(at)
            -- (one that stays back keeps whoever the monster attacks in reach of a cure)
            local far = not melee and tank ~= nil and farApart(p, tank:getPos()) > B.tank
            if not far and BotCombatMoveTo(id, p.x, tp.y, p.z, false, gap) ~= false then
                s.k, s.goal, s.at = at, p, now
                return true
            end
        end
    end

    s.restUntil, s.goal, s.k = now + B.rest, nil, nil
    return false
end

xi.bots.thiefTurn = function(bot, target, leader)
    if type(BotMoveTo) ~= 'function' or type(BotAbility) ~= 'function' or target == nil or not target:isAlive() then
        return false
    end

    local lvl = 0
    if bot:getMainJob() == xi.job.THF then
        lvl = bot:getMainLvl()
    elseif bot:getSubJob() == xi.job.THF then
        lvl = bot:getSubLvl()
    end

    if xi.bots.isCasting(bot) then
        return false
    end

    local id   = bot:getID()
    local tank = target:getTarget()
    -- (the server's own test, battleutils::IsSquadPositionFree: the setting, and the bot plays by the squad's rules)
    local free = (xi.settings and xi.settings.main and xi.settings.main.SQUAD_POSITION_FREE_ABILITIES) == 1 and bot:playsBySquadRules()
    local okJ, J = pcall(require, 'modules/custom/lua/squad_jobs')

    -- (2026-12-14) near enough to use them: 4 yalms, or its swing's reach on a large monster (J.inSwingReach)
    local function near()
        if free and okJ and type(J) == 'table' and type(J.inSwingReach) == 'function' then
            return J.inSwingReach(bot, target)
        end

        return bot:checkDistance(target) <= 4
    end

    -- (2026-12-06, parity audit gap 2) a Rule Set that uses Sneak / Trick Attack: the squad's managed thief (squad_jobs.lua
    -- J.thiefManaged, as for a squad mate thief): the engine asks for the ability, this moves the bot and says when it stands
    -- right (SQUAD_SATA_READY), and the weapon skill waits for it (the engine's HoldWeaponSkill). The bot module uses no
    -- Sneak / Trick Attack of its own then.
    if bot:getLocalVar('SQUAD_SATA_MANAGED') ~= 0 and bot:getGambitsEnabled() then
        -- Let thiefManaged clear both the request and its target on recast.
        -- The next rule supplies only the ability and timestamp.
        local req = bot:getLocalVar('SQUAD_SATA_REQ')
        local receiver
        if not free and (req == xi.jobAbility.TRICK_ATTACK or bot:hasStatusEffect(xi.effect.TRICK_ATTACK)) then
            receiver = xi.bots.trickAnchor(bot, target, tank)
        end

        local okF, flank = false, 0
        if okJ and type(J) == 'table' and type(J.thiefManaged) == 'function' then
            okF, flank = pcall(J.thiefManaged, bot, lvl, target, os.time(), receiver)
        end

        local spot = okF and flank ~= 0 and thiefSpot(bot, target, flank, leader, receiver) or nil
        if flank == 2 and bot:getLocalVar('SQUAD_SATA_READY') == xi.jobAbility.TRICK_ATTACK and
            (not spot or not trickLine(bot, target, receiver)) then
            bot:setLocalVar('SQUAD_SATA_READY', 0)
        end

        -- (2026-12-17, plans) nothing is being prepared: it stands where its Position says: your Trick Attack partner here, a direction
        -- by alliance_stand.lua (below in its turn). A Position was never read with such a rule in the set
        local pos = bot:getLocalVar('SQUAD_POSITION')
        local partner = false
        if
            spot == nil and
            okF and
            flank == 0 and
            pos == 2 and
            not (tank ~= nil and tank:getID() == id) and
            xi.bots.planned(bot, leader)
        then
            spot, partner = thiefSpot(bot, target, 3, leader), true
        end

        if spot == nil then
            thiefSpots[id] = nil
            -- (2026-12-19) without plans: its Position "behind", as everybody's
            return pos == 1 and not (leader ~= nil and xi.bots.planned(bot, leader)) and xi.bots.behindTurn(bot, target, leader)
        end

        thiefMove(bot, spot, partner)
        return true
    end

    -- (2026-12-06, parity audit gap 4) !squad position <bot> behind | ta, as for a squad mate: behind the target (behindTurn), or
    -- your Trick Attack partner spot (with plans "behind" is a direction like the others: alliance_stand.lua)
    local pos = bot:getLocalVar('SQUAD_POSITION')
    pos = (pos == 1 and leader ~= nil and xi.bots.planned(bot, leader)) and 0 or pos
    local partnerPlaced = false
    if pos == 2 then
        local spot = thiefSpot(bot, target, 3, leader)
        if spot and not (tank ~= nil and tank:getID() == id) then
            thiefMove(bot, spot, true)
            partnerPlaced = true
        end
    end

    -- nothing to prepare: where its Position puts it
    local function placed()
        return partnerPlaced or (pos == 1 and xi.bots.behindTurn(bot, target, leader))
    end

    if lvl < 15 then
        return placed()
    end

    local tanking = tank ~= nil and tank:getID() == id -- (it faces us: no getting behind it)
    local other   = tank ~= nil and not tanking and tank:isAlive() and tank:getZoneID() == bot:getZoneID()
    local spot, use

    local saReady = not bot:hasRecast(xi.recast.ABILITY, 64)
    local taReady = lvl >= 30 and not bot:hasRecast(xi.recast.ABILITY, 66)
    if not tanking and (bot:hasStatusEffect(xi.effect.SNEAK_ATTACK) or saReady) then
        -- (the position-free setting: Sneak Attack works from any side, so no walking behind it)
        if free or (bot:isBehind(target) and bot:checkDistance(target) < 3.5) then
            if near() then
                use = (saReady and not bot:hasStatusEffect(xi.effect.SNEAK_ATTACK)) and xi.jobAbility.SNEAK_ATTACK or nil
            end
        else
            spot = thiefSpot(bot, target, 1, leader)
        end
    elseif other and (bot:hasStatusEffect(xi.effect.TRICK_ATTACK) or taReady) then
        local receiver = not free and xi.bots.trickAnchor(bot, target, tank) or nil
        local want = receiver and thiefSpot(bot, target, 2, leader, receiver) or nil
        local bp   = bot:getPos()
        if want == nil and not free then
            return placed() -- (the tank is not next to it: just fight)
        end

        if want and ((bp.x - want.x) ^ 2 + (bp.z - want.z) ^ 2 > 0.6 * 0.6 or not near() or
            target:checkDistance(receiver) >= target:checkDistance(bot) or not trickLine(bot, target, receiver)) then
            spot = want
        elseif
            taReady and not bot:hasStatusEffect(xi.effect.TRICK_ATTACK) and near()
        then
            use = xi.jobAbility.TRICK_ATTACK
        end
    else
        thiefSpots[id] = nil
        return placed()
    end

    if use then
        local last = thiefSpots[id]
        if not last or os.time() - (last.ja or 0) >= 3 then
            thiefSpots[id] = { ja = os.time() }
            BotAbility(id, use, bot)
        end

        return true -- (standing where it should: stay put)
    end

    if spot then
        thiefMove(bot, spot)
        return true
    end

    return not free or placed() -- (behind it with Sneak Attack up, or holding the Trick Attack spot; position-free: just fight)
end

-- (2026-12-20, the owner; Discord notsensible "Melee range not working right") the safety net of one that fights up close: it fights a
-- monster its swings do not reach and has stood still. Standing still where it reaches the monster is standing right, however long,
-- and one that moves is on its way: neither is counted. After `again` s it drops its place and its Position and takes any place
-- round the monster (BotFollow); after `straight` s it walks at the monster without a place of its own, as far as there is a way;
-- after `giveUp` s a line in the log (once per fight) says where and how it stood, its usual way gets a turn, and it begins again.
-- Once it got there it keeps such a place for `keep` s. With plans all of it begins `plans` s later: a big group waits its turn for a
-- place there, and alliance_stand.lua gives up a place by itself. Not while it casts, shoots, uses an item or cannot move.
-- -> true when this moves it
xi.bots.STUCK = { move = 1, again = 3, straight = 6, giveUp = 12, keep = 10, seen = 3, plans = 5 }
xi.bots.stuckTurn = function(bot, st, target, stop, plans)
    local S, id, now, foe = xi.bots.STUCK, bot:getID(), os.time(), target:getID()
    local s, me, tp = st.stuck, bot:getPos(), target:getPos()
    if s == nil or s.foe ~= foe or now - s.seen > S.seen then
        s = { foe = foe, x = me.x, z = me.z, at = now }
        st.stuck = s
    end

    s.seen = now
    local okReach, reach = pcall(function() return bot:getMeleeRange(target) end)
    reach = okReach and type(reach) == 'number' and reach > 0 and reach or 3
    local far = bot:checkDistance(target)
    if far <= reach then
        s.x, s.z, s.at = me.x, me.z, now
        if s.mode == nil or now >= s.keepTo then
            s.mode = nil
            return false
        end

        s.mode = 'any'
        BotFollow(id, target, stop)
        return true
    end

    local on = bot:isEngaged() and bot:getTarget() or nil
    local okAct, act = pcall(function() return bot:getCurrentAction() end)
    local shoots = (xi.action and xi.action.category and xi.action.category.RANGED_START) or 12
    if
        on == nil or on:getID() ~= foe or
        xi.bots.isCasting(bot) or
        (okAct and act == shoots) or
        xi.bots.usingItem(bot) or
        bot:hasPreventActionEffect() or
        bot:hasStatusEffect(xi.effect.BIND) or
        bot:getSpeed() == 0 or
        (me.x - s.x) ^ 2 + (me.z - s.z) ^ 2 > S.move * S.move
    then
        s.x, s.z, s.at = me.x, me.z, now
    end

    local still = now - s.at - (plans and S.plans or 0)
    if still >= S.giveUp then
        if not s.told then
            s.told = true
            print(string.format('[bots] stuck: %s does not get to %s in zone %d: at %.1f, %.1f, %.1f, the monster at %.1f, %.1f, %.1f, %.0f yalms (reaches %.1f), position %d, %s',
                bot:getName(), target:getName(), bot:getZoneID(), me.x, me.y, me.z, tp.x, tp.y, tp.z, far, reach, bot:getLocalVar('SQUAD_POSITION'),
                BotIsMoving(id) and 'has a way but does not move' or 'has no way'))
        end

        s.at, s.mode = now, nil
        BotStop(id)
        return false
    elseif still >= S.straight and s.mode ~= 'straight' then
        s.mode = 'straight'
        BotStop(id)
    elseif still >= S.again and s.mode == nil then
        s.mode = 'any'
        BotStop(id)
    end

    if s.mode == nil then
        return false
    end

    s.keepTo = now + S.keep
    if s.mode == 'any' then
        BotFollow(id, target, stop)
    elseif not BotIsMoving(id) then
        -- (beside it, on the side it comes from; with no ground there, at the monster itself)
        local near = math.min(far, math.max(1, math.min(2, reach - 0.6)))
        if not BotMoveTo(id, tp.x + (me.x - tp.x) / far * near, tp.y, tp.z + (me.z - tp.z) / far * near) then
            BotMoveTo(id, tp.x, tp.y, tp.z)
        end
    end

    return true
end

local FLANK_ANGLES = { 110, -110, 150, -150, 180, 80, -80 } -- degrees from the monster's front, per party slot
xi.bots.flankTurn = function(bot, target, stop)
    if type(BotCombatFollow) == 'function' and target ~= nil and target:isAlive() then
        if not xi.bots.isCasting(bot) then
            BotCombatFollow(bot:getID(), target, stop or 1.5)
        end
        return true
    end

    if type(BotMoveTo) ~= 'function' or target == nil or not target:isAlive() or xi.bots.isCasting(bot) then
        return false
    end

    local id   = bot:getID()
    local tank = target:getTarget()
    if tank == nil or tank:getID() == id then
        return false -- (it is the one being hit: it stays in front)
    end

    local tp = target:getPos()
    if bot:checkDistance(target) > 6 then
        return false -- (still running to it: just follow)
    end

    -- its slot: its place among the party's melee members (by id), the tank left out; (2026-12-06, parity audit) squad mates
    -- count too, so a bot does not take the spot a mate stands on
    local slot, n = 1, 0
    local ids = {}
    for _, m in pairs(bot:getPartyWithTrusts() or {}) do
        if m:isAlive() and m:getID() ~= tank:getID() then
            ids[#ids + 1] = m:getID()
        end
    end
    table.sort(ids)
    for i, mid in ipairs(ids) do
        if mid == id then
            slot = i
        end
        n = i
    end

    local kp = tank:getPos()
    local front = math.atan2(kp.z - tp.z, kp.x - tp.x)
    if (kp.x - tp.x) ^ 2 + (kp.z - tp.z) ^ 2 < 0.01 then
        front = 2 * math.pi - (tp.rot / 256) * 2 * math.pi
    end

    local a = front + math.rad(FLANK_ANGLES[((slot - 1) % #FLANK_ANGLES) + 1])
    local r = stop or 1.5
    local spot = { x = tp.x + math.cos(a) * r, y = tp.y, z = tp.z + math.sin(a) * r }
    local bp = bot:getPos()
    if (bp.x - spot.x) ^ 2 + (bp.z - spot.z) ^ 2 > 0.9 * 0.9 then
        BotMoveTo(id, spot.x, spot.y, spot.z)
    end

    return true
end

-- (2026-11-30, Discord SprinklesAK "Caster bots stand too far away"; the owner: "the same rules for bots as for the squad")
-- A bot that stays back (a caster, or set to mid / far range) places itself the way a squad mate does
-- (trust_controller.cpp PathOutToDistance + squad_space.lua). Since v0.4.0 it followed a reserved spot 14 yalms from the
-- monster that moved with the monster: when the monster came for it, it ran again, further, into more monsters.
--  * a monster attacking it (BotFoesOn, bots.cpp): it stands still, faces the monster and casts;
--  * its distance from the monster: its job's squad range (SQUAD_SPACE: WHM / BLM 15, RDM 9, SCH / GEO 14 ...), or the
--    mid / far distance set in the Bots tab (`keep`); it moves only when that drifts more than 4 yalms, at most every 3 s;
--  * (2026-12-18, Discord Tetsu "Mages/Healers Still Don't Prio Distance") where: the spot it can really stand on that is
--    nearest to that distance (casterSpot). From the monster, the ground is followed outwards in `dirs` directions
--    (GetFurthestValidPosition: the navmesh's moveAlongSurface, a cheap surface query that stops at walls and ledges, no
--    path search), and the spot that gets furthest out, up to its distance, wins; between spots within a yalm of each other
--    the one nearest its own line (it keeps its side). Only that spot (and the next `tries` - 1 if the server refuses one:
--    another member on it, no way there) is asked for a path. In a corridor its old spot on its own line was in the wall:
--    the walk was refused, and the step down to a shorter range (counted per second, reset by every second without a walk)
--    never came, so it stayed in melee;
--  * a White Mage stays within cure reach (17 yalms) of whoever the monster is attacking (the range comes in 2 at a time);
--  * a spot it walked to and got nowhere is left out; after 40 s the full range and every spot are tried again.
-- st.space holds its range for this monster.
xi.bots.CASTER = { tolerance = 4, every = 3, cure = 17, step = 3, retry = 40, dirs = 12, tries = 3, tie = 1,
                   rows = { [3] = { 15, 8 }, [4] = { 15, 8 }, [5] = { 9, 6 }, [11] = { 12, 7 }, [15] = { 15, 9 }, [17] = { 10, 6 },
                            [20] = { 14, 8 }, [21] = { 14, 8 } }, default = { 14, 8 } }
-- (2026-12-17, soak) a member that stays back and has no way to its spot goes nearer to the monster, as those up close do (BotFollow finds
-- a way where one fixed spot has none), until its spells reach, and stands there. Before, it stayed where it was, on the monster of
-- before. One already within reach does not start. refused: the walk to its spot was refused; edge: yalms from the middle of a
-- large monster to its edge; st.nearer: { foe, at }. -> true while it is on its way so
xi.bots.CAST_NEAR = { plain = 19, squad = 24 } -- yalms: a little inside what a spell reaches, 20.4 and 26 (gambits_reach.h SquadSpellRange)
xi.bots.goNearer = function(bot, st, target, edge, refused)
    local id, foe, now = bot:getID(), target:getID(), os.time()
    local way = st.nearer
    if way ~= nil and now - way.at > 3 then
        way, st.nearer = nil, nil -- (something else placed it since)
    end

    if way == nil and not refused then
        return false
    end

    local squad = type(bot.playsBySquadRules) == 'function' and bot:playsBySquadRules() == true
    local at, to = bot:getPos(), target:getPos()
    local near = (at.x - to.x) ^ 2 + (at.z - to.z) ^ 2 <= (xi.bots.CAST_NEAR[squad and 'squad' or 'plain'] + edge) ^ 2
    if way ~= nil and (near or way.foe ~= foe) then
        st.nearer = nil
        BotStop(id) -- (ends the follow)
        return false
    elseif near then
        return false
    end

    st.nearer = { foe = foe, at = now }
    BotFollow(id, target, 1.5)
    return true
end

-- (unified gambits, 2026-12-05) a squad mate's engage delay (!squad delay) and Rest in fights (!squad restfight) for a bot the
-- gambit engine runs, from the player's squad settings for it (SQUAD_ENGAGE_DELAY in ms and SQUAD_RESTFIGHT in % MP, put on it
-- by the squad's rule build). True while it holds back from the fight:
--  * the delay: the monster is new to it and it is not engaged yet; it waits where it is;
--  * resting: below its MP setting, nothing attacking it, not casting, near you: it sits down (a real /heal). It gets up
--    when hit, when you go AWAY yalms off, at the setting + BAND % MP, or when the fight ends; after an interruption it sits
--    again only after COOLDOWN s. Its gambit engine runs only its "Wake to act" rules then (the wake pass, which stands it
--    up for that action); it sits down again RESIT s after (squad.lua SQUAD_F18 for squad mates).
--  * (alliances, 2026-12-15, the owner) its magic held by a call ("hold magic": the HoldMagic bit of ALLY_GATES, as the engine
--    reads it) and Rest in fights on: it cannot cast anyway, so it rests at any MP below full, and gets up at full. When the
--    hold ends it gets up, unless it is below its setting (then it rests to the setting + BAND as usual). Rest in fights off:
--    no resting, as before.
xi.bots.REST_FIGHT = { band = 20, cooldown = 15, resit = 3, away = 10, reach = 25, heldMagic = 2 }

-- (2026-12-17, the owner: "if rest is on, and they aren't executing a gambit, they should rest") with a plan's row "Rest between
-- fights" for this member, and a map server whose gambit engine runs the rules of a member that sits (SquadRestRulesEngine,
-- gambit_char_controller.cpp: a rule that can act stands it up, one that cannot leaves it seated): it rests whenever it is not
-- full and nothing else is to do, and its rules come first. The engine asks SQUAD_REST_RULES. Without plans, or on an older map
-- server: false, and the numbers of before decide (low HP or MP), as a seated member's cures would wait until it is full.
-- -> true or false, and the row: 0 off, else the % of HP or MP below which it rests; nil without plans
-- (2026-12-21, the owner: the player's setting decides, no hidden lines) without plans the player's own % (!squad idlerest <10-100>:
-- SQUAD_IDLEREST_PCT) is that row; with none set it is xi.bots.REST_LINE, one number for HP and MP, at camp or not, every job
xi.bots.REST_AGAIN = 4 -- seconds it stays up after a rule before it sits again
xi.bots.REST_LINE = 75
xi.bots.restRules = function(bot, leader)
    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    local row = calls ~= nil and type(calls.planValue) == 'function' and calls.planValue(bot, leader, 'rest') or nil
    if row == nil and leader:getCharVar('SQUAD_IDLEREST_OFF') ~= 1 then
        local own = tonumber(leader:getCharVar('SQUAD_IDLEREST_PCT')) or 0
        row = own >= 10 and math.min(own, 100) or nil
    end

    local on = row ~= nil and type(rawget(_G, 'SquadRestRulesEngine')) == 'function' and bot:getGambitsEnabled()
    if (bot:getLocalVar('SQUAD_REST_RULES') ~= 0) ~= on then
        bot:setLocalVar('SQUAD_REST_RULES', on and 1 or 0)
    end

    return on, row
end

-- (2026-12-18, Discord Kupo Nut "Drink with (wake)") an item use is under way: GAMBIT_ITEM_AT is set at each use (gambits_member.lua,
-- v2/items.lua, bots_party.lua). A /heal sent in these seconds stopped the drink, which never landed and was tried again every 5 s
xi.bots.ITEM_BUSY = 3
xi.bots.usingItem = function(bot)
    -- Cover the packet delay first. Long medicines such as Super Ether
    -- can still be in CItemState when that delay has elapsed.
    if os.time() - bot:getLocalVar('GAMBIT_ITEM_AT') < xi.bots.ITEM_BUSY then
        return true
    end

    local synthUntil = xi.bots.synthUntil and xi.bots.synthUntil[bot:getID()]
    if synthUntil and os.time() < synthUntil then
        return false
    end

    return bot.getCurrentAction ~= nil and bot:getCurrentAction() == xi.action.category.ITEM_USING
end

-- A requested spell can outlast the request timer. Logout and shutdown also look like /heal,
-- but should never start a rest or its meal. A normal /heal still brings the party down.
xi.bots.idleRestBusy = function(bot, leader, st, rulesFirst)
    if xi.bots.isCasting(bot) or xi.bots.usingItem(bot) or leader:hasStatusEffect(xi.effect.LEAVEGAME) then
        return true
    end

    return rulesFirst and os.time() < (st.restAgain or 0)
end

xi.bots.fightPause = function(bot, st, leader, target)
    if not bot:getGambitsEnabled() then
        return false
    end

    local id, now = bot:getID(), os.time()
    local delay = bot:getLocalVar('SQUAD_ENGAGE_DELAY') / 1000
    if delay > 0 and not bot:isEngaged() and not st.restFight then
        if st.delayFoe ~= target:getID() then
            st.delayFoe, st.delaySince = target:getID(), now
        end

        if now - st.delaySince < delay then
            return true
        end
    end

    xi.bots.restRules(bot, leader) -- (its cures and Raises come before its rest in the fight too)
    local RF = xi.bots.REST_FIGHT
    local threshold = bot:getLocalVar('SQUAD_RESTFIGHT')
    -- (2026-12-16, plans: F5) before it: the plan's Defaults row "Rest in fights" (or an order, a tactic) for this member, the
    -- same for a squadmate and a bot player (alliance_calls.lua C.planValue: nil without plans, then the release's setting)
    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    local planned = calls ~= nil and type(calls.planValue) == 'function' and calls.planValue(bot, leader, 'restfight') or nil
    if planned ~= nil then
        threshold = planned
    end
    local maxMp = bot:getMaxMP()
    local mpp = maxMp > 0 and math.floor(bot:getMP() * 100 / maxMp) or 100
    local healing = bot:getAnimation() == xi.animation.HEALING
    local lp = leader:getPos()
    -- (code review 2026-12-15) only for a member whose party role is mage and neither healer nor tank (its SQUAD_ROLE, else
    -- its main job: squad_jobs.lua): a hold on magic takes a nuker's work away, but cures, hate and swings go on under it,
    -- and a resting member runs only its "Wake to act" rules. Before, a White Mage at 90 % MP sat down under "/p hold".
    local magicHeld = false
    if xi.v2.party.alliancesOn() and bit.band(bot:getLocalVar('ALLY_GATES'), RF.heldMagic) ~= 0 and
        bot:getLocalVar('ALLY_LIFT') == 0 -- (2026-12-17: not while an attack order lifts the hold)
    then
        local okJ, J = pcall(require, 'modules/custom/lua/squad_jobs')
        if okJ and type(J) == 'table' and type(J.rolesMask) == 'function' then
            local roles = J.rolesMask(bot:getLocalVar('SQUAD_ROLE'), bot:getMainJob())
            magicHeld = bit.band(roles, J.ROLE_BIT[3]) ~= 0 and bit.band(roles, J.ROLE_BIT[1] + J.ROLE_BIT[5]) == 0
        end
    end

    local rf = st.restFight
    if rf then
        local why = nil
        if threshold <= 0 then
            why = 'off'
        elseif bot:getHP() < rf.hp then
            why = 'hit'
        elseif (lp.x - rf.lx) ^ 2 + (lp.z - rf.lz) ^ 2 > RF.away ^ 2 then
            why = 'away'
        elseif magicHeld and mpp >= 100 then
            why = 'mp'
        elseif not magicHeld and rf.held and mpp >= threshold then
            why = 'unheld' -- (the hold ended above its setting: back to the fight)
        elseif not magicHeld and mpp >= math.min(100, threshold + RF.band) then
            why = 'mp'
        end

        if why then
            st.restFight = nil
            print(string.format('[bots] %s stops resting in the fight: %s', bot:getName(), why))
            if why ~= 'mp' and why ~= 'unheld' then
                st.restFightNext = now + RF.cooldown
            end

            if healing then
                BotHeal(id, false)
            end

            return false
        end

        rf.hp = bot:getHP()
        rf.held = magicHeld or nil -- (below its setting when the hold ended: it rests on as usual)
        -- stood up by its engine for a Wake to act action: down again RESIT s after, once the action is over
        -- (2026-12-18, Discord Kupo Nut "Drink with (wake)") an item use is such an action too: no /heal while it drinks
        -- (2026-12-21) and a Blood Pact: its avatar was called for it, it goes in the next seconds; then the avatar goes home again
        local okP, pets = pcall(require, 'modules/custom/lua/bots_pets')
        local pact = okP and type(pets) == 'table' and pets.pactBusy ~= nil and pets.pactBusy(bot)
        if pact then
            rf.resitAt = nil
            if not healing then
                pets.finishPact(bot, target)
            end
        elseif not healing and not xi.bots.isCasting(bot) and not xi.bots.usingItem(bot) then
            if not rf.resitAt then
                rf.resitAt = now + RF.resit
            elseif now >= rf.resitAt then
                rf.resitAt = nil
                if bot:getMainJob() == xi.job.SMN then
                    pcall(pets.rest, bot, st, false)
                end

                BotHeal(id, true)
            end
        end

        return true
    end

    if
        threshold <= 0 or
        mpp >= (magicHeld and 100 or threshold) or
        now < (st.restFightNext or 0) or
        xi.bots.isCasting(bot) or
        xi.bots.usingItem(bot) or
        bot:checkDistance(leader) > RF.reach or
        (type(BotFoesOn) == 'function' and BotFoesOn(id) > 0)
    then
        return false
    end

    if bot:isEngaged() then
        BotAttackOff(id)
        st.attacking = nil
    end

    if BotIsMoving(id) then
        BotStop(id)
    end

    -- (2026-12-21, Discord tealeah) a Summoner lets its avatar go before it sits, as between fights: its upkeep ate the rest
    if bot:getMainJob() == xi.job.SMN then
        pcall(function()
            require('modules/custom/lua/bots_pets').rest(bot, st, false)
        end)
    end

    BotHeal(id, true)
    st.restFight = { hp = bot:getHP(), lx = lp.x, lz = lp.z, held = magicHeld or nil }
    return true
end

-- stands: (2026-12-17, plans) the player chose this distance (Range): a White Mage does not step in to its Cure range then
-- place: (2026-12-17, plans) asked with the yalms it keeps now: true when it placed the member itself (its direction and its room:
-- alliance_stand.lua)
xi.bots.casterTurn = function(bot, st, target, keep, stands, place)
    local C, id = xi.bots.CASTER, bot:getID()
    if target == nil or not target:isAlive() then
        return
    end

    local now = os.time()
    local fp = target:getPos()
    local function face()
        pcall(function()
            bot:lookAt(fp)
        end)
    end

    -- a monster on it: stand and cast (the squad mates' rule since 2026-11-18 / 2026-11-28); (2026-12-06) and while it
    -- casts it stays where it is: an area spell lands around the caster where it stands at the end (Protectra after a step-in)
    -- (2026-12-17) but one too far from the monster it is to fight walks there: the first monster on it kept it away for good
    -- (30 yalms: xi.bots.ENGAGE_REACH)
    local at = bot:getPos()
    local near = (at.x - fp.x) ^ 2 + (at.z - fp.z) ^ 2 < 30 ^ 2
    if
        (near and type(BotFoesOn) == 'function' and BotFoesOn(id) > 0) or xi.bots.isCasting(bot)
    then
        if BotIsMoving(id) then
            BotStop(id)
        end

        face()
        return
    end

    local job = bot:getMainJob()
    local space = rawget(_G, 'SQUAD_SPACE')
    local row = (space and space.rowFor and space.rowFor(job)) or C.rows[job] or C.default
    if keep then
        row = { keep, math.max(6, keep - 6) }
    end

    local sp = st.space
    if not sp or sp.foe ~= target:getID() or sp.top ~= row[1] then
        sp = { foe = target:getID(), top = row[1], low = row[2], want = row[1], at = now, skip = {} }
        st.space = sp
    end

    local me = bot:getPos()
    -- (2026-12-17, plans) the yalms are counted from the edge of a large monster, not from its middle
    local edge = place ~= nil and math.max(0, target:getHitboxSize() - 1) or 0
    local dist = math.sqrt((me.x - fp.x) ^ 2 + (me.z - fp.z) ^ 2) - edge

    -- a White Mage in cure reach of the one the monster is on
    local cureTarget
    if job == 3 and not stands then
        local tgt = target:getTarget()
        if tgt ~= nil and tgt:isAlive() and tgt:getID() ~= id then
            local tp = tgt:getPos()
            local apart = (me.x - tp.x) ^ 2 + (me.z - tp.z) ^ 2
            -- Far is a radius, so try a new angle before shortening it. A squad
            -- healer has 26 yalms of spell reach and can often stay where it is.
            local farChoice = keep == 20 and not place
            local squad = farChoice and type(bot.playsBySquadRules) == 'function' and bot:playsBySquadRules()
            local comfort = squad and 23 or C.cure
            if not place and (not keep or farChoice) and apart > (squad and 26 or 20.4) ^ 2 then
                cureTarget = { x = tp.x, z = tp.z, limit = comfort }
            end

            if sp.want > sp.low and apart > comfort ^ 2 and not (farChoice and cureTarget) then
                sp.want, sp.at, sp.got = math.max(sp.low, sp.want - 2), now, nil
            end
        end
    end

    -- (2026-12-17, soak) on its way nearer, as those up close go (the walk to its spot was refused, below)
    if xi.bots.goNearer(bot, st, target, 0, false) then
        sp.walking = false
        return
    end

    -- after a while: the full range again, and the spots it skipped (a member moved off one, the monster moved)
    if now - sp.at >= C.retry then
        sp.want, sp.at, sp.got, sp.skip = math.min(sp.top, sp.want + C.step), now, nil, {}
    end

    sp.walking = false
    -- Wreaker can run to the edge of its 20-yalm Terroanima area. Following its
    -- outward line at Far range can send a caster down the entrance passage.
    local center
    if xi.mobPool and target.getPool and target:getPool() == xi.mobPool.WREAKER and target:getLocalVar('EmptyTerror') ~= 0 then
        local terror = target:getData().terroanima
        center = terror and terror.center
    end

    if place ~= nil and place(sp.want + edge, center) then
        return
    end

    local outside = center and (me.x - center.x) ^ 2 + (me.z - center.z) ^ 2 > 400
    local aim = sp.got or sp.want
    local far = dist < aim - C.tolerance or dist > aim + C.tolerance
    -- A stationary squad caster can be at the right range behind a pillar.
    -- Use the same sight query as Plan destinations and keep the normal walk limits.
    local blockedZone
    if
        not far and now >= (st.casterMoveAt or 0) and not BotIsMoving(id) and
        type(bot.playsBySquadRules) == 'function' and bot:playsBySquadRules() and type(bot.getZone) == 'function'
    then
        local zone = bot:getZone()
        if zone and type(zone.lineOfSight) == 'function' and not zone:lineOfSight(me, fp) then
            blockedZone = zone
        end
    end

    -- The monster can be in range while its target is too far away.
    -- Leave plans, formations, sight recovery and boss boundaries in control.
    local onFarRing = keep == 20 and math.abs(dist - keep) <= C.tolerance
    local cure = not center and (not far or onFarRing) and not blockedZone and cureTarget or nil
    if (outside or far or blockedZone or cure) and now >= (st.casterMoveAt or 0) and not xi.bots.isCasting(bot) then
        st.casterMoveAt = now + C.every
        -- the spot it walked to last time: got nowhere, though it is still out of place -> skipped from now on
        local last = sp.order
        if last ~= nil and math.sqrt((me.x - last.x) ^ 2 + (me.z - last.z) ^ 2) < 0.5 and not BotIsMoving(id) then
            sp.skip[last.key] = true
            sp.dir = nil
        end

        sp.order = nil
        if xi.bots.casterSpot(bot, sp, target, fp, me, center, blockedZone, cure) then
            sp.walking = true
        elseif cure and keep == 20 then
            -- No safe arc at this radius. Try the existing two-yalm step
            -- on the next movement turn, never below the Far minimum.
            if sp.want > sp.low then
                sp.want, sp.at, sp.got = math.max(sp.low, sp.want - 2), now, nil
            end
        elseif far then
            sp.got = nil
            xi.bots.goNearer(bot, st, target, 0, true)
        end
    elseif not BotIsMoving(id) then
        face()
    end
end

-- (casterTurn) walks to the free spot nearest to its distance (CASTER, above). No answer from the navmesh (an area without
-- one, a monster off it): its own line, as before. -> true when it walks (or stands there)
xi.bots.casterSpot = function(bot, sp, target, fp, me, center, blockedZone, cure)
    local C, id = xi.bots.CASTER, bot:getID()
    local move = BotCombatMoveTo or BotMoveTo
    local dx, dz = me.x - fp.x, me.z - fp.z
    if dx * dx + dz * dz < 0.01 then
        dx, dz = 1, 0
    end

    local own = math.atan2(dz, dx)
    local spots = {}
    -- BotCombatMoveTo can offset a destination by 0.8 and snap to ground
    -- another 0.35 away. Leave that room and a little for rounding.
    local radius = center and math.min(sp.want, 18.75) or sp.want
    local furthest = rawget(_G, 'GetFurthestValidPosition')
    if type(furthest) == 'function' then
        -- (nearPosition, utils.cpp: the world angle is 2 pi - (the monster's facing + theta))
        local facing = (fp.rot or 0) / 256 * 2 * math.pi
        for i = 0, C.dirs - 1 do
            local dir = own + i * 2 * math.pi / C.dirs
            local ok, p = pcall(furthest, target, radius, -dir - facing)
            if ok and type(p) == 'table' and p.x ~= nil then
                local px, pz = p.x - fp.x, p.z - fp.z
                local reach = math.min(sp.want, math.sqrt(px * px + pz * pz))
                local key = string.format('%d', (math.floor(math.deg(math.atan2(pz, px)) / 30 + 0.5) * 30) % 360)
                -- A blocked ray may stop at Wreaker's feet. Keep the caster back.
                local safe = not center or (reach >= sp.low and (p.x - center.x) ^ 2 + (p.z - center.z) ^ 2 <= 18.8 ^ 2)
                if cure then
                    safe = safe and reach >= sp.low and (p.x - cure.x) ^ 2 + (p.z - cure.z) ^ 2 <= (cure.limit or C.cure) ^ 2
                end

                if safe and not sp.skip[key] and (not blockedZone or (reach >= sp.low and blockedZone:lineOfSight(p, fp))) then
                    local off = math.abs((math.atan2(pz, px) - (sp.dir or own) + math.pi) % (2 * math.pi) - math.pi)
                    spots[#spots + 1] = { x = p.x, y = p.y or me.y, z = p.z, reach = reach, off = off, key = key }
                end
            end
        end
    end

    -- (no navmesh in this area, or the monster stands off it: the query has no answer)
    if #spots == 0 then
        if center or blockedZone or cure then
            return false -- The original line is unsafe or blocked.
        end

        spots[1] = { x = fp.x + math.cos(own) * sp.want, y = me.y, z = fp.z + math.sin(own) * sp.want, reach = sp.want, off = 0,
                     key = 'own' }
    end

    -- furthest out first; within C.tie yalms of each other, nearest its own line (or the way that worked last time)
    table.sort(spots, function(p, q)
        if math.abs(p.reach - q.reach) > C.tie then
            return p.reach > q.reach
        end

        return p.off < q.off
    end)

    for i = 1, math.min(C.tries, #spots) do
        local p = spots[i]
        if move(id, p.x, p.y, p.z) ~= false then
            sp.got, sp.dir = p.reach, math.atan2(p.z - fp.z, p.x - fp.x)
            sp.order = { x = me.x, z = me.z, key = p.key }
            return true
        end
    end

    return false
end

-- (2026-12-17) who decides where this member stands: alliance_stand.lua for a player with plans (nil: the release's ways)
xi.bots.standBy = function(bot, leader)
    local ally = rawget(xi, 'alliance')
    local stand = type(ally) == 'table' and rawget(ally, 'stand') or nil
    return type(stand) == 'table' and xi.bots.planned(bot, leader) and stand or nil
end

-- Where one that stays back stands in a fight. (2026-11-30) the squad mates' rules (casterTurn above): its job's squad range, or
-- the distance you chose; it stands still while a monster is on it. (2026-12-13, Discord tealeah) at a camp too, as a Classic mate:
-- it stood on its camp spot, 2-4 yalms from the middle of the camp, whatever its Range was. After the fight it goes back there.
xi.bots.backTurn = function(bot, st, leader, target, camp, play)
    -- (alliances) a position call places it: at its mark, away, at the side, spread ... (alliance_marks.lua)
    -- (not while it walks to the enemy of an ability you asked for, st.requestWalk)
    local ally = rawget(xi, 'alliance')
    local stand = xi.bots.standBy(bot, leader)
    if (st.requestWalk or 0) > os.time() then
        -- (below)
    elseif stand ~= nil and stand.first(bot, st, leader, target, true) then
        return
    elseif stand == nil and ally and ally.marks and ally.marks.turn(bot, st, leader, target, true) then
        return
    end

    local keep = play.standOff and play.standOff(bot) or nil
    if (st.requestWalk or 0) > os.time() then
        -- (2026-12-14) it walks to the enemy of an ability you asked for (abilityRequest)
    elseif not camp and xi.bots.steppingIn(bot) and not xi.bots.isCasting(bot) then
        xi.bots.stepIn(bot, leader) -- (stepping in for an area spell of its own: Protectra ...; one that holds a camp does not)
    elseif bot:getLocalVar('SQUAD_POSITION') == 3 and bot:getGambitsEnabled() then
        BotFollow(bot:getID(), leader, 2.5) -- (unified gambits: !squad position <bot> withyou)
    elseif xi.bots.behindTankTurn(bot, target, keep or (xi.bots.CASTER.rows[bot:getMainJob()] or xi.bots.CASTER.default)[1], false) then
        -- (2026-12-10) !squad position <bot> tank: behind the tank, on the line from the monster
    elseif
        stand == nil and
        bot:getGambitsEnabled() and
        xi.bots.behindTurn(bot, target, leader, keep or (xi.bots.CASTER.rows[bot:getMainJob()] or xi.bots.CASTER.default)[1])
    then
        -- (2026-12-19) !squad position <bot> behind: its place in the arc behind the monster, at its distance
        if not BotIsMoving(bot:getID()) then
            bot:lookAt(target:getPos())
        end
    else
        xi.bots.casterTurn(bot, st, target, keep, keep ~= nil and xi.bots.planned(bot, leader), stand ~= nil and function(yalms, center)
            return stand.back(bot, st, leader, target, yalms, camp, center)
        end or nil)
    end
end

-- (2026-11-30, Discord SprinklesAK) a bot that died with you and went to its Home Point waits there for the squad call
-- timer (the launcher's "Squad call timer", squad_config.lua call_cooldown_min, 0-30 minutes, default 5) before it
-- follows you again, as a dead squad mate cannot be called again at once. 0 minutes: it comes back as before.
-- (2026-12-19, the owner's call/death timer decisions) the call/death timer (call_timer.lua): 0 while the player is in a
-- town. No player: the launcher's value.
xi.bots.backWaitSec = function(player)
    return xi.callTimer.seconds(player)
end

-- (2026-12-15, the owner: "giving the player a configuration option ... reraise after combat or hold for the player to call")
-- Getting up: when a fallen member accepts a Raise or its own Reraise. One squad setting, with an exception per member:
--   safe  (the default in an alliance) once no monster fights the player's party or alliance within xi.bots.GETUP_SAFE_RADIUS yalms of
--         where it lies (SquadPartyFoes, the engine's PartyFoes): the monster has gone or lost interest. In the Byakko fights
--         members raised in the middle of the fight stood up weakened and were dead again within 12 and 33 s
--   call  it stays down until "/p get up" (all, a party, a role, its name)
--   now   at once, as the release does (the default in a plain party)
-- "/p get up" always brings it up. The game keeps a Raise offer, and the Reraise offer, open until it is taken or declined
-- (char_entity.cpp m_hasRaise), and no second Raise is cast on a member with one waiting (raise.lua; the engine's
-- raiseWaiting), so either offer can wait. With alliances switched off (xi.v2.party.alliancesOn) every offer is taken at once.
-- Stored: the squad's on the player, SQUAD_GETUP (0 not chosen, 1 call, 2 now, 3 safe; the owner, 2026-12-15: not chosen
-- is "when safe" while the player is in an alliance, "at once" in a plain party, and a choice holds everywhere. A 0 stored
-- before that meant "safe" and now reads as not chosen); a member's exception on its own character,
-- [Squad]ReraiseHold (0 as the squad, 1 call, 2 now, 3 safe). Round 7's "!squad reraise <name> hold" wrote 1 there: it reads
-- as "on my call", as it meant.
xi.bots.RERAISE_HOLD_VAR = '[Squad]ReraiseHold'
xi.bots.GETUP_VAR = 'SQUAD_GETUP'
xi.bots.GETUP_SAFE_RADIUS = 30
xi.bots.GETUP_SQUAD = { [1] = 'call', [2] = 'now', [3] = 'safe' }
xi.bots.GETUP_OWN = { [1] = 'call', [2] = 'now', [3] = 'safe' }
xi.bots.GETUP_WORDS = { safe = 'when safe', call = 'on my call', now = 'at once' }

-- the squad's Getting up in force: the player's choice, else 'safe' in an alliance and 'now' in a plain party. 'safe',
-- 'call' or 'now'
xi.bots.squadGetUp = function(player)
    local ok, v = pcall(player.getCharVar, player, xi.bots.GETUP_VAR)
    local chosen = ok and xi.bots.GETUP_SQUAD[v] or nil
    if chosen ~= nil then
        return chosen
    end

    local okA, kind = pcall(player.checkSoloPartyAlliance, player)
    return (okA and kind == 2) and 'safe' or 'now'
end

-- did the player choose the squad's Getting up (true), or is it the default by situation (false)?
xi.bots.squadGetUpChosen = function(player)
    local ok, v = pcall(player.getCharVar, player, xi.bots.GETUP_VAR)
    return ok and xi.bots.GETUP_SQUAD[v] ~= nil
end

-- the member's own exception, or nil (as the squad)
xi.bots.ownGetUp = function(bot)
    local ok, v = pcall(bot.getCharVar, bot, xi.bots.RERAISE_HOLD_VAR)
    return ok and xi.bots.GETUP_OWN[v] or nil
end

-- when this member gets up: 'safe', 'call' or 'now'
-- (2026-12-16, plans) an order or a tactic first, then its own After a Raise in the plan ([Ally]GetUp_<id> on the player:
-- 1 call, 2 now, 3 safe), then the Defaults' row, then as before
xi.bots.getUpMode = function(bot, leader)
    if not xi.v2.party.alliancesOn() then
        return 'now'
    end

    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    local planned = calls ~= nil and type(calls.planValue) == 'function' and calls.planValue(bot, leader, 'getup') or nil
    if planned ~= nil then
        local ordered = type(calls.ordered) == 'function' and calls.ordered(leader, bot, 'getup')
        -- (2026-12-16, review) by the member's settings id, as the plan's writers key it (a squadmate: its squad row's id)
        local settings = xi.alliance.memberSettings
        local okId, id = false, nil
        if type(settings) == 'table' and type(settings.settingsId) == 'function' then
            okId, id = pcall(settings.settingsId, leader, bot)
        end

        local okOwn, own = pcall(leader.getCharVar, leader, string.format('[Ally]GetUp_%d', okId and id or bot:getID()))
        if not ordered and okOwn and xi.bots.GETUP_OWN[own] ~= nil then
            return xi.bots.GETUP_OWN[own]
        end

        return planned
    end

    return xi.bots.ownGetUp(bot) or (leader ~= nil and xi.bots.squadGetUp(leader)) or 'safe'
end

-- no monster fights the player's party or alliance within GETUP_SAFE_RADIUS yalms of where the member lies. True where the
-- server cannot tell (an older map server without SquadPartyFoes, or no player)
xi.bots.safeToRise = function(bot, leader)
    local foes = rawget(_G, 'SquadPartyFoes')
    if type(foes) ~= 'function' or leader == nil then
        return true
    end

    local pos = bot:getPos()
    local ok, n = pcall(foes, leader, pos.x, pos.y, pos.z, xi.bots.GETUP_SAFE_RADIUS)
    return not ok or type(n) ~= 'number' or n == 0
end

-- (dead branch, every turn while it is down) -> true while it keeps the offer it has (a Raise, or its own Reraise) open.
-- st.getUp: "/p get up" reached it this fall. Its player standing again in another area (back at the Home Point) ends the wait:
-- then it releases and comes along (st.releaseNow, st.releaseBack). st.getUpWait: why it waits now ('safe' or 'call'), for the
-- line said once a fall and for "/p get up"; st.ownReraise: the offer is its own Reraise (it had Reraise on when it fell)
xi.bots.reraiseHold = function(bot, st, offered, fellNow, leader)
    if fellNow then
        st.ownReraise, st.offerSeen, st.ownGone = nil, nil, nil
    end

    -- (its own Reraise is the first offer of a fall, when it had Reraise on; any later one is somebody's Raise)
    if offered and not st.offerSeen then
        st.offerSeen = true
        st.ownReraise = (st.hadReraise == true and not st.ownGone) or nil
    elseif not offered and st.offerSeen then
        st.offerSeen, st.ownReraise, st.ownGone = nil, nil, true
    end

    local mode = (offered and not st.getUp) and xi.bots.getUpMode(bot, leader) or 'now'
    local holding = mode == 'call' or (mode == 'safe' and not xi.bots.safeToRise(bot, leader))
    if holding and leader ~= nil and leader:isAlive() and leader:getZoneID() ~= bot:getZoneID() then
        holding, st.releaseNow, st.releaseBack = false, true, true
    end

    st.getUpWait = holding and mode or nil
    return holding
end -- (end of the Reraise hold)

-- (2026-12-19, review 2) a living monster within xi.bots.ATTACKER_RANGE yalms that has this member as its target, or nil
-- (one held where it is on its way to you fights back: bots.lua's same-area hold)
xi.bots.ATTACKER_RANGE = 15
xi.bots.attackerOf = function(bot)
    -- (review 3) no area scan unless something has it on its hate list (as T.fighting asks the player)
    local okE, hated = pcall(bot.hasEnmity, bot)
    if okE and hated == false then
        return nil
    end

    for _, mob in pairs(bot:getZone():getMobs()) do
        local target = mob:isAlive() and mob:isEngaged() and mob:getTarget() or nil
        if target ~= nil and target:getID() == bot:getID() and bot:checkDistance(mob) <= xi.bots.ATTACKER_RANGE then
            return mob
        end
    end

    return nil
end

-- (2026-12-19, review) how a member that was asked to come is on its way, in a few words: 'about 2 min', 'once the fight is
-- over' (its trip is due, or it is in your area, and you fight), or nil when it comes now. how: call_timer.lua T.arrive's answer
xi.bots.wayWords = function(player, id, how)
    if how == nil then
        return nil
    end

    return xi.callTimer.onWayAbout(player, id)
end

-- `leader`: the player its zone follow goes after (co-op: not always the first player of its party)
-- (2026-12-19, the owner's travel-time decisions) a member on its way (its trip, [Bot]BackAt: a call or an invite in the
-- field, its Home Point after a fall, a job change) comes once its trip is over, and never into a fight (but for realistic
-- travel, which no fight holds: T.fightHolds): not while its keeper, the player it follows, their party or their alliance
-- fight (call_timer.lua T.fighting), called or fallen, at timer 0 too. A trip due more than T.FIGHT_HOLD_S ago no longer waits for a fight. One with no trip (it was with you and
-- follows you over a zone line) comes as before. The player it follows in a town: its trip ends there (the zone-in's town
-- clear cannot see the bots of the party yet), apart from its keeper's Hardcore floor after a fall and a job-change trip
xi.bots.backReady = function(bot, leader)
    local T = xi.callTimer
    local ok, at = pcall(function() return bot:getCharVar(T.BOT_BACK) end)
    if not ok or type(at) ~= 'number' or at <= 0 then
        return true
    end

    local now = os.time()
    if at - now > T.maxTrip() then -- (a clock that went back: never stuck)
        pcall(function() bot:setCharVar(T.BOT_BACK, 0) end)
        return true
    end

    local okK, keeper, follows = pcall(T.keeperOf, bot, leader)
    if not okK then
        keeper, follows = nil, leader
    end

    local okT, town = false, false
    if follows ~= nil then
        okT, town = pcall(T.atOnce, follows)
    end

    if okT and town == true and bot:getCharVar(T.BOT_TRIP) ~= at then
        local okF, floor = false, 0
        if keeper ~= nil then
            okF, floor = pcall(T.floor, keeper, bot)
        end

        local target = math.min(at, (okF and type(floor) == 'number') and floor or 0)
        if target <= now then
            pcall(function() bot:setCharVar(T.BOT_BACK, 0) end)
            return true
        end

        if target ~= at then
            pcall(function() bot:setCharVar(T.BOT_BACK, target) end)
        end

        return false
    end

    if now < at then
        return false
    end

    for _, asked in pairs({ keeper = keeper, follows = follows }) do
        local okW, holds = pcall(T.fightHolds, asked, at)
        if okW and holds == true then
            return false
        end
    end

    pcall(function() bot:setCharVar(T.BOT_BACK, 0) end)
    return true
end

-- (bots.cpp registers BotList & co. AFTER the Lua modules load, so this is checked when a command is used)
local function moduleBuilt()
    return type(BotList) == 'function'
end

local THINK_MS = 1000
local ZONE_FOLLOW_S = 5 -- seconds after you change area before a following bot comes after you
local MELEE_STOP = 1.5 -- yalms: how close a bot stands to a mob it is hitting
local RACES = { humem = 1, humef = 2, elvm = 3, elvf = 4, tarum = 5, taruf = 6, mithra = 7, galka = 8 }
local JOBS = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6 }

local lifeOk, life = pcall(require, 'modules/custom/lua/bots_life')
if not lifeOk or type(life) ~= 'table' then
    print('[bots] roster and town life are off: bots_life.lua could not be loaded: ' .. tostring(life))
    life = nil
end

local huntOk, hunt = pcall(require, 'modules/custom/lua/bots_hunt')
if not huntOk or type(hunt) ~= 'table' then
    print('[bots] hunting is off: bots_hunt.lua could not be loaded: ' .. tostring(hunt))
    hunt = nil
end

local craftOk, craft = pcall(require, 'modules/custom/lua/bots_craft')
if not craftOk or type(craft) ~= 'table' then
    print('[bots] crafting, gathering and the auction house are off: bots_craft.lua could not be loaded: ' .. tostring(craft))
    craft = nil
end

if craft then
    craft.setup(hunt)
end

local chatOk, talk = pcall(require, 'modules/custom/lua/bots_chat')
if not chatOk or type(talk) ~= 'table' then
    print('[bots] bot conversations are off: bots_chat.lua could not be loaded: ' .. tostring(talk))
    talk = nil
end

local partyOk, partyPlay = pcall(require, 'modules/custom/lua/bots_party')
if not partyOk or type(partyPlay) ~= 'table' then
    print('[bots] party roles are off: bots_party.lua could not be loaded: ' .. tostring(partyPlay))
    partyPlay = nil
end

-- (behindTurn) does this member keep a distance from its monster?
xi.bots.staysBack = function(bot)
    return partyPlay ~= nil and partyPlay.stayBack(bot) == true
end

local jobsOk, jobs = pcall(require, 'modules/custom/lua/bots_jobs')
if not jobsOk or type(jobs) ~= 'table' then
    print('[bots] subjobs and job changes are off: bots_jobs.lua could not be loaded: ' .. tostring(jobs))
    jobs = nil
end

local lsOk, linkshells = pcall(require, 'modules/custom/lua/bots_ls')
if not lsOk or type(linkshells) ~= 'table' then
    print('[bots] linkshells are off: bots_ls.lua could not be loaded: ' .. tostring(linkshells))
    linkshells = nil
end

-- (2026-12-19) linkpearls a player gives a bot (or a squad mate's body): it wears it and talks on that linkshell
local givenOk, given = pcall(require, 'modules/custom/lua/bots_given_ls')
if not givenOk or type(given) ~= 'table' then
    print('[bots] given linkpearls are off: bots_given_ls.lua could not be loaded: ' .. tostring(given))
    given = nil
end

local inviteOk, invites = pcall(require, 'modules/custom/lua/bots_invite')
if not inviteOk or type(invites) ~= 'table' then
    print('[bots] bot invites are off: bots_invite.lua could not be loaded: ' .. tostring(invites))
    invites = nil
end

local bcnmOk, bcnm = pcall(require, 'modules/custom/lua/bots_bcnm')
if not bcnmOk or type(bcnm) ~= 'table' then
    print('[bots] battlefields are off: bots_bcnm.lua could not be loaded: ' .. tostring(bcnm))
    bcnm = nil
end

local gearOk, gear = pcall(require, 'modules/custom/lua/bots_gear')
if not gearOk or type(gear) ~= 'table' then
    print('[bots] bot gear is off: bots_gear.lua could not be loaded: ' .. tostring(gear))
    gear = nil
end

local stackOk, stacking = pcall(require, 'modules/custom/lua/bots_stack')
if not stackOk or type(stacking) ~= 'table' then
    print('[bots] bag stacking is off: bots_stack.lua could not be loaded: ' .. tostring(stacking))
    stacking = nil
end

local petsOk, petsMod = pcall(require, 'modules/custom/lua/bots_pets')
if not petsOk or type(petsMod) ~= 'table' then
    print('[bots] pets are off: bots_pets.lua could not be loaded: ' .. tostring(petsMod))
    petsMod = nil
end

local growthOk, growth = pcall(require, 'modules/custom/lua/bots_growth')
if not growthOk or type(growth) ~= 'table' then
    print('[bots] growing while away is off: bots_growth.lua could not be loaded: ' .. tostring(growth))
    growth = nil
end

local questsOk, quests = pcall(require, 'modules/custom/lua/bots_quests')
if not questsOk or type(quests) ~= 'table' then
    print('[bots] quests and missions are off: bots_quests.lua could not be loaded: ' .. tostring(quests))
    quests = nil
end

-- teleport shouts: bots who want a Teleport, and a bot white mage who answers yours (bots_tele.lua)
local teleOk, tele = pcall(require, 'modules/custom/lua/bots_tele')
if not teleOk or type(tele) ~= 'table' then
    print('[bots] teleport shouts are off: bots_tele.lua could not be loaded: ' .. tostring(tele))
    tele = nil
end

-- written dialogue: linkshell chatter, hellos, reactions to what really happened, answers without the AI
-- (bots_dialogue.lua, lines from C:\FFXISOLO\dialogue)
local dialogueOk, dialogue = pcall(require, 'modules/custom/lua/bots_dialogue')
if not dialogueOk or type(dialogue) ~= 'table' then
    print('[bots] written dialogue is off: bots_dialogue.lua could not be loaded: ' .. tostring(dialogue))
    dialogue = nil
end

-- bot players on your friend list: how they feel about you, hellos, cheers, help offers (bots_friends.lua)
local friendsOk, friends = pcall(require, 'modules/custom/lua/bots_friends')
if not friendsOk or type(friends) ~= 'table' then
    print('[bots] bot friendships are off: bots_friends.lua could not be loaded: ' .. tostring(friends))
    friends = nil
end

-- (2026-11-21) emotes at the right moments, a memory for where it died, a life story, the town gates
-- (bots_extras.lua and the four files it loads; each has its own switch: !extras)
local botExtrasOk, botExtras = pcall(require, 'modules/custom/lua/bots_extras')
if not botExtrasOk or type(botExtras) ~= 'table' then
    print('[bots] the 2026-11-21 additions are off: bots_extras.lua could not be loaded: ' .. tostring(botExtras))
    botExtras = nil
end

xi.bots.extras = botExtras -- (bots_hunt.lua and bots_life.lua ask it where to go and how to leave)

local HUNT_CHECK = { 5 * 60, 15 * 60 } -- seconds in town between two "go hunting?" thoughts
local DEAD_ALONE = { 15, 40 }          -- seconds dead (not with you) before it returns to its Home Point
local DEAD_WITH_YOU = 180              -- with you: it waits this long for a Raise (when someone in the party can cast one)
local DEAD_NO_RAISE = 30               -- with you, but nobody in the party can Raise: it goes home after this
local REST_STILL_S = 8                 -- you stood still this long, out of a fight: a bot low on HP/MP sits down to rest
-- (2026-12-15, soak S: with 17 members the follow trail holds the last ones 10 to 13 yalms behind you, and they stood there
-- low on MP and never sat) it sits where it follows, within this many yalms of you (was 10)
xi.bots.REST_NEAR = 20

-- someone alive in the bot's party who can cast Raise, by main or support job and level (data/spells.yaml).
-- (2026-12-19, Discord Jaymz) it was WHM 25+ and RDM 35+ as the main job only: with a PLD, a SCH or a /WHM to raise it, it left after 30 s
xi.bots.RAISE_JOBS = { [3] = 25, [5] = 38, [7] = 50, [20] = 35 }
-- (alliances, 2026-12-13) or in another party of its alliance: Raise reaches any alliance member. Outside an alliance
-- getAlliance is the party.
-- (2026-12-14) the party only, as before, with alliances switched off (xi.v2.party.alliancesOn)
local function partyCanRaise(bot)
    local around = xi.v2.party.alliancesOn() and bot:getAlliance() or bot:getParty()
    for _, m in pairs(around or {}) do
        if m:getID() ~= bot:getID() and m:isAlive() then
            local main, sub = xi.bots.RAISE_JOBS[m:getMainJob()], xi.bots.RAISE_JOBS[m:getSubJob()]
            if (main and m:getMainLvl() >= main) or (sub and m:getSubLvl() >= sub) then
                return true
            end
        end
    end

    return false
end

local function tell(player, text)
    player:printToPlayer('[Bots] ' .. text, (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 29)
end

-- (2026-12-20, the owner: the perk "Call back after a fall" retired, its effect for every member) the player calls or
-- invites a bot player that lies fallen in the player's party or alliance (!bots come, the Friends tab's Invite): it is
-- released now and its trip back starts, as a New squadmate called (call_timer.lua T.releaseOnCall). (!bots invite with
-- the plans switch off stays the release's: tests/test_bots_friends_panel.lua.) -> nil when it does not lie fallen with
-- the player; else T.releaseOnCall's answer ('sent', 'held', 'rising', 'stays') and the line that tells the player
-- (T.releaseWords)
xi.bots.callFallen = function(player, bot)
    local id = bot:getID()
    if not xi.callTimer.withPlayer(player, id) then
        return nil
    end

    -- (review) in co-op, one that plays with the other player of the alliance is that player's to call
    local alliance = rawget(xi, 'alliance')
    local okW, other = false, nil
    if type(alliance) == 'table' and type(alliance.playsWith) == 'function' then
        okW, other = pcall(alliance.playsWith, player, bot)
    end

    if okW and other ~= nil then
        return nil
    end

    local how = xi.callTimer.releaseOnCall(bot, player)
    if how == nil then
        return nil
    end

    -- (2026-12-20) sent home: it says in your party that it is on its way (the caller prints the words)
    if how == 'sent' then
        xi.callTimer.sayOnWay(player, id)
    end

    return how, xi.callTimer.releaseWords(player, id, bot:getName(), how)
end

-- (2026-12-16) the plans menu's path: the switch "Alliances and plans" on and this player's squadmates New
-- (squad_recruits.lua R.plansOn asks squad.lua's xi.squad.plansOn, or the switch alone on a server without it yet)
local function plansOn(player)
    local recruits = rawget(xi, 'recruits')
    if type(recruits) == 'table' and type(recruits.plansOn) == 'function' then
        return recruits.plansOn(player)
    end

    return xi.v2.party.alliancesOn()
end

-- id, entity (nil when offline), row
local function botByName(name)
    if not name then
        return nil
    end

    name = string.lower(name)
    for id, row in pairs(BotList()) do
        if row.name and string.lower(row.name) == name then
            return id, (row.online and GetPlayerByID(id) or nil), row
        end
    end

    return nil
end

local function allBotIds()
    local out = {}
    for id in pairs(BotList()) do
        out[#out + 1] = id
    end

    return out
end

-- a line a bot says in your party reaches your squad mates too (squad.lua: they hear it, may answer, remember it)
local function toSquad(bot, text)
    if not (xi.v2.party and xi.v2.party.onBotSay) then
        return
    end

    for _, member in pairs(bot:getParty() or {}) do
        if member:getObjType() == xi.objType.PC and not BotIsBot(member:getID()) then
            pcall(xi.v2.party.onBotSay, member, bot:getName(), text)
        end
    end
end

xi.bots.toSquad = toSquad

local function chat(bot, kind, text)
    BotChat(bot:getID(), kind, text)
    if kind == 4 then
        toSquad(bot, text)
    end
end

-- (2026-12-13, SprinklesAK) "No squad or bot chatter" (QUIET_CHATTER, squad.lua xi.squad.quietBots) drops every line a bot
-- says. An answer to something you asked or ordered ("can't get to Mira", "you need 400 gil for it", "k, staying here") is
-- not chatter: without it a request that cannot be done fails without a word. Answers go out with the rule on too, through
-- the game's own BotChat that the rule wraps (BotChatLoud, set at the first log in). With the rule off nothing changes.
xi.bots.answer = function(botId, kind, text)
    -- (2026-12-15) the session record: a member's answer
    local record = rawget(xi, 'record')
    if record ~= nil and next(record.sessions) ~= nil then
        record.said(botId, text)
    end

    local say = rawget(_G, 'BotChatLoud')
    if type(say) ~= 'function' then
        say = BotChat
    end

    return say(botId, kind, text)
end

local function answer(bot, kind, text)
    xi.bots.answer(bot:getID(), kind, text)
    if kind == 4 then
        toSquad(bot, text)
    end
end

-----------------------------------
-- the brain: one decision per second per bot
-----------------------------------
local state = {} -- [bot id] = { mode = 'follow'|'stay', attacking = target id, life = town plan, hunt = field plan }

-- (alliances, 2026-12-13) a bot's state table for the other files (alliance*.lua read and set st.mode); nil when it has none
xi.bots.state = function(id)
    return state[id]
end

-- a bot that leaves a party on purpose (a teleport job done, its own plans) forgets who it played with, so the
-- zone-change rejoin in think() never pulls it back in. (Wrapped at the first brain start: the C++ side registers
-- BotLeaveParty after this file is loaded.)
local leaveWrapped = false
local function wrapLeaveParty()
    if leaveWrapped or type(BotLeaveParty) ~= 'function' then
        return
    end

    leaveWrapped = true
    local rawLeaveParty = BotLeaveParty
    BotLeaveParty = function(id, ...)
        local s = state[id]
        if s then
            s.withName, s.withLostAt = nil, nil
        end

        return rawLeaveParty(id, ...)
    end
end
if bcnm then
    bcnm.setup(state, hunt, craft)
end

if invites then
    invites.setup(state)
end

if craft and gear and craft.setGear then
    craft.setGear(gear)
end

if hunt then
    hunt.setup(state)
    if partyPlay and hunt.setParty then
        hunt.setParty(partyPlay)
    end

    if craft and hunt.setCraft then
        hunt.setCraft(craft) -- (2026-12-03: a full bag on a hunt is a market errand, bots_hunt.lua)
    end
end

if botExtras then
    pcall(botExtras.setup, state)
end

if quests then
    quests.setup(state, hunt, life)
end

-- (tele.setup runs after joinAskedParty exists: see below)

if growth then
    growth.setup(craft, quests, jobs, life and life.config(), gear)
end

local function realLeader(bot)
    local leader = bot:getPartyLeader()
    -- a bot leading its own exp party or battlefield run (bots_invite.lua asked you along): the bots keep to their
    -- plan and you are a guest in it, not the one they follow
    if leader and BotIsBot(leader:getID()) then
        local lst = state[leader:getID()]
        if lst and ((lst.hunt and lst.hunt.leaderOf) or (lst.bf and lst.bf.role == 'leader')) then
            return nil
        end
    end

    -- (alliances, 2026-12-13) the player it follows, found across the alliance too: a member of party 2 or 3 follows the
    -- player in party 1 (alliance.lua A.controllerOf; for one party it is the rule below). As before, only a player it
    -- shares a party or an alliance with: a squadmate on its way to its owner, or at home after a fall, has none yet.
    if xi.alliance and xi.alliance.controllerOf then
        local controller = xi.alliance.controllerOf(bot)
        for _, member in pairs(controller and bot:getAlliance() or {}) do
            if member:getID() == controller:getID() then
                return controller
            end
        end

        return nil
    end

    -- Co-op visitors keep their own New squadmates even with Alliances switched off.
    -- Joining the party through its leader does not give that player the visitor's card.
    local settings = xi.v2 and xi.v2.member
    if settings and settings.visitorController then
        local claimed, owner = settings.visitorController(bot)
        if claimed then
            return owner
        end
    end

    if leader and leader:getID() ~= bot:getID() and leader:getObjType() == xi.objType.PC and not BotIsBot(leader:getID()) then
        return leader
    end

    -- the party leader may be another bot: then follow the first real player in the party
    for _, member in pairs(bot:getParty() or {}) do
        if member:getObjType() == xi.objType.PC and not BotIsBot(member:getID()) then
            return member
        end
    end

    return nil
end

-----------------------------------
-- Camps (2026-11-17): your squad camp (!squad camp, the Squad menu's Camp row) holds the bot players in your party
-- too. They stand around the camp spot instead of following you, fight whatever anyone in the party fights within
-- your Fight radius of it (CAMP_FIGHT unless set), and rest there when low (the camp rest switch). One of them can pull (!squad pull <name>,
-- or the menu's Puller list): it picks a monster the way the squad puller does (your pull levels and monster
-- picks), shoots it if it has a ranged weapon or tags it, and runs it back to camp.
-----------------------------------
local CAMP_FIGHT = 20          -- (2026-12-12) yalms, when the camp does not say (c.fight: xi.squad.campInfo)
local CAMP_PULL_GIVE_UP = 120  -- seconds before a pull that went nowhere is dropped
local CAMP_PULL_FLEE_HP = 40
local CAMP_PULL_NEAR = 10       -- a pulled monster this close to the camp spot has been brought in
-- (2026-12-16, Discord Jaymz "squad resets on tank death") a monster at the side of a party member (CAMP_LEASH_SIDE yalms), or on one who
-- has left the Fight radius, is the camp's fight out to CAMP_LEASH times the Fight radius from the camp spot
local CAMP_LEASH, CAMP_LEASH_SIDE = 2, 8

local function campOf(leader)
    if not (xi.v2.party and xi.v2.party.campInfo) then
        return nil
    end

    local ok, c = pcall(xi.v2.party.campInfo, leader)
    return ok and c or nil
end

-- Use the same floor limit as the camp's pull picker. A plan without a
-- camp uses the leader's position and keeps its usual range checks.
local function campFloor(c, p)
    return c.zone == nil or c.y == nil or p.y == nil or math.abs(p.y - c.y) <= (CAMP_MAX_DY or 14)
end

local function nearCamp(c, ent, range)
    local p = ent:getPos()
    return campFloor(c, p) and (p.x - c.x) ^ 2 + (p.z - c.z) ^ 2 <= range * range
end

-- (2026-12-18, Discord Tetsu "Mates disengaging combat" / "Puller disengages BLM mobs") your own target, the camp's focus and the
-- monster the puller brought stay the camp's fight while they attack the party, out to the reach of an attack order from the camp
-- spot (xi.bots.ORDER_LEASH): a caster or shooter stops outside the Fight radius, and the mates let go of it mid-fight
local CAMP_OWN_LEASH = 60

-- is this monster engaged on a member of your party (or alliance) or on a member's pet?
local function onPartyOf(leader, mob)
    local t = mob:isEngaged() and mob:getTarget() or nil
    if t == nil then
        return false
    end

    local okM, master = pcall(function()
        local m = t:getMaster()
        return (m ~= nil and type(m) ~= 'number' and type(m) ~= 'boolean') and m:getID() or nil
    end)

    local ids = { [t:getID()] = true }
    if okM and master ~= nil then
        ids[master] = true
    end

    local okA, ally = pcall(function()
        return xi.v2.party.alliancesOn() and leader:getAlliance() or nil
    end)

    for _, list in ipairs({ leader:getPartyWithTrusts() or {}, (okA and ally) or {} }) do
        for _, m in pairs(list) do
            if ids[m:getID()] then
                return true
            end
        end
    end

    return false
end

-- what to fight at camp: anything someone in your party (squad mates included) fights near camp, or the monster
-- this bot brought back
-- (2026-12-06, parity audit gap 1) the monster of your !squad attack order (squad.lua writes SQUAD_ATTACK_TARGET / _ZONE /
-- _SEEN on you), with the squad mates' rules (CTrustController::OrderedTarget): alive, a monster, in your zone, within 60
-- yalms of you, and looked at in the last 15 s (each look renews it); otherwise the order is over. nil when there is none.
-- (2026-12-12, the owner) it holds also when you fall: they finish what you sent them at.
xi.bots.ORDER_LEASH, xi.bots.ORDER_STALE = 60, 15
xi.bots.orderedTarget = function(leader)
    local targid = leader:getLocalVar('SQUAD_ATTACK_TARGET')
    if targid == 0 then
        return nil
    end

    local mob = xi.bots.mobByTargid(leader, targid)
    local fresh = os.time() <= leader:getLocalVar('SQUAD_ATTACK_SEEN') + xi.bots.ORDER_STALE
    if
        mob == nil or not mob:isAlive() or mob:getObjType() ~= xi.objType.MOB or
        leader:getLocalVar('SQUAD_ATTACK_ZONE') ~= leader:getZoneID() or not fresh or
        leader:checkDistance(mob) > xi.bots.ORDER_LEASH
    then
        leader:setLocalVar('SQUAD_ATTACK_TARGET', 0)
        return nil
    end

    leader:setLocalVar('SQUAD_ATTACK_SEEN', os.time())
    return mob
end

-- (2026-12-15, soak S: "attack" on a monster 71 yalms away, and on a Phuabo still under the ground, was answered "on it"
-- and nobody fought; eighteen members stood engaged for 90 s on the Phuabo) why an attack order on this monster cannot be
-- carried out, or nil: one nobody can target now, or one beyond the leash (ORDER_LEASH) from you
xi.bots.orderProblem = function(leader, mob)
    if xi.v2.party.alliancesOn() and mob:getUntargetable() then -- (off: the release knows only the leash)
        return 'that one cannot be targeted now'
    end

    local d = leader:checkDistance(mob)
    if d > xi.bots.ORDER_LEASH then
        return string.format('that one is %d yalms from you, orders reach %d', math.floor(d), xi.bots.ORDER_LEASH)
    end

    return nil
end

-- is this a member of a player who uses plans (alliance_calls.lua C.plansFor)? Everything below that differs from the release asks it
xi.bots.planned = function(bot, leader)
    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    return calls ~= nil and leader ~= nil and type(calls.plansFor) == 'function' and calls.plansFor(bot, leader) == true
end

-- (2026-12-17, the owner: "stop" held for a second, then Join fights or the camp sent them back) Stop, with plans: the members it
-- reached take no monster by themselves, not yours, not one that attacks them, not the camp's, until you give them an attack
-- order, or you put your weapon away and engage again (free: you have it away since). An attack, a pull you order, the camp's
-- Start, a reset and another area end it as well. -> does it hold this turn?
xi.bots.stopped = function(bot, st, leader)
    local stop = st.stopped
    if stop == nil then
        return false
    end

    local engaged = leader:isEngaged()
    stop.free = stop.free or not engaged
    if
        (engaged and stop.free) or
        stop.zone ~= bot:getZoneID() or
        not xi.bots.planned(bot, leader)
    then
        st.stopped = nil
        return false
    end

    return true
end

xi.bots.stopMember = function(player, member, st)
    if xi.bots.planned(member, player) then
        st.stopped = { zone = member:getZoneID(), free = not player:isEngaged() }
        member:setLocalVar('SQUAD_FIGHT_ON_HOLD', 0) -- (no 30 seconds: the stop itself holds)
        return true
    end

    return false
end

-- every member of yours fights by its settings again (the camp's Start, a pull you order, !squad attack)
xi.bots.endStop = function(player)
    local ally = xi.alliance
    for _, member in ipairs(ally ~= nil and type(ally.all) == 'function' and ally.all(player) or {}) do
        local st = xi.bots.state(member:getID())
        if st ~= nil then
            st.stopped = nil
        end
    end
end

-- a new !squad attack is for every member again, whatever it was told before. (2026-12-17, review) With plans it is the order "attack"
-- in party chat gives (st.order): the same end, the same line in In force. SQUAD_ATTACK_TARGET on you is for Classic mates alone then
xi.bots.newSquadAttack = function(player, mob)
    xi.bots.endStop(player)
    local ally = xi.alliance
    for _, member in ipairs(ally ~= nil and type(ally.all) == 'function' and ally.all(player) or {}) do
        local st = xi.bots.state(member:getID())
        if st ~= nil then
            st.lift = mob ~= nil and mob:getID() or nil
            if mob ~= nil and xi.bots.planned(member, player) then
                st.order = mob:getID()
                member:setLocalVar('SQUAD_ORDER_TARGET', mob:getTargID())
            end
        end
    end

    if ally ~= nil and type(ally.refresh) == 'function' then
        ally.refresh(player)
    end
end

-- (alliances, 2026-12-13, soak: "attack <t>" in party chat was answered "on it" and dropped at the bot's next turn unless you
-- fought the monster yourself) "attack" in party chat is an order as !squad attack is: every member the line reached fights
-- that monster until it is dead or you say "stop", whatever you do yourself, in a single party too. Kept per member
-- (st.order), because the line may name one member or one party. It ends as your own order does: the monster is dead or
-- gone, or you are in another area or more than ORDER_LEASH yalms from it; (2026-12-14) also at a new "attack", at
-- "follow", "stay", "reset all" (alliance.lua A.reset), and when you engage another monster yourself while the member
-- defends the party (xi.bots.defends). The Squads panel shows it in force ("attack <t>", ended by "stop"). While it stands the member carries
-- SQUAD_ORDER_TARGET, so a kill order leaves its spells on the ordered monster (gambits_container.cpp KillTarget); after
-- it the kill order counts again.
-- (2026-12-17, the owner) With plans it stands until the monster is dead or out of reach, also when you turn to another one: only
-- "stop", "follow", "stay", a new attack, a reset or its x in In force end it. After it they go by their rows again.
xi.bots.memberOrder = function(bot, st, leader)
    if st.order == nil then
        return nil
    end

    local mob = GetMobByID(st.order)
    if
        mob == nil or not mob:isAlive() or
        mob:getZoneID() ~= bot:getZoneID() or
        leader:getZoneID() ~= bot:getZoneID() or
        (not xi.bots.planned(bot, leader) and leader:isEngaged() and leader:getTarget() ~= nil and leader:getTarget():getID() ~= mob:getID() and
            xi.bots.defends(bot, leader))
    then
        st.order = nil
        bot:setLocalVar('SQUAD_ORDER_TARGET', 0)
        return nil
    end

    -- (2026-12-15, soak S, the owner: "if an order cannot be carried out, say why") an order the members can no longer
    -- carry out (the monster beyond the leash, or one nobody can target now) ends with one line saying so, not in silence
    local why = xi.bots.orderProblem(leader, mob)
    if why ~= nil then
        st.order = nil
        bot:setLocalVar('SQUAD_ORDER_TARGET', 0)
        if xi.v2.party.alliancesOn() and leader:getLocalVar('ORDER_DROP_SAID') ~= mob:getTargID() then
            leader:setLocalVar('ORDER_DROP_SAID', mob:getTargID())
            xi.bots.answer(bot:getID(), 4, string.format('%s, so we stop.', why))
        end

        return nil
    end

    return mob
end


-- (2026-12-17, the owner) when a member of a player with plans fights by itself: the row "Join fights" (alliance_calls.lua CALL.join).
-- 'defend' with you, or if the party is attacked; 'me' with you only; 'order' never by itself
xi.bots.joins = function(bot, leader)
    local calls = xi.alliance.calls
    if calls.planValue(bot, leader, 'assist') == 'off' then
        return 'order'
    end

    return calls.planValue(bot, leader, 'defend') == 'off' and 'me' or 'defend'
end

-- the furthest it goes to fight (the row "Engage distance"), in yalms, and from where: its mark, the camp, else you; when you have
-- fallen, from where it stands itself (you may lie far from where they were still fighting)
xi.bots.engageDistance = function(bot, leader)
    local calls = xi.alliance.calls
    return calls.planValue(bot, leader, 'engagedist') or calls.ENGAGE.default
end

xi.bots.placeOf = function(bot, leader, camp)
    return camp or (leader:isAlive() and leader or bot):getPos()
end

-- what it fights by itself, at a mark, at the camp and with you alike. -> the monster or nil, and whether it is the one you fight
--  * 'me': the one you engaged, while you do. What attacks them is ignored, so you can run past a train. When you have fallen
--    (you cannot engage then) they fight what is on the party;
--  * 'defend': that, and any monster that attacks the party, whether you fight or not;
--  * the one it fights already first: one it took within its distance is fought until it is dead (or beyond ORDER_LEASH). (2026-12-22)
--    But when you engage another one they go to yours, as without plans; the Tank and a member at a mark of its own keep theirs;
--  * then what its party fights already (xi.bots.groupFoe), then the nearest;
--  * a monster counts when it stands within the distance, or attacks a member who does. One being pulled counts once it is at
--    the camp (CAMP_PULL_NEAR), so nobody runs out to it
xi.bots.planTarget = function(bot, leader, camp)
    local joins = xi.bots.joins(bot, leader)
    if joins == 'order' then
        return nil, false
    end

    local place, far = xi.bots.placeOf(bot, leader, camp), xi.bots.engageDistance(bot, leader)
    local yours = leader:isAlive() and leader:isEngaged() and leader:getTarget() or nil
    local anchor = camp and (camp.pullCamp or camp)
    local pulled = anchor ~= nil and anchor.state == 'pulling' and anchor.targetEnt or nil
    local function fits(mob, reach)
        return mob ~= nil and mob:isAlive() and mob:getObjType() == xi.objType.MOB and nearCamp(place, mob, reach) and
            not (pulled ~= nil and pulled:getID() == mob:getID() and not nearCamp(anchor, mob, CAMP_PULL_NEAR))
    end

    local isYours = function(mob)
        return yours ~= nil and yours:getID() == mob:getID()
    end

    local now = bot:isEngaged() and bot:getTarget() or nil
    local defends = joins == 'defend' or not leader:isAlive()
    -- (2026-12-18, Discord Tetsu "Mates disengaging combat") at a camp, yours also beyond the distance while it attacks the party, out
    -- to the leash (a caster or shooter stops short of the camp: they let go of it mid-fight)
    local toYours = fits(yours, far) or (camp ~= nil and fits(yours, xi.bots.ORDER_LEASH) and onPartyOf(leader, yours))
    if fits(now, xi.bots.ORDER_LEASH) and (isYours(now) or (defends and now:getTarget() ~= nil)) then
        -- (2026-12-22, Discord FalconX51 "they stay on the first monster") yours is another one now: to that one
        if
            toYours and not isYours(now) and
            not xi.bots.campTank(bot) and not xi.bots.ownPlace(bot) and
            xi.bots.foeIsFree(bot, leader, yours)
        then
            return yours, true
        end

        return now, isYours(now)
    end

    if toYours then
        return yours, true
    elseif not defends then
        return nil, false
    end

    -- the monster the puller brought first (SQUAD_CAMP_FOCUS on you, squad.lua SQUAD_CAMPX.home)
    local focus = camp ~= nil and leader:getLocalVar('SQUAD_CAMP_FOCUS') or 0
    local brought = focus ~= 0 and xi.bots.mobByTargid(leader, focus) or nil
    -- (2026-12-18, Discord Tetsu "Puller disengages BLM mobs") out to the leash while it is on the party: a caster stops short
    if brought ~= nil and brought:getTarget() ~= nil and (fits(brought, far) or (fits(brought, xi.bots.ORDER_LEASH) and onPartyOf(leader, brought))) then
        return brought, false
    end

    -- (2026-12-26, Discord Dragus) the pulled monster has come in and its puller is not quite back: it goes before its links
    if pulled ~= nil and pulled:isEngaged() and fits(pulled, far) then
        return pulled, false
    end

    local group = xi.bots.groupFoe(bot, leader, function(mob)
        return fits(mob, far) and not xi.bots.linkWaits(camp, mob)
    end)

    if group ~= nil then
        return group, isYours(group)
    end

    local foes = rawget(_G, 'SquadPartyFoes')
    local okF, n, _, targid = false, 0, nil, 0
    if type(foes) == 'function' then
        okF, n, _, targid = pcall(foes, leader, place.x, place.y or leader:getPos().y, place.z, far)
    end

    local nearest = okF and n > 0 and targid > 0 and xi.bots.mobByTargid(leader, targid) or nil
    if xi.bots.linkWaits(camp, nearest) then
        nearest = nil -- (the loop below looks for another one)
    end

    if fits(nearest, far) then
        return nearest, false
    end

    -- one that stands further off and attacks a member within the distance (it shoots or casts)
    for _, member in pairs(leader:getAlliance() or {}) do
        local here = member:isAlive() and member:getZoneID() == bot:getZoneID() and nearCamp(place, member, far)
        for _, mob in pairs(here and member:getNotorietyList() or {}) do
            local on = mob:getTarget()
            if on ~= nil and on:getID() == member:getID() and fits(mob, xi.bots.ORDER_LEASH) and not xi.bots.linkWaits(camp, mob) then
                return mob, isYours(mob)
            end
        end
    end

    return nil, false
end

-- whether a member fights the monster it would fight this turn: always, unless it was told to stay; then only the monster
-- its attack order names (the owner, 2026-12-14: "pt1 stay", "pt1 attack": they began and stopped at once). The order is
-- set only with alliances switched on, so in the release a member that stays never fights, as before.
xi.bots.fightsNow = function(st, target)
    -- (2026-12-14) one that holds a mark (st.markCamp, alliance_marks.lua): what it fights there is chosen above (Auto-assist,
    -- orders, fighting back)
    if st.mode ~= 'stay' or st.markCamp ~= nil then
        return true
    end

    return st.order ~= nil and target ~= nil and target:getID() == st.order
end

-- (alliances, 2026-12-13, soak: "kill <t>" moved the spells only, the fighters stayed on the monster they were on) with a
-- kill order, a member that fights takes the first monster of the order: once that monster fights somebody (an order
-- set before the pull sends nobody off), in your area and within ORDER_LEASH yalms of you; at a camp, within the camp's
-- reach. Not while an attack order stands for the member: that is a one-off, then the kill order counts again.
xi.bots.killFirst = function(bot, leader, camp)
    local ally = xi.alliance
    local mob = ally ~= nil and type(ally.killTarget) == 'function' and ally.killTarget(leader) or nil
    if
        mob == nil or
        mob:getZoneID() ~= bot:getZoneID() or
        mob:getTarget() == nil or
        leader:checkDistance(mob) > xi.bots.ORDER_LEASH or
        (camp and not xi.bots.planned(bot, leader) and not nearCamp(camp, mob, camp.fight or CAMP_FIGHT)) or
        (xi.bots.planned(bot, leader) and not nearCamp(xi.bots.placeOf(bot, leader, camp), mob, xi.bots.engageDistance(bot, leader)))
    then
        return nil
    end

    -- (2026-12-17, review) the primary target an attack for everyone set counts only while this member's attack order on it
    -- stands: once that order ended (the player engaged another monster, stop ...) it is no reason to go back there; the
    -- alliance's next second takes it out of the kill order (alliance.lua A.tickRecord)
    local c = type(ally.record) == 'function' and ally.record(leader) or nil
    if c ~= nil and c.attackKill == mob:getID() then
        local st = xi.bots.state(bot:getID())
        if st == nil or st.order ~= mob:getID() then
            return nil
        end
    end

    return mob
end

-- (2026-12-17, soak: a monster slept and woke, and a party jumped between two three times in 6 s) with plans a member that chose a monster
-- by itself keeps to it for some seconds, as long as it is awake and on the party. Not asked for your own target, an attack order or
-- the kill order
xi.bots.CHOICE = 5
xi.bots.keepChoice = function(bot, st, leader, target, camp)
    local pick = st.pick
    if pick ~= nil and pick.id == target:getID() then
        return target
    end

    local mob = (pick ~= nil and os.time() < pick.till) and GetMobByID(pick.id) or nil
    if
        mob ~= nil and
        mob:isAlive() and
        mob:getZoneID() == bot:getZoneID() and
        mob:getTarget() ~= nil and
        leader:checkDistance(mob) <= xi.bots.ORDER_LEASH and
        (not camp or not xi.bots.linkWaits(camp, mob)) and
        xi.bots.awakeFoe(bot, leader, mob, true, camp, true, target):getID() == pick.id
    then
        return mob
    end

    st.pick = { id = target:getID(), till = os.time() + xi.bots.CHOICE }
    return target
end

-- (alliances, 2026-12-14, soak: with sleep rows and Defend the party, the members that were on an add kept hitting it
-- after a sleeper had put it to sleep; it woke, was slept again, and so on) a member that defends the party leaves a
-- monster a sleep rule put to sleep (ALLY_SLEPT on it: the engine marks it where the sleep safety holds, an alliance or a
-- group with a sleeper, ALLY_PARTY / ALLY_SLEEP) for an awake one another member fights. When every monster
-- on the group sleeps it keeps the one it was given: somebody has to wake the next. Not asked for your own target, an
-- attack order or the kill order: those say which monster, asleep or not.
xi.bots.awakeFoe = function(bot, leader, target, guard, camp, planned, selected)
    local function sleeps(mob)
        return mob:hasStatusEffect(xi.effect.SLEEP_I) or mob:hasStatusEffect(xi.effect.SLEEP_II) or mob:hasStatusEffect(xi.effect.LULLABY)
    end

    -- Manually cast Sleep and Lullaby do not always have a duty mark.
    if (not guard and target:getLocalVar('ALLY_SLEPT') == 0) or not target.hasStatusEffect or not sleeps(target) then
        return target
    end

    -- A fresh plan choice already passed target selection. An older lock
    -- cannot hide that choice just because nobody has engaged it yet.
    if selected and not sleeps(selected) then
        return selected
    end

    for _, member in pairs(leader:getAlliance() or {}) do
        local other = member:getID() ~= bot:getID() and member:isEngaged() and member:getTarget() or nil
        if
            other ~= nil and
            other:getObjType() == xi.objType.MOB and
            other:isAlive() and
            not sleeps(other) and
            leader:checkDistance(other) <= xi.bots.ORDER_LEASH and
            (not camp or not xi.bots.linkWaits(camp, other))
        then
            return other
        end
    end

    -- A plan or camp can retain a sleeper after a kill. Find an awake
    -- attacker within the same leash even before the party has engaged it.
    if camp or planned then
        local place = xi.bots.placeOf(bot, leader, camp)
        local reach = planned and xi.bots.engageDistance(bot, leader) or camp.fight or CAMP_FIGHT
        return xi.bots.awakeDefense(bot, leader, target, place, reach, camp)
    end

    return target
end

-- (2026-12-06, parity audit gap 6) !squad fighton (your char var SQUAD_FIGHT_ON): you sheathed or never drew, and a monster
-- is fighting the party within 25 yalms of you (SquadPartyFoes, the squad's list): the bot fights on, as a squad mate does
-- (CTrustController::FightOnTarget). Not after !squad stop (SQUAD_FIGHT_ON_HOLD), and not at a camp (its own rules).
-- (2026-12-12, the owner: "I died, and my mates stopped fighting") when you have fallen they fight on whatever this setting says:
-- nothing that is already on the party lets go because you are down. Counted from the bot then, not from where you lie. Still only
-- monsters that fight the party, and !squad stop still calls them off.
-- (2026-12-12, the owner; Discord "Allow Squadmates to be defensive") "Defend the party" in the Squads menu. A squad mate's body
-- does this unless you turned it off (SQUAD_FIGHT_OFF = 1: a var of its own, as SQUAD_FIGHT_ON = 0 also means "never chosen").
-- An invited bot, as a Classic mate: only when you turned it on.
xi.bots.FIGHT_ON_RADIUS = 25
xi.bots.defends = function(bot, leader)
    -- (alliances, 2026-12-13) its party of the alliance may have a value of its own (!squad defend on pt2)
    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    -- (2026-12-16, plans) before it: the plan's Defaults row "Defend the party" (or an order, a tactic) for this member, the
    -- same for a squadmate and a bot player in your party (alliance_calls.lua C.planValue: nil without plans)
    local planned = calls ~= nil and type(calls.planValue) == 'function' and calls.planValue(bot, leader, 'defend') or nil
    if planned ~= nil then
        return planned == 'on'
    end

    local own = calls ~= nil and calls.value(bot, leader, 'defend') or nil
    if own ~= nil then
        return own == 1
    end

    if leader:getCharVar('SQUAD_FIGHT_ON') ~= 0 then
        return true
    end

    local mateId, ownerId = xi.v2.member.cardOf(bot)
    return mateId ~= nil and ownerId == leader:getID() and leader:getCharVar('SQUAD_FIGHT_OFF') ~= 1
end

-- (alliances, 2026-12-14) place: a member holding a place (its mark, the spot it was told to stay at) with Assist off defends
-- what attacks the party there, within the place's reach, whether you fight or not. Before, one told to stay never fought.
-- (alliances, 2026-12-14) whether a member joins fights by itself: its party's Assist switch (alliance.lua A.assists: "/p
-- assist off", "/p pt2 assist on", the plan's value). On when there is none, and always with alliances switched off
xi.bots.assists = function(bot, leader)
    local ally = xi.alliance
    if ally == nil or type(ally.assists) ~= 'function' then
        return true
    end

    return ally.assists(bot, leader) ~= false
end

-- (2026-12-14, the owner) fighting back is the default where a member does not join fights by itself (Auto-assist off) or
-- holds a mark: "Defend the party" switched off (!squad defend off, or for its party) is the one way to stop it
xi.bots.fightsBack = function(bot, leader)
    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    -- (2026-12-16, plans: the Defaults row, as xi.bots.defends)
    local planned = calls ~= nil and type(calls.planValue) == 'function' and calls.planValue(bot, leader, 'defend') or nil
    if planned ~= nil then
        return planned == 'on'
    end

    local own = calls ~= nil and calls.value(bot, leader, 'defend') or nil
    if own ~= nil then
        return own == 1
    end

    return leader:getCharVar('SQUAD_FIGHT_OFF') ~= 1
end

-- (alliances, 2026-12-14) Auto-assist on at a mark: the nearest monster you or a member of your party or alliance fights, within
-- the leash (xi.bots.ORDER_LEASH, 60 yalms, the reach of an attack order) of the mark; nil when there is none
xi.bots.allyFight = function(leader, place)
    local anchor = place.pullCamp
    local pulled = anchor and anchor.state == 'pulling' and anchor.targetEnt or nil
    local okA, members = pcall(function()
        return leader:getAlliance() or leader:getParty() or {}
    end)

    local best, bestD = nil, nil
    for _, member in pairs(okA and members or {}) do
        local mob = member:isEngaged() and member:getTarget() or nil
        if
            mob ~= nil and mob:isAlive() and mob:getObjType() == xi.objType.MOB and
            not (pulled and pulled:getID() == mob:getID() and not nearCamp(anchor, mob, CAMP_PULL_NEAR)) and
            not (pulled and xi.bots.linkWaits(anchor, mob))
        then
            local p = mob:getPos()
            local d = math.sqrt((p.x - place.x) ^ 2 + (p.z - place.z) ^ 2)
            if d <= xi.bots.ORDER_LEASH and (bestD == nil or d < bestD) then
                best, bestD = mob, d
            end
        end
    end

    return best
end

-- (2026-12-22, Discord tealeah_ / FalconX51 "WHM casting Dia on adds") the monster most of its own party fights already, for a member
-- that has none: they chose the nearest at different moments and stood on one add each. A tank's own monster counts only when nobody
-- else fights one; on a tie the lowest id, so they all say the same. Not counted: a member with an order or a place of its own (a
-- mark), a monster the sleepers keep asleep or a member kites. A tank and a member at a mark do not ask. fits(mob): is it in reach?
xi.bots.foeIsFree = function(bot, leader, mob)
    local marks = xi.alliance ~= nil and xi.alliance.marks or nil
    return xi.bots.awakeFoe(bot, leader, mob):getID() == mob:getID() and
        (not xi.v2.party.alliancesOn() or marks == nil or type(marks.leaveAlone) ~= 'function' or marks.leaveAlone(bot, leader, mob) == mob)
end

xi.bots.ownPlace = function(member)
    local st = xi.bots.state(member:getID())
    return st ~= nil and st.markHold == true
end

xi.bots.groupFoe = function(bot, leader, fits)
    if xi.bots.campTank(bot) or xi.bots.ownPlace(bot) then
        return nil
    end

    local votes, best = {}, nil
    for _, member in pairs(bot:getPartyWithTrusts() or {}) do
        local mob = member:getID() ~= bot:getID() and member:isAlive() and member:isEngaged() and member:getTarget() or nil
        local st = mob ~= nil and xi.bots.state(member:getID()) or nil
        if
            mob ~= nil and
            mob:isAlive() and
            mob:getObjType() == xi.objType.MOB and
            mob:getTarget() ~= nil and
            not (st ~= nil and (st.order ~= nil or st.markHold)) and
            fits(mob) and
            xi.bots.foeIsFree(bot, leader, mob)
        then
            local id = mob:getID()
            votes[id] = (votes[id] or 0) + (xi.bots.campTank(member) and 1 or 100)
            local most = best ~= nil and votes[best:getID()] or 0
            if
                votes[id] > most or
                (votes[id] == most and id < best:getID())
            then
                best = mob
            end
        end
    end

    return best
end

xi.bots.awakeDefense = function(bot, leader, mob, pos, radius, camp)
    -- After a kill nobody may have drawn on the other attacker yet. The
    -- nearest foe can be a sleeping add. Stay inside the same fight radius.
    if
        mob and mob:isAlive() and mob.hasStatusEffect and
        (mob:hasStatusEffect(xi.effect.SLEEP_I) or mob:hasStatusEffect(xi.effect.SLEEP_II) or mob:hasStatusEffect(xi.effect.LULLABY))
    then
        local best, distance
        for _, member in pairs(leader:getPartyWithTrusts() or {}) do
            if member:isAlive() and member:getZoneID() == leader:getZoneID() then
                for _, other in pairs(member:getNotorietyList() or {}) do
                    local victim = other:getTarget()
                    if
                        victim and victim:getID() == member:getID() and other:getObjType() == xi.objType.MOB and
                        other:isAlive() and leader:hasClaim(other) and other:getZoneID() == leader:getZoneID() and not other:getUntargetable() and
                        not other:hasStatusEffect(xi.effect.SLEEP_I) and not other:hasStatusEffect(xi.effect.SLEEP_II) and
                        not other:hasStatusEffect(xi.effect.LULLABY) and xi.bots.foeIsFree(bot, leader, other) and
                        (not camp or not xi.bots.linkWaits(camp, other))
                    then
                        local p = other:getPos()
                        local d = (p.x - pos.x) ^ 2 + (p.z - pos.z) ^ 2
                        if
                            d <= radius * radius and math.abs(p.y - (pos.y or leader:getYPos())) <= 5 and
                            (not best or d < distance or (d == distance and other:getID() < best:getID()))
                        then
                            best, distance = other, d
                        end
                    end
                end
            end
        end

        if best then
            return best
        end
    end

    return mob
end

xi.bots.fightOnTarget = function(bot, leader, place, back)
    local f = rawget(_G, 'SquadPartyFoes')
    local fallen = not leader:isAlive()
    local willing = back and xi.bots.fightsBack(bot, leader) or (not back and xi.bots.defends(bot, leader))
    if
        type(f) ~= 'function' or
        (not fallen and ((place == nil and not back and leader:isEngaged()) or not willing)) or
        leader:getLocalVar('SQUAD_FIGHT_ON_HOLD') > os.time() or
        bot:getLocalVar('SQUAD_FIGHT_ON_HOLD') > os.time() -- ("stop" in party chat: partyOrder)
    then
        return nil
    end

    -- (it keeps the one it fights while that one is still on the party)
    local now = bot:isEngaged() and bot:getTarget() or nil
    local from = fallen and bot or leader
    local pos = from:getPos()
    local radius = xi.bots.FIGHT_ON_RADIUS
    if place ~= nil then
        pos, radius = { x = place.x, y = place.y, z = place.z }, place.fight or xi.bots.FIGHT_ON_RADIUS
    end

    local ok, n, _, targ = pcall(f, leader, pos.x, pos.y, pos.z, radius)
    if not ok or type(n) ~= 'number' or n == 0 then
        return nil
    end

    local mob
    if
        now and
        now:isAlive() and
        now:getObjType() == xi.objType.MOB and
        (place ~= nil or from:checkDistance(now) <= radius)
    then
        mob = now
    else
        -- Prefer a party target to the nearest attacker.
        mob = xi.bots.groupFoe(bot, leader, function(candidate)
            local p = candidate:getPos()
            return (p.x - pos.x) ^ 2 + (p.z - pos.z) ^ 2 <= radius * radius
        end)
        if not mob and type(targ) == 'number' and targ > 0 then
            mob = xi.bots.mobByTargid(leader, targ)
        end
    end

    -- Manual Sleep can land after the party has picked an add. Check
    -- retained targets and party votes as well as the nearest attacker.
    local anchor = place and (place.pullCamp or place)
    local pulling = anchor and anchor.state == 'pulling' and anchor or nil
    if n > 1 then
        mob = xi.bots.awakeDefense(bot, leader, mob, pos, radius, pulling)
    end

    -- With Auto-assist off, do not turn a nearby link into an early
    -- handoff. A separate attacker on someone at camp still needs help.
    if pulling and pulling.targetEnt and mob and (not now or mob:getID() ~= now:getID()) then
        local incoming = pulling.targetEnt
        local function ready(candidate)
            return candidate:isAlive() and nearCamp(place, candidate, radius) and
                (candidate:getID() ~= incoming:getID() or nearCamp(pulling, candidate, CAMP_PULL_NEAR))
        end

        if not ready(mob) or xi.bots.linkWaits(pulling, mob) then
            mob = xi.bots.foeNotWaiting(leader, pulling, ready)
        end
    end

    return (mob and mob:isAlive()) and mob or nil
end

-- (2026-12-18, Discord koaka_koala "mates disengage between targets") away from a camp, the monster it fought fell and nothing is
-- chosen this turn (your own target is the dead one for a moment): a monster that attacks the party near you, as fightOnTarget
-- picks them, is attacked at once, without the disengage in between (the server then refused the next attack for a moment).
-- At a camp and with plans the next one is chosen already (campTarget, planTarget). -> true when it went on to another
xi.bots.switchFoe = function(bot, st, leader, camp, target, held, assist)
    if
        held or camp ~= nil or st.attacking == nil or not bot:isEngaged() or
        (target ~= nil and target:isAlive()) or not bot:getGambitsEnabled()
    then
        return false
    end

    local was = bot:getTarget()
    if was ~= nil and was:isAlive() then
        return false
    end

    local from = (leader:isAlive() and leader or bot):getPos()
    local place = { x = from.x, y = from.y, z = from.z, fight = xi.bots.FIGHT_ON_RADIUS }
    local okF, foe = pcall(xi.bots.fightOnTarget, bot, leader, place, not assist)
    if
        not okF or foe == nil or not foe:isAlive() or
        (was ~= nil and foe:getID() == was:getID()) or
        not xi.bots.fightsNow(st, foe)
    then
        return false
    end

    -- Leave a slept add alone while the party fights an awake foe. Let the normal turn choose its replacement.
    if xi.bots.awakeFoe(bot, leader, foe, true):getID() ~= foe:getID() then
        return false
    end

    xi.bots.attackTurn(bot, st, foe)
    return true
end

-- (2026-12-06, parity audit gap 5) its gambit engine holds an area spell (Protectra, Shellra ...) until it stands close enough
-- to you (gambit_char_controller.cpp StepInHolds writes GAMBIT_STEPIN while it waits): it walks to you meanwhile
xi.bots.steppingIn = function(bot)
    return bot:getLocalVar('GAMBIT_STEPIN') ~= 0 and os.time() - bot:getLocalVar('GAMBIT_STEPIN_AT') <= 6
end

-- the walk itself: up to you, then it stands still (a character cannot start a spell while it moves)
xi.bots.stepIn = function(bot, leader)
    local id = bot:getID()
    if bot:checkDistance(leader) > 4 then
        BotFollow(id, leader, 2.5)
    elseif BotIsMoving(id) then
        BotStop(id)
    end
end

-- (2026-12-13) its gambit engine has a Raise for a fallen party member it does not reach (gambit_char_controller.cpp WalkToFallen
-- writes GAMBIT_RAISE_TO / _AT every 2-3 s while it wants to go there): it walks there, in a fight too and also when you are the
-- one who fell. Within reach it stands still and the engine casts. true = this turn was the walk.
xi.bots.RAISE_STOP = 15
xi.bots.raiseWalk = function(bot, st)
    local to = bot:getLocalVar('GAMBIT_RAISE_TO')
    if to == 0 or os.time() - bot:getLocalVar('GAMBIT_RAISE_AT') > 5 or (st.requestUntil or 0) > os.time() then
        return false
    end

    local id = bot:getID()
    if st.mode == 'stay' then
        -- (told to stay: it does not go; the engine leaves this member alone for a while, so its other rules run)
        bot:setLocalVar('GAMBIT_RAISE_TO', 0)
        bot:setLocalVar('GAMBIT_RAISE_SKIP', to)
        bot:setLocalVar('GAMBIT_RAISE_SKIP_UNTIL', os.time() + 30)
        return false
    end

    -- (alliances, soak 2026-12-14) a rule of scope alliance raises in another party: the fallen member is looked for there
    local around = bot:getPartyWithTrusts() or {}
    if bot:getLocalVar('ALLY_PARTY') ~= 0 then
        around = bot:getAlliance() or around
    end

    local fallen = nil
    for _, m in pairs(around) do
        if m:getID() == to and not m:isAlive() and m:getZoneID() == bot:getZoneID() and not (m:isPC() and m:hasRaiseTractorMenu()) then
            fallen = m
        end
    end

    if fallen == nil then
        bot:setLocalVar('GAMBIT_RAISE_TO', 0) -- (up again, gone, or raised by someone else)
        return false
    end

    xi.bots.raiseDue(fallen, 5) -- (2026-12-19) it waits for the one on its way

    if xi.bots.isCasting(bot) then
        return true -- (it stands still until the spell is out)
    end

    if bot:checkDistance(fallen) <= xi.bots.RAISE_STOP then
        if BotIsMoving(id) then
            BotStop(id)
        end

        return true
    end

    if st.resting or bot:getAnimation() == xi.animation.HEALING then
        st.resting = nil
        BotHeal(id, false)
    end

    BotFollow(id, fallen, 8)
    return true
end

-- (2026-12-17, review) at the start of each turn: no step-in, until the turn comes to castWalk below. A turn that something else owns
-- (a weakened member that rests, a kite, a pull, a battlefield it waits outside of) never walks it in, and its engine, told that
-- it may step in, waited for that walk and cured nobody in reach. And one that left your party is not marked any more
xi.bots.freshMarks = function(bot, leader)
    if bot:getLocalVar('GAMBIT_CAST_STEPS') ~= 0 then
        bot:setLocalVar('GAMBIT_CAST_STEPS', 0)
    end

    if bot:getLocalVar('SQUAD_REST_RULES') ~= 0 and not xi.bots.planned(bot, leader) then
        bot:setLocalVar('SQUAD_REST_RULES', 0)
    end
end

-- (2026-12-17, the owner) with plans a Range the player chose stands, and for a spell that does not reach from there the member steps
-- in: its engine says where to (gambit_char_controller.cpp WalkToCast: GAMBIT_CAST_TO / _AT every pass, _NEAR = how close, in
-- tenths of a yalm), casts, and it goes back to its Range as after any step (xi.bots.casterTurn). castSteps marks it for the
-- engine; castWalk: true = this turn was the walk. The same for one that stands back on a mark of its own (st.markCamp), at any Range
-- (2026-12-19, the owner: "mates should be able to step in when they do not reach with a spell or an ability, not only in this case") and
-- every other member, with plans or without, at any Range and for abilities too (xi.bots.mayStepIn): GAMBIT_CAST_STEPS 1 = the chosen
-- Range with plans, as above; 2 = it stands back; 3 = it fights up close: it leaves its monster only to help a member or to put an
-- add to sleep (CastWalkReach). Not further than 15 yalms, and at a camp not out of it
xi.bots.STEP_STILL = 2 -- seconds you stand still between fights before anybody steps aside for a cast
xi.bots.mayStepIn = function(bot, leader, st)
    if st == nil or leader == nil or st.mode == 'stay' or st.markCamp ~= nil or st.markHold then
        return false -- (told to stay: it stays)
    end

    -- between fights only while you stand still: nobody runs back to the last one of a party that travels
    local now, lp, seen = os.time(), leader:getPos(), st.stepLead
    if seen == nil or (lp.x - seen.x) ^ 2 + (lp.z - seen.z) ^ 2 > 1 then
        seen = { x = lp.x, z = lp.z, at = now }
        st.stepLead = seen
    end

    return bot:isEngaged() or leader:isEngaged() or now - seen.at >= xi.bots.STEP_STILL
end

xi.bots.castSteps = function(bot, leader, st)
    local back = partyPlay ~= nil and type(partyPlay.stayBack) == 'function' and partyPlay.stayBack(bot) == true
    local chosen = partyPlay ~= nil and type(partyPlay.standOff) == 'function' and xi.bots.planned(bot, leader) and
        (partyPlay.standOff(bot) ~= nil or (st ~= nil and st.markCamp ~= nil and back))
    local steps = 0
    if chosen then
        steps = 1
    elseif xi.bots.mayStepIn(bot, leader, st) then
        steps = back and 2 or 3
    end

    if bot:getLocalVar('GAMBIT_CAST_STEPS') ~= steps then
        bot:setLocalVar('GAMBIT_CAST_STEPS', steps)
    end

    return steps ~= 0
end

xi.bots.castWalk = function(bot, st, leader)
    if (st.requestUntil or 0) > os.time() then
        return false -- (what you asked for comes first)
    end

    local to = bot:getLocalVar('GAMBIT_CAST_TO')
    if not xi.bots.castSteps(bot, leader, st) or to == 0 or os.time() - bot:getLocalVar('GAMBIT_CAST_AT') > 4 then
        return false
    end

    local whom = GetPlayerByID(to) or GetMobByID(to)
    if whom == nil or not whom:isAlive() or whom:getZoneID() ~= bot:getZoneID() then
        bot:setLocalVar('GAMBIT_CAST_TO', 0)
        return false
    end

    local id, near = bot:getID(), bot:getLocalVar('GAMBIT_CAST_NEAR') / 10
    if xi.bots.isCasting(bot) then
        return true
    end

    if bot:checkDistance(whom) <= near then
        if BotIsMoving(id) then
            BotStop(id)
        end

        return true
    end

    if st.resting or bot:getAnimation() == xi.animation.HEALING then
        st.resting = nil
        BotHeal(id, false)
    end

    BotFollow(id, whom, math.max(1, near - 0.5))
    return true
end

-- (2026-12-06, the user: "are bots dying a lot, and why?") one line per bot death, to count causes: level, job, zone, the
-- monster and its level, alone / bot party / with a player, party size, whether the gambit engine ran it, the party's HP
-- (2026-12-16, the 13:15 session: 17 death lines said "by ?", all White and Black Mages beaten while they stood back or
-- walked: their own last target was nothing) the monster that killed it: one attacking it now (the
-- nearest), else its last target when it is near, else the nearest monster in a fight within KILLER_NEAR yalms, else
-- (the 14:42 session: 12 still "by ?", mages killed alone far from the party: the monster lets go of its target the moment
-- it falls) the nearest monster within KILLER_CLOSE yalms, fighting or not
xi.bots.KILLER_NEAR = 25
xi.bots.KILLER_CLOSE = 10
xi.bots.killerOf = function(bot, lastFoe)
    local zone = bot:getZone()
    local pos = bot:getPos()
    local id = bot:getID()
    local onIt, onItD, near, nearD
    local okL, mobs = pcall(function()
        return zone and zone:getMobs() or {}
    end)
    local close, closeD
    for _, m in ipairs(okL and mobs or {}) do
        local ok, d, tid, engaged = pcall(function()
            if not m:isAlive() then
                return nil
            end

            local p = m:getPos()
            local tg = m:getTarget()
            return (p.x - pos.x) ^ 2 + (p.z - pos.z) ^ 2, tg and tg:getID() or 0, m:isEngaged()
        end)
        if ok and d and engaged and d <= xi.bots.KILLER_NEAR ^ 2 then
            if tid == id and (not onItD or d < onItD) then
                onIt, onItD = m, d
            elseif not nearD or d < nearD then
                near, nearD = m, d
            end
        elseif ok and d and d <= xi.bots.KILLER_CLOSE ^ 2 and (not closeD or d < closeD) then
            close, closeD = m, d
        end
    end

    if onIt then
        return onIt
    end

    local foe = lastFoe and GetMobByID(lastFoe) or nil
    if foe then
        local ok, d = pcall(function()
            local p = foe:getPos()
            return foe:isAlive() and (p.x - pos.x) ^ 2 + (p.z - pos.z) ^ 2 or nil
        end)
        if ok and d and d <= xi.bots.KILLER_NEAR ^ 2 then
            return foe
        end
    end

    return near or close or foe
end

xi.bots.deathLine = function(bot, st)
    local ok, err = pcall(function()
        local foe = xi.bots.killerOf(bot, st.lastFoe)
        local party = bot:getParty() or {}
        local withPlayer, hp, n = false, 0, 0
        for _, m in pairs(party) do
            if not BotIsBot(m:getID()) then
                withPlayer = true
            end

            if m:getID() ~= bot:getID() then
                hp, n = hp + m:getHPP(), n + 1
            end
        end

        local kind = (#party <= 1 and 'solo') or (withPlayer and 'player party') or 'bot party'
        print(string.format('[bots] death: %s %s%d in %s by %s (Lv%d) | %s of %d | engine %s | party HP avg %d pct | %s',
            bot:getName(), ({ 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU',
                'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' })[bot:getMainJob()] or '?', bot:getMainLvl(),
            bot:getZone() and bot:getZone():getName() or '?', foe and foe:getName() or '?', foe and foe:getMainLvl() or 0, kind,
            math.max(1, #party), tostring(bot:getGambitsEnabled()), n > 0 and math.floor(hp / n) or 0,
            st.hunt and 'hunting' or (st.task and 'task' or 'other')))
    end)

    if not ok then
        print(string.format('[bots] death line for %s failed: %s', bot:getName(), tostring(err)))
    end
end

-- (2026-12-12, Discord blitz) !idle on: your squad mates that are characters stop too (squad_idle.lua stops the Trusts). Read from
-- your own setting each time, so nothing stays behind on a character that left while it was on.
xi.bots.idleAll = function(bot, leader)
    if leader:getCharVar('SQUAD_IDLE_ALL') ~= 1 then
        return false
    end

    local mateId, ownerId = xi.v2.member.cardOf(bot)
    return mateId ~= nil and ownerId == leader:getID()
end

xi.bots.rideAlong = function(bot, leader)
    local riding = leader:hasStatusEffect(xi.effect.MOUNTED)
    local on = bot:hasStatusEffect(xi.effect.MOUNTED)
    if
        riding and not on and bot:isAlive() and not bot:isEngaged() and bot:getAnimation() == xi.animation.NONE
    then
        bot:addStatusEffect(xi.effect.MOUNTED, { power = xi.mount.CHOCOBO, duration = 1800, origin = bot, silent = true })
    elseif on and (not riding or bot:isEngaged() or leader:isEngaged()) then
        bot:delStatusEffect(xi.effect.MOUNTED)
    end
end

-- (2026-12-17, the owner) how long a fallen member of a player with plans waits for a Raise before it goes to its Home Point, in
-- seconds: the minutes of "Wait for Raise" (the row of the Defaults, a tactic, an order). The 30 seconds when nobody near
-- can raise are gone there: someone may come. nil without plans
xi.bots.raiseWait = function(bot, leader)
    if not xi.bots.planned(bot, leader) then
        return nil
    end

    local calls = xi.alliance.calls
    return (calls.planValue(bot, leader, 'raisewait') or calls.RAISE_WAIT.default) * 60
end

-- (2026-12-17, review) with plans nobody goes to its Home Point while a Raise is offered to it or being cast on it: it came a second too
-- late (SquadRaiseComing: modules/custom/cpp/squad.cpp, an older map server has none)
-- (2026-12-19, Discord Jaymz: "gave a raise command, healer started, target noped out") without plans too: while one is cast, while a
-- member is on its way to raise it (xi.bots.raiseDue), and for RAISE_TAKE_S after one was offered (it takes it 3-8 s later)
xi.bots.RAISE_DUE, xi.bots.RAISE_TAKE_S = 'BOT_RAISE_DUE', 20
xi.bots.raiseDue = function(fallen, seconds)
    fallen:setLocalVar(xi.bots.RAISE_DUE, math.max(fallen:getLocalVar(xi.bots.RAISE_DUE), os.time() + seconds))
end

xi.bots.raiseNear = function(bot, leader, offered, st)
    if leader == nil then
        return false
    end

    local coming = rawget(_G, 'SquadRaiseComing')
    local okC, cast = pcall(coming or function() return false end, bot)
    if okC and cast == true then
        return true
    elseif xi.bots.planned(bot, leader) then
        return offered == true
    end

    if st ~= nil then
        if (st.offeredAt or 0) < (st.deadAt or 0) then
            st.offeredAt = nil -- (an offer from an earlier fall)
        end

        st.offeredAt = offered == true and (st.offeredAt or os.time()) or nil
        if st.offeredAt ~= nil and os.time() - st.offeredAt < xi.bots.RAISE_TAKE_S then
            return true
        end
    end

    return os.time() < bot:getLocalVar(xi.bots.RAISE_DUE)
end

-- a member of the player's party (a character or a squad mate) by id, looked up now; nil when gone
xi.bots.partyMember = function(playerId, memberId)
    local player = GetPlayerByID(playerId)
    if player == nil then
        return nil
    end

    for _, m in pairs(player:getPartyWithTrusts() or {}) do
        if m:getID() == memberId then
            return m
        end
    end

    -- (alliances, 2026-12-13) or of another party of the player's alliance (outside one getAlliance is the party again);
    -- not with alliances switched off
    for _, m in pairs(xi.v2.party.alliancesOn() and player:getAlliance() or {}) do
        if m:getID() == memberId then
            return m
        end
    end

    return nil
end

local function campTarget(leader, c, st, bot)
    local reach = c.fight or CAMP_FIGHT -- (2026-12-12, Discord blitz) your Fight radius, as the mates
    -- (2026-12-12) the monster being pulled is nobody's yet until it is at camp (10 yalms: SQUAD_DRAG.near), as campTick holds
    -- the mates: they ran out to it, and it stopped there
    local anchor = c.pullCamp or c
    local pulled = anchor.state == 'pulling' and anchor.targetEnt or nil
    -- (2026-12-16, Discord Jaymz "squad resets on tank death": the healer ran, the monster followed it out of the Fight radius and
    -- everyone sat down) a monster fighting a party member (or a member's pet) at its side, or one that has left the Fight radius
    -- with it, is still the camp's fight, out to CAMP_LEASH times the Fight radius. One that stopped short of camp (it casts or
    -- shoots at someone at camp) is not: that is HOME_GRACE's and the drag's.
    local members = nil
    local function onParty(mob)
        local t = mob:isEngaged() and mob:getTarget() or nil
        if t == nil then
            return false
        end

        if members == nil then
            members = {}
            for _, m in pairs(leader:getPartyWithTrusts() or {}) do
                members[m:getID()] = true
            end
        end

        local mine = members[t:getID()] == true
        if not mine then
            local okM, master = pcall(function()
                local m = t:getMaster()
                return m ~= nil and type(m) ~= 'number' and type(m) ~= 'boolean' and members[m:getID()] == true
            end)
            mine = okM and master == true
        end

        if not mine then
            return false
        end

        local mp, wp = mob:getPos(), t:getPos()
        return not nearCamp(c, t, reach) or (mp.x - wp.x) ^ 2 + (mp.z - wp.z) ^ 2 <= CAMP_LEASH_SIDE * CAMP_LEASH_SIDE
    end

    local function ours(mob)
        if pulled ~= nil and pulled:getID() == mob:getID() and not nearCamp(anchor, mob, CAMP_PULL_NEAR) then
            return false
        end

        return nearCamp(c, mob, reach) or (nearCamp(c, mob, reach * CAMP_LEASH) and onParty(mob))
    end

    -- (2026-12-18, Discord Tetsu "Mates disengaging combat" / "Puller disengages BLM mobs") the camp's focus and the monster this
    -- one brought (st.pullMob) are the camp's while alive and on the party within CAMP_OWN_LEASH of the camp spot, whatever the
    -- Fight radius (a caster stops short): the puller kept dropping its own monster. One still being pulled is nobody's until it
    -- is at camp (CAMP_PULL_NEAR), as before: nobody runs out to the pull
    local focus = leader:getLocalVar('SQUAD_CAMP_FOCUS')
    local function owned(mob)
        if ours(mob) then
            return true
        elseif pulled ~= nil and pulled:getID() == mob:getID() and not nearCamp(anchor, mob, CAMP_PULL_NEAR) then
            return false
        end

        local named = (st.pullMob ~= nil and st.pullMob == mob:getID()) or (focus ~= 0 and mob:getTargID() == focus)
        -- (2026-12-18, Discord Dragus) the one it got stuck with on its way back (campPullTurn) is its own wherever it stands
        local here = st.pullHere ~= nil and st.pullHere == mob:getID()
        return named and mob:isAlive() and (here or nearCamp(c, mob, CAMP_OWN_LEASH)) and onPartyOf(leader, mob)
    end

    -- (2026-12-18, Discord Tetsu) your own target comes first: while you fight it and it attacks the party within CAMP_OWN_LEASH of
    -- the camp spot, whatever the Fight radius (not one still being pulled, as above)
    local yours = leader:isAlive() and leader:isEngaged() and leader:getTarget() or nil
    -- (review) the camp's tank keeps the monster it holds (the 12-16 rule below): it does not leave an add to walk onto the
    -- healer each time you change target
    local heldNow = bot ~= nil and bot:isEngaged() and bot:getTarget() or nil
    -- (2026-12-27) a tank joining a fight can see a yellow link before the claimed target in party order (the party loop below)
    local tank, fallback = bot ~= nil and xi.bots.campTank(bot), nil
    if
        yours and heldNow and heldNow:getID() ~= yours:getID() and heldNow:isAlive() and
        heldNow:getObjType() == xi.objType.MOB and xi.bots.campTank(bot) and owned(heldNow)
    then
        yours = nil
    end

    if
        yours and yours:isAlive() and yours:getObjType() == xi.objType.MOB and
        not (pulled ~= nil and pulled:getID() == yours:getID() and not nearCamp(anchor, yours, CAMP_PULL_NEAR)) and
        nearCamp(c, yours, CAMP_OWN_LEASH) and onPartyOf(leader, yours)
    then
        return yours
    end

    -- (2026-12-16, Discord Syfin / Jaymz / Kupo Nut "Squad Attacking Adds") the one it fights is kept while it is still the camp's,
    -- as fightOnTarget does away from camp: a new focus or a newly pulled monster waits until this one is down
    local held = bot ~= nil and bot:isEngaged() and bot:getTarget() or nil
    if held and held:isAlive() and held:getObjType() == xi.objType.MOB and owned(held) then
        return held
    end

    -- (2026-12-06, parity audit gap 8) the monster the puller brought first (SQUAD_CAMP_FOCUS on you, as the mates' campFocus)
    if focus ~= 0 then
        local f = xi.bots.mobByTargid(leader, focus)
        if f and f:isAlive() and f:isEngaged() and owned(f) then
            return f
        end
    end

    -- (2026-12-26, Discord Dragus) the pulled monster has come in and its puller is not quite back: it goes before its links
    if pulled ~= nil and pulled:isAlive() and pulled:isEngaged() and ours(pulled) then
        return pulled
    end

    for _, m in pairs(leader:getPartyWithTrusts() or {}) do
        if m:isEngaged() then
            local t = m:getTarget()
            if t and t:isAlive() and t:getObjType() == xi.objType.MOB and owned(t) and not xi.bots.linkWaits(c, t) then
                if not tank or leader:hasClaim(t) then
                    return t
                end

                fallback = fallback or t
            end
        end
    end

    if fallback then
        return fallback
    end

    if st.pullMob then
        local t = GetMobByID(st.pullMob)
        if t and t:isAlive() and t:isEngaged() then
            if owned(t) then
                return t
            end
        else
            st.pullMob, st.pullHere = nil, nil
        end
    end

    -- (2026-11-30, Discord SprinklesAK "camp ignores monsters attacking the party") a monster on someone in the party
    -- near camp counts too, also before anyone has engaged it (the squad camp's rule: SquadPartyFoes, squad_threat.h)
    local f = rawget(_G, 'SquadPartyFoes')
    if type(f) == 'function' then
        -- (2026-12-16) then out to the leash, for one on a member who left the Fight radius (ours() decides)
        for _, radius in ipairs({ reach, reach * CAMP_LEASH }) do
            local ok, n, _, targ = pcall(f, leader, c.x, c.y or leader:getYPos(), c.z, radius)
            if ok and type(n) == 'number' and n > 0 and type(targ) == 'number' and targ > 0 then
                local t = xi.bots.mobByTargid(leader, targ)
                if t and xi.bots.linkWaits(c, t) then
                    t = xi.bots.foeNotWaiting(leader, c, ours)
                end

                if t and t:isAlive() and t:getObjType() == xi.objType.MOB and ours(t) then
                    return t
                end
            end
        end
    end

    return nil
end

-- (2026-12-26, Discord Dragus: the puller came back with its monster and two links; the links stood nearer the camp, got there
-- first, and the tank took one of them and kept it) while a pull is on its way in, a link that still runs after the puller is left
-- for the pulled monster to arrive, PULL_LINK_WAIT seconds at most from when the first one is asked about. One on anybody else, or
-- on a puller too hurt to go on, is fought at once.
xi.bots.PULL_LINK_WAIT = 8
xi.bots.linkWaits = function(c, mob)
    c = c and (c.pullCamp or c)
    local pulled = c ~= nil and c.state == 'pulling' and c.targetEnt or nil
    if pulled == nil or mob == nil or not pulled:isAlive() or not pulled:isEngaged() or pulled:getID() == mob:getID() then
        return false
    end

    local puller, on = pulled:getTarget(), mob:getTarget()
    if puller == nil or on == nil or puller:getID() ~= on:getID() or puller:getHPP() < CAMP_PULL_FLEE_HP then
        return false
    end

    -- A cure can turn both monsters on the same healer. Only defer a
    -- link still following the camp's designated puller.
    if not xi.v2.member.isCampPuller(c, puller) then
        return false
    end

    local now, w = os.time(), c.linkWait
    if w == nil or w.pull ~= pulled:getID() or w.start ~= c.pullStart then
        w = { pull = pulled:getID(), start = c.pullStart, since = now }
        c.linkWait = w
    end

    return now - w.since < xi.bots.PULL_LINK_WAIT
end

-- (2026-12-26) the nearest monster on the party is a link that waits: another one on a member that does not
xi.bots.foeNotWaiting = function(leader, c, fits)
    for _, member in pairs(leader:getPartyWithTrusts() or {}) do
        for _, mob in pairs(member:isAlive() and member:getZoneID() == leader:getZoneID() and member:getNotorietyList() or {}) do
            local on = mob:getTarget()
            if on ~= nil and on:getID() == member:getID() and fits(mob) and not xi.bots.linkWaits(c, mob) then
                return mob
            end
        end
    end

    return nil
end

-- its own spot around the camp (so a few bots don't stand inside each other)
local function campSpot(bot, st, c)
    -- (2026-12-16, the owner) the Tank of Gambits' Party roles stands in the middle of the camp, where it holds the monsters
    local tank = xi.bots.campTank(bot)
    local s = st.campSpot
    -- campKeep can move a camp vertically without changing its map coordinates.
    local sameCamp = s and s.zone == c.zone and s.cx == c.x and s.cy == c.y and s.cz == c.z
    if tank and not (sameCamp and s.tank) then
        st.campSpot = { zone = c.zone, cx = c.x, cy = c.y, cz = c.z, x = c.x, y = c.y, z = c.z, tank = true }
        st.campNear, st.campStuck = nil, 0
    elseif not sameCamp or (s.tank and not tank) then
        -- (2026-11-19, Impending Descent: still no rest at camp) a random spot could be inside a rock or off the
        -- navmesh; the bot then walked at it for ever and never counted as there, so it never sat. Only walkable spots
        -- now (else the camp spot itself), and campStuck() below settles a bot that can't get any closer.
        local zone = bot:getZone()
        local spot = nil
        for _ = 1, 8 do
            local a, r = math.random() * 2 * math.pi, 2 + math.random() * 2
            local p = { x = c.x + math.cos(a) * r, y = c.y, z = c.z + math.sin(a) * r }
            if not zone or not zone.isNavigablePoint or zone:isNavigablePoint(p) then
                spot = p
                break
            end
        end

        spot = spot or { x = c.x, y = c.y, z = c.z }
        st.campSpot = { zone = c.zone, cx = c.x, cy = c.y, cz = c.z, x = spot.x, y = spot.y, z = spot.z }
        st.campNear, st.campStuck = nil, 0
    end

    return st.campSpot
end

-- true once a bot walking to its camp spot stops getting closer (a few checks in a row): it takes where it stands
-- (2026-12-18, Discord Dragus "Mates get stuck and idle") a turn it casts, rests or uses an item is no turn without progress; and
-- the spot it takes is only for now (stuck = true): the end of the next fight clears it, so it tries the real camp spot again
local function campStuck(bot, st, d2)
    if st.resting or xi.bots.isCasting(bot) or (xi.bots.usingItem ~= nil and xi.bots.usingItem(bot)) then
        st.campNear = d2
        return false
    end

    if st.campNear and d2 >= st.campNear - 0.25 then
        st.campStuck = (st.campStuck or 0) + 1
    else
        st.campStuck = 0
    end

    st.campNear = d2
    if (st.campStuck or 0) >= 4 and d2 < 10 * 10 then
        local bp = bot:getPos()
        st.campSpot.x, st.campSpot.y, st.campSpot.z = bp.x, bp.y, bp.z
        st.campSpot.stuck = true -- (2026-12-18, Discord Dragus: for now only)
        st.campNear, st.campStuck = nil, 0
        return true
    end

    return false
end

-- (2026-12-16, the owner, Discord Jaymz "squad resets on tank death") the camp's tank keeps its monster in the middle of the camp.
-- The tank is the member chosen as Tank in Gambits' Party roles (SQUAD_ROLE on it: 1, or 16 + a mask with the tank bit; "by job"
-- does not count). While the monster is on it and stands more than DEAD_ZONE yalms from the camp spot, the tank walks to the
-- camp spot instead of after the monster, which follows it there. The walk ends when the monster is within IN yalms (a gap
-- between the two numbers, so it does not start again at once), or WAIT seconds after the tank got there (a monster that does
-- not come, it casts or shoots: then it is fought where it is, and the next walk waits RETRY seconds), or after GIVE_UP seconds.
xi.bots.CAMP_TANK = { DEAD_ZONE = 4.5, IN = 2.5, THERE = 1.5, WAIT = 4, GIVE_UP = 15, RETRY = 10, MOVE_EVERY = 3 }

xi.bots.campTank = function(bot)
    local v = tonumber(bot:getLocalVar('SQUAD_ROLE')) or 0
    return v == 1 or (v > 16 and v <= 47 and (v - 16) % 2 == 1)
end

-- true: this turn the tank walks (or waits) at the camp spot, nothing else moves it. Only with a camp and the monster on it.
xi.bots.campTankTurn = function(bot, st, camp, target)
    local T, t = xi.bots.CAMP_TANK, os.time()
    local mine = camp ~= nil and target ~= nil and target:isAlive() and xi.bots.campTank(bot)
    local on = mine and target:getTarget() or nil
    if on == nil or on:getID() ~= bot:getID() then
        st.tankHome = nil
        return false
    end

    local function away(ent, r)
        local p = ent:getPos()
        return (p.x - camp.x) ^ 2 + (p.z - camp.z) ^ 2 > r * r
    end

    local id, h = bot:getID(), st.tankHome
    if h == nil then
        if not away(target, T.DEAD_ZONE) or t < (st.tankHomeNext or 0) then
            return false
        end

        h = { since = t }
        st.tankHome = h
    end

    -- the monster is in, it does not come, or the walk takes too long: it fights where it is
    if not away(target, T.IN) or t - h.since >= T.GIVE_UP or (h.thereAt and t - h.thereAt >= T.WAIT) then
        st.tankHome = nil
        if away(target, T.DEAD_ZONE) then
            st.tankHomeNext = t + T.RETRY
        end

        return false
    end

    if not away(bot, T.THERE) then
        h.thereAt = h.thereAt or t
        if BotIsMoving(id) then
            BotStop(id)
        end

        pcall(function()
            bot:lookAt(target:getPos())
        end)
    elseif not BotIsMoving(id) or t >= (h.moveAt or 0) then
        h.moveAt = t + T.MOVE_EVERY -- (not a new walk every second)
        BotMoveTo(id, camp.x, camp.y, camp.z)
    end

    return true
end

-- (2026-12-12) tell the camp that a pull is over: the monster it brought, or none and no new pull for `wait` seconds
local function campPullOver(leader, mob, wait)
    if xi.v2.party.campPullEnd then
        pcall(xi.v2.party.campPullEnd, leader, mob, wait)
    end
end

-- (2026-12-12) a puller with Ninja as main or support job puts up Utsusemi: Ichi before it runs out, as a squad mate puller
-- does: only when it knows it, it is ready and the effect is not on. (2026-12-14, Discord Syfin; the owner) Not Monomi: Ichi any
-- more: Sneak is gone after each fight, so it cost a cast before nearly every pull. One try of each a pull (no
-- tools, or interrupted: it goes without), and never longer than 12 seconds in all. True while it is at it.
xi.bots.PULL_BUFFS = { { spell = 338, level = 12, effect = 'COPY_IMAGE' } }
xi.bots.pullPrep = function(bot, p)
    local t = os.time()
    p.prepTill = p.prepTill or t + 12
    if p.ready or t >= p.prepTill then
        p.ready = true
        return false
    end

    if xi.bots.isCasting(bot) or t < (p.castAt or 0) then
        return true
    end

    local ninja = (bot:getMainJob() == xi.job.NIN and bot:getMainLvl()) or (bot:getSubJob() == xi.job.NIN and bot:getSubLvl()) or 0
    p.tried = p.tried or {}
    for _, buff in ipairs(xi.bots.PULL_BUFFS) do
        if
            ninja >= buff.level and
            not p.tried[buff.spell] and
            bot:hasSpell(buff.spell) and
            not bot:hasStatusEffect(xi.effect[buff.effect]) and
            not bot:hasRecast(xi.recast.MAGIC, buff.spell)
        then
            if BotIsMoving(bot:getID()) then
                BotStop(bot:getID())
            end

            -- (refused while it is still getting up from its rest: again next second)
            if BotCast(bot:getID(), buff.spell, bot) then
                p.tried[buff.spell], p.castAt = true, t + 2
            end

            return true
        end
    end

    p.ready = true
    return false
end

-- (2026-12-12, Discord Robbie: a Bard puller stopped to sing on its way back) while it is out on a pull its own gambit rules
-- wait, as a squad mate puller's do on the way back: gambit_char_controller.cpp runs none while GAMBIT_PULLING lies ahead.
-- Its opener and Utsusemi are the pull's own and go on. Set every turn of the pull, so a pull that just stops being
-- played (it left the party, changed area) holds its rules at most these few seconds.
xi.bots.PULL_HOLD = 3
xi.bots.holdForPull = function(bot, out)
    if out then
        bot:setLocalVar('GAMBIT_PULLING', os.time() + xi.bots.PULL_HOLD)
    elseif bot:getLocalVar('GAMBIT_PULLING') ~= 0 then
        bot:setLocalVar('GAMBIT_PULLING', 0)
    end
end

-- (2026-12-13, Discord blitz: a puller stood still for a minute, "Pulling") the seconds it has stood on one spot on its way out.
-- Counted from where it stands, not from how near the monster is: a long way round takes it away from the monster first. Its
-- opener and Utsusemi do not count (p.stillAt is set anew there). At REPLAN it plans its way again, at GIVE_UP it
-- leaves this monster alone. Each gives a log line with the spot.
xi.bots.PULL_STILL = { move = 2, replan = 8, giveUp = 16 }
xi.bots.pullStill = function(bot, p, mob, t)
    local at, R = bot:getPos(), xi.bots.PULL_STILL
    if not p.stillFrom or (at.x - p.stillFrom.x) ^ 2 + (at.z - p.stillFrom.z) ^ 2 > R.move * R.move then
        p.stillFrom, p.stillAt, p.replanned = { x = at.x, z = at.z }, t, nil
        return false
    end

    local still = t - p.stillAt
    if still >= R.replan and not p.replanned then
        p.replanned = true
        -- (2026-12-18, Discord Dragus "Mates get stuck and idle") stopped, then sent off again on a new way at once: next to the
        -- monster the walk below only attacked, nothing walked it any more, and it stood there until the give-up
        BotStop(bot:getID())
        BotFollow(bot:getID(), mob, 2)
        print(string.format('[bots] pull: %s has stood still for %d s at %.1f, %.1f, %.1f, %.0f yalms from %s; planning its way again', bot:getName(),
            still, at.x, at.y, at.z, bot:checkDistance(mob), mob:getName()))
    end

    return still >= R.giveUp
end

-- (2026-12-18, Discord Dragus "Mates get stuck and idle") on its way back: true once it has moved less than BACK_STILL.move yalms
-- in BACK_STILL.giveUp seconds (pullStill counts only the way out)
xi.bots.BACK_STILL = { move = 2, giveUp = 8 }
xi.bots.backStill = function(bot, p, t)
    local at, R = bot:getPos(), xi.bots.BACK_STILL
    if not p.backFrom or (at.x - p.backFrom.x) ^ 2 + (at.z - p.backFrom.z) ^ 2 > R.move * R.move then
        p.backFrom, p.backAt = { x = at.x, z = at.z }, t
        return false
    end

    return t - p.backAt >= R.giveUp
end

-- (2026-12-26, Discord Jaymz "pullers no longer reclaim lost pulls") its monster gave up on the way home: true, and the pull is
-- on its way out again (its opener too), as a squad mate puller's (trust_controller.cpp DoCampPullTick, phase 2 back to 1). Not
-- when it is too hurt, or another monster is on the party around it (that one it brings home), and PULL_AGAIN times a pull at most.
xi.bots.PULL_AGAIN = 3
xi.bots.pullAgain = function(bot, leader, mob, p)
    if p.phase ~= 'back' or mob:isEngaged() or bot:getHPP() < CAMP_PULL_FLEE_HP or (p.again or 0) >= xi.bots.PULL_AGAIN then
        return false
    end

    local foes = rawget(_G, 'SquadPartyFoes')
    if type(foes) == 'function' then
        local at = bot:getPos()
        local ok, n = pcall(foes, leader, at.x, at.y, at.z, 20)
        if ok and type(n) == 'number' and n > 0 then
            return false
        end
    end

    p.again, p.phase = (p.again or 0) + 1, 'go'
    p.drag, p.backFrom, p.stillFrom, p.replanned = nil, nil, nil, nil
    p.casts, p.shots, p.provokes, p.tryAt, p.closerTill, p.shotAt = nil, nil, nil, nil, nil, nil
    print(string.format('[bots] pull: %s lost %s on the way back, %.0f yalms behind; it goes for it again (%d of %d)', bot:getName(),
        mob:getName(), bot:checkDistance(mob), p.again, xi.bots.PULL_AGAIN))
    return true
end

-- the bot puller, once a second; true while it is busy with a pull
local function campPullTurn(bot, st, leader, c)
    local id = bot:getID()
    if c.pullerBot ~= id or c.paused then
        st.pull = nil
        return false
    end

    local t = os.time()
    local p = st.pull
    -- campKeep may have expired this outbound trip while the character could not act.
    -- Do not restart it around the camp's pause or the party's readiness checks.
    if p and c.state == 'idle' and c.targetEnt == nil then
        local mob = GetMobByID(p.mob)
        if mob and mob:isAlive() and mob:isEngaged() and mob:getTarget() and mob:getTarget():getID() == id then
            -- Its attacker is still following. Keep the identity with the
            -- resumed pull so forward marks wait for arrival at the camp.
            c.targetEnt = mob
        else
            local target = bot:isEngaged() and bot:getTarget() or nil
            if target and target:getID() == p.mob and not (mob and mob:isEngaged()) then
                BotAttackOff(id)
            end

            st.pull = nil
            BotStop(id)
            return false
        end
    end

    -- (2026-12-17, plans) told to stop: it goes for no monster, and gives up one it has not reached
    if st.stopped ~= nil and p ~= nil and p.phase == 'go' then
        st.pull = nil
        campPullOver(leader, nil, 5)
        return false
    elseif st.stopped ~= nil and p == nil then
        return false
    end

    if p == nil then
        -- (2026-12-12, Discord Altair: it went out whatever the party's HP and MP were) when to go and for what is the camp's
        -- answer, by the squad mates' rules: everyone ready, the pause after a fight, Next pull at (xi.squad.campNextPull)
        if not xi.v2.party.campNextPull then
            return false
        end

        local ok, mob = pcall(xi.v2.party.campNextPull, leader, bot, campTarget(leader, c, st, bot) ~= nil)
        if not ok then
            if t >= (st.pullErrAt or 0) then
                st.pullErrAt = t + 60
                print(string.format('[bots] %s camp pull: %s', bot:getName(), tostring(mob)))
            end

            return false
        end

        if not mob then
            return false
        end

        st.pull = { mob = mob:getID(), since = t, phase = 'go' }
        st.resting, st.attacking, st.pullMob, st.pullHere = nil, nil, nil, nil
        BotHeal(id, false)
        if bot:isEngaged() then
            BotAttackOff(id) -- (Next pull at: it leaves the fight it is not holding, the others finish it)
        end

        chat(bot, 4, ({ 'pulling ' .. mob:getName(), 'getting one', 'brb with a ' .. mob:getName(), 'pull incoming soon' })[math.random(1, 4)])
        return true
    end

    c.state, c.beatAt = 'pulling', t -- (it is still out: xi.squad.campKeep ends a pull that went silent)
    local mob = GetMobByID(p.mob)
    -- (2026-12-26) one that gave up may be gone from the area before the puller is back at it: that pull is over
    local gone = mob ~= nil and p.again ~= nil and mob:isSpawned() == false
    if not mob or not mob:isAlive() or gone or t - p.since > CAMP_PULL_GIVE_UP then
        -- A winding route can keep moving until timeout without tripping pullStill.
        -- Use the same temporary skip as a blocked route before the camp picks again.
        local skipped = false
        if mob and mob:isAlive() and not gone and p.phase == 'go' and not mob:isEngaged() then
            -- A swing that never landed still leaves the puller engaged.
            -- campNextPull waits for every member, even after we skip this mob.
            local target = bot:isEngaged() and bot:getTarget() or nil
            if target and target:getID() == p.mob then
                BotAttackOff(id)
            end

            local ok, stop = pcall(xi.v2.party.campPullStop, leader, bot, mob, true)
            skipped = ok and stop == 'stuck'
            if not skipped then
                chat(bot, 4, 'cant get to it, coming back')
            end
        end

        st.pull = nil
        if not skipped then
            campPullOver(leader, nil, 10)
        end

        BotMoveTo(id, c.x, c.y, c.z)
        return false
    end

    -- (2026-12-26, Discord Jaymz) lost on the way home: it goes for it again on this same turn. Hurt on that way out: home it goes
    if st.stopped == nil and mob:isSpawned() ~= false then
        xi.bots.pullAgain(bot, leader, mob, p)
    end

    if p.again ~= nil and p.phase == 'go' and bot:getHPP() < CAMP_PULL_FLEE_HP then
        p.phase = 'back'
    end

    if p.phase == 'go' then
        if
            mob:isEngaged() and not (mob:getTarget() and mob:getTarget():getID() == id)
        then
            -- A rival reached it first. A pending attack still makes campNextPull
            -- wait. Keep the attack if our own party drew hate or holds the claim.
            local target = bot:isEngaged() and bot:getTarget() or nil
            if target and target:getID() == p.mob and not onPartyOf(leader, mob) and not leader:hasClaim(mob) then
                BotAttackOff(id)
            end

            st.pull = nil -- (someone else got it)
            campPullOver(leader, nil, 5)
            return false
        end

        -- (2026-12-12) too far round, or the camp is attacked: it gives the pull up and comes back (the rest of this turn).
        -- (2026-12-13) the same when it stands still on its way
        local okS, stop = pcall(function()
            local stuck = not mob:isEngaged() and xi.bots.pullStill(bot, p, mob, t)
            return xi.v2.party.campPullStop and xi.v2.party.campPullStop(leader, bot, mob, stuck)
        end)
        if okS and stop then
            st.pull = nil
            if bot:isEngaged() then
                BotAttackOff(id)
            end

            BotMoveTo(id, c.x, c.y, c.z)
            return false
        end

        if not mob:isEngaged() then
            local okP, busy = pcall(xi.bots.pullPrep, bot, p)
            if okP and busy then
                p.stillAt = t
                return true
            end
        end

        local d = bot:checkDistance(mob)
        -- BotFollow reserves a melee spot clear of the monster's hitbox. On a
        -- Desert Dhalmel that spot is over 3 yalms away but in swing range.
        local okReach, reach = pcall(function() return bot:getMeleeRange(mob) end)
        reach = okReach and type(reach) == 'number' and reach > 0 and reach or 3
        local ranged = false
        pcall(function()
            ranged = bot:getEquipID(xi.slot.RANGED) ~= 0
        end)

        if mob:isEngaged() then
            -- (2026-12-14, Discord Jaymz: "brd puller stands still to long after Elegy") it turns for the camp on this same turn
            -- (below), not a second later
            p.phase = 'back'
        elseif partyPlay and partyPlay.pullOpen then
            -- (unified AI, B10) it opens as a squad mate puller: your opener for it, Provoke, a pull spell, a real ranged weapon
            if partyPlay.pullOpen(bot, leader, mob, p) then
                p.stillAt = t
            else
                if d <= reach then
                    -- (2026-12-18, Discord Dragus) the server only lets a character swing at something it faces (as the fight does)
                    pcall(function()
                        bot:lookAt(mob:getPos())
                    end)

                    BotAttack(id, mob)
                else
                    BotFollow(id, mob, 2)
                end
            end
        elseif ranged and BotShoot and d <= 18 then
            BotStop(id)
            pcall(function()
                bot:lookAt(mob:getPos())
            end)

            if t >= (p.shotAt or 0) then
                p.shotAt = t + 4
                BotShoot(id, mob)
            end
        elseif d <= reach then
            pcall(function()
                bot:lookAt(mob:getPos()) -- (2026-12-18, Discord Dragus: it faces the monster first)
            end)

            BotAttack(id, mob)
        else
            BotFollow(id, mob, 2)
        end

        if p.phase ~= 'back' then
            return true
        end
    end

    -- back to camp with it on its tail (or too hurt: it drops the pull and runs)
    local hurt = bot:getHPP() < CAMP_PULL_FLEE_HP
    if hurt and not p.helpSaid then
        p.helpSaid = true -- (2026-12-12: once a pull, it said it every second)
        chat(bot, 4, 'too hurt, help!')
    end

    -- (2026-12-12) running past the camp so a monster that stopped short (it casts or shoots) follows to the party
    if p.drag then
        if not hurt and t < p.drag.till and mob:isEngaged() and not nearCamp(c, mob, p.drag.near) then
            p.backFrom = nil -- (2026-12-18: it waits there on purpose, xi.bots.backStill)
            return true
        end

        p.drag = nil
    end

    -- (2026-12-18, Discord Dragus "Mates get stuck and idle") stuck on its way home with the monster: it gives the drag up and the
    -- monster is the party's where it stands (it fights it there, the others may come), not after CAMP_PULL_GIVE_UP
    -- (review) not while it is too hurt (it keeps running home to the healer, as before)
    if not hurt and mob:isEngaged() and not nearCamp(c, bot, 4) and xi.bots.backStill(bot, p, t) then
        local at = bot:getPos()
        print(string.format('[bots] pull: %s is stuck on its way back at %.1f, %.1f, %.1f, %.0f yalms from camp; %s is fought there', bot:getName(),
            at.x, at.y, at.z, math.sqrt((at.x - c.x) ^ 2 + (at.z - c.z) ^ 2), mob:getName()))
        chat(bot, 4, 'stuck, fighting it here')
        st.pullMob, st.pullHere, st.pull = p.mob, p.mob, nil
        -- A stuck puller still defends itself, but does not send the camp
        -- after an enemy on a different floor.
        campPullOver(leader, campFloor(c, mob:getPos()) and mob or nil, 5)
        return false
    end

    if nearCamp(c, bot, 4) then
        if not mob:isEngaged() or not onPartyOf(leader, mob) then
            -- The pull broke on the way home. An attack left on the returning monster keeps
            -- campNextPull busy even though nobody is fighting it any more.
            local target = bot:isEngaged() and bot:getTarget() or nil
            if target and target:getID() == p.mob then
                BotAttackOff(id)
            end

            st.pull, st.pullMob, st.pullHere = nil, nil, nil
            campPullOver(leader, nil, 5)
            return false
        end

        local okD, spot = pcall(function()
            return not hurt and xi.v2.party.campDragSpot and xi.v2.party.campDragSpot(leader, mob, p.drags or 0)
        end)
        if okD and spot and BotMoveTo(id, spot.x, spot.y, spot.z) then
            p.drag, p.drags = spot, (p.drags or 0) + 1
            return true
        end

        -- A failed or exhausted drag used to promote even a distant monster to the camp focus.
        -- Keep the same reach as SQUAD_CAMPX.leashFoes. A caster preventing another pull must
        -- remain eligible for handoff. Give a straggler one home grace period before releasing it.
        if not nearCamp(c, mob, math.max(35, (c.fight or CAMP_FIGHT) * CAMP_LEASH)) then
            if p.waitHome == nil or p.waitTry ~= p.again then
                p.waitHome, p.waitTry = t, p.again -- (a new wait each time it went out for it again)
            end

            if not hurt and t - p.waitHome < 8 then
                return true
            end

            st.pull, st.pullMob, st.pullHere = nil, nil, nil
            campPullOver(leader, nil, 5)
            return false
        end

        st.pullMob, st.pull = p.mob, nil -- (the camp fight takes over)
        campPullOver(leader, mob, 5)
        return false
    end

    -- (B10: sent every tick while already disengaged, the server refused it each time: "Character is not engaged")
    if bot:isEngaged() then
        BotAttackOff(id)
    end

    BotMoveTo(id, c.x, c.y, c.z)
    return true
end

local think

-- its own story: a few things that happened to it lately (it brings them up when you chat: bots_chat_ai.py keeps them)
local function diary(bot, text, public)
    local st = state[bot:getID()]
    if not st or not text or text == '' then
        return
    end

    st.events = st.events or {}
    table.insert(st.events, { t = os.time(), text = text })
    while #st.events > 5 do
        table.remove(st.events, 1)
    end

    -- (2026-11-21) the ones worth remembering go into its life story (bots_story.lua)
    if botExtras then
        pcall(botExtras.onDiary, bot, text, public)
    end

    -- the bigger news gets around the server (other bots may talk about it)
    if public and growth and growth.addNews then
        pcall(growth.addNews, bot:getName() .. ' ' .. text)
    end

    -- in a linkshell you are in, it may mention it and the others react (bots_dialogue.lua)
    if linkshells and linkshells.onBotEvent then
        pcall(linkshells.onBotEvent, bot, text)
    end

    -- (2026-12-19) and on a linkshell a player gave it a pearl of (bots_given_ls.lua)
    if given then
        pcall(given.onBotEvent, bot, text)
    end
end

xi.bots.diary = function(bot, text, public)
    pcall(diary, bot, text, public)
end

-- what changed since its last look: a level up, a new job, a death, the people in its party
local DIARY_JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
local function noticeChanges(bot, st)
    local lvl, job = bot:getMainLvl(), bot:getMainJob()
    if st.lastLvl and lvl > st.lastLvl then
        diary(bot, string.format('hit level %d on %s', lvl, DIARY_JOBS[job] or '?'), lvl % 5 == 0)
    end

    if st.lastJob and job ~= st.lastJob then
        diary(bot, 'switched to ' .. (DIARY_JOBS[job] or '?'))
    end

    -- (2026-11-21) a real level up, one level more on the same job (not a job change, not the end of a level sync)
    if botExtras and st.lastLvl and st.lastJob == job and lvl == st.lastLvl + 1 then
        pcall(botExtras.onLevel, bot, st)
    end

    st.lastLvl, st.lastJob = lvl, job
    -- (the monster it fights, for the death line below: the target is gone once it is dead)
    local foeNow = bot:getTarget()
    if foeNow and foeNow:getObjType() == xi.objType.MOB then
        st.lastFoe = foeNow:getID()
    end

    -- a bot brought over from another area reads as dead while it changes areas (isDead is true for a character that is
    -- not in an area yet): that is not a death, so no death line, no diary entry, no avoided hunting ground
    if bot:isDead() and bot:getHP() <= 0 and not st.diedNoted then
        st.diedNoted = true
        -- An interrupted pull must go through the camp's readiness checks
        -- again after Raise, even if the same monster is still there.
        st.pull, st.pullMob, st.pullHere = nil, nil, nil
        -- (alliances, review B1) an "attack <t>" order ends with the member's death: after a Raise it would run to a monster
        -- that came back with the same id (xi.bots.memberOrder). The order is set only with alliances switched on
        if xi.v2.party.alliancesOn() and st.order ~= nil then
            st.order = nil
            bot:setLocalVar('SQUAD_ORDER_TARGET', 0)
        end

        xi.bots.deathLine(bot, st)
        if botExtras then
            pcall(botExtras.onDeath, bot, st) -- (out hunting: it stays away from there for a while, bots_memory.lua)
        end

        local zone = bot:getZone()
        diary(bot, 'got killed' .. (zone and (' in ' .. zone:getName():gsub('_', ' ')) or ''))
    elseif not bot:isDead() then
        st.diedNoted = nil
    end

    if bot:getPartySize() > 1 and os.time() >= (st.partyNoted or 0) then
        st.partyNoted = os.time() + 60
        local names = {}
        for _, m in pairs(bot:getParty() or {}) do
            if m:getID() ~= bot:getID() and m:getObjType() == xi.objType.PC and #names < 3 then
                names[#names + 1] = m:getName()
            end
        end

        if #names > 0 then
            st.lastParty = table.concat(names, ', ')
        end
    end
end

local WAIT_FOR_LEADER = 45 -- (2026-11-30) seconds a bot in a party waits for its player to come back from a zone change

-- A member held where it is on its way to you (a fight, its keeper's Hardcore floor, no way on) stands still and only fights
-- back: attacked, it hits the foe; engaged, it steps into reach, never chasing beyond xi.bots.ATTACKER_RANGE
local function holdAndFightBack(bot, id)
    if not bot:isEngaged() then
        if BotIsMoving(id) then
            BotStop(id)
        end

        local okF, foe = pcall(xi.bots.attackerOf, bot)
        foe = okF and foe or (xi.callTimer.realistic() ~= nil and xi.botTravel.friendsFoe(bot) or nil)
        if foe ~= nil then
            BotAttack(id, foe)
        end

        return
    end

    local foe = bot:getTarget()
    local away = foe ~= nil and bot:checkDistance(foe) or nil
    if away == nil or away > xi.bots.ATTACKER_RANGE then
        BotAttackOff(id)
    elseif away > MELEE_STOP + 1 and not BotIsMoving(id) then -- (at 2.8 yalms its swings do not land)
        local pos = foe:getPos()
        BotMoveTo(id, pos.x, pos.y, pos.z)
    end
end

-- Realistic travel, one turn on its way or waiting (T.turn answered `way`): attacked, it fights back with its own Rule Set. Else its
-- rules are off: a buff or a cure on the way would stop it and end its Invisible
xi.bots.onTheWay = function(bot, st, leader, way)
    if way == 'holds' then
        holdAndFightBack(bot, bot:getID())
    end

    if partyPlay == nil or leader == nil then
        return
    elseif bot:isEngaged() then
        partyPlay.act(bot, st, leader, bot:getTarget())
    elseif bot:getGambitsEnabled() then
        partyPlay.engineStop(bot)
    end
end

-- (2026-12-23, tealeah_'s v0.5.7 bundles: [map-progress] shows the main thread late by 2 to 2.5 s in the Characters
-- step of areas where only bot players are, Tahrongi Canyon and Valkurm Dunes) one thought of one bot that takes half a
-- second or more is written to the log with its name, so the next bundle says which bot it was and what it was doing
local function schedule(bot, token)
    bot:timer(THINK_MS, function(b)
        local clock = type(BotElapsedSeconds) == 'function' and BotElapsedSeconds or (type(os) == 'table' and os.clock or nil)
        local began = clock and clock() or 0
        think(b, token)
        local took = clock and (clock() - began) or 0
        if took >= 0.5 then
            pcall(function()
                local st = state[b:getID()] or {}
                local sequence = type(BotProgressSequence) == 'function' and BotProgressSequence() or 0
                print(string.format('[bots-slow] %s thought for %d ms in zone %d (mode %s, hunt %s, life %s, engaged %s) sequence=%d', b:getName(),
                    math.floor(took * 1000), b:getZoneID(), tostring(st.mode), tostring(st.hunt ~= nil), tostring(st.life ~= nil),
                    tostring(b:isEngaged()), sequence))
            end)
        end
    end)
end

think = function(bot, token)
    local id = bot:getID()
    if not BotIsBot(id) then
        return
    end

    local st = state[id]
    local online
    if BotIsOnline then
        online = BotIsOnline(id)
    else
        local list = BotList()
        online = list[id] and list[id].online
    end

    if not online or not st or st.token ~= token then
        return -- logged out, or logged in again (a newer brain runs): this one stops
    end

    st.thoughtAt = os.time() -- (xi.bots.wakeStopped)

    -- Hold an idle bot's route while its linkpearl trade is pending.
    if linkshells and linkshells.delivering and linkshells.delivering(id) and not bot:isEngaged() and not bot:isDead() then
        schedule(bot, token)
        return
    end

    pcall(noticeChanges, bot, st)
    if stacking and not st.stackErr then
        local okS, err = pcall(stacking.check, bot) -- (loose items into stacks: bots_stack.lua)
        if not okS then
            st.stackErr = true
            print('[bots] bag stacking failed: ' .. tostring(err))
        end
    end

    if friends then
        pcall(friends.notice, bot, st) -- (time with you, being raised with you, its level ups for its friends)
    end

    if botExtras then
        pcall(botExtras.tick, bot, st) -- (2026-11-21: emotes at the right moments, bots_social.lua)
    end

    -- a Blue Mage bot: learns blue magic from what it defeats (spells from scrolls) and keeps its set spells up to
    -- date (bots_party.lua)
    if partyPlay and (bot:getMainJob() == 16 or bot:getSubJob() == 16) then
        if partyPlay.hookBlue and bot:getMainJob() == 16 then
            pcall(partyPlay.hookBlue, bot, st)
        end

        if partyPlay.learn then
            pcall(partyPlay.learn, bot)
        end

        if partyPlay.setBlue then
            pcall(partyPlay.setBlue, bot, st)
        end
    end

    -- a squad mate's body shows the look its owner chose (!squad lockstyle), whatever its job (bots_party.lua P.setLook).
    -- (2026-12-17, Discord Syfin: "Lockstyle Mates Not Working": it sat in the Blue Mage block above, so only a mate with
    -- BLU as main or support job was ever locked; a WAR/NIN mate showed every gear set swap)
    if partyPlay and partyPlay.setLook then
        pcall(partyPlay.setLook, bot, st)
    end

    -- (2026-12-11, Gambits on bot bodies B) a squad mate's body: a WS gear set still on after an interrupted weapon skill
    -- comes off (modules/custom/v2/wsset.lua)
    if xi.v2 and xi.v2.wsset and xi.v2.wsset.tick then
        pcall(xi.v2.wsset.tick, bot)
    end

    -- asleep, petrified, stunned, terrorised, charmed: it can do nothing, and it must not walk either. (It kept
    -- trying to attack, cast and stand up every few seconds - the server refused each one - and its movement was
    -- still being sent, so a sleeping bot could slide along after its target.)
    if not bot:isDead() then
        local okHeld, held = pcall(function()
            return bot:hasPreventActionEffect()
        end)
        if okHeld and held then
            BotStop(id)
            schedule(bot, token)
            return
        end
    end
    local leader = realLeader(bot)
    xi.bots.freshMarks(bot, leader)
    -- (2026-11-30, Discord SprinklesAK B15 / B18) while you change areas your character is not in the party for a moment,
    -- so the bot found no player: it dropped the Rule Set, role and range you gave it, and ran a tick of its own life
    -- (it started its subjob quest, then dropped it when you came back). A bot still in a party whose player it saw
    -- within WAIT_FOR_LEADER seconds now just waits for that player.
    -- (alliances, co-op, 2026-12-14) in a formed alliance that goes on without its player (a lost connection, a log out
    -- while another player plays on) it waits as long as a lined-up member does (xi.alliance.waitFor: AWAY_FREE): the
    -- game puts that player back into this party at the log in (charutils keepPartySeat). Before, it went questing after
    -- 45 seconds. In a plain party the wait stays WAIT_FOR_LEADER; another player of its party leads it sooner
    -- (xi.alliance.waitFor), so it is never kept from both
    local waitFor = WAIT_FOR_LEADER
    if
        not leader and
        xi.alliance and
        type(xi.alliance.waitFor) == 'function' and
        xi.alliance.waitFor(bot) > WAIT_FOR_LEADER
    then
        waitFor = xi.alliance.waitFor(bot)
    end

    if not leader and st.leaderSeenAt and os.time() - st.leaderSeenAt < waitFor and bot:getPartySize() > 1 then
        if xi.callTimer.turn(bot, nil, st) == 'holds' then -- (realistic travel: it waits hidden where it is, and fights back)
            holdAndFightBack(bot, id)
        end

        schedule(bot, token)
        return
    end

    local fallenAlone = false -- (it lies fallen, wanted by a player whose party it is not in yet)
    -- (alliances, 2026-12-13) it has a place in its player's alliance and is outside it for a moment (on its way in, a
    -- change of area): alliance_form.lua puts it back in its own party. It waits; the rejoin below would put it in party 1.
    if
        not leader and
        xi.alliance and
        type(xi.alliance.form) == 'table' and
        xi.alliance.form.wanted(bot)
    then
        -- (realistic travel) its way to that player goes on meanwhile: a party of one never gets into the alliance. Fallen, it is
        -- that player's as any other: raised, or sent home
        local player = xi.callTimer.realistic() ~= nil and GetPlayerByID(xi.alliance.form.wantedBy[id]) or nil
        fallenAlone = player ~= nil and bot:isDead() and bot:getHP() == 0
        if not fallenAlone then
            local way = player ~= nil and xi.callTimer.turn(bot, player, st) or nil
            if way == 'ends' then
                return
            elseif way ~= nil then
                xi.bots.onTheWay(bot, st, player, way)
            end

            schedule(bot, token)
            return
        end

        leader = player
    end

    if not leader and partyPlay and partyPlay.dropIfLeft then
        pcall(partyPlay.dropIfLeft, bot) -- (the settings and Rule Set you gave it end with your party)
    end

    -- you are a different character object once you zone, and a party entry can still name the old one for a
    -- moment. Look the name up in the live world every time: GetPlayerByName finds nothing between zones, so
    -- the bot waits a tick instead of using a dead handle (that is what crashed the map server).
    if leader then
        leader = GetPlayerByName(leader:getName()) or nil
        -- (2026-11-19, Impending Descent: a WHM came back from a party death as a BLM) between zones the lookup
        -- finds nothing, and with no leader the bot ran its town life for that tick: subjob levelling, back to its
        -- main job, job quests. A bot in your party just waits for you instead.
        if leader == nil then
            schedule(bot, token)
            return
        end
    end

    -- (2026-11-21, Sunie: a bot that joined by tell while her squad mate was out dropped out of the party when she
    -- zoned, and never followed) remember who it plays with; if the party is gone right after either of them changed
    -- area (not a kick or a leave: those happen in one area, and BotLeaveParty below forgets the player first), join
    -- that player again and keep following.
    if leader and not fallenAlone then
        st.withName, st.withZone, st.myZone, st.withLostAt = leader:getName(), leader:getZoneID(), bot:getZoneID(), nil
        st.leaderSeenAt = os.time()
        -- (2026-12-20) called while offline or before it joined: it says now that it is on its way (call_timer.lua T.sayOnWay)
        pcall(xi.callTimer.sayDue, bot)
        -- (2026-11-30, SprinklesAK B15) the Rule Set, role and range you gave this bot before come back when it plays
        -- with you again (saved on your character, per bot)
        if partyPlay and partyPlay.restore then
            pcall(partyPlay.restore, bot, leader)
        end
    elseif not leader and st.withName and st.mode == 'follow' then
        st.withLostAt = st.withLostAt or os.time()
        local p = GetPlayerByName(st.withName)
        if p then
            local zoned = p:getZoneID() ~= st.withZone or bot:getZoneID() ~= st.myZone
            local name = st.withName
            st.withName, st.withLostAt = nil, nil
            if zoned and bot:getPartySize() <= 1 and BotJoinParty and BotJoinParty(id, p:getID()) then
                print(string.format('[bots] %s lost %s\'s party on a zone change and joined again', bot:getName(), name))
                st.awaySince, st.attacking = nil, nil
                if p:getZoneID() == bot:getZoneID() then
                    BotFollow(id, p, 3)
                end

                schedule(bot, token)
                return
            end
        elseif os.time() - st.withLostAt > 60 then
            st.withName, st.withLostAt = nil, nil
        end
    end

    -- Realistic travel: on its way, its trip moves it and nothing else does (call_timer.lua T.turn)
    local way = xi.callTimer.turn(bot, leader, st)
    if way == 'ends' then
        return -- (it changes area, a new brain starts there: xi.bots.onZoneIn; or it goes home)
    elseif way ~= nil then
        xi.bots.onTheWay(bot, st, leader, way)
        schedule(bot, token)
        return
    end

    -- (2026-12-19, review: travel time) on its way and in your area already (its Home Point is here, or it was called here):
    -- it walks over, but not before its keeper's Hardcore floor after a fall, nor into a fight (call_timer.lua T.walkInWait).
    -- Till then it stays where it is. (review 2, soak) Attacked there, it fights back where it stands: the rest of its turn
    -- is anchored on you (the leash, the follow) and walked it to you with the monster behind it, so it stays out of it
    if leader and leader:getZoneID() == bot:getZoneID() and bot:isAlive() then
        local okW, waits = pcall(xi.callTimer.walkInWait, bot, leader)
        if okW and waits == true then
            holdAndFightBack(bot, id)
            schedule(bot, token)
            return
        end
    end

    if xi.alliance and xi.alliance.marks then
        xi.alliance.marks.begin(bot, st, leader)
    end


    if not bot:isDead() then
        -- (2026-12-13, Discord blitz) it runs at your pace, faster when it is behind, and is put behind you when it is far away
        local follows = leader ~= nil and campOf(leader) == nil and not st.arenaTold and st.mode == 'follow' and not st.hunt and not st.markHold
        local okPace, errPace = pcall(xi.v2.pace.tick, bot, st, leader, follows)
        if not okPace then
            print('[bots-pace] ' .. tostring(errPace))
        end
    end

    -- walls: inside one, behind one from its leader, or cut off from a leader it follows: walked back (then put back)
    if xi.navguard and not bot:isDead() then
        -- (2026-11-30, Discord SprinklesAK) at camp it holds the camp spot, not the leader: being far from a leader who
        -- walked off is not "cut off" (it was put back next to the leader, away from camp)
        local atCamp = leader ~= nil and (campOf(leader) ~= nil or st.markHold == true) -- (alliances: or at its mark)
        xi.navguard.watch(bot, { kind = 'bot', owner = leader, follow = leader ~= nil and not atCamp and not st.arenaTold and st.mode == 'follow' and not st.hunt and not bot:isEngaged() })
    end

    -- when it was last seen playing (bots_growth.lua: what it does while you are away is counted from here).
    -- (This sat inside the "dead" branch below by mistake, so it only ran for a bot that had just died.)
    if growth and os.time() >= (st.seenAt or 0) then
        st.seenAt = os.time() + 300
        pcall(growth.seen, bot)
    end

    -- Level Sync stays on for 30 s after a synced party ends, and the server refuses every invite to someone
    -- who has it: a bot that is not in a party any more drops it at once, so you (or a bot leader) can invite it
    local synced = xi.effect and xi.effect.LEVEL_SYNC and bot:hasStatusEffect(xi.effect.LEVEL_SYNC) or false
    if synced and bot:getPartySize() <= 1 then
        pcall(function()
            bot:delStatusEffectSilent(xi.effect.LEVEL_SYNC)
        end)
        synced = false
    end

    -- (2026-12-04) gear under Level Sync. The server takes off every piece above the synced level (gear is not
    -- scaled here, as on Phoenix) and nothing went on in its place: a bot fought with empty slots, and kept them for up
    -- to an hour after the sync, until its next look at its gear in town. Now, when the sync takes hold (or moves to a
    -- lower member), it wears the best pieces it still has in its bag for the synced level, the way players kept old
    -- gear for syncing; when the sync ends it puts its own gear back on at once.
    local syncLvl = synced and bot:getMainLvl() or nil
    if syncLvl ~= st.syncLvl then
        st.syncLvl = syncLvl
        if gear then
            pcall(gear.equipOwned, bot)
        end
    end

    -- (2026-12-12, Discord blitz) a squad mate's gear follows its level too, and at once: its owner's choice for that level
    -- (squad_recruit_kit.lua K.now; in a fight it waits for the end, unless its weapon was taken off)
    local gearLvl = bot:getMainLvl()
    if gearLvl ~= st.gearLvl then
        st.gearDue, st.gearLvl = (st.gearLvl ~= nil) and os.time() or nil, gearLvl
    end

    if st.gearDue ~= nil and os.time() >= st.gearDue then
        local kit = xi.recruits ~= nil and xi.recruits.kit or nil
        local okK, done = true, true
        if kit ~= nil and type(kit.now) == 'function' then
            okK, done = pcall(kit.now, bot)
        end

        st.gearDue = (okK and done == false) and os.time() + 3 or nil
    end

    -- (round 7) whether it had Reraise the last time it stood: the game offers that Reraise the moment it falls (reraise.lua)
    if bot:isAlive() then
        st.hadReraise, st.ownReraise, st.getUp = bot:hasStatusEffect(xi.effect.RERAISE), nil, nil
    end

    if bot:isDead() and not (st.hunt and hunt) then
        local fellNow = st.deadAt == nil
        st.deadAt = st.deadAt or os.time()
        -- (2026-11-28, Discord "Telling a Squad member to raise is not working") a Raise (or its own Reraise) offered: accept it
        -- after a short pause, as a player does. Nothing accepted it before: the bot stayed down, and every later Raise on it
        -- was refused while that menu stood open.
        local okR, offered = pcall(function() return bot:hasRaiseTractorMenu() end)
        -- (round 7, the owner) "!squad reraise <name> hold": its own Reraise waits for "/p <name> get up" (a raiser keeps it
        -- for a wipe and raises everyone once the fight has reset; xi.bots.reraiseHold)
        local holding = xi.bots.reraiseHold(bot, st, okR and offered, fellNow, leader)
        if fellNow then
            st.holdSaid, st.fellWithPlayer = nil, nil
        end

        -- (2026-12-19) it lay down with a player: its way home is a trip back to that player, also when the player is
        -- relogging as it heads home (call_timer.lua T.homeTrip)
        if leader then
            st.fellWithPlayer = true
        end

        if holding and leader and not st.holdSaid then
            st.holdSaid = true
            local what = st.ownReraise and 'its Reraise' or 'a Raise'
            if st.getUpWait == 'safe' then
                tell(leader, string.format('%s is down with %s and gets up once no monster fights your party or alliance within %d yalms of it. "/p %s get up": now.',
                    bot:getName(), what, xi.bots.GETUP_SAFE_RADIUS, bot:getName()))
            else
                tell(leader, string.format('%s is down with %s and waits for "/p %s get up".', bot:getName(), what, bot:getName()))
            end
        end

        if okR and offered and BotAcceptRaise and not holding then
            st.raiseSeen = st.raiseSeen or (os.time() + math.random(3, 8))
            if os.time() >= st.raiseSeen then
                st.raiseSeen = nil
                if BotAcceptRaise(id) then
                    -- (2026-12-08) it is up again: the next tick goes on as alive. Falling through reached the Home Point
                    -- timer below with deadAt cleared, the arithmetic failed and the bot's brain stopped for good
                    st.deadAt, st.deadWait = nil, nil
                    -- (2026-12-19) raised where it fell: no trip home
                    if leader then
                        pcall(xi.callTimer.raised, leader, bot)
                    end
                    -- (alliances) raised in an alliance: weak, it rests until you call it in (alliance_form.lua F.turn)
                    if xi.alliance and type(xi.alliance.form) == 'table' then
                        xi.alliance.form.raised(bot, st, leader)
                    end

                    schedule(bot, token)
                    return
                end
            end
        else
            st.raiseSeen = nil
        end

        local wait = leader and (xi.bots.raiseWait(bot, leader) or (partyCanRaise(bot) and DEAD_WITH_YOU or DEAD_NO_RAISE)) or (st.deadWait or math.random(DEAD_ALONE[1], DEAD_ALONE[2]))
        -- (alliances, 2026-12-13, design 4.6) in an alliance, a battlefield or an instance it never goes home by itself: it
        -- could not come back. It waits for a Raise, for "release yes" (st.releaseNow) or for the end of the alliance.
        local since = st.deadAt
        if xi.alliance and type(xi.alliance.form) == 'table' then
            local stays = xi.alliance.form.staysDown(bot, leader)
            wait = stays and math.huge or wait
            since = xi.alliance.form.waitSince(bot, st, leader, stays, os.time())
        end

        if holding then
            wait = math.huge -- (round 7) it holds its Reraise: only the call or the player's release ends that
        end

        if xi.bots.raiseNear(bot, leader, okR and offered, st) then
            wait = math.huge
        end

        if st.releaseNow then
            wait, st.releaseNow = 0, nil -- (you said "release" in party chat)
        end
        st.deadWait = wait
        if os.time() - since >= wait and BotHomepoint then
            st.deadAt, st.deadWait = nil, nil
            -- (2026-11-30, Discord SprinklesAK "dead bots come back at full HP after 30 s") with a leader it waits at its Home
            -- Point for the squad call timer (as a squad mate does) before it comes back to you
            -- (2026-12-19, the owner's travel-time decisions) it heads home now: its trip back to its player starts now, and
            -- takes the call/death timer (Iron, Steel, Silver: 2 minutes at least; none in a town). A release with its player
            -- after a wipe or by "release all yes" (st.releaseBack, alliance_form.lua F.releaseFallen) is a trip too (Q2). A
            -- town ends it (late/call_timer_town.lua); no arrival while you fight, but for realistic travel (backReady). The trip is flagged for
            -- the Dynamis rule (T.HOME_TRIP)
            if leader or st.fellWithPlayer then
                pcall(xi.callTimer.homeTrip, bot, leader)
            else
                pcall(function() bot:setCharVar(xi.callTimer.HOME_TRIP, 1) end)
            end

            st.releaseBack, st.fellWithPlayer = nil, nil
            BotHomepoint(id)
            return -- it zones to its Home Point: a new brain starts there
        end

        schedule(bot, token)
        return
    end

    st.deadAt, st.deadWait = nil, nil
    if xi.bots.caskets then
        local okCasket, busy = pcall(xi.bots.caskets.tick, bot, state)
        if okCasket and busy then
            schedule(bot, token)
            return
        elseif not okCasket and os.time() >= (st.casketErrorAt or 0) then
            st.casketErrorAt = os.time() + 30
            print('[bots-caskets] ' .. bot:getName() .. ': ' .. tostring(busy))
        end
    end
    -- the bot invited you, so it leads: hand the leader role to you (tried at most every 10 s)
    -- (alliances, 2026-12-13) not the leader of party 2 or 3: its player is in party 1, and the alliance needs it to lead
    if
        leader and bot:getPartyLeader() and bot:getPartyLeader():getID() == id and (st.leadAt or 0) <= os.time() and
        not (xi.alliance and type(xi.alliance.form) == 'table' and xi.alliance.form.keepsLead(bot, leader))
    then
        st.leadAt = os.time() + 10
        BotMakeLeader(id, leader:getName())
    end

    if leader and life then
        life.leaveTown(bot, st)
    end

    if leader and st.trip then
        st.trip = nil -- (2026-11-21: you invited it on its way to the gate; the hunt it had planned is off)
    end

    if leader and st.hunt then
        st.hunt = nil -- it joined you: its own hunt is over
    end

    if leader then
        st.errand = nil -- (2026-12-03: nor a market errand from that hunt)
        st.seek = nil -- (2026-12-04: nor is it looking for a bot party any more)
    end

    if leader and st.task and craft then
        craft.drop(bot, st)
    end

    if leader and st.quest and quests then
        quests.drop(bot, st)
    end

    if leader and st.bf and bcnm then
        bcnm.drop(bot, st)
    end

    -- (2026-12-12, Discord blitz) your battlefield: it enters with you, waits outside when it cannot, and leaves with you
    local okArena, waits = pcall(xi.v2.arena.tick, bot, st, leader)
    if not okArena and os.time() >= (st.arenaErrorAt or 0) then
        st.arenaErrorAt = os.time() + 30
        print('[bots-arena] ' .. bot:getName() .. ': ' .. tostring(waits))
    elseif okArena and waits == true then
        st.attacking = nil
        schedule(bot, token)
        return
    end

    -- (alliances, 2026-12-13, design 4.6) raised and weak in an alliance: to the recovery mark, where it rests until you
    -- call it in or its weakness ends (alliance_form.lua F.turn; nothing for a bot that was not raised in an alliance)
    if
        leader and
        st.allyRecover and
        xi.alliance and
        type(xi.alliance.form) == 'table'
    then
        local okForm, rests = pcall(xi.alliance.form.turn, bot, st, leader)
        if okForm and rests then
            st.attacking = nil
            schedule(bot, token)
            return
        elseif not okForm then
            st.allyRecover = nil
            print(string.format('[bots-alliance] %s: %s', bot:getName(), tostring(rests)))
        end
    end

    -- (2026-12-12) the camp's own upkeep: lifted when you leave the area, on your floor, the menu's state (a squad without a
    -- Trust mate had none)
    if leader and xi.v2.party.campKeep then
        pcall(xi.v2.party.campKeep, leader)
    end

    if leader and leader:getZoneID() == bot:getZoneID() and xi.bots.idleAll(bot, leader) then
        if st.pull then
            st.pull = nil
            campPullOver(leader, nil, 5)
        end

        if bot:isEngaged() then
            BotAttackOff(id)
        end

        if BotIsMoving(id) then
            BotStop(id)
        end

        schedule(bot, token)
        return
    end

    -- (alliances) a member that kites a monster along its route, or walks one to a mark: its whole turn (alliance_marks.lua)
    if st.markRun and xi.alliance.marks.run(bot, st, leader) then
        schedule(bot, token)
        return
    end

    local camp = (leader and leader:getZoneID() == bot:getZoneID() and st.mode ~= 'stay') and campOf(leader) or nil
    camp = st.markCamp or camp -- (alliances) sent to a mark: the mark is its camp, with its own spot there
    local pulling = camp and campPullTurn(bot, st, leader, camp)
    xi.bots.holdForPull(bot, pulling and st.pull ~= nil)
    if pulling then
        schedule(bot, token)
        return -- (out pulling for the camp)
    end

    if
        leader and leader:getZoneID() == bot:getZoneID() and bot:getGambitsEnabled()
    then
        -- (2026-12-06, parity audit gap 8) the camp (or none) on the bot, as squad.lua campApply puts it on a mate: the
        -- engine's camp reach (InCampOrRoaming) reads it
        if type(xi.v2.party.campApply) == 'function' then
            pcall(xi.v2.party.campApply, leader, bot)
        end

        -- (2026-12-12) and your Fight radius, for its rules on adds (InCampOrRoaming; 0 = the usual 20 yalms)
        bot:setLocalVar('SQUAD_CAMP_FIGHT', camp and math.floor(xi.bots.planned(bot, leader) and xi.bots.engageDistance(bot, leader) or camp.fight or 0) or 0)

        -- (2026-12-06, parity audit gap 9) Actions OFF for this bot (every switch off: SQUAD_IDLE, squad_actions.lua): it stops
        -- following, engaging and keeping its range, as a mate does; it lets go of a fight you are not in
        -- (the switch value is the truth, as squad_actions.lua reads it for a mate: SQUAD_SW_<its id> = 1 is "all off")
        -- (Gambits-only plan, N4) the switches are gone: only SQUAD_IDLE (the idle rest) stops it now
        if bot:getLocalVar('SQUAD_IDLE') == 1 then
            if bot:isEngaged() and not leader:isEngaged() then
                BotAttackOff(id)
            end

            if BotIsMoving(id) then
                BotStop(id)
            end

            schedule(bot, token)
            return
        end
    end

    -- (2026-12-17, review) an add its sleep rule leaves because it never lands there: you are told once (gambits_member.lua M.tellNoSleep)
    if bot:getLocalVar('GAMBIT_NOSLEEP') ~= 0 and xi.alliance and type(xi.alliance.tellNoSleep) == 'function' then
        xi.alliance.tellNoSleep(bot)
    end

    -- (2026-12-13) a fallen party member its Raise rule wants to reach; (2026-12-17) a cast it steps in for
    if
        leader and
        leader:getZoneID() == bot:getZoneID() and
        bot:getGambitsEnabled() and
        (xi.bots.raiseWalk(bot, st) or xi.bots.castWalk(bot, st, leader))
    then
        schedule(bot, token)
        return
    end

    if leader and leader:getZoneID() == bot:getZoneID() then
        -- (2026-12-06, parity audit: mounts) you ride: it rides along on a chocobo (the real Mounted effect, so it keeps your
        -- pace: bots.cpp moves it by its own speed), as squad mates do; off when you get off or it fights (checked first:
        -- a mounted character cannot act)
        if not st.markHold then -- (alliances: one that holds a mark does not ride off with you)
            xi.bots.rideAlong(bot, leader)
        end

        -- (2026-12-11, Discord: petrified, the squad ignored !squad attack) your !squad attack order comes first and holds
        -- until its monster is dead or you say !squad stop, also while you fight something else yourself: picking a target
        -- and engaging it is not an order to the squad. Then your own target again. At a camp, within the camp's reach.
        local target = xi.bots.orderedTarget(leader)
        -- (2026-12-17) with plans your order is the member's own (st.order, below: xi.bots.newSquadAttack), and it goes beyond the camp and
        -- the Engage distance. What stands here then is for Classic mates, or the monster the puller brought (squad.lua
        -- SQUAD_CAMPX.home), and Join fights decides about that one (xi.bots.planTarget)
        local planned = xi.bots.planned(bot, leader)
        local stopped = xi.bots.stopped(bot, st, leader)
        if planned then
            target = nil
        elseif target and camp and not nearCamp(camp, target, camp.fight or CAMP_FIGHT) then
            target = nil
        end

        -- (alliances, 2026-12-13) "attack <t>" in party chat is the same kind of order, for the members that line reached;
        -- for those it comes before your !squad attack (which clears it when it is given later: xi.bots.squadOrder).
        -- (2026-12-14) A member holding a place (a mark, or the spot it was told to stay at: st.markCamp) goes to the monster
        -- wherever it is and comes back afterwards; at your squad camp, only within the camp's reach, as before
        local own = xi.bots.memberOrder(bot, st, leader)
        if
            own and
            camp and
            st.markCamp == nil and
            not planned and
            not nearCamp(camp, own, camp.fight or CAMP_FIGHT)
        then
            own = nil
        end

        target = own or target
        local ordered = target ~= nil
        -- (alliances, 2026-12-14, the owner: "for carefully orchestrated alliance fights") Assist off for its party (or for
        -- it): it never joins a fight by itself, neither yours nor one in reach of its place. It fights what it is ordered
        -- to (above, and the kill order below) and, by "Defend the party", what attacks it or its party (fightOnTarget)
        local assist = xi.bots.assists(bot, leader)
        local yours = false -- (the monster you fight yourself)
        -- (2026-12-14, the owner: "a party watching a fight 15 yalms away with Auto-assist on looks broken") at a mark,
        -- Auto-assist on: what comes into its reach there, else a fight of yours or of the alliance's within the leash of its
        -- mark (xi.bots.allyFight); it goes, and comes back to its mark after it
        if target == nil and planned then
            -- (2026-12-17, the owner) one row says when they fight, one how far they go (Join fights, Engage distance)
            if not stopped then
                target, yours = xi.bots.planTarget(bot, leader, camp)
            end
        elseif target == nil and camp and assist then
            target = campTarget(leader, camp, st, bot) or (st.markCamp ~= nil and xi.bots.allyFight(leader, camp) or nil)
        elseif target == nil and camp then
            target = bot:getGambitsEnabled() and xi.bots.fightOnTarget(bot, leader, camp, true) or nil
        elseif target == nil then
            target = assist and leader:isEngaged() and leader:getTarget() or nil
            yours = target ~= nil
            -- (2026-12-06, parity audit gap 9) !squad engage normal (TrustEngageType 2): it joins after your first action on
            -- the monster (its enmity on you), as the mates wait for your first swing
            -- (alliances, 2026-12-13) or its party's own value (!squad engage normal pt2: alliance_calls.lua)
            local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
            if
                target and bot:getGambitsEnabled() and
                ((calls ~= nil and type(calls.planValue) == 'function' and calls.planValue(bot, leader, 'engage')) or
                    (calls ~= nil and calls.value(bot, leader, 'engage')) or leader:getCharVar('TrustEngageType')) == 2 and
                not bot:isEngaged()
            then
                local okE, acted = pcall(function()
                    return target:getCE(leader) + target:getVE(leader) > 0
                end)

                if okE and not acted then
                    target = nil
                end
            end

            -- (2026-12-06, parity audit gap 6) you are not fighting: (!squad fighton) a monster fighting the party near you, as
            -- a squad mate takes them (CTrustController FightOnTarget). (2026-12-14) Auto-assist off: it fights back when it
            -- or its party is attacked, unless "Defend the party" was switched off
            if target == nil and bot:getGambitsEnabled() then
                target = xi.bots.fightOnTarget(bot, leader, nil, not assist)
            end
        end

        -- (alliances, 2026-12-14) Assist off: the kill order is an order, so it starts that fight too
        if target == nil and not assist and not planned then -- (2026-12-17: with plans only an attack order starts one)
            target = xi.bots.killFirst(bot, leader, camp)
        end

        -- (alliances, 2026-12-13) it is to fight, and no attack order names what: the first of the kill order; with none,
        -- and when it is not your own target either, not a monster the sleepers keep asleep while an awake one is fought
        if target ~= nil and not ordered then
            local first = xi.bots.killFirst(bot, leader, camp)
            if first ~= nil then
                target = first
            elseif not yours then
                target = xi.bots.awakeFoe(bot, leader, target, planned or camp ~= nil, camp, planned)
                target = planned and xi.bots.keepChoice(bot, st, leader, target, camp) or target
            end
        end

        -- (alliances, 2026-12-15, play test: tanks kept their Provoke on a kited monster) a monster another member kites is left
        -- alone, whatever picked it: one that fights it lets go for another monster the group fights, or stops
        -- (alliance_marks.lua M.leaveAlone). Switched off: as before
        local marks = xi.alliance ~= nil and xi.alliance.marks or nil
        if
            target ~= nil and
            xi.v2.party.alliancesOn() and
            marks ~= nil and
            type(marks.leaveAlone) == 'function'
        then
            target = marks.leaveAlone(bot, leader, target)
        end

        -- (2026-12-06, parity audit) the squad's skillchain wait (squad_chain.lua): a bot that opens holds its weapon skill
        -- until a closer (a mate or a bot) has the TP, as a mate opener does
        -- (a thief opener is left out: the chain wait's Thief step, squadThfPrime, is a trust's; its managed Sneak / Trick
        -- Attack holds its weapon skill already)
        local thief = bot:getMainJob() == xi.job.THF or bot:getSubJob() == xi.job.THF
        if
            not thief and
            bot:getGambitsEnabled() and
            type(SQUAD_CHAIN) == 'table' and
            type(SQUAD_CHAIN.tick) == 'function'
        then
            pcall(SQUAD_CHAIN.tick, bot, leader, target, target ~= nil and target:isAlive() and bot:isEngaged(), os.time())
        end

        if st.restFight and not (target and target:isAlive()) then
            st.restFight = nil -- (the fight is over: resting with you is decided below)
        end

        -- (unified gambits) the squad's engage delay and Rest in fights for this bot: it holds back from the fight, and its
        -- gambit engine runs only what it may then (its "Wake to act" rules while it rests)
        -- (alliances, 2026-12-14) a member told to stay fights only what its attack order names (xi.bots.fightsNow)
        local fights = xi.bots.fightsNow(st, target)
        local held = target and target:isAlive() and fights and xi.bots.fightPause(bot, st, leader, target)
        if held then
            if partyPlay then
                partyPlay.act(bot, st, leader, target)
            end
        elseif target and target:isAlive() and fights then
            st.resting = nil -- (BotHeal(id, false) below stands it up)
            -- assist: attack what the leader attacks, and stand next to it (a mage that does not melee stays behind you)
            local back = partyPlay and partyPlay.stayBack(bot)
            if back then
                -- (unified gambits) a mage that does not melee engages too, as a squad mate does (it keeps its distance and
                -- casts): the gambit engine runs its fight rules, with the monster as its target, only while it is engaged
                if partyPlay.ENGINE and bot:getGambitsEnabled() then
                    xi.bots.attackTurn(bot, st, target)
                end

                xi.bots.backTurn(bot, st, leader, target, camp, partyPlay)
            else
                -- (the attack is sent again until the server really has it engaged: a refused packet used to
                --  leave the bot standing next to the monster, sure it was already fighting)
                xi.bots.attackTurn(bot, st, target)

                -- (unified gambits) !squad position <bot> withyou: it fights from your side, not by the monster (as a squad mate)
                local stand = xi.bots.standBy(bot, leader)
                if (st.requestWalk or 0) > os.time() then
                    -- (2026-12-14) it walks to the enemy of an ability you asked for (abilityRequest)
                elseif stand ~= nil and stand.first(bot, st, leader, target, false) then
                    -- (2026-12-17, plans) a tank swap, the tank's mark, a mark of its own, gathered on the tank (alliance_stand.lua)
                elseif stand == nil and xi.alliance and xi.alliance.marks and xi.alliance.marks.turn(bot, st, leader, target, false) then
                    -- (alliances) a position call placed it: away, at the side, in front, spread (alliance_marks.lua)
                elseif xi.bots.campTankTurn(bot, st, camp, target) then
                    -- (2026-12-16, the owner) the camp's tank brings its monster back to the middle of the camp
                elseif
                    bot:getLocalVar('SQUAD_POSITION') == 3 and
                    bot:getGambitsEnabled() and
                    st.markCamp == nil
                then
                    -- (not one sent to a mark, st.markCamp: it fights what comes into reach there, it does not leave for you)
                    BotFollow(id, leader, 2.5)
                elseif
                    not (stand ~= nil and stand.away(bot, leader) ~= nil) and -- (a plan that keeps it away from the monster)
                    xi.bots.stuckTurn(bot, st, target, MELEE_STOP, stand ~= nil)
                then
                    -- (2026-12-20) it did not get to the monster: another place, or straight at it
                elseif xi.bots.behindTankTurn(bot, target, MELEE_STOP, true) then
                    -- (2026-12-10) !squad position <bot> tank: at the tank's side, so the monster does not turn for it
                elseif
                    not xi.bots.thiefTurn(bot, target, leader) and
                    not (stand ~= nil and stand.melee(bot, st, leader, target)) and -- (its direction: alliance_stand.lua)
                    not xi.bots.flankTurn(bot, target, MELEE_STOP)
                then
                    BotFollow(id, target, MELEE_STOP)
                end
                -- the server only lets a character swing at (or weapon skill) something it faces
                if not BotIsMoving(id) then
                    pcall(function()
                        bot:lookAt(target:getPos())
                    end)
                end
            end

            -- a pet job in your party: its pet fights what you fight
            if petsMod then
                pcall(petsMod.fight, bot, st, target)
            end

            -- its job: the squad mates' job profile (cures, buffs, provoke, nukes ...), else a weapon skill at 100% TP
            local acted = partyPlay and partyPlay.act(bot, st, leader, target)
            if not acted and not back and hunt and hunt.weaponSkillTurn then
                hunt.weaponSkillTurn(bot, st, target)
            end
        elseif xi.bots.switchFoe(bot, st, leader, camp, target, planned or stopped, assist) then
            -- (2026-12-18, Discord koaka_koala) its monster fell and another one is on the party: straight on to that one
        else
            if st.attacking and bot:isEngaged() then
                BotAttackOff(id)
            end

            -- (2026-12-18, Discord Dragus "Mates get stuck and idle") the fight is over: a spot it took because it was stuck
            -- (campStuck) is dropped, it tries its own camp spot again
            if st.attacking and st.campSpot and st.campSpot.stuck then
                st.campSpot, st.campNear, st.campStuck = nil, nil, 0
            end

            -- (review) and the monster it was stuck with is no longer its own (an id comes back with the respawn)
            if st.attacking and st.pullHere ~= nil and st.pull == nil then
                st.pullMob, st.pullHere = nil, nil
            end

            st.attacking = nil

            -- (2026-12-11, Gambits on bot bodies A) a Summoner: its Summoner section between fights (between pulls, the
            -- chosen avatar back)
            if petsMod and petsMod.idle then
                pcall(petsMod.idle, bot, st)
            end

            -- resting with you: when you /heal, or when it is low and you have stood still for a few seconds;
            -- up again when you move off or a fight starts
            -- (alliances, 2026-12-14, the owner: "these groups that were told to stay, none of them are resting") one told to
            -- stay holds its spot as a place (st.markCamp): it rests there by the camp's rules below
            local lp = leader:getPos()
            local moved = st.lpos ~= nil and ((lp.x - st.lpos.x) ^ 2 + (lp.z - st.lpos.z) ^ 2) > 1
            st.lpos = lp
            if moved or not st.stillSince then
                st.stillSince = os.time()
            end

            -- (casters sit for MP too, and stay down until full: 2026-11-17)
            -- (2026-12-16, plans) or the plan's Defaults row "Rest between fights" for this member
            local rulesFirst, restRow = xi.bots.restRules(bot, leader)

            -- (2026-12-21) a Summoner rests by the same setting as every job; its avatar goes home first (bots_pets.lua Pets.rest)
            -- (2026-12-17, review) or it sits with its avatar (st.petKept)
            st.petKept = st.resting and st.petKept or nil

            -- (2026-12-12) the next pull waits for its HP or MP: it sits down for them, also above the lines below (a Healer MP
            -- of 90% waited for ever for one at 80%) and with an avatar out
            local awaited = camp ~= nil and not camp.paused and camp.waitIds ~= nil and camp.waitIds[id] == true

            -- (its rules cannot run while it sits: Gambits off, or an older map server) a lower % of the player's still counts
            local line = math.min((restRow or 0) > 0 and restRow or 100, xi.bots.REST_LINE)
            local hurt = bot:getHPP() < line or (bot:getMaxMP() > 0 and bot:getMPP() < line)
            local full = bot:getHPP() >= 100 and (bot:getMaxMP() == 0 or bot:getMPP() >= 100)
            local leaderRests = xi.animation and leader:getAnimation() == xi.animation.HEALING
            -- (2026-11-22, K-Andy: "when you sit down your group should also") when you /heal the bot sits with you even
            -- at full HP and MP, and gets up when you do; on its own it still only sits when it is low
            -- (2026-12-06, parity audit gap 9) !squad idlerest off (SQUAD_IDLEREST_OFF): it sits only when you /heal, as the mates
            local idleRest = leader:getCharVar('SQUAD_IDLEREST_OFF') ~= 1
            if restRow ~= nil then
                idleRest = restRow > 0
            end

            -- (2026-12-07 request matrix) not while it works on a party chat request: each cast took MP, it sat down for it,
            -- and the next cast of the request was refused while it stood up again
            local onRequest = (st.requestUntil or 0) > os.time()
            -- (2026-12-17) its rules come first (xi.bots.restRules): not while a rule of its acts or walks it in for an area
            -- spell, nor in the seconds after; and the row's own % is the line, for HP and MP (100: whenever it is not full)
            -- (2026-12-21, the owner) nor while a Blood Pact is on its way: with rest 100 the summon's MP sat it down before the pact went
            local pact = petsMod ~= nil and petsMod.pactBusy ~= nil and petsMod.pactBusy(bot)
            if rulesFirst then
                if xi.bots.isCasting(bot) or (st.mode == 'follow' and not camp and xi.bots.steppingIn(bot)) then
                    st.restAgain = os.time() + xi.bots.REST_AGAIN
                elseif bot:getAnimation() == xi.animation.HEALING then
                    st.restAgain = nil
                end

                hurt = idleRest and (bot:getHPP() < restRow or (bot:getMaxMP() > 0 and bot:getMPP() < restRow))
                if st.resting and not xi.bots.isCasting(bot) and st.mode == 'follow' and not camp and xi.bots.steppingIn(bot) then
                    st.resting = nil
                    BotHeal(id, false)
                end
            end

            local busy = pact or xi.bots.idleRestBusy(bot, leader, st, rulesFirst)
            local wantRest = not camp and not onRequest and not busy and
                (leaderRests or (idleRest and not full and hurt and os.time() - st.stillSince >= REST_STILL_S))
                and bot:checkDistance(leader) < (xi.v2.party.alliancesOn() and xi.bots.REST_NEAR or 10) -- (off: the release's 10)
            -- (2026-12-08, items like mates) a juice first when its MP is low, as a mate drinks one; it sits once the drink is down
            if
                wantRest and
                not st.resting and
                partyPlay and
                partyPlay.engineDrives(bot, leader) and
                (partyPlay.juice(bot, st) or
                    -- (2026-12-18, Discord Kupo Nut) a mate's body with no food on eats first (its food settings: bots_party.lua)
                    (partyPlay.eatBeforeRest ~= nil and partyPlay.eatBeforeRest(bot, st)))
            then
                wantRest = false
            end

            if wantRest and not st.resting then
                st.resting = true
                BotStop(id)
                -- (A) a Summoner lets its avatar go before it sits (its upkeep costs MP), as a squad Summoner does
                if petsMod and petsMod.rest then
                    pcall(petsMod.rest, bot, st, rulesFirst)
                end

                BotHeal(id, true)
            elseif st.resting and not camp and (moved or (full and not leaderRests)) then
                st.resting = nil
                BotHeal(id, false)
            end

            if (st.requestWalk or 0) > os.time() then
                -- (2026-12-14) it walks to the enemy of an ability you asked for (abilityRequest)
            elseif camp then
                -- holding camp: back to its spot, then rest there when low (the camp rest switch)
                local spot = campSpot(bot, st, camp)
                local bp = bot:getPos()
                -- (a spot keeps the camp's own height: up to 4 yalms up or down is the same slope, more is another floor)
                local dy = math.max(0, math.abs(bp.y - spot.y) - 4)
                local d2 = (bp.x - spot.x) ^ 2 + dy ^ 2 + (bp.z - spot.z) ^ 2
                if d2 > 2.5 * 2.5 and not campStuck(bot, st, d2) then
                    if st.resting then
                        st.resting = nil
                        BotHeal(id, false)
                    end

                    -- (a new plan every think made the walk restart each second: now when it stands, or every 3 s)
                    if not BotIsMoving(id) or os.time() >= (st.campMoveAt or 0) then
                        st.campMoveAt = os.time() + 3
                        BotMoveTo(id, spot.x, spot.y, spot.z)
                    end
                else
                    -- (2026-11-18, Impending Descent: at camp they never sat) they also sit when you /heal, and when a
                    -- little low (the same as away from camp); a last step towards the spot no longer keeps them up
                    local restOn = not (xi.v2.party and xi.v2.party.campRestOn) or xi.v2.party.campRestOn(leader)
                    local low = awaited or hurt -- (2026-12-17) the plan's row at camp too: one rule for the player

                    -- (2026-11-22, K-Andy) with you at camp too: full or not, it sits while you /heal
                    if
                        restOn and
                        (leaderRests or (low and not full)) and
                        not st.resting and
                        not busy and
                        (st.requestUntil or 0) <= os.time() and
                        not (partyPlay and partyPlay.eatBeforeRest ~= nil and partyPlay.eatBeforeRest(bot, st))
                    then
                        st.resting = true
                        BotStop(id)
                        -- (A) a Summoner lets its avatar go before it sits at camp too
                        if petsMod and petsMod.rest then
                            pcall(petsMod.rest, bot, st, rulesFirst)
                        end

                        BotHeal(id, true)
                    elseif st.resting and (not restOn or (full and not leaderRests)) then
                        st.resting = nil
                        BotHeal(id, false)
                    end
                end
            elseif st.resting then
                -- (sitting: it stays put)
            elseif st.mode == 'follow' and xi.alliance and xi.alliance.marks and xi.alliance.marks.turn(bot, st, leader) then
                -- (alliances) between fights a position call placed it: "stack" (alliance_marks.lua)
            elseif st.mode == 'follow' and leaderRests and bot:checkDistance(leader) >= 10 then
                -- (2026-11-30, Discord SprinklesAK) you /heal and it is too far to sit with you (it only sits within 10 yalms;
                -- the follow formation can hold it further back): it walks up to 3 yalms from you, then sits above
                if not BotIsMoving(id) or os.time() >= (st.restWalkAt or 0) then
                    st.restWalkAt = os.time() + 3
                    local bp = bot:getPos()
                    local dx, dz = bp.x - lp.x, bp.z - lp.z
                    local len = math.sqrt(dx * dx + dz * dz)
                    if len < 0.1 then
                        dx, dz, len = 1, 0, 1
                    end

                    BotMoveTo(id, lp.x + dx / len * 3, lp.y, lp.z + dz / len * 3)
                end
            elseif st.mode == 'follow' then
                -- (2026-12-06, parity audit gap 5) close up: this bot steps in for its own area spell, or another caster asked
                -- the party to gather around you for one (SQUAD_GATHER, as squad mates do)
                if xi.bots.isCasting(bot) then
                    -- (it stays put until the spell is out: an area spell lands around it where it stands)
                elseif (st.requestUntil or 0) > os.time() then
                    -- (a party chat request walks it: requestRun / requestArea)
                elseif xi.bots.steppingIn(bot) then
                    xi.bots.stepIn(bot, leader)
                else
                    -- (2026-12-06, parity audit gap 9) !squad follow close | far (SQUAD_FOLLOW 1 / 2), as the mates: 0.7x / 1.8x
                    -- (alliances, 2026-12-13) or its party's own value (!squad follow close pt2: alliance_calls.lua)
                    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
                    -- (2026-12-16, plans) or the plan's Defaults row "Follow me" (follow close | far) for this member
                    local style = (calls ~= nil and type(calls.planValue) == 'function' and calls.planValue(bot, leader, 'followdist')) or
                        (calls ~= nil and calls.value(bot, leader, 'follow')) or leader:getCharVar('SQUAD_FOLLOW')
                    local dist = (style == 1 and 2.1) or (style == 2 and 5.4) or 3
                    BotFollow(id, leader, leader:getLocalVar('SQUAD_GATHER') > os.time() and 1.5 or dist)
                end
            else
                BotStop(id)
            end

            -- between fights: cures and buffs. While resting only a real emergency (someone under 50% HP) gets it up;
            -- a buff or top-up cure used to stand it up for good, so a white mage healed once and then stood
            -- there with no MP (Impending Descent, 2026-11-17)
            -- (2026-12-17: with a plan's row its gambit engine does its cures and buffs from its seat, xi.bots.restRules; here only
            -- its rules are kept up to date, for another Rule Set chosen while it sits)
            local emergency = false
            if st.resting and rulesFirst then
                partyPlay.engineDrives(bot, leader)
            elseif st.resting then
                for _, m in pairs(bot:getParty() or {}) do
                    if m:isAlive() and m:getZoneID() == bot:getZoneID() and m:getHPP() < 50 and bot:checkDistance(m) < 20 then
                        emergency = true
                    end
                end
            end

            -- (2026-11-22) a bot that sits only to keep you company (you /heal, it is full) still does its job: before it
            -- sat with you it stood there and cured you, and it must not stop now. Once a cure has cost it MP it is no
            -- longer full, so from then on it rests for itself and only an emergency gets it up.
            if partyPlay and (not st.resting or emergency or (leaderRests and full)) then
                partyPlay.act(bot, st, leader, nil)
            end

            -- still meant to be resting but standing (a cast stood it up): sit back down once the spell is done
            -- (2026-12-18, Discord Kupo Nut "Drink with (wake)") nor while an item it uses is under way: the /heal stopped the drink
            if st.resting and not xi.bots.isCasting(bot) and not xi.bots.usingItem(bot) and os.time() >= (st.partyWait or 0)
                and xi.animation and bot:getAnimation() ~= xi.animation.HEALING and not BotIsMoving(id) then
                -- (2026-12-17: stood up by a rule that is no spell: the same few seconds)
                if rulesFirst and st.restAgain == nil then
                    st.restAgain = os.time() + xi.bots.REST_AGAIN
                elseif not busy then
                    st.restAgain = nil
                    -- (2026-12-21) an avatar called for a pact goes home before it sits again
                    if petsMod and petsMod.rest then
                        pcall(petsMod.rest, bot, st, rulesFirst)
                    end

                    BotHeal(id, true)
                end
            end
        end
    elseif st.attacking then
        if bot:isEngaged() then
            BotAttackOff(id)
        end

        st.attacking = nil
    end

    -- the leader went to another area: follow a few seconds later (as if it ran after you)
    -- (after a Home Point it first waits out [Bot]BackAt: the squad call timer)
    -- (2026-12-12) not into a battlefield nobody can enter any more: it comes when you are out
    if leader and leader:getZoneID() ~= bot:getZoneID() and st.mode == 'follow' and not xi.v2.arena.closed(leader, id) then
        st.awaySince = st.awaySince or os.time()
        if os.time() - st.awaySince >= ZONE_FOLLOW_S and xi.bots.backReady(bot, leader) then
            st.awaySince = nil
            -- (2026-12-12, Discord blitz) !squad town on: a squad mate waits outside the town, at home (squad_town.lua)
            local townWait = xi.v2.party.townWait
            if townWait and townWait(leader, bot) then
                return
            end

            -- (alliances) each on a free place of its own beside you: 17 of them arrived on one spot (pace.lua)
            -- (2026-12-15) with alliances switched off, the release's move
            if not xi.v2.party.alliancesOn() then
                local pos = leader:getPos()
                if xi.navguard then
                    xi.navguard.setPos(bot, pos.x + 1, pos.y, pos.z + 1, pos.rot, leader:getZoneID(), pos)
                else
                    bot:setPos(pos.x + 1, pos.y, pos.z + 1, pos.rot, leader:getZoneID())
                end

                return
            end

            local x, y, z = xi.v2.pace.beside(bot, leader)
            bot:setPos(x, y, z, leader:getPos().rot, leader:getZoneID())
            return -- it zones now: a new brain starts in the new area (xi.bots.onZoneIn)
        end
    else
        st.awaySince = nil
        -- (2026-12-19, review) back with its player, whatever the way: its fall and its trip are over (call_timer.lua T.arrived)
        if leader and leader:getZoneID() == bot:getZoneID() then
            pcall(xi.callTimer.arrived, leader, bot)
            -- (review) and on its owner's squad row, when it follows another player (co-op): else, once that player left a
            -- town, the owner's old fall would hold it again although it is back
            local v2 = rawget(xi, 'v2')
            local okH, ownerId = false, nil
            if type(v2) == 'table' and type(v2.member) == 'table' and type(v2.member.heldBy) == 'function' then
                okH, ownerId = pcall(v2.member.heldBy, bot)
            end

            local owner = okH and ownerId and ownerId ~= leader:getID() and GetPlayerByID(ownerId) or nil
            if owner ~= nil then
                pcall(xi.callTimer.arrived, owner, bot)
            end
        end
    end

    -- not with you: crafting / gathering / at the auction house (bots_craft.lua), out hunting (bots_hunt.lua),
    -- or its own life in town (bots_life.lua)
    if not leader and st.trip then
        -- (2026-11-21) on its way to the town gate (bots_gates.lua); it leaves for its hunting area from there
        local okTrip, r = false, nil
        if botExtras then
            okTrip, r = pcall(botExtras.tripThink, bot, st)
        end

        if not okTrip then
            if st.trip and st.trip.hunt ~= nil and st.hunt == st.trip.hunt then
                st.hunt = nil
            end

            st.trip = nil
        elseif r == 'zoning' then
            return -- a new brain starts in the new area
        end
    elseif not leader and craft and st.task then
        local r = craft.think(bot, st)
        if r == 'zoning' then
            return
        elseif r == 'home' and life and life.goHome(bot) then
            return
        end
    elseif not leader and bcnm and st.bf then
        if bcnm.think(bot, st) == 'zoning' then
            return -- a new brain starts in the battlefield's zone
        end
    elseif not leader and hunt and st.hunt then
        local r = hunt.think(bot, st)
        if r == 'zoning' then
            return -- a new brain starts in the new area
        elseif r == 'home' and quests and st.quest and quests.afterHunt(bot, st) == 'zoning' then
            return -- a quest errand is done: back to the questgiver
        elseif r == 'home' and not st.quest and life and life.goHome(bot) then
            return
        end
    elseif not leader and hunt and st.errand and hunt.resume then
        -- (2026-12-03) back from a market errand in the middle of a hunt: back to that hunt (bots_hunt.lua)
        local okR, r = pcall(hunt.resume, bot, st)
        if not okR then
            st.errand = nil
            print('[bots] back to the hunt failed: ' .. tostring(r))
        elseif r == 'zoning' then
            return
        end
    elseif not leader and quests and st.quest then
        if quests.think(bot, st) == 'zoning' then
            return
        end
    elseif not leader and life then
        -- (2026-12-03, Capt. Destro) left in a battlefield area without a run of its own (bots_bcnm.lua BF.stray):
        -- home it goes, instead of sitting in the arena of the next fight there
        if not st.goHome and bcnm and bcnm.stray then
            local okStray, stray = pcall(bcnm.stray, bot, st)
            if okStray and stray == true then
                if not st.strayNoted then -- (once: a bot with no way home would say it at every turn)
                    st.strayNoted = true
                    print(string.format('[bots] %s stood in a battlefield area without a run: going home', bot:getName()))
                end

                st.goHome = true
            end
        end

        if st.goHome then
            st.goHome = nil
            if life.goHome(bot) then
                return
            end
        end

        -- now and then: time to go out and get some exp
        local t = os.time()
        st.huntCheck = st.huntCheck or (t + math.random(5, 40))
        if t >= st.huntCheck and not bot:isEngaged() then
            st.huntCheck = t + math.random(HUNT_CHECK[1], HUNT_CHECK[2])
            -- new gear now and then (a level up, a job change, or a while since it last looked; bots_gear.lua)
            if gear then
                local okGear, bought = pcall(gear.check, bot)
                if okGear and bought then
                    diary(bot, 'bought some new gear at the ah')
                end
            end

            -- a Summoner (spells from scrolls on): an avatar fight for a pact it doesn't have yet (bots_pets.lua)
            if petsMod and petsMod.avatarFights then
                local okF, won = pcall(petsMod.avatarFights, bot)
                if okF and won then
                    diary(bot, 'won the pact with ' .. won .. '!', true)
                end
            end

            -- a Puppetmaster: automaton attachments it doesn't own yet (bots_pets.lua)
            if petsMod and petsMod.buyAttachments then
                local okA, n = pcall(petsMod.buyAttachments, bot)
                if okA and n and n > 0 then
                    diary(bot, 'bought new attachments for its automaton')
                end
            end

            -- (spells from scrolls) and the spell scrolls it is missing, when it can spare the gil (bots_party.lua)
            if partyPlay and partyPlay.buyScrolls then
                local okS, n = pcall(partyPlay.buyScrolls, bot)
                if okS and n and n > 0 then
                    diary(bot, n > 1 and 'bought a couple of spell scrolls' or 'bought a spell scroll')
                end
            end

            -- its jobs first: subjob quest at 18, levelling the subjob, back to the main job, advanced job quests (bots_jobs.lua)
            local jobPlan = jobs and jobs.next(bot)
            if jobPlan == 'backtomain' then
                jobs.backToMain(bot)
                if gear then
                    pcall(gear.check, bot, true) -- (its own gear back on, and what it needs now)
                end
            elseif jobPlan == 'limitbreak' and quests and math.random() < 0.4 then
                if quests.startSpecial(bot, st, 'a limit break quest', function(b) jobs.limitBreak(b) end) == 'zoning' then
                    return
                end
            elseif jobPlan == 'subquest' and quests and math.random() < 0.6 then
                if quests.startSpecial(bot, st, 'the subjob quest', function(b) jobs.unlockSub(b) end) == 'zoning' then
                    return
                end
            elseif jobPlan == 'levelsub' and hunt and math.random() < 0.5 and not (hunt.warmingUp and hunt.warmingUp()) then
                jobs.startLevelling(bot)
                if gear then
                    pcall(gear.check, bot, true) -- (gear for the job it now plays)
                end
                if hunt.start(bot, st) then
                    return
                end
            elseif jobPlan == 'jobquest' and quests and math.random() < 0.25 then
                local style = craft and craft.styleName(bot) or 'allround'
                if quests.startSpecial(bot, st, 'a job quest', function(b) jobs.unlockAdvanced(b, style); if gear then pcall(gear.check, b, true) end end) == 'zoning' then
                    return
                end
            end

            -- what next? its personality decides (bots_craft.lua); without it: hunting now and then
            -- (a bot seeking a party does its own things meanwhile: the party that forms invites it, bots_hunt.lua)
            local plan = st.quest and 'busy' or (craft and craft.choose(bot)) or ((hunt and hunt.wantsToHunt(bot)) and 'hunt' or 'town')
            if plan == 'busy' then
                plan = 'town'
            end
            -- (a subjob being levelled: mostly hunting)
            if jobs and bot:getCharVar('[Bot]Main') ~= 0 and math.random() < 0.7 then
                plan = 'hunt'
            end
            -- (2026-12-05) the first 5 minutes after the server came up: shops, crafting, gathering, fishing; no
            -- hunting yet (bots_hunt.lua warmingUp)
            if plan == 'hunt' and hunt and hunt.warmingUp and hunt.warmingUp() then
                plan = 'town'
            end
            -- (2026-12-11) what it
            -- does next, and the personality behind it
            pcall(function()
                print(string.format('[bots] %s (Lv%d %s, %s, goal: %s) chooses what to do next: %s', bot:getName(),
                    bot:getMainLvl(), DIARY_JOBS[bot:getMainJob()] or '?', craft and craft.styleName and craft.styleName(bot) or '?',
                    craft and craft.goalName and craft.goalName(bot) or '?', plan))
            end)
            if plan == 'hunt' and hunt then
                -- (2026-12-04) from level 10 it also looks for a party (more and more with its level); it hunts
                -- alone meanwhile, never idle in town, and a party that forms invites it from where it is
                if hunt.lookForParty then
                    hunt.lookForParty(bot, st)
                end

                -- (2026-12-17) every zone for its level holds
                -- its parties (bots_hunt.lua H.bandFull): its own things instead, a quest or mission trip included
                if hunt.noRoom and hunt.noRoom(bot, st) then
                    local other = 'quest'
                    if hunt.farmPick and hunt.farmPick(bot) then
                        other = 'farm'
                    end

                    for _ = 1, other == 'farm' and 0 or 6 do
                        local p = craft and craft.choose(bot) or 'quest'
                        if p ~= 'hunt' then
                            other = p
                            break
                        end
                    end

                    print(string.format('[bots] %s (Lv%d) finds no room for a party: it goes to %s', bot:getName(),
                        bot:getMainLvl(), other))
                    plan = other
                end

                -- (2026-12-11) from Lv15, seeking a party: something else meanwhile (no quest: a quest keeps a party
                -- from taking it); (2026-12-17) farming easy prey is one of those things (hunt.farm)
                if hunt.soloBlocked and hunt.soloBlocked(bot, st) then
                    local other = 'town'
                    if hunt.farmPick and hunt.farmPick(bot) then
                        other = 'farm'
                    end

                    for _ = 1, other == 'farm' and 0 or 4 do
                        local p = craft and craft.choose(bot) or 'town'
                        if p ~= 'hunt' and p ~= 'quest' then
                            other = p
                            break
                        end
                    end

                    print(string.format('[bots] %s (Lv%d) seeks a party and does not hunt alone meanwhile: %s', bot:getName(),
                        bot:getMainLvl(), other == 'town' and 'it stays in town' or ('it goes to ' .. other)))
                    plan = other
                end
            end

            if plan == 'hunt' and hunt then
                if hunt.start(bot, st) then
                    return -- it zones to its hunting area
                end
            elseif plan == 'farm' and hunt and hunt.farm then
                if hunt.farm(bot, st) then
                    return -- it zones to its farming area
                end
            elseif plan == 'quest' then
                local r = quests and quests.start(bot, st, craft and craft.goalName(bot) == 'rank')
                if r == 'zoning' then
                    return
                end
            elseif plan ~= 'town' and craft then
                local r = craft.start(bot, st, plan)
                if r == 'zoning' then
                    return
                end

                if r and life.leaveTown then
                    life.leaveTown(bot, st) -- (stops resting, frees its town spot)
                end
            end
        end

        if not st.hunt and not st.task and not st.quest and life.idle(bot, st) == 'zoning' then
            return -- a new brain starts in the new area
        end
    end

    schedule(bot, token)
end

-----------------------------------
-- callbacks from bots.cpp
-----------------------------------
local loginCount = 0

-- a new brain (after a login or a zone change: the old character object and its timers are gone)
local function startBrain(bot, delay, hello)
    wrapLeaveParty()
    loginCount = loginCount + 1
    local token = loginCount
    local st = state[bot:getID()] or { mode = 'follow' }
    st.token, st.attacking, st.awaySince = token, nil, nil
    st.thoughtAt = os.time()
    -- (2026-12-12) what you had asked it for went with the old object's timers: it counted as busy for three minutes
    st.requestBusy, st.requestNext, st.requestUntil = nil, nil, nil
    st.requestWalk, st.requestWalker = nil, nil
    xi.v2.requests.drop(bot:getID())
    state[bot:getID()] = st
    if botExtras then
        pcall(botExtras.onBrain, bot, st) -- (2026-11-21: after a restart its diary is filled from its life story)
    end

    bot:timer(delay, function(b)
        if hello and math.random() < 0.5 then
            chat(b, 0, ({ 'o/', 'hi all', 'hello', 'back :)' })[math.random(1, 4)])
        end

        think(b, token)
    end)
end

-- (2026-12-12) a brain is a chain of timers on its character, and the game clears those when a battlefield puts the character out
-- (battlefield.cpp RemoveEntity: won, lost, time up): the mate stood where it was, or lay there, until it was called again. A bot
-- that is online and has had no turn for BRAIN_LOST_S starts again. Two at once cannot run (the token). If it stops again soon
-- after (an error in its turn), the next try waits BRAIN_AGAIN_S.
xi.bots.BRAIN_LOST_S, xi.bots.BRAIN_AGAIN_S = 6, 60
xi.bots.wakeStopped = function()
    local now = os.time()
    for id, st in pairs(state) do
        local quiet = st.thoughtAt and now - st.thoughtAt or 0
        local again = st.wokenAt ~= nil and now - st.wokenAt < xi.bots.BRAIN_AGAIN_S
        if quiet >= xi.bots.BRAIN_LOST_S and not again and BotIsOnline and BotIsOnline(id) then
            local bot = GetPlayerByID(id)
            if bot then
                st.wokenAt = now
                print(string.format('[bots] %s had no turn for %d s: started again', bot:getName(), quiet))
                startBrain(bot, 500, false)
            end
        end
    end
end

xi.bots.onLogin = function(bot)
    state[bot:getID()] = { mode = 'follow' }

    -- the first time: the starting gear a new character gets (race gear, job weapon, nation map and ring)
    if bot:getCharVar('[Bot]Started') == 0 then
        bot:setCharVar('[Bot]Started', 1)
        local ok, err = pcall(xi.player.charCreate, bot)
        if not ok then
            print('[bots] starting gear for ' .. bot:getName() .. ' failed: ' .. tostring(err))
        end
    end

    if craft then
        pcall(craft.personality, bot) -- its personality (and starting gil) on its first day
    end

    -- (2026-12-27) a free bot on an optional job whose switch is off goes onto its best job of the era; a character a
    -- player holds (a squad mate's body, a bot they enlisted) is its owner's business: xi.v2.member is asked
    if jobs and jobs.leaveClosedJob then
        local okH, holder = pcall(xi.v2.member.heldBy, bot)
        if okH and holder == nil then
            pcall(jobs.leaveClosedJob, bot)
        end
    end

    if jobs and jobs.fixSub then
        pcall(jobs.fixSub, bot) -- (never WHM/WHM: older versions could leave a bot like that)
    end

    if growth and growth.headStart then
        local ok, err = pcall(growth.headStart, bot) -- (once: the history of a server that has run for months)
        if not ok then
            print('[bots] head start for ' .. bot:getName() .. ' failed: ' .. tostring(err))
        end
    end

    if linkshells then
        pcall(linkshells.onLogin, bot) -- it may join a linkshell
        if linkshells.onBotLogin then
            pcall(linkshells.onBotLogin, bot) -- (and say hi in it, if you are on)
        end
    end

    -- (2026-12-19) a pearl a player gave it: on again (bots_given_ls.lua)
    if given then
        local okG, errG = pcall(given.onLogin, bot)
        if not okG then
            print('[bots] given linkpearl at log in: ' .. tostring(errG))
        end
    end

    if growth then
        local ok, err = pcall(growth.catchUp, bot) -- what it did while you were away
        if not ok then
            print('[bots] catching up ' .. bot:getName() .. ' failed: ' .. tostring(err))
        end
    end

    if gear then
        pcall(gear.equipOwned, bot) -- (after a job change the server may have taken pieces off)
    end

    if craft and craft.collectSales then
        pcall(craft.collectSales, bot) -- (what sold while it was away)
    end

    if friends then
        pcall(friends.onLogin, bot) -- (a friend of yours may say hi)
    end

    startBrain(bot, 3000, true)
end

xi.bots.onZoneIn = function(bot)
    startBrain(bot, 1500, false)
end

-- once a second while you play (bots.cpp): the roster and the log in / log out schedule
-- real players who logged in (for linkshell chat and invites); declared here, before xi.bots.onTick uses it
local realPlayers = {}

-- How fast the bots run (bots.cpp moves them itself). RUN_SPEED is yalms per second at normal speed. To check it
-- against you: while you run in a straight line, the map log gets "[bots] your run speed: ..." every 30 seconds.
-- 5.0, not 4.0: your game draws another player running at 5 yalms a second (speed 50). A bot that really covers
-- only 4 reaches each spot late, so its figure ran, waited, ran, waited - the stop-start look. (The log line
-- below reads about 10% high: it counts a 'second' that is really 1.0-1.2 s. Your 5.3-5.7 is a true 5.0.)
local RUN_SPEED = 5.0
local runSpeedSet = false
local runCheck = {}

local function measureRunSpeed(player)
    local id = player:getID()
    local r = runCheck[id] or { dist = 0, secs = 0, logAt = os.time() + 30 }
    runCheck[id] = r
    local pos = player:getPos()
    if r.last and r.lastZone == player:getZoneID() then
        local d = math.sqrt((pos.x - r.last.x) ^ 2 + (pos.z - r.last.z) ^ 2)
        if d > 1.5 and d < 15 and player:getSpeed() == 50 then -- (running, normal speed, not zoning or warping)
            r.dist, r.secs = r.dist + d, r.secs + 1
        end
    end

    r.last, r.lastZone = pos, player:getZoneID()
    if os.time() >= r.logAt then
        r.logAt = os.time() + 30
        if r.secs >= 5 then
            print(string.format('[bots] your run speed: %.2f yalms/s over %d s (bots run at %.2f)', r.dist / r.secs, r.secs, RUN_SPEED))
        end

        r.dist, r.secs = 0, 0
    end
end

xi.bots.onTick = function()
    if not runSpeedSet and BotSetRunSpeed then
        runSpeedSet = true
        pcall(BotSetRunSpeed, RUN_SPEED)
    end

    local okWake, whyWake = pcall(xi.bots.wakeStopped)
    if not okWake then
        print('[bots] wake: ' .. tostring(whyWake))
    end

    if xi.callTimer.realistic() ~= nil then
        xi.botTravel.sweep()
    end

    for id in pairs(realPlayers) do
        local p = GetPlayerByID(id)
        if p then
            pcall(measureRunSpeed, p)
        end
    end

    if talk then
        talk.tick()
    end

    if friends then
        local list = {}
        for id in pairs(realPlayers) do
            local p = GetPlayerByID(id)
            if p then
                list[#list + 1] = p
            end
        end

        local okF, errF = pcall(friends.tick, list)
        if not okF then
            print('[bots] friends: ' .. tostring(errF))
        end
    end

    if linkshells then
        local list = {}
        for id in pairs(realPlayers) do
            local p = GetPlayerByID(id)
            if p then
                list[#list + 1] = p
            else
                realPlayers[id] = nil
            end
        end

        pcall(linkshells.tick, list)
    end

    -- (2026-12-19) the linkshells players gave bots pearls of (bots_given_ls.lua)
    if given then
        local list = {}
        for id in pairs(realPlayers) do
            local p = GetPlayerByID(id)
            if p then
                list[#list + 1] = p
            end
        end

        local okG, errG = pcall(given.tick, list)
        if not okG then
            print('[bots] given linkpearls: ' .. tostring(errG))
        end
    end

    if tele then
        local list = {}
        for pid in pairs(realPlayers) do
            local p = GetPlayerByID(pid)
            if p then
                list[#list + 1] = p
            end
        end

        local okTele, errTele = pcall(tele.tick, list)
        if not okTele then
            print('[bots] tele: ' .. tostring(errTele))
        end
    end

    if life then
        life.tick()
        if hunt and life.online then
            hunt.tick(life.online)
        end

        if bcnm and life.online then
            pcall(bcnm.tick, life.online)
        end

        if invites then
            local list = {}
            for pid in pairs(realPlayers) do
                local p = GetPlayerByID(pid)
                if p then
                    list[#list + 1] = p
                end
            end

            local ok, err = pcall(invites.tick, list)
            if not ok then
                print('[bots] invites: ' .. tostring(err))
            end
        end
    end

    -- (alliances) the alliance state's second: kill orders, members that came out or left. Nothing for a player without one
    if xi.alliance and xi.alliance.tick then
        local list = {}
        for pid in pairs(realPlayers) do
            local p = GetPlayerByID(pid)
            if p then
                list[#list + 1] = p
            end
        end

        local okA, errA = pcall(xi.alliance.tick, nil, list)
        if not okA then
            print(string.format('[bots] alliance: %s', tostring(errA)))
        end
    end

    -- (alliances) and its members: each in the party it is lined up for (alliance_form.lua; nothing without an alliance)
    if xi.alliance and type(xi.alliance.form) == 'table' then
        xi.alliance.form.tick(os.time())
    end

    -- (2026-12-19) the bots of each player's party, kept over a log out (bots_party_keep.lua). After the alliance's pass:
    -- its restore takes its own pt1 first
    local keep = rawget(xi.bots, 'partyKeep')
    if type(keep) == 'table' and type(keep.tick) == 'function' then
        local list = {}
        for pid in pairs(realPlayers) do
            local p = GetPlayerByID(pid)
            if p then
                list[#list + 1] = p
            end
        end

        keep.tick(list, os.time())
    end
end

-- online bots in an area (crowds.lua makes room for them)
xi.bots.countInZone = function(zoneId)
    return life and life.countInZone(zoneId) or 0
end

-- what a bot knows about itself (for conversations)
local RACE_NAMES = { 'hume', 'hume', 'elvaan', 'elvaan', 'tarutaru', 'tarutaru', 'mithra', 'galka' }
local NATION_NAMES = { [0] = "San d'Oria", [1] = 'Bastok', [2] = 'Windurst' }
local JOB_NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }

local function facts(bot)
    local st = state[bot:getID()] or {}
    local f = { level = bot:getMainLvl(), job = JOB_NAMES[bot:getMainJob()] or 'WAR', gil = bot:getGil() }
    pcall(function()
        f.race = RACE_NAMES[bot:getRace()]
        f.nation = NATION_NAMES[bot:getNation()]
        local zone = bot:getZone()
        f.zone = zone and zone:getName():gsub('_', ' ') or nil
    end)
    local doing = (bcnm and bcnm.describe(st)) or (quests and quests.describe(st)) or (craft and craft.describe(st)) or (st.hunt and 'hunting monsters') or (st.seek and 'looking for a party') or (st.life and 'hanging around town') or nil
    if realLeader(bot) then
        doing = 'in a party with ' .. realLeader(bot):getName()
        f.party = realLeader(bot):getName()
    end

    f.doing = (doing or 'hanging around') .. (f.zone and (' in ' .. f.zone) or '')
    f.busy = (st.hunt or st.quest or st.task) and true or false
    if linkshells then
        f.ls = linkshells.of(bot)
        f.lsKind = linkshells.kindOf and linkshells.kindOf(bot) or nil
    end

    -- (2026-12-19) the linkshell a player gave it a pearl of
    if given then
        local okN, gname = pcall(given.nameOf, bot)
        if okN and type(gname) == 'string' and gname ~= '' then
            f.ls = f.ls and (f.ls .. ', and also ' .. gname) or gname
        end
    end
    if craft then
        pcall(function()
            local style, craftName, helm, craftLvl, goal = craft.styleName(bot)
            f.style, f.craft, f.craftLevel, f.goal, f.helm = style, craftName, craftLvl, goal, helm
        end)
    end

    if quests then
        pcall(function()
            f.rank, f.quests = quests.summary(bot)
            f.story = quests.story and quests.story(bot) or nil
            f.friend = bot:getCharVar('[Bot]Friend') == 1 or nil
            f.gear = gear and gear.describe(bot) or nil
        end)
    end

    -- its recent days, the people it knows, what goes around the server (bots_chat_ai.py: livelier chat)
    pcall(function()
        local ev = {}
        for _, e in ipairs(st.events or {}) do
            ev[#ev + 1] = e.text
        end

        if #ev > 0 then
            f.recent = table.concat(ev, ' | ')
        end

        if st.lastParty then
            f.lastParty = st.lastParty
        end

        if linkshells and linkshells.slotOf and linkshells.onlineMembers then
            local i = linkshells.slotOf(bot)
            if i then
                local mates = {}
                for _, m in ipairs(linkshells.onlineMembers(i)) do
                    if m:getID() ~= bot:getID() and #mates < 3 then
                        mates[#mates + 1] = m:getName()
                    end
                end

                if #mates > 0 then
                    f.lsMates = table.concat(mates, ', ')
                end
            end
        end

        if growth and growth.news then
            local heard = {}
            for _, line in ipairs(growth.news(15)) do
                if not line:find(bot:getName(), 1, true) then
                    heard[#heard + 1] = (line:gsub(' while you were away', ''))
                end
            end

            local pickN = {}
            for _ = 1, math.min(2, #heard) do
                pickN[#pickN + 1] = table.remove(heard, math.random(1, #heard))
            end

            if #pickN > 0 then
                f.gossip = table.concat(pickN, ' | ')
            end
        end
    end)

    -- its personality from the dialogue pack (the AI helper uses it too)
    if dialogue then
        pcall(function()
            local p = dialogue.persona(bot)
            if p then
                f.persona = p.id
            end
        end)
    end

    return f
end

if talk then
    talk.setup(facts)
end

if linkshells then
    linkshells.setup(talk, tele)
    -- it brings a pearl, or is on an errand of its own (bot_travel.lua travel.go): whatever picks idle bots leaves it alone
    xi.bots.deliveringPearl = function(id)
        local errands = rawget(xi, 'botTravel')
        return linkshells.delivering(id) or (errands ~= nil and errands.onErrand(id))
    end
end

if dialogue then
    dialogue.setup({ facts = facts })
end

if given then
    given.setup({ linkshells = linkshells, dialogue = dialogue, talk = talk, friends = friends })
end

-- (2026-12-14, the owner: leaving ends positions, as it ends the alliance) at a player's log in its members follow it
-- again: told to stay, the spot is forgotten, and an attack order ends. Quietly. (After a server restart nothing of it is
-- left anyway: this state is kept in memory only.) Members are known by the player they last played with (st.withName)
xi.bots.endPlaces = function(player)
    local name = player:getName()
    for id, st in pairs(state) do
        if st.withName == name then
            st.mode, st.order, st.stopped = 'follow', nil, nil
            local member = GetPlayerByID(id)
            if member ~= nil then
                member:setLocalVar('SQUAD_ORDER_TARGET', 0)
            end
        end
    end
end

-- (realPlayers, the real players who logged in, is declared before xi.bots.onTick, which uses it)
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if not (BotIsBot and BotIsBot(player:getID())) then
        realPlayers[player:getID()] = true
        -- (2026-12-15: only with alliances switched on; off, a bot told "stay" stays, as in the release)
        if not zoning and xi.v2.party.alliancesOn() then
            pcall(xi.bots.endPlaces, player)
        end

        if not zoning and linkshells and linkshells.onPlayerLogin then
            pcall(linkshells.onPlayerLogin, player) -- (your linkshell says hi)
        end

        if not zoning and given then
            pcall(given.onPlayerLogin, player) -- (2026-12-19: and the bots on a linkshell of yours)
        end

        if not zoning and friends then
            pcall(friends.onPlayerLogin, player) -- (a bot friend online may say hi)
        end
    end

    return result
end)

-- a bot is about to log out (bots_life.lua): it may say bye in its linkshell
xi.bots.beforeLogout = function(id)
    local bot = GetPlayerByID(id)
    if bot and linkshells and linkshells.onBotLogout then
        pcall(linkshells.onBotLogout, bot)
    end

    if bot and given then
        pcall(given.onBotLogout, bot) -- (2026-12-19: and on a linkshell a player gave it a pearl of)
    end
end

xi.bots.lsName = function(bot)
    return linkshells and linkshells.of(bot) or nil
end

-- you shouted or yelled (bots.cpp): a bot white mage may answer a teleport request (bots_tele.lua)
xi.bots.playerShout = function(player, text)
    if tele and not BotIsBot(player:getID()) then
        realPlayers[player:getID()] = true
        local ok, err = pcall(tele.playerShout, player, text or '')
        if not ok then
            print('[bots] tele: ' .. tostring(err))
        end
    end
end

-- you talked in linkshell chat (bots.cpp)
xi.bots.lsChat = function(player, text)
    if linkshells and not BotIsBot(player:getID()) then
        realPlayers[player:getID()] = true
        linkshells.onPlayerChat(player, text or '')
    end

    -- (2026-11-22) your squad mates on the linkshell hear it too (squad_shell.lua)
    if not BotIsBot(player:getID()) and type(xi.v2.party) == 'table' and type(xi.v2.party.shell) == 'table' then
        local okShell, err = pcall(xi.v2.party.shell.onPlayerChat, player, text or '')
        if not okShell then
            print('[squad] linkshell chat: ' .. tostring(err))
        end
    end
end

-- (2026-12-19) you talked in linkshell chat, and on which linkshell (bots.cpp, the rebuilt map server: t = { text, ls = id,
-- slot = 1 or 2 }). Each listener hears only its own linkshell: the bot linkshell you joined (bots_ls.lua), a linkshell
-- you gave bots pearls of (bots_given_ls.lua), and your squad on your linkshell (squad_shell.lua).
xi.bots.lsChatOn = function(player, t)
    if type(t) ~= 'table' or BotIsBot(player:getID()) then
        return
    end

    local text, ls = t.text or '', tonumber(t.ls) or 0
    realPlayers[player:getID()] = true
    if linkshells then
        local mine = type(linkshells.playerShellId) == 'function' and linkshells.playerShellId(player) or 0
        if ls == 0 or mine == 0 or mine == ls then
            local okL, errL = pcall(linkshells.onPlayerChat, player, text)
            if not okL then
                print('[bots] linkshell chat: ' .. tostring(errL))
            end
        end
    end

    if given then
        local okG, errG = pcall(given.onPlayerChat, player, text, ls)
        if not okG then
            print('[bots] linkshell chat (given pearls): ' .. tostring(errG))
        end
    end

    if type(xi.v2.party) == 'table' and type(xi.v2.party.shell) == 'table' then
        local sh = xi.v2.party.shell
        local okShell, err = pcall(function()
            if type(sh.heardOn) == 'function' and not sh.heardOn(player, ls) then
                return
            end

            sh.onPlayerChat(player, text)
        end)
        if not okShell then
            print('[squad] linkshell chat: ' .. tostring(err))
        end
    end
end

-- (2026-12-19) a bot says a line on a linkshell, on the slot that holds it: ls = a linkshell id, or nil for its own bot
-- linkshell (bots_chat.lua, bots_dialogue.lua, bots_ls.lua, squad_shell.lua)
xi.bots.lsSay = function(botId, ls, text)
    if given then
        local ok, said = pcall(given.say, botId, ls, text)
        return ok and said == true
    end

    if ls == nil and BotChat then
        BotChat(botId, 5, text)
        BotChat(botId, 27, text)
        return true
    end

    return false
end

-- (2026-12-19) a squad mate's body said this on a linkshell (squad_shell.lua): a bot there may answer it
xi.bots.lsOverheard = function(botId, ls, text)
    if given then
        pcall(given.overheard, botId, ls, text)
    end
end

-- you sent a bot a /tell (bots.cpp)
-- "do u want a party?" in a tell: the bot joins you instead of waiting for an invite. An invite cannot be
-- used for this - the client cannot target anyone in another area, and the server refuses an invite when you
-- are already in a party (you and Kurami normally are) - so the tell itself does the work. It joins, then the
-- follow brain sends it to you a few seconds later.
local function partyAsk(text)
    local lower = string.lower(text or '')
    local mentions = lower:find('party', 1, true)
        or lower:find('%f[%a]pt%f[%A]')
        or lower:find('invite', 1, true)
        or lower:find('%f[%a]inv%f[%A]')

    if not mentions then
        return false
    end

    return lower:find('?', 1, true) ~= nil
        or lower:find('want', 1, true) ~= nil
        or lower:find('need', 1, true) ~= nil
        or lower:find('join', 1, true) ~= nil
        or lower:find('invite', 1, true) ~= nil
end

-- (2026-12-16, plans) [bot id] = the number of its last join: a join's retries stop when a newer one starts or the join is
-- cancelled (xi.bots.cancelJoin: the player took it out of the plan, sent it home, changed areas or logged out)
local joinTicket = {}
-- (2026-12-16, plans, review) [bot id] = { ticket, player id, at }: a join that runs now (xi.bots.joinPending). Its retries
-- run on the bot: a bot gone from the world ends it, and one older than joinLiveSecs seconds is over whatever happened
local joinLive = {}
local joinLiveSecs = 30

-- (2026-12-16, plans, review) how a join ended, for the plan's line-up (alliance_form.lua F.joinEnded, by the player's id):
-- joined, or why not
local function joinEnded(id, playerId, ok, why)
    joinLive[id] = nil
    local alliance = rawget(xi, 'alliance')
    local form = type(alliance) == 'table' and rawget(alliance, 'form') or nil
    if type(form) == 'table' and type(form.joinEnded) == 'function' then
        pcall(form.joinEnded, id, playerId, ok, why)
    end
end

xi.bots.joinEnded = joinEnded

-- is a join of this bot on its way now (the plan's row: coming)? Its join's number is the live one, the bot is in the world
-- and it began less than joinLiveSecs seconds ago; or the Friends tab's Invite still waits to make it (bots_friends.lua)
xi.bots.joinPending = function(id)
    local live = joinLive[id]
    local bot = BotIsOnline(id) and GetPlayerByID(id) or nil
    if bot == nil then
        return false
    elseif
        live ~= nil and
        live.ticket == joinTicket[id] and
        GetSystemTime() - live.at < joinLiveSecs
    then
        return true
    end

    local okF, waiting = false, false
    if friendsOk and friends and type(friends.joinWaiting) == 'function' then
        okF, waiting = pcall(friends.joinWaiting, id)
    end

    return okF and waiting == true
end

-- after (optional, bots_friends.lua F.invite): called once it joined, with true when this join told the player how long
-- it travels (call_timer.lua T.tellOnWay), so the caller says its own words only when that line was not said. (review)
-- Such a join is the player's own call: it is told even when the same trip was told a moment ago (a re-invite after a
-- kick), never left out as a second path
local function joinAskedParty(bot, from, after)
    local id = bot:getID()
    local player = GetPlayerByName(from)
    local ticket = (joinTicket[id] or 0) + 1
    joinTicket[id] = ticket

    if not player then
        return false
    end

    local playerId = player:getID()
    joinLive[id] = { ticket = ticket, player = playerId, at = GetSystemTime() }
    local party = player:getParty() or {}
    local withTrusts = 0
    local okTrusts, total = pcall(function()
        return #player:getPartyWithTrusts()
    end)

    if okTrusts and type(total) == 'number' then
        withTrusts = math.max(0, total - #party)
    end

    -- (squad mates take party places too; since 2026-11-11 a bot can join while they are out)
    if #party + withTrusts >= 6 then
        BotTell(id, from, 'your party is full, sorry')
        joinEnded(id, playerId, false, 'your party was full')
        return true
    end

    local refused = xi.callTimer.refusal(player, id, bot:getZoneID())
    if refused ~= nil then
        BotTell(id, from, 'sorry, I can\'t get to you from here')
        tell(player, string.format('%s %s', bot:getName(), refused))
        joinEnded(id, playerId, false, 'no way to you')
        return true
    end

    local function joined()
        local toldWay = false
        local st = state[id] or { mode = 'follow' }
        st.mode, st.awaySince, st.attacking = 'follow', nil, nil
        st.hunt, st.bf, st.task, st.errand = nil, nil, nil, nil
        state[id] = st

        local leader = GetPlayerByName(from)
        if leader then
            if bot:getPartyLeader() and bot:getPartyLeader():getID() == id then
                BotMakeLeader(id, from)
            end
            BotFollow(id, leader, 3)
            -- (2026-12-19, the owner's call/death timer decisions, Q4) in the field, from another area it travels: it comes
            -- after the call/death timer (its [Bot]BackAt, the zone follow); in your area it walks over, in a town it comes
            -- at once
            -- (2026-12-20) you are told how long, once per call (an invite that logged it in told you already), and it
            -- says so in your party instead of its answer by tell (call_timer.lua T.tellOnWay)
            local okA, how, why = pcall(xi.callTimer.arrive, leader, id, bot:getZoneID(), true)
            if okA and how == 'refused' then -- (the way closed since it was asked: you entered a battlefield)
                tell(leader, string.format('%s %s', bot:getName(), why))
                toldWay = true
            elseif okA and how ~= nil then
                local okT, toldNow = pcall(xi.callTimer.tellOnWay, leader, id, bot:getName(),
                    { prefix = '[Bots] ', verb = 'joins your party and is on the way', again = after ~= nil })
                toldWay = okT and toldNow == true
            end
        end

        if not xi.callTimer.saysOnWay(id) then
            BotTell(id, from, ({ 'ok, joining you - on my way', 'sure! coming to you', 'yes! otw' })[math.random(1, 3)])
        end

        if after ~= nil then
            pcall(after, toldWay)
        end
    end

    -- (plans) the player that left the area or logged out meanwhile is not joined any more
    local zone = plansOn(player) and player:getZoneID() or nil
    local function tryJoin(attempt)
        local still = GetPlayerByID(playerId)
        if joinTicket[id] ~= ticket then
            return -- (cancelled by the player, or a newer join: nothing to say)
        elseif zone ~= nil and (still == nil or still:getZoneID() ~= zone) then
            joinEnded(id, playerId, false, 'you left the area')
            return
        end

        if BotJoinParty(id, playerId) then
            joined()
            joinEnded(id, playerId, true)
            return
        end

        -- the leave, or a party update, can still be in flight: try again before giving up
        if attempt < 3 then
            bot:timer(1200, function()
                tryJoin(attempt + 1)
            end)
            return
        end

        BotTell(id, from, 'could not join you, sorry')
        joinEnded(id, playerId, false, 'it could not join')
    end

    -- (2026-12-05 play test: Yotri never joined) any party that is not yours, also one where it is the last member left
    -- (its bot party's other members went to you first): getPartySize says 1 for that and for no party at all
    local lead = bot:getPartyLeader()
    local yours = player:getPartyLeader()
    local yoursId = yours ~= nil and yours:getID() or playerId
    if lead ~= nil and lead:getID() ~= yoursId then
        -- it is in its own bot party: leaving is a packet, so join a moment after it lands
        BotLeaveParty(id)
        bot:timer(1800, function()
            tryJoin(1)
        end)
        return true
    end

    tryJoin(1)
    return true
end

-- (2026-12-19, the owner's decision: quitting or reloading keeps your bots, with no wait) bots_party_keep.lua: a bot of the
-- player's party before his log out joins it again. The join of joinAskedParty, without its tell (the player gets one
-- line) and without anything a call charges: no call/death timer is stamped for it. A newer join of its own ends an
-- older one's retries. -> true when it is in the party
xi.bots.joinBack = function(id, player)
    local playerId = player:getID()
    joinTicket[id] = (joinTicket[id] or 0) + 1
    if not BotJoinParty(id, playerId) then
        return false
    end

    local st = state[id] or { mode = 'follow' }
    st.mode, st.awaySince, st.attacking = 'follow', nil, nil
    st.hunt, st.bf, st.task, st.errand = nil, nil, nil, nil
    state[id] = st
    local bot = GetPlayerByID(id)
    local lead = bot ~= nil and bot:getPartyLeader() or nil
    if lead ~= nil and lead:getID() == id then
        BotMakeLeader(id, player:getName())
    end

    BotFollow(id, player, 3)
    joinEnded(id, playerId, true)
    return true
end

if tele then
    tele.setup(state, { join = joinAskedParty })
end

if friends then
    friends.setup({ state = state, join = joinAskedParty, dialogue = dialogue, linkshells = linkshells, life = life })
    -- (2026-12-16) the Squads menu's Friends tab (squad.lua sends its cap word friends1 when this is here), and the
    -- friend request of a released squadmate (squad_recruits.lua)
    xi.bots.friendsPanel = friends.panel
    xi.bots.askToBeFriends = friends.askToBeFriends
    xi.bots.isFriend = friends.isFriend
    -- (2026-12-16, plans) the Friends tab's switches line after !botloot (bots_live_loot.lua)
    xi.bots.friendSettings = function(player)
        if plansOn(player) then
            friends.sayFriendSettings(player, false)
        end
    end
end

-- (2026-12-16, plans) a join on its way does not land: the Invite's own wait (bots_friends.lua F.cancelJoin) and the
-- retries of joinAskedParty for a bot that was online already
do
    local cancelInvite = rawget(xi.bots, 'cancelJoin')
    xi.bots.cancelJoin = function(botId)
        joinTicket[botId] = (joinTicket[botId] or 0) + 1
        if type(cancelInvite) == 'function' then
            cancelInvite(botId)
        end
    end
end

xi.bots.onTell = function(bot, t)
    -- (in the log, so a tell that "did nothing" can be told apart from a tell that never arrived)
    if type(t) == 'table' then
        print(string.format('[bots] tell from %s to %s: %s', tostring(t.from), bot:getName(), tostring(t.text):sub(1, 80)))
    end

    if tele and type(t) == 'table' then
        local okTele, handled = pcall(tele.onTell, bot, t.from, t.text or '')
        if okTele and handled then
            return -- (it wanted a teleport, and you answered)
        end
    end

    -- (2026-11-23) about its selling / buying offer (bots_trade.lua): it answers about the real item and price
    if type(t) == 'table' then
        local okT, trade = pcall(require, 'modules/custom/lua/bots_trade')
        if okT and type(trade) == 'table' then
            local okH, handled = pcall(trade.onTell, bot, t.from, t.text or '')
            if okH and handled then
                return
            end
        end
    end

    -- (2026-12-19) "leave the ls" (a pearl you gave it), "want to join my ls?" (bots_given_ls.lua)
    if given and type(t) == 'table' then
        local okG, handled = pcall(given.onTell, bot, t.from, t.text or '')
        if okG and handled then
            return
        end
    end

    if linkshells and type(t) == 'table' and linkshells.askedPearl(bot, t.from, t.text) then
        return -- The linkshell handled the request.
    end

    if friends and type(t) == 'table' then
        local okF, handled = pcall(friends.onTell, bot, t.from, t.text or '')
        if okF and handled then
            return -- ("can I add you?", or your answer to its offer to come and help)
        end
    end

    -- (alliances, 2026-12-13) "join pt2": a place in your alliance, or in its line-up before it is formed (alliance_form.lua).
    -- "join my party" stays below.
    if
        type(t) == 'table' and type(t.text) == 'string' and xi.alliance and type(xi.alliance.form) == 'table' and
        xi.alliance.form.onTell(bot, t.from, t.text)
    then
        return
    end

    -- (2026-12-18) "go away", "this is my spot", "scram" ...: the bot party camped near you moves (bots_hunt_think.lua H.onMoveAsk)
    if type(t) == 'table' and type(t.text) == 'string' and hunt and hunt.onMoveAsk then
        local okM, handled = pcall(hunt.onMoveAsk, bot, t.from, t.text)
        if okM and handled then
            return
        end
    end

    if type(t) == 'table' and type(t.text) == 'string' and partyAsk(t.text) and joinAskedParty(bot, t.from) then
        return -- the bot answered for itself (joining, or saying why it cannot)
    end

    if talk and type(t) == 'table' then
        talk.onTell(bot, t.from, t.text or '')
    end
end

-- you sent a bot a friend request (the friend list; bots.cpp sweeps the requests): true = accept, nil = not yet
-- (bots_friends.lua: it accepts when it knows you well enough); without bots_friends.lua it always accepts
xi.bots.onFriendRequest = function(bot, t)
    local from = type(t) == 'table' and t.from or nil
    if friends then
        local okF, answer = pcall(friends.onRequest, bot, from)
        if okF then
            return answer
        end

        print('[bots] friends: ' .. tostring(answer))
    end

    bot:setCharVar('[Bot]Friend', 1)
    print(string.format('[bots] %s accepts a friend request from %s', bot:getName(), tostring(from)))
    if from and from ~= '' then
        local lines = { 'accepted your friend request :)', 'added you back!', 'hey, accepted! hit me up anytime', 'friend request accepted o/', 'sure, added :)' }
        bot:timer(math.random(4, 15) * 1000, function(b)
            BotTell(b:getID(), from, lines[math.random(1, #lines)])
        end)
    end

    return true
end

-- a message you sent a bot (the friend list's mail; bots.cpp reads its mailbox while it is on): you are on, so it
-- answers by tell like any tell; you are off, it writes back (bots_friends.lua)
xi.bots.onMessage = function(bot, t)
    if type(t) ~= 'table' or not t.from or t.from == '' then
        return
    end

    local p = GetPlayerByName(t.from)
    if p and not BotIsBot(p:getID()) then
        xi.bots.onTell(bot, { from = t.from, text = t.text or '' })
    elseif friends then
        pcall(friends.onMessage, bot, t.from, t.text or '')
    end
end

-- your answer to a bot's friend request (accepted = true / false)
-- (2026-11-21) a player gave the bot something by trade (bots.cpp)
xi.bots.onGift = function(bot, t)
    if friends and type(t) == 'table' and friends.onGift then
        pcall(friends.onGift, bot, t.from)
    end

    -- (2026-12-19) a linkpearl: it puts it on and says hello on that linkshell (bots_given_ls.lua)
    if given and type(t) == 'table' then
        local okG, errG = pcall(given.onGift, bot, t)
        if not okG then
            print('[bots] a linkpearl given to ' .. bot:getName() .. ': ' .. tostring(errG))
        end
    end
end

xi.bots.onFriendReply = function(bot, t)
    if friends and type(t) == 'table' then
        pcall(friends.onReply, bot, t.from, t.accepted == true)
    end
end

-- for squad.lua (squad chat): the bot players around you, your bot friends online, your bot linkshell, and the
-- bots in your party. { near = { {name, job, level}... }, friends = {...}, party = {...}, ls = name or nil }
local JOB_NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
xi.bots.worldFor = function(player)
    local out = { near = {}, friends = {}, party = {} }
    local function row(e)
        return { name = e:getName(), job = JOB_NAMES[e:getMainJob()] or 'WAR', level = e:getMainLvl() }
    end

    local mine = {}
    for _, member in pairs(player:getParty() or {}) do
        if member:getObjType() == xi.objType.PC and BotIsBot(member:getID()) then
            out.party[#out.party + 1] = row(member)
            mine[member:getID()] = true
        end
    end

    local zone, pos = player:getZoneID(), player:getPos()
    for id, r in pairs(BotList()) do
        if r.online then
            local e = GetPlayerByID(id)
            if e then
                if e:getCharVar('[Bot]Friend') == 1 and #out.friends < 10 then
                    out.friends[#out.friends + 1] = row(e)
                end

                if e:getZoneID() == zone and #out.near < 6 then
                    local p = e:getPos()
                    local dx, dz = p.x - pos.x, p.z - pos.z
                    if dx * dx + dz * dz < 25 * 25 and not mine[id] then
                        out.near[#out.near + 1] = row(e)
                    end
                end
            end
        end
    end

    local i = player:getCharVar('[Bots]LS')
    if i > 0 and linkshells then
        out.ls = linkshells.names()[i]
    end

    return out
end

xi.bots.onInvite = function(bot, inviterName)
    local id = bot:getID()
    -- (alliances, 2026-12-13) it leads a party, so this is an alliance invitation: it accepts its own player's, nobody else's
    if
        xi.alliance and
        type(xi.alliance.form) == 'table' and
        xi.alliance.form.onInvite(bot, inviterName)
    then
        return
    end

    local asker = GetPlayerByName(inviterName)
    local refused = asker ~= nil and not BotIsBot(asker:getID()) and xi.callTimer.refusal(asker, id, bot:getZoneID()) or nil
    if refused ~= nil then
        BotAnswerInvite(id, false)
        tell(asker, string.format('%s %s', bot:getName(), refused))
        return
    end

    BotAnswerInvite(id, true)
    if tele then
        pcall(tele.onInvite, bot, inviterName)
    end

    -- (2026-12-19, the owner's call/death timer decisions, soak J4) the game's own party invite from a player: in the field,
    -- from another area it travels (the call/death timer), as when it is asked by tell (joinAskedParty). Set at once: its
    -- area follow can start before the join is seen
    local inviter = GetPlayerByName(inviterName)
    if inviter ~= nil and not BotIsBot(inviter:getID()) then
        local okA, how = pcall(xi.callTimer.arrive, inviter, id, bot:getZoneID(), true)
        if okA and how ~= nil and how ~= 'refused' then
            xi.callTimer.tellOnWay(inviter, id, bot:getName(), { prefix = '[Bots] ', verb = 'accepts and is on the way' })
        end
    end

    bot:timer(2500, function(b)
        if b:getPartySize() <= 1 then
            return
        end

        local leader = b:getPartyLeader()
        if leader and leader:getObjType() == xi.objType.PC and not BotIsBot(leader:getID()) then
            -- joined a real player: follow them, and drop any bot-party plan it had
            local st = state[id] or { mode = 'follow' }
            st.mode, st.awaySince, st.attacking = 'follow', nil, nil
            st.hunt, st.bf, st.task, st.errand = nil, nil, nil, nil
            state[id] = st

            -- look the leader up by name again: the character object changes when they zone
            leader = GetPlayerByName(leader:getName())
            if leader then
                BotFollow(id, leader, 3)
            end
        end

        -- (2026-12-20) one on its way says that instead of its greeting: one line (call_timer.lua T.sayOnWay)
        if xi.callTimer.saysOnWay(id) then
            xi.callTimer.sayDue(b)
            return
        end

        chat(b, 4, ({ 'o/ thanks for the invite!', 'hi! ty for inv', 'o/', 'hey, ready when you are' })[math.random(1, 4)])
    end)
end

-- (2026-12-16) a bot that is not in the world logs in beside the player, as an alliance's line-up brings one
-- (2026-12-19: in a town; in the field where it was, then it travels: the call/death timer, call_timer.lua T.arrive)
-- (alliance_form.lua summon, when it is exported; else the same steps: a free place beside the player, BotLogin).
-- -> ok, why
local function wakeBeside(player, id)
    local form = type(rawget(xi, 'alliance')) == 'table' and xi.alliance.form or nil
    local row = BotList()[id] or {}
    if type(form) == 'table' and type(form.summon) == 'function' then
        return form.summon(player, { id = id, kind = 'bot', show = row.name or tostring(id) })
    end

    -- (2026-12-19, the owner's call/death timer decisions) in the field it logs in where it was and travels to you (the
    -- call/death timer, joinAskedParty); in a town beside you. (review) Not while your Hardcore floor after its fall runs: it
    -- travels then, as in the field
    if xi.callTimer.atOnce(player) and xi.callTimer.floor(player, id) == 0 then
        local zone, rot = player:getZoneID(), player:getPos().rot or 0
        local x, y, z = xi.v2.pace.beside(id, player)
        local entry = type(rawget(xi, 'alliance')) == 'table' and xi.alliance.entry or nil
        if entry and entry.loginSpot then
            zone, x, y, z, rot = entry.loginSpot(zone, x, y, z, rot)
        end

        BotPlace(id, zone, x, y, z, rot)
    end

    local ok, why = BotLogin(id)
    if not ok then
        return false, string.format('%s could not log in: %s.', tostring(row.name), tostring(why))
    end

    return true
end

-- (2026-12-16, glue) the Friends tab's Invite for others: the plan's line-up adds a bot player to party 1 through it
-- (alliance_form.lua comeOver). Answers the player itself. -> false when it was refused
if friends then
    xi.bots.invite = function(player, name)
        if not plansOn(player) then
            return false
        end

        -- (2026-12-20) how long it travels comes after the invite's own words, once (call_timer.lua T.batchEnd)
        xi.callTimer.batchBegin(player)
        local ok, why = friends.invite(player, name, tell, wakeBeside)
        xi.callTimer.batchEnd(player)
        return ok, why
    end
end

-----------------------------------
-- !bots
-----------------------------------
local cmd = {}
cmd.cmdprops = { permission = 0, parameters = 'sssss' }

cmd.onTrigger = function(player, action, a1, a2, a3, a4)
    -- co-op: a visitor from a friend's world cannot use the owner's commands (modules/custom/late/coop.lua)
    if xi.coop and xi.coop.blockGuest and xi.coop.blockGuest(player, 'bots', action) then
        return
    end

    if not moduleBuilt() then
        tell(player, 'The bot module is not built yet: run the rebuild (rebuild.ps1 -Reconfigure), then STOP and PLAY.')
        return
    end

    action = string.lower(action or '')

    if action == '' and life then
        local c = life.config()
        local total, online = life.status()
        tell(player, string.format('Roster %s: %d of %d characters, %d of %d online (%d in this area, %d out hunting). !bots list | online <n> | on | off',
            c.enabled and 'ON' or 'OFF', total, life.target and life.target() or c.roster, online, math.min(c.online, total), life.countInZone(player:getZoneID()), hunt and hunt.count() or 0))
    elseif action == 'friends' then
        if not friends then
            tell(player, 'Bot friendships are off (bots_friends.lua did not load: see the map server log).')
            return
        end

        -- (2026-12-16) the Squads menu's Friends tab: lines for the menu (bots_friends.lua F.panel)
        if string.lower(a1 or '') == 'panel' and plansOn(player) then
            friends.panel(player, a2)
            return
        end

        for _, text in ipairs(friends.report(player)) do
            tell(player, text)
        end
    elseif action == 'dialogue' then
        if not dialogue then
            tell(player, 'Written dialogue is off (bots_dialogue.lua did not load: see the map server log).')
            return
        end

        tell(player, dialogue.stats())
        if string.lower(a1 or '') == 'test' and linkshells and linkshells.dialogueTest then
            tell(player, linkshells.dialogueTest(player))
        else
            tell(player, '!bots dialogue test - a member of your bot linkshell says something now')
        end
    elseif action == 'online' and life then
        local n = tonumber(a1)
        if not n then
            tell(player, 'Usage: !bots online <0-1500>')
            return
        end

        life.config().online = math.max(0, math.min(1500, math.floor(n)))
        tell(player, 'Bots online at a time: ' .. life.config().online .. ' (they log in or out over the next minutes)')
    elseif (action == 'on' or action == 'off') and life then
        life.config().enabled = action == 'on'
        tell(player, action == 'on' and 'Roster ON: bots log in over the next minutes.' or 'Roster OFF: the bots log out (not the ones in your party).')
    elseif action == 'hunt' and hunt then
        local id, bot = botByName(a1)
        if not id or not bot then
            tell(player, 'Usage: !bots hunt <Name>  (the bot must be online)')
            return
        end

        local st = state[id]
        if not st or bot:getPartySize() > 1 then
            tell(player, bot:getName() .. ' is busy (in a party).')
            return
        end

        if hunt.start(bot, st) or st.hunt then
            -- (2026-11-21: st.trip = it runs to the town gate first, bots_gates.lua)
            tell(player, string.format('%s (Lv%d) goes hunting in area %d%s.', bot:getName(), bot:getMainLvl(), st.hunt and st.hunt.zone or bot:getZoneID(),
                st.trip and ' (it runs to the town gate first)' or ''))
        else
            tell(player, bot:getName() .. ' found no camp for its level right now (try again in a minute).')
        end
    elseif (action == 'craft' or action == 'gather' or action == 'market' or action == 'fish') and craft then
        local id, bot = botByName(a1)
        if not id or not bot or not state[id] then
            tell(player, 'Usage: !bots ' .. action .. ' <Name>  (the bot must be online)')
            return
        end

        local st = state[id]
        if bot:getPartySize() > 1 then
            tell(player, bot:getName() .. ' is busy (in a party).')
            return
        end

        if not craft.ready() then
            tell(player, 'Crafting, gathering and the auction house need the rebuild (rebuild.ps1 -Reconfigure), then STOP and PLAY.')
            return
        end

        st.hunt = nil
        local r = craft.start(bot, st, action)
        tell(player, r and (bot:getName() .. ': ' .. (craft.describe(st) or action)) or (bot:getName() .. ' cannot do that right now (gil, materials, tools or no place for its level).'))
    elseif action == 'quest' and quests then
        local id, bot = botByName(a1)
        if not id or not bot or not state[id] then
            tell(player, 'Usage: !bots quest <Name>  (the bot must be online)')
            return
        end

        if bot:getPartySize() > 1 then
            tell(player, bot:getName() .. ' is busy (in a party).')
            return
        end

        local st = state[id]
        st.hunt = nil
        local r = quests.start(bot, st, a2 == 'mission')
        tell(player, r and (bot:getName() .. ': ' .. (quests.describe(st) or 'quest')) or (bot:getName() .. ' has no quest or mission for its level right now.'))
    elseif action == 'invites' and invites then
        local w = a1 and string.lower(a1) or ''
        if w == 'on' or w == 'off' then
            invites.setEnabled(player, w == 'on')
        end

        tell(player, 'Bot parties may invite you: ' .. (invites.enabled(player) and 'ON' or 'OFF') ..
            ' (only while your Seek Party flag is on, no trusts out, not in a party).  !bots invites on|off')
        -- (2026-12-16, plans) the Friends tab shows the switch (frset, once the tab asked for its panel)
        if friends and plansOn(player) then
            friends.sayFriendSettings(player, false)
        end
    elseif action == 'parties' then
        -- every bot party right now: where it is and who is in it (the leader first)
        local shown = 0
        for id in pairs(state) do
            local b = BotIsBot(id) and GetPlayerByID(id) or nil
            local leader = b and b:getPartySize() > 1 and b:getPartyLeader() or nil
            if leader and leader:getID() == id and shown < 15 then
                local names = { string.format('%s (%s%d)', b:getName(), DIARY_JOBS[b:getMainJob()] or '?', b:getMainLvl()) }
                for _, mbr in pairs(b:getParty() or {}) do
                    if mbr:getID() ~= id then
                        names[#names + 1] = string.format('%s (%s%d)', mbr:getName(), DIARY_JOBS[mbr:getMainJob()] or '?', mbr:getMainLvl())
                    end
                end

                local zone = b:getZone()
                local where = zone and zone:getName():gsub('_', ' ') or '?'
                tell(player, string.format('%s: %s', where, table.concat(names, ', ')))
                shown = shown + 1
            end
        end

        tell(player, shown == 0 and 'No bot parties right now (one forms every minute or so from level 10+ bots idling in town).' or (shown .. ' bot part' .. (shown == 1 and 'y' or 'ies') .. ' (leader first).'))
    elseif action == 'story' then
        -- (2026-11-21) a bot's life story (bots_story.lua): !bots story <Name>
        local lines = a1 and botExtras and botExtras.storyLines and botExtras.storyLines(a1, 12) or nil
        if not a1 then
            tell(player, 'Usage: !bots story <Name>')
        elseif not lines then
            tell(player, 'Life stories are not loaded (bots_story.lua).')
        elseif #lines == 0 then
            tell(player, a1 .. ' has no story yet (it starts with the next thing worth remembering; names are case sensitive).')
        else
            tell(player, a1 .. ', newest first:')
            for _, line in ipairs(lines) do
                tell(player, '  ' .. line)
            end
        end
    elseif action == 'news' and growth then
        local list = growth.news(10)
        tell(player, #list == 0 and 'No news yet (the bots catch up at their next log in).' or ('News (pace: ' .. growth.pace() .. '):'))
        for _, line in ipairs(list) do
            tell(player, '  ' .. line)
        end
    elseif action == 'growth' and growth then
        if a1 and growth.setPace(string.lower(a1)) then
            tell(player, 'Bots grow while you are away: ' .. growth.pace() .. ' (until the next PLAY; the launcher setting is used then)')
        else
            tell(player, 'Usage: !bots growth off|realistic|fast   (now: ' .. growth.pace() .. ')')
        end
    elseif action == 'where' then
        local id, bot = botByName(a1)
        if not id or not bot then
            tell(player, 'Usage: !bots where <Name>  (the bot must be online)')
            return
        end

        local st = state[id] or {}
        local doing = (bcnm and bcnm.describe(st)) or (quests and quests.describe(st)) or (craft and craft.describe(st)) or (st.hunt and ('hunting (' .. (st.hunt.phase or '?') .. ')')) or (st.seek and ('looking for a party (' .. math.floor((os.time() - st.seek.since) / 60) .. ' min)')) or (st.life and ('in town (' .. (st.life.kind or st.life.phase or '?') .. ')')) or 'with you'
        local pos = bot:getPos()
        tell(player, string.format('%s Lv%d: area %d at (%.0f, %.0f), %s, HP %d%%.', bot:getName(), bot:getMainLvl(), bot:getZoneID(), pos.x, pos.z, doing, bot:getHPP()))
        if craft then
            local style, craftName, helm, craftLvl, goal = craft.styleName(bot)
            tell(player, string.format('  %s: %s, %s %d, likes %s, %d gil. Goal: %s.', bot:getName(), style, craftName, craftLvl, helm, bot:getGil(), goal or '?'))
            if jobs then
                local sub = bot:getSubJob()
                tell(player, string.format('  %s: %s%d%s%s.', bot:getName(), jobs.jobName(bot:getMainJob()), bot:getMainLvl(),
                    (sub and sub ~= 0) and ('/' .. jobs.jobName(sub) .. bot:getSubLvl()) or '',
                    bot:getCharVar('[Bot]Main') ~= 0 and (', levelling it as a subjob for ' .. jobs.jobName(bot:getCharVar('[Bot]Main'))) or ''))
            end
            if quests then
                local rank, done = quests.summary(bot)
                tell(player, string.format('  %s: nation rank %d, %d quests and missions done.', bot:getName(), rank, done))
            end
        end
    elseif action == '' or action == 'list' then
        local rows = {}
        for id, row in pairs(BotList()) do
            rows[#rows + 1] = string.format('%s%s', row.name or ('#' .. id), row.online and ' (online)' or '')
        end

        if #rows == 0 then
            tell(player, 'No bots yet. Make one: !bots create <Name>')
            return
        end

        table.sort(rows)
        tell(player, #rows .. ' bot(s):')
        for i = 1, #rows, 10 do
            tell(player, table.concat(rows, ', ', i, math.min(#rows, i + 9)))
        end
    elseif action == 'create' then
        local name = a1 and (string.upper(a1:sub(1, 1)) .. string.lower(a1:sub(2))) or nil
        if not name then
            tell(player, 'Usage: !bots create <Name> [race] [job]')
            return
        end

        local race = RACES[string.lower(a2 or '')] or math.random(1, 8)
        local job = JOBS[string.upper(a3 or '')] or math.random(1, 6)
        local pos = player:getPos()
        local id, msg = BotCreate(name, race, math.random(0, 15), job, player:getNation(), player:getZoneID(), pos.x + 1.5, pos.y, pos.z + 1.5)
        if id == 0 then
            tell(player, 'Could not create ' .. name .. ': ' .. tostring(msg))
            return
        end

        local ok, lmsg = BotLogin(id)
        tell(player, string.format('%s created (%s). %s', name, msg, ok and 'Logged in next to you.' or ('Log in failed: ' .. tostring(lmsg))))
    elseif action == 'login' or action == 'logout' then
        local ids = {}
        if string.lower(a1 or '') == 'all' then
            ids = allBotIds()
        else
            local id = botByName(a1)
            if id then
                ids = { id }
            end
        end

        if #ids == 0 then
            tell(player, 'Usage: !bots ' .. action .. ' <Name|all>  (name not found)')
            return
        end

        local done = 0
        for _, id in ipairs(ids) do
            if action == 'login' then
                local ok, msg = BotLogin(id)
                if ok then
                    done = done + 1
                else
                    tell(player, 'Bot #' .. id .. ': ' .. tostring(msg))
                end
            else
                BotLogout(id)
                done = done + 1
            end
        end

        tell(player, string.format('%s: %d', action == 'login' and 'Logged in' or 'Logged out', done))
    elseif action == 'set' and partyPlay and partyPlay.setOpt then
        -- (2026-11-27) !bots set <Name> role auto|tank|melee|mage|ranged  /  !bots set <Name> range job|melee|mid|far
        local id, bot = botByName(a1)
        local key = string.lower(a2 or '')
        local names = key == 'role' and partyPlay.ROLE_NAMES or (key == 'range' and partyPlay.RANGE_NAMES) or {}
        local value = nil
        for n, word in pairs(names) do
            if word == string.lower(a3 or '') or (word == 'mage' and string.lower(a3 or '') == 'caster') then
                value = n
            end
        end
        if not id or not bot or value == nil then
            tell(player, 'Usage: !bots set <Name> role auto|tank|melee|mage|ranged   or   !bots set <Name> range job|melee|mid|far  (a bot in your party)')
            return
        end

        local _, text = partyPlay.setOpt(player, bot, key, value)
        tell(player, text)
        if a4 == 'panel' then
            cmd.onTrigger(player, 'party', 'panel')
        end
    elseif (action == 'gambit' or action == 'party') and partyPlay and partyPlay.setTemp then
        -- (2026-11-27) Rule Sets for the bot players in your party (bots_party.lua P.setTemp; the Squads menu's Bots tab)
        --   !bots party [panel]              the bots in your party and the set each one uses (panel: lines for the menu)
        --   !bots gambit <Name> <num|off>    a Rule Set of the bot's main job while it stays in your party
        local jobName = function(id)
            return (jobs and jobs.jobName and jobs.jobName(id)) or tostring(id)
        end
        if action == 'gambit' then
            local id, bot = botByName(a1)
            local choice = string.lower(a2 or '')
            local num = tonumber(choice)
            if not id or not bot or (choice ~= 'off' and not num) then
                tell(player, 'Usage: !bots gambit <Name> <Rule Set number|off>  (a bot in your party)')
                return
            end

            local _, text = partyPlay.setTemp(player, bot, choice ~= 'off' and num or nil)
            tell(player, text)
            if a3 ~= 'panel' then
                return
            end
            a1 = 'panel'
        end

        local panel = a1 == 'panel'
        -- (alliances, step A6) in an alliance: the bots of every party the player controls (alliance_plans.lua
        -- plans.walk), with a botpt line for a bot in party 2 or 3; else the party, as before
        local okParty, party, partyOf = pcall(function()
            local plans = type(rawget(xi, 'alliance')) == 'table' and xi.alliance.plans or nil
            if type(plans) == 'table' and type(plans.walk) == 'function' then
                return plans.walk(player)
            end

            return player:getParty()
        end)
        local count, jobsSeen = 0, {}
        for _, m in pairs((okParty and type(party) == 'table') and party or {}) do
            if BotIsBot and BotIsBot(m:getID()) then
                count = count + 1
                if panel and type(partyOf) == 'table' and (partyOf[m:getID()] or 1) > 1 then
                    player:printToPlayer(string.format('squadpanel:botpt|%s|%d', m:getName(), partyOf[m:getID()]))
                end

                local num, name = partyPlay.tempOf(m)
                local main, sub = jobName(m:getMainJob()), m:getSubJob() ~= 0 and jobName(m:getSubJob()) or '-'
                jobsSeen[main] = true
                local role, range = 0, 0
                if partyPlay.optOf then
                    role, range = partyPlay.optOf(m)
                end

                if panel then
                    player:printToPlayer(string.format('squadpanel:botopt|%s|%d|%d', m:getName(), role, range))
                    player:printToPlayer(string.format('squadpanel:botp|%s|%s|%d|%s|%d|%d|%s', m:getName(), main, m:getMainLvl(), sub,
                        m:getSubLvl(), num or 0, string.sub(tostring(name or ''), 1, 40)))
                else
                    tell(player, string.format('%s %s%d/%s%d: %s, role %s, range %s', m:getName(), main, m:getMainLvl(), sub, m:getSubLvl(),
                        num and string.format('Rule Set %d (%s)', num, tostring(name)) or 'its own job rules',
                        partyPlay.ROLE_NAMES and partyPlay.ROLE_NAMES[role] or '?', partyPlay.RANGE_NAMES and partyPlay.RANGE_NAMES[range] or '?'))
                end
            end
        end

        if panel then
            for main in pairs(jobsSeen) do
                for _, set in ipairs(partyPlay.setsFor(main)) do
                    player:printToPlayer(string.format('squadpanel:bots|%s|%d|%s', main, set.num, string.sub(tostring(set.name), 1, 40)))
                end
            end

            player:printToPlayer(string.format('squadpanel:botend|%d', count))
        elseif count == 0 then
            tell(player, 'No bot players in your party. Invite one (/tell <Name> join my party), then !bots party.')
        end
    elseif action == 'come' then
        local id, bot = botByName(a1)
        if not id or not bot then
            tell(player, 'Usage: !bots come <Name>  (the bot must be online)')
            return
        end

        -- (2026-12-20, the owner) one that lies fallen with you is released now: it comes back from its Home Point
        local fallen, words = xi.bots.callFallen(player, bot)
        if fallen ~= nil then
            tell(player, words)
            return
        end

        local pos = player:getPos()
        local real = xi.callTimer.realistic() ~= nil and xi.callTimer.withPlayer(player, id)
        if bot:getZoneID() == player:getZoneID() then
            if not real or not xi.botTravel.travelling(id) then -- (one on its way in keeps to its route)
                BotMoveTo(id, pos.x, pos.y, pos.z)
            end

            tell(player, bot:getName() .. ' is coming.')
        else
            -- (alliances) not into a running Dynamis that would remove it: it stays, you are told why (alliance_entry.lua)
            local entry = xi.alliance and xi.alliance.entry
            if entry and entry.mayFollow and not entry.mayFollow(bot, player) then
                tell(player, string.format('%s stays where it is.', bot:getName()))
                return
            end

            -- (2026-12-20) one with you that is on its way already (a call, an invite, its Home Point after a fall) is not
            -- brought over the call/death timer: you are told how long, and its trip goes on (call_timer.lua T.tellOnWay).
            -- Without a trip (told to stay, left behind a zone line): brought over now, as before
            local real = xi.callTimer.realistic()
            local waits = real ~= nil and real.waitsForCall(id) -- (it fell too often on its way: this call sets it off again)
            if not waits and xi.callTimer.withPlayer(player, id) and xi.callTimer.left(player, id) > 0 then
                xi.callTimer.tellOnWay(player, id, bot:getName(), { prefix = '[Bots] ', again = true })
                return
            end

            if real then -- (it makes the way: never put beside you)
                local how, why = xi.callTimer.arrive(player, id, bot:getZoneID())
                if how == 'refused' then
                    tell(player, string.format('%s %s', bot:getName(), why))
                else
                    xi.callTimer.tellOnWay(player, id, bot:getName(), { prefix = '[Bots] ', again = true })
                end

                return
            end

            if xi.navguard then
                xi.navguard.setPos(bot, pos.x + 1, pos.y, pos.z + 1, pos.rot, player:getZoneID(), pos)
            else
                bot:setPos(pos.x + 1, pos.y, pos.z + 1, pos.rot, player:getZoneID())
            end

            tell(player, bot:getName() .. ' is on the way (zoning).')
        end
    elseif action == 'invite' and friends and plansOn(player) then
        -- (2026-12-16) the Friends tab's Invite: from anywhere, a resting one logs in beside you (bots_friends.lua F.invite)
        xi.callTimer.batchBegin(player)
        friends.invite(player, a1, tell, wakeBeside)
        xi.callTimer.batchEnd(player)
    elseif action == 'befriend' and friends and plansOn(player) then
        -- (2026-12-16) Add friend / Send request: the bot is asked as by the tell "can I add you?"
        friends.befriend(player, a1, tell)
    elseif action == 'invite' then
        local id, bot = botByName(a1)
        if not id or not bot then
            tell(player, 'Usage: !bots invite <Name>  (the bot must be online)')
            return
        end

        local ok, withTrusts = pcall(function()
            return #player:getPartyWithTrusts() > #player:getParty()
        end)

        if bot:getPartySize() > 1 then
            tell(player, bot:getName() .. ' is already in a party.')
            return
        end

        -- (2026-12-05) the last member left of a bot party (its others joined you): that empty party goes first
        local lead = bot:getPartyLeader()
        if lead ~= nil and lead:getID() == id then
            BotLeaveParty(id) -- (a packet: the join has to wait for it)
            tell(player, string.format('%s leaves its old, empty party first. Invite it again in a moment.', bot:getName()))
            return
        end

        -- you already have a party (your squad is out, or Kurami is with you): an invite to you would be refused,
        -- so the bot joins yours directly
        if (ok and withTrusts) or player:getPartySize() > 1 then
            if BotJoinParty(id, player:getID()) then
                tell(player, bot:getName() .. ' joined your party.')
            else
                tell(player, bot:getName() .. ' could not join: your party is full (squad mates count), or you are not its leader.')
            end

            return
        end

        if BotInvite(id, player) then
            tell(player, bot:getName() .. ' sent you a party invite: type /join')
        else
            tell(player, bot:getName() .. ' could not send the invite.')
        end
    elseif action == 'say' then
        local id, bot = botByName(a1)
        if not id or not bot then
            tell(player, 'Usage: !bots say <Name> <text>')
            return
        end

        chat(bot, 0, table.concat({ a2 or '', a3 or '' }, ' '))
    elseif
        action == 'supplies' and xi.botsLive and type(xi.botsLive.suppliesCommand) == 'function'
    then
        -- (2026-12-05) free or bought job consumables for the bots in your party (bots_live_fixes.lua)
        xi.botsLive.suppliesCommand(player, a1, a2)
        if friends and plansOn(player) then
            friends.sayFriendSettings(player, false)
        end
    else
        tell(player, 'Usage: !bots [list|create <Name> [race] [job]|login <Name|all>|logout <Name|all>|come <Name>|invite <Name>|say <Name> <text>|online <n>|on|off|hunt|craft|gather|market|fish|quest <Name>|where <Name>|parties|news|growth <pace>|supplies [job free|stocked]]')
    end
end

xi.module.registerCommand('bots', cmd)

-- co-op: the launcher's CO-OP page lowers (or raises) how many bots are online while friends are visiting, without a
-- restart (modules/custom/late/coop.lua reads its request). The same as !bots online <n>.
xi.bots.setOnline = function(n)
    n = tonumber(n)
    if not (life and n) then
        return false
    end

    life.config().online = math.max(0, math.min(1500, math.floor(n)))
    return true
end

-----------------------------------
-- party chat orders: "follow", "stay", "attack", "stop" (from a real player in the bot's party)
-----------------------------------
-- (2026-11-21, Sunie: "ask a bot to take an action") a bot player in your party casts a spell you ask for in party
-- chat, the way squad mates do: "/p protect", "/p cure ii sunie", "/p haste me", "/p Belan protect". The bot has to
-- know the spell, be able to use it on its current main or support job at its level, have the MP, and the spell must
-- be off recast. Returns true when the line was a spell request (handled or answered).
local function requestCanCast(bot, spellId)
    if not bot:hasSpell(spellId) then
        return false, 'unknown'
    end

    local okS, sp = pcall(GetSpell, spellId)
    if not okS or sp == nil then
        return false, 'unknown'
    end

    local okL, mainLvl = pcall(function()
        return sp:getLevel(bot:getMainJob())
    end)

    local okS2, subLvl = pcall(function()
        return sp:getLevel(bot:getSubJob())
    end)

    local usable = (okL and mainLvl and mainLvl > 0 and mainLvl <= bot:getMainLvl()) or
        (okS2 and subLvl and subLvl > 0 and subLvl <= bot:getSubLvl())
    if not usable then
        return false, 'job'
    end

    -- (2026-12-18, Discord Jaymz "squad can't command buff a silenced player") silenced (or Mute, Omerta): it says so, it does
    -- not try and give up in silence
    if xi.bots.silenced(bot) then
        return false, 'silenced'
    end

    -- (2026-12-23, Discord Sethy "Low MP Manafont (Manual Cast)") under Manafont a spell costs nothing: the cast itself
    -- already knew that, the request's own MP checks did not, so an empty BLM that had just used it answered "not enough mp"
    if not xi.bots.hasMpFor(bot, sp:getMPCost() or 0) then
        return false, 'mp'
    end

    -- (2026-12-07 request matrix: "shellra" right after "protectra" got no answer at all) a recast is waited out by the
    -- request runner, so it no longer makes the bot unable to answer
    return true
end

-- (2026-12-23, Discord Sethy) enough MP for a cast of this cost; Manafont makes every cast free
xi.bots.hasMpFor = function(bot, cost)
    if bot:getMP() >= (cost or 0) then
        return true
    end

    local manafont = xi.effect and xi.effect.MANAFONT
    return manafont ~= nil and bot:hasStatusEffect(manafont) == true
end

-- (2026-12-18, Discord Jaymz "squad can't command buff a silenced player") it cannot cast at all now
xi.bots.silenced = function(bot)
    for _, name in ipairs({ 'SILENCE', 'MUTE', 'OMERTA' }) do
        local effect = xi.effect[name]
        if effect ~= nil and bot:hasStatusEffect(effect) then
            return true
        end
    end

    return false
end


-- (2026-12-07, manual test: "protect all" answered by a bot while the player's own Protect rule cast on the members it had
-- not reached yet) the spell a request has a bot cast is claimed on each target until the bot gets there: the gambit engine
-- of every other character leaves that spell (its family) on that target to the bot (gambit_char_controller.cpp
-- ClaimedByRequest)
local function claimForRequest(caster, spellId, targets, seconds)
    local okS, spell = pcall(GetSpell, spellId)
    local family = 0
    if okS and spell then
        family = spell:getSpellFamily()
    end

    for _, t in ipairs(targets) do
        t:setLocalVar('GAMBIT_CLAIM_SPELL', spellId)
        t:setLocalVar('GAMBIT_CLAIM_FAMILY', family)
        t:setLocalVar('GAMBIT_CLAIM_BY', caster:getID())
        t:setLocalVar('GAMBIT_CLAIM_UNTIL', os.time() + seconds)
    end
end

-- (2026-12-07, round-2 manual test) one line per request and per cast in map-server.log, so a request can be followed
local function requestLog(fmt, ...)
    print(string.format('[bots] request: ' .. fmt, ...))
end

-- (2026-12-07, round-2 manual test: "protect all" under !squad follow far reached 3 of 6) a group request is worked down
-- one member at a time: the bot walks into reach of a member that is too far (its follow formation waits meanwhile,
-- st.requestUntil), stands still, casts, and tries again when the cast did not start (it was still moving or busy); a
-- member it cannot reach is reported, never dropped without a word.

-- one request at a time per bot (2026-12-07 matrix: "protect all" then "shell all" right away interleaved, and each cut the
-- other's casts short): a request asked while the bot works on another waits in line; a line that never finished (the bot
-- zoned, died) is dropped after 3 minutes
local function requestBegin(casterId, start)
    local st = state[casterId]
    if st == nil then
        return
    end

    if st.requestBusy and os.time() - st.requestBusy < 180 then
        st.requestNext = st.requestNext or {}
        st.requestNext[#st.requestNext + 1] = start
        requestLog('bot %d is busy with a request: this one waits (%d in line)', casterId, #st.requestNext)
        return
    end

    st.requestBusy, st.requestNext = os.time(), st.requestNext or {}
    start()
end

local function requestEnd(casterId, run)
    if run ~= nil and run.done ~= nil then
        run.done()
    end

    local st = state[casterId]
    if st == nil then
        return
    end

    st.requestBusy = nil
    local nextOne = st.requestNext and table.remove(st.requestNext, 1)
    if nextOne then
        st.requestBusy = os.time()
        nextOne()
        return
    end

    -- (2026-12-12) nothing more in line: its own rules go on
    st.requestUntil = nil
    local caster = GetPlayerByID(casterId)
    if caster ~= nil then
        xi.v2.requests.release(caster)
    end
end

local REQUEST_REACH = 18
-- the buff a spell family leaves, to see that a cast really landed (spell.h SPELLFAMILY_*; there is no Lua enum for
-- spell families): a cast cut short (the bot was moved, the target ran off) is tried again
local REQUEST_FAMILY_EFFECT = { [10] = 'PROTECT', [11] = 'SHELL', [13] = 'HASTE', [28] = 'REGEN', [29] = 'REFRESH', [39] = 'PROTECT',
    [40] = 'SHELL' }

-- run = { casterId, playerId, spellId, spellName, queue = { member ids }, index, tries, check = the member to verify,
--         dead = the members it goes on are knocked out (a Raise) }
local function requestRun(run)
    local caster = GetPlayerByID(run.casterId)
    local st = caster and state[run.casterId]
    if caster == nil or st == nil or not caster:isAlive() then
        requestLog('%s: the caster is gone, %d member(s) left without it', run.spellName, #run.queue - run.index + 1)
        requestEnd(run.casterId, run)
        return
    end

    local stepTo = function(delay, nextIndex, nextTries)
        run.casts = nextIndex == run.index and run.casts or 0
        run.index, run.tries = nextIndex, nextTries
        caster:timer(delay, function()
            requestRun(run)
        end)
    end

    if run.index > #run.queue then
        -- a second pass for every member here still without the buff: one that came back from another area or was out of
        -- reach meanwhile (the matrix: a member back from another area was never covered)
        if run.effect ~= nil and not run.rescanned then
            run.rescanned = true
            local again, names = {}, {}
            for _, m in pairs(caster:getPartyWithTrusts() or {}) do
                if
                    m:isAlive() and m:getZoneID() == caster:getZoneID() and not m:hasStatusEffect(run.effect)
                then
                    again[#again + 1] = m:getID()
                    names[#names + 1] = m:getName()
                end
            end

            if #again > 0 then
                requestLog('%s by %s: a second pass for %s', run.spellName, caster:getName(), table.concat(names, ', '))
                run.queue = again
                stepTo(200, 1, 0)
                return
            end
        end

        requestLog('%s by %s: done', run.spellName, caster:getName())
        requestEnd(run.casterId, run)
        return
    end

    st.requestUntil = os.time() + 12
    caster:setLocalVar('GAMBIT_REQUEST_UNTIL', st.requestUntil) -- (its own gambit rules wait meanwhile)
    st.partyWait = math.max(st.partyWait or 0, os.time() + 3) -- (and its own party play)
    local m = run.enemy and xi.v2.requests.mob(caster, run.queue[run.index]) or xi.bots.partyMember(run.playerId, run.queue[run.index])
    if run.dead and m ~= nil and not m:isDead() then
        requestLog('%s by %s on %s: up again', run.spellName, caster:getName(), m:getName()) -- (raised: done with this one)
        stepTo(200, run.index + 1, 0)
        return
    end

    local wantDead = run.dead and m ~= nil and m:isDead()
    if
        m == nil or
        (not wantDead and not m:isAlive()) or
        m:getZoneID() ~= caster:getZoneID()
    then
        requestLog('%s by %s: skips member %d (gone, knocked out or in another area)', run.spellName, caster:getName(), run.queue[run.index])
        if run.says then -- (2026-12-26: the ability before it was used for this, custom/v2/chain.lua)
            chat(caster, 4, 'my target is gone, no ' .. run.spellName)
        end

        stepTo(200, run.index + 1, 0)
        return
    end

    if wantDead then
        xi.bots.raiseDue(m, 12) -- (2026-12-19) it does not go to its Home Point under the Raise you asked for
    end

    -- (a bot that sat down to rest stands up for the request; the spell's recast is waited out: Protect's 5 s recast
    -- refused every other cast of "protect all", which reached 3 of 6)
    if st.resting or caster:getAnimation() == xi.animation.HEALING then
        st.resting = nil
        BotHeal(run.casterId, false)
        stepTo(1500, run.index, run.tries) -- (standing up takes a moment: a cast sent at once is refused)
        return
    end

    if xi.bots.isCasting(caster) then
        stepTo(250, run.index, run.tries)
        return
    end

    -- the cast before this one: did it land? (2026-12-12: looked at before the recast is waited out: after Sneak the bot stood
    -- through Sneak's whole recast before it began Invisible)
    if run.check == m:getID() then
        run.check = nil
        if run.effect == nil or m:hasStatusEffect(run.effect) then
            stepTo(200, run.index + 1, 0)
            return
        end

        requestLog('%s by %s on %s did not land: again', run.spellName, caster:getName(), m:getName())
    end

    -- (the spell's recast is waited out; a long one is not: its own rules wait too)
    if caster:hasRecast(xi.recast.MAGIC, run.spellId) then
        run.recastSince = run.recastSince or os.time()
        if os.time() - run.recastSince < 20 then
            stepTo(250, run.index, run.tries)
            return
        end

        requestLog('%s by %s: its recast is too long', run.spellName, caster:getName())
        chat(caster, 4, run.spellName .. ' is not ready yet, ask me again later')
        run.index, run.rescanned = #run.queue, true
        stepTo(200, run.index + 1, 0)
        return
    end

    run.recastSince = nil

    local d = caster:checkDistance(m)
    if d > REQUEST_REACH then
        if run.tries >= 10 then
            requestLog('%s by %s: %s stays out of reach (%.0f yalms), skipped', run.spellName, caster:getName(), m:getName(), d)
            stepTo(200, run.index + 1, 0)
            return
        end

        BotFollow(run.casterId, m, 8)
        stepTo(1000, run.index, run.tries + 1)
        return
    end

    if run.tries >= 25 or (run.casts or 0) >= 3 then -- (about 8 s of refusals, or three casts that did not land)
        requestLog('%s by %s on %s: no cast after %d tries, skipped', run.spellName, caster:getName(), m:getName(), run.tries)
        -- (2026-12-18, Discord Jaymz) and why, when it knows: silenced
        chat(caster, 4, string.format("couldn't get %s off on %s%s", run.spellName, m:getName(), xi.bots.silenced(caster) and ", i'm silenced" or ''))
        stepTo(200, run.index + 1, 0)
        return
    end

    -- (a cast the server refuses for MP still "starts" here and never lands: the bot says so and stops)
    local okS, spell = pcall(GetSpell, run.spellId)
    if okS and spell and not xi.bots.hasMpFor(caster, spell:getMPCost()) then
        requestLog('%s by %s: out of MP (%d), %d member(s) left', run.spellName, caster:getName(), caster:getMP(), #run.queue - run.index + 1)
        chat(caster, 4, 'out of mp, sorry')
        requestEnd(run.casterId, run)
        return
    end

    -- (2026-12-26) "sleepga add": only while it still is an add (custom/v2/words.lua W.isAdd), never on the main target instead
    if run.still ~= nil and not run.still(caster, run.spellId, m) then
        requestLog('%s by %s on %s: no add any more, skipped', run.spellName, caster:getName(), m:getName())
        chat(caster, 4, string.format('%s is no add to go on now, no %s', (m:getName():gsub('_', ' ')), run.spellName))
        stepTo(200, run.index + 1, 0)
        return
    end

    BotStop(run.casterId)
    -- (2026-12-12) the server takes the cast at once or not at all, and says nothing: is it casting now? One it refused (still in
    -- its pause after the last spell, in an ability) counted as cast, and a spell with no effect to look for (Sneak, Invisible,
    -- a Cure) was then never cast
    local started = BotCast(run.casterId, run.spellId, m) and xi.bots.isCasting(caster)
    requestLog('%s by %s on %s (%.0f yalms): %s', run.spellName, caster:getName(), m:getName(), d, started and 'cast' or 'not started')
    run.check = started and m:getID() or nil
    run.casts = (run.casts or 0) + (started and 1 or 0)
    stepTo(started and 500 or 300, run.index, run.tries + 1) -- (the server's pause after a spell is 2.5 s)
end

-- (2026-12-07, round-2 manual test: "protectra" under !squad follow far could not get close, then reached 3 members) a
-- spell that spreads from its caster: out of a fight the party gathers on you (SQUAD_GATHER, as squad mates close up for
-- such a spell) and the bot walks up to you; it casts once everyone it can see is inside the area, or after 8 s. In a fight
-- it casts from where it stands (as squad mates since the 2026-12-06 positioning change).
local function requestArea(casterId, playerId, spellId, spellName, started, attempt)
    local caster = GetPlayerByID(casterId)
    local player = GetPlayerByID(playerId)
    local st = caster and state[casterId]
    if caster == nil or player == nil or st == nil or not caster:isAlive() then
        requestEnd(casterId)
        return
    end

    xi.v2.requests.hold(caster) -- (its own gambit rules wait, through every pass)
    if st.resting or caster:getAnimation() == xi.animation.HEALING then
        st.resting = nil
        BotHeal(casterId, false)
        caster:timer(1500, function()
            requestArea(casterId, playerId, spellId, spellName, started, attempt)
        end)

        return
    end

    local okS, spell = pcall(GetSpell, spellId)
    local radius = (okS and spell and spell:getRadius() or 10) - 1
    local fighting = player:isEngaged() or caster:isEngaged()
    local outside = {}
    for _, m in pairs(player:getPartyWithTrusts() or {}) do
        if
            m:isAlive() and m:getZoneID() == caster:getZoneID() and caster:checkDistance(m) > radius
        then
            outside[#outside + 1] = string.format('%s %.0f', m:getName(), caster:checkDistance(m))
            -- (a bot of the party that sat down stays put in its formation: it stands up to gather)
            local mst = state[m:getID()]
            if not fighting and mst and mst.resting then
                mst.resting = nil
                BotHeal(m:getID(), false)
            end
        end
    end

    local waited = os.time() - started
    if not fighting and #outside > 0 and waited < 8 then
        st.requestUntil = os.time() + 3
        player:setLocalVar('SQUAD_GATHER', os.time() + 3)
        if caster:checkDistance(player) > 1.5 then
            BotFollow(casterId, player, 1)
        end

        caster:timer(1000, function()
            requestArea(casterId, playerId, spellId, spellName, started, attempt)
        end)

        return
    end

    -- (a cast or the spell's recast still running: waited out; "shellra" right after "protectra" was sent into its recast)
    if xi.bots.isCasting(caster) or caster:hasRecast(xi.recast.MAGIC, spellId) then
        if waited >= 30 then
            chat(caster, 4, spellName .. ' is not ready yet, ask me again later')
            requestEnd(casterId)
            return
        end

        player:setLocalVar('SQUAD_GATHER', os.time() + 3)
        st.requestUntil = os.time() + 3
        caster:timer(500, function()
            requestArea(casterId, playerId, spellId, spellName, started, attempt)
        end)

        return
    end

    -- (everyone holds the spot through the cast: the matrix's far member walked back out while it was cast)
    st.requestUntil = os.time() + 4
    if not fighting then
        player:setLocalVar('SQUAD_GATHER', os.time() + 4)
    end

    -- (2026-12-12) out of MP (the request before this one took it): says so at once, as requestRun
    if okS and spell and not xi.bots.hasMpFor(caster, spell:getMPCost()) then
        chat(caster, 4, 'out of mp, sorry')
        requestEnd(casterId)
        return
    end

    BotStop(casterId)
    local ok = BotCast(casterId, spellId, caster) and xi.bots.isCasting(caster)
    st.areaRefused = not ok and (st.areaRefused or os.time()) or nil
    if not ok and os.time() - st.areaRefused < 8 then -- (2026-12-12: refused, in its pause after a spell or an ability: again)
        caster:timer(500, function()
            requestArea(casterId, playerId, spellId, spellName, started, attempt)
        end)

        return
    end

    requestLog('%s by %s on itself%s after %d s: %s; outside the area: %s', spellName, caster:getName(), fighting and ' (in a fight)' or '',
        waited, ok and 'cast' or 'not started', #outside > 0 and table.concat(outside, ', ') or 'nobody')
    if not ok then -- (silenced ...: its own rules stood still for over a minute, without a word)
        st.areaRefused = nil
        chat(caster, 4, "couldn't get " .. spellName .. ' off')
        requestEnd(casterId)
        return
    end

    -- (in a fight it casts where it stands, as a player would, and says who it could not reach)
    if fighting and #outside > 0 then
        chat(caster, 4, string.format('%s here, out of reach: %s', spellName, table.concat(outside, ', ')))
    end

    local effect = okS and spell and xi.effect[REQUEST_FAMILY_EFFECT[spell:getSpellFamily()] or ''] or nil
    local function after(b)
        -- (2026-12-12: a song takes longer than this: its own rules, and the next request, wait until it is out)
        if xi.bots.isCasting(b) then
            xi.v2.requests.hold(b)
            b:timer(500, after)
            return
        end

        -- (it landed on the caster at least, or it is tried again, twice at most)
        if effect ~= nil and not b:hasStatusEffect(effect) and (attempt or 0) < 2 then
            requestLog('%s by %s did not land: again', spellName, b:getName())
            requestArea(casterId, playerId, spellId, spellName, os.time(), (attempt or 0) + 1)
            return
        end

        requestEnd(casterId)
    end

    caster:timer(3500, after)
end

-- (alliances, 2026-12-13) who a party chat line reaches ('act') and whom it can name ('on'). nil: your party, as before.
-- With an alliance formed, or a who-word in the line ("pt2 follow", "whm cure me"), alliance_calls.lua says who
xi.bots.lineParty = function(player, what)
    -- (alliance.lua alone has a function under that name, a member's standing calls: only the table is alliance_calls.lua)
    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    if calls == nil then
        return nil
    end

    return calls.party(player, what)
end

-- is a Classic squad mate in your party? It has read the line too, and says why not itself
local function classicHeard(player)
    for _, member in pairs(player:getPartyWithTrusts() or {}) do
        if member:getObjType() == xi.objType.TRUST then
            return true
        end
    end

    return false
end

-- read: custom/v2/words.lua (2026-12-12: the words after the spell were skipped, so "sleep well everyone" was cast as Sleep)
local function spellRequest(player, read)
    local bots = {}
    for _, member in pairs(xi.bots.lineParty(player, 'act') or player:getPartyWithTrusts() or {}) do
        if
            member:getZoneID() == player:getZoneID() and
            member:getObjType() == xi.objType.PC and
            BotIsBot(member:getID()) and
            member:isAlive()
        then
            bots[#bots + 1] = member
        end
    end

    if #bots == 0 then
        return false
    end

    -- who it is for: the member named, or you; (2026-12-06, parity audit: group targets, as the mates' "haste all") "all",
    -- "us", "everyone", "party": every party member here in turn
    local asked, spellId, spellName = read.asked, read.id, read.name
    local target = read.who or player
    local group = read.group or read.everyone

    -- (v0.3.3, G1/G16) a squad mate took this request (or the same one is on its way): one answerer, one cast
    local squad = xi.v2.party
    if
        squad ~= nil and
        squad.requestTaken ~= nil and
        squad.requestTaken(player, spellId, target)
    then
        return true
    end

    -- An avatar is one order per Summoner. A group spell would repeat the call for every party member.
    local okSmn, smn = pcall(require, 'modules/custom/lua/squad_summoner')
    local avatar = okSmn and type(smn) == 'table' and smn.indexOf and smn.indexOf(read.key)
    if avatar and petsMod and petsMod.orderAvatar and read.who == nil and read.foe == nil then
        local took = false
        local leaderId = player:getID()
        for _, member in ipairs(asked and { asked } or bots) do
            if
                member:getMainJob() == xi.job.SMN and
                member:getLocalVar('GAMBIT_LEADER') == leaderId and
                member:checkDistance(player) <= xi.v2.requests.REACH and
                requestCanCast(member, spellId)
            then
                xi.v2.requests.whenFree(member, function(b)
                    local leader = GetPlayerByID(leaderId)
                    if
                        not leader or b:getZoneID() ~= leader:getZoneID() or
                        b:getLocalVar('GAMBIT_LEADER') ~= leaderId or
                        not xi.bots.partyMember(leaderId, b:getID()) or
                        b:checkDistance(leader) > xi.v2.requests.REACH
                    then
                        return 'stop'
                    end

                    if xi.v2.requests.busy(b) then
                        return false
                    end

                    if
                        requestCanCast(b, spellId) and not b:hasRecast(xi.recast.MAGIC, spellId) and
                        petsMod.orderAvatar(b, avatar)
                    then
                        answer(b, 4, string.format('ok, %s', spellName))
                        return true
                    end

                    return false
                end, function(b)
                    answer(b, 4, string.format("can't call %s right now", spellName))
                end, xi.v2.requests.busy)
                took = true
                if not group then
                    break
                end
            end
        end

        if took then
            return true
        end
    end

    -- (v0.3.3, G9) a Raise goes on someone who is knocked out. "raise" with nobody named means the first fallen member of your party; a standing
    -- target is no Raise. Before the bot said "sure, raise coming" and cast it at you standing there.
    local kind = type(SquadSpellKind) == 'function' and SquadSpellKind(spellId) or ''
    if
        kind == 'dead' and squad ~= nil and squad.requestsOn ~= nil and squad.requestsOn(player)
    then
        if target == player and player:isAlive() then
            for _, member in pairs(xi.bots.lineParty(player, 'on') or player:getParty() or {}) do
                if
                    target == player and
                    member:getObjType() == xi.objType.PC and
                    member:isDead() and
                    member:getZoneID() == player:getZoneID()
                then
                    target = member
                end
            end
        end

        if target:isAlive() then
            if asked then
                asked:timer(math.random(800, 1600), function(b)
                    answer(b, 4, target:getID() == player:getID() and 'you are standing, nobody needs a raise' or (target:getName() .. ' is standing'))
                end)
            end

            return true
        end
    end

    -- (v0.3.3, G6) a spell that only works on its caster (Warp, Escape, Reraise, Utsusemi) cannot be put on you: no "sure, warp coming" and a cast the
    -- server refuses. A bot you named says so; a general request stays quiet like any request nobody can do.
    if
        kind == 'self' and squad ~= nil and squad.requestsOn ~= nil and squad.requestsOn(player)
    then
        if asked then
            asked:timer(math.random(800, 1600), function(b)
                answer(b, 4, spellName .. ' only works on myself')
            end)
        end

        return true
    end

    -- (2026-12-12) an attack spell goes on what you target, as Classic squad mates cast it: it was sent at you, and refused
    local enemy = kind == 'enemy'
    if enemy then
        target = read.foe
        if target == nil and read.vague then
            return false
        elseif target == nil then
            if asked or not classicHeard(player) then
                answer(asked or bots[1], 4, 'no enemy targeted for ' .. spellName)
            end

            return true
        end

        group = false
    end

    -- (2026-12-12) "all stone": every one that can, as Classic squad mates; one of them answers
    if enemy and read.everyone then
        local casters = {}
        for _, bot in ipairs(bots) do
            if requestCanCast(bot, spellId) and bot:checkDistance(target) <= xi.v2.requests.REACH then
                casters[#casters + 1] = bot
            end
        end

        for n, bot in ipairs(casters) do
            local run =
            {
                casterId = bot:getID(), playerId = player:getID(), spellId = spellId, spellName = spellName,
                queue = { target:getID() }, index = 1, tries = 0, rescanned = true, enemy = true, still = read.add and xi.v2.words.isAdd or nil,
            }
            local st = state[run.casterId] or {}
            state[run.casterId] = st
            st.partyWait = os.time() + 6
            xi.v2.requests.hold(bot)
            requestLog('%s asks %s of everyone, %s on %s', player:getName(), spellName, bot:getName(), target:getName())
            requestBegin(run.casterId, function()
                requestRun(run)
            end)

            if n == 1 then
                bot:timer(math.random(700, 1500), function(b)
                    answer(b, 4, string.format('%s on %s', spellName, target:getName()))
                end)
            end
        end

        if #casters > 0 then
            return true
        end
    end

    local caster, why, far = nil, nil, nil
    for _, bot in ipairs(asked and { asked } or bots) do
        local ok, reason = requestCanCast(bot, spellId)
        if ok and bot:checkDistance(target) <= 20 then
            -- (2026-12-12) the first one that is free; else the first one that can
            local bst = state[bot:getID()]
            local free = not xi.bots.isCasting(bot) and not (bst and bst.requestBusy)
            if caster == nil or free then
                caster = bot
            end

            if free then
                break
            end
        elseif ok and far == nil and bot:checkDistance(target) <= 50 then
            far = bot -- (2026-12-06, parity audit B9: a mate walks in to a target out of reach; a bot does too)
        end

        why = why or reason
    end

    if not caster and far then
        local st = state[far:getID()] or {}
        state[far:getID()] = st
        st.partyWait = os.time() + 10
        BotFollow(far:getID(), target, 8)
        claimForRequest(far, spellId, { target }, 10)
        far:timer(math.random(700, 1500), function(b)
            answer(b, 4, 'on my way, ' .. spellName .. ' in a moment')
        end)

        local playerId, targetId, targetName = player:getID(), target:getID(), target:getID() == player:getID() and 'you' or target:getName()
        far:timer(5000, function(b)
            -- (2026-12-06 review) looked up again: a handle kept in a timer can outlive its entity (a zone, a dismissed mate)
            local t = enemy and xi.v2.requests.mob(b, targetId) or xi.bots.partyMember(playerId, targetId)
            if t and b:isAlive() and t:isAlive() and b:checkDistance(t) <= 20 then
                BotCast(b:getID(), spellId, t)
            else
                answer(b, 4, "can't get to " .. targetName)
            end
        end)

        return true
    end

    if not caster and read.vague then
        return false
    elseif not caster then
        -- the bot you named answers "can't"; a general request nobody can do: one of them, once (2026-12-12: it stayed quiet)
        local speaker = asked or (not classicHeard(player) and bots[1]) or nil
        if speaker then
            -- (2026-12-18, Discord Jaymz) silenced: says so
            local line = ({ job = "can't cast " .. spellName .. ' on this job', mp = 'not enough mp for that',
                            recast = 'not ready yet, gimme a sec', unknown = "don't have " .. spellName,
                            silenced = "i'm silenced, can't cast " .. spellName })[why or 'far'] or
                'too far away for ' .. spellName
            speaker:timer(math.random(800, 1600), function(b)
                answer(b, 4, line)
            end)
        end

        return true
    end

    -- (v0.3.3, G11; extras: !sqreq more on) one price for a Teleport: a bot white mage that you shout for asks for gil, and the same Teleport asked in
    -- party chat was free. Asked in party chat it now costs what the shout would have, paid when it casts.
    if
        squad ~= nil and
        xi.v2.party.alliancesOn() and -- (2026-12-14: the whitelist line in v2/party.lua came with alliances; off, as before)
        squad.requestsMore ~= nil and
        squad.requestsMore(player) and
        teleOk and
        tele ~= nil and
        tele.priceForSpell ~= nil
    then
        local fee, crag = tele.priceForSpell(spellId)
        -- A body handing its gains to this owner would immediately refund the
        -- fare as loot. Keep normal rates for independent casters and Era.
        local member = xi.v2.member
        local returnsFare =
            fee ~= nil and member and member.heldBy and member.perk and
            member.heldBy(caster) == player:getID() and member.perk(caster, 'noShare') and
            not (xi.hardcore and xi.hardcore.mode and xi.hardcore.mode(player) == xi.hardcore.ERA)
        if fee ~= nil and not returnsFare then
            if player:getGil() < fee then
                caster:timer(math.random(800, 1600), function(b)
                    answer(b, 4, 'Teleport-' .. crag .. ' is ' .. fee .. ' gil from me, you need that first')
                end)

                return true
            end

            player:delGil(fee)
            caster:addGil(fee)
            spellName = spellName .. ' (' .. fee .. ' gil)'
        end
    end

    if not enemy and squad ~= nil and squad.requestClaim ~= nil then -- (an attack spell asked again is a new one)
        squad.requestClaim(player, spellId, target)
    end

    local st = state[caster:getID()] or {}
    state[caster:getID()] = st
    st.partyWait = os.time() + 6 -- (its own party play waits for this cast)
    xi.v2.requests.hold(caster) -- (2026-12-12: and its own gambit rules, from now: they started a song before the request's timer ran)
    local forYou = target:getID() == player:getID()
    -- (2026-12-07, manual test: "protectra" was answered and never cast) a spell that only goes on its caster and reaches the
    -- party around it (Protectra, Shellra, the Bar-ra spells, a song) is cast on the bot itself, next to you (requestArea)
    if type(SquadSpellOnCaster) == 'function' and SquadSpellOnCaster(spellId) then
        st.requestUntil = os.time() + 3
        claimForRequest(caster, spellId, { caster }, 10)
        requestLog('%s asks %s, %s: an area spell from %s (%.0f yalms from you)', player:getName(), spellName, caster:getName(),
            caster:getName(), caster:checkDistance(player))
        caster:timer(math.random(700, 1500), function(b)
            answer(b, 4, string.format('sure, %s for everyone near me', spellName))
        end)

        local casterId, playerId = caster:getID(), player:getID()
        requestBegin(casterId, function()
            local c = GetPlayerByID(casterId)
            local now = os.time()
            if c then
                requestArea(casterId, playerId, spellId, spellName, now)
            end
        end)

        return true
    end

    if group then
        -- one cast per member, the asker first, worked down one at a time (requestRun)
        local list = { player }
        for _, member in pairs(xi.bots.lineParty(player, 'on') or player:getPartyWithTrusts() or {}) do
            if
                member:getID() ~= player:getID() and member:isAlive() and member:getZoneID() == player:getZoneID()
            then
                list[#list + 1] = member
            end
        end

        local queue, names = {}, {}
        for _, member in ipairs(list) do
            queue[#queue + 1] = member:getID()
            names[#names + 1] = member:getName()
        end

        st.partyWait = os.time() + 6 * #list + 4
        st.requestUntil = os.time() + 12
        claimForRequest(caster, spellId, list, 6 * #list + 10)
        requestLog('%s asks %s for everyone, %s: %s', player:getName(), spellName, caster:getName(), table.concat(names, ', '))
        caster:timer(math.random(700, 1500), function(b)
            answer(b, 4, 'sure, ' .. spellName .. ' on everyone')
        end)

        local okS, spell = pcall(GetSpell, spellId)
        local run =
        {
            casterId = caster:getID(), playerId = player:getID(), spellId = spellId, spellName = spellName, queue = queue,
            index = 1, tries = 0, effect = okS and spell and xi.effect[REQUEST_FAMILY_EFFECT[spell:getSpellFamily()] or ''] or nil,
        }
        requestBegin(run.casterId, function()
            local c = GetPlayerByID(run.casterId)
            if c then
                requestRun(run)
            end
        end)

        return true
    end

    -- (one target: the same runner, so it waits its turn behind another request, stands up and waits out the recast)
    claimForRequest(caster, spellId, { target }, 20)
    requestLog('%s asks %s on %s, %s (%.0f yalms)', player:getName(), spellName, target:getName(), caster:getName(), caster:checkDistance(target))
    caster:timer(math.random(700, 1500), function(b)
        answer(b, 4, forYou and ('sure, ' .. spellName .. ' coming') or (spellName .. ' on ' .. target:getName()))
    end)

    local okS, spell = pcall(GetSpell, spellId)
    local run =
    {
        casterId = caster:getID(), playerId = player:getID(), spellId = spellId, spellName = spellName, queue = { target:getID() },
        index = 1, tries = 0, rescanned = true,
        effect = okS and spell and xi.effect[REQUEST_FAMILY_EFFECT[spell:getSpellFamily()] or ''] or nil,
        -- (2026-12-09 test: "raise Mayaya" was taken, then Mayaya skipped as knocked out) a Raise goes on a fallen member
        dead = target:isDead(),
        enemy = enemy,
        still = read.add and xi.v2.words.isAdd or nil,
    }
    if run.dead then
        xi.bots.raiseDue(target, 20) -- (the request may wait its turn behind another one)
    end

    requestBegin(run.casterId, function()
        local c = GetPlayerByID(run.casterId)
        if c then
            requestRun(run)
        end
    end)

    return true
end

-- (2026-12-06, parity audit: ability requests, as the mates' "provoke", "2hr") a job ability by name ("provoke", "berserk",
-- "sneak attack"), or "2hr" / "sp" for the main job's one-hour ability: a bot you named, else the first bot that can use it now.
-- An ability for the enemy goes on what you fight.
local ONE_HOUR = { 'MIGHTY_STRIKES', 'HUNDRED_FISTS', 'BENEDICTION', 'MANAFONT', 'CHAINSPELL', 'PERFECT_DODGE', 'INVINCIBLE',
    'BLOOD_WEAPON', 'FAMILIAR', 'SOUL_VOICE', 'EAGLE_EYE_SHOT', 'MEIKYO_SHISUI', 'MIJIN_GAKURE', 'SPIRIT_SURGE', 'ASTRAL_FLOW',
    'AZURE_LORE', 'WILD_CARD', 'OVERDRIVE' }
-- read: custom/v2/words.lua ("provoke", "Sten provoke Ouryu", "all 2hr")
local function abilityRequest(player, read)
    local bots, named, everyone = {}, read.asked, read.everyone
    for _, member in pairs(xi.bots.lineParty(player, 'act') or player:getParty() or {}) do
        if
            member:getObjType() == xi.objType.PC and
            BotIsBot(member:getID()) and
            member:isAlive() and
            member:getZoneID() == player:getZoneID()
        then
            bots[#bots + 1] = member
        end
    end

    if #bots == 0 then
        return false
    end

    local oneHour = read.key == '2HR'
    local requester = player:getID()
    local foeId, whoId = read.foe and read.foe:getID() or nil, read.who and read.who:getID() or nil
    local walkOrder, stealTargets = {}, {}

    local okD, jaData = pcall(require, 'modules/custom/lua/squad_ja_jobs_data')
    local canUse = xi.v2.requests.canUseAbility

    -- (2026-12-14, Discord Jaymz: "steal" only worked when the mate already stood beside the monster) out of the ability's
    -- reach (ability_state.cpp: its range and both hitboxes) it walks there first; then back to its own place, as after a
    -- spell you asked for. One you told to stay does not. -> true while it walks, 'stay' when it may not
    local function walkTo(b, target, id)
        local range = xi.v2.requests.abilityRange(GetAbility(id))
        local bst = state[b:getID()]
        if range <= 0 or bst == nil then
            return false
        end

        local reach = range + b:getHitboxSize() + target:getHitboxSize()
        if b:checkDistance(target) <= reach then
            if bst.requestWalk ~= nil then
                bst.requestWalk, bst.requestUntil = nil, math.max(bst.requestUntil or 0, os.time() + 2) -- (it stands for it)
                bst.requestWalker = nil
                BotStop(b:getID())
            end

            return false
        elseif bst.mode == 'stay' then
            return 'stay'
        end

        if bst.resting then
            bst.resting = nil
            BotHeal(b:getID(), false)
        end

        bst.requestWalk = os.time() + 3
        bst.requestWalker = walkOrder
        bst.requestUntil = math.max(bst.requestUntil or 0, bst.requestWalk)
        BotFollow(b:getID(), target, math.max(0.5, reach - 1))
        return true
    end

    -- on the monster or the member you named; a monster's own ability else on what the bot fights, or what you target
    local function use(botId, id, b)
        local target = b
        if id == xi.jobAbility.STEAL then
            -- A plain order initially prefers the thief's fight. Once the
            -- thief starts walking, keep that choice even if combat switches.
            local leader = GetPlayerByID(requester)
            local together = leader and b:getZoneID() == leader:getZoneID() and xi.bots.partyMember(requester, botId)
            if not stealTargets[botId] then
                local current = not read.named and not read.inferredSteal and b:getTarget()
                stealTargets[botId] = current and current:getID() or foeId
            end

            local wanted = stealTargets[botId]
            if read.inferredSteal then
                target = together and xi.v2.words.stealAttacker(leader) or nil
            else
                target = together and wanted and xi.v2.requests.mob(b, wanted) or nil
            end

            if target == nil or target:getID() ~= wanted or not target:isAlive() or
                target:getZoneID() ~= b:getZoneID() or target:getUntargetable() then
                -- Losing the target ends this order. Leave a newer walk or spell request alone.
                local bst = state[botId]
                if bst and bst.requestWalker == walkOrder then
                    if bst.requestWalk and bst.requestWalk > os.time() and not bst.requestBusy then
                        BotStop(botId)
                        if bst.requestUntil == bst.requestWalk then
                            bst.requestUntil = nil
                        end
                    end

                    bst.requestWalk, bst.requestWalker = nil, nil
                end

                walkOrder[botId] = true
                if together then
                    answer(b, 4, 'target changed, pick one for steal')
                end

                return 'stop'
            end
        elseif foeId ~= nil and (type(BotAbilityNeedsEnemy) ~= 'function' or BotAbilityNeedsEnemy(id)) then
            target = not read.named and b:getTarget() or xi.v2.requests.mob(b, foeId)
            if target == nil or not target:isAlive() then
                return false
            end
        elseif whoId ~= nil then
            target = xi.bots.partyMember(player:getID(), whoId) or b
        end

        if type(BotAbilityNeedsEnemy) == 'function' and BotAbilityNeedsEnemy(id) then
            local mob = target:getID() ~= botId and target or b:getTarget() -- (BotAbility aims at what it fights)
            local walks = mob ~= nil and walkTo(b, mob, id)
            if walks then
                return false, walks == 'stay' and 'stay' or 'far'
            end
        end

        return BotAbility(botId, id, target)
    end

    local E = { use = use, busy = function(b)
        local bst = state[b:getID()]
        return bst ~= nil and bst.requestBusy ~= nil
    end }
    local function beastInRange(leader, bot)
        if bot:getZoneID() ~= leader:getZoneID() or bot:checkDistance(leader) > xi.v2.requests.REACH then
            return false
        end

        local mine, theirs = leader:getBattlefield(), bot:getBattlefield()
        if not mine or not theirs then
            return not mine and not theirs
        end

        return mine:getID() == theirs:getID() and mine:getArea() == theirs:getArea()
    end

    local function callingBeast(bot)
        return bot:getLocalVar('BOT_BEAST_PENDING') > os.time() and (xi.v2.requests.waiting[bot:getID()] or 0) > 0
    end

    local can, notReady, noEnemy, hasPet, pending, away = {}, false, false, false, false, false
    for n, bot in ipairs(named and { named } or bots) do
        local id = oneHour and xi.jobAbility[ONE_HOUR[bot:getMainJob()] or ''] or (not oneHour and read.id or nil)
        local ability = id and canUse(bot, id) and GetAbility(id) or nil
        if ability then
            local okR, onRecast = pcall(function()
                return bot:hasRecast(xi.recast.ABILITY, ability:getRecastID())
            end)

            -- (BotAbility aims an enemy-only ability at the monster the bot fights: one that fights nothing cannot use it)
            local needs = type(BotAbilityNeedsEnemy) == 'function' and BotAbilityNeedsEnemy(id)
            if id == xi.jobAbility.CALL_BEAST and not beastInRange(player, bot) then
                away = true
            elseif id == xi.jobAbility.CALL_BEAST and bot:getPet() ~= nil then
                hasPet = true
            elseif id == xi.jobAbility.CALL_BEAST and callingBeast(bot) then
                pending = true
            elseif okR and onRecast then
                notReady = true
            elseif needs and foeId == nil and bot:getTarget() == nil then
                noEnemy = true
            else
                local busy = not xi.v2.requests.free(bot) or E.busy(bot)
                can[#can + 1] = { bot = bot, botId = bot:getID(), id = id, recastId = ability:getRecastID(), busy = busy and 1 or 0,
                    idle = needs and bot:getTarget() == nil and 1 or 0, n = n }
            end
        end
    end

    -- (2026-12-12) a free one before one that is busy
    table.sort(can, function(a, b)
        if a.busy ~= b.busy then
            return a.busy < b.busy
        elseif a.idle ~= b.idle then
            return a.idle < b.idle -- (one that fights before one that does not)
        end

        return a.n < b.n
    end)

    -- (2026-12-12, blitz and the owner: what you ask for goes before the Gambits) its own rules wait, and it is tried until it
    -- starts: asked in the middle of a cast or a weapon skill it was refused without a word, after an "ok". One that could not
    -- after all: the next one that can.
    local playerId = player:getID()
    local function ask(n)
        local row = can[n]
        local function failed(b, why)
            local after = not everyone and can[n + 1] or nil
            local there = after ~= nil and xi.bots.partyMember(playerId, after.botId) or nil -- (looked up again: it may have left)
            if there ~= nil and there:isAlive() then
                after.bot = there
                ask(n + 1)
            else
                answer(b, 4, (why == 'far' and "can't get to it") or (why == 'stay' and "you told me to stay, i can't reach it") or
                    "can't do that right now")
            end
        end

        if row.id == xi.jobAbility.CALL_BEAST then
            -- One order can send at most one packet per member. A refused
            -- packet never counts as success or starts another retry loop.
            if callingBeast(row.bot) then
                return
            end

            local Q = xi.v2.requests
            local originalLeader = row.bot:getLocalVar('GAMBIT_LEADER')
            row.bot:setLocalVar('BOT_BEAST_PENDING', os.time() + Q.MOST_SECS + 2)
            local function clear(b)
                b:setLocalVar('BOT_BEAST_PENDING', 0)
                b:setLocalVar('BOT_BEAST_ORDER', 0)
            end

            local function refused(b)
                clear(b)
                failed(b)
                return 'stop'
            end

            Q.whenFree(row.bot, function(b)
                local leader = GetPlayerByID(playerId)
                if
                    not leader or not BotIsBot(b:getID()) or not beastInRange(leader, b) or
                    not xi.bots.partyMember(playerId, b:getID()) or
                    b:getLocalVar('GAMBIT_LEADER') ~= originalLeader
                then
                    clear(b)
                    return 'stop'
                end

                if b:getPet() then
                    clear(b)
                    answer(b, 4, 'my pet is already out')
                    return true
                end

                if not canUse(b, row.id) or b:hasRecast(xi.recast.ABILITY, row.recastId) then
                    return refused(b)
                end

                -- Poll only the controller gate. Never send a second ability packet.
                if type(BotCanAct) == 'function' and not BotCanAct(b:getID()) then
                    return false
                end

                if
                    originalLeader == playerId and b:getMainJob() == xi.job.BST and
                    b:getLocalVar('SQUAD_FREE_SUPPLIES') == 1 and b:getEquippedItem(xi.slot.AMMO) == nil
                then
                    b:setLocalVar('BOT_BEAST_ORDER', playerId)
                end

                local ok, err = pcall(xi.job_utils.beastmaster.checkCallBeast, b, b, GetAbility(row.id))
                if not ok or err ~= 0 then
                    return refused(b)
                end

                local sent, accepted = pcall(BotAbility, b:getID(), row.id, b)
                if not sent or not accepted then
                    return refused(b)
                end

                return 'look'
            end, refused, E.busy, function(b)
                clear(b)
                if b:isAlive() then
                    if b:getPet() then
                        answer(b, 4, 'ok, my pet is out')
                    else
                        failed(b)
                    end
                end

                return true
            end)
            return
        end

        local waits = xi.v2.requests.ability(row.bot, row.id, row.recastId, E, failed)
        row.bot:timer(math.random(300, 700), function(b)
            if not walkOrder[b:getID()] then
                answer(b, 4, waits and 'ok, right after this' or 'ok')
            end
        end)
    end

    for n = 1, everyone and #can or math.min(1, #can) do
        ask(n)
    end

    if #can > 0 then
        return true
    end

    -- (2026-12-12: only the bot you named said so) not for a name no job has, nor a word that is talk too ("ready?")
    local known = oneHour or (okD and type(jaData) == 'table' and jaData.abilities and jaData.abilities[read.id] ~= nil)
    local speaker = named or (known and not read.vague and not classicHeard(player) and bots[1]) or nil
    if speaker then
        speaker:timer(math.random(800, 1600), function(b)
            -- (2026-12-14) why: it is on recast, or there is nothing to use it on
            answer(b, 4, (notReady and (oneHour and 'not ready yet' or read.name .. " isn't ready yet")) or (noEnemy and 'no enemy targeted') or
                (pending and 'already calling a pet') or (away and 'too far away or in another battlefield') or
                (hasPet and (named and 'my pet is already out' or 'our pets are already out')) or
                (named and "can't do that right now") or 'none of us can do ' .. read.name .. ' right now')
        end)

        return true
    end

    return false
end

-- (2026-12-15, Discord "WS commands in party chat"; the owner: "Ja, bygg det") a weapon skill by name: "Lina fast blade",
-- "Sten raging axe <t>", "all fast blade". A bot you named, else the one that can use it now (the weapon skills it has and can
-- use with the weapon it holds: GetSquadWeaponSkillIds), one with 1000 TP and in a fight first. It waits for 1000 TP, and its
-- own weapon skills wait with it (custom/v2/requests.lua Q.weaponSkill); then it uses it on the monster it fights, or the one you
-- named, walking into reach as for a swing. read: custom/v2/words.lua (kind 'ws')
local function canWeaponSkill(bot, wsId)
    local ok, list = pcall(function()
        return GetSquadWeaponSkillIds(bot)
    end)

    for _, entry in ipairs(ok and type(list) == 'table' and list or {}) do
        if tonumber(entry.id) == wsId then
            return true
        end
    end

    return false
end

local function wsRequest(player, read)
    local bots, named, everyone = {}, read.asked, read.everyone
    -- (alliances) the members the line reaches (alliance_calls.lua: "pt2 fast blade"); nil outside such a line
    for _, member in pairs(xi.bots.lineParty(player, 'act') or player:getParty() or {}) do
        if
            member:getObjType() == xi.objType.PC and
            BotIsBot(member:getID()) and
            member:isAlive() and
            member:getZoneID() == player:getZoneID()
        then
            bots[#bots + 1] = member
        end
    end

    if #bots == 0 or read.id == nil then
        return false
    end

    local onSelf = xi.v2.words.SELF_WS ~= nil and xi.v2.words.SELF_WS[read.key] == true
    local foeId = read.foe and read.foe:getID() or nil
    local can, noEnemy = {}, false
    for n, bot in ipairs(named and { named } or bots) do
        if canWeaponSkill(bot, read.id) then
            if not onSelf and foeId == nil and bot:getTarget() == nil then
                noEnemy = true
            else
                can[#can + 1] = { bot = bot, botId = bot:getID(), ready = bot:getTP() >= 1000 and 0 or 1, idle = bot:getTarget() == nil and 1 or 0,
                    tp = bot:getTP(), n = n }
            end
        end
    end

    table.sort(can, function(a, b)
        if a.ready ~= b.ready then
            return a.ready < b.ready
        elseif a.idle ~= b.idle then
            return a.idle < b.idle
        elseif a.tp ~= b.tp then
            return a.tp > b.tp
        end

        return a.n < b.n
    end)

    local okJ, J = pcall(require, 'modules/custom/lua/squad_jobs')
    -- -> sent, why; nil when there is no enemy any more
    local function fire(b)
        local target = b
        if not onSelf then
            target = read.named and foeId ~= nil and xi.v2.requests.mob(b, foeId) or b:getTarget() or (foeId ~= nil and xi.v2.requests.mob(b, foeId)) or nil
            if target == nil or not target:isAlive() then
                return nil
            end

            local near = b:checkDistance(target) < 4
            if okJ and type(J) == 'table' and type(J.inSwingReach) == 'function' then
                near = J.inSwingReach(b, target)
            end

            if not near then
                local bst = state[b:getID()]
                if bst ~= nil and bst.mode == 'stay' and b:getTarget() == nil then
                    return false, 'stay'
                end

                BotFollow(b:getID(), target, MELEE_STOP)
                return false, 'far'
            end
        end

        return BotWeaponSkill(b:getID(), read.id, target) == true, 'refused'
    end

    local busy = function(b)
        local bst = state[b:getID()]
        return bst ~= nil and bst.requestBusy ~= nil
    end

    for n = 1, everyone and #can or math.min(1, #can) do
        local row = can[n]
        local waits = xi.v2.requests.weaponSkill(row.bot, fire, function(b, why)
            answer(b, 4, (why == 'tp' and 'never got to 1000 tp for ' .. read.name) or (why == 'far' and "can't get to it") or
                (why == 'stay' and "you told me to stay, i can't reach it") or "can't do " .. read.name .. ' right now')
        end, busy)
        row.bot:timer(math.random(300, 700), function(b)
            answer(b, 4, waits and ('ok, ' .. read.name .. ' at 1000 tp') or (not xi.v2.requests.free(b) and 'ok, right after this') or 'ok')
        end)
    end

    if #can > 0 then
        return true
    end

    -- nobody can: the one you named says why; else one says it, unless a Classic squad mate has answered
    local speaker = named or (not classicHeard(player) and bots[1]) or nil
    if speaker then
        speaker:timer(math.random(800, 1600), function(b)
            answer(b, 4, (noEnemy and 'no enemy targeted') or (named and "i can't use " .. read.name) or 'none of us can use ' .. read.name)
        end)

        return true
    end

    return false
end

-- (an item or a shot you asked for lets its own rules go on only when no spell request is left)
xi.v2.requests.busy = function(bot)
    local st = state[bot:getID()]
    return st ~= nil and st.requestBusy ~= nil
end

-- (Squadmates V2, 2026-12-26, Discord blitz) "elemental seal then sleepga": the same runner, for custom/v2/chain.lua. -> true when it was one
local function chainRequest(player, text)
    if xi.v2.chain == nil or xi.v2.chain.split(text) == nil then
        return false
    end

    local bots = {}
    for _, member in pairs(xi.bots.lineParty(player, 'act') or player:getPartyWithTrusts() or {}) do
        if
            member:getObjType() == xi.objType.PC and
            BotIsBot(member:getID()) and
            member:isAlive() and
            member:getZoneID() == player:getZoneID()
        then
            bots[#bots + 1] = member
        end
    end

    local ok, took = pcall(xi.v2.chain.order, player, text, bots, {
        canCast = requestCanCast, busy = xi.v2.requests.busy, run = requestRun, finish = requestEnd,
        begin = function(botId, start)
            state[botId] = state[botId] or {}
            requestBegin(botId, start)
        end,
        keep = function(bot) -- (its own rules, its walking about and its party play wait)
            local st = state[bot:getID()]
            xi.v2.requests.hold(bot)
            if st ~= nil then
                st.requestUntil, st.partyWait = os.time() + 12, math.max(st.partyWait or 0, os.time() + 3)
            end
        end,
        stand = function(bot)
            local st = state[bot:getID()]
            if (st == nil or not st.resting) and bot:getAnimation() ~= xi.animation.HEALING then
                return false
            end

            if st ~= nil then
                st.resting = nil
            end

            BotHeal(bot:getID(), false)
            return true
        end,
        claim = function(bot, spellId, target)
            claimForRequest(bot, spellId, { target }, 20)
        end,
        say = function(bot, line)
            answer(bot, 4, line)
        end,
        oneHour = function(bot)
            return ONE_HOUR[bot:getMainJob()]
        end,
    })
    if not ok then
        print('[bots] party request (then): ' .. tostring(took))
    end

    return ok and took == true
end

-- (Squadmates V2, 2026-12-12) the request runner above, for custom/v2/requests.lua. -> true (done), false, or the spell to ask for
-- may(bot), or nil: only the bots it says true for (2026-12-21: the camp's top-up)
local function bodyRequest(player, text, may)
    local bots = {}
    for _, member in pairs(xi.bots.lineParty(player, 'act') or player:getPartyWithTrusts() or {}) do
        if
            member:getObjType() == xi.objType.PC and
            BotIsBot(member:getID()) and
            member:isAlive() and
            member:getZoneID() == player:getZoneID() and
            (may == nil or may(member))
        then
            bots[#bots + 1] = member
        end
    end

    local ok, result = pcall(xi.v2.requests.spells, player, text, bots, {
        canCast = requestCanCast,
        busy = xi.v2.requests.busy,
        serves = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls.serves or nil, -- (alliances: a party's own caster)
        say = function(bot, line)
            answer(bot, 4, line)
        end,
        start = function(run, target)
            local caster = GetPlayerByID(run.casterId)
            local st = state[run.casterId] or {}
            state[run.casterId] = st
            claimForRequest(caster, run.spellId, { target }, 20)
            if run.dead then
                xi.bots.raiseDue(target, 20) -- (2026-12-19) it waits for it, also while the caster finishes something else
            end

            requestLog('%s asks %s on %s, %s (%.0f yalms)', player:getName(), run.spellName, target:getName(), caster:getName(), caster:checkDistance(target))
            requestBegin(run.casterId, function()
                requestRun(run)
            end)
        end,
    })
    if not ok then
        print('[bots] party request: ' .. tostring(result))
        return false
    end

    return result
end

-- "follow" or "stay" for one member (party chat). (2026-12-14) Either ends an "attack" order (xi.bots.memberOrder). With
-- alliances switched on "stay" is Hold here (a mark where you stand: partyOrder, alliance_marks.lua M.holdHere) and does
-- not come here
xi.bots.stayOrFollow = function(member, st, word)
    st.mode = word
    st.order = nil
    member:setLocalVar('SQUAD_ORDER_TARGET', 0)
end

-- (2026-12-14, the owner: each "pt2 stay" was answered "k, staying here" by the bots and again in character by the squad
-- chat; every such answer loads the local AI model) One answer per party line. The squad chat (squad.lua
-- xi.squad.onPartyChat, run before the bots by squad.cpp) waits a moment and asks xi.bots.lineTaken: a line is taken when
-- a bot is in your party or alliance and the bots' code did something with it (an order, a call, a spell, item or ability
-- request, job talk, shopping, selling, loot: every way out of the handlers but the party talk above and an order no bot
-- here took). Small talk that no code handled still goes to the squad chat. The line is compared by its letters and
-- digits (the two paths decode auto-translate phrases a little differently).
xi.bots.TALK_SECONDS = 5
local untakenLines = {} -- [player id] = { text = letters and digits, at = os.time() }

xi.bots.untaken = function(player, text)
    untakenLines[player:getID()] = { text = (string.lower(tostring(text or '')):gsub('[^%w]', '')), at = os.time() }
end

xi.bots.lineTaken = function(player, text)
    local seen = untakenLines[player:getID()]
    local key = string.lower(tostring(text or '')):gsub('[^%w]', '')
    if
        seen ~= nil and
        seen.text == key and
        os.time() - seen.at <= xi.bots.TALK_SECONDS
    then
        return false
    end

    local okA, members = pcall(function()
        return player:getAlliance() or player:getParty() or {}
    end)

    for _, member in pairs(okA and members or {}) do
        if member:getObjType() == xi.objType.PC and BotIsBot(member:getID()) then
            return true
        end
    end

    return false
end

-- (2026-12-16, Discord blitz) the camp's top-up asks the bodies' healers for a cure through this (squad.lua SQUAD_CAMPX.topUp): only
-- the spell request, none of partyOrder's other readings or party talk
xi.bots.bodyRequest = function(player, text, may)
    return bodyRequest(player, text, may)
end

xi.bots.partyOrder = function(player, text)
    -- (alliances, 2026-12-13) the raid calls ("hold", "pt2 hold melee", "tank swap", "kill <t>": alliance_calls.lua) come first.
    -- It also takes the words below when an alliance is formed or a who-word is in front ("pt2 follow"), and hands them
    -- back (xi.bots.partyWords) with the members the line reaches. In one party, with none of that, it says no at once
    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    if calls ~= nil and calls.line(player, text) then
        return
    end

    -- (v0.3.3, G1) a line a squad mate already took is not answered a second time, by a spell request or by chatter
    if xi.v2.party ~= nil and xi.v2.party.lineTaken ~= nil and xi.v2.party.lineTaken(player, text) then
        return
    end

    -- (2026-12-26) "X then Y" before anything reads only the first half of it
    if chainRequest(player, text) then
        return
    end

    -- (Squadmates V2, 2026-12-12, the owner) "/p X <item> [Y]": a bot of your party uses an item (custom/v2/items.lua). An
    -- item named with two words or more goes before the spells: "sleep bolt" was answered as the spell Sleep
    local function itemRequest(least)
        local v2items = xi.v2 ~= nil and rawget(xi.v2, 'items') or nil
        if v2items == nil or type(v2items.partyRequest) ~= 'function' then
            return false
        end

        local okI, took = pcall(v2items.partyRequest, player, text, least)
        if not okI then
            print('[bots] item request: ' .. tostring(took))
        end

        return okI and took == true
    end

    if itemRequest(2) then
        return
    end

    -- (Squadmates V2, 2026-12-12) Classic's words, several spells in one line, a free caster first (custom/v2/requests.lua); a
    -- spell it has no word for, an ability or an order: one reading for all of them (custom/v2/words.lua)
    local function readLine(words)
        local okR, read = pcall(xi.v2.words.read, player, words)
        if not okR then
            print('[bots] party line: ' .. tostring(read))
        end

        return okR and read or nil
    end

    local line = xi.v2.words.expand(text) -- ("c2", "sleep2")
    local asked = bodyRequest(player, line)
    -- (2026-12-15) the session record: what the line was read as
    local record = rawget(xi, 'record')
    record = record ~= nil and next(record.sessions) ~= nil and record or nil
    if asked == true then
        if record ~= nil then
            record.read(player, 'a request to a member (job, gear, body)')
        end

        return
    end

    local read = readLine(type(asked) == 'string' and asked or line)
    if read ~= nil and read.again ~= nil then -- ("cure him": the same line with the name in it)
        if bodyRequest(player, read.again) == true then
            return
        end

        read = readLine(read.again)
    end

    if record ~= nil then
        local reading = 'not a call: passed to chat'
        if read ~= nil and read.problem ~= nil then
            reading = string.format('a request it cannot do: %s', read.problem)
        elseif read ~= nil then
            reading = string.format('%s %s', tostring(read.kind), tostring(read.key or read.name or ''))
        end

        record.read(player, reading)
    end

    if read ~= nil and read.problem ~= nil then
        local speaker = read.asked
        for _, member in pairs(calls ~= nil and calls.party(player, 'act') or player:getParty() or {}) do
            if speaker == nil and member:getObjType() == xi.objType.PC and BotIsBot(member:getID()) and member:getZoneID() == player:getZoneID() then
                speaker = member
            end
        end

        if speaker ~= nil then
            speaker:timer(math.random(700, 1500), function(b)
                answer(b, 4, read.problem)
            end)
        end

        return
    end

    if (read ~= nil and read.kind == 'spell' and spellRequest(player, read)) or itemRequest() then
        return
    end

    if read ~= nil and read.kind == 'ability' and abilityRequest(player, read) then
        return
    end

    if read ~= nil and read.kind == 'ws' and wsRequest(player, read) then
        return
    end

    local word = read ~= nil and read.kind == 'order' and read.key or nil
    -- (2026-12-15) a line that is nearly a call, or names Reraise: one plain answer, nothing done, the squad chat stays quiet
    -- (alliance_calls.lua C.nearMiss)
    if
        word == nil and
        calls ~= nil and
        type(calls.nearMiss) == 'function' and
        calls.nearMiss(player, text)
    then
        if record ~= nil then
            record.read(player, 'nearly a call, or about Reraise: answered by the server, nothing done')
        end

        return
    end

    if word == nil then
        xi.bots.untaken(player, text) -- (no bot code took the line: the squad chat may answer it)
        -- not an order: party talk (a bot may answer). Any bot that hears the line ('on'), not only the speaker's own
        -- members ('act'): with two players in a party, chatter stays the party's, as before; a call is the caller's
        if talk then
            local list = {}
            for _, member in pairs(calls ~= nil and calls.party(player, 'on') or player:getParty() or {}) do
                if member:getObjType() == xi.objType.PC and BotIsBot(member:getID()) and member:getZoneID() == player:getZoneID() then
                    list[#list + 1] = member
                end
            end

            talk.onParty(player, text or '', list)
        end

        return
    end

    -- (2026-12-14, the owner: one concept, marks) with alliances switched on, "stay" is Hold here: a mark where you stand (the
    -- game names it A, B, C ...), and the members the line reached go to it and hold it (alliance_marks.lua M.holdHere). One
    -- answers. Switched off: upstream's "stay", they stop where they are (below)
    local marks = xi.alliance ~= nil and type(xi.alliance.marks) == 'table' and xi.alliance.marks or nil
    if
        word == 'stay' and
        marks ~= nil and
        type(marks.holdHere) == 'function' and
        xi.v2.party.alliancesOn()
    then
        local list = {}
        for _, member in pairs(calls ~= nil and calls.party(player, 'act') or player:getParty() or {}) do
            if
                member:getObjType() == xi.objType.PC and
                BotIsBot(member:getID()) and
                (read.asked == nil or read.asked:getID() == member:getID())
            then
                list[#list + 1] = member
                local st = state[member:getID()] or {}
                state[member:getID()] = st
                xi.bots.stayOrFollow(member, st, 'follow')
            end
        end

        if #list == 0 then
            xi.bots.untaken(player, text)
            return
        end

        if calls ~= nil and type(calls.attackPrimary) == 'function' and read.asked == nil then
            calls.attackPrimary(player, 'stay', nil, list) -- (Hold here ends an attack for everyone, and the primary target it set)
        end

        local okH, said, problem = pcall(marks.holdHere, player, list, nil)
        local line = okH and (said or problem) or 'cannot take a position here now'
        list[1]:timer(math.random(500, 1500), function(b)
            answer(b, 4, line)
        end)

        return
    end

    -- (2026-12-15, the owner: "on it" only when it is on it) an attack order that cannot be carried out is not given: one member
    -- says why, nobody moves
    local attackLine = 'on it'
    -- (2026-12-23, Discord Hasuko: "(Meursault) on it" after every Attack button) the order came from a command or a button
    -- (xi.bots.commandOrder), not from a line typed in party chat: it is carried out the same, and nobody answers it there
    local silent = xi.bots.orderSilent == true
    -- (2026-12-17, review) "stop" for everyone ends a !squad attack too (Classic mates read it)
    if
        word == 'stop' and
        read.asked == nil and
        calls ~= nil and
        type(calls.forEveryone) == 'function' and
        calls.forEveryone() and
        calls.plansOn(player)
    then
        player:setLocalVar('SQUAD_ATTACK_TARGET', 0)
    end

    if word == 'attack' and read.foe ~= nil and xi.v2.party.alliancesOn() then
        local why = xi.bots.orderProblem(player, read.foe)
        if why ~= nil then
            for _, member in pairs(calls ~= nil and calls.party(player, 'act') or player:getParty() or {}) do
                if
                    why ~= nil and
                    member:getObjType() == xi.objType.PC and
                    BotIsBot(member:getID()) and
                    (read.asked == nil or read.asked:getID() == member:getID())
                then
                    local line = string.format('%s.', why)
                    member:timer(math.random(500, 1500), function(b)
                        answer(b, 4, line)
                    end)

                    why = nil
                end
            end

            if record ~= nil then
                record.read(player, 'an attack order that cannot be carried out: answered why, nothing done')
            end

            return
        end

        player:setLocalVar('ORDER_DROP_SAID', 0)
        -- (2026-12-15) the player's word goes first: an attack order on a kited monster ends the kite (alliance_marks.lua
        -- M.release), and the answer says so
        local marks = xi.alliance ~= nil and xi.alliance.marks or nil
        if marks ~= nil and type(marks.release) == 'function' and marks.release(player, read.foe) then
            attackLine = 'on it, kite off'
        end
    end

    -- (v0.3.3, G18) every bot obeys, one of them answers: five "k, following" for one "follow" was five lines for one order
    local answered = false
    local obeyed = false
    local attackers = {} -- (2026-12-14: the members an "attack" reached, whose hold it ends)
    local oneVoice = xi.v2.party ~= nil and xi.v2.party.requestsOn ~= nil and xi.v2.party.requestsOn(player)
    for _, member in pairs(calls ~= nil and calls.party(player, 'act') or player:getParty() or {}) do
        local id = member:getID()
        if
            member:getObjType() == xi.objType.PC and
            BotIsBot(id) and
            (read.asked == nil or read.asked:getID() == id)
        then
            local st = state[id] or {}
            state[id] = st
            obeyed = true
            local letGo = false -- ("release" sent its avatar home)
            if word == 'follow' or word == 'stay' then
                xi.bots.stayOrFollow(member, st, word)
            end

            if word == 'stay' then
                BotStop(id)
            elseif word == 'release' then
                if member:isDead() then
                    st.releaseNow = true -- (the dead branch of its brain sends it to its Home Point)
                elseif petsMod and petsMod.orderRelease then
                    local okL, gone = pcall(petsMod.orderRelease, member, st) -- (2026-12-21) a living Summoner: its avatar
                    letGo = okL and gone == true
                end
            elseif word == 'stop' then
                st.attacking, st.order = nil, nil
                member:setLocalVar('SQUAD_ORDER_TARGET', 0)
                BotAttackOff(id)
                BotStop(id)
                if petsMod and petsMod.heel then
                    pcall(petsMod.heel, member, st) -- (2026-12-21) and its pet, which fought on alone
                end

                if not xi.bots.stopMember(player, member, st) then
                    member:setLocalVar('SQUAD_FIGHT_ON_HOLD', os.time() + 30) -- (2026-12-12: as !squad stop, or "Defend the party" sends it back)
                end
            elseif word == 'attack' then
                local t = read.foe
                if t then
                    member:setLocalVar('SQUAD_FIGHT_ON_HOLD', 0)
                    st.attacking, st.stopped = t:getID(), nil
                    -- (it holds until the monster is dead or "stop": xi.bots.memberOrder; with alliances switched off it is
                    -- the one-off order of the release before them)
                    if xi.v2.party.alliancesOn() then
                        st.order = t:getID()
                        member:setLocalVar('SQUAD_ORDER_TARGET', t:getTargID())
                        st.lift = t:getID()
                    end

                    -- (2026-12-21, Discord mark devlin) not one that is down, in another zone or on its way between two: the
                    -- order is kept, and it takes it when it is back (as !squad attack: xi.bots.squadOrder)
                    if member:isAlive() and member:getZoneID() == player:getZoneID() then
                        BotAttack(id, t)
                        BotFollow(id, t, MELEE_STOP)
                    end

                    attackers[#attackers + 1] = member
                    -- (alliances, 2026-12-14) a member resting after a Raise is called in by "attack"
                    local form = xi.alliance and xi.alliance.form
                    if type(form) == 'table' and type(form.callIn) == 'function' then
                        form.callIn(member)
                    end
                end
            end

            member:timer(math.random(500, 1500), function(b)
                local line = ({ follow = 'k, following', stay = 'k, staying here', stop = 'stopping', attack = attackLine,
                                release = (b:isDead() and 'ok, see you back in town') or (letGo and 'ok, no avatar for a minute') or nil })[word]
                if line and not silent and not (oneVoice and answered) then
                    answered = true
                    answer(b, 4, line)
                end
            end)
        end
    end

    if not obeyed then
        xi.bots.untaken(player, text) -- (an order no bot here took: a Classic squad mate's, the squad chat may answer it)
    end

    -- (2026-12-17, the owner) an attack lifts the holds of the members it reached, for that monster, until the order ends
    -- (alliance.lua A.liftOf); a "hold" said after it stops its damage. At once, not at the alliance's next second
    local ally = xi.alliance
    if #attackers > 0 and ally ~= nil and type(ally.refresh) == 'function' then
        ally.refresh(player, attackers)
    end

    -- (alliances, 2026-12-17, the owner) an attack for everyone also sets the primary target; stop and follow for everyone
    -- end the one it set (alliance_calls.lua C.attackPrimary)
    if word ~= nil and calls ~= nil and type(calls.attackPrimary) == 'function' and read.asked == nil then
        calls.attackPrimary(player, word, read.foe, attackers)
    end
end

-- (alliances, 2026-12-13) the handler itself, for alliance_calls.lua (bots_live_jobtalk.lua wraps partyOrder later)
xi.bots.partyWords = xi.bots.partyOrder

-- (2026-12-23, Discord Hasuko: every press of the Squads menu's Attack button was answered "on it" in party chat by one
-- of the squadmates, in a voice that is not theirs) "attack" or "stop" from a command or a button (!squad attack, !squad
-- stop: squad.lua): the order goes the way the same word in party chat goes, through whatever reads party chat first
-- (the raid calls, job talk), and it is carried out the same. Nobody answers it in party chat: the command says its own
-- line ("Your squad attacks the ..."), and nothing was typed for a member to answer. An order that cannot be carried
-- out is still answered with the reason. The mark is read once, when the handler starts (its answers are said a moment
-- later), and put back however the handler ends.
xi.bots.commandOrder = function(player, word)
    local before = xi.bots.orderSilent
    xi.bots.orderSilent = true
    local ok, err = pcall(xi.bots.partyOrder, player, word)
    xi.bots.orderSilent = before
    if not ok then
        print('[bots] command order: ' .. tostring(err))
    end

    return ok
end

-- (2026-11-23, Yenkei) !squad attack / !squad stop (squad.lua) order the bot players in your party too, as "attack" /
-- "stop" in party chat do. Returns how many bots took the order.
-- (2026-11-27, SprinklesAK: "bots in my party never reply to party chat") This was a second xi.bots.partyOrder, and it
-- replaced the one above: since 2026-11-23 your party chat reached this function instead, so bot players in your
-- party did not talk back, did not take "follow" / "stay" / "release", and did not cast what you asked for. It has
-- its own name now; party chat goes to the handler above again.
xi.bots.squadOrder = function(player, word, mob)
    local n = 0
    -- (alliances, 2026-12-15) !squad attack on a kited monster ends the kite, as "attack" in party chat does
    local marks = xi.alliance ~= nil and xi.alliance.marks or nil
    if
        word == 'attack' and
        mob ~= nil and
        xi.v2.party.alliancesOn() and
        marks ~= nil and
        type(marks.release) == 'function'
    then
        marks.release(player, mob)
    end

    if word == 'attack' and xi.v2.party.alliancesOn() then
        xi.bots.newSquadAttack(player, mob)
    end

    for _, member in pairs(player:getParty() or {}) do
        local id = member:getID()
        if member:getObjType() == xi.objType.PC and BotIsBot and BotIsBot(id) and member:getZoneID() == player:getZoneID() and member:isAlive() then
            local st = state[id] or {}
            state[id] = st
            if word == 'attack' and mob ~= nil then
                st.attacking = mob:getID()
                if not xi.bots.planned(member, player) then
                    st.order = nil -- (your !squad attack replaces a party chat order; with plans it is one: newSquadAttack)
                    member:setLocalVar('SQUAD_ORDER_TARGET', 0)
                end

                BotAttack(id, mob)
                BotFollow(id, mob, MELEE_STOP)
            elseif word == 'stop' then
                st.attacking, st.order = nil, nil
                member:setLocalVar('SQUAD_ORDER_TARGET', 0)
                BotAttackOff(id)
                BotStop(id)
                if petsMod and petsMod.heel then
                    pcall(petsMod.heel, member, st)
                end
            end

            n = n + 1
        end
    end

    -- (alliances) the members of your other parties take your !squad attack on their next turn (xi.bots.orderedTarget):
    -- an older "attack" from party chat does not stand before it, and !squad stop ends that one too
    local ally = xi.alliance
    for _, member in ipairs(ally ~= nil and type(ally.all) == 'function' and ally.all(player) or {}) do
        local st = state[member:getID()]
        if st ~= nil and st.order ~= nil and (word == 'stop' or not xi.bots.planned(member, player)) then
            st.order = nil
            member:setLocalVar('SQUAD_ORDER_TARGET', 0)
        end

        if st ~= nil and word == 'stop' then
            xi.bots.stopMember(player, member, st)
        end
    end

    return n
end

return m
