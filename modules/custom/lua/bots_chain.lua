-----------------------------------
-- FFXI Offline: bot players - teamwork in a fight (2026-12-05, party brain stage 4). Used by bots_hunt.lua.
--
-- Skillchains, read from the monster itself (the server keeps them as a SKILLCHAIN status effect on it: tier 0 = a
-- weapon skill opened, its properties in the power; tier 1+ = a skillchain formed, its type in the power):
--   * a bot with 1000 TP and a weapon skill that closes what is open on the target closes it, inside the window
--     (DELAY s after the last weapon skill, before it shuts), with the one that makes the best skillchain;
--   * nobody opens alone when a party member could close: a bot with TP holds it until a partner has 1000 TP too,
--     then opens with the weapon skill that chains best with that partner's; it goes alone at HOLD_MAX TP or after
--     HOLD_S seconds (nobody waits forever), and at once when the fight goes badly (S.badFight);
--   * one weapon skill at a time per party (a short lock), so two do not land on top of each other.
-- Magic bursts: a Black Mage or Red Mage casts the nuke of the skillchain's element right after it forms.
-- 2-hours (the job's special ability, every 2 hours): used when the fight goes badly, the way players saved them.
-- Cost: a few server calls per bot with 1000 TP per second; nothing for the others.
-----------------------------------
local C = {}

local okSc, sc = pcall(require, 'modules/custom/lua/core_skillchain')
if not okSc or type(sc) ~= 'table' then
    sc = nil
end

local SKILLCHAIN = 799    -- xi.effect.SKILLCHAIN
local DELAY      = 3      -- s after a weapon skill before the next one can link (battleutils: start + 3 s)
local CLOSE_LAST = 1      -- s of window that must be left to try a link
local HOLD_MAX   = 2500   -- TP: an opener goes alone at this
local HOLD_S     = 25     -- s with 1000 TP and no partner: it goes alone
local LOCK_S     = 2      -- s: one weapon skill at a time per party
local MB_LEFT    = 4      -- s of skillchain left: enough for a nuke to land in it

-- the elements a skillchain lets you burst (battleutils GetSkillchainMagicElement)
local ELEMENTS = {
    [1] = { 'light' }, [2] = { 'dark' }, [3] = { 'fire' }, [4] = { 'earth' }, [5] = { 'water' }, [6] = { 'wind' },
    [7] = { 'ice' }, [8] = { 'thunder' }, [9] = { 'earth', 'dark' }, [10] = { 'ice', 'water' }, [11] = { 'fire', 'light' },
    [12] = { 'wind', 'thunder' }, [13] = { 'fire', 'wind', 'thunder', 'light' }, [14] = { 'ice', 'earth', 'water', 'dark' },
    [15] = { 'fire', 'wind', 'thunder', 'light' }, [16] = { 'ice', 'earth', 'water', 'dark' },
}
-- the nukes of each element, by name in crowds_data.lua, best first
local NUKE_OF = { fire = 'fire', ice = 'blizzard', wind = 'aero', earth = 'stone', thunder = 'thunder', water = 'water' }
local TIERS = { '_iv', '_iii', '_ii', '' }

-- 2-hours by main job: id, when (see S.twoHourWhen)
local JOB_NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
local TWO_HOUR = {
    WAR = { 16, 'attack' }, MNK = { 17, 'attack' }, WHM = { 18, 'heal' }, BLM = { 19, 'magic' }, RDM = { 20, 'magic' },
    THF = { 21, 'self' }, PLD = { 22, 'self' }, DRK = { 23, 'attack' }, BRD = { 25, 'party' }, SAM = { 27, 'attack' },
    SMN = { 30, 'magic' }, BLU = { 93, 'attack' }, COR = { 96, 'party' },
    -- not here: BST Familiar (its pet), RNG Eagle Eye Shot (a ranged weapon), NIN Mijin Gakure (it dies), DRG Call
    -- Wyvern (its wyvern), PUP Overdrive (its automaton): bots_pets.lua or nobody
}
local TWO_HOUR_S = 7200

local function band(a, b)
    if bit and bit.band then
        return bit.band(a, b)
    end

    local r, p = 0, 1
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then
            r = r + p
        end

        a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2
    end

    return r
end

-----------------------------------
-- what is on the monster
-----------------------------------
-- nil, or { open = true (tier 0) / false, resonance = { property ids }, sc = the skillchain formed (tier 1+),
--           age = s since the last weapon skill, left = s of window left, key = this link's identity }
function C.read(mob)
    local ok, r = pcall(function()
        local eff = mob:getStatusEffect((xi and xi.effect and xi.effect.SKILLCHAIN) or SKILLCHAIN)
        if not eff then
            return nil
        end

        local tier, power = eff:getTier() or 0, eff:getPower() or 0
        local left = (eff:getTimeRemaining() or 0) / 1000
        local dur = (eff:getDuration() or 10000) / 1000
        local out = { open = tier == 0, left = left, age = math.max(0, dur - left),
                      key = tostring(power) .. ':' .. tostring(eff:getStartTime()) }
        if tier == 0 then
            out.resonance = {}
            for _, shift in ipairs({ 1, 16, 256 }) do
                local p = band(math.floor(power / shift), 15)
                if p > 0 then
                    out.resonance[#out.resonance + 1] = p
                end
            end
        else
            out.sc = power
            out.resonance = { power }
        end

        return out
    end)
    return ok and r or nil
end

-- the weapon skills a bot can use now with their properties: { { id, props } } (from the hunt's own list)
function C.wsOptions(list)
    local out = {}
    if not sc then
        return out
    end

    for _, id in ipairs(list or {}) do
        local props = sc.properties(id)
        if props and #props > 0 then
            out[#out + 1] = { id = id, props = props }
        end
    end

    return out
end

local function tier(id)
    return (sc and sc.tier(id)) or 1
end

-- the best of my weapon skills on this resonance: id, skillchain formed
local function bestOn(resonance, mine)
    local best, bestSc
    for _, w in ipairs(mine) do
        local r = sc.form(resonance, w.props)
        if r and (not bestSc or tier(r) > tier(bestSc)) then
            best, bestSc = w.id, r
        end
    end

    return best, bestSc
end

-- my opener for a partner's weapon skills: id, skillchain, partner
local function bestOpener(mine, partners)
    local best, bestSc, who
    for _, p in ipairs(partners) do
        for _, a in ipairs(mine) do
            for _, b in ipairs(p.ws) do
                local r = sc.form(a.props, b.props)
                if r and (not bestSc or tier(r) > tier(bestSc)) then
                    best, bestSc, who = a.id, r, p.bot
                end
            end
        end
    end

    return best, bestSc, who
end

-----------------------------------
-- the weapon skill decision (a bot with 1000 TP, once a second)
--   bot, target; h its own hunt state; lh the party's (its leader's; h when alone);
--   mine = C.wsOptions(its weapon skills); fallback = its usual weapon skill id;
--   partners = { { bot, ws = C.wsOptions(...) } } the other members that weapon skill, with 1000 TP or more;
--   anyPartner = some other member weapon skills at all (with or without TP now); bad = the fight goes badly
-- Returns a weapon skill id to use now, or nil (hold), and a word for the log ('close', 'open', 'alone').
-----------------------------------
function C.decide(bot, target, h, lh, mine, fallback, partners, anyPartner, bad, t)
    local tp = bot:getTP()
    if tp < 1000 then
        return nil
    end

    if not sc or #mine == 0 then
        return fallback, 'alone'
    end

    if lh.wsLock and t < lh.wsLock.untilT and lh.wsLock.by ~= bot:getID() then
        return nil -- (a party member's weapon skill is landing)
    end

    local r = C.read(target)
    -- 1. something is open (or a skillchain is resonating): close it / chain on, inside the window
    if r and r.left > CLOSE_LAST then
        local ws, formed = bestOn(r.resonance, mine)
        if ws then
            if r.age >= DELAY then
                return ws, 'close', formed
            end

            return nil -- (too early to link: next second)
        end

        -- it cannot link: it waits while a partner might (its weapon skill now would only reopen)
        if #partners > 0 and not bad and tp < HOLD_MAX then
            return nil
        end
    end

    -- 2. nothing to link to: open for a partner who has TP, or go alone
    if bad or not anyPartner then
        h.holdSince = nil
        return fallback, 'alone'
    end

    local ws, formed = bestOpener(mine, partners)
    if ws then
        h.holdSince = nil
        return ws, 'open', formed
    end

    h.holdSince = h.holdSince or t
    if tp >= HOLD_MAX or t - h.holdSince >= HOLD_S then
        h.holdSince = nil
        return fallback, 'alone'
    end

    return nil -- (it holds its TP for a partner)
end

-- a skillchain's name for the log ('fusion')
function C.name(id)
    return (sc and id and sc.property_name(id)) or tostring(id)
end

-- the weapon skill went off: the party's lock
function C.used(bot, lh, t)
    lh.wsLock = { by = bot:getID(), untilT = t + LOCK_S }
end

-----------------------------------
-- magic bursts: the elements to burst now on this target (nil: no fresh skillchain), once per skillchain per bot
-----------------------------------
function C.burst(target, h)
    local r = C.read(target)
    if not r or r.open or not r.sc or r.left < MB_LEFT or h.mbKey == r.key then
        return nil
    end

    return ELEMENTS[r.sc], r.key
end

-- the nuke names to try for these elements, best first (for bestSpell)
function C.nukesFor(elements)
    local out = {}
    for _, tierName in ipairs(TIERS) do
        for _, e in ipairs(elements or {}) do
            local base = NUKE_OF[e]
            if base then
                out[#out + 1] = base .. tierName
            end
        end
    end

    return out
end

-----------------------------------
-- a fight that goes badly (the leader looks; members read it): `members` the party in the area, `foes` the
-- monsters on it, `held` how many of them sleep, `target` the party's target
-----------------------------------
function C.badFight(members, foes, held, target, size)
    local standing, low, healMP, down = 0, 0, nil, 0
    for _, m in ipairs(members) do
        if not m:isAlive() then
            down = down + 1 -- (lying here: one running back from its Home Point is not in `members`, and not counted)
        else
            standing = standing + 1
            if m:getHPP() < 35 then
                low = low + 1
            end

            local job = JOB_NAMES[m:getMainJob()]
            if (job == 'WHM' or job == 'RDM' or job == 'SCH') and m:getMaxMP() > 0 then
                healMP = math.max(healMP or 0, m:getMPP())
            end
        end
    end

    -- (2026-12-05, first evening's log: 97 of 118 "goes badly" were bots alone, and a 2-hour went on nearly every one)
    -- alone: only nearly down against a monster still in good shape
    if size <= 1 then
        return members[1] ~= nil and members[1]:getHPP() < 25 and target ~= nil and target:getHPP() > 50
    end

    -- (2026-12-11, the 15:22 session: 208 2-hours in 54 minutes, every member at once each time; one party burned
    -- Mighty Strikes and Manafont on two goblins nobody could even reach) a member down or two monsters awake on the
    -- party is a bad fight only once it hurts: someone under 35%. Players saved their 2-hours for that.
    local awake = #foes - (held or 0)
    return low >= 2 or (low >= 1 and (down > 0 or (healMP ~= nil and healMP < 15) or
        (awake >= 2 and target ~= nil and target:getHPP() > 50)))
end

-----------------------------------
-- 2-hours: the ability to use now (id) or nil. `bad` the fight goes badly; `partyLow` members under 40% HP.
-----------------------------------
function C.twoHour(bot, st, bad, partyLow, t)
    if not bad then
        return nil
    end

    local th = TWO_HOUR[JOB_NAMES[bot:getMainJob()] or '']
    if not th or t < (st.twoHourAt or 0) then
        return nil
    end

    local ready = true
    pcall(function()
        local recast = (xi and xi.recast and xi.recast.ABILITY) or 1
        ready = not bot:hasRecast(recast, 0)
    end)
    if not ready then
        st.twoHourAt = t + 60 -- (the server says it is not back yet: look again in a minute)
        return nil
    end

    local when = th[2]
    if when == 'heal' and partyLow < 2 then
        return nil
    end

    if when == 'self' and bot:getHPP() >= 40 then
        return nil
    end

    if when == 'magic' and bot:getMPP() < 10 and th[1] ~= 19 then
        return nil -- (Chainspell / Astral Flow with no MP do nothing; Manafont is for exactly that)
    end

    return th[1]
end

function C.twoHourUsed(st, t)
    st.twoHourAt = t + TWO_HOUR_S
end

-----------------------------------
-- (2026-12-05: "do they use their job abilities, for example divine seal for whm if the fight is getting
-- intense?" - the evening's log: Divine Seal, Defender, Sentinel never; Provoke twice in 16 minutes) job abilities for a
-- tense moment that the squad job profiles leave out for bots. Main job, or the support job at its level.
--   when: 'low'      a party member under LOW_HP (Divine Seal: the next Cure heals double)
--         'tankLow'  it is the party's tank and under TANK_LOW (Defender, Sentinel)
--         'noMP'     under 20% MP with HP to spare (Convert)
--         'bad'      the fight goes badly (Elemental Seal: the next nuke lands)
--         'provoke'  it is the party's tank and the monster is on someone else
-----------------------------------
local LOW_HP, TANK_LOW = 35, 50
local TACTICS = {
    { job = 'WHM', id = 74, lvl = 15, recast = 600, name = 'Divine Seal', when = 'low' },
    { job = 'WAR', id = 35, lvl = 5, recast = 30, name = 'Provoke', when = 'provoke' },
    { job = 'WAR', id = 33, lvl = 25, recast = 180, name = 'Defender', when = 'tankLow' },
    { job = 'PLD', id = 48, lvl = 30, recast = 300, name = 'Sentinel', when = 'tankLow' },
    { job = 'RDM', id = 83, lvl = 40, recast = 600, name = 'Convert', when = 'noMP' },
    { job = 'BLM', id = 75, lvl = 15, recast = 600, name = 'Elemental Seal', when = 'bad' },
}
C.TACTICS = TACTICS

-- ctx: { low = members under LOW_HP, isTank = it is the party's tank, onOther = the monster is on another member,
--        bad = the fight goes badly }. h keeps its own recasts. Returns the ability (id, name) to use now, or nil.
function C.tactic(bot, h, ctx, t)
    local main, mlvl = JOB_NAMES[bot:getMainJob()], bot:getMainLvl()
    local sub, slvl = JOB_NAMES[bot:getSubJob() or 0], bot:getSubLvl() or 0
    h.tacticAt = h.tacticAt or {}
    for _, a in ipairs(TACTICS) do
        local has = (main == a.job and mlvl >= a.lvl) or (sub == a.job and slvl >= a.lvl)
        if has and t >= (h.tacticAt[a.id] or 0) then
            local go = (a.when == 'low' and (ctx.low or 0) >= 1) or
                (a.when == 'tankLow' and ctx.isTank and bot:getHPP() < TANK_LOW) or
                (a.when == 'noMP' and bot:getMPP() < 20 and bot:getHPP() >= 60) or
                (a.when == 'bad' and ctx.bad) or
                (a.when == 'provoke' and ctx.isTank and ctx.onOther)
            if go then
                h.tacticAt[a.id] = t + a.recast
                return a.id, a.name
            end
        end
    end

    return nil
end

return C
