-----------------------------------
-- Squadmates V2 (2026-12-12, the owner; Discord Crea: "/p dispel <t>" did nothing): one reading of a party chat line for a spell, a
-- job ability or an order, for the bots in your party (a squad mate's body or an invited bot):
--
--     [who]  what  [on whom]        "dispel", "Lina dispel Ouryu", "all stone", "provoke it", "attack", "Mira stay"
--
--   * who: a bot's name, or "all" (or "everyone", "everybody", "party", "us": GROUP). what: a spell (a number is its tier: "sleep 2"), an ability, "2hr", or follow / stay / attack /
--     stop / release. on whom: you, a name, "all", a monster's name (the game writes it for <t>), "it": what you target, or "add":
--     the add the Gambits target Enemy add would take (2026-12-26, Discord blitz), never the main target instead.
--   * Small words ("please", "can you") are skipped. Any other word makes the line talk and nothing is done: "sleep well everyone"
--     was cast as Sleep, "stop using dispel" called the bots off.
--   * A line that is a request and cannot be done has a `problem`, which a bot says: a misspelled name, a buff on an enemy.
-- The words for buffs, cures and Teleports ("invis", "sneak and invis", "haste all") are read before this one
-- (squad_requests.lua R.read). Only the reading is here: who does it, and when, is bots.lua and custom/v2/requests.lua.
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.words = xi.v2.words or {}
local W = xi.v2.words

W.MAX_WORDS = 12
W.REACH     = 50 -- yalms: a monster further away than this is not meant
W.SELF_WS   = { STARLIGHT = true, MOONLIGHT = true } -- (weapon skills that go on the one who uses them)

local function set(text)
    local out = {}
    for word in text:gmatch('%S+') do
        out[word] = true
    end

    return out
end

local LEAD     = set('please pls plz can could would will you u ya someone anyone somebody cast use do give i we need hey just now')
local LEAD_MID = set('a an the some to') -- (after one of those only: "on fire" and "the stone" are talk)
local TAIL     = set('please pls plz now again asap quick thanks thx ty on at to for the a an just')
local SELFTALK = set('i we to need will') -- "i need to sleep", "can we stop": about you
local TIRED    = { SLEEP = true, SLOW = true }
local ME       = set('me myself')
local GROUP    = set('all us everyone everybody every1 party group team squad')
W.GROUP        = GROUP -- (custom/v2/items.lua: "everyone echo drops")
local IT       = set('it that this him her them target mob monster enemy boss')
local ADD      = set('add adds')
local ORDERS   = { follow = set('me'), stay = set('here there put'), attack = {}, stop = set('attacking fighting'), release = set('avatar') }
local ROMAN    = { ['2'] = 'II', ['3'] = 'III', ['4'] = 'IV', ['5'] = 'V', ['6'] = 'VI' }
local NINJUTSU = { ['1'] = 'ICHI', ['2'] = 'NI', ['3'] = 'SAN' }
local TWO_HOUR = set('2hr 1hr 2hour sp twohour 2_hr 1_hr 2_hour two_hour two_hr one_hour sp_ability')
-- (2026-12-12, Discord blitz) "2 hours", "two hours", "2hrs", "2h", and each of them with "ability" after it. HOURS are a time too:
-- "give me 2 hours", "i need two hours" stay talk
local HOURS    = set('2h 2_h 2hrs 2_hrs 2hours 2_hours two_hrs two_hours twohours')
do
    local more = {}
    for _, list in ipairs({ TWO_HOUR, HOURS }) do
        for key in pairs(list) do
            more[key], more[key .. '_ability'] = true, true
        end
    end

    TWO_HOUR = more
end

-- (alone on the line these are talk when nobody can do them: "ready?", "break?")
local VAGUE    = set('ready rage roar rush gauge focus hide dodge boost fight leave stay heel sic release retreat repair reward run cover charge ' ..
    'break burst burn freeze choke drown death flash fire water light holy virus curse flood quake foil drain')
local NO_SPELL = 896 -- spell ids from here on are Trusts ("Prishe" in party chat is a name)

-- (alliances, 2026-12-13) the words read here that name nothing, for alliance.lua: a party, a mark or a tactic may not be
-- called one of them ("to now" would be read as "to"). SMALL: the words that are skipped; ENEMY: the monster you mean;
-- GROUPS: you and your party; TWO_HOURS: the two-hour ability
W.SMALL, W.ENEMY, W.GROUPS, W.TWO_HOURS = {}, {}, {}, { 'ability' }
for list, sets in pairs({ [W.SMALL] = { LEAD, LEAD_MID, TAIL }, [W.ENEMY] = { IT }, [W.GROUPS] = { ME, GROUP }, [W.TWO_HOURS] = { TWO_HOUR } }) do
    local seen = {}
    for _, words in ipairs(sets) do
        for word in pairs(words) do
            if not seen[word] and not word:find('_', 1, true) then
                seen[word], list[#list + 1] = true, word
            end
        end
    end

    table.sort(list)
end

function W.tokens(text)
    local out = {}
    for word in tostring(text or ''):lower():gsub("'", ''):gsub('[^%w]+', ' '):gmatch('%S+') do
        out[#out + 1] = word
    end

    return out
end

-- (2026-12-12, Discord Dexee) healers' short forms: "c1" ... "c5" are the tiers of Cure, and a tier may sit on the word ("cure4",
-- "sleep2"). The line comes back with them written out
function W.expand(text)
    return (tostring(text or ''):gsub('%f[%w](%a+)(%d)%f[^%w]', function(word, tier)
        local n, spells = tonumber(tier), xi.magic and xi.magic.spell or {}
        if word:lower() == 'c' and n >= 1 and n <= 5 then
            return 'cure ' .. tier
        elseif #word >= 3 and n >= 1 and n <= 6 and spells[word:upper()] ~= nil then
            return word .. ' ' .. tier
        end
    end))
end

local function join(list, sep, from, to)
    return table.concat(list, sep, from, to)
end

local function call(entity, method)
    local ok, result = pcall(function()
        return entity[method](entity)
    end)

    return ok and result or nil
end

-- what an entity is called, as words: the name the game shows, then the server's own
local function namesOf(entity)
    local out = {}
    for _, method in ipairs({ 'getPacketName', 'getName' }) do
        local name = join(W.tokens(call(entity, method)), ' ')
        if name ~= '' then
            out[#out + 1] = name
        end
    end

    return out
end

-- 2 = its name, 1 = whole words of it ("crab" for a Tiny Crab), nil = no
local function fits(entity, said)
    local best = nil
    for _, name in ipairs(namesOf(entity)) do
        if name == said then
            return 2
        elseif #said >= 3 and (' ' .. name .. ' '):find(' ' .. said .. ' ', 1, true) then
            best = 1
        end
    end

    return best
end

local function living(entity)
    return entity ~= nil and entity:getObjType() == xi.objType.MOB and entity:isAlive()
end

-- the monster you mean when you name none: what you target, else what you, or the bots (the one asked first), fight
function W.enemy(player, bots, asked)
    for _, mob in ipairs({ call(player, 'getCursorTarget') or false, call(player, 'getTarget') or false, asked and call(asked, 'getTarget') or false }) do
        if mob and living(mob) then
            return mob
        end
    end

    for _, bot in ipairs(asked == nil and bots or {}) do
        local mob = call(bot, 'getTarget')
        if living(mob) then
            return mob
        end
    end

    return nil
end

-- A plain Steal can arrive before anybody draws a weapon. Only infer a target
-- when one awake, nearby monster is actually attacking the requesting party.
-- Never search unclaimed spawns or choose between two attackers.
function W.stealAttacker(player)
    local found
    for _, member in pairs(player:getPartyWithTrusts() or {}) do
        if member:isAlive() and member:getZoneID() == player:getZoneID() then
            for _, mob in pairs(call(member, 'getNotorietyList') or {}) do
                local target = living(mob) and mob:getTarget() or nil
                if
                    target and target:getID() == member:getID() and
                    mob:getZoneID() == player:getZoneID() and player:checkDistance(mob) <= W.REACH and
                    player:hasClaim(mob) and not mob:getUntargetable() and not mob:hasStatusEffect(xi.effect.SLEEP_I) and
                    not mob:hasStatusEffect(xi.effect.SLEEP_II) and not mob:hasStatusEffect(xi.effect.LULLABY) and
                    not (xi.alliance and xi.alliance.kitedBy and xi.alliance.kitedBy(player, mob:getID()))
                then
                    if found and found:getID() ~= mob:getID() then
                        return nil
                    end

                    found = mob
                end
            end
        end
    end

    return found
end

-- (2026-12-26, Discord blitz) "sleepga add": the monsters this bot may take as an add for that spell (0: an ability, a weapon skill),
-- nearest first (squad.cpp SquadRequestAdds). -> ids; nil: this map server cannot say
local function adds(bot, spellId)
    if type(SquadRequestAdds) ~= 'function' then
        return nil
    end

    local ok, list = pcall(SquadRequestAdds, bot, spellId or 0)
    return ok and type(list) == 'table' and list or {}
end

-- it is an add for this bot and this spell now
function W.isAdd(bot, spellId, mob)
    for _, id in ipairs(adds(bot, spellId) or {}) do
        if id == mob:getID() then
            return true
        end
    end

    return false
end

-- the add a request goes on: as the bot asked sees it, else the first one that knows the spell and sees one
function W.add(bots, asked, spellId)
    for _, bot in ipairs(asked and { asked } or bots) do
        if spellId == nil or bot:hasSpell(spellId) then
            for _, id in ipairs(adds(bot, spellId) or {}) do
                local mob = xi.v2.requests.mob(bot, id)
                if living(mob) then
                    return mob
                end
            end
        end
    end

    return nil
end

-- the monsters you can name: the one above first, then those that fight your party
local function foes(player, bots, asked, party)
    local out, seen = {}, {}
    local function add(mob)
        if living(mob) and not seen[mob:getID()] and player:checkDistance(mob) <= W.REACH then
            seen[mob:getID()], out[#out + 1] = true, mob
        end
    end

    add(W.enemy(player, bots, asked))
    for _, member in pairs(party or player:getPartyWithTrusts() or {}) do
        for _, mob in pairs(call(member, 'getNotorietyList') or {}) do
            add(mob)
        end
    end

    return out
end

-- (alliances, 2026-12-13) the monster a raid call names ("kill Tiamat", "keep asleep crab": alliance_calls.lua): one you could
-- name in a request, its whole name before a word of it; with `near`, also one of that name that fights nobody yet
function W.foe(player, bots, said, near)
    local alliance = call(player, 'getAlliance')
    local enemies = foes(player, bots, nil, alliance)
    for _, want in ipairs({ 2, 1 }) do
        for _, mob in ipairs(enemies) do
            if fits(mob, said) == want then
                return mob
            end
        end
    end

    local zone = near and call(player, 'getZone') or nil
    for _, mob in pairs(zone and call(zone, 'getMobs') or {}) do
        if fits(mob, said) == 2 and living(mob) and player:checkDistance(mob) <= W.REACH then
            return mob
        end
    end

    return nil
end

-- letters to change, swap, add or leave out to make b of a
local function typos(a, b)
    local d = {}
    for i = 0, #a do
        d[i] = { [0] = i }
    end

    for j = 0, #b do
        d[0][j] = j
    end

    for i = 1, #a do
        for j = 1, #b do
            local same = a:byte(i) == b:byte(j)
            d[i][j] = math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (same and 0 or 1))
            if i > 1 and j > 1 and a:byte(i) == b:byte(j - 1) and a:byte(i - 1) == b:byte(j) then
                d[i][j] = math.min(d[i][j], d[i - 2][j - 2] + 1)
            end
        end
    end

    return d[#a][#b]
end

local function meant(said, entities)
    if #said < 4 then
        return nil
    end

    for _, entity in ipairs(entities) do
        for _, name in ipairs(namesOf(entity)) do
            if typos(said, name) <= (#said <= 5 and 1 or 2) then
                return (tostring(entity:getName()):gsub('_', ' '))
            end
        end
    end

    return nil
end

-- a monster of that name is near, but it does not fight your party
local function standsNear(player, said)
    local zone = call(player, 'getZone')
    for _, mob in pairs(zone and call(zone, 'getMobs') or {}) do
        if fits(mob, said) == 2 and living(mob) and player:checkDistance(mob) <= W.REACH then
            return true
        end
    end

    return false
end

-- the action that starts at word i, the longest name first. -> kind, key, id, the word after it
local function action(toks, i)
    local spells, abilities = xi.magic and xi.magic.spell or {}, xi.jobAbility or {}
    for n = math.min(5, #toks - i + 1), 1, -1 do
        local last = i + n - 1
        local key = join(toks, '_', i, last)
        if TWO_HOUR[key] then
            return 'ability', '2HR', nil, last + 1
        end

        local keys = { key:upper() }
        if n > 1 then
            local base = join(toks, '_', i, last - 1):upper()
            for _, tier in ipairs({ ROMAN[toks[last]] or false, NINJUTSU[toks[last]] or false }) do
                keys[#keys + 1] = tier and base .. '_' .. tier or nil
            end
        end

        for _, name in ipairs(keys) do
            if spells[name] ~= nil and spells[name] < NO_SPELL then
                return 'spell', name, spells[name], last + 1
            end
        end

        if n == 1 and ORDERS[key] ~= nil then
            return 'order', key, nil, last + 1
        elseif abilities[keys[1]] ~= nil then
            return 'ability', keys[1], abilities[keys[1]], last + 1
        elseif (xi.weaponskill or {})[keys[1]] ~= nil then
            return 'ws', keys[1], xi.weaponskill[keys[1]], last + 1 -- (2026-12-15) "Lina fast blade", "Sten raging axe <t>"
        end
    end

    return nil
end

-- -> nil: talk. Else { kind = 'spell' | 'ability' | 'ws' | 'order', key, id, name, asked = bot, everyone = bool, group = bool,
--    who = a party member, foe = a monster (named = you said which), vague = talk when nobody can, problem = what a bot says instead, again = the line to read in its place }
-- scope (alliances, 2026-12-13): nil in one party. Else who the line reaches and whom it can name (alliance_calls.lua C.scope)
local function reading(player, text, scope)
    local first = tostring(text or ''):match('^%s*(.)')
    local toks = W.tokens(text)
    if first == '!' or first == '/' or #toks == 0 or #toks > W.MAX_WORDS then
        return nil
    end

    local members, people, bots = {}, {}, {}
    local party = scope ~= nil and scope.on or player:getPartyWithTrusts() or {}
    for _, member in pairs(party) do
        if member:getZoneID() == player:getZoneID() then
            members[#members + 1] = member
            for _, name in ipairs(namesOf(member)) do
                people[name] = member
            end

            -- (in an alliance: only a member the line reaches is asked)
            if member:getObjType() == xi.objType.PC and BotIsBot(member:getID()) and (scope == nil or scope.acts[member:getID()]) then
                bots[#bots + 1] = member
            end
        end
    end

    -- who, and the small words before the action
    local read = { everyone = false, group = false }
    local i, selfTalk, lead = 1, false, nil
    while toks[i] ~= nil do
        local word = toks[i]
        local bot = people[word]
        if action(toks, i) ~= nil then
            break
        elseif
            bot ~= nil and read.asked == nil and not read.everyone and bot:getObjType() == xi.objType.PC and BotIsBot(bot:getID()) and
            (scope == nil or scope.acts[bot:getID()])
        then
            read.asked = bot
        elseif GROUP[word] and read.asked == nil and (word == 'all' or not read.everyone) then
            -- (2026-12-16, Discord blitz) "everyone", "everybody", "party", "us" ... mean the same as "all"
            read.everyone, lead = true, lead or word
        elseif ME[word] and i > 1 then
            read.who = player
        elseif not (LEAD[word] or (i > 1 and LEAD_MID[word])) then
            return nil
        end

        selfTalk = selfTalk or SELFTALK[word] == true
        i = i + 1
    end

    local after
    read.kind, read.key, read.id, after = action(toks, i)
    if read.kind == nil or (selfTalk and (read.kind == 'order' or TIRED[read.key])) then
        return nil
    end

    if selfTalk or toks[1] == 'give' or toks[2] == 'give' then
        if read.key == '2HR' and HOURS[join(toks, '_', i, after - 1)] then
            return nil
        end
    end

    -- (2026-12-16) "everyone ready?", "everybody focus": a word that is talk alone stays talk after the new group words
    -- ("all" as before: "all fire" is the spell)
    if lead ~= nil and lead ~= 'all' and after == i + 1 and VAGUE[toks[i]] then
        local rest = after
        while TAIL[toks[rest]] do
            rest = rest + 1
        end

        if toks[rest] == nil then
            return nil
        end
    end

    read.name = read.key:lower():gsub('_', ' ')
    read.vague = #toks == 1 and VAGUE[toks[1]] == true
    local function problem(line, ...)
        read.problem = string.format(line, ...)
        return read
    end

    -- on whom: what is left without the small words around it
    local from, to = after, #toks
    while from <= to and TAIL[toks[from]] do
        from = from + 1
    end

    while to >= from and TAIL[toks[to]] do
        to = to - 1
    end

    local said, it, unknown = join(toks, ' ', from, to), false, nil
    if read.kind == 'spell' and from == after and toks[from] ~= nil and said:match('^%d$') then
        if said ~= '1' then
            return problem('there is no %s %s', read.name, said)
        end

        said = ''
    end

    if read.kind == 'order' and ORDERS[read.key][said] then
        said = ''
    end

    local enemies = nil
    if said == '' then
        it = false
    elseif ME[said] then
        read.who = player
    elseif GROUP[said] then
        read.group = true
    elseif people[said] ~= nil then
        read.who = people[said]
    elseif IT[said] then
        it, read.named = true, true
    elseif ADD[said] and type(SquadRequestAdds) == 'function' then
        read.add, read.named = true, true
    else
        enemies = foes(player, bots, read.asked, scope ~= nil and party or nil)
        for _, want in ipairs({ 2, 1 }) do
            for _, mob in ipairs(enemies) do
                if read.foe == nil and fits(mob, said) == want then
                    read.foe = mob
                end
            end
        end

        unknown, read.named = read.foe == nil, read.foe ~= nil
    end

    if unknown then
        local near = meant(said, members) or meant(said, enemies)
        if near ~= nil then
            return problem('who is %s? did you mean %s?', said, near)
        elseif standsNear(player, said) then
            return problem("%s isn't fighting us, target it first", said)
        end

        return nil -- (a word it does not know: talk)
    end

    local function onEnemy()
        if read.who ~= nil then
            return problem('%s goes on an enemy, not on %s', read.name, read.who:getID() == player:getID() and 'you' or read.who:getName())
        elseif read.group and said ~= 'all' then
            return nil
        end

        read.everyone, read.group = read.everyone or read.group, false
        if read.add then
            read.foe = W.add(bots, read.asked, read.kind == 'spell' and read.id or nil)
            return read.foe ~= nil and read or problem('no add to use %s on', read.name)
        end

        read.foe = read.foe or W.enemy(player, bots, read.asked)
        if not read.foe and not read.named and read.kind == 'ability' and read.id == xi.jobAbility.STEAL then
            read.foe = W.stealAttacker(player)
            read.inferredSteal = read.foe ~= nil
        end

        return read
    end

    if read.kind == 'order' then
        if read.key == 'attack' then
            local out = onEnemy()
            if out ~= nil and out.problem == nil and out.foe == nil then
                return problem('no enemy targeted')
            end

            return out
        elseif read.key == 'follow' and read.who ~= nil and read.who:getID() ~= player:getID() then
            return problem('i only follow you')
        elseif read.foe ~= nil or read.add or (it and read.key ~= 'stop') or (read.who ~= nil and read.key ~= 'follow') then
            return nil
        end

        return read
    end

    local needsEnemy
    if read.kind == 'spell' then
        needsEnemy = type(SquadSpellKind) == 'function' and SquadSpellKind(read.id) == 'enemy'
    elseif read.kind == 'ws' then
        needsEnemy = not W.SELF_WS[read.key] -- (Starlight, Moonlight: on itself)
        if not needsEnemy and (read.foe ~= nil or read.add or read.who ~= nil or read.group or it) then
            return problem('%s goes on myself', read.name)
        end
    else
        needsEnemy = read.id ~= nil and type(BotAbilityNeedsEnemy) == 'function' and BotAbilityNeedsEnemy(read.id)
    end

    if read.key == '2HR' then -- (some of them go on an enemy)
        if read.add then
            return onEnemy()
        end

        read.foe = read.foe or (it and W.enemy(player, bots, read.asked) or nil)
        return read
    elseif needsEnemy then
        read.enemy = true
        -- Copycat: an explicitly named mage can Sleep the member a monster controls. Keep W.enemy, group
        -- orders, damage and area spells unchanged. Normal spell targeting checks allegiance again at cast.
        local who, mage = read.who, read.asked
        if
            read.kind == 'spell' and (read.key == 'SLEEP' or read.key == 'SLEEP_II') and
            mage ~= nil and who ~= nil and people[said] == who and not read.everyone and
            who:getID() ~= player:getID() and who:getID() ~= mage:getID() and
            who:getObjType() == xi.objType.PC and who:isAlive() and
            who:hasStatusEffect(xi.effect.CHARM_I) and who:isCharmed() and
            who:getAllegiance() == xi.allegiance.MOB and mage:getAllegiance() == xi.allegiance.PLAYER and
            player:getAllegiance() == xi.allegiance.PLAYER
        then
            read.foe, read.who, read.named = who, nil, true
        end

        return onEnemy()
    elseif read.foe ~= nil or read.add then
        return problem("%s doesn't go on an enemy", read.name)
    elseif it then
        -- "cure him": the member you target
        local target = call(player, 'getCursorTarget')
        local who = target ~= nil and people[(namesOf(target)[1])] or nil
        if who == nil or who:getID() ~= target:getID() then
            return problem('%s on who? target them, or say the name', read.name)
        end

        read.who = who
        if read.kind == 'spell' then
            read.again = string.format('%s%s %s', read.asked and read.asked:getName() .. ' ' or '', read.name, who:getName())
        end
    end

    return read
end

function W.read(player, text)
    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    local scope = calls ~= nil and calls.scope or nil
    local read = reading(player, text, scope)
    -- (alliances) a group in front ("blm 2hr", "pt2 stone"): each of them that can, as "all" in front
    if read ~= nil and scope ~= nil and scope.group and read.asked == nil and (read.kind == 'ability' or read.enemy) then
        read.everyone = true
    end

    return read
end

-- what you can say, for !squad words
W.LIST =
{
    'What you can say in party chat (/p) to the squad mates and bots in your party:',
    'Buffs and cures: cure, haste, protect, sneak, invis, stealth, raise, erase, "cure 3" or "c3" ... on you; on others: "haste Sten", "haste all".',
    'Attack spells: "dispel", "sleep 2", "silence it", "stone <t>" - on what you target, or name a monster that fights your party; "sleepga add" takes an add.',
    'Two in a row: "Mira elemental seal then sleepga add", "divine seal then cure 4 Bob" - an ability, then a spell, by the same one.',
    'Abilities: "provoke", "provoke <t>", "2hr" or "two hour". Orders: "follow", "stay", "attack", "stop", "release" (a fallen one goes home).',
    'Weapon skills: "Lina fast blade", "Sten raging axe <t>" - it waits for 1000 TP (its own weapon skills wait too), then uses it.',
    'One of them: the name first, "Lina dispel". Every one that can: "all stone", "everyone 2hr" (or everybody, party, us).',
    'Items: "Lina echo drops", "Lina hi-potion Sten"; each its own: "everyone holy water". Small words are fine ("can you dispel please").',
}

return W
