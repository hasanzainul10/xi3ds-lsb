-----------------------------------
-- Alliances (2026-12-13, SprinklesAK; alliances-design.md sections 5 and 7): the calls. One reading of a party chat line
-- for the members you lead, in one party or three:
--
--     [who]  call  [what]      "hold", "pt2 hold melee", "mages hold magic", "pt3 healers support pt1", "Koten tank",
--                              "kill <t> next", "keep asleep <t>", "tactic air off", "pt2 and pt3 to ledge", "reset"
--
--   * who: nothing (each call has its own default), all / everyone, pt1 pt2 pt3 ("party 2", a party's name), a job (whm),
--     a role (tanks healers melee mages ranged stunners sleepers kiters pullers raisers), a party with a job or a role
--     ("pt3 healers"), a member's name, or several joined by "and".
--   * A call reaches only the members you control: another player's party answers "pt2 is not yours".
--   * "/p <call>" is seen by the alliance. "!p <call>" is the same line, shown to nobody.
--   * The words party chat knew before (follow, stay, attack, stop, release, a spell, an ability, an item) are still read
--     by custom/v2/words.lua and done by bots.lua. With an alliance formed, or a who-word in front ("pt2 follow",
--     "whm cure me"), this file tells them which members the line reaches (C.scope) and steps aside. With neither,
--     C.line says false at once and the line is handled as it always was.
--   * A line is a call only when all of it parses: "hold on a sec" is talk. A near miss gets a hint in an alliance and
--     by "!p"; in one party with no alliance it is talk, whatever the player has used before.
--   * Every call is answered once, by one member it reached (xi.alliance.answer). One that cannot be done says why.
--
-- The state belongs to alliance.lua (setCall, setTactic, setKill, swap). What a held member stops doing is the Gambits
-- engine's; where a member stands is alliance_marks.lua's (this file reads who and the word, and hands over to its CALLS).
-- Also here: !squad role | status | watchlist, a party's own !squad engage | defend | follow, and the help.
-----------------------------------
xi = xi or {}

-- (2026-12-14) alliances switched off: alliance.lua set nothing up. Party chat is not read here at all (bots.lua's
-- partyOrder is not wrapped). (2026-12-15) "!p" is not registered either: the release has no such command
if rawget(xi, 'alliance') == nil then
    return {}
end

local A = xi.alliance
if type(A) ~= 'table' or type(A.members) ~= 'function' then
    print('[alliance] alliance_calls.lua: alliance.lua is not loaded, so there are no raid calls')
    return {}
end

-- xi.alliance.calls is this module; a member's standing calls are alliance.lua's A.callsOf(member)
-- (published as xi.alliance.calls at the end of this file: a load that stops half way leaves no table, and the hooks skip it)
local C = type(A.calls) == 'table' and A.calls or {}

local W = xi.v2.words

C.scope = nil -- while the old words run for a line: { members = who it reaches, acts = { [id] = true }, on = whom it can name, group = bool }
C.seen  = C.seen or {} -- [monster id] = { skill = id | spell = id, at = time }: what it started last (!squad watchlist <list> add last)

local function set(text)
    local out = {}
    for word in text:gmatch('%S+') do
        out[word] = true
    end

    return out
end

local POLITE    = set('please pls plz')
local EVERYONE  = set('all everyone everybody')
local OWN_PARTY = set('us party group team squad')
local IT        = set('it that this him her them target mob monster enemy boss')
local ROLES     = set('tanks healers melee mages ranged stunners sleepers kiters pullers raisers')
-- (2026-12-16: "hold all" is "hold", the menu's Hold "everything")
local HOLDS     = { melee = 'melee', magic = 'magic', ['2hr'] = '2hr', ['2hrs'] = '2hr', sp = '2hr', all = 'all' }
local ELEMENTS  = { fire = 'FIRE', ice = 'ICE', blizzard = 'ICE', wind = 'WIND', aero = 'WIND', earth = 'EARTH', stone = 'EARTH',
    thunder = 'THUNDER', lightning = 'THUNDER', water = 'WATER', light = 'LIGHT', dark = 'DARK', darkness = 'DARK' }
-- "stop melee", "stop casting", "stop dps": the hold it means in an alliance ('' = hold, all damage)
local STOPS     = { melee = 'melee', magic = 'magic', casting = 'magic', nukes = 'magic', nuking = 'magic', damage = '', dmg = '', dps = '' }
local RESETS    = set('all calls tactics positions')

C.ROLES         = { 'tanks', 'healers', 'melee', 'mages', 'ranged', 'stunners', 'sleepers', 'kiters', 'pullers', 'raisers', '2hr' }
C.NO_ALLIANCE   = 'no alliance is formed' -- (a party word beyond pt1 with no alliance: readWho, CALL.support)
local ROLE_WORD = { tank = 'tanks', healer = 'healers', mage = 'mages', stunner = 'stunners', sleeper = 'sleepers', kiter = 'kiters',
    puller = 'pullers', raiser = 'raisers', twohour = '2hr', sp = '2hr' }
for _, role in ipairs(C.ROLES) do
    ROLE_WORD[role] = role
end

-- the call a word starts, and the pairs of words that are one call
local CALL_WORD = { hold = 'hold', go = 'go', tankswap = 'tankswap', tank = 'tank', swap = 'swap', kill = 'kill', support = 'support', mb = 'mb', tactic = 'tactic',
    tactics = 'tactic', primary = 'kill', reset = 'reset', back = 'back', release = 'release', readycheck = 'readycheck', to = 'to', layout = 'layout',
    away = 'away', side = 'side', front = 'front', spread = 'spread', stack = 'stack', bring = 'bring', kite = 'kite', assist = 'assist',
    join = 'join', defend = 'defend', rest = 'rest', getup = 'afterraise', restfight = 'restfight', position = 'setpos', range = 'setrange',
    autoattack = 'autoattack', weakness = 'weakness', raisewait = 'raisewait', engagedist = 'engagedist', tankpos = 'tankpos', meleepos = 'meleepos', rangedpos = 'rangedpos',
    spacing = 'spacing' }
local CALL_PAIR = { engage_distance = 'engagedist', tank_position = 'tankpos', position_here = 'here', keep_asleep = 'keepasleep', sleep_adds = 'sleepadds', ready_check = 'readycheck', go_to = 'to', move_to = 'to',
    tank_swap = 'tankswap', swap_tank = 'tankswap', get_up = 'getup', stand_back = 'away', follow_normal = 'followdist',
    follow_close = 'followdist', follow_near = 'followdist', follow_far = 'followdist', follow_loose = 'followdist' }

-- (2026-12-16, plans1) the calls of the plan's Defaults kinds (design "The owner's changes of 2026-12-16"): only for a player
-- with plans (xi.squad.plansOn); for anyone else they are talk, as before. Their values, as the words say them
C.PLANS_ONLY  = set('join defend rest afterraise followdist restfight setpos setrange autoattack weakness raisewait engagedist ' ..
    'tankpos meleepos rangedpos spacing')
-- (2026-12-16, the owner with wildthing) "sleep adds" was a switch (a built-in tactic the Stock sets' sleep rows were gated on):
-- it is gone, with plans and without. The words get this one answer, and are no call in a tactic's list or the Defaults
C.SLEEP_GONE  = 'Sleep adds is no switch now: Gambits rules sleep adds. To stop it, edit those rules or tie them to a tactic.'
C.FOLLOW_DIST = { normal = 0, close = 1, near = 1, far = 2, loose = 2 } -- (as SQUAD_FOLLOW: bots.lua 0.7x / 1.8x)
-- (2026-12-17, the owner) Join fights is one row, with Defend the party in it: "join defend" = with me, or if attacked (the
-- default); "join me" = with me only (what attacks them is ignored while you stand); "join order" = on my order. The words of
-- before say the same one value (CALL.join, CALL.defend, CALL.assist; C.joinWord)
C.JOIN        = set('defend me order')
C.JOIN_OLD    = { engage = 'defend', first = 'defend' } -- ("after my first hit" is gone: a member's own Wait does that)
C.JOIN_WORDS  = { defend = 'joining fights with you, or when attacked', me = 'joining fights with you only', order = 'fighting only on your order' }
-- (2026-12-17) Engage distance: the furthest they go to fight, from their mark, the camp, else you
C.ENGAGE      = { low = 5, high = 60, default = 20 }
C.GETUP       = set('safe now call')
C.SWITCH      = set('on off')
C.KEPT        = set('followdist engage defend getup rest restfight pos range autoattack weakness raisewait engagedist ' ..
    'tankpos meleepos rangedpos spacing') -- (their standing values: a bare reset keeps them)
-----------------------------------
-- (2026-12-16, the owner: "when you pick a specific party member for a tactic, you should be able to set the member specific
-- settings such as position, range and attack") Position, Range and Attack as calls: "mira position ta", "mira range melee",
-- "mira autoattack off". A standing value of the member while a tactic that says it is on, or an order by hand: the member's
-- own setting (Plan > Members, the char vars SQUAD_POS_ / SQUAD_RANGE_ / SQUAD_AUTOATK_) is never written; the rule build reads
-- the value in force (squad.lua xi.squad.settingNow, through C.planValue) and comes back to the own setting when the call
-- ends. Not rows of the Defaults: the member's own setting is their base. The values are the Members table's (the release's
-- numbers). (review 2026-12-16) Where a member stands at the enemy is ONE kind, 'side': the calls "front" and "side" (also said
-- "position front | side") and "position normal | behind | ta | withyou | tank" (call key 'pos'). Setting one form ends the
-- other for those members; in a list the first fitting row of either form decides; ending the kind ends all three. Front and
-- side may be rows of the Defaults, the other positions not (C.notDefault).
-----------------------------------
C.MEMBER_CALLS =
{
    -- (2026-12-17, the owner: one concept) any | behind | side | front, at whatever Range it stands; and three places of their own
    setpos     = { key = 'pos', values = { any = 7, normal = 7, behind = 1, side = 6, front = 5, ta = 2, withyou = 3, tank = 4 } },
    setrange   = { key = 'range', values = { auto = 0, melee = 1, close = 4, near = 5, mid = 2, long = 6, far = 3 } },
    autoattack = { key = 'autoattack', values = { auto = 0, job = 0, melee = 3, on = 1, ranged = 4, off = 5 } }, -- (2026-12-17; on: the word of before)
}
C.MEMBER_KINDS = set('range autoattack') -- (the kinds of a member's own settings that are no rows of the Defaults; 'pos' is kind 'side')

-- (2026-12-17, the owner) where they stand in a fight is four rows of the Defaults: "tankpos front | <mark>" (the active tank),
-- "meleepos <v>" (those up close), "rangedpos <v>" (all others), "spacing <yalms>" between those who stand back; 0 = close
-- together. Which one counts for a member is told each moment from what it does (alliance_stand.lua)
C.DIRECTION   = { any = 'any', normal = 'any', behind = 'behind', side = 'side', front = 'front', ta = 'ta', withyou = 'withyou', tank = 'tank' }
-- (places of their own kind, for a person: your Trick Attack partner, with you, behind the tank; the numbers bots.lua reads)
C.OWN_PLACE   = { ta = 2, withyou = 3, tank = 4 }
C.SPACING     = { low = 0, high = 20, default = 3, spread = 6 } -- (spread: the old word "spread" without a number)
C.DIRECTION_SAID = { any = 'in any direction of it', behind = 'behind it', side = 'at its side', front = 'in front of it', ta = 'your Trick Attack partner', withyou = 'with you',
    tank = 'behind the tank' }

-- (2026-12-17, the owner) Rest between fights ("rest") and Rest in fights ("restfight"), two rows of the Defaults that read alike:
-- off, or below this %: between fights HP or MP, in a fight MP (HP is the healers' there). 100: whenever it is not full
C.REST        = { low = 10, high = 100 }

-- (2026-12-17, the owner) two more base rows, about a fallen member: "weakness rest | act" (once raised, until the weakness is over:
-- it stays out of the fight and sits, its cures and Raises go on; or it acts as always) and "raisewait <minutes>" (how long it
-- waits for a Raise before it goes to its Home Point). The same in a plain party and in an alliance (alliance_form.lua
-- F.weakness, bots.lua xi.bots.raiseWait)
C.WEAKNESS    = { rest = 'rests until the weakness is over', act = 'acts normally while weakened' }
C.RAISE_WAIT  = { low = 0, high = 999, default = 3 } -- (2026-12-20, the owner) 0: it does not wait, it heads home at once

-- the value of a rest word: 0 for off, 100 for on (what plans from before say), a whole number from 10 to 100, else nil
function C.restValue(word)
    if word == 'off' then
        return 0
    elseif word == 'on' then
        return C.REST.high
    elseif not string.match(tostring(word or ''), '^%d+$') then
        return nil
    end

    return A.number(word, C.REST.low, C.REST.high)
end

function C.engageYalms(word)
    return string.match(tostring(word or ''), '^%d+$') ~= nil and A.number(word, C.ENGAGE.low, C.ENGAGE.high) or nil
end

function C.raiseMinutes(word)
    return string.match(tostring(word or ''), '^%d+$') ~= nil and A.number(word, C.RAISE_WAIT.low, C.RAISE_WAIT.high) or nil
end

-- (said for a call word with a who in front and words after it that do not fit)
local USAGE =
{
    hold       = 'hold | hold melee | hold magic | hold 2hr, and "off" after it to end it',
    go         = 'go = hold off',
    tankswap   = 'tank swap | <name> tank',
    support    = 'support pt1 | pt2 | pt3 | off',
    mb         = 'mb fire | ice | wind | earth | thunder | water | light | dark | off',
    tactic     = 'tactic <name> | tactic <name> off | tactic',
    keepasleep = 'keep asleep <t> | keep asleep off',
    kill       = 'kill <t> [next | last | number] | kill | kill off',
    reset      = 'reset | reset tactics | reset all',
    release    = '<name> release yes | release all yes',
    getup      = '<name> get up | get up',
    readycheck = 'readycheck',
    assist     = 'assist off (they wait for your order) | assist on (they join fights by themselves)',
    join       = 'join defend (with you, or when attacked) | join me (with you only) | join order (only on your order)',
    engagedist = 'engage distance <5-60> (yalms from their mark, the camp, else you)',
    defend     = 'defend on (= join defend) | defend off (= join me)',
    rest       = 'rest off | rest <10-100> (between fights, when HP or MP is below that %; 100 = whenever not full)',
    afterraise = 'getup safe | getup now | getup call (after a Raise); get up: up now',
    followdist = 'follow normal | follow close | follow far',
    restfight  = 'restfight off | restfight <10-100> (in a fight, when MP is below that %; 100 = whenever not full)',
    weakness   = 'weakness rest | weakness act (after a Raise, until the weakness is over)',
    raisewait  = 'raisewait <minutes> (with no Raise after this long: to its Home Point; 0 = no wait, home at once)',
    setpos     = 'position any | behind | side | front | ta | withyou | tank',
    tankpos    = 'tankpos front (in front of it, where the fight is) | tankpos <mark>',
    meleepos   = 'meleepos any | behind | side | front (those up close); for a person, a role or a party also ta | withyou | tank',
    rangedpos  = 'rangedpos any | behind | side | front (those who stand back, at their Range); for a person, a role or a party also ta | withyou | tank',
    spacing    = 'spacing <0-20> (yalms between those who stand back; 0 = close together)',
    setrange   = 'range auto | melee | close | near | mid | long | far',
    autoattack = 'autoattack auto (by job) | melee | ranged | off (hits, shots, neither)',
}

-- (2026-12-16, plans1) is this player's plan in use (xi.squad.plansOn: the switch on and New squadmates)?
local function plansOn(player)
    local squad = rawget(xi, 'squad')
    local on = type(squad) == 'table' and rawget(squad, 'plansOn') or nil
    return type(on) == 'function' and player ~= nil and on(player) == true
end

C.plansOn = plansOn

-- (2026-12-16, plans; bots.lua) the member's standing value of a kind of the plan's Defaults ('followdist', 'engage', 'defend',
-- 'getup', 'rest'), set by a row, a tactic or an order; nil without plans or with none: then the player's own setting holds, as
-- in the release
-- (2026-12-16, review) asked per bot per turn: whether plans are on is kept on the record (c.plansOn, read again after
-- C.PLANS_EVERY seconds and at every 'plan' event): xi.squad.plansOn may read the database (the body mode). The record is
-- the member's own, found as A.call finds it (a member of party 2 or 3, a guest's member in another player's alliance), and
-- plans are asked of that record's player, whose plan gave the value; the leader the bot follows stands in while that player
-- is away
C.PLANS_EVERY = 5
-- (2026-12-17) C.plansFor: the test itself, for what differs from the release only for a player who uses plans
function C.plansFor(bot, leader)
    local c = leader ~= nil and bot ~= nil and A.recordOf(bot) or nil
    if c == nil then
        return false
    end

    local now = GetSystemTime()
    if c.plansAt == nil or now - c.plansAt >= C.PLANS_EVERY then
        local owner = c.id == leader:getID() and leader or (GetPlayerByID ~= nil and GetPlayerByID(c.id)) or leader
        c.plansOn, c.plansAt = plansOn(owner), now
    end

    return c.plansOn == true
end

-- (2026-12-17) the Position of this member as the number bots.lua reads (0: none of its own kind): "position <v>" of a tactic or an
-- order, else a row that gives it a place of its own kind; a direction is alliance_stand.lua's. nil without plans: its own setting
function C.positionNow(bot, leader)
    if not C.plansFor(bot, leader) then
        return nil
    end

    local now = A.call(bot, 'pos')
    if now ~= nil then
        return now
    end

    local melee, ranged = C.OWN_PLACE[A.call(bot, 'meleepos') or ''] or 0, C.OWN_PLACE[A.call(bot, 'rangedpos') or ''] or 0
    if melee == ranged then
        return melee
    end

    local okP, party = pcall(require, 'modules/custom/lua/bots_party')
    local back = okP and type(party) == 'table' and type(party.stayBack) == 'function' and party.stayBack(bot)
    return back and ranged or melee
end

function C.planValue(bot, leader, key)
    if not C.plansFor(bot, leader) then
        return nil
    end

    return A.call(bot, key)
end

local function join(list, sep, from, to)
    return table.concat(list, sep, from, to)
end

local function lowerName(entity)
    return string.lower(tostring(entity:getName()))
end

-- which party of the alliance an entity is in, for a player too: the id of its party's leader
local function partyKey(entity)
    local ok, leader = pcall(entity.getPartyLeader, entity)
    return ok and leader ~= nil and leader:getID() or entity:getID()
end

-- one member of the group says it, with the who-words you used in front ("pt2: holding")
local function reply(ctx, members, line)
    local said = line
    if ctx.label ~= nil then
        said = string.format('%s: %s', ctx.label, line)
    end

    A.answer(ctx.player, #members > 0 and members or ctx.all, said)
    return true
end

-- (2026-12-15) a call that cannot be done says why, as reply does; a tactic running its calls keeps the why (C.failed) for
-- its one answer
local function refuse(ctx, members, line)
    C.failed = line
    return reply(ctx, members, line)
end

-- (2026-12-15) while a line runs for some members only (C.lineFor: a tactic turned off returns what it changed to the
-- plan's Defaults for the members it reached), { [member id] = true }; nil otherwise
C.limit = nil

-- the members of a list the line may reach (all of them when no limit is set)
local function limited(list)
    if C.limit == nil then
        return list
    end

    local out = {}
    for _, member in ipairs(list or {}) do
        if C.limit[member:getID()] then
            out[#out + 1] = member
        end
    end

    return out
end

-- who a call reaches when the line names nobody: everyone you control, or a role
local function reach(ctx, default)
    if ctx.members ~= nil then
        return ctx.members
    elseif default == 'all' then
        return ctx.all
    end

    return limited(A.role(ctx.player, default) or {})
end

-- how many parties the alliance this player is in has (1: no alliance), and whether another real player is in it (with
-- no alliance: in its party)
local function parties(player)
    local seen, count, others = {}, 0, false
    local okA, alliance = pcall(player.getAlliance, player)
    for _, member in pairs(okA and alliance or {}) do
        local key, id = partyKey(member), member:getID()
        if not seen[key] then
            seen[key], count = true, count + 1
        end

        others = others or (id ~= player:getID() and member:getObjType() == xi.objType.PC and not BotIsBot(id))
    end

    return math.max(1, count), others
end

-- the members a who-word names by name ("Mira hold", "Koten and Mira to camp"), not by party, job or role
local function named(player, who)
    local list = {}
    for _, selector in ipairs(who or {}) do
        if selector.name ~= nil then
            for _, member in ipairs(A.members(player, { selector })) do
                list[#list + 1] = member
            end
        end
    end

    return list
end

-- is one of them under a position call (to, layout, away ...)?
local function positioned(members)
    for _, member in ipairs(members) do
        for key in pairs(A.callsOf(member) or {}) do
            if A.POSITION[key] then
                return true
            end
        end
    end

    return false
end

-- the monster a call names: "it" and its like are what you target; else by its name (custom/v2/words.lua)
local function monster(ctx, said)
    if IT[said] then
        return W.enemy(ctx.player, ctx.all, nil)
    end

    return W.foe(ctx.player, ctx.all, said, true)
end

local function monsterName(mob)
    return (tostring(mob:getName()):gsub('_', ' '))
end

-- what a monster starts from now on is remembered, for "!squad watchlist <list> add last"
function C.watch(mob)
    if
        mob == nil or
        mob:getObjType() ~= xi.objType.MOB or
        mob:getLocalVar('ALLY_WATCHED') == 1
    then
        return
    end

    local now = GetSystemTime()
    for id, seen in pairs(C.seen) do
        if now - seen.at > 1800 then
            C.seen[id] = nil
        end
    end

    mob:setLocalVar('ALLY_WATCHED', 1)
    mob:addListener('WEAPONSKILL_STATE_ENTER', 'ALLY_WATCH_SKILL', function(m, skillId)
        C.seen[m:getID()] = { skill = skillId, at = GetSystemTime() }
    end)

    mob:addListener('MAGIC_START', 'ALLY_WATCH_SPELL', function(m, _, spell)
        C.seen[m:getID()] = { spell = spell:getID(), at = GetSystemTime() }
    end)
end

-----------------------------------
-- Who
-----------------------------------

-- the who-words from word i on. -> who (nil: none), the word after them, new, problem
-- new: a who-word custom/v2/words.lua does not read itself (it knows one member's name, and "all")
-- wide: in an alliance, or "!p". Only there are "everyone" and "everybody" who-words of ours: in one party they reach
-- all for a call ("everyone hold"), and any other line with them is read as it was before ("everyone ready?" is talk)
local function readWho(player, toks, i, all, wide)
    local who, typed, new = {}, {}, false
    local count, others = parties(player)
    while toks[i] ~= nil do
        local word, sel, used = toks[i], nil, 1
        -- (a member's name goes before a job or a role of that name: a squadmate called Sam, War or Nin is reached by it)
        local named = false
        for _, member in ipairs(all) do
            named = named or lowerName(member) == word
        end

        local party = A.partyWord(player, word)
        if
            party == nil and
            (word == 'party' or word == 'pt') and
            A.number(toks[i + 1], 1, 3) ~= nil
        then
            party, used = A.partyWord(player, string.format('pt%s', toks[i + 1])), 2
        end

        if EVERYONE[word] then
            sel, new = { all = true }, new or (wide == true and word ~= 'all')
        elseif party ~= nil then
            sel, new = { party = party }, true
            local with = toks[i + used] or ''
            if with ~= 'run' and A.JOB_ID[with] ~= nil then
                sel.job, used = A.JOB_ID[with], used + 1
            elseif ROLES[with] then
                sel.role, used = with, used + 1
            end
        elseif named then
            sel = { name = word }
        elseif word ~= 'run' and A.JOB_ID[word] ~= nil then -- ("run" is a word of its own)
            sel, new = { job = A.JOB_ID[word] }, true
        elseif ROLES[word] then
            sel, new = { role = word }, true
        end

        if sel == nil then
            -- another player's member, in your alliance or your party: it does not take your calls
            local okA, alliance = pcall(player.getAlliance, player)
            for _, member in pairs(#who == 0 and (count > 1 or others) and okA and alliance or {}) do
                if lowerName(member) == word and BotIsBot(member:getID()) then
                    return nil, i + 1, false, string.format('%s is not yours', member:getName())
                end
            end

            break
        end

        -- (typed is kept by the place in who: a selector with no job leaves its place empty, so the words stay with theirs)
        who[#who + 1] = sel
        typed[#who] = sel.job ~= nil and toks[i + used - 1] or nil
        i = i + used
        if toks[i] ~= 'and' then
            break
        end

        i = i + 1
    end

    if #who == 0 then
        return nil, i, false, nil
    end

    -- each of them must reach somebody: a party you do not control says so
    for n, sel in ipairs(who) do
        if #A.members(player, { sel }) == 0 then
            local what = sel.role or typed[n] or 'members'
            if sel.party == nil then
                return who, i, true, string.format('no %s here', what)
            elseif #A.members(player, { { party = sel.party } }) > 0 then
                return who, i, true, string.format('no %s in %s', what, A.partyName(player, sel.party))
            end

            -- (a party of the alliance that holds none of your members is another player's, unless it is the one you are
            -- in: the parties are numbered as the game numbers them, so your own need not be pt1)
            local own = type(A.partyOfPlayer) == 'function' and A.partyOfPlayer(player) or 1
            local taken = sel.party ~= own and count >= sel.party
            -- (fix 8, regression 2 finding 8) one party and no alliance: there is no pt2 or pt3 ("pt2 hold" said "nobody is
            -- in pt2"). Said as CALL.support says it ("support pt2"), for a line that is a call
            if count == 1 and sel.party ~= own and not A.formed(player) then
                return who, i, true, C.NO_ALLIANCE
            end

            return who, i, true, string.format(taken and '%s is not yours' or 'nobody is in %s', A.partyName(player, sel.party))
        end
    end

    return who, i, new or #who > 1, nil
end

-----------------------------------
-- The calls. Each: fn(ctx) -> true (done or answered), false (these words are no call: talk), or 'old' (bots.lua does it)
-- ctx = { player, all = everyone you control, who, members = who the who-words reach (nil: none given), label, args }
-----------------------------------
local CALL = {}

-- "hold": they stay in the fight and keep their hate, cures and support, but stop that damage (the engine's gates)
CALL.hold = function(ctx)
    local args = ctx.args
    local off = args[#args] == 'off'
    local count = #args - (off and 1 or 0)
    local what = HOLDS[args[1] or '']
    if count > 1 or (count == 1 and what == nil) then
        return false
    elseif what == 'all' then
        count, what = 0, nil -- (2026-12-16: the menu's Hold "everything")
    end

    local members = reach(ctx, 'all')
    if what == '2hr' then
        A.setCall(ctx.player, members, 'hold2hr', not off and true or nil)
        return reply(ctx, members, off and '2hr hold off' or 'holding 2hr')
    end

    -- "hold melee" after "hold magic" holds both, "hold melee off" leaves the other: one value for each mix
    local groups, held = {}, false
    for _, member in ipairs(members) do
        local now = A.call(member, 'hold') or {}
        local melee, magic = now.melee == true, now.magic == true
        held = held or melee or magic
        if count == 0 then
            melee, magic = not off, not off
        elseif what == 'melee' then
            melee = not off
        else
            magic = not off
        end

        local key = string.format('%s%s', melee and 'm' or '-', magic and 'g' or '-')
        groups[key] = groups[key] or { melee = melee, magic = magic, members = {} }
        table.insert(groups[key].members, member)
    end

    if off and not held and (C.making or C.running ~= nil) then
        return reply(ctx, members, 'hold off') -- (2026-12-17) a row that keeps a member out of the holds below it: no problem
    elseif off and not held then
        return ctx.wide and refuse(ctx, members, 'not holding') -- (in one party: talk, "hold off a moment")
    end

    -- (2026-12-17) a hold said after an attack order counts at once (not one a list makes again: C.making)
    for _, member in ipairs((not off and not C.making) and members or {}) do
        local st = type(xi.bots.state) == 'function' and xi.bots.state(member:getID()) or nil
        if st ~= nil then
            st.lift = nil
        end
    end

    for _, group in pairs(groups) do
        local value = nil
        if group.melee or group.magic then
            value = { melee = group.melee or nil, magic = group.magic or nil }
        end

        A.setCall(ctx.player, group.members, 'hold', value)
    end

    if off then
        return reply(ctx, members, what ~= nil and string.format('%s hold off', what) or 'hold off')
    end

    return reply(ctx, members, what ~= nil and string.format('holding %s', what) or 'holding')
end

-- "go" is "hold off" and nothing else: it never ends the two-hour hold ("go to wall" is the call "to")
CALL.go = function(ctx)
    if #ctx.args > 0 then
        return false
    end

    local members, held = reach(ctx, 'all'), false
    for _, member in ipairs(members) do
        held = held or A.call(member, 'hold') ~= nil
    end

    if not held and (C.making or C.running ~= nil) then
        return reply(ctx, members, 'not holding') -- (2026-12-15) a tactic's "go" with nothing held: nothing to end, no problem
    elseif not held and (ctx.who == nil or not ctx.wide) then
        return false -- (nothing is held: "go" is talk; so is "Mira go" in one party)
    elseif not held then
        return refuse(ctx, members, 'not holding')
    end

    A.clearCall(ctx.player, members, 'hold')
    return reply(ctx, members, 'hold off')
end

-- the member a tank swap names: the one word after the call ("tank swap Koten"), or the one name in front of it
-- ("Koten tank swap"). -> its name as it is written, or nil; and false when the words are no such call
local function swapName(ctx)
    local name = ctx.args[1]
    if #ctx.args > 1 or (name ~= nil and ctx.who ~= nil) then
        return nil, false
    elseif name == nil and ctx.who ~= nil then
        name = #ctx.who == 1 and ctx.who[1].name or nil
    end

    for _, member in ipairs(name ~= nil and ctx.all or {}) do
        if lowerName(member) == name then
            return member:getName(), true
        end
    end

    return nil, ctx.args[1] == nil
end

-- the next tank, or the member named, is the main tank from now (a member that was no tank is one now)
local function tankSwap(ctx, name)
    if name == nil and #(A.role(ctx.player, 'tanks') or {}) == 0 then
        return refuse(ctx, {}, 'no tank here: <name> tank makes that member the tank')
    end

    local tank, why = A.swap(ctx.player, name)
    if tank == nil then
        return refuse(ctx, {}, why or 'no other tank')
    end

    A.answer(ctx.player, { tank }, why == 'coming' and 'going to the monster first, then I take it' or 'tanking now')
    return true
end

-- (2026-12-16, item 8) a name the plan's line-up or the squad knows, for a member that is not out ("tank swap Zed" with Zed at
-- home is refused with why, not taken as talk)
local function knownName(player, word)
    local c = A.record(player)
    for party = 1, 3 do
        for _, name in ipairs(c ~= nil and c.plan.lineup[party] or {}) do
            if name == word then
                return true
            end
        end
    end

    for _, mate in ipairs(type(GetSquad) == 'function' and GetSquad(player:getID()) or {}) do
        if string.lower(tostring(mate.name)) == word then
            return true
        end
    end

    return false
end

-- "tank swap", "swap tank", "tankswap": the next tank takes over. With a name, "tank swap Koten", "Koten tank swap": that
-- member does
CALL.tankswap = function(ctx)
    local name, fits = swapName(ctx)
    if not fits and #ctx.args == 1 and ctx.who == nil and knownName(ctx.player, ctx.args[1]) then
        return refuse(ctx, {}, string.format('%s is not out: a tank swap takes a member that is out', ctx.args[1]))
    elseif not fits then
        return false
    elseif name == nil and ctx.who ~= nil then
        return ctx.wide and refuse(ctx, ctx.members, 'tank swap is for the tanks: tank swap, or <name> tank')
    end

    return tankSwap(ctx, name)
end

-- "Koten tank": the short form, for a member by its name only. "tank" alone, or with more words, is talk
CALL.tank = function(ctx)
    local name = #ctx.args == 0 and ctx.who ~= nil and swapName(ctx) or nil
    if name == nil then
        return false
    end

    return tankSwap(ctx, name)
end

-- "swap", "swap Koten", "Koten swap": in an alliance the tank swap (the owner, 2026-12-14: players type it; "tank swap"
-- stays the name the help teaches). Outside one "swap" alone says too little to be a call (2026-12-13) and gets the hint.
-- Anything else ("swap places", "swap to whm", "swap gear") is talk everywhere
CALL.swap = function(ctx)
    local name, fits = swapName(ctx)
    if not fits then
        return false
    elseif ctx.allied and name == nil and ctx.who ~= nil then
        return refuse(ctx, ctx.members, 'tank swap is for the tanks: tank swap, or <name> tank')
    elseif ctx.allied then
        return tankSwap(ctx, name)
    end

    A.answer(ctx.player, ctx.all, string.format('tank swap = the next tank takes over; %s tank = %s takes over', name or '<name>',
        name or 'that member'))
    return true
end

-- "kill <t> [next | last | n]", "kill" (the order), "kill off": everyone's damage goes to the first alive in the order
CALL.kill = function(ctx)
    local args, player = ctx.args, ctx.player
    if ctx.who ~= nil then
        return refuse(ctx, ctx.members, 'the primary target is for everyone: kill <t>')
    end

    local count, place, unkited = #args, nil, false
    if count == 1 and args[1] == 'off' then
        A.clearKill(player)
        return reply(ctx, ctx.all, 'primary target cleared')
    elseif count > 1 and (args[count] == 'next' or args[count] == 'last') then
        place, count = args[count], count - 1
    elseif count > 1 and A.number(args[count], 1) ~= nil then
        place, count = A.number(args[count], 1), count - 1
    end

    if count > 0 then
        local mob = monster(ctx, join(args, ' ', 1, count))
        if mob == nil and IT[args[1]] then
            return refuse(ctx, ctx.all, 'no target to make primary')
        elseif mob == nil then
            return false
        end

        A.setKill(player, mob, place)
        C.watch(mob)
        local c = A.record(player)
        if c ~= nil and c.attackKill == mob:getID() then
            c.attackKill = nil -- (named by the player now: "stop" leaves it)
        end

        -- (2026-12-15) the player's word goes first: a kill order that names a kited monster ends the kite
        unkited = type(A.marks) == 'table' and type(A.marks.release) == 'function' and A.marks.release(player, mob) or false
        -- (2026-12-17, the owner) it never touches a hold: with "hold melee" the mages cast on it and the melee stay. Only an attack
        -- order lifts one (alliance.lua A.liftOf)
    end

    local names = {}
    for _, id in ipairs(A.kill(player) or {}) do
        local mob = xi.v2.requests.mob(player, id)
        names[#names + 1] = mob ~= nil and monsterName(mob) or nil
    end

    local line = 'no primary target'
    if #names > 1 then
        line = string.format('primary target: %s, then %s', names[1], join(names, ', ', 2))
    elseif #names == 1 then
        line = string.format('primary target: %s', names[1])
    end

    return reply(ctx, ctx.all, unkited and string.format('%s (kite off)', line) or line)
end

-- (fix 10) names in `room` bytes of a chat line: as many as fit, then "and n more"
local function fitNames(names, room)
    for count = #names, 1, -1 do
        local text = join(names, ', ', 1, count)
        if count < #names then
            text = string.format('%s and %d more', text, #names - count)
        end

        if #text <= room or count == 1 then
            return text
        end
    end

    return ''
end

-- (2026-12-16) is this call one of the words of the sleep adds switch that is gone? -> 'on' ("sleep adds", "keep asleep",
-- "keep asleep adds", with any who), 'off' ("sleep adds off"), or nil (any other call; "keep asleep <t>" and "keep asleep off"
-- are orders)
function C.sleepWords(text)
    local okR, _, _, _, _, said, name = pcall(C.rowKey, text, true)
    if not okR or said == nil then
        return nil
    elseif name == 'sleepadds' then
        return string.match(said, ' off$') and 'off' or 'on'
    elseif name == 'keepasleep' and (said == 'keep asleep' or said == 'keep asleep adds') then
        return 'on'
    end

    return nil
end

-- (2026-12-16) "sleep adds", "sleep adds off" (and "keep asleep" with nothing or "adds" after it, their old spellings): no
-- switch any more, one plain answer (C.SLEEP_GONE), nothing changes
CALL.sleepadds = function(ctx)
    if #ctx.args > 0 and not (#ctx.args == 1 and ctx.args[1] == 'off') then
        return false -- ("sleep adds are annoying": talk)
    end

    return refuse(ctx, {}, C.SLEEP_GONE)
end

-- "keep asleep <t>", "keep asleep off": the only monster the sleepers' sleep rules may take while it stands (ALLY_SLEEP holds
-- its id, alliance.lua refresh), until "keep asleep off", a reset or the monster's death. The sleepers: the ones "!squad role
-- sleepers" names, else every member whose rules can sleep (alliance.lua A.AUTO). A standing order of its own kind
-- (keepasleep: an In force chip, ended alone)
CALL.keepasleep = function(ctx)
    local args = ctx.args
    if #args == 1 and args[1] == 'off' then
        local ended = {}
        for _, member in ipairs(reach(ctx, 'all')) do
            if type(A.call(member, 'keepasleep')) == 'number' then
                ended[#ended + 1] = member
            end
        end

        A.clearCall(ctx.player, ended, 'keepasleep')
        return reply(ctx, ended, 'keep asleep off')
    elseif #args == 0 or (#args == 1 and args[1] == 'adds') then
        -- (the old spellings of "sleep adds": its one answer, as "sleep adds" itself)
        return CALL.sleepadds({ player = ctx.player, all = ctx.all, args = {}, label = ctx.label })
    end

    local mob = monster(ctx, join(args, ' '))
    if mob == nil then
        return false
    end

    local value = mob:getID()
    C.watch(mob)
    -- (fix 10, the owner: a role makes nobody sleep) a member whose rules have no sleep row takes no duty, named or not:
    -- the answer names it. One whose rules are not known is taken as before
    local able, lacking = {}, {}
    for _, member in ipairs(reach(ctx, 'sleepers')) do
        local can, byRules = A.ableTo(member, 'sleepers')
        if byRules and not can then
            lacking[#lacking + 1] = member:getName()
        else
            able[#able + 1] = member
        end
    end

    local members = able
    local room = A.SAY_MAX - (ctx.label ~= nil and #ctx.label + 2 or 0)
    if #members == 0 and not A.formed(ctx.player) and #lacking > 0 then
        local tail = '. Give a mage the Stock Alliance set in Gambits, or a sleep rule of your own'
        return refuse(ctx, {}, string.format('no sleep rule: %s%s', fitNames(lacking, room - 15 - #tail), tail))
    elseif #members == 0 and not A.formed(ctx.player) then
        -- (fix 10) a party's sleepers are the ones with a sleep row in their rules: a Black Mage on its Stock set has none
        -- (the sleep rows are in the Stock Alliance set), so "nobody here can sleep" was not true. Naming a role adds no row
        return refuse(ctx, {}, 'no sleep rule here: give a mage the Stock Alliance set in Gambits, or a sleep rule of your own')
    elseif #members == 0 and #lacking > 0 then
        return refuse(ctx, {}, string.format('nobody here can sleep. No sleep rule: %s', fitNames(lacking, room - 40)))
    elseif #members == 0 then
        return refuse(ctx, {}, 'nobody here can sleep')
    end

    A.setCall(ctx.player, members, 'keepasleep', value)
    local said = string.format('keeping %s asleep', monsterName(xi.v2.requests.mob(ctx.player, value)))

    if #lacking == 0 then
        return reply(ctx, members, said)
    end

    local keepers = {}
    for i, member in ipairs(members) do
        keepers[i] = member:getName()
    end

    local lack = fitNames(lacking, math.floor((room - #said - 19) / 2))
    local keep = fitNames(keepers, room - #said - 19 - #lack)
    return reply(ctx, members, string.format('%s: %s. No sleep rule: %s', said, keep, lack))
end

-- (2026-12-14) "assist off" / "assist on" ("pt2 assist off", "Koten assist on"): whether they join fights by themselves.
-- Off: only what they are ordered to fight (attack, kill, !squad attack) and, by "Defend the party", what attacks them or
-- their party; on: as before. A switch (alliance.lua A.assists): a bare "reset" keeps it. "assist" alone, or with other
-- words, is talk ("assist me")
CALL.assist = function(ctx)
    local value = ctx.args[1]
    if #ctx.args ~= 1 or (value ~= 'on' and value ~= 'off') then
        return false
    elseif plansOn(ctx.player) then
        ctx.args = { value == 'on' and 'defend' or 'order' } -- (2026-12-17: with plans the row Join fights)
        return CALL.join(ctx)
    end

    local members = reach(ctx, 'all')
    A.setCall(ctx.player, members, 'assist', value)
    return reply(ctx, members, value == 'on' and 'auto-assist on: joining fights' or 'auto-assist off: waiting for your order')
end

-- (2026-12-17, the owner: "one row, not two that can contradict each other") "join defend | me | order": when they fight by
-- themselves, a standing value of the member. It is kept as the three calls bots.lua reads (xi.bots.joins): assist, engage, defend
local function setJoin(player, members, value)
    A.setCall(player, members, 'assist', value == 'order' and 'off' or 'on')
    A.setCall(player, members, 'engage', value ~= 'order' and 1 or nil)
    A.setCall(player, members, 'defend', value == 'defend' and 'on' or 'off')
end

-- the value of this member now: 'defend' (also with no call), 'me' or 'order'
function C.joinOf(member)
    if A.call(member, 'assist') == 'off' then
        return 'order'
    end

    return A.call(member, 'defend') == 'off' and 'me' or 'defend'
end

CALL.join = function(ctx)
    local word = ctx.args[1]
    local value = C.JOIN[word] and word or C.JOIN_OLD[word]
    if #ctx.args ~= 1 or value == nil then
        return false
    end

    local members = reach(ctx, 'all')
    setJoin(ctx.player, members, value)
    if word == 'first' then
        return reply(ctx, members, string.format('%s ("after my first hit" is the member\'s own Wait now: Plan > Members)', C.JOIN_WORDS[value]))
    end

    return reply(ctx, members, C.JOIN_WORDS[value])
end

-- "defend on | off", the words of before: from "with me only" to "with me, or if attacked" and back. Those that fight on your order
-- only stay so, and the answer says it
CALL.defend = function(ctx)
    local value = ({ on = 'defend', off = 'me' })[ctx.args[1]]
    if #ctx.args ~= 1 or value == nil then
        return false
    end

    local members, waiting = {}, {}
    for _, member in ipairs(reach(ctx, 'all')) do
        local list = C.joinOf(member) == 'order' and not C.making and waiting or members
        list[#list + 1] = member
    end

    if #members == 0 and #waiting > 0 then
        return refuse(ctx, waiting, 'we fight only on your order: "join defend" lets us fight what attacks us')
    end

    setJoin(ctx.player, members, value)
    return reply(ctx, members, C.JOIN_WORDS[value])
end

CALL.engagedist = function(ctx)
    local yalms = C.engageYalms(ctx.args[1])
    if #ctx.args ~= 1 or yalms == nil then
        return false
    end

    local members = reach(ctx, 'all')
    A.setCall(ctx.player, members, 'engagedist', yalms)
    return reply(ctx, members, A.describe.engagedist(yalms))
end

-- (2026-12-17) a rest value in words, the same everywhere a player reads it
function C.restWords(value, kind)
    if value == 0 then
        return kind == 'rest' and 'no rest between fights (only when you rest)' or 'no rest in fights'
    end

    return string.format(kind == 'rest' and 'rest between fights below %d%% HP or MP' or 'rest in fights below %d%% MP', value)
end

-- (2026-12-16, F5: the owner, "it feels like it should just be a default"; 2026-12-17: both alike) "rest off | <10-100>" and
-- "restfight off | <10-100>": the Defaults rows Rest between fights and Rest in fights, standing values of the member (0 off, else
-- the % below which it rests), read by bots.lua (xi.bots.restRules; xi.bots.fightPause) before your own !squad idlerest and
-- !squad restfight
for _, kind in ipairs({ 'rest', 'restfight' }) do
    CALL[kind] = function(ctx)
        local value = C.restValue(ctx.args[1])
        if #ctx.args ~= 1 or value == nil then
            return false
        end

        local members = reach(ctx, 'all')
        A.setCall(ctx.player, members, kind, value)
        return reply(ctx, members, C.restWords(value, kind))
    end
end

CALL.weakness = function(ctx)
    local value = ctx.args[1]
    if #ctx.args ~= 1 or C.WEAKNESS[value] == nil then
        return false
    end

    local members = reach(ctx, 'all')
    A.setCall(ctx.player, members, 'weakness', value)
    return reply(ctx, members, A.describe.weakness(value))
end

CALL.raisewait = function(ctx)
    local minutes = C.raiseMinutes(ctx.args[1])
    if #ctx.args ~= 1 or minutes == nil then
        return false
    end

    local members = reach(ctx, 'all')
    A.setCall(ctx.player, members, 'raisewait', minutes)
    return reply(ctx, members, A.describe.raisewait(minutes))
end

-- (2026-12-16, item 7) "position <v>", "range <v>", "autoattack <v>": the member's Position, Range or Attack while the call stands
-- (C.MEMBER_CALLS); with plans "front" and "side" alone are "position front" and "position side"
local function memberCall(ctx)
    local spec = C.MEMBER_CALLS[ctx.name]
    local word = ctx.args[1]
    if #ctx.args ~= 1 then
        return false
    elseif spec.values[word] == nil then
        return false
    end

    local members = reach(ctx, 'all')
    if spec.key == 'pos' then
        A.endCalls(ctx.player, members, { front = true, side = true }) -- (one kind: the later form replaces the other)
    end

    A.setCall(ctx.player, members, spec.key, spec.values[word])
    return reply(ctx, members, string.format('%s %s (until the order or the tactic ends)', spec.key == 'pos' and 'position' or C.SAID[spec.key], word))
end

-- "tankpos front | <mark>": where the active tank holds the monster
CALL.tankpos = function(ctx)
    local name = ctx.args[1]
    if #ctx.args == 2 and (name == 'on' or name == 'to') then
        name = ctx.args[2]
    elseif #ctx.args ~= 1 then
        return false
    end

    local members = reach(ctx, 'all')
    if
        name ~= 'front' and
        not C.making and
        (A.marks == nil or A.marks.get(ctx.player, ctx.player:getZoneID(), name) == nil)
    then
        return refuse(ctx, members, string.format('no mark called %s here', name))
    end

    A.setCall(ctx.player, members, 'tankpos', name)
    return reply(ctx, members, A.describe.tankpos(name))
end

for _, kind in ipairs({ 'meleepos', 'rangedpos' }) do
    CALL[kind] = function(ctx)
        local value = C.DIRECTION[ctx.args[1] or '']
        if #ctx.args ~= 1 or value == nil then
            return false
        end

        local members = reach(ctx, 'all')
        A.setCall(ctx.player, members, kind, value)
        return reply(ctx, members, A.describe[kind](value))
    end
end

CALL.spacing = function(ctx)
    local yalms = A.number(ctx.args[1], C.SPACING.low, C.SPACING.high)
    if #ctx.args ~= 1 or yalms == nil then
        return false
    end

    local members = reach(ctx, 'all')
    A.setCall(ctx.player, members, 'spacing', yalms)
    return reply(ctx, members, A.describe.spacing(yalms))
end

-- the words of before, with plans: "side" and "front" are a Position, "spread <n>" is the spacing (and ends "stack"); " off" gives
-- it back to what the Defaults and the tactics that are on say. Without plans they are the calls of before (CALL.position)
for word, kind in pairs({ side = 'side', front = 'side', spread = 'spacing' }) do
    CALL[word] = function(ctx)
        local arg = ctx.args[1]
        if not plansOn(ctx.player) then
            return CALL.position(ctx)
        elseif #ctx.args > 1 or (arg ~= nil and arg ~= 'off' and (word ~= 'spread' or A.number(arg) == nil)) then
            return false
        end

        local members, ids = reach(ctx, 'all'), {}
        for _, member in ipairs(members) do
            ids[member:getID()] = true
        end

        if arg == 'off' then
            C.restore(ctx.player, { [kind] = ids })
            return reply(ctx, members, string.format('%s off', word))
        elseif word ~= 'spread' then
            ctx.name, ctx.args = 'setpos', { word }
            return memberCall(ctx)
        end

        if not C.making then
            C.dropOrders(A.record(ctx.player), { spread = ids })
            A.clearCall(ctx.player, members, 'stack')
        end

        ctx.args = { tostring(math.max(C.SPACING.low, math.min(C.SPACING.high, math.floor(A.number(arg) or C.SPACING.spread)))) }
        return CALL.spacing(ctx)
    end
end

-- (2026-12-17, the owner) "position here": the name the menu gives "stay" (Hold here until then); the old words go on working
CALL.here = function(ctx)
    if #ctx.args > 0 then
        return false
    end

    ctx.line = 'stay'
    return 'old'
end

CALL.setpos = memberCall
CALL.setrange = memberCall
CALL.autoattack = memberCall

-- (2026-12-16, plans; the Defaults row "After a Raise") "getup safe | now | call": when a member that is raised gets up (bots.lua
-- xi.bots.getUpMode reads it first). "getup" alone is "get up": the ones waiting get up now
CALL.afterraise = function(ctx)
    if #ctx.args == 0 then
        return CALL.getup(ctx)
    elseif #ctx.args ~= 1 or not C.GETUP[ctx.args[1]] then
        return false
    end

    local members = reach(ctx, 'all')
    A.setCall(ctx.player, members, 'getup', ctx.args[1])
    return reply(ctx, members, string.format('after a Raise: getting up %s', xi.bots.GETUP_WORDS[ctx.args[1]] or ctx.args[1]))
end

-- (2026-12-16, plans; the Defaults row "Follow me") "follow normal | close | far": they follow you at that distance (a
-- standing value, read by bots.lua before your own !squad follow), and "follow" as always (A.follow)
CALL.followdist = function(ctx)
    local dist = C.FOLLOW_DIST[ctx.second or '']
    if #ctx.args > 0 or dist == nil then
        return false
    end

    A.setCall(ctx.player, reach(ctx, 'all'), 'followdist', dist)
    ctx.line = 'follow'
    return 'old'
end

-- "support pt1", "pt3 healers support pt1", "support off": cures and support serve that party first
CALL.support = function(ctx)
    local args, player = ctx.args, ctx.player
    local party = A.partyWord(player, args[1] or '')
    if party == nil and #args == 2 and (args[1] == 'party' or args[1] == 'pt') then
        party = A.partyWord(player, string.format('pt%s', args[2]))
    elseif #args ~= 1 then
        return false
    end

    if args[1] == 'off' then
        local members = reach(ctx, 'all')
        A.clearCall(player, members, 'support')
        return reply(ctx, members, 'support off')
    elseif party == nil then
        return false
    elseif party ~= 1 and not A.formed(player) and parties(player) == 1 then
        return refuse(ctx, ctx.all, C.NO_ALLIANCE)
    end

    local members = reach(ctx, 'healers')
    if #members == 0 then
        return refuse(ctx, {}, 'no healers here')
    end

    A.setCall(player, members, 'support', party)
    return reply(ctx, members, string.format('supporting %s', A.partyName(player, party)))
end

-- "mb thunder", "mb off": magic bursts in that element only
CALL.mb = function(ctx)
    local args = ctx.args
    if #args ~= 1 then
        return false
    end

    local members = reach(ctx, 'all')
    if args[1] == 'off' then
        A.clearCall(ctx.player, members, 'mb')
        return reply(ctx, members, 'mb limit off')
    end

    local element = xi.element[ELEMENTS[args[1]] or '']
    if element == nil then
        return false
    end

    A.setCall(ctx.player, members, 'mb', element)
    return reply(ctx, members, string.format('bursting %s only', string.lower(ELEMENTS[args[1]])))
end

-- (2026-12-15, the owner and the developers: a tactic is a phase of the fight the player defines and calls with one press)
-- A tactic of the plan has one short list of calls (alliance_plans.lua), made when it is turned on: its rules gate goes
-- first, as before, then the list in order, now (no chat pacing). A who-word in front of the tactic call ("pt2 tactic x")
-- is also the who of every call of the list that names nobody itself. A list may call another tactic: that one's list runs
-- too, but never a tactic already running in this press (C.running). Nothing in it decides anything in a fight: it only
-- makes calls that exist.
-- (2026-12-15, the owner: "shouldn't turning it off simply reverse what it did when turning it on?") Turned off, the gate
-- goes and what its calls changed goes back to the plan's Defaults: the state is always the Defaults, then every tactic
-- that is on, in the order they were turned on. For each kind of call it made (C.KINDS) and for the members it reached,
-- that kind is cleared, the Defaults' calls of that kind are made again, then those of the tactics still on (C.restore).
-- A call that happens once (a two-hour, attack, get up, a tank swap) is not undone. c.tacticRuns[name] = { seq, by = the
-- tactic whose list turned it on, kinds = { [kind] = { [member id] = true } }, kills = { [monster id] = true } }
C.running = nil -- { [tactic] = true } while a press runs its lists
C.NO_WHO  = set('kill tankswap swap') -- calls for everyone: the who in front of a tactic is not put in front of them
-- (2026-12-16, item 8) the who a call takes in front of it (C.check refuses the others, as the call itself would): 'none' (it is
-- for everyone: the kill order), 'member' (one member by its name, or none: a tank swap with no name is the next tank of the
-- turn order), else 'all' (everyone, a party, a role, a job, a member). The orders catalogue (aldw) says it for each entry
C.WHO_FORMS = { kill = 'none', tankswap = 'member', swap = 'member', tank = 'member' }
C.current = nil -- the tactic whose list is running (a tactic it turns on remembers it: turned off with it)
-- (code review 2026-12-15) while one call of a tactic's list runs (or is made again for it), the tactic's name: the plan
-- itself is not changed by it (alliance_marks.lua: a party's mark stays the one the player or the Defaults gave it)
C.inTactic = nil
-- (code review 2026-12-15) while one call of a tactic's list runs: the members it changed, from the 'calls' events
-- (keyed: a standing call; duty: a 'calls' event with a default, none since the sleep duty is gone) and the old words' scope
C.capture = nil
C.KEY     = { hold = 'hold', hold2hr = 'hold2hr', kite = 'kite', support = 'support', mb = 'mb', engagedist = 'engagedist', getup = 'getup',
    rest = 'rest', restfight = 'restfight', range = 'range', autoattack = 'autoattack', keepasleep = 'keepasleep',
    weakness = 'weakness', raisewait = 'raisewait', tankpos = 'tankpos', meleepos = 'meleepos', rangedpos = 'rangedpos', spacing = 'spacing' }
C.SAID    = { place = 'positions', away = 'positions', side = 'positions', spread = 'positions', bring = 'positions', kite = 'kiting',
    hold = 'holds', hold2hr = '2hr hold', join = 'join fights', keepasleep = 'keep asleep', support = 'support', mb = 'burst element',
    engagedist = 'engage distance', getup = 'after a Raise', rest = 'rest between fights', restfight = 'rest in fights', kill = 'primary target',
    tactic = 'tactics', range = 'range', autoattack = 'attack', weakness = 'weakness', raisewait = 'wait for Raise', tankpos = 'tank position',
    meleepos = 'melee position', rangedpos = 'ranged position', spacing = 'ranged spacing' }

-- (code review 2026-12-15) a call no tactic may make, told from its words alone (a plan from a share code or a file is
-- vetted with it before any member is known, and a list is asked again when it runs): the first call word of the line
-- decides. -> why not, or nil. C.check below says the same for a call typed through "add".
function C.barred(text, tactic)
    local toks = W.tokens(text)
    for at = 1, #toks do
        local name = CALL_PAIR[string.format('%s_%s', toks[at], toks[at + 1] or '')] or CALL_WORD[toks[at]]
        if name ~= nil and C.NOT_IN_TACTIC[name] ~= nil then
            return C.NOT_IN_TACTIC[name]
        elseif name == 'reset' and toks[at + 1] == 'all' then
            return 'reset all ends every call itself: call it yourself'
        elseif name == 'tactic' and tactic ~= nil and toks[at + 1] == tactic then
            return string.format('a tactic does not call itself (%s)', tactic)
        elseif name ~= nil then
            return nil
        end
    end

    return nil
end

-- the parties a who names whole ("pt2", "pt2 and pt3"): the tactic is also for a member that joins them later. nil when the
-- who names anything else (a job, a role, a member)
local function wholeParties(who)
    if who == nil then
        return nil
    end

    local out = {}
    for _, sel in ipairs(who) do
        if sel.party == nil or sel.job ~= nil or sel.role ~= nil then
            return nil
        end

        out[#out + 1] = sel.party
    end

    return out
end

-- (review 2026-12-16) the names a row of the Defaults or of a tactic may give a member that is not out: every name the line-up
-- holds, and every squadmate of the player's roster, by its squad name and by its character's name (alliance_form.lua F.find
-- reads the same). Such a row fits nobody until that member is out. { [lower-case name] = true }, kept for a second per player
C.rosterCache = C.rosterCache or {}
function C.rosterNames(player)
    local pid, now = player:getID(), GetSystemTime()
    local kept = C.rosterCache[pid]
    local roster = kept ~= nil and kept.at == now and kept.names or nil
    if roster == nil then
        roster = {}
        for _, mate in ipairs(type(GetSquad) == 'function' and GetSquad(pid) or {}) do
            roster[string.lower(tostring(mate.name))] = true
        end

        local recruits = rawget(xi, 'recruits')
        if type(recruits) == 'table' and type(recruits.of) == 'function' and type(recruits.loadState) == 'function' then
            local okS, st = pcall(recruits.loadState)
            for _, id in ipairs(okS and type(st) == 'table' and (recruits.callableIds or recruits.of)(pid) or {}) do
                local e = st[id]
                if e ~= nil then
                    roster[string.lower(tostring(e.name))] = true
                    roster[string.lower(tostring(e.mn or ''))] = e.mn ~= nil or nil
                end
            end
        end

        C.rosterCache[pid] = { at = now, names = roster }
    end

    -- (the line-up as it is now: it may change within the second)
    local names = {}
    for name in pairs(roster) do
        names[name] = true
    end

    -- (2026-12-17: and "slot12", place 2 of party 1, of a shared plan whose place nobody has yet: alliance_plans.lua plans.rowWords)
    local c = A.record(player)
    for party = 1, 3 do
        for place = 1, 6 do
            names[string.format('slot%d%d', party, place)] = true
        end

        for _, name in ipairs(c ~= nil and c.plan.lineup[party] or {}) do
            names[name] = true
        end
    end

    return names
end

-- (2026-12-15) the ids of the members a line names in front of its call (everyone you lead when it names nobody), within
-- `inside` ({ [id] = true }) when it is given
local function reachOf(player, text, inside)
    local toks = W.tokens(text)
    local from = 1
    while POLITE[toks[from]] do
        from = from + 1
    end

    local all = A.all(player) or {}
    local okW, who = pcall(readWho, player, toks, from, all, true)
    -- (second review 2026-12-15) a name the line-up holds for a member that is not out is a who too (C.check): it reaches
    -- nobody, and never everyone ("zed hold" with Zed at home)
    local lined = {}
    if okW and who == nil then
        local outNames = {}
        lined = C.rosterNames(player)

        for _, member in ipairs(all) do
            outNames[lowerName(member)] = true
        end

        local at = from
        while lined[toks[at]] and not outNames[toks[at]] do
            at = at + (toks[at + 1] == 'and' and 2 or 1)
        end

        if at > from then
            local okR, rest = pcall(readWho, player, toks, at, all, true)
            okW, who = true, (okR and rest) or {}
        else
            -- (2026-12-17, review) a name nobody here has (a row for a member that left): nobody, and never everyone
            local okK, key = pcall(C.rowKey, text, true)
            who = (okK and C.whoStrength(string.match(key or '', '^(.-)|')) == 3) and {} or nil
        end
    end

    local out = {}
    for _, member in ipairs((okW and who ~= nil) and A.members(player, who) or all) do
        local id = member:getID()
        if inside == nil or inside[id] then
            out[id] = true
        end
    end

    return out
end

-- (2026-12-15) runs a line as "!p" reads it, for these members only ({ [id] = true }), its answer kept. -> nil when it was
-- done (or names nobody of them), else why not
function C.lineFor(player, text, ids)
    if next(reachOf(player, text, ids)) == nil then
        return nil
    end

    local outer, heard, failed = C.limit, A.heard, C.failed
    C.limit, A.heard, C.failed = ids, {}, nil
    local okL, took = pcall(C.line, player, text, true)
    local why = C.failed
    C.limit, A.heard, C.failed = outer, heard, failed
    if not okL or not took then
        return 'not a call'
    end

    return why
end

-- runs a tactic's list: each call read as "!p" reads it, its answer kept (A.heard). What each call changed, for whom, goes
-- into the tactic's run (c.tacticRuns), so that turning it off can give it back. -> the calls done and the problems ("to
-- ledge: no mark ledge here"); a call that fails does not stop the rest
local function runList(ctx, name, run)
    local c = A.record(ctx.player)
    local tactic = c ~= nil and type(c.plan.tactics) == 'table' and c.plan.tactics[name] or nil
    local calls = type(tactic) == 'table' and tactic.on or {}
    local done, problems = {}, {}
    local outer, current = C.running, C.current
    C.running, C.current = C.running or {}, name
    C.running[name] = true
    -- (2026-12-16, F5) the list is read from the top: for each member the first call of a standing kind (C.rowKey gives it one)
    -- that names it decides that kind; a call a higher one covers for everyone it names is not made. What happens once, the
    -- kill order and a tactic turned on are made in their listed order, as they come
    -- (2026-12-17) holds add up: the hold calls are made from the last to the first, each in the place of one of them, so the
    -- upper one has the last word on what both speak of (C.holdSum)
    local lines, only, taken, holds, isHold = {}, {}, {}, {}, {}
    for at, call in ipairs(calls) do
        local line = call
        if ctx.whoText ~= nil then
            -- (code review 2026-12-15) not in front of a call that is for everyone (the kill order, a tank swap): with
            -- "pt2 tactic x" they were refused, and the answer listed them as done
            local toks = W.tokens(call)
            local everyone = CALL_PAIR[string.format('%s_%s', toks[1] or '', toks[2] or '')] or CALL_WORD[toks[1] or '']
            local okW, who = pcall(readWho, ctx.player, toks, 1, ctx.all, true)
            if (not okW or who == nil) and not C.NO_WHO[everyone or ''] then
                line = string.format('%s %s', ctx.whoText, call)
            end
        end

        lines[at] = line
        local okR, _, kind = pcall(C.rowKey, call)
        if okR and kind == 'hold' then
            holds[#holds + 1], isHold[at] = at, true
        elseif okR and kind ~= nil then
            taken[kind] = taken[kind] or {}
            local reached, mine, covered = reachOf(ctx.player, line, C.limit), {}, false
            for id in pairs(reached) do
                if taken[kind][id] then
                    covered = true
                else
                    mine[id], taken[kind][id] = true, true
                end
            end

            -- (only[at]: the members it is made for when a call above it decides for some it names; a call that names nobody
            -- now is made as before, to say so)
            only[at] = covered and mine or nil
        end
    end

    local made = {}
    for place = 1, #calls do
        local at = isHold[place] and table.remove(holds) or place
        local call, line = calls[at], lines[at]
        -- (code review 2026-12-15) a call no tactic may make never runs from a list, however it got there (a plan from a
        -- share code or a file is not typed through "add"): release, the ready check, reset all
        local barred = C.barred(call, name)
        local okK, _, kind = pcall(C.check, ctx.player, line, name)
        local killed = {}
        for _, id in ipairs(A.kill(ctx.player) or {}) do
            killed[id] = true
        end

        local heard, failed, capture, inTactic, limit = A.heard, C.failed, C.capture, C.inTactic, C.limit
        A.heard, C.failed, C.capture, C.inTactic = {}, nil, { keyed = {}, duty = {} }, name
        C.limit = only[at] or limit
        local okL, took = true, true
        if barred == nil and only[at] ~= nil and next(only[at]) == nil then
            took = 'covered'
        elseif barred == nil then
            okL, took = pcall(C.line, ctx.player, line, true)
        end

        local why = barred or C.failed
        local caught = C.capture
        A.heard, C.failed, C.capture, C.inTactic, C.limit = heard, failed, capture, inTactic, limit
        if took == 'covered' then
            -- (every member it names is decided by a call above it)
        elseif not okL or not took then
            problems[#problems + 1] = string.format('%s: not a call', line)
        elseif why ~= nil then
            problems[#problems + 1] = string.format('%s: %s', line, why)
        else
            made[#made + 1] = { at = at, line = line }
            kind = okK and kind or 'once'
            if kind == 'kill' then
                for _, id in ipairs(run ~= nil and A.kill(ctx.player) or {}) do
                    if not killed[id] then
                        run.kills[id] = true
                    end
                end
            elseif kind ~= 'once' and run ~= nil then
                -- (code review 2026-12-15) the members the call changed (C.capture), not everyone a line with no who
                -- could mean: "bring to <mark>" reaches the main tank, "support pt1" the healers, "keep asleep <t>" the sleepers
                run.kinds[kind] = run.kinds[kind] or {}
                local reached = next(caught.keyed) ~= nil and caught.keyed or caught.duty
                for id in pairs(reached) do
                    run.kinds[kind][id] = true
                end

                -- (2026-12-16, the owner) a tactic turned on that orders this kind wins over their orders by hand of it
                -- (2026-12-17: they count again when it is off)
                local okR, _, _, _, _, said = pcall(C.rowKey, call)
                C.coverOrders(A.record(ctx.player), run, kind, reached, okR and said or nil)
            end
        end
    end

    table.sort(made, function(a, b)
        return a.at < b.at
    end)

    for _, one in ipairs(made) do
        done[#done + 1] = one.line
    end

    -- (review 2026-12-16) how close they follow: the first "follow <distance>" call that names each member, also one a call
    -- above sends to a mark
    local reachedAll = {}
    for id in pairs(taken.place or {}) do
        reachedAll[id] = true
    end

    C.followDistances(ctx.player, lines, reachedAll)
    C.current = current
    if outer == nil then
        C.running = nil
    end

    -- (the session record: what the tactic called, for a play test read back)
    local record = rawget(xi, 'record')
    if record ~= nil and next(record.sessions) ~= nil and #calls > 0 then
        record.read(ctx.player, string.format('tactic %s on ran its list: %s%s', name,
            #done > 0 and join(done, '; ') or 'nothing done', #problems > 0 and string.format(' | %s', join(problems, '; ')) or ''))
    end

    return done, problems
end

-- (2026-12-16) the kinds of the rows every plan's Defaults start with (alliance_plans.lua plans.BASE), in order: where
-- they stand and how close they follow, when they join a fight, how far they go for one, after a Raise, rest between fights, rest in
-- fights (2026-12-16: "sleep adds" is no row any more)
-- (2026-12-17, the owner) and where they stand in a fight: the tank, those up close, the others, and the room between those
C.BASE_KINDS = { 'place', 'join', 'engagedist', 'tankpos', 'meleepos', 'rangedpos', 'spacing', 'raisewait', 'getup', 'weakness', 'rest', 'restfight' }

-- (2026-12-16) what a kind is when no row of the Defaults speaks of it: the word that ends it (an order by hand that says
-- this is no difference from the Defaults)
C.NONE = { hold = 'hold off', hold2hr = 'hold 2hr off', support = 'support off', mb = 'mb off', away = 'away off', side = 'side off',
    spread = 'spread off', bring = 'bring off', keepasleep = 'keep asleep off' }

-----------------------------------
-- (2026-12-16, the owner's changes) Orders given by hand. An order the player gives (party chat, "!p", the orders bar) that
-- is not what the plan's Defaults say for those members stays until a reset, or until a tactic is turned on that orders the
-- same kind: it takes those members out of every tactic's record of that kind (c.tacticRuns[name].kinds), so turning a
-- tactic off never undoes it. An edit of the Defaults row of that kind (a newer word), a member coming out, form, break up,
-- a plan loaded and "reset all" give the kind back to the Defaults and end it; so does a member moving to another party for an
-- order that named its party, and saying again what would be in force without it (C.pruneOrders). Kept in the record:
--   c.orders[who|kind] = { who = the who-words as C.rowKey reads them, sorted, _ for blanks ('all', 'pt2', 'mira',
--     'koten_mira'), kind = C.KINDS, line = the chat line(s), said = what it says (C.rowKey's spelling; two holds added up are
--     "hold"), ids = { [member id] = true }, back = { [tactic] = { [member id] = the seq of its run } }: the records it took
--     them out of, under = { [member id] = what held this kind for it before, the newest first: orders, and the runs of tactics } }
-- (2026-12-17, soak: "mages hold", "healers hold", then the x on healers left the White Mages free) In force is always true: ending
-- an order or a tactic takes only that one away. A member goes back to what held it before, when that is still in force (an order
-- that has nobody left is over, but a hold: holds add up, so one under another hold goes on; a tactic that was turned off too). A
-- tactic's run keeps the same list for the members it took from an order (run.under = { [kind] = { [member id] = list } })
-- One per who and kind: the "In force" chips (alliance_plans.lua plans.panelState). Removing one (C.cancelOrder) puts them
-- back into the records of the tactics still on and gives the kind back (C.restore). Only with plans (plansOn).
-----------------------------------
C.making = nil -- true while the Defaults or a tactic still on are made again (C.restore): no order by hand

-- the name a tactic's run goes by now, or nil: it is over
local function runName(c, run)
    for name, one in pairs(c.tacticRuns or {}) do
        if one == run then
            return name
        end
    end

    return nil
end

local function orderKey(order)
    return string.format('%s|%s', order.who, order.kind)
end

-- is this entry of such a list (an order, or a tactic's run) still in force?
local function inForce(c, entry)
    if entry.ids ~= nil then
        return c.orders ~= nil and c.orders[orderKey(entry)] == entry
    end

    return runName(c, entry) ~= nil
end

-- what holds this kind for a member now, the newest first (but `skip`), and whether an order by hand is the first
local function heldBy(c, kind, id, skip)
    local list, top = {}, {}
    local function add(entries)
        for _, entry in ipairs(entries or {}) do
            list[#list + 1] = entry ~= skip and entry or nil
        end
    end

    for _, order in pairs(c.orders or {}) do
        if order.kind == kind and order.ids[id] then
            add({ order })
            add(order.under ~= nil and order.under[id] or nil)
            return list, true
        end
    end

    for _, run in pairs(c.tacticRuns or {}) do
        top[#top + 1] = run.kinds[kind] ~= nil and run.kinds[kind][id] and run or nil
    end

    table.sort(top, function(a, b)
        return a.seq > b.seq
    end)

    add(top)
    for _, run in ipairs(top) do
        add(run.under ~= nil and run.under[kind] ~= nil and run.under[kind][id] or nil)
    end

    return list, false
end

-- a member is under this order, over this list
local function putUnder(c, order, id, list)
    order.ids[id], order.under = true, order.under or {}
    order.under[id] = list
    for _, set in pairs(order.back) do
        set[id] = nil
    end

    for _, entry in ipairs(list) do
        local name = entry.ids == nil and runName(c, entry) or nil
        if name ~= nil then
            order.back[name] = order.back[name] or {}
            order.back[name][id] = entry.seq
        end
    end

    c.orders = c.orders or {}
    c.orders[orderKey(order)] = order
end

local function runUnder(run, kind, id, list)
    run.under = run.under or {}
    run.under[kind] = run.under[kind] or {}
    run.under[kind][id] = list
end

-- takes these entries out of the lists of these members (ids nil: of everyone). gone(entry) -> true
local function strip(c, gone, ids)
    local function clean(lists)
        for id, list in pairs(lists or {}) do
            for n = (ids == nil or ids[id]) and #list or 0, 1, -1 do
                if gone(list[n]) then
                    table.remove(list, n)
                end
            end
        end
    end

    for _, order in pairs(c.orders or {}) do
        clean(order.under)
    end

    for _, run in pairs(c.tacticRuns or {}) do
        for _, lists in pairs(run.under or {}) do
            clean(lists)
        end
    end
end

-- the members an order counts for: those it holds, and (holds add up) those another order or a tactic holds over it
function C.orderIds(c, order)
    local ids = {}
    local function add(lists)
        for id, list in pairs(lists or {}) do
            for _, entry in ipairs(list) do
                ids[id] = ids[id] or entry == order or nil
            end
        end
    end

    for _, other in pairs(order.kind == 'hold' and c.orders or {}) do
        add(other.under)
    end

    for _, run in pairs(order.kind == 'hold' and c.tacticRuns or {}) do
        add(run.under ~= nil and run.under.hold or nil)
    end

    for id in pairs(order.ids) do
        ids[id] = true
    end

    return ids
end

-- the orders nobody is left of are over
local function sweep(c)
    for key, order in pairs(c.orders or {}) do
        if next(order.ids) == nil and next(C.orderIds(c, order)) == nil then
            c.orders[key] = nil
        end
    end
end

-- a hold over another one adds up: the one below goes on, also with nobody of its own. "hold off" for these members (ids) ends those
-- below it that count for nobody else
local function holdsGoOn(c, list, said, ids)
    for n = said == 'hold off' and list ~= nil and #list or 0, 1, -1 do
        local others = list[n].ids == nil
        for id in pairs(list[n].ids ~= nil and C.orderIds(c, list[n]) or {}) do
            others = others or not ids[id]
        end

        if not others then
            table.remove(list, n)
        elseif list[n].ids ~= nil and c.orders[orderKey(list[n])] == nil then
            c.orders[orderKey(list[n])] = list[n]
        end
    end

    for _, entry in ipairs((said ~= nil and said ~= 'hold off') and list or {}) do
        if entry.ids ~= nil and entry.kind == 'hold' and c.orders[orderKey(entry)] == nil then
            c.orders[orderKey(entry)] = entry
        end
    end
end

-- these members' orders by hand of these kinds end (back = { [kind] = { [member id] = true } }), also those a tactic holds them over
-- (keep: these stay)
function C.dropOrders(c, back, keep)
    for key, order in pairs(c ~= nil and c.orders or {}) do
        local lost = false
        for id in pairs(back[order.kind] or {}) do
            if order.ids[id] then
                order.ids[id], lost = nil, true
                for _, set in pairs(order.back) do
                    set[id] = nil
                end

                if order.under ~= nil then
                    order.under[id] = nil
                end
            end
        end

        if keep and lost and next(order.ids) == nil then
            c.orders[key] = nil
        end
    end

    for _, run in pairs((c ~= nil and not keep) and c.tacticRuns or {}) do
        for kind, lists in pairs(run.under or {}) do
            for id in pairs(back[kind] or {}) do
                lists[id] = nil
            end
        end
    end

    if c ~= nil and not keep then
        sweep(c)
    end
end

-- a tactic's call of this kind holds these members now (said: its words, for a hold): an order by hand that held one counts for it again
-- when the tactic is over
function C.coverOrders(c, run, kind, ids, said)
    local lists = {}
    for id in pairs(ids) do
        local list, byHand = heldBy(c, kind, id, run)
        if byHand then
            runUnder(run, kind, id, list)
        end

        lists[#lists + 1] = run.under ~= nil and run.under[kind] ~= nil and run.under[kind][id] or nil
    end

    C.dropOrders(c, { [kind] = ids }, true)
    for _, list in ipairs(lists) do
        holdsGoOn(c, list, kind == 'hold' and said or nil, ids)
    end

    strip(c, function(entry)
        return not inForce(c, entry)
    end)
    sweep(c)
end

-- (2026-12-16, review) a tactic's run ended for these members (ids nil: for everyone): no order by hand may give them back to
-- it any more (an order's back names the run by its tactic and its seq, C.cancelOrder)
function C.forgetRun(c, name, ids, run)
    if c ~= nil and run ~= nil then
        strip(c, function(entry)
            return entry == run
        end, ids)
    end

    for _, order in pairs(c ~= nil and c.orders or {}) do
        local set = order.back[name]
        for id in pairs(set ~= nil and (ids or set) or {}) do
            set[id] = nil
        end

        if set ~= nil and next(set) == nil then
            order.back[name] = nil
        end
    end
end

-- the hold lines of such a list, the oldest first (holds add up: an order or a tactic under another one counts too)
local function holdLines(c, list)
    local lines = {}
    for n = #list, 1, -1 do
        local entry = list[n]
        local name = entry.ids == nil and runName(c, entry) or nil
        local tactic = name ~= nil and type(c.plan.tactics) == 'table' and c.plan.tactics[name] or nil
        for line in string.gmatch((entry.ids ~= nil and inForce(c, entry)) and entry.line or '', '[^;]+') do
            lines[#lines + 1] = string.gsub(line, '^%s+', '') -- (two that added up: "hold magic; hold melee")
        end

        local calls = type(tactic) == 'table' and tactic.on or {}
        for at = #calls, 1, -1 do
            local okR, _, kind = pcall(C.rowKey, calls[at])
            lines[#lines + 1] = (okR and kind == 'hold') and calls[at] or nil
        end
    end

    return lines
end

-- members with the same lines together: lists = { [member id] = lines } -> { { lines, ids }, ... }
local function sameLines(lists)
    local groups, out = {}, {}
    for id, lines in pairs(lists) do
        local key = table.concat(lines, ';')
        if groups[key] == nil then
            groups[key] = { lines = lines, ids = {} }
            out[#out + 1] = groups[key]
        end

        groups[key].ids[id] = true
    end

    return out
end

-- (2026-12-16, review) how narrow the who of a row or a call is (C.rowKey's who, '' for everyone): a member's name 3, a job or a
-- role 2, a party 1, everyone 0. (2026-12-16, F5) Only orders by hand still go by it (a narrower who wins); the rows of a list
-- go by their place (C.firstFits), and C.byOldRule puts the rows of a plan saved before in that place
function C.whoStrength(who)
    if who == nil or who == '' then
        return 0
    end

    local party, job = false, false
    for word in string.gmatch(who, '%S+') do
        party = party or string.match(word, '^pt%d$') ~= nil
        job = job or A.JOB_ID[word] ~= nil or ROLES[word] == true
    end

    if job then
        return 2
    end

    return party and 1 or 3
end

-- (2026-12-16, review) a list of calls in the order the rule before 2026-12-16 made them: the wider first, so the narrower held;
-- equal ones in their order. -> { { text, who, said, strength, at } }
function C.byStrength(calls)
    local out = {}
    for at, text in ipairs(calls) do
        local okR, key, _, _, who, said = pcall(C.rowKey, text)
        local strength = okR and C.whoStrength(string.match(key or '', '^(.-)|')) or 0
        out[#out + 1] = { text = text, who = okR and who or '', said = okR and said or '', strength = strength, at = at }
    end

    table.sort(out, function(a, b)
        if a.strength ~= b.strength then
            return a.strength < b.strength
        end

        return a.at < b.at
    end)

    return out
end

-----------------------------------
-- (2026-12-16, F5: the owner, "Consider that gambits are a priority system where 1 is first") Which row of a list wins, the
-- same in the plan's Defaults and in a tactic's list: the rows are read from the top, and for each member the FIRST row of a
-- kind that names it decides that kind (C.firstFits). The base rows of the Defaults (one of each kind of C.BASE_KINDS, for
-- everyone) are the fallback: read after the player's own rows, wherever they are stored (C.readOrder). A row a higher one
-- covers for everyone it names does nothing. (2026-12-17) Hold is two things, melee and magic, each decided this way, so "hold
-- melee" and "hold magic" add up (C.holdSum). Calls that happen once (attack, a two-hour, get up, a tank swap), the kill order
-- and a tactic turned on from a list are no standing value: they are made in their listed order.
-----------------------------------
-- is this row one of the base rows (for everyone, of a kind of C.BASE_KINDS)?
function C.isBaseRow(text)
    local okR, _, kind, _, who = pcall(C.rowKey, text)
    if not okR or kind == nil or who ~= '' then
        return false
    end

    for _, baseKind in ipairs(C.BASE_KINDS) do
        if baseKind == kind then
            return true
        end
    end

    return false
end

-- (2026-12-17, the owner) how they stand in a fight is told by the rows Tank, Melee and Ranged position and Ranged spacing; these two
-- are for a moment of a fight
C.MOMENT = { away = '"stand back" is for a moment of a fight: an order or a row of a tactic. How far they stand is their Range (Plan > Members)',
    spread = '"stack" (Gather on the tank) is for a moment of a fight: an order or a row of a tactic' }
C.BRING_ONCE = 'bringing the enemy is done once, for one fight: give it as an order or put it in a tactic'

-- (review 2026-12-16) why this row cannot be a row of the Defaults although its kind is a standing one, or nil: a member's
-- Position, Range and Attack are its own settings (Plan > Members), changed only by a tactic or an order
function C.notDefault(text)
    local okR, _, kind, _, _, said, name = pcall(C.rowKey, text)
    if not okR then
        return nil
    elseif C.MOMENT[kind or ''] ~= nil then
        return C.MOMENT[kind]
    elseif kind == 'side' then
        return string.format('%s is for a person, a tactic or an order: the Defaults say it with Melee position and Ranged position (meleepos, rangedpos)', text)
    elseif C.MEMBER_KINDS[kind or ''] then
        return string.format('%s is a member\'s own setting (Plan > Members): a tactic or an order changes it, not the Defaults', text)
    elseif kind == 'bring' then
        -- (2026-12-17, "plain meaning") it ended by itself 20 seconds after the plan was loaded, with nothing to bring
        return C.BRING_ONCE
    end

    return nil
end

-- the rows of the plan's Defaults in the order they are read: the player's own rows from the top, then the base rows. A row
-- that cannot be one (C.notDefault: a plan from a file, a share code or the launcher may hold it) is never read
function C.readOrder(rows)
    local own, base = {}, {}
    for _, row in ipairs(rows or {}) do
        if C.notDefault(row) ~= nil then
            -- (left out)
        elseif C.isBaseRow(row) then
            base[#base + 1] = row
        else
            own[#own + 1] = row
        end
    end

    for _, row in ipairs(base) do
        own[#own + 1] = row
    end

    return own
end

-- each of these members (ids = { [member id] = true }) goes to the first row of `list` that fits(row) and names it (reachOf: the
-- row's who, everyone you lead for a row without one). -> { { text = row, ids = { [member id] = true } } } in list order, only
-- rows that decide for someone
function C.firstFits(player, list, ids, fits)
    local left, out = {}, {}
    for id in pairs(ids or {}) do
        left[id] = true
    end

    for _, row in ipairs(list or {}) do
        if next(left) == nil then
            break
        end

        if fits(row) then
            local mine = {}
            for id in pairs(reachOf(player, row, left)) do
                mine[id], left[id] = true, nil
            end

            if next(mine) ~= nil then
                out[#out + 1] = { text = row, ids = mine }
            end
        end
    end

    return out
end

-- (review 2026-12-16) how close they follow goes with where they stand (kind place) but is a value of its own: a member that a
-- row above sends to a mark still follows at the distance of the first "follow <normal | close | far>" row that names it, when
-- the mark ends (as it did before rows were read from the top). Sets it for these members (ids) from `list`; plans only
function C.followDistances(player, list, ids)
    if not plansOn(player) then
        return
    end

    local left, byId = {}, {}
    for id in pairs(ids or {}) do
        left[id] = true
    end

    for _, member in ipairs(A.all(player) or {}) do
        byId[member:getID()] = member
    end

    for _, row in ipairs(list or {}) do
        local okR, _, _, _, _, said, name = pcall(C.rowKey, row)
        local dist = okR and name == 'followdist' and C.FOLLOW_DIST[string.match(said or '', '^follow (%a+)$') or ''] or nil
        if dist ~= nil and next(left) ~= nil then
            local members = {}
            for id in pairs(reachOf(player, row, left)) do
                members[#members + 1], left[id] = byId[id], nil
            end

            A.setCall(player, members, 'followdist', dist)
        end
    end
end

-- (2026-12-16, F5) a list of a plan saved before 2026-12-16 (the narrowest who won, the later of equal ones), in the order that
-- gives each member what it had: of each kind the narrowest first, the later of equal ones first, each in a place a row of
-- that kind had; rows of no standing kind, and the first `fixed` rows, stay where they are. (Two hold rows that both name a
-- member add up, as they did then: C.holdSum.)
function C.byOldRule(list, fixed)
    local kindAt, ofKind = {}, {}
    for at = fixed + 1, #list do
        local okR, _, kind = pcall(C.rowKey, list[at])
        if okR and kind ~= nil then
            kindAt[at] = kind
            ofKind[kind] = ofKind[kind] or {}
            table.insert(ofKind[kind], list[at])
        end
    end

    for kind, rows in pairs(ofKind) do
        local sorted = C.byStrength(rows)
        table.sort(sorted, function(a, b)
            if a.strength ~= b.strength then
                return a.strength > b.strength
            end

            return a.at > b.at
        end)

        ofKind[kind] = sorted
    end

    local out, used = {}, {}
    for at, row in ipairs(list) do
        local kind = kindAt[at]
        if kind == nil then
            out[at] = row
        else
            used[kind] = (used[kind] or 0) + 1
            out[at] = ofKind[kind][used[kind]].text
        end
    end

    return out
end

-- the words the plan's Defaults say for this member and kind (as C.rowKey spells a call, without the who): the first row of
-- that kind that names it (C.readOrder, C.firstFits, as C.restore makes them); C.NONE[kind] or '' when no row does
-- (2026-12-17, the owner: two rows "hold melee" and "hold magic" held melee only, the same two given as orders held both) The hold
-- rows of a list that name a member add up: melee and magic each go by the first row that speaks of it ("mira hold off" above
-- "hold": Mira holds nothing). said: the rows' words from the top (C.rowKey's spelling) -> the words they make together
function C.holdSum(said)
    local melee, magic = nil, nil
    for _, text in ipairs(said) do
        local value = string.match(text, ' off$') == nil
        local what = string.match(text, '^hold (m%a+)')
        if melee == nil and what ~= 'magic' then
            melee = value
        end

        if magic == nil and what ~= 'melee' then
            magic = value
        end
    end

    if melee and magic then
        return 'hold'
    end

    return (melee and 'hold melee') or (magic and 'hold magic') or C.NONE.hold
end

-- (2026-12-17) does this member hold more by these rows than the first of them says? A row of a plan from before such as "mira
-- hold melee" above "hold" decided alone then. -> 'melee' or 'magic', what it holds too now, or nil
function C.holdsGrew(player, rows, member)
    local id, held = member:getID(), {}
    for _, row in ipairs(rows or {}) do
        local okR, _, kind, _, _, said = pcall(C.rowKey, row)
        if okR and kind == 'hold' and reachOf(player, row, { [id] = true })[id] then
            held[#held + 1] = said
        end
    end

    if C.holdSum(held) ~= 'hold' then
        return nil
    end

    return (held[1] == 'hold melee' and 'magic') or (held[1] == 'hold magic' and 'melee') or nil
end

function C.defaultSaid(player, c, kind, id)
    local rows = C.readOrder(type(c.plan.defaultCalls) == 'table' and c.plan.defaultCalls or {})
    if kind == 'hold' then
        local held = {}
        for _, row in ipairs(rows) do
            local okR, _, rowKind, _, _, rowSaid = pcall(C.rowKey, row)
            if okR and rowKind == kind and reachOf(player, row, { [id] = true })[id] then
                held[#held + 1] = rowSaid
            end
        end

        return C.holdSum(held)
    end

    local groups = C.firstFits(player, rows, { [id] = true }, function(row)
        local okR, _, rowKind = pcall(C.rowKey, row)
        return okR and rowKind == kind
    end)

    local said = C.NONE[kind] or ''
    if groups[1] ~= nil then
        local okR, _, _, _, _, rowSaid = pcall(C.rowKey, groups[1].text)
        said = okR and rowSaid or said
    end

    return said
end

-- (2026-12-16, F5; review 2026-12-16) which row of the plan's Defaults gives a member its value of a kind, out or not. who =
-- { entity = its character when out, name = the name the plan keeps it under, jobId, party, id = its settings id }. A member
-- out goes by the rows as C.restore makes them (C.firstFits); one that is not out by its words: everyone, its name, its main
-- job, its party "pt<n>", a party role its job or its chosen roles give it (squad_jobs.lua, as A.hasRole reads a member out)
-- and a role the plan names it for. -> the words the row says (C.rowKey's spelling, C.NONE[kind] or '' when none), the row,
-- and its number as the player reads the list (plans: own rows from 1, then the base rows)
function C.rowFor(player, kind, who)
    local c = A.record(player)
    local plan = c ~= nil and c.plan or nil
    local rows = C.readOrder(plan ~= nil and type(plan.defaultCalls) == 'table' and plan.defaultCalls or {})
    local function ofKind(row)
        local okR, _, rowKind = pcall(C.rowKey, row)
        return okR and rowKind == kind
    end

    local fits = nil
    if who.entity ~= nil then
        local id = who.entity:getID()
        fits = function(row)
            return ofKind(row) and reachOf(player, row)[id] == true
        end
    else
        local lname = string.lower(tostring(who.name or ''))
        local mine = { [lname] = true }
        if who.party ~= nil then
            mine[string.format('pt%d', who.party)] = true
        end

        for word, jobId in pairs(A.JOB_ID) do
            mine[word] = mine[word] or jobId == who.jobId or nil
        end

        local okJ, J = pcall(require, 'modules/custom/lua/squad_jobs')
        if okJ and type(J) == 'table' and who.id ~= nil and who.jobId ~= nil then
            local mask = J.rolesMask(player:getCharVar(J.roleVar(who.id)), who.jobId)
            for role, at in pairs(A.PARTY_ROLES) do
                mine[role] = mine[role] or J.hasBit(mask, J.ROLE_BIT[at]) or nil
            end
        end

        for role, names in pairs(plan ~= nil and type(plan.roles) == 'table' and plan.roles or {}) do
            for _, name in ipairs(type(names) == 'table' and names or {}) do
                mine[role] = mine[role] or name == lname or nil
            end
        end

        fits = function(row)
            local okR, key = pcall(C.rowKey, row)
            local words = okR and string.match(key or '', '^(.-)|') or nil
            local any = words == ''
            for word in string.gmatch(words or '', '%S+') do
                any = any or mine[word] == true
            end

            return ofKind(row) and any
        end
    end

    local held, first, firstAt = {}, nil, nil
    for n, row in ipairs(rows) do
        if fits(row) then
            local _, _, _, _, _, said = pcall(C.rowKey, row)
            if kind ~= 'hold' then
                return said, row, n
            end

            held[#held + 1], first, firstAt = said, first or row, firstAt or n
        end
    end

    if first ~= nil then
        return C.holdSum(held), first, firstAt -- (2026-12-17: holds add up; the row: the first of them)
    end

    return C.NONE[kind] or '', nil, nil
end

-- (2026-12-16, F5) what the plan's Defaults say of a kind for a member by its name, job and party (C.rowFor, not out)
function C.saidForName(player, kind, name, job, party, id)
    return (C.rowFor(player, kind, { name = name, jobId = A.JOB_ID[string.lower(tostring(job or ''))], party = party, id = id }))
end

-- (2026-12-16, review) two holds by hand for the same who add up, as two rows of the Defaults do ("hold magic" then "hold
-- melee" is "hold"): -> the words they say together
local function holdsTogether(before, said)
    local function held(text)
        return text == 'hold' and 'all' or string.match(text or '', '^hold (%a+)$')
    end

    local a, b = held(before), held(said)
    local plain = { melee = true, magic = true, all = true }
    if not plain[a or ''] or not plain[b or ''] then
        return said
    end

    return (a == b) and said or 'hold'
end

-- (2026-12-17) "follow" ends "stack up" also when a row of the Defaults or a tactic says it: did it for this member? The order
-- "follow" is in force then, and cancelling it stacks them again (C.cancelOrder)
local function stackEnded(player, c, id)
    local calls = c.calls[id] or {}
    local byHand = false
    for _, order in pairs(c.orders or {}) do
        byHand = byHand or (order.kind == 'spread' and order.ids[id] == true)
    end

    if byHand or calls.stack ~= nil or calls.spread ~= nil then
        return false
    end

    local byTactic = false
    for _, run in pairs(c.tacticRuns or {}) do
        byTactic = byTactic or (run.kinds.spread ~= nil and run.kinds.spread[id] == true)
    end

    return byTactic or C.defaultSaid(player, c, 'spread', id) == 'stack'
end

-- "follow" for a member told by hand to stack or to bring a monster: that order is over
local function endStacks(c, id)
    for key, order in pairs(c.orders or {}) do
        if order.ids[id] and (order.kind == 'bring' or (order.kind == 'spread' and order.said == 'stack')) then
            order.ids[id] = nil
            c.orders[key] = next(order.ids) ~= nil and order or nil
        end
    end
end

-- a line the player gave by hand (C.line) was taken: when it is a standing order of a kind the Defaults hold, and it is not
-- what they say for the members it changed (caught: C.capture), it is kept as an order by hand (above). (2026-12-16, review)
-- One order per who and kind with the who as C.rowKey reads it ("mira and koten" is "koten mira"); holds for the same who add up
function C.handOrder(player, text, caught)
    local c = A.record(player)
    local okK, why, kind = pcall(C.check, player, text)
    if c == nil or not okK or why ~= nil or not (C.DEFAULT_KINDS[kind or ''] or C.MEMBER_KINDS[kind or ''] or C.HAND_KINDS[kind or '']) then
        return
    end

    local ids = next(caught.keyed) ~= nil and caught.keyed or caught.duty
    if next(ids) == nil then
        return
    end

    -- (2026-12-17) "spread off", "side off": CALL.side gave it back, no order
    if (kind == 'spacing' or kind == 'side') and string.match(tostring(text), '%soff$') then
        return
    end

    -- (it takes them out of every tactic's record of this kind; an order of theirs of this kind before it is this one now,
    -- and what that one had taken goes with it)
    local okR, rowKey, _, _, _, said = pcall(C.rowKey, text, true) -- (any: "keep asleep <t>" too)
    local whoWords = okR and string.match(rowKey or '', '^(.-)|') or ''
    local who = whoWords ~= '' and string.gsub(whoWords, ' ', '_') or 'all'
    local key = string.format('%s|%s', who, kind)
    local before = c.orders ~= nil and c.orders[key] or nil
    said = okR and said or ''
    local line, remake = tostring(text), false
    local fresh = false
    if kind == 'hold' and before ~= nil then
        -- (2026-12-17: another order or a tactic holds some of them over it by now: all they hold is made again. A "hold off" between
        -- the two, or in it, ends what it said: it starts anew)
        local off = string.find(before.line, 'hold off', 1, true) ~= nil
        for id in pairs(ids) do
            if before.ids[id] == nil then
                remake, fresh = true, fresh or off
                for _, entry in ipairs((heldBy(c, kind, id))) do
                    if entry == before then
                        break
                    end

                    for _, one in ipairs(holdLines(c, { entry })) do
                        fresh = fresh or string.find(one, 'hold off', 1, true) ~= nil
                    end
                end
            end
        end
    end

    if kind == 'hold' and before ~= nil and not fresh then
        local together = holdsTogether(before.said, said)
        local wasOff = string.find(before.line, 'hold off', 1, true) ~= nil and said ~= 'hold off' -- (it ends what is below it: still said)
        if together ~= said or wasOff then
            -- (they add up; each said once, whole: the line is made again when an order over it ends)
            local whole = string.format('%s; %s', before.line, line)
            local whoSaid = who == 'all' and '' or string.format('%s ', string.gsub(who, '_', ' '))
            local short = string.format('%s%shold', wasOff and string.format('%shold off; ', whoSaid) or '', whoSaid)
            local twice = string.find(string.format('; %s;', before.line), string.format('; %s;', line), 1, true) ~= nil
            line = (twice and before.line) or (#whole <= 100 and whole) or short
        end

        said = together
    end

    local under, took = {}, false
    for id in pairs(ids) do
        under[id] = heldBy(c, kind, id, before)
    end

    C.dropOrders(c, { [kind] = ids }, true)
    for id in pairs(ids) do
        holdsGoOn(c, under[id], kind == 'hold' and said or nil, ids)
    end

    for _, run in pairs(c.tacticRuns or {}) do
        for id in pairs(run.kinds[kind] or {}) do
            if ids[id] then
                run.kinds[kind][id], took = nil, true
                runUnder(run, kind, id, nil)
            end
        end
    end

    -- (an order below that others still follow stays in force: this one is said to be over it, whatever it says)
    local differs = took
    for id in pairs(ids) do
        for _, entry in ipairs(under[id]) do
            differs = differs or inForce(c, entry)
        end
    end

    for id in pairs(ids) do
        if kind == 'place' and string.match(said, '^follow') then
            endStacks(c, id)
            differs = differs or stackEnded(player, c, id)
        end

        differs = differs or C.defaultSaid(player, c, kind, id) ~= said
    end

    if not differs then
        sweep(c)
        return
    end

    c.orders = c.orders or {}
    local order = c.orders[key] or { who = who, kind = kind, ids = {}, back = {} }
    order.line, order.said = line, said
    for id in pairs(ids) do
        putUnder(c, order, id, under[id])
    end

    strip(c, function(entry)
        return not inForce(c, entry)
    end)
    sweep(c)
    if remake then
        C.holdAgain(player, c, ids)
    end
    c.orders[key] = order
end

-- (2026-12-16, review) an order by hand ends for a member once it says what would be in force without it: the plan's Defaults,
-- with no tactic left on that it took the member from (a tactic turned off, a Defaults row edited)
function C.pruneOrders(player)
    local c = A.record(player)
    for _, order in pairs(c ~= nil and c.orders or {}) do
        for id in pairs(order.ids) do
            local tactic = false
            for _, set in pairs(order.back) do
                tactic = tactic or set[id] ~= nil
            end

            for _, entry in ipairs(order.under ~= nil and order.under[id] or {}) do
                tactic = tactic or (entry.ids ~= nil and inForce(c, entry)) -- (it is over another order)
            end

            local stacks = order.kind == 'place' and string.match(order.said, '^follow') ~= nil and stackEnded(player, c, id)
            if not tactic and not stacks and C.defaultSaid(player, c, order.kind, id) == order.said then
                order.ids[id] = nil
                if order.under ~= nil then
                    order.under[id] = nil
                end
            end
        end
    end

    if c ~= nil then
        sweep(c)
    end
end

-- (2026-12-17, alliance_plans.lua plans.characterRenamed) a member is called `new` now: the commands the player gave it keep their
-- key, their who and their text under the new name (the In force chips and what ends them)
function C.renameMember(c, old, new)
    C.rosterCache[c.id] = nil
    local orders = {}
    for key, order in pairs(c.orders or {}) do
        local who, hit = {}, false
        for word in string.gmatch(order.who, '[^_]+') do
            hit = hit or word == old
            who[#who + 1] = word == old and new or word
        end

        if hit then
            table.sort(who)
            order.who = table.concat(who, '_')
            order.line = A.plans.renameInLine(order.line, old, new, true)
            key = string.format('%s|%s', order.who, order.kind)
        end

        orders[key] = order
    end

    c.orders = c.orders ~= nil and orders or nil
end

-- (2026-12-16, the orders bar's own buttons) a who in the one spelling an order by hand is kept under (C.handOrder, the chips):
-- its words as C.rowKey reads them, sorted, _ between them ("mira and koten", "koten_mira" -> "koten_mira"; "party 2" -> "pt2"),
-- "all" for everyone
function C.whoKey(who)
    local words = string.gsub(tostring(who or ''), '_', ' ')
    if words == '' or words == 'all' then
        return 'all'
    end

    local okR, key = pcall(C.rowKey, string.format('%s hold', words))
    local said = okR and string.match(key or '', '^(.-)|') or nil
    if said == '' then
        return 'all' -- ("everyone", "all of you")
    elseif said == nil then
        return (string.gsub(words, ' ', '_'))
    end

    return (string.gsub(said, ' ', '_'))
end

-- what held a member before counts for it again: the runs of tactics still on for it, down to the first order; or that order, which
-- takeOrders gives it after C.restore. -> { order, list = what that one is over }, or nil
local function below(player, c, kind, id, list)
    local member = nil
    for _, one in ipairs(A.all(player) or {}) do
        member = one:getID() == id and one or member
    end

    local lowest = nil
    for n, entry in ipairs(list or {}) do
        local name = entry.ids == nil and runName(c, entry) or nil
        local rest = { unpack(list, n + 1) }
        if entry.ids ~= nil and inForce(c, entry) then
            if lowest == nil then
                return { order = entry, list = rest }
            end

            table.insert(rest, 1, entry)
            runUnder(lowest, kind, id, rest)
            return nil
        elseif name ~= nil and member ~= nil and (A.playerTactics(member) or {})[name] then
            entry.kinds[kind] = entry.kinds[kind] or {}
            entry.kinds[kind][id], lowest = true, entry
            runUnder(entry, kind, id, nil)
        end
    end

    return nil
end

-- a tactic's run is over for a member it held for this kind: takes = { [kind] = { [member id] = below's } } for takeOrders
local function endRun(player, c, run, kind, id, takes)
    local list = run.under ~= nil and run.under[kind] ~= nil and run.under[kind][id] or nil
    run.kinds[kind][id] = nil
    if list == nil then
        return
    end

    runUnder(run, kind, id, nil)
    for _, other in pairs(c.tacticRuns or {}) do
        if other.kinds[kind] ~= nil and other.kinds[kind][id] then
            runUnder(other, kind, id, list) -- (another tactic holds it: that one is over them now)
            return
        end
    end

    takes[kind] = takes[kind] or {}
    takes[kind][id] = below(player, c, kind, id, list)
end

-- holds add up: the members that hold over this order or tactic too (not those it holds first), noted in `ids`: what they hold is made
-- again without it. Asked before it ends
local function holdsOver(player, c, entry, ids)
    for _, member in ipairs(A.all(player) or {}) do
        local id = member:getID()
        for n, one in ipairs((heldBy(c, 'hold', id))) do
            ids[id] = ids[id] or (n > 1 and one == entry) or nil
        end
    end
end

-- the orders by hand that hold these members now, to be made again after C.restore (into takes: below's)
local function orderedAgain(c, kind, ids, takes)
    for id in pairs(ids) do
        local list, byHand = heldBy(c, kind, id)
        if byHand and takes[id] == nil then
            takes[id] = { order = table.remove(list, 1), list = list }
        end
    end
end

-- these members are under these orders again (takes = { [member id] = below's }), after C.restore gave them the rest: what each says
-- is made again for them
local function takeOrders(player, c, takes, done, problems)
    local lists = {}
    for id, take in pairs(takes or {}) do
        putUnder(c, take.order, id, take.list)
    end

    for id, take in pairs(takes or {}) do
        local whole = { take.order }
        for _, entry in ipairs(take.order.kind == 'hold' and take.list or {}) do
            whole[#whole + 1] = entry
        end

        lists[id] = take.order.kind == 'hold' and holdLines(c, whole) or { take.order.line }
    end

    local making, inTactic = C.making, C.inTactic
    C.making, C.inTactic = true, nil
    for _, group in ipairs(sameLines(lists)) do
        for _, text in ipairs(group.lines) do
            local why = C.lineFor(player, text, group.ids)
            done[#done + 1] = why == nil and text or nil
            problems[#problems + 1] = why ~= nil and string.format('%s: %s', text, why) or nil
        end
    end

    C.making, C.inTactic = making, inTactic
    return done, problems
end

-- (2026-12-17, "plain meaning": "pt2 to wall" in the Defaults held until the first change of area and never again) the player is in
-- another area (alliance_marks.lua M.leftArea ended the calls that hold a place): the rows of the Defaults and the tactics still on
-- say again where each member stands; a mark this area does not have sends nobody. An order that named a place of the last area is
-- over, an order to follow stays
function C.enteredArea(player)
    local c = A.record(player)
    if c == nil then
        return
    end

    local ids, all = {}, {}
    for _, member in ipairs(A.all(player) or {}) do
        ids[member:getID()], all[member:getID()] = true, true
    end

    for _, order in pairs(c.orders or {}) do
        for id in pairs((order.kind == 'place' and string.match(order.said, '^follow')) and order.ids or {}) do
            ids[id] = nil
        end
    end

    C.restore(player, { place = ids, bring = all }, nil, true)
end

-- what these members hold is made again from what is in force
function C.holdAgain(player, c, ids)
    local takes = {}
    orderedAgain(c, 'hold', ids, takes)
    local done, problems = C.restore(player, { hold = ids }, nil, true)
    takeOrders(player, c, takes, done, problems)
end

-- "In force": the order by hand of this who and kind ends for the members it holds (nil: there is none): the kind goes
-- back to the plan's Defaults and to what held them before it, the tactics still on for them or another order (below, C.restore)
function C.cancelOrder(player, who, kind)
    who = C.whoKey(who)
    local c = A.record(player)
    local order = c ~= nil and c.orders ~= nil and c.orders[string.format('%s|%s', who, kind)] or nil
    if order == nil then
        return nil
    end

    -- (holds add up: one that another order or a tactic holds by now lets go of what this one held alone)
    local ids, takes, made = order.ids, {}, {}
    if kind == 'hold' then
        holdsOver(player, c, order, made)
    end

    c.orders[string.format('%s|%s', who, kind)] = nil
    orderedAgain(c, kind, made, takes)
    for id in pairs(ids) do
        made[id] = true
        takes[id] = below(player, c, kind, id, order.under ~= nil and order.under[id] or nil)
    end

    -- (2026-12-17) a "follow" that had ended a stack of the Defaults or a tactic: they stack again
    local back, stacks = { [kind] = made }, {}
    for id in pairs((kind == 'place' and string.match(order.said, '^follow')) and ids or {}) do
        stacks[id] = stackEnded(player, c, id) or nil
    end

    if next(stacks) ~= nil then
        back.spread = stacks -- (a cancelled stack is of this kind itself: without one, what it gives back stays)
    end

    local done, problems = C.restore(player, back, nil, true)
    takeOrders(player, c, takes, done, problems)
    strip(c, function(entry)
        return entry == order
    end)
    C.pruneOrders(player) -- (one that was over this one may say what the Defaults say now)
    return done, problems
end

-- (2026-12-17) "In force": the attack order ends for these members, and nothing else: they go by their rows again, which may mean
-- your fight (no stop). A !squad attack is the same order. -> did one have it?
function C.endAttack(player, who)
    local line = who == 'all' and 'follow' or string.format('%s follow', (string.gsub(who, '_', ' ')))
    local ended = who == 'all' and player:getLocalVar('SQUAD_ATTACK_TARGET') ~= 0 -- (Classic mates read that one)
    local out = {}
    for _, member in ipairs(A.all(player) or {}) do
        out[member:getID()] = member
    end

    for id in pairs(reachOf(player, line)) do
        local st = xi.bots.state(id)
        if st ~= nil then
            ended = ended or st.order ~= nil
            st.order, st.lift = nil, nil
            out[id]:setLocalVar('SQUAD_ORDER_TARGET', 0)
        end
    end

    if who == 'all' then
        player:setLocalVar('SQUAD_ATTACK_TARGET', 0)
    end

    A.refresh(player)
    return ended
end

-- (2026-12-17) "In force": the stop (field 'stopped') or the lifted holds ('lift') end for the members this who names ('all', 'pt2',
-- 'koten_and_mira'). -> did it stand for one of them?
function C.endFor(player, who, field)
    local line = who == 'all' and 'follow' or string.format('%s follow', (string.gsub(who, '_', ' ')))
    local ended = false
    for id in pairs(reachOf(player, line)) do
        local st = xi.bots.state(id)
        if st ~= nil and st[field] ~= nil then
            st[field], ended = nil, true
        end
    end

    A.refresh(player)
    return ended
end

-- (2026-12-16, review) a member moved to another party (alliance.lua A.register: 'member' 'registered' with another party):
-- an order by hand that named its old party ("pt2 hold") no longer holds for it, one that named it, its job or everyone stays;
-- a tactic that is not on for it in its new party lets it go; every other kind goes back to the Defaults and the tactics on
-- for it (C.restore), as a party's rows and calls follow the party
function C.moved(player, member)
    local c = A.record(player)
    local id = member:getID()
    if c == nil then
        return
    end

    -- (an order that names a party it has left is none of its own any more, also under another one)
    strip(c, function(entry)
        return entry.ids ~= nil and string.find(string.format('_%s', entry.who), '_pt%d') ~= nil
    end, { [id] = true })

    local kept, takes = {}, {}
    for key, order in pairs(c.orders or {}) do
        local party = false
        for word in string.gmatch(order.ids[id] and order.who or '', '[^_]+') do
            party = party or string.match(word, '^pt%d$') ~= nil
        end

        if party then
            local list = order.under ~= nil and order.under[id] or nil
            order.ids[id] = nil
            for _, set in pairs(order.back) do
                set[id] = nil
            end

            if order.under ~= nil then
                order.under[id] = nil
            end

            c.orders[key] = next(order.ids) ~= nil and order or nil
            takes[order.kind] = { [id] = below(player, c, order.kind, id, list) }
        elseif order.ids[id] then
            kept[order.kind] = true
        end
    end

    local on = A.playerTactics(member) or {}
    for name, run in pairs(c.tacticRuns or {}) do
        for kind, ids in pairs(on[name] and {} or run.kinds) do
            if ids[id] then
                endRun(player, c, run, kind, id, takes)
            end
        end
    end

    strip(c, function(entry)
        local name = entry.ids == nil and runName(c, entry) or nil
        return entry.ids == nil and not (name ~= nil and on[name])
    end, { [id] = true })
    if kept.hold then
        takes.hold, kept.hold = {}, nil -- (holds add up: its own order again, without those that are over for it)
        orderedAgain(c, 'hold', { [id] = true }, takes.hold)
    end

    local back = {}
    for _, kind in ipairs(C.KINDS) do
        back[kind] = (kind ~= 'kill' and kind ~= 'tactic' and not kept[kind]) and { [id] = true } or nil
    end

    local done, problems = C.restore(player, back, nil, true)
    for _, take in pairs(takes) do
        takeOrders(player, c, take, done, problems)
    end

    return done, problems
end

-- (2026-12-16) did an order by hand or a tactic still on set this kind for this member (not the plan's Defaults)?
-- (bots.lua xi.bots.getUpMode: a member's own After a Raise goes before the Defaults, not before an order)
function C.ordered(player, member, kind)
    local c = A.record(player)
    local id = member:getID()
    for _, order in pairs(c ~= nil and c.orders or {}) do
        if order.kind == kind and order.ids[id] then
            return true
        end
    end

    for _, run in pairs(c ~= nil and c.tacticRuns or {}) do
        if run.kinds[kind] ~= nil and run.kinds[kind][id] then
            return true
        end
    end

    return false
end

-- (2026-12-15) Gives these kinds back to the plan's Defaults for these members (back = { [kind] = { [member id] = true } }):
-- each is cleared, the Defaults' rows of that kind are made again, then the calls of that kind of the tactics still on, in
-- the order they were turned on, each for the members it reached; an order by hand of that kind ends for them (2026-12-16).
-- Each row by its kind (C.rowKey), the rows for everyone as the state with no call where there is one: "follow" (no position
-- call, and the old word only for a member told to stay or busy elsewhere, so the others do not all answer; "follow close"
-- also sets how close), "assist on" (no call). late: for members that came out after the Defaults were applied to everyone
-- (kept for the callers; nothing reads it since the sleep duty is gone). (code review 2026-12-15) A member of `back` that is not out gets
-- the Defaults when it comes out (c.defaultsFor). A row of a plans' kind is made only for a player with plans. -> the calls
-- made again and the problems
function C.restore(player, back, late, keep)
    local c = A.record(player)
    local done, problems = {}, {}
    if c == nil then
        return done, problems
    end

    local rows = type(c.plan.defaultCalls) == 'table' and c.plan.defaultCalls or A.newDefaults(player)
    local planned = plansOn(player)
    local runs = {}
    for name, run in pairs(c.tacticRuns or {}) do
        runs[#runs + 1] = { name = name, run = run }
    end

    table.sort(runs, function(a, b)
        return a.run.seq < b.run.seq
    end)

    local all = A.all(player) or {}
    local out = {}
    for _, member in ipairs(all) do
        out[member:getID()] = member
    end

    for _, ids in pairs(back) do
        for id in pairs(c.defaultsFor ~= nil and ids or {}) do
            c.defaultsFor[id] = out[id] ~= nil and c.defaultsFor[id] or nil
        end
    end

    -- (2026-12-17) the holds by hand a tactic still on is over (read before the orders of these members end, below)
    local underTactics = {}
    for _, one in ipairs(keep and runs or {}) do
        for id, list in pairs(one.run.under ~= nil and one.run.under.hold or {}) do
            underTactics[id] = (back.hold ~= nil and back.hold[id]) and holdLines(c, list) or nil
        end
    end

    C.dropOrders(c, back, keep)

    -- (byTactic: the tactic a call is made again for, nil for a row of the Defaults: C.inTactic)
    local function again(text, ids, byTactic)
        local inTactic, making = C.inTactic, C.making
        C.inTactic, C.making = byTactic, true
        local why = C.lineFor(player, text, ids)
        C.inTactic, C.making = inTactic, making
        if why ~= nil then
            problems[#problems + 1] = string.format('%s: %s', text, why)
        else
            done[#done + 1] = text
        end
    end

    -- (2026-12-17) the hold rows of a list for these members, from the last to the first, so the upper one has the last word on
    -- what both speak of (C.holdSum); said in the order of the list
    local function holdRows(list, ids, byTactic)
        local from = #done
        for at = #list, 1, -1 do
            local okR, _, rowKind = pcall(C.rowKey, list[at])
            if okR and rowKind == 'hold' then
                again(list[at], ids, byTactic)
            end
        end

        for at = 1, math.floor((#done - from) / 2) do
            done[from + at], done[#done + 1 - at] = done[#done + 1 - at], done[from + at]
        end
    end

    for _, kind in ipairs(C.KINDS) do
        local ids = back[kind]
        local members = {}
        for _, member in ipairs((ids ~= nil and kind ~= 'kill' and kind ~= 'tactic') and all or {}) do
            members[#members + 1] = ids[member:getID()] and member or nil
        end

        if #members > 0 then
            if C.PLACE_KEYS[kind] ~= nil then
                A.endCalls(player, members, C.PLACE_KEYS[kind])
            elseif kind == 'join' then
                A.endCalls(player, members, { assist = true, engage = true, defend = true })
            else
                A.clearCall(player, members, C.KEY[kind])
                if kind == 'spacing' then
                    A.clearCall(player, members, 'spread') -- (the call of a player without plans)
                end
            end

            -- (2026-12-16, F5) for each member the first row of this kind that names it, the player's own rows from the top,
            -- then the base row (C.readOrder, C.firstFits); a plans' call for a player without plans is never made
            local want = {}
            for _, member in ipairs(members) do
                want[member:getID()] = true
            end

            local groups = C.firstFits(player, C.readOrder(rows), want, function(row)
                local okR, _, rowKind, _, _, _, name = pcall(C.rowKey, row)
                return kind ~= 'hold' and okR and rowKind == kind and not (C.PLANS_ONLY[name or ''] and not planned)
            end)

            -- (2026-12-17) holds add up
            if kind == 'hold' then
                holdRows(C.readOrder(rows), want, nil)
                for _, group in ipairs(sameLines(underTactics)) do
                    for _, text in ipairs(group.lines) do
                        again(text, group.ids, nil)
                    end
                end
            end

            -- (how close they follow: the first follow row that names each, also below the row that sends it to a mark)
            if kind == 'place' then
                C.followDistances(player, C.readOrder(rows), want)
            end

            for _, group in ipairs(groups) do
                local row = group.text
                local _, _, _, _, who = pcall(C.rowKey, row)
                local everyone = who == ''
                local dist = kind == 'place' and everyone and string.match(row, '^follow (%a+)$') or nil
                local inGroup = {}
                for _, member in ipairs(members) do
                    inGroup[#inGroup + 1] = group.ids[member:getID()] and member or nil
                end

                if
                    kind == 'place' and
                    everyone and
                    (row == 'follow' or C.FOLLOW_DIST[dist or ''] ~= nil)
                then
                    -- ("follow" ends a stack and a bring too: what is not of this kind is put back after it)
                    local astray, kept = {}, {}
                    for _, member in ipairs(inGroup) do
                        local st = type(xi.bots.state) == 'function' and xi.bots.state(member:getID()) or nil
                        if st ~= nil and st.mode ~= nil and st.mode ~= 'follow' then
                            astray[member:getID()] = true
                            for key, value in pairs(A.callsOf(member)) do
                                if A.POSITION[key] and not C.PLACE_KEYS.place[key] then
                                    kept[#kept + 1] = { member = member, key = key, value = value }
                                end
                            end
                        end
                    end

                    if next(astray) ~= nil then
                        again('follow', astray)
                    end

                    for _, one in ipairs(kept) do
                        A.setCall(player, { one.member }, one.key, one.value)
                    end
                elseif kind == 'join' and row == 'assist on' then
                    -- (the state with no call)
                else
                    again(row, group.ids)
                end
            end

            -- (second review 2026-12-15) a tactic's calls are made again while it is on for anyone, for the members its calls
            -- still hold (run.kinds; a member it was turned off for, or that took an order by hand of this kind, is taken out
            -- there): a list turned on for pt2 may name pt3 ("pt3 hold magic"), and pt3 holds while the tactic is on
            for _, one in ipairs(runs) do
                local still = false
                for _, member in ipairs(all) do
                    still = still or (A.playerTactics(member) or {})[one.name] == true
                end

                local both = {}
                for id in pairs(still and one.run.kinds[kind] or {}) do
                    both[id] = (ids[id] and out[id] ~= nil) or nil
                end

                -- (2026-12-16, F5) the first call of this kind in its list that names a member decides for it
                local tactic = type(c.plan.tactics) == 'table' and c.plan.tactics[one.name] or nil
                local list = next(both) ~= nil and type(tactic) == 'table' and tactic.on or {}
                if kind == 'hold' then
                    holdRows(list, both, one.name)
                end

                for _, group in ipairs(C.firstFits(player, list, both, function(call)
                    local okK, _, callKind = pcall(C.check, player, call, one.name)
                    return kind ~= 'hold' and okK and callKind == kind
                end)) do
                    again(group.text, group.ids, one.name)
                end

                if kind == 'place' and next(both) ~= nil then
                    C.followDistances(player, list, both)
                end
            end
        end
    end

    return done, problems
end

-- (2026-12-15) the kind of a row of the plan's Defaults, or nil for a row that cannot stand there (what happens once, a
-- tactic, a monster of the fight: kill, kite, keep asleep; alliance_plans.lua plans.defaultProblem refuses them when typed,
-- and a plan made outside the game may still hold one: it is never made)
C.DEFAULT_KINDS = set('place tankpos meleepos rangedpos spacing bring hold hold2hr join engagedist support mb getup weakness raisewait rest restfight')
-- (2026-12-16) kinds an order by hand may hold besides those of the Defaults and a member's own settings: "keep asleep <t>"
-- and (2026-12-17) how they stand for a moment: "stand back", "stack", a Position given by an order
C.HAND_KINDS = set('keepasleep away side spread')
function C.defaultKind(player, row)
    local okK, why, kind, word = pcall(C.check, player, row)
    if not okK or why ~= nil or not C.DEFAULT_KINDS[kind or ''] or word == 'keep' then
        return nil
    end

    return kind
end

-- (code review 2026-12-15) an edit of the plan's Defaults takes effect at once for the members out, every row the same way:
-- each row that went or came gives its kind back to the Defaults for the members it names (C.restore). before, after: the
-- rows. -> the calls made, the problems, and how many members are out
function C.defaultsEdited(player, before, after)
    local c = A.record(player)
    local all = A.all(player) or {}
    if c == nil then
        return {}, {}, 0
    end

    -- (a member that comes out later gets them then; the ones out now get the edit below)
    if c.defaultsFor == nil then
        c.defaultsFor = {}
        for _, member in ipairs(all) do
            c.defaultsFor[member:getID()] = true
        end
    end

    if #all == 0 then
        return {}, {}, 0
    end

    local had, has = {}, {}
    for _, row in ipairs(before or {}) do
        had[row] = true
    end

    for _, row in ipairs(after or {}) do
        has[row] = true
    end

    local function kindOfRow(row)
        local okR, _, kind = pcall(C.rowKey, row)
        return okR and C.DEFAULT_KINDS[kind or ''] and kind or nil
    end

    local back = {}
    for _, pair in ipairs({ { before or {}, has }, { after or {}, had } }) do
        for _, row in ipairs(pair[1]) do
            local kind = kindOfRow(row)
            if kind ~= nil and not pair[2][row] then
                back[kind] = back[kind] or {}
                for id in pairs(reachOf(player, row)) do
                    back[kind][id] = true
                end
            end
        end
    end

    -- (second review 2026-12-15) rows that stay but changed their order: the later row of a kind wins, so that kind goes back
    -- for the members those rows name
    local order = { {}, {} }
    for side, pair in ipairs({ { before or {}, has }, { after or {}, had } }) do
        for _, row in ipairs(pair[1]) do
            local kind = pair[2][row] and kindOfRow(row) or nil
            if kind ~= nil then
                order[side][kind] = order[side][kind] or {}
                table.insert(order[side][kind], row)
            end
        end
    end

    for kind, rows in pairs(order[1]) do
        if table.concat(rows, ';') ~= table.concat(order[2][kind] or {}, ';') then
            back[kind] = back[kind] or {}
            for _, row in ipairs(rows) do
                for id in pairs(reachOf(player, row)) do
                    back[kind][id] = true
                end
            end
        end
    end

    local done, problems = C.restore(player, back)
    return done, problems, #all
end

-- (2026-12-15) the plan's Defaults for these members (ids, nil: everyone you lead): every kind they hold goes back to them
-- (C.restore). At form, a plan loaded, started or back at the log in, "reset all", and a member that comes out (in an
-- alliance or a plain party) for the first time. why: for the session record ('came out': late, C.restore). A problem (a
-- mark that is not in this area) does not stop the rest; it is said in one line unless quiet (the caller answers).
-- (code review 2026-12-15) Every kind a Defaults row may hold goes back, whatever the rows of this plan name: a "hold 2hr"
-- of the plan used before must not stay in force. For everyone (ids nil), a member not out now gets them when it comes out.
-- -> the calls made again and the problems
function C.applyDefaults(player, ids, why, quiet)
    local c = A.record(player)
    if c == nil then
        return {}, {}
    end

    local everyone = ids == nil
    if everyone then
        ids = {}
        for _, member in ipairs(A.all(player) or {}) do
            ids[member:getID()] = true
        end
    end

    -- (a row that cannot stand in the Defaults, from a plan made outside the game, is never made: what happens once, a
    -- tactic, a monster of the fight; alliance_plans.lua plans.defaultProblem refuses them when typed)
    local back = { kite = ids }
    for kind in pairs(C.DEFAULT_KINDS) do
        back[kind] = ids
    end

    -- (2026-12-16, item 7) and a member's Position, Range and Attack go back to its own settings; "stand back" and "stack" end
    for kind in pairs(C.MEMBER_KINDS) do
        back[kind] = ids
    end

    back.away, back.side, back.spread = ids, ids, ids

    c.defaultsFor = (not everyone and c.defaultsFor) or {}
    for id in pairs(ids) do
        c.defaultsFor[id] = true
    end

    -- (2026-12-16) Every order by hand ends
    if everyone then
        c.orders = nil
    end

    local done, problems = C.restore(player, back, why == 'came out')
    if #problems > 0 and not quiet then
        A.answer(player, A.all(player) or {}, string.format('defaults: %s', join(problems, '; ')))
    end

    local record = rawget(xi, 'record')
    if record ~= nil and next(record.sessions) ~= nil and next(ids) ~= nil then
        local count = 0
        for _ in pairs(ids) do
            count = count + 1
        end

        record.read(player, string.format('defaults applied (%s) for %d: %s | made: %s%s', tostring(why), count,
            join(type(c.plan.defaultCalls) == 'table' and c.plan.defaultCalls or {}, '; '), #done > 0 and join(done, '; ') or 'nothing',
            #problems > 0 and string.format(' | %s', join(problems, '; ')) or ''))
    end

    return done, problems
end

-- (2026-12-15) turns these tactics off for these members, and with each the tactics its list turned on, and gives what their
-- calls changed back to the plan's Defaults (C.restore). ctx: the call that turned them off. -> one answer part per tactic
-- that had calls ("fb off: back to the Defaults for holds, positions"), and the problems
local function release(ctx, names, members)
    local player = ctx.player
    local c = A.ensure(player)
    c.tacticRuns = c.tacticRuns or {}
    local runs = c.tacticRuns
    local reached = {}
    for _, member in ipairs(members) do
        reached[member:getID()] = true
    end

    local off, list = {}, {}
    for _, name in ipairs(names) do
        off[name], list[#list + 1] = true, name
    end

    -- (a tactic another one's list turned on goes off with it)
    local at = 1
    while at <= #list do
        for name, run in pairs(runs) do
            if run.by == list[at] and not off[name] then
                off[name], list[#list + 1] = true, name
            end
        end

        at = at + 1
    end

    local back, kills, kinds, takes, over = {}, {}, {}, {}, {}
    for _, name in ipairs(list) do
        A.setTactic(player, members, name, false, wholeParties(ctx.who))
        local run = runs[name]
        kinds[name] = {}
        -- (nobody has it on any more: its run is done, and (code review 2026-12-15) every member its calls changed goes back
        -- to the Defaults, also one the call that turns it off did not reach: "pt3 hold" in a list turned on for pt2)
        local still = false
        for _, member in ipairs(A.all(player) or {}) do
            still = still or (A.playerTactics(member) or {})[name] == true
        end

        holdsOver(player, c, run, over)
        for kind, ids in pairs(run ~= nil and run.kinds or {}) do
            for id in pairs(ids) do
                if reached[id] or not still then
                    back[kind] = back[kind] or {}
                    back[kind][id], kinds[name][kind] = true, true
                    endRun(player, c, run, kind, id, takes)
                end
            end
        end

        for id in pairs(run ~= nil and run.kills or {}) do
            kills[id], kinds[name].kill = true, true
        end

        if run ~= nil and not still then
            runs[name] = nil
        elseif run ~= nil then
            run.kills = {}
        end

        -- (2026-12-16, review) the run ended for them: no order by hand gives them back to it any more
        C.forgetRun(c, name, still and reached or nil, run)
    end

    A.dropKill(player, kills)
    back.hold, takes.hold = back.hold or {}, takes.hold or {}
    orderedAgain(c, 'hold', over, takes.hold)
    for id in pairs(over) do
        back.hold[id] = true
    end

    local done, problems = C.restore(player, back, nil, true)
    for _, take in pairs(takes) do
        takeOrders(player, c, take, done, problems) -- (2026-12-17: an order by hand the tactic was over counts again)
    end

    -- (2026-12-16, review) an order by hand that now says what would be in force without it ends
    C.pruneOrders(player)
    local said = {}
    for _, name in ipairs(list) do
        local words, seen = {}, {}
        for _, kind in ipairs(C.KINDS) do
            local word = kinds[name][kind] and C.SAID[kind] or nil
            words[#words + 1] = word ~= nil and not seen[word] and word or nil
            seen[word or ''] = true
        end

        said[#said + 1] = #words > 0 and string.format('%s off: back to the Defaults for %s', name, join(words, ', ')) or nil
    end

    if #done > 0 then
        said[#said + 1] = string.format('made again: %s', join(done, '; '))
    end

    local record = rawget(xi, 'record')
    if record ~= nil and next(record.sessions) ~= nil then
        local count = 0
        for _ in pairs(reached) do
            count = count + 1
        end

        record.read(player, string.format('tactic %s off for %d: back to the Defaults: %s | made again: %s%s', join(list, ', '), count,
            #said > 0 and join(said, '; ') or 'nothing it changed', #done > 0 and join(done, '; ') or 'nothing',
            #problems > 0 and string.format(' | %s', join(problems, '; ')) or ''))
    end

    return said, problems
end

-- (2026-12-16, review) a tactic of the plan is deleted while it is on: turned off first for everyone it is on for, so what it
-- changed goes back to the Defaults (release). -> the answer parts and the problems
function C.endTactic(player, name)
    local members = A.all(player) or {}
    local on = false
    for _, member in ipairs(members) do
        on = on or (A.playerTactics(member) or {})[name] == true
    end

    local c = A.record(player)
    local running = c ~= nil and c.tacticRuns ~= nil and c.tacticRuns[name] ~= nil
    if not on and not running then
        return {}, {}
    end

    return release({ player = player }, { name }, members)
end

-- (2026-12-16, review) a tactic renamed while it is on: everything of it goes to the new name (who it is on for, its run and
-- what turned it on, the orders by hand it took members from), so turning it off, a chip and a reset still find it
function C.renameTactic(player, old, new)
    local c = A.record(player)
    if c == nil or old == new then
        return
    end

    local function move(set)
        if type(set) == 'table' and set[old] ~= nil then
            set[new], set[old] = set[old], nil
        end
    end

    move(c.tactics.default)
    for _, set in pairs(c.tactics.party or {}) do
        move(set)
    end

    for _, set in pairs(c.tactics.member) do
        move(set)
    end

    move(c.tacticRuns)
    for _, run in pairs(c.tacticRuns or {}) do
        run.by = run.by == old and new or run.by
    end

    for _, order in pairs(c.orders or {}) do
        move(order.back)
    end

    A.fire('tactics', player, A.all(player) or {}, { name = new, on = true })
end

-- (2026-12-16, review) another plan put in use (Load, New): the tactics belong to the plan that is going, so every one goes
-- off for everyone, the runs end and nothing of them stays in force or in the chips (the new plan's Defaults follow:
-- C.applyDefaults). The monsters they put in the kill order leave it
function C.endTactics(player)
    local c = A.record(player)
    if c == nil then
        return
    end

    local kills = {}
    for _, run in pairs(c.tacticRuns or {}) do
        for id in pairs(run.kills or {}) do
            kills[id] = true
        end
    end

    c.tacticRuns = nil
    for _, order in pairs(c.orders or {}) do
        order.back = {}
    end

    A.dropKill(player, kills)
    A.reset(player, A.all(player) or {}, 'tactics')
    c.tactics = { default = {}, party = {}, member = {} }
end

-- the one answer of a tactic call: "byakko2h on: hold; layout retreat", then what a call could not do. Too long for a chat
-- line, the calls done are counted and the problems kept
function C.tacticLine(name, on, done, problems, room)
    local head = string.format('%s %s', name, on and 'on' or 'off')
    local line = #done > 0 and string.format('%s: %s', head, join(done, '; ')) or head
    if #problems == 0 then
        return line
    end

    local full = string.format('%s | %s', line, join(problems, '; '))
    if #full > (room or A.SAY_MAX) and #done > 0 then
        full = string.format('%s: %d call%s | %s', head, #done, #done > 1 and 's' or '', join(problems, '; '))
    end

    return full
end

-- (2026-12-16, F6: the owner, "tactics should feel like they turn on and off instantly") each tactic's state as the menu's alts
-- line says it (alliance_plans.lua plans.tacticState): { [name] = 'state|who' }, nil without plans' lines
local function tacticStates(player)
    local plans = rawget(A, 'plans')
    local c = A.record(player)
    if c == nil or type(plans) ~= 'table' or type(plans.tacticState) ~= 'function' then
        return nil
    end

    local out = {}
    for name in pairs(type(c.plan.tactics) == 'table' and c.plan.tactics or {}) do
        local okS, state, who = pcall(plans.tacticState, player, c, name)
        out[name] = okS and string.format('%s|%s', tostring(state), tostring(who)) or nil
    end

    return out
end

-- (2026-12-16, the menu shows a click at once and corrects itself by the answer) a tactic switch the player gave that was
-- refused: squadpanel:alno|tactic|<name>|-|<why> (plans only), beside the answer in chat
function C.tacticNo(player, name, why)
    if not plansOn(player) then
        return
    end

    local text = string.gsub(tostring(why or 'not done'), '|', '/')
    player:printToPlayer(string.sub(string.format('squadpanel:alno|tactic|%s|-|%s', string.gsub(tostring(name or '-'), '|', '/'), text), 1, 140))
end

-- a call that may turn tactics on or off, given by the player (not from a tactic's list, not made again for the Defaults): with
-- plans, the alts line of every tactic whose state it changed is sent at once, in the same moment as the call, before any
-- member acts on it (the menu's button no longer waits for its next ask of the plan). (2026-12-16) A refusal answers alno
-- (C.tacticNo); a switch that changed nothing (it was so already) answers that tactic's alts line as it is
local function toldAtOnce(fn, isTactic)
    return function(ctx)
        local top = C.running == nil and not C.making and A.heard == nil and plansOn(ctx.player)
        local before = top and tacticStates(ctx.player) or nil
        local failed = C.failed
        C.failed = nil
        local result = fn(ctx)
        local why = C.failed
        C.failed = why or failed
        local after = before ~= nil and tacticStates(ctx.player) or {}
        local names = {}
        for name in pairs(after) do
            names[#names + 1] = before[name] ~= after[name] and name or nil
        end

        table.sort(names)
        for _, name in ipairs(names) do
            ctx.player:printToPlayer(string.format('squadpanel:alts|%s|%s', name, after[name]))
        end

        local named = isTactic and ctx.args[1] ~= nil and ctx.args[1] ~= 'off' and ctx.args[1] or nil
        if top and isTactic and result and why ~= nil then
            C.tacticNo(ctx.player, named or ctx.args[1], why)
        elseif top and named ~= nil and #names == 0 and after[named] ~= nil then
            ctx.player:printToPlayer(string.format('squadpanel:alts|%s|%s', named, after[named]))
        end

        return result
    end
end

-- "tactic air", "tactic air off", "tactic off" (all of them), "tactic" (what is on): which rules are in play, and the calls
-- the tactic makes (above)
CALL.tactic = function(ctx)
    local args, player = ctx.args, ctx.player
    if #args == 0 then
        local parts = {}
        for party, names in pairs(A.tacticsList(player) or {}) do
            if #names > 0 then
                parts[#parts + 1] = string.format('%s %s', A.partyName(player, party), join(names, ', '))
            end
        end

        table.sort(parts)
        return reply(ctx, ctx.all, #parts > 0 and string.format('tactics on: %s', join(parts, '; ')) or 'no tactics on')
    elseif #args > 2 or (#args == 2 and args[2] ~= 'off') then
        return false
    end

    local members = reach(ctx, 'all')
    local name, on = args[1], args[2] == nil
    -- (the built-in tactic is the state's: forming the alliance sets it. (2026-12-16) sleepadds was one: it is gone)
    if name == 'sleepadds' then
        return refuse(ctx, members, C.SLEEP_GONE)
    elseif A.BUILTIN_TACTICS ~= nil and A.BUILTIN_TACTICS[name] then
        return refuse(ctx, members, string.format('%s is built in: it is on in a formed alliance', name))
    end

    if name == 'off' then
        local names = {}
        for _, member in ipairs(members) do
            for tactic in pairs(A.playerTactics(member) or {}) do
                names[tactic] = true
            end
        end

        local sorted = {}
        for tactic in pairs(names) do
            -- (code review 2026-12-15) called from a tactic's own list ("tactic off" to end the other phases): the tactics
            -- running in this press stay on. Before, the tactic being turned on turned itself off again and said "on"
            if C.running == nil or not C.running[tactic] then
                sorted[#sorted + 1] = tactic
            end
        end

        table.sort(sorted)
        local said, wrong = release(ctx, sorted, members)
        table.insert(said, 1, 'tactics off')
        if A.heard ~= nil and #wrong > 0 then
            C.failed = join(wrong, '; ')
        end

        return reply(ctx, members, #wrong > 0 and string.format('%s | %s', join(said, '; '), join(wrong, '; ')) or join(said, '; '))
    end

    -- (a refusal changes nothing: the plan is read without making a record for a player who has none)
    local c = A.record(player)
    local described = c ~= nil and (c.plan.tactics or {})[name] ~= nil
    -- (2026-12-15) a player with no record yet: the plan it would start with (the example tactic, alliance_plans.lua)
    local plans = rawget(A, 'plans')
    if c == nil and type(plans) == 'table' and type(plans.blank) == 'function' then
        local okB, blank = pcall(plans.blank, player)
        described = okB and type(blank) == 'table' and blank.tactics[name] ~= nil
    end

    if on and not described and not A.tacticUsed(player, name) then
        return refuse(ctx, members, string.format('no rule uses %s', name))
    elseif C.running ~= nil and C.running[name] then
        return refuse(ctx, members, string.format('%s is already running in this call', name))
    end

    -- (2026-12-15) already so for every member it reaches: said, and nothing runs
    local same = #members > 0
    for _, member in ipairs(members) do
        same = same and ((A.playerTactics(member) or {})[name] == true) == on
    end

    if same then
        return reply(ctx, members, string.format('tactic %s is already %s', name, on and 'on' or 'off'))
    end

    if not on then
        local said, problems = release(ctx, { name }, members)
        if A.heard ~= nil and #problems > 0 then
            C.failed = join(problems, '; ')
        end

        local line = #said > 0 and join(said, '; ') or string.format('tactic %s off', name)
        return reply(ctx, members, #problems > 0 and string.format('%s | %s', line, join(problems, '; ')) or line)
    end

    A.setTactic(player, members, name, true, wholeParties(ctx.who))
    c = A.ensure(player)
    c.tacticRuns = c.tacticRuns or {}
    c.tacticSeq = (c.tacticSeq or 0) + 1
    local run = c.tacticRuns[name] or { seq = c.tacticSeq, by = C.current, kinds = {}, kills = {} }
    c.tacticRuns[name] = run
    local done, problems = runList(ctx, name, run)
    if #done + #problems == 0 then
        return reply(ctx, members, string.format('tactic %s on', name))
    end

    -- (a tactic called from another tactic's list: its problems are that call's problems)
    if A.heard ~= nil and #problems > 0 then
        C.failed = join(problems, '; ')
    end

    local room = A.SAY_MAX - (ctx.label ~= nil and #ctx.label + 2 or 0)
    return reply(ctx, members, C.tacticLine(name, true, done, problems, room))
end

-- "reset" (also "reset calls"): every call that shows as a chip on the raid bar ends (holds, support, the burst element, a
-- "keep asleep <t>", attack orders and, for everyone, the kill order) and nobody moves. Standing switches stay: tactics,
-- roles. (fix 6: before, it also turned the tactics off, and left attack orders standing.) "reset tactics": the tactics end, and what they changed goes back to the
-- plan's Defaults. "reset all": every call, the positions too, then the plan's Defaults (2026-12-15: they say where everyone
-- stands, auto-assist, and what else the player put in them). "reset positions" is "follow"
CALL.reset = function(ctx)
    local what = ctx.args[1] or 'calls'
    if #ctx.args > 1 or not RESETS[what] then
        return false
    elseif what == 'positions' then
        ctx.line = 'follow'
        return 'old'
    end

    -- (code review 2026-12-15) "reset tactics" in a tactic's list is "tactic off" there: the tactics running in this press
    -- stay on (A.reset below would end them all, the one being turned on too)
    if what == 'tactics' and C.running ~= nil then
        ctx.args = { 'off' }
        return CALL.tactic(ctx)
    end

    local members = reach(ctx, 'all')
    if what == 'tactics' then
        local wasOn = {}
        for _, member in ipairs(members) do
            for tactic in pairs(A.playerTactics(member) or {}) do
                wasOn[tactic] = true
            end
        end

        local sorted = {}
        for tactic in pairs(wasOn) do
            sorted[#sorted + 1] = tactic
        end

        table.sort(sorted)
        local said, problems = release(ctx, sorted, members)
        A.reset(ctx.player, members, 'tactics')
        table.insert(said, 1, 'reset: no tactics')
        return reply(ctx, members, #problems > 0 and string.format('%s | %s', join(said, '; '), join(problems, '; ')) or join(said, '; '))
    end

    -- (2026-12-16) a bare reset ends holds, support and the burst element: the standing values of the Defaults' kinds (how
    -- close they follow, when they join a fight, how far they go for one, after a Raise, rest between fights) stay as they are
    local kept = {}
    for _, member in ipairs(what == 'calls' and members or {}) do
        for key, value in pairs(A.callsOf(member)) do
            if C.KEPT[key] then
                kept[#kept + 1] = { member = member, key = key, value = value }
            end
        end
    end

    A.reset(ctx.player, members, what ~= 'all' and what or nil)
    for _, one in ipairs(kept) do
        A.setCall(ctx.player, { one.member }, one.key, one.value)
    end

    if what == 'all' then
        -- (the tactics are off for them: nothing of theirs is made again for these members)
        local c = A.ensure(ctx.player)
        local ids = {}
        for _, member in ipairs(members) do
            ids[member:getID()] = true
        end

        -- (code review 2026-12-15) a run that ends here gives back what it changed for the members this reset did not reach
        -- too ("pt2 reset all" with "pt3 hold" in a list turned on for pt2), and the monsters it put in the kill order
        local left, kills, takes, over = {}, {}, {}, {}
        for name, run in pairs(c.tacticRuns or {}) do
            for kind, set in pairs(run.kinds) do
                for id in pairs(ids) do
                    set[id] = nil
                    if run.under ~= nil and run.under[kind] ~= nil then
                        run.under[kind][id] = nil
                    end
                end
            end

            local still = false
            for _, member in ipairs(A.all(ctx.player) or {}) do
                still = still or (A.playerTactics(member) or {})[name] == true
            end

            if not still then
                holdsOver(ctx.player, c, run, over)
            end

            for kind, set in pairs(still and {} or run.kinds) do
                for id in pairs(set) do
                    left[kind] = left[kind] or {}
                    left[kind][id] = true
                    endRun(ctx.player, c, run, kind, id, takes)
                end
            end

            for id in pairs(still and {} or run.kills) do
                kills[id] = true
            end

            c.tacticRuns[name] = still and run or nil
            C.forgetRun(c, name, still and ids or nil, run) -- (2026-12-16, review: the run ended for them)
        end

        local rows = type(c.plan.defaultCalls) == 'table' and c.plan.defaultCalls or A.newDefaults(ctx.player)
        local _, problems = C.applyDefaults(ctx.player, ctx.members ~= nil and ids or nil, 'reset all', true)
        A.dropKill(ctx.player, kills)
        left.hold, takes.hold = left.hold or {}, takes.hold or {}
        orderedAgain(c, 'hold', over, takes.hold)
        for id in pairs(over) do
            left.hold[id] = true
        end

        left.hold = next(left.hold) ~= nil and left.hold or nil
        if next(left) ~= nil then
            local made, more = C.restore(ctx.player, left, nil, true)
            for _, take in pairs(takes) do
                takeOrders(ctx.player, c, take, made, more)
            end

            for _, problem in ipairs(more) do
                problems[#problems + 1] = problem
            end
        end

        -- (the rows every plan has, for everyone; the player's own rows counted)
        local said, base, count = {}, {}, 0
        for _, kind in ipairs(C.BASE_KINDS) do
            base[kind] = true
        end

        for _, row in ipairs(rows) do
            local okR, _, kind, _, who = pcall(C.rowKey, row)
            if okR and who == '' and base[kind or ''] then
                base[kind] = nil
                count = count + 1
                said[#said + 1] = row
            end
        end

        local more = #rows > count and string.format(' (+%d more)', #rows - count) or ''
        local line = string.format('reset all: no calls; Defaults: %s%s', join(said, ', '), more)
        return reply(ctx, members, #problems > 0 and string.format('%s | %s', line, join(problems, '; ')) or line)
    end

    -- (code review 2026-12-15) what the plan's Defaults and the tactics still on say of the kinds a bare reset ended (holds,
    -- the 2hr hold, support, the burst element) holds again at once: the Defaults stand until a tactic or a call changes them
    local ids = {}
    for _, member in ipairs(members) do
        ids[member:getID()] = true
    end

    local done, problems = C.restore(ctx.player, { hold = ids, hold2hr = ids, support = ids, mb = ids })
    -- (the kill order is everyone's: it ends when the reset reaches everyone)
    local ended = #(A.kill(ctx.player) or {}) == 0 and 'no holds, attacks or primary target' or 'no holds or attacks'
    local line = string.format('reset: %s; positions and switches kept (reset all also calls everyone back)', ended)
    if #done > 0 then
        line = string.format('reset: %s; positions and switches kept; made again: %s', ended, join(done, '; '))
        if #line > A.SAY_MAX then
            line = string.format('reset: %s; positions and switches kept; made again: %d calls', ended, #done)
        end
    end

    return reply(ctx, members, #problems > 0 and string.format('%s | %s', line, join(problems, '; ')) or line)
end

CALL.tactic = toldAtOnce(CALL.tactic, true)
CALL.reset = toldAtOnce(CALL.reset)

-- "back" is no call (2026-12-14: it reads as "back off" as much as "come back"): talk. In an alliance, or by "!p", a
-- who in front of it gets the two calls it could mean
CALL.back = function(ctx)
    if #ctx.args > 0 or ctx.who == nil or not ctx.wide then
        return false
    end

    return reply(ctx, ctx.members, 'back = ? use follow (come to me) or away <n> (stand back)')
end

-- "release" as before in one party. Where a fallen member does not go home by itself (an alliance, a battlefield, an
-- instance: it could not come back, alliance_form.lua staysDown) it takes "yes", and in an alliance its name:
-- "Koten release yes"
CALL.release = function(ctx)
    local args = ctx.args
    local yes = #args == 1 and args[1] == 'yes'
    local formed = A.formed(ctx.player)
    -- (round 7) "release all yes" in a formed alliance: every fallen member of the player's own goes to its Home Point and
    -- comes back to the player (alliance_form.lua F.releaseFallen), for when raising them one by one is hopeless
    local everyone = (args[1] == 'all' and #args <= 2) or (ctx.who ~= nil and #ctx.who == 1 and ctx.who[1].all == true)
    -- (2026-12-21, Discord tealeah) with nobody of them down, "release" is for the avatars of the living Summoners it reaches
    if formed and not yes and args[#args] ~= 'yes' and (everyone or ctx.who ~= nil) then
        local okP, pets = pcall(require, 'modules/custom/lua/bots_pets')
        local list, down = everyone and ctx.all or reach(ctx, 'all'), false
        for _, member in ipairs(list) do
            down = down or member:isDead()
        end

        local freed = {}
        for _, member in ipairs((not down and okP and type(pets) == 'table' and type(pets.orderRelease) == 'function') and list or {}) do
            local okR, gone = pcall(pets.orderRelease, member, nil)
            if okR and gone == true then
                freed[#freed + 1] = member
            end
        end

        if #freed > 0 then
            return reply(ctx, freed, 'ok, no avatar for a minute')
        end
    end

    if formed and everyone and type(A.form) == 'table' and type(A.form.releaseFallen) == 'function' then
        local sure = args[#args] == 'yes'
        local dead, inside = 0, 0
        for _, member in ipairs(ctx.all) do
            if member:isDead() then
                dead = dead + 1
                local ok, shut = pcall(function()
                    return member:getBattlefield() ~= nil or member:getInstance() ~= nil
                end)

                inside = inside + ((ok and shut) and 1 or 0)
            end
        end

        if dead == 0 then
            return reply(ctx, ctx.all, 'nobody is down')
        elseif not sure and inside > 0 then
            return reply(ctx, ctx.all, string.format('sure? %d of the %d down cannot come back in here. Say "release all yes"', inside, dead))
        elseif not sure then
            return reply(ctx, ctx.all, string.format('release all yes sends the %d down to their Home Points; they come back to you', dead))
        end

        local count = A.form.releaseFallen(ctx.player)
        return reply(ctx, ctx.all, string.format('%d released: they come back to you from their Home Points', count))
    end

    local form = type(A.form) == 'table' and type(A.form.staysDown) == 'function' and A.form or nil
    local dead, stays = {}, formed
    for _, member in ipairs(reach(ctx, 'all')) do
        if member:isDead() then
            dead[#dead + 1] = member
            stays = stays or (form ~= nil and form.staysDown(member, ctx.player) == true)
        end
    end

    if (#args > 0 and not yes) or (not stays and not yes) then
        return 'old'
    elseif formed and ctx.who == nil then
        return reply(ctx, ctx.all, 'release who? <name> release yes sends a fallen member home')
    elseif #dead == 0 then
        return reply(ctx, ctx.all, 'nobody is down')
    elseif not yes then
        -- (in an alliance the call takes the name of who is released: the one that is down, the first of several)
        local name = formed and string.format('%s ', dead[1]:getName()) or ''
        return reply(ctx, dead, string.format('sure? I cannot come back in here. Say "%srelease yes"', name))
    end

    ctx.line, ctx.members = 'release', dead
    return 'old'
end

-- (round 7; 2026-12-15 Getting up) "get up": a fallen member that waits with a Raise or its own Reraise (!squad getup: when safe,
-- on my call) takes it now. "Mira get up" for one, "healers get up" for a role, bare "get up" for every one that waits. Works
-- from a dead player and in a plain party
CALL.getup = function(ctx)
    if #ctx.args > 0 then
        return false
    end

    local getters, names = {}, {}
    for _, member in ipairs(reach(ctx, 'all')) do
        local st = member:isDead() and type(xi.bots.state) == 'function' and xi.bots.state(member:getID()) or nil
        if st ~= nil and st.getUpWait ~= nil and not st.getUp then
            st.getUp = true
            getters[#getters + 1] = member
            names[#names + 1] = member:getName()
        end
    end

    if #getters == 0 then
        return refuse(ctx, ctx.members or ctx.all, 'nobody here is waiting to get up')
    end

    -- (fix 11, regression 4) a member that gets up answers, not the first of the party (in a wipe a fallen one not concerned)
    return reply(ctx, getters, string.format('getting up: %s', join(names, ', ')))
end

-- "readycheck", "ready check": one short line for each party (alliance_marks.lua builds it)
CALL.readycheck = function(ctx)
    if #ctx.args > 0 then
        return false
    end

    local members = reach(ctx, 'all')
    local marks = A.marks
    if marks == nil or type(marks.readyCheck) ~= 'function' then
        return reply(ctx, members, 'the ready check is not available here')
    end

    local line, problem = marks.readyCheck(ctx.player, members, ctx.who)
    if line ~= nil or problem ~= nil then
        reply(ctx, members, line or problem)
    end

    return true
end

-- the position calls (to, layout, away, side, front, spread, stack, bring, kite): who and the word are read here, the rest is
-- alliance_marks.lua's CALLS[word](controller, members, args, who) -> answer, problem. Only the shapes below are calls:
-- "to the left" is talk
-- words after the call: none, one (a name, a number or "off"), "to" and a name, or any (kite)
local SHAPE =
{
    to     = { name = true },
    layout = { name = true },
    away   = { number = true },
    side   = { none = true },
    front  = { none = true },
    spread = { none = true, number = true },
    stack  = { none = true },
    bring  = { name = true, to = true },
    kite   = { name = true, any = true },
}

CALL.position = function(ctx)
    local args, word, player = ctx.args, ctx.name, ctx.player
    local shape = SHAPE[word]
    local off = #args == 1 and args[1] == 'off'
    local fits = off
    if #args == 0 then
        fits = shape.none == true
    elseif #args == 1 and not off then
        fits = shape.name == true or (shape.number == true and A.number(args[1]) ~= nil)
    elseif #args > 1 then
        fits = shape.any == true or (shape.to == true and #args == 2 and args[1] == 'to')
    end

    if not fits then
        return false
    end

    -- (2026-12-15) kiting is not in this build (alliance.lua A.KITING): said for a line that is clearly the call (a who
    -- in front, or an alliance), talk otherwise, as every call that can only be refused
    if word == 'kite' and not A.KITING then
        return (ctx.wide or ctx.who ~= nil) and refuse(ctx, ctx.all, 'kiting is not in this build yet')
    end

    local fn = A.marks ~= nil and type(A.marks.CALLS) == 'table' and A.marks.CALLS[word] or nil
    local members = reach(ctx, 'all')
    if fn == nil then
        -- (no marks here: only "<call> off" for one that still stands is a call)
        local stands = false
        for _, member in ipairs(members) do
            stands = stands or A.call(member, word) ~= nil
        end

        if not (off and stands) then
            return false
        end

        A.clearCall(player, members, word)
        return reply(ctx, members, string.format('%s off', word))
    end

    -- (in one party with no alliance what could only be refused is talk: "kite it", "to off" with nobody sent anywhere)
    local stands = positioned(members)
    for _, member in ipairs(members) do
        stands = stands or A.call(member, 'kite') ~= nil
    end

    if off and not stands and not ctx.wide then
        return false
    elseif word == 'kite' and ctx.who == nil and not off then
        -- (nobody named: the first of the kiters role, which the marks module picks)
        members = limited(A.role(player, 'kiters') or {})
        if #members == 0 then
            return ctx.wide and refuse(ctx, ctx.all, 'kite who? <name> kite <t> <route>, or !squad role kiters <name>')
        end
    elseif word == 'bring' and ctx.who == nil and not off then
        members = limited({ A.mainTank(player) })
        if #members == 0 then
            return ctx.wide and refuse(ctx, {}, 'no tank here: <name> bring to <mark>')
        end
    end

    -- "<t>": the game writes the name of what you target. The longest run of words from the first that names a monster
    -- is args.target, and the words after it args.rest
    for count = word == 'kite' and #args or 0, 1, -1 do
        local mob = args.target == nil and monster(ctx, join(args, ' ', 1, count)) or nil
        if mob ~= nil then
            args.target, args.rest = mob, { unpack(args, count + 1) }
            C.watch(mob)
        end
    end

    local line, problem = fn(player, members, args, ctx.who)
    -- (review 2026-12-16) "front" and "side" are one kind with "position <v>": the one said now replaces the other
    if line ~= nil and not off and (word == 'front' or word == 'side') then
        A.clearCall(player, members, 'pos')
    end

    if line == nil and problem == nil and off then
        A.clearCall(player, members, word)
        line = string.format('%s off', word)
    elseif line == nil and problem ~= nil and not ctx.wide then
        return false -- ("layout ok", "to me": no such layout or mark, in one party that is talk)
    end

    if line == nil and problem ~= nil then
        refuse(ctx, members, problem)
    elseif line ~= nil then
        reply(ctx, members, line)
    end

    return true
end

-----------------------------------
-- (2026-12-15) Is this line a call a tactic may make ("!squad plan tactic <name> add <call>", alliance_plans.lua)? It is
-- read as a party line is read below (the same who-words, call words, pairs and shapes; the old words through
-- custom/v2/words.lua), and nothing is done and nobody answers. -> nil, its kind (kindOf) and its call word when it is one,
-- else why not. The plan's Defaults take a narrower set (alliance_plans.lua plans.defaultProblem). tactic: the name of the
-- tactic the list belongs to (it may not call itself). What only the moment decides (a mark of another area, a party with
-- nobody in it now, a member at home that the line-up names) is said when the tactic runs, not here.
-----------------------------------
C.NOT_IN_TACTIC =
{
    release    = 'release needs its own "yes": call it yourself',
    readycheck = 'the ready check is yours to call',
    back       = 'back is no call: follow (come to me) or away <n> (stand back)',
    sleepadds  = C.SLEEP_GONE,
}
C.ORDERS = set('follow stay attack stop 2hr')

-- (2026-12-15) the kind of a call, for what turning a tactic off gives back to the plan's Defaults: 'hold', 'hold2hr',
-- where they stand ('place': to, layout, follow, stay, the follow distance; 'away' (stand back); 'side' (side, front);
-- 'spread' (spread, stack); 'bring'), 'kite', 'join' (assist on / off, join engage | first | order), 'sleep', 'kill',
-- 'support', 'mb', 'defend', 'getup' (after a Raise), 'rest' (between fights), 'tactic', or 'once': a call that happens once
-- (a two-hour, attack, get up, a tank swap, "<name> tank", "reset", a spell or an ability asked for), made when the tactic
-- turns on and never undone. (2026-12-16) The places are kinds of their own, as the rows of the Defaults have them
-- (C.rowKey): "stand back 15" by hand does not end a tactic's "pt2 to ledge"
C.ONCE = set('tankswap swap tank getup')
C.KINDS = { 'place', 'away', 'side', 'spread', 'tankpos', 'meleepos', 'rangedpos', 'spacing', 'bring', 'kite', 'hold', 'hold2hr', 'join', 'engagedist', 'keepasleep', 'support', 'mb', 'getup',
    'weakness', 'raisewait', 'rest', 'restfight', 'range', 'autoattack', 'kill', 'tactic' } -- (the order they go back in)
-- (2026-12-16) the standing calls of each kind of where they stand (the follow distance goes with the place: row 1)
C.PLACE_KEYS = { place = { to = true, layout = true, followdist = true }, away = { away = true }, side = { side = true, front = true, pos = true },
    spread = { spread = true, stack = true }, bring = { bring = true } }
local function kindOf(name, word, args)
    if name == nil then
        return (word == 'follow' or word == 'stay') and 'place' or 'once'
    elseif name == 'hold' then
        return HOLDS[args[1] or ''] == '2hr' and 'hold2hr' or 'hold'
    elseif name == 'go' then
        return 'hold'
    elseif name == 'keepasleep' then
        return 'keepasleep'
    elseif name == 'sleepadds' then
        return 'once' -- (2026-12-16: no switch any more, no row of any kind)
    elseif name == 'reset' then
        return args[1] == 'positions' and 'place' or 'once'
    elseif name == 'assist' or name == 'defend' then
        return 'join'
    elseif name == 'afterraise' then
        return #args == 0 and 'once' or 'getup'
    elseif name == 'followdist' or name == 'here' then
        return 'place'
    elseif name == 'setpos' then
        return 'side' -- (one kind with front and side: where it stands at the enemy)
    elseif C.MEMBER_CALLS[name] ~= nil then
        return C.MEMBER_CALLS[name].key
    elseif C.ONCE[name] then
        return 'once'
    elseif SHAPE[name] ~= nil and name ~= 'kite' then
        return C.PLACE_KIND[name] or 'place'
    end

    return name
end

function C.check(player, text, tactic)
    local toks = W.tokens(text)
    local first = tostring(text or ''):match('^%s*(.)')
    if first == '!' or first == '/' then
        return 'a call is what you type after /p, without "/p"'
    elseif #toks == 0 or #toks > W.MAX_WORDS then
        return string.format('a call is 1 to %d words', W.MAX_WORDS)
    end

    local at = 1
    while POLITE[toks[at]] do
        at = at + 1
    end

    -- who: as party chat reads it, and a name the line-up holds for a member that is not out now
    local all = A.all(player) or {}
    local okW, who, after, _, problem = pcall(readWho, player, toks, at, all, true)
    local lined = C.rosterNames(player)
    if okW and who == nil and problem ~= nil and not lined[toks[at] or ''] then
        return problem
    elseif okW and who ~= nil then
        at = after
    end

    while lined[toks[at]] or (at > 1 and toks[at] == 'and' and lined[toks[at + 1]]) do
        who, at = who or {}, at + 1
    end

    local word = toks[at]
    if word == nil then
        return 'and then what? (pt2 hold)'
    end

    local name, used = CALL_PAIR[string.format('%s_%s', word, toks[at + 1] or '')], 2
    if name == nil then
        name, used = CALL_WORD[word], 1
    end

    if word == 'stop' and #toks == at + 1 and STOPS[toks[at + 1]] ~= nil then
        name, used = 'hold', 2
    end

    local args = {}
    for n = at + used, #toks do
        args[#args + 1] = toks[n]
    end

    local count, off = #args, args[#args] == 'off'
    local forms = C.WHO_FORMS[name or ''] or 'all'
    local oneMember = who ~= nil and (next(who) == nil or (#who == 1 and who[1].name ~= nil))
    if forms == 'none' and who ~= nil then
        return string.format('%s is for everyone: put no name, job or party in front of it', word)
    elseif forms == 'member' and who ~= nil and not oneMember then
        return 'tank swap is for the tanks: tank swap (the next tank), or <name> tank'
    end

    if name == nil then
        -- (the words party chat knew before: follow, stay, attack, stop, a spell, an ability, an item)
        local okR, read = pcall(W.read, player, join(toks, ' ', at))
        if (C.ORDERS[word] and count == 0) or (okR and read ~= nil) then
            return nil, kindOf(nil, word, args)
        end

        return string.format('%s is not a call (!help raid lists them)', join(toks, ' '))
    elseif name == 'sleepadds' then
        return C.SLEEP_GONE -- (2026-12-16: never a call, with plans or without)
    elseif C.PLANS_ONLY[name] and not plansOn(player) then
        return string.format('%s requires Alliances and plans', join(toks, ' '))
    elseif C.NOT_IN_TACTIC[name] ~= nil then
        return C.NOT_IN_TACTIC[name]
    elseif name == 'kite' and not A.KITING then
        return 'kiting is not in this build yet'
    elseif name == 'reset' and args[1] == 'all' then
        return 'reset all ends every call itself: call it yourself'
    end

    local fits = true
    if name == 'hold' then
        local held = count - (off and 1 or 0)
        fits = held == 0 or (held == 1 and HOLDS[args[1]] ~= nil)
    elseif name == 'go' or name == 'getup' then
        fits = count == 0
    elseif name == 'tankswap' or name == 'swap' then
        fits = count <= 1
    elseif name == 'tank' then
        fits = count == 0 and who ~= nil
    elseif name == 'keepasleep' and (count == 0 or (count == 1 and args[1] == 'adds')) then
        return C.SLEEP_GONE -- (the old spellings of "sleep adds": the same answer as chat gives)
    elseif name == 'keepasleep' then
        fits = true
    elseif name == 'assist' then
        fits = count == 1 and (args[1] == 'on' or args[1] == 'off')
    elseif name == 'support' then
        fits = (count == 1 and (off or A.partyWord(player, args[1]) ~= nil)) or
            (count == 2 and (args[1] == 'party' or args[1] == 'pt') and A.number(args[2], 1, 3) ~= nil)
    elseif name == 'mb' then
        fits = count == 1 and (off or ELEMENTS[args[1]] ~= nil)
    elseif name == 'join' then
        fits = count == 1 and (C.JOIN[args[1]] or C.JOIN_OLD[args[1]] ~= nil)
    elseif name == 'engagedist' then
        fits = count == 1 and C.engageYalms(args[1]) ~= nil
    elseif name == 'defend' then
        fits = count == 1 and C.SWITCH[args[1]] == true
    elseif name == 'rest' or name == 'restfight' then
        fits = count == 1 and C.restValue(args[1]) ~= nil
    elseif name == 'weakness' then
        fits = count == 1 and C.WEAKNESS[args[1]] ~= nil
    elseif name == 'raisewait' then
        fits = count == 1 and C.raiseMinutes(args[1]) ~= nil
    elseif C.MEMBER_CALLS[name] ~= nil then
        fits = count == 1 and C.MEMBER_CALLS[name].values[args[1]] ~= nil
    elseif name == 'tankpos' then
        fits = (count == 1 and args[1] ~= 'off') or (count == 2 and (args[1] == 'on' or args[1] == 'to'))
    elseif name == 'meleepos' or name == 'rangedpos' then
        fits = count == 1 and C.DIRECTION[args[1]] ~= nil
    elseif name == 'spacing' then
        fits = count == 1 and A.number(args[1], C.SPACING.low, C.SPACING.high) ~= nil
    elseif name == 'afterraise' then
        fits = count == 0 or (count == 1 and C.GETUP[args[1]] == true)
    elseif name == 'followdist' or name == 'here' then
        fits = count == 0
    elseif name == 'reset' then
        fits = count == 0 or (count == 1 and RESETS[args[1]] == true)
    elseif name == 'tactic' then
        fits = count >= 1 and count <= 2 and (count == 1 or args[2] == 'off')
        if fits and args[1] == tactic then
            return string.format('a tactic does not call itself (%s)', tactic)
        elseif fits and args[1] == 'sleepadds' then
            return C.SLEEP_GONE
        elseif fits and A.BUILTIN_TACTICS[args[1]] then
            return string.format('%s is built in: the state sets it', args[1])
        end
    elseif SHAPE[name] ~= nil then
        local shape = SHAPE[name]
        if count == 0 then
            fits = shape.none == true
        elseif count == 1 and not off then
            fits = shape.name == true or (shape.number == true and A.number(args[1]) ~= nil)
        elseif count > 1 then
            fits = shape.any == true or (shape.to == true and count == 2 and args[1] == 'to')
        end
    end

    if not fits then
        return string.format('%s does not read as a call: %s', join(toks, ' '), USAGE[name] or '!help raid lists the calls')
    end

    return nil, kindOf(name, word, args), word
end

-- (code review 2026-12-15) one row per who and kind in a list of calls (the plan's Defaults, a tactic's list): what a row
-- says, told from its words alone (a plan from a file is cleaned before any member is known). -> 'who|kind' ('' for
-- everyone; the who-words sorted, "party 2" as pt2), and the kind; nil for a call with no such rule (once, a kill order,
-- a tactic, a monster to keep asleep, no call). Where they stand ('place': follow, stay, to, layout, bring, stack, spread)
-- is one kind; "away", and "side" or "front", are others. (second review 2026-12-15) "spread" and "stack" are one kind of
-- their own, and "bring" another: they reach other members than follow, to and layout (an unnamed "bring" only the main
-- tank) and do not replace them. A hold's third value is what it holds ('melee', 'magic', 'all'; nil for one that ends a
-- hold): two hold rows for the same who add up (alliance_plans.lua plans.mergeHold). The fourth: the who as typed; the fifth
-- (2026-12-16): the call in one spelling, without the who; the seventh its call name (nil for an old word). any: a key for any
-- call (once, kill, tactic too: the orders list)
C.PLACE_KIND = { away = 'away', side = 'side', front = 'side', spread = 'spacing', stack = 'spread', bring = 'bring' }
function C.rowKey(text, any)
    local toks = W.tokens(text)
    local typed = W.tokens(text)
    local who, at = {}, nil
    for i = 1, #toks do
        local word = toks[i]
        local name = CALL_PAIR[string.format('%s_%s', word, toks[i + 1] or '')] or CALL_WORD[word]
        local stop = word == 'stop' and STOPS[toks[i + 1] or ''] ~= nil
        local partyWord = (word == 'party' or word == 'pt') and string.match(toks[i + 1] or '', '^%d$') ~= nil
        if name ~= nil or word == 'follow' or word == 'stay' or stop then
            at = i
            break
        elseif partyWord then
            toks[i + 1] = string.format('pt%s', toks[i + 1])
        elseif not POLITE[word] and word ~= 'and' and not EVERYONE[word] then
            who[#who + 1] = word
        end
    end

    if at == nil then
        return nil
    end

    local word = toks[at]
    local name, used = CALL_PAIR[string.format('%s_%s', word, toks[at + 1] or '')], 2
    if name == nil then
        name, used = CALL_WORD[word], 1
    end

    if word == 'stop' and STOPS[toks[at + 1] or ''] ~= nil then
        name, used = 'hold', 2
    end

    local args = {}
    for n = at + used, #toks do
        args[#args + 1] = toks[n]
    end

    local kind = kindOf(name, word, args)
    if
        (kind == 'once' or kind == 'kill' or kind == 'tactic' or word == 'keep') and
        not any
    then
        return nil
    end

    local held = nil
    local holds = kind == 'hold' and name == 'hold' and args[#args] ~= 'off'
    if holds and word == 'stop' then
        held = STOPS[toks[at + 1]] == '' and 'all' or STOPS[toks[at + 1]]
    elseif holds then
        held = args[1] == nil and 'all' or HOLDS[args[1]]
    end

    -- (2026-12-16) the call in its one spelling, without the who: what an order by hand is compared with (the plan's Defaults)
    local said = table.concat(toks, ' ', at)
    if name == 'assist' then
        said = args[1] == 'off' and 'join order' or 'join defend'
    elseif name == 'defend' then
        said = args[1] == 'off' and 'join me' or 'join defend'
    elseif name == 'join' and C.JOIN_OLD[args[1]] ~= nil then
        said = string.format('join %s', C.JOIN_OLD[args[1]])
    elseif name == 'here' then
        said = 'stay'
    elseif name == 'engagedist' then
        said = string.format('engagedist %s', args[1] or '')
    elseif name == 'go' then
        said = 'hold off'
    elseif name == 'hold' and args[1] == 'all' then
        said = args[2] == 'off' and 'hold off' or 'hold'
    elseif word == 'stop' and name == 'hold' then
        said = held == 'all' and 'hold' or string.format('hold %s', held)
    elseif name == 'reset' then
        said = 'follow'
    elseif (name == 'rest' or name == 'restfight') and args[1] == 'on' then
        said = string.format('%s %d', name, C.REST.high)
    elseif word == 'stand' then
        said = string.format('away %s', table.concat(args, ' '))
    elseif name == 'autoattack' and (args[1] == 'job' or args[1] == 'on') then
        said = args[1] == 'job' and 'autoattack auto' or 'autoattack melee'
    elseif name == 'setpos' and args[1] == 'normal' then
        said = 'position any'
    elseif name == 'side' or name == 'front' then
        said = args[1] == 'off' and 'side off' or string.format('position %s', name) -- (2026-12-17: one kind with "position <v>")
    elseif name == 'spread' then
        said = args[1] == 'off' and 'spacing off' or string.format('spacing %d', A.number(args[1]) or C.SPACING.spread)
    elseif name == 'meleepos' or name == 'rangedpos' then
        said = string.format('%s %s', name, C.DIRECTION[args[1] or ''] or '')
    elseif name == 'tankpos' then
        said = string.format('tankpos %s', args[#args] or '')
    end

    table.sort(who)
    return string.format('%s|%s', table.concat(who, ' '), kind), kind, held, table.concat(typed, ' ', 1, at - 1), said, name
end

-----------------------------------
-- A line of party chat (bots.lua xi.bots.partyOrder), or of "!p" (silent). -> true when it took the line
-- front: the first look at the line, before the bots' job talk (see the end of this file). Only what is surely a raid
-- line is taken there: a call, or an old word behind a who-word of ours ("blm 2hr", "pt2 stay")
-----------------------------------
local function partyLine(player, text, silent, front)
    local first = tostring(text or ''):match('^%s*(.)')
    local toks = W.tokens(text)
    if
        first == '!' or
        first == '/' or
        #toks == 0 or
        #toks > W.MAX_WORDS
    then
        return false
    end

    -- (design 4.5) in an alliance, or in a party with another real player, a line reaches only the members its caller
    -- controls: the words party chat knew before too, and also for a player with no members there (nobody acts).
    -- A player alone in one party is neither, and everything below is as it was
    -- (code review 2026-12-15) while a line runs for some members only (C.limit), its who-words are still read against
    -- everyone you lead ("mira and koten hold magic" made again for Koten alone): only who it reaches is limited
    local everyone = A.all(player) or {}
    local all = limited(everyone)
    local count, others = parties(player)
    -- (2026-12-14) "allied" (swap, stop casting, the hints): an alliance formed through this feature, by this player or
    -- one it stands in (A.inFormed). A game alliance built with /acmd that was never formed is not; its parties still keep
    -- each player's calls to that player's members (shared)
    local allied = A.formed(player) or (type(A.inFormed) == 'function' and A.inFormed(player))
    local shared = allied or others or count > 1
    if #all == 0 and (front or silent or not shared) then
        return false
    end

    local last = #toks
    while last > 1 and POLITE[toks[last]] do
        toks[last], last = nil, last - 1
    end

    local from = 1
    while POLITE[toks[from]] do
        from = from + 1
    end

    local wide = silent or allied
    local who, at, new, problem = readWho(player, toks, from, everyone, wide)
    local ctx = { player = player, all = all, who = who, silent = silent, allied = allied, wide = wide, args = {} }
    if who ~= nil and not (#who == 1 and who[1].name ~= nil) then
        ctx.label = join(toks, ' ', from, at - 1):gsub(' and$', '')
    end

    -- (2026-12-15) the who-words as typed: a tactic's calls that name nobody are for them too
    ctx.whoText = who ~= nil and join(toks, ' ', from, at - 1) or nil

    local word = toks[at] or ''
    ctx.word = word -- ("keep asleep off" and "sleep adds off" end different things)
    local name, used = CALL_PAIR[string.format('%s_%s', word, toks[at + 1] or '')], 2
    if name == nil then
        name, used = CALL_WORD[word], 1
    end

    -- "stop melee", "stop magic" (the era's words): in an alliance, or by "!p", they are "hold melee", "hold magic".
    -- ("melee stop" is the old word for the melee role: they disengage)
    local stops = (word == 'stop' and #toks == at + 1) and STOPS[toks[at + 1]] or nil
    if stops ~= nil and wide then
        name, used = 'hold', 2
    end

    -- (2026-12-16) the calls of the Defaults kinds are plans' (C.PLANS_ONLY): talk for anyone else
    if C.PLANS_ONLY[name or ''] and not plansOn(player) then
        name = nil
    end

    ctx.second = toks[at + 1] -- ("follow close": the distance is the second word of the pair)

    -- (2026-12-14) A near miss gets a hint or a refusal only where the raid calls are plainly in use: in an alliance, or
    -- in a line typed with "!p". In one party with no alliance the same lines are talk, always ("Mira go", "whm back",
    -- "swap", "tactics?", "kill", "Mira kill it", "kite it", "hold off", "layout ok", "to me", "go to sleep", "bring
    -- food", "stop casting", "healers hold on"). Before, they were talk until the player had once used a call, which
    -- nobody could see and which lasted until the server restarted. A call that does something in one party still does
    -- ("go" with something held, "kill" with a kill order, "tactic" with one on, "to camp" with that mark), and one that
    -- says how it is set up ("tank swap", "readycheck") still answers; what only a hint could answer is left to the
    -- calls themselves (ctx.wide)
    local after = #toks - (at + used - 1) -- (the words after the call)
    local talk = not wide and (name == 'back' or name == 'swap')
    talk = talk or (not wide and name == 'kill' and (who ~= nil or (after == 0 and #(A.kill(player) or {}) == 0)))
    if not wide and name == 'tactic' and after == 0 then
        talk = true
        for _, names in pairs(A.tacticsList(player) or {}) do
            talk = talk and #names == 0
        end
    elseif not wide and name == 'go' then
        talk = true
        for _, member in ipairs(all) do
            talk = talk and A.call(member, 'hold') == nil
        end
    end

    -- (a mark or a layout that is not there: "camp" is a mark when it is set)
    local marks = (not wide and type(A.marks) == 'table' and not (toks[#toks] == 'off' and positioned(all))) and A.marks or {}
    if (name == 'to' or name == 'bring') and type(marks.get) == 'function' then
        talk = marks.get(player, player:getZoneID(), toks[#toks]) == nil
    elseif name == 'layout' and type(marks.layout) == 'function' then
        talk = marks.layout(player, player:getZoneID(), toks[#toks]) == nil
    end

    if talk or #all == 0 then
        name = nil -- (and with no members there is no call: only the old words are read below, for nobody)
    end

    if problem ~= nil then
        -- (a who-word that reaches nobody is said only for a line that is a call or a request; "tank" is one only as the
        -- last word)
        local known = name ~= nil and (name ~= 'tank' or toks[at + 1] == nil)
        if not known then
            local okR, read = pcall(W.read, player, join(toks, ' ', at))
            known = okR and read ~= nil
        end

        if not known then
            return false
        end

        C.failed = problem
        A.answer(player, all, problem)
        -- (2026-12-16) a tactic switch whose who reaches nobody: the menu is told it was refused
        if name == 'tactic' and A.heard == nil and not C.making and C.running == nil then
            C.tacticNo(player, toks[at + 1], problem)
        end

        return true
    end

    local took = 'old'
    if name ~= nil then
        ctx.name = name
        ctx.members = who ~= nil and limited(A.members(player, who)) or nil
        for n = at + used, #toks do
            ctx.args[#ctx.args + 1] = toks[n]
        end

        if stops ~= nil and stops ~= '' and name == 'hold' then
            ctx.args = { stops } -- ("stop melee": hold melee)
        end

        local onlyOff = #ctx.args == 1 and ctx.args[1] == 'off'
        if
            name == 'sleepadds' and
            #ctx.args > 0 and
            not onlyOff
        then
            took = false -- ("sleep adds" and "sleep adds off" are the whole words: "sleep adds are annoying" is talk)
        else
            took = (CALL[name] or CALL.position)(ctx)
        end
    end

    -- (2026-12-15) the session record: what the server made of the line
    local record = rawget(xi, 'record')
    if record ~= nil and next(record.sessions) ~= nil and name ~= nil then
        local whom = {}
        for _, member in ipairs(ctx.members or {}) do
            whom[#whom + 1] = member:getName()
        end

        record.read(player, string.format('call %s for %s: %s', name, who == nil and 'all' or table.concat(whom, ','),
            took and 'taken' or 'not taken, passed on'))
    end

    if took ~= 'old' and took then
        C.watch(W.enemy(player, all, nil))
        -- (2026-12-14) a call that names a member resting after a Raise calls it in (alliance_form.lua F.callIn); a call
        -- for a party, a job or a role does not. (second review 2026-12-15) A row made again for some members (C.limit) calls
        -- in only the named members inside the limit, and only for a call that moves them: "mira hold magic" made again at a
        -- bare reset does not end Mira's recovery
        local moves = C.limit == nil or C.PLACE_KEYS[kindOf(name, word, ctx.args)] ~= nil
        for _, member in ipairs(moves and named(player, who) or {}) do
            if
                type(A.form) == 'table' and
                type(A.form.callIn) == 'function' and
                (C.limit == nil or C.limit[member:getID()])
            then
                A.form.callIn(member)
            end
        end

        return true
    elseif not took and who ~= nil and new then
        -- a call word behind a who-word of ours, and words that do not fit it: a hint (a position word: talk; in one
        -- party with no alliance: talk)
        if USAGE[name] == nil or not wide then
            return false
        end

        A.answer(player, all, USAGE[name])
        return true
    end

    -- (no call after all, or none in the line: it may be an old word, or talk)

    -- "2hr" alone: the next member of the 2hr role whose two-hour is ready (nobody in the role: the first who can, as before)
    local turn = who == nil and ctx.line == nil and #toks - from <= 2 and A.role(player, '2hr') or {}
    if #turn > 0 then
        local okT, asks = pcall(W.read, player, text)
        if
            okT and
            asks ~= nil and
            asks.key == '2HR' and
            asks.asked == nil and
            not asks.everyone
        then
            for _, member in ipairs(turn) do
                if
                    ctx.line == nil and
                    member:isAlive() and
                    member:getZoneID() == player:getZoneID() and
                    not member:hasRecast(xi.recast.ABILITY, 0)
                then
                    ctx.line = string.format('%s 2hr', member:getName())
                end
            end

            if ctx.line == nil then
                A.answer(player, turn, 'no two-hour is ready in the 2hr role')
                return true
            end
        end
    end

    -- the old words. Alone in one party with no who-word of ours: not this file's line
    local formed = allied or count > 1 -- (requests reach the whole game alliance, formed here or not, as before)
    local follows = not formed and not new and ctx.line == nil and toks[at] == 'follow' and positioned(all)
    if
        not (new or ctx.line ~= nil or silent) and
        (front or not (shared or follows))
    then
        return false
    end

    local line, members, group = ctx.line or text, ctx.members or all, false
    if ctx.line == nil and who ~= nil and new then
        members = limited(A.members(player, who))
        group = not (#who == 1 and who[1].all)
        line = string.format('%s%s', group and '' or 'all ', join(toks, ' ', at))
    end

    local okA, alliance = pcall(player.getAlliance, player)
    local on, own = formed and okA and alliance or player:getPartyWithTrusts() or {}, false
    for n = at + 1, #toks do
        own = own or OWN_PARTY[toks[n]] == true
    end

    if formed and own then
        on = player:getPartyWithTrusts() or {} -- ("haste us", "protect party": your own party; "haste all": the alliance)
    end

    local scope = { members = members, acts = {}, on = on, group = group,
        everyone = (who == nil or (#who == 1 and who[1].all == true)) and C.limit == nil }
    for _, member in ipairs(members) do
        scope.acts[member:getID()] = true
    end

    C.scope = scope
    for id in pairs(C.capture ~= nil and scope.acts or {}) do
        C.capture.keyed[id] = true -- ("follow", "stay" in a tactic's list: the members they reach)
    end

    local okR, read = pcall(W.read, player, W.expand(line))
    local okQ, request = pcall(function()
        return xi.v2.party.requestRead ~= nil and xi.v2.party.requestRead(player, line, members) or nil
    end)

    read, request = okR and read or nil, okQ and request or nil
    if ctx.line == nil and (new or silent) and read == nil and request == nil then
        C.scope = nil
        return false -- (a who-word and then talk; "!p" takes calls only)
    end

    -- "follow" ends what keeps the ones it reaches somewhere (A.follow)
    if
        read ~= nil and
        read.kind == 'order' and
        read.key == 'follow' and
        read.problem == nil
    then
        local reached = read.asked ~= nil and { read.asked } or members
        A.follow(player, reached)
        -- a member resting after a Raise is called in by "follow" too (alliance_form.lua; A.follow fires no event when no
        -- position call stood)
        if type(A.form) == 'table' and type(A.form.callIn) == 'function' then
            for _, member in ipairs(reached) do
                A.form.callIn(member)
            end
        end
    end

    -- a request for a group ("haste all", "sneak us"): each party is served by a caster of its own when it has one (a spell
    -- for the party only cannot be cast into another party)
    if
        formed and
        request ~= nil and
        request.group and
        request.asked == nil
    then
        scope.home = {}
        for _, member in ipairs(members) do
            for _, unit in ipairs(request.units or {}) do
                for _, tier in ipairs(unit.tiers or {}) do
                    if member:hasSpell(tier.id) then
                        scope.home[string.format('%s:%d', unit.key, partyKey(member))] = true
                    end
                end
            end
        end
    end

    local okW, err = pcall(xi.bots.partyWords, player, line)
    C.scope = nil
    if not okW then
        print(string.format('[alliance] party line: %s', tostring(err)))
    end

    return true
end

-- (2026-12-17, the owner: "attack my target" in an alliance fight also marks that monster as the one to kill) an attack order
-- for everyone (no who in front) puts its monster first in the kill order, the primary target, as "kill it" does: the
-- other monsters count as adds and the sleepers leave it alone (the engine's KillTarget agrees with the attack order, as
-- both name it). Only for a player who has an alliance record (a formed alliance, plans, or a call made before): one who
-- never used alliances gets no record from an attack. "stop", "follow" and "stay" for everyone, and the next attack for
-- everyone, end the primary target an attack set (c.attackKill), never one the player set with "kill" (that one clears
-- c.attackKill). An attack for a party, a role or a member sets nothing for everyone. Called by bots.lua's party order
-- handler, which "/p" and "!p" both reach (C.scope.everyone while a line with a who in front runs; no scope: nobody named)
-- (review: everyone means the line reaches everyone: no who-word, and no limit of a tactic run for some members)
function C.forEveryone()
    return C.limit == nil and (C.scope == nil or C.scope.everyone == true)
end

function C.attackPrimary(player, key, foe, members)
    local c = A.record(player)
    if c == nil or not C.forEveryone() then
        return
    end

    local before = c.attackKill
    local own, listed = false, false
    for _, id in ipairs(c.kill) do
        own = own or (id == before)
        listed = listed or (foe ~= nil and id == foe:getID())
    end

    if key == 'attack' and foe ~= nil then
        -- (only an attack some member took: members = the ones it reached; an order that cannot be carried out moves nobody,
        -- bots.lua xi.bots.orderProblem)
        if #(members or {}) == 0 then
            return
        end

        if before ~= nil and before ~= foe:getID() and own then
            A.dropKill(player, { [before] = true })
        end

        -- (a monster the player put in the kill order himself stays his: it goes first, and "stop" leaves it)
        local mine = listed and before ~= foe:getID()
        A.setKill(player, foe, 1)
        c.attackKill = not mine and foe:getID() or nil
        C.watch(foe)
    elseif (key == 'stop' or key == 'follow' or key == 'stay') and before ~= nil then
        c.attackKill = nil
        if own then
            A.dropKill(player, { [before] = true })
        end
    end
end

-----------------------------------
-- (2026-12-15, the owner: "twnk swap raninja" went to the squad chat, and a squadmate answered "Switching in"; after a wipe
-- "reraise rasaint" was answered "It is done") A party line that no handler took (bots.lua asks this right before the line
-- would go to the squad chat) and that is nearly a call gets one plain answer, nothing is done, and the squad chat leaves the
-- line alone. "Nearly": after an optional who-word, its first word or first two words are within a small edit distance of a
-- call (C.NEAR_WORDS: 1 for a word of 5 to 7 letters, 2 for 8 or more; shorter words are never guessed), or a two-word call
-- is used in a form it does not have. A line that names Reraise or "get up" (not the call itself) gets the facts instead:
-- who has Reraise on, the squad's Getting up, and how to bring the fallen up. Only with alliances switched on; the guessed
-- call is never run. Prefers missing a typo to catching talk: short words, common words (C.NEAR_TALK) and lines of more
-- than C.NEAR_MAX words are left alone.
-----------------------------------
C.NEAR_WORDS = {
    attack = 'attack', follow = 'follow', release = 'release', reset = 'reset', readycheck = 'readycheck', tactic = 'tactic',
    layout = 'layout', assist = 'assist', support = 'support', spread = 'spread',
    tankswap = 'tank swap', swaptank = 'tank swap', holdmelee = 'hold melee', holdmagic = 'hold magic',
    keepasleep = 'keep asleep', getup = 'get up', tomarks = 'to marks',
}
-- English words one letter from a call word: never a typo
C.NEAR_TALK = { fellow = true, attach = true, preset = true, assets = true, hollow = true, follows = true,
                attacks = true, resets = true, tactics = true, assists = true, supports = true, spreads = true, layouts = true }
C.NEAR_MAX = 5

-- edit distance with swapped neighbours counting one (optimal string alignment)
local function nearDistance(a, b)
    local d = {}
    for i = 0, #a do
        d[i] = { [0] = i }
    end

    for j = 0, #b do
        d[0][j] = j
    end

    for i = 1, #a do
        for j = 1, #b do
            local cost = string.sub(a, i, i) == string.sub(b, j, j) and 0 or 1
            d[i][j] = math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
            if
                i > 1 and
                j > 1 and
                string.sub(a, i, i) == string.sub(b, j - 1, j - 1) and
                string.sub(a, i - 1, i - 1) == string.sub(b, j, j)
            then
                d[i][j] = math.min(d[i][j], d[i - 2][j - 2] + 1)
            end
        end
    end

    return d[#a][#b]
end

-- the call a word (or two joined) is nearly: its written form, how many words it took; nil when none is near enough
function C.nearCall(first, second)
    local best, bestUsed, bestD = nil, 0, 99
    local tries = { { first, 1 } }
    if second ~= nil then
        table.insert(tries, 1, { string.format('%s%s', first, second), 2 })
    end

    for _, try in ipairs(tries) do
        local word, used = try[1], try[2]
        if
            #word >= 5 and
            not C.NEAR_TALK[word] and
            not (used == 2 and C.NEAR_TALK[first])
        then
            local limit = #word >= 8 and 2 or 1
            for key, call in pairs(C.NEAR_WORDS) do
                -- (two words joined are compared with the two-word calls only: "layout ok" is no typo of "layout")
                local twoWords = string.find(call, ' ', 1, true) ~= nil
                local d = (used == 1 or twoWords) and nearDistance(word, key) or 99
                -- (0: the word itself, used in talk: 'follow the leader'. Not a typo)
                if d >= 1 and d <= limit and d < bestD and math.abs(#word - #key) <= limit then
                    best, bestUsed, bestD = call, used, d
                end
            end
        end
    end

    return best, bestUsed, bestD
end

-- -> true when the line was answered here (it is then taken: the squad chat stays quiet)
function C.nearMiss(player, text)
    if not xi.v2.party.alliancesOn() then
        return false
    end

    local first = tostring(text or ''):match('^%s*(.)')
    local toks = W.tokens(text)
    if first == '!' or first == '/' then
        return false
    end

    local all = A.all(player) or {}
    if #all == 0 then
        return false
    end

    -- Reraise and "get up" named in a line that is no call: the facts, never a claim
    local asks = false
    for n, tok in ipairs(toks) do
        asks = asks or tok == 'reraise' or tok == 'getup' or (tok == 'get' and toks[n + 1] == 'up')
    end

    if asks and #toks <= 8 then
        local on, down = {}, {}
        for _, member in ipairs(all) do
            if member:isDead() then
                down[#down + 1] = member:getName()
            elseif member:hasStatusEffect(xi.effect.RERAISE) then
                on[#on + 1] = member:getName()
            end
        end

        local squadUp = type(xi.bots.squadGetUp) == 'function' and xi.bots.GETUP_WORDS[xi.bots.squadGetUp(player)] or nil
        A.answer(player, all, string.format('not a call. Reraise on: %s%s%s. To bring the fallen up: /p get up. Nothing was done.',
            #on > 0 and A.nameList(on) or 'nobody',
            #down > 0 and string.format('; down: %s', A.nameList(down)) or '', squadUp and string.format('; getting up: %s', squadUp) or ''))
        return true
    end

    local from = 1
    while POLITE[toks[from]] do
        from = from + 1
    end

    local last = #toks
    while last > from and POLITE[toks[last]] do
        toks[last], last = nil, last - 1
    end

    if #toks < from or #toks - from + 1 > C.NEAR_MAX then
        return false
    end

    local okW, who, at = pcall(readWho, player, toks, from, all, true)
    at = (okW and who ~= nil and at) or from
    if toks[at] == nil then
        return false
    end

    local call, used = C.nearCall(toks[at], toks[at + 1])
    local exact = false
    -- a two-word call in a form it does not have, in a short line ("tank swap me please"; "sleep adds are annoying" is talk)
    local joined = string.format('%s%s', toks[at], toks[at + 1] or '')
    local pair = toks[at + 1] ~= nil and CALL_PAIR[string.format('%s_%s', toks[at], toks[at + 1])] or nil
    if
        call == nil and
        pair ~= nil and
        C.NEAR_WORDS[joined] ~= nil and
        #toks - at + 1 <= 3
    then
        call, used, exact = C.NEAR_WORDS[joined], 2, true
    end

    if call == nil then
        return false
    end

    local words = {}
    for n = from, at - 1 do
        words[#words + 1] = toks[n]
    end

    words[#words + 1] = call
    for n = at + used, #toks do
        words[#words + 1] = toks[n]
    end

    local usage = USAGE[CALL_PAIR[string.gsub(call, ' ', '_')] or call]
    if exact then
        A.answer(player, all, string.format('not a call: %s is %s. Nothing was done.', call, usage or call))
    else
        A.answer(player, all, string.format('not a call: did you mean "%s"? Nothing was done.', table.concat(words, ' ')))
    end

    return true
end

-- C.scope is set only while one line is read: it is cleared on every way out, an error too (a member list left
-- standing would be used for every later line). bots.lua's handler asks again while a line of ours runs: not ours twice
function C.line(player, text, silent, front)
    if C.scope ~= nil then
        return false
    end

    -- (2026-12-16, the owner) a line the player gives, not one a tactic's list or the Defaults make: the members it changes
    -- (C.capture) for an order by hand (C.handOrder)
    local hand = C.capture == nil and C.inTactic == nil and C.making == nil and plansOn(player)
    local failed = C.failed
    if hand then
        C.capture, C.failed = { keyed = {}, duty = {} }, nil
    end

    local ok, took = pcall(partyLine, player, text, silent, front)
    local scoped = C.scope ~= nil
    C.scope = nil
    local caught, refused = C.capture, C.failed ~= nil
    if hand then
        C.capture, C.failed = nil, failed
    end

    if not ok then
        print(string.format('[alliance] party line: %s', tostring(took)))
        return scoped -- (it was ours when the old words were on their way: they are not read a second time, for everyone)
    end

    if hand and took and not refused then
        local okH, why = pcall(C.handOrder, player, text, caught)
        if not okH then
            print(string.format('[alliance] an order by hand: %s', tostring(why)))
        end
    end

    return took
end

-- (bots.lua xi.bots.lineParty) who the line being read reaches ('act'), and whom it can name ('on'). nil: no line of ours
function C.party(_, what)
    local scope = C.scope
    if scope == nil then
        return nil
    elseif what == 'act' then
        return scope.members
    end

    return scope.on
end

-- (custom/v2/requests.lua) may this caster take this part of a request? In a request for the whole alliance a party
-- with a caster of its own for that spell is left to it
function C.serves(bot, unit)
    local home = C.scope ~= nil and C.scope.home or nil
    if home == nil or unit.target == nil then
        return true
    end

    local party = partyKey(unit.target)
    return partyKey(bot) == party or not home[string.format('%s:%d', unit.key, party)]
end

-----------------------------------
-- A party's own value for a whole-squad setting (!squad engage first pt2; design 5.6, layer 3). bots.lua asks for each
-- bot: nil = the leader's own setting, as before. Kept in the record and, to go with a saved plan, in the plan's defaults
-----------------------------------
C.VALUES =
{
    engage = { first = 1, on = 1, normal = 2, off = 2 },   -- (as the char var TrustEngageType)
    defend = { on = 1, off = 0 },                          -- (SQUAD_FIGHT_ON)
    follow = { normal = 0, close = 1, near = 1, far = 2, loose = 2 }, -- (SQUAD_FOLLOW)
}

function C.value(bot, leader, key)
    local c = A.record(leader)
    if c == nil or not c.formed then
        return nil
    end

    local party = A.partyOf(bot)
    local own = c.party ~= nil and c.party[party] or nil
    if own ~= nil and own[key] ~= nil then
        return own[key]
    end

    local defaults = c.plan ~= nil and c.plan.defaults ~= nil and c.plan.defaults[party] or nil
    return defaults ~= nil and defaults[key] or nil
end

-----------------------------------
-- !squad role | status | watchlist, and !squad engage | defend | follow <value> <party> (squad.lua hands every
-- !squad line over first). -> true when it was one of these
-----------------------------------

-- a squadmate's character, by the name of the squadmate or of the character (alliance_form.lua F.find: name is the
-- character's, alt the squadmate's, both lower case), or nil
local function recruit(player, word)
    local form = type(A.form) == 'table' and type(A.form.find) == 'function' and A.form or nil
    if form == nil then
        return nil
    end

    local okF, found = pcall(form.find, player, word)
    return okF and type(found) == 'table' and found.kind == 'recruit' and found or nil
end

-- a member by its name or its slot number. -> the name of its character, lower case (what a role, a call and the
-- line-up match), and the name the player knows it by; or nil. The two differ for a squadmate whose character has a name
-- of its own (after !squad rename)
local function memberName(player, word)
    word = string.lower(tostring(word or ''))
    local slot = A.number(word)
    for _, mate in ipairs(slot ~= nil and type(GetSquad) == 'function' and GetSquad(player:getID()) or {}) do
        if mate.slot == slot then
            word, slot = string.lower(tostring(mate.name)), nil
        end
    end

    if slot ~= nil or not word:match('^%a[%w]*$') then
        return nil
    end

    -- (fix 8) the second name is shown to the player: as the game writes it, never the lower-case key
    local found = recruit(player, word)
    if found ~= nil then
        return found.name, A.shownName(player, found.name)
    end

    for _, member in ipairs(A.all(player) or {}) do
        if lowerName(member) == word then
            return word, member:getName()
        end
    end

    for _, mate in ipairs(type(GetSquad) == 'function' and GetSquad(player:getID()) or {}) do
        if string.lower(tostring(mate.name)) == word then
            return word, tostring(mate.name)
        end
    end

    local c = A.record(player)
    for _, names in pairs(c ~= nil and c.plan.lineup or {}) do
        for _, name in ipairs(names) do
            if name == word then
                return word, A.shownName(player, word)
            end
        end
    end

    return nil
end

-- the names of a list as the player knows them (a squadmate's own name for its character's)
local function knownNames(player, names)
    local out = {}
    for n, name in ipairs(names) do
        out[n] = A.shownName(player, name)
    end

    return out
end

-- a monster's move or spell by its id, as a watchlist holds it: lower case, with spaces
local function moveName(enum, id)
    for name, value in pairs(enum or {}) do
        if value == id then
            return (string.lower(name):gsub('_', ' '))
        end
    end

    return nil
end

-- one role for "!squad role": the members the player named, in turn order; with nobody named, the members that have it
-- by their job, their spells or their Gambits party role, marked "(by job)"
local function roleLine(player, role)
    local names, derived = A.roleNames(player, role) or {}, ''
    if #names == 0 then
        for _, member in ipairs(A.role(player, role) or {}) do
            names[#names + 1] = lowerName(member)
        end

        derived = #names > 0 and ' (by job)' or ''
    end

    return string.format('%s: %s%s', role, #names > 0 and join(knownNames(player, names), ', ') or '-', derived)
end

local COMMAND = {}

COMMAND.role = function(player, args, say)
    local role = ROLE_WORD[args[1] or '']
    if #args == 0 then
        for _, name in ipairs(C.ROLES) do
            -- (fix 6) a role nothing acts on yet is not listed
            if not A.STORED_ONLY[name] then
                say(player, roleLine(player, name))
            end
        end

        say(player, '(by job): read from jobs and spells. !squad role <role> <names in turn order> names them yourself  |  !squad role <role> off')
        -- (fix 4, co-op) in another player's alliance the roles are read among her own members: each player has a main tank
        local host = type(A.hostName) == 'function' and A.hostName(player) or nil
        if host ~= nil then
            say(player, string.format('In %s\'s alliance these are your own members\' roles; %s\'s members have theirs: two main tanks, one each.', host, host))
        end

        return
    elseif role == nil then
        -- (the old "!squad role <slot> <tank | healer ...>" set a mate's Squad Role, which is gone)
        if A.number(args[1]) ~= nil or args[1] == 'me' then
            say(player, 'What a member does is its Rule Set now (Gambits). !squad role names who holds a role, in turn order:')
            say(player, '!squad role tanks Oriel Koten (the first is the main tank), !squad role healers Mira.')
        end

        say(player, string.format('!squad role <role> <names> | <role> off. Roles: %s', join(A.SHOWN_ROLES, ' ')))
        return
    elseif args[2] == nil then
        say(player, roleLine(player, role))
        return
    end

    -- (2026-12-16, glue, plans1) the menu's turn orders: the changed lines and alok|turn|1 (alliance_plans.lua plans.sayTurns),
    -- a refusal alno|turn|<role>|-|<why>
    local plans = rawget(A, 'plans')
    local menu = plansOn(player) and type(plans) == 'table' and type(plans.sayTurns) == 'function'
    if args[2] == 'off' and args[3] == nil then
        A.clearRole(player, role)
        say(player, string.format('Nobody is named now. %s', roleLine(player, role)))
        if menu then
            plans.sayTurns(player)
        end

        return
    end

    local names, seen = {}, {}
    for n = 2, #args do
        local name = memberName(player, args[n])
        if name == nil then
            local why = string.format('Who is %s? Give the name of a member, or the slot number of a squadmate.', args[n])
            if menu then
                plans.no(player, 'turn', role, '-', why)
            else
                say(player, why)
            end

            return
        elseif not seen[name] then
            seen[name], names[#names + 1] = true, name
        end
    end

    A.setRole(player, role, names)
    if A.STORED_ONLY[role] then
        -- (fix 6) kept in the plan for later: nothing acts on it yet
        say(player, string.format('%s: %s. Stored for later: nothing uses this role yet.', role, join(knownNames(player, names), ', ')))
        if menu then
            plans.sayTurns(player)
        end

        return
    end

    say(player, string.format('%s: %s%s', role, join(knownNames(player, names), ', '), role == 'tanks' and ' (the first is the main tank)' or ''))
    -- (fix 10, the owner) a role makes nobody sleep, Stun or Raise: a named member out without a row for it is told of
    for _, line in ipairs(A.noRuleLines(player, role)) do
        say(player, line)
    end

    if menu then
        plans.sayTurns(player)
    end
end

-- (2026-12-15) !squad record on [full] | off | status: the session record (alliance_record.lua)
COMMAND.record = function(player, args, say)
    local record = rawget(xi, 'record')
    if record == nil or type(record.command) ~= 'function' then
        say(player, 'The session record is not loaded on this server.')
        return
    end

    record.command(player, args, say)
end

COMMAND.status = function(player, args, say)
    local who = nil
    if args[1] ~= nil then
        local party = A.partyWord(player, args[1])
        local name = party == nil and memberName(player, args[1]) or nil
        if party == nil and name == nil then
            say(player, '!squad status | !squad status pt2 | !squad status <name>')
            return
        end

        who = { party ~= nil and { party = party } or { name = name } }
    end

    local lines = A.status(player, who) or {}
    for _, line in ipairs(lines) do
        say(player, line)
    end

    if #lines == 0 then
        say(player, 'No members are out.')
    end
end

-- (2026-12-14, the owner: tools for the player) the careful setting is gone; a hate condition on the rule does it now. An older
-- Squads menu still sends this: it is answered, and nothing else happens
COMMAND.careful = function(player, args, say)
    say(player, 'Careful is gone. In Gambits, put a hate condition on the rule instead (My hate below).')
end

-- (2026-12-15, the owner) !squad getup: Getting up, when a fallen member takes a Raise or its own Reraise (bots.lua
-- xi.bots.getUpMode). "!squad getup safe | call | now | default" for the squad (default: not chosen, when safe in an alliance
-- and at once in a plain party), "!squad getup <name> safe | call | now | squad" for one member, "!squad getup" lists them.
-- The Squads menu sends these same lines. Replaces "!squad reraise <name> hold | now".
C.GETUP_HELP = {
    safe = 'when safe: once no monster fights your party or alliance within %d yalms of it',
    call = 'on my call: it stays down until "/p get up" (all, a party, a role or its name)',
    now = 'at once',
}
function C.getUpText(mode)
    return string.format(C.GETUP_HELP[mode], xi.bots.GETUP_SAFE_RADIUS)
end

-- the squad's Getting up in force, and whether that is the player's choice or the default by situation
function C.squadGetUpText(player)
    local mode = xi.bots.squadGetUp(player)
    if xi.bots.squadGetUpChosen(player) then
        return C.getUpText(mode)
    elseif mode == 'safe' then
        return string.format('%s (the default in an alliance; at once in a plain party)', C.getUpText(mode))
    end

    return string.format('%s (the default in a plain party; when safe in an alliance)', C.getUpText(mode))
end

COMMAND.getup = function(player, args, say)
    local usage = '!squad getup safe | call | now | default   (your squad)   !squad getup <name> safe | call | now | squad'
    local values = { default = 0, call = 1, now = 2, safe = 3 }
    local word = string.lower(tostring(args[1] or ''))
    local members = rawget(xi.alliance, 'memberSettings')
    local plans = rawget(A, 'plans')
    -- (2026-12-16, glue) with plans a member's exception is kept on the player under its settings id ([Ally]GetUp_<id>), and
    -- the squad's choice is the Defaults row "After a Raise"
    local planned = plansOn(player) and type(members) == 'table' and type(members.find) == 'function' and type(plans) == 'table' and
        type(plans.setRow) == 'function'
    if #args == 0 then
        if planned then
            local row = plans.working(player).defaultCalls[plans.baseAt('getup') or 5]
            local mode = string.match(tostring(row), '^getup (%a+)$')
            say(player, string.format('After a Raise (the plan\'s Defaults): %s.', C.getUpText(xi.bots.GETUP_WORDS[mode] ~= nil and mode or 'now')))
        else
            say(player, string.format('Getting up, your squad: %s. "/p get up" always brings them up.', C.squadGetUpText(player)))
        end

        local own = {}
        for _, member in ipairs(A.all(player) or {}) do
            local mode = xi.bots.ownGetUp(member)
            if planned then
                local okR, id = pcall(members.settingsId, player, member)
                mode = okR and xi.bots.GETUP_OWN[player:getCharVar(string.format(members.GETUP, id))] or nil
            end

            if mode ~= nil then
                own[#own + 1] = string.format('%s %s', member:getName(), xi.bots.GETUP_WORDS[mode])
            end
        end

        say(player, string.format('Exceptions: %s', #own > 0 and join(own, ', ') or 'none'))
        say(player, usage)
        return
    elseif values[word] ~= nil and args[2] == nil and planned then
        -- ("default": a new plan's row, at once)
        plans.setRow(player, '', 'getup', string.format('getup %s', word == 'default' and 'now' or word))
        return
    elseif values[word] ~= nil and args[2] == nil then
        player:setCharVar(xi.bots.GETUP_VAR, values[word])
        say(player, string.format('Getting up, your squad: %s. "/p get up" always brings them up.', C.squadGetUpText(player)))
        return
    end

    local name, known = memberName(player, args[1])
    local choice = string.lower(tostring(args[2] or ''))
    local own = ({ squad = 0, call = 1, now = 2, safe = 3 })[choice]
    -- (2026-12-16, the plan menu) with plans the exception is kept on the player under the member's settings id
    -- ([Ally]GetUp_<id>, bots.lua getUpMode reads it), so a member at home or another player's bot keeps its own character
    -- as it is, and the plan in use keeps it (alliance_members.lua)
    if
        type(xi.squad.plansOn) == 'function' and
        xi.squad.plansOn(player) and
        type(members) == 'table' and
        type(members.find) == 'function'
    then
        local rec, why = members.find(player, args[1])
        if own == nil or args[3] ~= nil then
            say(player, usage)
        elseif rec == nil or rec.kind == 'y' then
            say(player, rec == nil and tostring(why) or usage)
        else
            player:setCharVar(string.format(members.GETUP, rec.id), own)
            local text = own == 0 and string.format('as your squad does: %s', C.squadGetUpText(player)) or C.getUpText(xi.bots.GETUP_OWN[own])
            say(player, string.format('%s gets up %s.', rec.shown, text))
            members.changed(player, rec, 'getup')
        end

        return
    end

    local found = nil
    for _, member in ipairs(A.all(player) or {}) do
        if lowerName(member) == name then
            found = member
        end
    end

    if name == nil or own == nil or args[3] ~= nil then
        say(player, usage)
        return
    elseif found == nil then
        say(player, string.format('%s is not out: call it first.', known or args[1]))
        return
    end

    found:setCharVar(xi.bots.RERAISE_HOLD_VAR, own)
    local shown = found:getName()
    if own == 0 then
        say(player, string.format('%s gets up as your squad does: %s.', shown, C.squadGetUpText(player)))
    else
        say(player, string.format('%s gets up %s.', shown, C.getUpText(xi.bots.GETUP_OWN[own])))
    end
end

COMMAND.watchlist = function(player, args, say)
    local plan = A.plan(player)
    plan.watchlists = plan.watchlists or {}
    local lists = plan.watchlists
    if #args == 0 then
        local names = {}
        for name in pairs(lists) do
            names[#names + 1] = name
        end

        table.sort(names)
        for _, name in ipairs(names) do
            say(player, string.format('%s: %s', name, #lists[name] > 0 and join(lists[name], ', ') or '-'))
        end

        say(player, '!squad watchlist <list> add <move or spell> | add last  |  <list> remove <name>  |  delete <list>')
        return
    end

    local list, action = args[1], args[2]
    if list == 'delete' and args[2] ~= nil and args[3] == nil then
        if lists[args[2]] == nil then
            say(player, string.format('There is no watchlist %s.', args[2]))
            return
        end

        lists[args[2]] = nil
        A.touch(player)
        A.fire('watchlist', player, nil, args[2])
        say(player, string.format('Watchlist %s deleted.', args[2]))
        return
    elseif action == nil then
        local names = lists[list] or {}
        say(player, string.format('%s: %s', list, #names > 0 and join(names, ', ') or '-'))
        return
    elseif (action ~= 'add' and action ~= 'remove') or args[3] == nil then
        say(player, '!squad watchlist <list> add <move or spell> | add last  |  <list> remove <name>  |  delete <list>')
        return
    end

    local entry = join(args, ' ', 3):gsub('_', ' ')
    if action == 'add' and entry == 'last' then
        -- the last move or spell what you target started
        local okT, target = pcall(player.getCursorTarget, player)
        target = okT and target ~= nil and target:getObjType() == xi.objType.MOB and target or nil
        local seen = target ~= nil and C.seen[target:getID()] or nil
        if target == nil then
            say(player, 'Target the monster first: "add last" takes the last move or spell it started.')
            return
        elseif seen == nil then
            C.watch(target)
            say(player, string.format('Nothing seen from %s yet. It is watched from now on: use "add last" after its next move or spell.',
                monsterName(target)))
            return
        end

        entry = seen.skill ~= nil and moveName(xi.mobSkill, seen.skill) or moveName(xi.magic.spell, seen.spell)
        if entry == nil then
            say(player, string.format('The last thing %s started has no name here; add it by its name.', monsterName(target)))
            return
        end
    end

    if action == 'add' and lists[list] == nil then
        local why = A.nameProblem(player, list, 'watchlist')
        if why ~= nil then
            say(player, string.format('A watchlist cannot be called %s: %s.', list, why))
            return
        end

        lists[list] = {}
    elseif lists[list] == nil then
        say(player, string.format('There is no watchlist %s.', list))
        return
    end

    local at = nil
    for n, name in ipairs(lists[list]) do
        at = name == entry and n or at
    end

    if action == 'add' and at == nil then
        table.insert(lists[list], entry)
    elseif action == 'remove' and at ~= nil then
        table.remove(lists[list], at)
    elseif action == 'remove' then
        say(player, string.format('%s is not on %s.', entry, list))
        return
    end

    A.touch(player)
    A.fire('watchlist', player, nil, list)
    local key = entry:upper():gsub(' ', '_')
    local known = (xi.mobSkill or {})[key] ~= nil or (xi.magic.spell or {})[key] ~= nil
    say(player, string.format('%s: %s%s', list, #lists[list] > 0 and join(lists[list], ', ') or '-',
        action == 'add' and not known and string.format('   (no monster move or spell is called "%s": check the spelling)', entry) or ''))
end

-- "!squad engage first pt2": that party's own value; "default" gives it back to the alliance's
COMMAND.value = function(player, args, say, action)
    local key = action == 'fighton' and 'defend' or action
    local party = A.partyWord(player, args[2] or '')
    local value = C.VALUES[key][args[1] or '']
    if args[3] ~= nil or (value == nil and args[1] ~= 'default') then
        say(player, string.format('!squad %s <value | default> <party>, with a value of !squad %s', key, key))
        return
    elseif not A.formed(player) then
        say(player, string.format('No alliance is formed: !squad %s %s sets it for your party.', key, args[1]))
        return
    end

    local c, plan = A.ensure(player), A.plan(player)
    c.party = c.party or {}
    c.party[party] = c.party[party] or {}
    c.party[party][key] = value
    plan.defaults = plan.defaults or {}
    plan.defaults[party] = plan.defaults[party] or {}
    plan.defaults[party][key] = value
    A.touch(player)
    if value == nil then
        say(player, string.format('%s: %s as the rest of the alliance.', A.partyName(player, party), key))
    else
        say(player, string.format('%s: %s %s. The other parties keep theirs.', A.partyName(player, party), key, args[1]))
    end
end

-- (2026-12-16) the release's words for the settings that are rows of the plan's Defaults with plans: the call of the row
C.ROW_WORDS =
{
    engage   = { kind = 'join', first = 'join defend', on = 'join defend', ['1'] = 'join defend', normal = 'join defend', off = 'join defend', ['0'] = 'join defend' },
    defend   = { kind = 'join', on = 'join defend', ['1'] = 'join defend', off = 'join me', ['0'] = 'join me' },
    fighton  = { kind = 'join', on = 'join defend', ['1'] = 'join defend', off = 'join me', ['0'] = 'join me' },
    follow   = { kind = 'place', normal = 'follow normal', close = 'follow close', near = 'follow close', far = 'follow far', loose = 'follow far' },
    idlerest = { kind = 'rest', on = 'rest 100', off = 'rest off' },
}

function C.command(player, action, args, say)
    action = string.lower(tostring(action or ''))
    local run = action ~= 'value' and COMMAND[action] or nil
    -- (2026-12-16, plans: one concept, one place) the squad's settings that are rows of the plan's Defaults now are row
    -- edits, for everyone or for the party named (alliance_plans.lua plans.setRow): !squad engage first | normal, defend |
    -- fighton on | off, follow normal | close | far, idlerest on | off [pt<n>]; "default" with a party drops its row. A word
    -- with no such value answers as the release does
    local value = string.lower(tostring(args[1] or ''))
    local call = (C.ROW_WORDS[action] or {})[value]
    local party = A.partyWord(player, string.lower(tostring(args[2] or '')))
    local plans = rawget(A, 'plans')
    if
        (call ~= nil or (value == 'default' and party ~= nil and C.ROW_WORDS[action] ~= nil)) and
        args[3] == nil and
        (args[2] == nil or party ~= nil) and
        plansOn(player) and
        type(plans) == 'table' and
        type(plans.setRow) == 'function'
    then
        local kind = C.ROW_WORDS[action].kind
        -- (2026-12-17) "defend on | off" moves between "with me, or if attacked" and "with me only": not those that wait for an order
        local whose = party ~= nil and string.format('pt%d', party) or ''
        local now = nil
        for _, row in ipairs(A.plan(player).defaultCalls or {}) do
            local okR, _, rowKind, _, who, said = pcall(C.rowKey, row)
            if okR and rowKind == 'join' and (who == whose or (who == '' and now == nil)) then
                now = said
            end
        end

        if (action == 'defend' or action == 'fighton') and call ~= nil and now == 'join order' then
            say(player, 'They fight only on your order (the row Join fights). "With me, or if attacked" lets them defend the party: /p join defend, or change the row in Plan > Defaults.')
            return true
        end

        plans.setRow(player, party ~= nil and string.format('pt%d', party) or '', kind, call)
        return true
    end

    if
        action == 'engage' or
        action == 'defend' or
        action == 'fighton' or
        action == 'follow'
    then
        -- (only with a party named: without one it is the setting for all, as before)
        run = A.partyWord(player, string.lower(tostring(args[2] or ''))) ~= nil and COMMAND.value or nil
    end

    if run == nil then
        return false
    end

    local words = {}
    for _, word in ipairs(args) do
        words[#words + 1] = string.lower(tostring(word))
    end

    run(player, words, say, action)
    return true
end

-- every !squad command that takes a squadmate's slot takes its name too: the name is handed on as its slot number.
-- -> the words after the action, as squad.lua reads them
C.BY_SLOT = set('job sub levels look size rename delete lore equip unequip gear gearlock weapon lockstyle autoattack range restfight position dismiss call ruleset')

function C.slotWords(player, action, first, ...)
    local name = string.lower(tostring(first or ''))
    if
        C.BY_SLOT[string.lower(tostring(action or ''))] and
        A.number(name) == nil and
        name ~= ''
    then
        for _, mate in ipairs(type(GetSquad) == 'function' and GetSquad(player:getID()) or {}) do
            if string.lower(tostring(mate.name)) == name then
                return tostring(mate.slot), ...
            end
        end
    end

    return first, ...
end

-----------------------------------
-- The words, for !help raid and !squad words
-----------------------------------
-- (2026-12-14) two pages: "!help raid" is what a fight is led with (a dozen short lines), "!help raid more" the rest
C.HELP =
{
    '!squad alliance form  calls exactly your line-up and forms  |  !squad alliance  the line-up and who can come  |  breakup',
    'Line up: !squad alliance add <name> pt2 | move <name> pt3 | kick <name> | clear  |  fill  all by job, nobody is called',
    'In front of a call: nothing (everyone) | pt1 pt2 pt3 | a job (whm) | a name.  /p pt2 hold, /p whm follow',
    '/p hold | hold melee | hold magic  stop that damage, keep hate and cures  |  /p go  ends the hold',
    '/p tank swap  the next tank takes over  |  /p <name> tank  that member does  |  /p get up  the fallen stand up now (!squad getup)',
    '/p keep asleep <t>  the sleepers keep that one asleep, no other add  |  /p keep asleep off  (sleeping adds is the Gambits rules\' work)',
    '/p kill <t>  primary target: everyone fights it first, the others are adds  |  /p kill off  |  /p attack  also makes it primary',
    '/p 2hr  one two-hour  |  /p blm 2hr  |  /p all 2hr  |  /p hold 2hr  keep them back  |  /p readycheck  who is ready',
    '/p stay  Position here: a mark where you stand (A, B ...), they go there  |  /p to <mark>  |  /p to marks  each party to its mark  |  /p follow',
    '/p assist off  they wait for your attack order  |  /p assist on  they join fights near them (the default)',
    '/p reset  ends holds, attacks, primary target  |  /p reset tactics  |  /p reset all  also positions, tactics, tank swap: all follow',
    '!squad status  what is in force  |  !squad role  who tanks, sleeps and stuns  |  more: !help raid more',
}

C.HELP_MORE =
{
    'More words in front of a call: all | a role (tanks healers melee mages ranged stunners sleepers raisers) | pt3 healers | pt2 and pt3',
    '/p away <yalms> | spread <yalms> | side | front  where they stand in fights  |  /p stack  gather on the tank  |  bring to <mark>  |  <call> off',
    '/p support pt1  healers serve that party first  |  /p mb thunder  bursts in one element',
    '/p tactic <name> | tactic <name> off | tactic  its rules, its calls  |  !squad plan tactic <name> on add <call> | off add <call> | show',
    '/p kill <t> next | last | 2  |  /p kill  the order  |  /p <name> keep asleep <t>  |  /p <name> release yes  a fallen member goes home',
    '/p release all yes  every fallen member goes home and comes back to you  (you release from a wipe: they come with you)',
    '!p <call>  the same call, shown to nobody  |  /p <call> off  ends that call  |  /p hold 2hr off',
    '!squad role tanks <names in turn order> | role <role> off   roles are read from jobs and spells until you name them',
    '!squad mark <name>  a named mark  |  !squad mark rename a pillar  |  !squad mark delete <name>  |  !squad route <name> <mark> <mark>',
    '!squad watchlist <list> add <move> | add last | remove <move>',
    '!squad plan  the whole setup (changes autosave) | load <name> | save <name> (Save as) | check  |  !squad engage first pt2',
    '!squad alliance name pt2 <name>  |  !squad alliance fill pt3 <preset>  |  /tell <bot> join pt2',
}

C.WORDS =
{
    'Raid calls (one party or an alliance): "hold", "hold melee", "hold magic", "go", "tank swap", "keep asleep <t>", "kill <t>", "2hr",',
    '"readycheck", "to <mark>", "reset". Party, job or name first: "pt2 hold", "whm follow", "Koten tank". !help raid has one line for each,',
    '!help raid more the rest.',
}

for _, line in ipairs(C.WORDS) do
    local known = false
    for _, have in ipairs(W.LIST) do
        known = known or have == line
    end

    if not known then
        table.insert(W.LIST, line)
    end
end

-- (the names a player may not give a party, a mark, a tactic ...)
local reserved = {}
for _, words in ipairs({ CALL_WORD, HOLDS, set('keep asleep sleep adds ready check move yes default') }) do
    for word in pairs(words) do
        reserved[#reserved + 1] = word
    end
end

A.reserve(reserved, 'a call')
A.reserve('pt', 'a word for who is called')

-- how these calls read in !squad status
A.describe = A.describe or {}
A.describe.hold = function(value)
    if value.melee and value.magic then
        return 'holding'
    end

    return value.melee and 'holding melee' or 'holding magic'
end

A.describe.hold2hr = function()
    return 'holding 2hr'
end

A.describe.keepasleep = function(value)
    return 'keeping one asleep'
end

A.describe.assist = function(value)
    return string.format('auto-assist %s', tostring(value))
end

-- (2026-12-16, plans) the kinds of the plan's Defaults
A.describe.engagedist = function(value)
    return string.format('going %d yalms to fight at most', tonumber(value) or 0)
end

A.describe.engage = function(value)
    return value == 2 and 'joins after your first hit' or 'joins when you engage'
end

A.describe.followdist = function(value)
    return string.format('follows %s', ({ [0] = 'normal', 'close', 'far' })[value] or 'normal')
end

-- (2026-12-16, item 7) the member settings a call holds
A.describe.pos = function(value)
    local words = { [0] = 'normal', 'behind', 'ta', 'withyou', 'tank', 'front', 'side', 'any' }
    return string.format('position %s', words[value] or tostring(value))
end

A.describe.tankpos = function(value)
    return value == 'front' and 'the tank holds it where the fight is' or string.format('the tank holds it at %s', tostring(value))
end

A.describe.meleepos = function(value)
    return string.format('up close: %s', C.DIRECTION_SAID[value] or tostring(value))
end

A.describe.rangedpos = function(value)
    return string.format('standing back: %s', C.DIRECTION_SAID[value] or tostring(value))
end

A.describe.spacing = function(value)
    return value == 0 and 'standing back: close together' or string.format('standing back: %s yalms apart', tostring(value))
end

A.describe.range = function(value)
    local words = { [0] = 'auto', 'melee', 'mid', 'far', 'close', 'near', 'long' }
    return string.format('range %s', words[value] or tostring(value))
end

A.describe.autoattack = function(value)
    local words = { [0] = 'by job', 'melee', 'off', 'melee', 'ranged', 'off' }
    return string.format('attack %s', words[value] or tostring(value))
end

A.describe.restfight = function(value)
    return C.restWords(tonumber(value) or 0, 'restfight')
end

A.describe.defend = function(value)
    return string.format('defend %s', tostring(value))
end

A.describe.getup = function(value)
    return string.format('after a Raise: %s', xi.bots.GETUP_WORDS ~= nil and xi.bots.GETUP_WORDS[value] or tostring(value))
end

A.describe.weakness = function(value)
    return C.WEAKNESS[value] or tostring(value)
end

A.describe.raisewait = function(value)
    if tonumber(value) == 0 then
        return 'does not wait for a Raise, goes to its Home Point at once'
    end

    return string.format('waits %d minute%s for a Raise, then goes to its Home Point', tonumber(value) or 0, value == 1 and '' or 's')
end

A.describe.rest = function(value)
    return C.restWords(tonumber(value) or 0, 'rest')
end

A.describe.support = function(value)
    return string.format('supporting pt%d', value)
end

A.describe.mb = function(value)
    for name, element in pairs(xi.element) do
        if element == value then
            return string.format('bursting %s only', string.lower(name))
        end
    end

    return 'bursting one element'
end

-- bots_live_jobtalk.lua reads party chat in front of bots.lua's handler, and takes a line with a job word in it for job
-- talk ("whm go", "blm 2hr please"). A raid line is read before it; everything else goes on as before, and comes back to
-- C.line through bots.lua's own handler
if type(xi.bots.partyOrder) == 'function' then
    if xi.bots.partyOrder ~= C.front then
        C.behind = xi.bots.partyOrder
    end

    C.front = function(player, text, ...)
        if C.line(player, text, false, true) then
            return
        end

        return C.behind(player, text, ...)
    end

    xi.bots.partyOrder = C.front
end

-- !p <call>: the silent way
if xi.module ~= nil and xi.module.registerCommand ~= nil then
    xi.module.registerCommand('p', {
        cmdprops = { permission = 0, parameters = 'ssssssssssss' },
        onTrigger = function(player, ...)
            local words = {}
            for _, word in ipairs({ ... }) do
                words[#words + 1] = tostring(word)
            end

            if #words == 0 then
                player:printToPlayer('!p <call>: a party chat call that nobody else sees, e.g. !p pt2 hold. !help raid lists the calls.',
                    xi.msg.channel.SYSTEM_3)
                return
            end

            if #(A.all(player) or {}) == 0 then
                player:printToPlayer('!p: you lead no members here.', xi.msg.channel.SYSTEM_3)
            elseif not C.line(player, join(words, ' '), true) then
                player:printToPlayer(string.format('!p: "%s" is not a call. !help raid lists them.', join(words, ' ')), xi.msg.channel.SYSTEM_3)
            end
        end,
    })
end

-----------------------------------
-- (2026-12-16, plans1) The orders the menu offers (the Defaults' rows, a tactic's rows, the orders bar's "More orders"): one
-- entry each, with the call it makes ({v}: the value; "<marks>": the marks of this area, which the menu fills in). An entry with
-- no values is "on" as its call and "off" with " off" after it. Its kind is read from the call itself (C.rowKey, the rule one
-- row per who and kind), never written here: the menu greys a choice by it, and nothing keeps a copy. base: an order of one of
-- the eight rows every plan's Defaults hold (Follow me is four entries of the kind place).
-----------------------------------
C.ORDER_LIST =
{
    { id = 'follow', label = 'Follow me', call = 'follow {v}', values = 'normal,close,far', base = true },
    { id = 'here', label = 'Position here', call = 'stay', base = true, off = false },
    { id = 'tomarks', label = 'Back to marks', call = 'to marks', base = true, off = false },
    { id = 'tomark', label = 'Go to mark', call = 'to {v}', values = '<marks>', base = true },
    { id = 'join', label = 'Join fights', call = 'join {v}', values = 'defend,me,order', base = true },
    { id = 'engagedist', label = 'Engage distance', call = 'engagedist {v}', values = '5,10,15,20,25,30,40,50,60', base = true },
    { id = 'tankpos', label = 'Tank position', call = 'tankpos {v}', values = 'front,<marks>', base = true },
    { id = 'meleepos', label = 'Melee position', call = 'meleepos {v}', values = 'any,behind,side,front,ta,withyou,tank', base = true }, -- (the last three: a person, a role, a party),
    { id = 'rangedpos', label = 'Ranged position', call = 'rangedpos {v}', values = 'any,behind,side,front,ta,withyou,tank', base = true },
    { id = 'spacing', label = 'Ranged spacing', call = 'spacing {v}', values = '0,2,3,4,5,6,8,10,15', base = true },
    { id = 'raisewait', label = 'Wait for Raise', call = 'raisewait {v}', values = '0,1,3,5,10,30,60', base = true },
    { id = 'getup', label = 'After a Raise', call = 'getup {v}', values = 'safe,now,call', base = true },
    { id = 'weakness', label = 'Weakness', call = 'weakness {v}', values = 'rest,act', base = true },
    { id = 'rest', label = 'Rest between fights', call = 'rest {v}', values = 'off,10,20,30,40,50,60,70,80,90,100', base = true },
    { id = 'restfight', label = 'Rest in fights', call = 'restfight {v}', values = 'off,10,20,30,40,50,60,70,80,90,100', base = true },
    { id = 'hold', label = 'Hold', call = 'hold {v}', values = 'all,melee,magic,off' },
    -- (2026-12-16, item 7) a member's own settings while a tactic or an order says so (front and side: the entries below)
    { id = 'position', label = 'Position', call = 'position {v}', values = 'any,behind,side,front,ta,withyou,tank', row = false },
    { id = 'range', label = 'Range', call = 'range {v}', values = 'auto,melee,close,near,mid,long,far', row = false },
    { id = 'autoattack', label = 'Attack', call = 'autoattack {v}', values = 'auto,melee,ranged,off', row = false },
    { id = 'hold2hr', label = 'Hold two-hours', call = 'hold 2hr' },
    { id = 'standback', label = 'Stand back', call = 'stand back {v}', values = '10,15,20,off' },
    { id = 'stack', label = 'Gather on the tank', call = 'stack' },
    { id = 'bring', label = 'Bring the enemy to', call = 'bring to {v}', values = '<marks>', row = false },
    { id = 'support', label = 'Support a party', call = 'support {v}', values = 'pt1,pt2,pt3,off' },
    { id = 'mb', label = 'Burst element', call = 'mb {v}', values = 'fire,ice,wind,earth,thunder,water,light,dark,off' },
    { id = 'attack', label = 'Attack my target', call = 'attack' },
    { id = 'stop', label = 'Stop', call = 'stop' },
    { id = 'twohour', label = 'Two-hour now', call = '2hr' },
    { id = 'getupnow', label = 'Get up', call = 'get up' },
    { id = 'tankswap', label = 'Swap tank', call = 'tank swap' },
    { id = 'kill', label = 'Set primary target', call = 'kill it', off = false },
    -- (2026-12-16) the only add the sleep rules may take while it stands; ended by "keep asleep off"
    { id = 'keepasleep', label = 'Keep my target asleep', call = 'keep asleep it', off = false },
}

-- the call of one value of an entry ("<marks>": the name of a mark, here "camp"), and the value
function C.orderCall(entry, value)
    local v = value == '<marks>' and 'camp' or value
    return (string.gsub(entry.call, '{v}', v or '')), value
end

-- the list, with each entry's kind as C.rowKey reads its first call ('-' for what happens once). -> { { id, label, kind,
-- once, call, values, base } }
function C.catalogue()
    local out = {}
    for _, entry in ipairs(C.ORDER_LIST) do
        local first = string.match(entry.values or '', '^([^,]+)')
        local call = C.orderCall(entry, first)
        local okR, _, kind = pcall(C.rowKey, call, true)
        kind = okR and kind or 'once'
        -- (2026-12-16, review) off: an entry with no values whose call takes " off" (side off); not "stay off",
        -- "to marks off", "kill it off" (entry.off = false) or what happens once. row: it may be a row of the Defaults
        -- (2026-12-16, item 8) who: the who it takes in front (C.WHO_FORMS: all, member, none)
        local _, _, _, _, _, _, name = pcall(C.rowKey, call, true)
        out[#out + 1] = { id = entry.id, label = entry.label, kind = kind == 'once' and '-' or kind, once = kind == 'once',
            call = entry.call, values = entry.values or '-', base = entry.base == true,
            off = entry.values == nil and kind ~= 'once' and entry.off ~= false, row = entry.row ~= false and C.DEFAULT_KINDS[kind] == true,
            who = C.WHO_FORMS[name or ''] or 'all' }
    end

    return out
end

-- which entry and value a row or a call is (the who in front left out): the first whose call says the same (C.rowKey's
-- spelling). -> id, value ('-' for an entry without values), or nil
function C.orderOf(text)
    local okR, _, _, _, _, said = pcall(C.rowKey, text, true)
    if not okR or said == nil then
        return nil
    elseif said == 'follow' then
        return 'follow', 'normal' -- (at your own distance, !squad follow: normal unless you chose another)
    elseif string.match(said, '^rest %d+$') or string.match(said, '^restfight %d+$') or string.match(said, '^raisewait %d+$') or
        string.match(said, '^engagedist %d+$') or string.match(said, '^spacing %d+$')
    then
        return string.match(said, '^(%a+) (%d+)$') -- (any whole number the row takes, not only the listed ones)
    end

    for _, entry in ipairs(C.ORDER_LIST) do
        if entry.values == nil and said == entry.call then
            return entry.id, 'on'
        elseif entry.values == nil and said == string.format('%s off', entry.call) then
            return entry.id, 'off'
        end

        for value in string.gmatch(entry.values or '', '[^,]+') do
            local call, shown = C.orderCall(entry, value)
            local okV, _, _, _, _, valueSaid = pcall(C.rowKey, call, true)
            local mark = value == '<marks>' and string.match(said, string.format('^%s$', (string.gsub(entry.call, '{v}', '(%%S+)')))) or nil
            if mark ~= nil and mark ~= 'marks' then
                return entry.id, mark
            elseif okV and valueSaid == said and value ~= '<marks>' then
                return entry.id, shown
            end
        end
    end

    return nil
end

-- (2026-12-15) the plan's Defaults at form, and for a member that comes out for the first time (one on its way when the
-- alliance was formed or the plan loaded; (code review 2026-12-15) also in a plain party); a member back from another area
-- keeps what it has (c.defaultsFor; alliance.lua clears it where it drops a member's calls)
if type(A.listen) == 'function' then
    -- (2026-12-16, review) a plan put in use or changed: whether plans are on is read again (C.planValue)
    A.listen('plan', function(controller)
        local c = controller ~= nil and A.record(controller) or nil
        if c ~= nil then
            c.plansAt, c.rowsSeen = nil, nil -- (and alliance.lua A.tick compares the rows with a new plan's again)
        end
    end, 'calls_plans_on')

    A.listen('formed', function(controller)
        local c = A.record(controller)
        if c ~= nil then
            C.applyDefaults(controller, nil, 'form')
        end
    end, 'calls')

    -- (code review 2026-12-15) the alliance ended: so did the tactics, and what their runs hold is never made again.
    -- (second review 2026-12-15) The members left in your party lost every call with it: the plan's Defaults hold for them
    -- again ("assist off" included)
    A.listen('ended', function(controller)
        local c = A.record(controller)
        if c == nil then
            return
        end

        c.tacticRuns = nil
        for _, order in pairs(c.orders or {}) do
            order.back = {} -- (2026-12-16, review: no run is left to give a member back to)
        end

        local party, ids = {}, {}
        for _, member in pairs(controller:getParty() or {}) do
            party[member:getID()] = true
        end

        for _, member in ipairs(A.all(controller) or {}) do
            ids[member:getID()] = party[member:getID()]
        end

        C.applyDefaults(controller, ids, 'ended')
    end, 'calls')

    -- (2026-12-16, final review B) "keep asleep <t>" ended by itself (its monster dead or gone, alliance.lua A.tickRecord): the
    -- order by hand ends with it, and its chip goes at the menu's next answer
    A.listen('woke', function(controller, members)
        local ids = {}
        for _, member in ipairs(members or {}) do
            ids[member:getID()] = true
        end

        C.dropOrders(A.record(controller), { keepasleep = ids })
    end, 'calls')

    -- (code review 2026-12-15) while a tactic's call runs: the members it changed (C.capture)
    A.listen('calls', function(_, members, detail)
        if C.capture == nil then
            return
        end

        local into = (type(detail) == 'table' and detail.default ~= nil) and C.capture.duty or C.capture.keyed
        for _, member in ipairs(members or {}) do
            into[member:getID()] = true
        end
    end, 'capture')

    A.listen('member', function(controller, members, detail)
        local c = A.record(controller)
        if detail == 'left' and c ~= nil then
            -- (2026-12-16) a member gone home: its orders by hand end (it comes out again with the Defaults)
            local gone, back = {}, {}
            for _, member in ipairs(members or {}) do
                gone[member:getID()] = true
            end

            for _, kind in ipairs(C.KINDS) do
                back[kind] = gone
            end

            C.dropOrders(c, back)
            return
        elseif detail == 'registered' and c ~= nil then
            -- (2026-12-16, review) a member moved to another party: what its new party has holds for it (C.moved)
            for _, member in ipairs(members or {}) do
                local id = member:getID()
                local now = c.members[id] ~= nil and c.members[id].party or nil
                c.partyAt = c.partyAt or {}
                local was = c.partyAt[id]
                c.partyAt[id] = now
                local applied = c.defaultsFor ~= nil and c.defaultsFor[id]
                if
                    was ~= nil and
                    now ~= nil and
                    was ~= now and
                    applied
                then
                    C.moved(controller, member)
                end
            end

            return
        elseif detail ~= 'out' or c == nil then
            return
        end

        local ids = {}
        for _, member in ipairs(members or {}) do
            local id = member:getID()
            -- (never applied for this record yet: the plan was neither loaded, nor back at the log in, nor formed)
            ids[id] = (c.defaultsFor ~= nil and not c.defaultsFor[id]) or nil
        end

        if next(ids) ~= nil then
            C.applyDefaults(controller, ids, 'came out')
        end
    end, 'calls')
end

A.calls = C

return C
