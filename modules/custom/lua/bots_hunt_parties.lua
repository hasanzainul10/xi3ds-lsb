-----------------------------------
-- FFXI Offline: bot players out hunting, part "parties" of bots_hunt.lua.
-- Forming bot parties (H.tick), missions with a boss fight, quest groups, and the small
-- H functions other files call (resync, defend, fight, weaponSkillTurn, count).
--
-- bots_hunt.lua loads its parts in this order with its H table (what other files call) and P (what the
-- parts share): data, util, camps, fight, pull, think, parties. A part takes the names it uses from the
-- parts before it through P (the copies below) and hands its own on at its end. (2026-12-18: the one file
-- had reached Lua's limit of 200 locals; the code itself is as it was.)
-----------------------------------
local H, P = ...
if P == nil then
    return -- run on its own (the server's FileWatcher re-runs a file that changed): bots_hunt.lua loads it
end

local HEAL_JOBS = P.HEAL_JOBS
local PARTY_CHECK = P.PARTY_CHECK
local PARTY_FULL = P.PARTY_FULL
local PARTY_MIN_LVL = P.PARTY_MIN_LVL
local PARTY_SPAN = P.PARTY_SPAN
local SYNC_AFTER = P.SYNC_AFTER
local SYNC_SPAN = P.SYNC_SPAN
local TANK_JOBS = P.TANK_JOBS
local attacker = P.attacker
local bestPuller = P.bestPuller
local claimed = P.claimed
local fightTurn = P.fightTurn
local grounded = P.grounded
local guardHeal = P.guardHeal
local jobOf = P.jobOf
local nextPartyCheck = P.nextPartyCheck
local now = P.now
local partyBots = P.partyBots
local partyNeed = P.partyNeed
local pick = P.pick
local prepare = P.prepare
local rnd = P.rnd
local weaponOn = P.weaponOn
local weaponSkill = P.weaponSkill

local craftMod -- bots_craft.lua, the market (H.setCraft, bots_hunt_util.lua, hands it to every part)
P.onSetCraft[#P.onSetCraft + 1] = function(v)
    craftMod = v
end

local state -- the brains' state table from bots.lua (H.setup, bots_hunt_util.lua, hands it to every part)
P.onSetup[#P.onSetup + 1] = function(v)
    state = v
end

local nextPartyCheck = 0

-----------------------------------
-- bot parties (level 10+), formed once in a while from bots that are free (xi.bots.onTick)
-----------------------------------
local function bringingPearl(id)
    local delivering = xi and xi.bots and rawget(xi.bots, 'deliveringPearl')
    return delivering and delivering(id)
end

local function freeForParty(id)
    if bringingPearl(id) then
        return nil
    end

    local bot = GetPlayerByID(id)
    if not bot or not bot:isAlive() or bot:getMainLvl() < PARTY_MIN_LVL or bot:getPartySize() > 1 then
        return nil
    end

    -- only a bot with nothing else going on. (Any bot not fighting at that very second used to count as free:
    -- a party being formed, its leader, a bot at the auction house or on a quest was picked again by the next
    -- party 20 seconds later, so the same bots were pulled from party to party and from job to job.)
    local st = state[id]
    if not st or st.quest or st.bf or st.errand or bot:isEngaged() then
        return nil
    end

    -- (2026-12-05) never without a weapon (a Monk has its fists)
    if not weaponOn(bot) then
        return nil
    end

    -- (2026-12-04) a bot seeking a party hunts alone or does its own things meanwhile (it does not wait in town):
    -- a party may take it from its solo hunt or its craft, gathering or fishing, between two fights
    local busy = st.hunt or st.task
    if busy and not (st.seek and (not st.hunt or (not st.hunt.leaderOf and st.hunt.phase ~= 'member'))
                     and (not st.task or (craftMod and craftMod.drop))) then
        return nil
    end

    return bot
end

-- (2026-12-04) a seeking bot picked for a party: its solo hunt or its task ends here
local function freeUp(bot, st)
    if st.hunt then
        if st.hunt.target then
            claimed[st.hunt.target] = nil
        end

        st.hunt, st.trip = nil, nil
        BotStop(bot:getID())
    end

    if st.task and craftMod and craftMod.drop then
        pcall(craftMod.drop, bot, st)
    end
end
H.freeUp = freeUp

-- (2026-12-04) the members for a party around its first bot: a tank, a healer and a damage dealer at least (the
-- first bot fills its own role), then anyone up to target. pool: the others in its level window, best first.
-- Returns the members (without the first bot), or nil when a role cannot be filled or fewer than need would go.
local function roleOf(b)
    local j = jobOf(b)
    return TANK_JOBS[j] and 'tank' or (HEAL_JOBS[j] and 'healer' or 'damage')
end

local function chooseMembers(first, pool, need, target)
    local members, used = {}, { [first:getID()] = true }
    local function bestFor(role)
        local found, rank
        for _, b in ipairs(pool) do
            if not used[b:getID()] then
                local j = jobOf(b)
                local r = (role == 'tank' and TANK_JOBS[j]) or (role == 'healer' and HEAL_JOBS[j]) or (role == 'damage' and roleOf(b) == 'damage' and 1)
                -- (2026-12-09) the same job for the tank or the healer: the higher level (the monsters go by them)
                if r and (not rank or r < rank or (r == rank and role ~= 'damage' and b:getMainLvl() > found:getMainLvl())) then
                    found, rank = b, r
                end
            end
        end

        if not found and role == 'damage' then
            -- (no pure damage job around: a second Warrior, Ninja or Red Mage deals the damage)
            for _, b in ipairs(pool) do
                if not used[b:getID()] then
                    return b
                end
            end
        end

        return found
    end

    local mine = roleOf(first)
    for _, role in ipairs({ 'tank', 'healer', 'damage' }) do
        if role ~= mine then
            local b = bestFor(role)
            if not b then
                return nil
            end

            members[#members + 1], used[b:getID()] = b, true
        end
    end

    -- (2026-12-05, the evening's parties: three White Mages, four Thieves) the other places: different jobs first (two
    -- of a job at most, two healers at most), then anyone, so a party is not three of the same
    local jobs, healers = {}, 0
    local function count(b)
        local j = jobOf(b)
        jobs[j] = (jobs[j] or 0) + 1
        if HEAL_JOBS[j] then
            healers = healers + 1
        end
    end

    count(first)
    for _, b in ipairs(members) do
        count(b)
    end

    for pass = 1, 2 do
        for _, b in ipairs(pool) do
            if #members + 1 >= target then
                break
            end

            local j = jobOf(b)
            local fits = pass == 2 or ((jobs[j] or 0) < 2 and not (HEAL_JOBS[j] and healers >= 2))
            if fits and not used[b:getID()] then
                members[#members + 1], used[b:getID()] = b, true
                count(b)
            end
        end
    end

    return #members + 1 >= need and members or nil
end

H.chooseMembers = chooseMembers

local formParty

-- (2026-12-05: parties of 6 first) a bot party that set out with fewer than six takes in free bots of its level
-- as they come (bots seeking a party first), until it is six. Not a party with a real player in it, not one that is
-- about to go home. Returns the free bots left.
local TOP_UP_LEFT = 10 * 60 -- seconds of hunting it must have left

local function realPlayerIn(party)
    for _, m in ipairs(party) do
        if not BotIsBot(m:getID()) then
            return true
        end
    end

    return false
end

local function topUp(free, t)
    local taken = {}
    for id, st in pairs(state) do
        local lh = st.hunt
        local leader = lh and lh.leaderOf and lh.phase ~= 'member' and GetPlayerByID(id) or nil
        if leader and leader:isAlive() and (lh.untilT or 0) - t >= TOP_UP_LEFT then
            local party = partyBots(leader)
            local size = #party + #(lh.invite or {})
            local full = lh.size or PARTY_FULL
            if size < full and not realPlayerIn(party) then
                local base = lh.huntLvl or leader:getMainLvl()
                local lo, hi = base - PARTY_SPAN, base + PARTY_SPAN
                -- (2026-12-09) not wider than PARTY_SPREAD_WIDE with the members it has (was: 3 under to 3 over its hunting level)
                local pLo, pHi
                for _, m in ipairs(party) do
                    pLo, pHi = math.min(pLo or m:getMainLvl(), m:getMainLvl()), math.max(pHi or m:getMainLvl(), m:getMainLvl())
                end

                if pLo then
                    lo, hi = pHi - H.PARTY_SPREAD, pLo + H.PARTY_SPREAD
                end

                if lh.sync then
                    lo, hi = base, base + SYNC_SPAN -- (a sync party: anyone from its synced level up)
                end

                -- seekers first, the longest waiting first
                local pool = {}
                for _, b in ipairs(free) do
                    local bl = b:getMainLvl()
                    if not taken[b:getID()] and bl >= lo and bl <= hi then
                        pool[#pool + 1] = b
                    end
                end

                table.sort(pool, function(x, y)
                    local sx, sy = state[x:getID()].seek, state[y:getID()].seek
                    if (sx ~= nil) ~= (sy ~= nil) then
                        return sx ~= nil
                    end

                    return (sx and sx.since or 0) < (sy and sy.since or 0)
                end)

                local names = {}
                for _, b in ipairs(pool) do
                    if size >= full then
                        break
                    end

                    local mst = state[b:getID()]
                    freeUp(b, mst)
                    prepare(b)
                    BotHeal(b:getID(), false)
                    mst.life, mst.seek = nil, nil
                    mst.hunt = { zone = lh.zone, camp = lh.camp, phase = 'member', untilT = lh.untilT }
                    lh.invite = lh.invite or {}
                    lh.invite[#lh.invite + 1] = b:getID()
                    taken[b:getID()] = true
                    size = size + 1
                    names[#names + 1] = jobOf(b) .. b:getMainLvl() .. ' ' .. b:getName()
                end

                if #names > 0 then
                    print(string.format("[bots] %s's party takes in %s (now %d)", leader:getName(), table.concat(names, ', '), size))
                end
            end
        end
    end

    local left = {}
    for _, b in ipairs(free) do
        if not taken[b:getID()] then
            left[#left + 1] = b
        end
    end

    return left
end

H.topUp = topUp

function H.tick(onlineIds)
    guardHeal()
    local t = now()
    if t < nextPartyCheck or H.warmingUp() then
        return
    end

    nextPartyCheck = t + PARTY_CHECK
    local free, seekers = {}, {}
    for _, id in ipairs(onlineIds) do
        local bot = freeForParty(id)
        if bot then
            free[#free + 1] = bot
            if state[id].seek then
                seekers[#seekers + 1] = bot
            end
        end
    end

    -- (2026-12-05) the parties that are not full take in free bots first: six in one party before a new party of three
    free = topUp(free, t)
    if #free < 3 then
        return
    end

    seekers = {}
    for _, bot in ipairs(free) do
        if state[bot:getID()].seek then
            seekers[#seekers + 1] = bot -- (the ones taken in are no longer seeking)
        end
    end

    -- (2026-12-04) the bots seeking a party go first, the longest waiting first (a few tries: the first one may
    -- have no healer around). With nobody seeking, a party still forms now and then around anyone free, as before.
    if #seekers == 0 then
        if math.random() > 0.5 then
            return
        end

        seekers = { pick(free) }
    else
        table.sort(seekers, function(x, y)
            return state[x:getID()].seek.since < state[y:getID()].seek.since
        end)
    end

    for i = 1, math.min(#seekers, 3) do
        if formParty(seekers[i], free, t) then
            return
        end
    end
end

formParty = function(leader, free, t)
    local lvl = leader:getMainLvl()
    local lst0 = state[leader:getID()]
    local waited = lst0.seek and (t - lst0.seek.since) or 0

    -- most parties: about the same level (within PARTY_SPAN, so they all fight the same monsters).
    -- (2026-12-05: "Level sync should be the lowest priority because when they form a party, they should always be
    -- plus or minus 3 levels differences anyway, so levelsync is last resort if they can't find a bot to level with
    -- them") Level Sync used to be a draw (30% of parties); now only when the leader has looked for SYNC_AFTER s and the
    -- bots within PARTY_SPAN are not enough: anyone in a window of 10 levels (all 10+), synced to the lowest
    local lsOf = leader:getCharVar('[Bot]LS')
    local function poolIn(lo, hi)
        -- the others in that window: bots seeking a party first (longest waiting), linkshell mates next (an exp shell
        -- parties together), then anyone free
        local pool, score = {}, {}
        for _, b in ipairs(free) do
            local bl = b:getMainLvl()
            if b:getID() ~= leader:getID() and bl >= lo and bl <= hi then
                local bs = state[b:getID()]
                pool[#pool + 1] = b
                score[b:getID()] = { (bs.seek and 1 or 0) * 2 + ((lsOf > 0 and b:getCharVar('[Bot]LS') == lsOf) and 1 or 0), bs.seek and bs.seek.since or t }
            end
        end

        table.sort(pool, function(x, y)
            local a, b = score[x:getID()], score[y:getID()]
            if a[1] ~= b[1] then
                return a[1] > b[1]
            end

            if a[2] ~= b[2] then
                return a[2] < b[2]
            end

            return x:getID() < y:getID()
        end)
        return pool
    end

    -- how many: six whenever six are free; fewer (3 at least) only after FILL_WAIT of looking
    local need = partyNeed(lvl, waited)
    local target = H.partySize(lvl)
    local sync = false
    -- (2026-12-09) a window of PARTY_SPREAD levels around the first bot (it a level from the bottom first, then the others);
    -- after SPREAD_WAIT s of looking, PARTY_SPREAD_WIDE
    local members
    local spread = waited >= H.SPREAD_WAIT and H.PARTY_SPREAD_WIDE or H.PARTY_SPREAD
    local offsets = spread == H.PARTY_SPREAD and { 1, 2, 0, 3 } or { 2, 3, 1, 4, 0, 5 }
    for _, off in ipairs(offsets) do
        local lo = lvl - off
        members = chooseMembers(leader, poolIn(lo, lo + spread), need, target)
        if members then
            break
        end
    end
    if not members and BotLevelSync ~= nil and lvl >= PARTY_MIN_LVL and waited >= SYNC_AFTER then
        -- (no party at all within PARTY_SPAN: a smaller one there still takes in more between fights, topUp)
        local lo = math.max(PARTY_MIN_LVL, lvl - rnd(0, SYNC_SPAN))
        members = chooseMembers(leader, poolIn(lo, lo + SYNC_SPAN), need, target)
        sync = members ~= nil
    end

    if not members then
        return false
    end

    -- the level they hunt at: always the lowest member's (it used to be the leader's without Level Sync, so a member
    -- 3 levels under the leader met monsters up to 7 levels above it)
    local lowest = leader
    for _, m in ipairs(members) do
        if m:getMainLvl() < lowest:getMainLvl() then
            lowest = m
        end
    end

    if sync and lowest:getMainLvl() == lvl then
        local spread = false
        for _, m in ipairs(members) do
            spread = spread or m:getMainLvl() ~= lvl
        end
        sync = spread -- (all the same level after all: no need for it)
    end

    local huntLvl = lowest:getMainLvl()
    local all = { leader }
    for _, m in ipairs(members) do
        all[#all + 1] = m
    end

    -- (2026-12-17) no room for one more party of these levels anywhere: it does not form (H.bandFull); the one who
    -- led it stops looking and goes on with its day
    local full, nIn, zonesIn = H.bandFull(huntLvl, t)
    if full then
        lst0.seek, lst0.noRoomUntil = nil, t + H.ROOM_WAIT
        if t >= (H.roomSaid or 0) then
            H.roomSaid = t + 60
            print(string.format('[bots] a Lv%d party does not form: every zone for its level is full (%d parties in %d zones): its bots go on with their day',
                huntLvl, nIn, zonesIn))
        end

        return false
    end

    local zoneId, camp, chance, there = H.partyCamp(huntLvl, #members + 1, lowest, nil, not sync and H.partyLevels(all) or nil)

    if not camp then
        return false
    end

    local okZ, zName = pcall(function()
        return GetZone(zoneId):getName()
    end)
    print(string.format('[bots] a Lv%d party heads for %s%s', huntLvl, okZ and zName or ('zone ' .. zoneId),
        chance and string.format(' (a %d in 100 draw, %d parties there)', math.floor(chance * 100 + 0.5), there or 0) or ' (its usual camp)'))
    -- (2026-12-05: no percent sign in a printed line: the server's log reads the line as a printf format, and "22% draw" was
    -- a placeholder with no value, so the line was dropped with "Encountered logging exception")

    -- (2026-12-04) the party leader pulls, so the one best at pulling leads: a ranged weapon first, then the
    -- jobs players pulled with. (A random member used to lead, and a White Mage ran in with its rod.)
    -- (2026-12-05) each member's weapons for its role: the tank (the party's best tank job, the higher level first,
    -- as partyTank picks it) a one-handed weapon and a shield, the others their best; a weapon it can wear at the synced
    -- level bought into its bag for a Level Sync party (bots_gear.lua forRole)
    local tankOf, tankRank, tankLvl
    for _, m in ipairs({ leader, unpack(members) }) do
        local r = TANK_JOBS[jobOf(m)]
        if r and (not tankOf or r < tankRank or (r == tankRank and m:getMainLvl() > tankLvl)) then
            tankOf, tankRank, tankLvl = m, r, m:getMainLvl()
        end
    end

    local okG, gearMod = pcall(require, 'modules/custom/lua/bots_gear')
    for _, m in ipairs({ leader, unpack(members) }) do
        if okG and type(gearMod) == 'table' and gearMod.forRole then
            pcall(gearMod.forRole, m, m == tankOf and 'tank' or 'damage', sync and huntLvl or nil)
        end
    end

    prepare(leader) -- (its spells, and its pull gear on: who pulls depends on it)
    for _, m in ipairs(members) do
        prepare(m)
    end

    local puller = bestPuller(leader, members)
    if puller ~= leader then
        for i, m in ipairs(members) do
            if m == puller then
                members[i] = leader
                break
            end
        end

        leader = puller
    end

    local lst = state[leader:getID()]
    freeUp(leader, lst)
    for _, m in ipairs(members) do
        freeUp(m, state[m:getID()])
    end

    prepare(leader)
    BotHeal(leader:getID(), false)
    lst.life = nil
    lst.hunt = { zone = zoneId, camp = camp, phase = 'find', untilT = t + rnd(45, 120) * 60, startedAt = t, scanAt = t + 30, leaderOf = true, invite = {},
                 syncTo = sync and lowest:getID() or nil, sync = sync or nil, huntLvl = huntLvl,
                 size = target < PARTY_FULL and target or nil } -- (2026-12-05: under Lv12 it may want fewer than 6)
    for _, m in ipairs(members) do
        prepare(m)
        BotHeal(m:getID(), false)
        local mst = state[m:getID()]
        mst.life = nil
        mst.hunt = { zone = zoneId, camp = camp, phase = 'member', untilT = lst.hunt.untilT }
        lst.hunt.invite[#lst.hunt.invite + 1] = m:getID()
    end

    -- (they found their party: nobody of them is seeking any more)
    lst.seek = nil
    lst0.seek = nil
    for _, m in ipairs(members) do
        state[m:getID()].seek = nil
    end

    local roles = { jobOf(leader) .. leader:getMainLvl() }
    for _, b in ipairs(members) do
        roles[#roles + 1] = jobOf(b) .. b:getMainLvl()
    end

    print(string.format('[bots] party of %d forms (Lv%d, at least %d%s): %s', #members + 1, huntLvl, need,
        #members + 1 < target and ', not full: it takes in more as they come' or '', table.concat(roles, ' ')))
    if leader:getZoneID() ~= zoneId then
        local g = grounded(GetZone(zoneId), camp)
        leader:setPos(g.x, g.y, g.z, 0, zoneId)
    end

    return true
end

-----------------------------------
-- (2026-12-05) a mission with a boss fight in it (bots_quests.lua: its script has a battlefield) is not done
-- alone: the bot asks lonely bots for help. Lonely = nothing going on: no hunt, not looking for an exp party, no craft,
-- gathering, fishing, quest, battlefield or market trip; alive, armed, in no party; from MISSION_HELP_UNDER levels
-- under it up (the high levels who help a friend out). A tank, a healer and a damage dealer at least, up to 6. The
-- mission bot leads (when the party's time is up its quest goes on: back to its questgiver, bots.lua Q.afterHunt);
-- the helpers get no mission credit, as in the era. Returns 'zoning' / true when the party set out, false when not
-- enough help is around.
-----------------------------------
local MISSION_HELP_UNDER = 3

local function lonely(id)
    if bringingPearl(id) then
        return nil
    end

    local b = GetPlayerByID(id)
    local st = state[id]
    if not b or not st or not b:isAlive() or b:getPartySize() > 1 or b:isEngaged() then
        return nil
    end

    if st.hunt or st.task or st.quest or st.bf or st.errand or st.trip or st.seek or not weaponOn(b) then
        return nil
    end

    return b
end

function H.missionParty(leader, minutes, what)
    if H.warmingUp() then
        return false
    end

    local t, id, lvl = now(), leader:getID(), leader:getMainLvl()
    local pool = {}
    for bid in pairs(state) do
        if bid ~= id then
            local b = lonely(bid)
            if b and b:getMainLvl() >= lvl - MISSION_HELP_UNDER then
                pool[#pool + 1] = b
            end
        end
    end

    -- the nearest to its level first
    table.sort(pool, function(x, y)
        local dx, dy = math.abs(x:getMainLvl() - lvl), math.abs(y:getMainLvl() - lvl)
        if dx ~= dy then
            return dx < dy
        end

        return x:getID() < y:getID()
    end)

    local members = chooseMembers(leader, pool, 3, PARTY_FULL)
    if not members then
        return false
    end

    local huntLvl = lvl
    for _, m in ipairs(members) do
        huntLvl = math.min(huntLvl, m:getMainLvl())
    end

    local zoneId, camp = H.partyCamp(huntLvl, #members + 1, leader)

    if not camp then
        return false
    end

    local tankOf, tankRank
    for _, m in ipairs({ leader, unpack(members) }) do
        local r = TANK_JOBS[jobOf(m)]
        if r and (not tankOf or r < tankRank) then
            tankOf, tankRank = m, r
        end
    end

    local okG, gearMod = pcall(require, 'modules/custom/lua/bots_gear')
    local lst = state[id]
    local roles = { jobOf(leader) .. lvl }
    for _, m in ipairs({ leader, unpack(members) }) do
        if okG and type(gearMod) == 'table' and gearMod.forRole then
            pcall(gearMod.forRole, m, m == tankOf and 'tank' or 'damage', nil)
        end

        prepare(m)
        BotHeal(m:getID(), false)
    end

    lst.life = nil
    lst.hunt = { zone = zoneId, camp = camp, phase = 'find', untilT = t + minutes * 60, startedAt = t, scanAt = t + 30, leaderOf = true, invite = {},
                 huntLvl = huntLvl, mission = true }
    for _, m in ipairs(members) do
        local mst = state[m:getID()]
        freeUp(m, mst)
        mst.life, mst.seek = nil, nil
        mst.hunt = { zone = zoneId, camp = camp, phase = 'member', untilT = lst.hunt.untilT }
        lst.hunt.invite[#lst.hunt.invite + 1] = m:getID()
        roles[#roles + 1] = jobOf(m) .. m:getMainLvl()
    end

    print(string.format('[bots] %s gets help for %s: a party of %d (%d min): %s', leader:getName(), what or 'its mission',
        #members + 1, minutes, table.concat(roles, ' ')))
    if leader:getZoneID() ~= zoneId then
        local g = grounded(GetZone(zoneId), camp)
        leader:setPos(g.x, g.y, g.z, 0, zoneId)
        return 'zoning'
    end

    H.moveTo(id, camp.x, camp.y, camp.z)
    return true
end

-----------------------------------
-- (2026-12-11) a quest group: the quest bot, the bots on the same quest that waited
-- with it at the questgiver (bots_quests.lua), and up to `extra` idle bots of its level (QUEST_HELP_LEVELS) that tag
-- along. They go out as one small party for the errand: the camp for its size, its lowest level. The quest bots keep
-- their quest (back to the questgiver after it, credit for each); the helpers go home.
-----------------------------------
H.QUEST_HELP_LEVELS = 4

-- idle bots that could tag along (as lonely, but one looking for an exp party may come too), nearest level first
function H.questHelpers(leader, n)
    local out, lvl, id = {}, leader:getMainLvl(), leader:getID()
    if n <= 0 or H.warmingUp() then
        return out
    end

    for bid, st in pairs(state) do
        if bid ~= id and not bringingPearl(bid) then
            local b = GetPlayerByID(bid)
            local ok = b and st and b:isAlive() and b:getPartySize() <= 1 and not b:isEngaged() and not (st.hunt or st.task or
                st.quest or st.bf or st.errand or st.trip) and weaponOn(b) and math.abs(b:getMainLvl() - lvl) <= H.QUEST_HELP_LEVELS
            if ok then
                out[#out + 1] = b
            end
        end
    end

    table.sort(out, function(x, y)
        local dx, dy = math.abs(x:getMainLvl() - lvl), math.abs(y:getMainLvl() - lvl)
        if dx ~= dy then
            return dx < dy
        end

        return x:getID() < y:getID()
    end)
    while #out > n do
        table.remove(out)
    end

    return out
end

-- out together: 'zoning' / true, or false (no camp for them: each goes on alone)
function H.questParty(leader, members, minutes, what)
    if #members == 0 then
        return false
    end

    local t, id = now(), leader:getID()
    local huntLvl = leader:getMainLvl()
    for _, m in ipairs(members) do
        huntLvl = math.min(huntLvl, m:getMainLvl())
    end

    local zoneId, camp = H.partyCamp(huntLvl, #members + 1, leader)
    if not camp then
        print(string.format('[bots] %s\'s quest group for %s finds no camp for %d at Lv%d', leader:getName(), what or '?', #members + 1, huntLvl))
        return false
    end

    local lst = state[id]
    local roles = { jobOf(leader) .. leader:getMainLvl() }
    for _, m in ipairs({ leader, unpack(members) }) do
        prepare(m)
        BotHeal(m:getID(), false)
    end

    lst.life, lst.seek = nil, nil
    lst.hunt = { zone = zoneId, camp = camp, phase = 'find', untilT = t + minutes * 60, startedAt = t, scanAt = t + 30, leaderOf = true, invite = {},
                 huntLvl = huntLvl, questGroup = true }
    for _, m in ipairs(members) do
        local mst = state[m:getID()]
        freeUp(m, mst)
        mst.life, mst.seek = nil, nil
        mst.hunt = { zone = zoneId, camp = camp, phase = 'member', untilT = lst.hunt.untilT }
        lst.hunt.invite[#lst.hunt.invite + 1] = m:getID()
        roles[#roles + 1] = jobOf(m) .. m:getMainLvl() .. (mst.quest and ' (same quest)' or ' (tags along)')
    end

    local okZ, zName = pcall(function()
        return GetZone(zoneId):getName()
    end)
    print(string.format('[bots] %s goes out for %s with a group of %d in %s (%d min, camp for Lv%d): %s', leader:getName(), what or '?',
        #members + 1, okZ and zName or tostring(zoneId), minutes, huntLvl, table.concat(roles, ', ')))
    if leader:getZoneID() ~= zoneId then
        local g = grounded(GetZone(zoneId), camp)
        leader:setPos(g.x, g.y, g.z, 0, zoneId)
        return 'zoning'
    end

    H.moveTo(id, camp.x, camp.y, camp.z)
    return true
end

-- a party member that joined later is lower than the synced level: the leader syncs to it instead (bots_invite.lua)
function H.resync(leader, member)
    local st = state[leader:getID()]
    if st and st.hunt and st.hunt.sync then
        st.hunt.syncTo, st.hunt.syncAt, st.hunt.syncTries = member:getID(), now() + 5, 0
    end
end

-- attacked while doing something else (gathering): fight back; returns true while fighting
function H.defend(bot, st)
    local zone = bot:getZone()
    if not zone then
        return false
    end

    st.defend = st.defend or {}
    local h = st.defend
    local target = h.target and GetMobByID(h.target) or nil
    if not (target and target:isAlive()) then
        h.target, h.attacking = nil, nil
        local mob = attacker(bot, zone)
        if not mob then
            st.defend = nil
            return false
        end

        h.target = mob:getID()
        target = mob
        BotHeal(bot:getID(), false)
    end

    fightTurn(bot, h, target)
    return true
end

-- a weapon skill at 100% TP that fits its weapon (for a bot in your party)
-- one fighting turn against a target (attack, follow, cures, weapon skill, nukes): bots_bcnm.lua uses it inside battlefields
function H.fight(bot, h, target)
    fightTurn(bot, h, target)
end

function H.weaponSkillTurn(bot, st, target)
    st.ws = st.ws or {}
    local ws = weaponSkill(bot, st.ws)
    if ws then
        BotWeaponSkill(bot:getID(), ws, target)
        st.ws.wsWait = now() + 5
        return true
    end

    return false
end

-- for !bots: how many are out hunting
function H.count()
    local n = 0
    for _, st in pairs(state or {}) do
        if st.hunt then
            n = n + 1
        end
    end

    return n
end
