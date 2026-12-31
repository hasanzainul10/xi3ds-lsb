-----------------------------------
-- Alliance plans (XI: Forever Offline; alliances design, section 8, build step A6). xi.alliance.plans
--
-- A plan holds what a fight needs: the line-up, roles, marks, routes and layouts by zone, watchlists, tactic names,
-- party defaults and suggested macro lines. There is always one in use, the working plan (alliance.lua keeps it, and
-- every setup command writes into it). This file saves, loads, shares and checks plans, and answers the Squads menu.
--
--   !squad plan                     the plan in use, and your saved plans
--   !squad plan save [name]         keeps the plan in use under a name
--   !squad plan load <name>         uses a saved plan (warns first when the plan in use has changes that are not saved)
--   !squad plan new                 starts an empty plan (same warning)
--   !squad plan delete <name>
--   !squad plan check               what the plan in use lacks here: marks, roles, slots, kiters, stuns
--   !squad plan macros              suggested macro lines (macros add <line>, macros clear)
--   !squad plan tactic air <text>   names a tactic of the plan and says what it is for (tactic delete <name>)
--   !squad plan tactic air on add <call>   a call it makes when it is turned on (off add: when off); show, rename, delete
--   !squad plan slot pt2 3 WHM/BLM  what a slot needs: a job, a job and support job, healer, tank, any, or off
--   !squad plan export [name]       writes the plan as a file to share (modules/custom/alliance_plans/<name>.plan.txt)
--   !squad plan import <file> [as <name>]   reads such a file into your saved plans
--
-- A plan describes slots, not people. Your own copy keeps the line-up; a shared plan leaves it out and names its roles
-- by slot ('#2.3' = party 2, place 3) with the job each slot needs. Loading a shared plan fills its slots with the
-- members you have out whose job fits, and a slot that stays open keeps its '#2.3' in the role lists until a member is
-- lined up in it.
--
-- Saved plans are kept per character in modules/custom/lua/alliance_plans_data.lua: one plan on each line. The file,
-- share files and share codes are read as data by this file's own reader: a hostile text can at worst be refused. A
-- line of the data file that cannot be read is left out (and kept in the file as a comment); the other plans stay.
-- This file never runs any of them. The map server does run the data file, though, after every save: it is a .lua
-- file under modules/, and the file watcher runs every one of those again when it changes (luautils.cpp
-- LoadLuaObjectFromFile). So what is written there must be data and nothing else, whatever text a plan holds: the
-- writer below puts every text and every key that is not a plain word between double quotes with quotes, backslashes,
-- control characters and bytes above 127 written as \ddd, a number as digits (a number that is not finite is refused),
-- and an unreadable line behind "-- unreadable: " on one line (a line of the file holds no line break). No text can
-- end its quotes or its comment, so running the file only builds the table and drops it. Share files are .txt and
-- are not run.
--
-- The plan in use is kept in the same file, as an entry of its own beside the saved plans: written a few seconds after
-- it changes, and back in use when you log in after a server restart. What is of the moment is not kept: standing
-- calls, the tactics that are on, the kill order and the formed alliance.
--
-- Wiring: squad.lua sends '!squad plan ...' here (one branch) and names the cap word alliance1 in its panel answer;
-- gambits_member.lua, gambits_squad.lua and bots.lua ask plans.walk for the characters of the whole alliance.
-- Lua only. Without alliance.lua this file does nothing.
--
-- (2026-12-16, the plan menu: DESIGN-plan-menu.md "The plan", PROTOCOL-plans1.md) For a player with plans (xi.squad.plansOn:
-- the switch on and New squadmates) a plan keeps itself: there is always one plan in use, a named one, and every change is
-- written into it a few seconds later. The first is General, made at the first use from what the player has then; it is
-- never deleted or renamed. The entry '#working' is only a pointer to the plan in use. No save, no "changed since saved".
--   !squad plan new <name> [empty | copy [<other>]]   !squad plan rename [<old>] <new>   !squad plan delete <name>
--   !squad plan load <name> [keep | members]          !squad plan preset <1-5>   (a party preset of the release as a plan)
--   !squad plan save <name>                           (the chat word for: new <name> copy)
-- A Classic player gets one line (xi.squad.plansClassic) for every plan command, and one at the log in (plans.classicNote).
--
-- Plan format version 2. A store entry: { owner = <character id>, name = '<word>', saved = <unix>, shared = true | nil,
-- plan = <plan> }; the pointer: { owner, name = '#working', saved, plan = { inUse = '<word>' } }. A plan:
--   version      2 (plans.PLAN_VERSION; a plan without it is read as version 1: below)
--   name         a word (plans.word), 'general' for General          general   true for General
--   lineup       { { names }, { names }, { names } }: lower-case member names by party (pt1 holds at most 5: you are its first)
--   partyNames   { [party] = word }
--   slots        { [party] = { [place] = slot } }, a slot:
--     name, job, sub, need, auto       as version 1 (job / sub: 'WHM'; need: healer | tank | any; auto: describes its member)
--     rs           the Rule Set of its current job, as version 1 (kept while plans.ruleSetOf and its callers read it)
--     gambits      { [JOB] = 'auto' | 'alliance' | { num, hash, job, name } | { set = n } }: the gambit it runs per main job;
--                  version 1's rs is read into gambits[<its job>] (rs.job, else the slot's job, else '-')     (filled by S2)
--     s            { [JOB] = { range = 0-6, attack = 0-2, pos = 0-6 | 100-120, rest = 0 | 10-90, wait = -1 | 0-10, sub = JOB | 'none' } }:
--                  Range, Attack, Position, Rest in fights, Wait per main job (the numbers of the char vars; -1: job's)  (S2)
--     getup        'safe' | 'now' | 'call': its own After a Raise exception; nil follows the Defaults row        (S2)
--     proles       { [JOB] = 'A' | letters of T M C R H }: its party roles per main job ('A' by job)           (S2)
--   roles        { [role] = { names } }: named roles and turn orders, as version 1
--   zones        { [zone id] = { marks, routes, layouts, assign } }: the camp's spot is the mark 'camp' of its area
--   watchlists, macros, cautions, cleanse    as version 1
--   defaultCalls the Defaults rows: the base rows first (plans.BASE), then the player's own                    (S4)
--   defaults     { [party] = { follow, engage, defend, hold2hr } }: version 1's per-party values, still read by
--                alliance_calls.lua C.value; kept as they are until S4 makes them rows
--   tactics      { [name] = { about, on = { calls }, pin = true | nil } }                                     (pin: S4)
--   camp         the camp's pulling settings, as the char vars hold them (plans.CAMP_VARS: range, fight, avoidlinks, lo,
--                hi, from, rest, wait, pullat, healermp, othersmp, readyhp) and want (the kinds to pull, comma list)
--   rulesets     the Rule Sets a share carries (a share only); rsOn   as version 1
-- A version 1 plan (saved before 2026-12-16) reads as it is, with gambits made from rs; the old '#working' entry (a whole plan)
-- becomes the plan it was loaded as when it is the same, else General (or a plan of its own when there is a General).
--
-- Seams for the tasks after this one (stubs here until their files fill them):
--   plans.UI[word](player, words)        the answers of '!squad plan ui <word>' ('' the plan, 'plans' the list)
--   plans.sayDefaults(player, plan)      the aldf lines         plans.sayTactics(player, plan, c)   the alt... lines
--   plans.ok(player, what, n)            squadpanel:alok|<what>|<n>
--   plans.no(player, what, member, field, why)   squadpanel:alno|... and the reason in chat
--   xi.alliance.lineup.bring(player, plan)       load <name> members: calls who the plan has, sends home who it has not
--   xi.alliance.memberSettings.capture(player, plan)    the members' settings into the plan's slots (a plan made now)
--   xi.alliance.memberSettings.apply(player, plan)      the plan's member settings onto the members (load, log in)
-----------------------------------
require('modules/module_utils')
-----------------------------------
xi = xi or {}
-- (2026-12-14) alliances switched off: alliance.lua set nothing up, and no plan is read or written (they wait in the file).
-- Asked before the module is made: an empty module is logged as an error.
if rawget(xi, 'alliance') == nil then
    return {}
end

local m = Module:new('alliance_plans')

xi = xi or {}
if type(rawget(xi, 'alliance')) ~= 'table' then
    print('[alliance] alliance_plans.lua: alliance.lua is not loaded, so plans are off')
    return m
end

-- (published as xi.alliance.plans at the end of this file: a load that stops half way leaves no table, and the hooks skip it)
local plans = type(xi.alliance.plans) == 'table' and xi.alliance.plans or {}

plans.PATH        = 'modules/custom/lua/alliance_plans_data.lua'
plans.SHARE_DIR   = 'modules/custom/alliance_plans'
plans.FORMAT      = 'xifo-plan'
plans.VERSION     = 1     -- the share file and code format (a plan inside it may be of plan format 2: its new fields are ignored by an older reader)
plans.PLAN_VERSION = 2    -- (2026-12-16) the plan format: plan.version (see the top of this file)
-- (2026-12-16, F5) plan.rowOrder: 1 when the rows of its Defaults and its tactics' lists are read from the top (the first row of
-- a kind that fits a member decides). A plan without it was saved under the rule before (the narrowest who won): plans.clean
-- puts its rows in the order that gives every member what it had (alliance_calls.lua C.byOldRule), and makes its members' own
-- Rest in fights values rows of the Defaults
plans.ROW_ORDER   = 1
plans.GENERAL     = 'general' -- (2026-12-16) everyone's first plan: never deleted or renamed, not counted in MAX_PLANS
plans.PREFIX      = 'AP1'
plans.MAX_PLANS   = 20    -- saved plans of one character
plans.WORKING     = '#working' -- the plan in use is kept under this name: not a word, so never a name a player gives
plans.KEEP_AFTER  = 3     -- seconds after a change before the plan in use is written (one write for a burst of changes)
-- (2026-12-14) 64000: a code carries the Rule Sets its slots name (700 characters of wire text on average, 1500 for the
-- Stock Alliance White Mage; seventeen such sets make about 35000 characters of code)
plans.MAX_CODE    = 64000 -- characters of a share code
plans.MAX_TEXT    = 96000 -- characters of a text that is read (a share code too: MAX_CODE and blanks)
plans.MAX_STRING  = 400
plans.MAX_NODES   = 6000
plans.MAX_DEPTH   = 10
plans.NAME_MAX    = 16
plans.MAX_ZONES   = 30
plans.MAX_MARKS   = 40    -- in one zone; routes and layouts: half of it
plans.MAX_LIST    = 30    -- watchlist entries, cautions, macro lines
plans.LINE        = 140   -- a chat line is cut after 150 bytes
plans.CODE_PART   = 100   -- characters of a share code in one line to or from the menu
plans.CODE_PARTS  = 800   -- parts of a share code from the menu (it sends 80 characters a line: MAX_CODE / 80)
plans.MAX_SETS    = 18    -- Rule Sets a shared plan carries (one per slot at most)
plans.SET_RULES   = 32    -- rules of one carried Rule Set (squad_rulesets.lua R.MAX_RULES)
plans.RULE_TEXT   = 300   -- characters of one carried rule (gambits_squad.lua wire text)
-- (2026-12-15) a tactic is a phase of the fight: what it is for, and the calls it makes when it is turned on and off
plans.MAX_TACTICS  = 32   -- tactics of one plan
plans.TACTIC_ABOUT = 80   -- characters of what a tactic is for
plans.TACTIC_CALLS = 8    -- calls in a tactic's list
plans.DEFAULT_CALLS = 30  -- rows of a plan's Defaults: the twelve rows of plans.BASE, ten of the player's own, and room for the rows a plan of before needs
plans.CALL_TEXT    = 100  -- characters of one call in such a list (a party chat line, without "/p ")

plans.ROLE_ORDER = { 'tanks', 'healers', 'melee', 'mages', 'ranged', 'stunners', 'sleepers', 'kiters', 'pullers', 'raisers', '2hr' }
-- (fix 6) the roles shown (the plan view, the plan check, the panel): the pullers role is kept and loaded, nothing acts on it
plans.SHOWN_ROLES = { 'tanks', 'healers', 'melee', 'mages', 'ranged', 'stunners', 'sleepers', 'kiters', 'raisers', '2hr' }
plans.JOBS       =
{
    'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR',
    'PUP', 'DNC', 'SCH', 'GEO', 'RUN',
}
plans.NEEDS      = { healer = { WHM = true, RDM = true, SCH = true }, tank = { PLD = true, NIN = true, WAR = true, RUN = true }, any = {} }
plans.PARTY_ROOM = { 5, 6, 6 } -- places for members: you stand in the first place of party 1
plans.WORDS      =
{
    save = true, load = true, new = true, delete = true, check = true, macros = true, list = true, export = true,
    import = true, slot = true, ui = true, code = true, call = true, yes = true, as = true, off = true, show = true,
    tactic = true, default = true, rename = true, preset = true, copy = true, empty = true, keep = true, members = true,
    inforce = true, camprow = true,
}

-- (2026-12-16) the camp's pulling settings a plan keeps: plan.camp[key] = the value of the char var (squad.lua's camp and pull
-- commands write them; 0 is "not set" there, as here)
plans.CAMP_VARS =
{
    range = 'SQUAD_PULL_RANGE', avoidlinks = 'SQUAD_LINK_AVOID', lo = 'SQUAD_PULL_LOW',
    hi = 'SQUAD_PULL_HIGH', from = 'SQUAD_PULL_FROM', rest = 'SQUAD_CAMP_NOREST', wait = 'SQUAD_CAMP_WAIT',
    pullat = 'SQUAD_PULL_AT_HP', healermp = 'SQUAD_PULL_HEALER_MP', othersmp = 'SQUAD_CAMP_OTHERS_MP',
    readyhp = 'SQUAD_CAMP_READY_HP',
}

local jobIndex = {}
for _, name in ipairs(plans.JOBS) do
    jobIndex[name] = true
end

local luaWords = {}
for word in string.gmatch('and break do else elseif end false for function goto if in local nil not or repeat return then true until while', '%a+') do
    luaWords[word] = true
end

-----------------------------------
-- Writing a value as text (one line; also valid Lua, so the data file can be looked at with any Lua tool)
-----------------------------------
local function quoted(text)
    local safe = string.gsub(text, '[%c"\'\\\128-\255]', function(ch)
        return string.format('\\%03d', string.byte(ch))
    end)

    return string.format('"%s"', safe)
end

plans.numberText = function(v)
    if v ~= v or v == math.huge or v == -math.huge then
        error('a number that is not finite cannot be saved', 0)
    end

    if v == math.floor(v) and math.abs(v) < 2 ^ 53 then
        return string.format('%d', v)
    end

    -- two decimals: a hundredth of a yalm is finer than any mark needs
    local text = string.gsub(string.format('%.2f', v), '0+$', '')
    return (string.gsub(text, '%.$', ''))
end

local function keyOrder(a, b)
    if type(a) == type(b) then
        return a < b
    end

    return type(a) == 'number'
end

-- top: every field of the outermost table on a line of its own (share files)
local function valueText(v, depth, top)
    local kind = type(v)
    if kind == 'string' then
        return quoted(v)
    elseif kind == 'number' then
        return plans.numberText(v)
    elseif kind == 'boolean' then
        return tostring(v)
    elseif kind ~= 'table' then
        error(string.format('a %s cannot be saved', kind), 0)
    end

    if depth >= plans.MAX_DEPTH then
        error('the plan is nested too deeply', 0)
    end

    local count = 0
    while v[count + 1] ~= nil do
        count = count + 1
    end

    local keys = {}
    for k in pairs(v) do
        local listed = type(k) == 'number' and k >= 1 and k <= count and k == math.floor(k)
        if not listed then
            if type(k) ~= 'string' and type(k) ~= 'number' then
                error('a table key that is not a text or a number cannot be saved', 0)
            end

            keys[#keys + 1] = k
        end
    end

    table.sort(keys, keyOrder)
    local parts = {}
    for i = 1, count do
        parts[#parts + 1] = valueText(v[i], depth + 1, false)
    end

    for _, k in ipairs(keys) do
        local key = string.format('[%s]', type(k) == 'number' and plans.numberText(k) or quoted(k))
        if type(k) == 'string' and string.match(k, '^[%a_][%w_]*$') and not luaWords[k] then
            key = k
        end

        parts[#parts + 1] = string.format('%s=%s', key, valueText(v[k], depth + 1, false))
    end

    if top and #parts > 0 then
        return string.format('{\n    %s,\n}', table.concat(parts, ',\n    '))
    end

    return string.format('{%s}', table.concat(parts, ','))
end

-- The text of a plain value, or nil and why
plans.text = function(v, top)
    local ok, text = pcall(valueText, v, 0, top == true)
    if not ok then
        return nil, tostring(text)
    end

    return text
end

-----------------------------------
-- Reading such a text. Nothing is run: tables, texts, numbers, true and false are all there is
-----------------------------------
local escapes = { n = '\n', t = ' ', ['\\'] = '\\', ['"'] = '"', ['\''] = '\'' }

local function skipBlank(st)
    while true do
        local _, last = string.find(st.text, '^%s+', st.pos)
        if last then
            st.pos = last + 1
        end

        if string.find(st.text, '^%-%-', st.pos) then
            local newline = string.find(st.text, '\n', st.pos, true)
            st.pos = newline and newline + 1 or #st.text + 1
        elseif not last then
            return
        end
    end
end

local function expect(st, ch)
    skipBlank(st)
    if string.sub(st.text, st.pos, st.pos) ~= ch then
        error(string.format('%s was expected at character %d', ch, st.pos), 0)
    end

    st.pos = st.pos + 1
end

local function readString(st)
    local quote = string.sub(st.text, st.pos, st.pos)
    local out, at = {}, st.pos + 1
    while true do
        local stop = string.find(st.text, '[\\"\'\n]', at)
        if not stop then
            error(string.format('the text that starts at character %d has no end', st.pos), 0)
        end

        local ch = string.sub(st.text, stop, stop)
        out[#out + 1] = string.sub(st.text, at, stop - 1)
        if ch == '\n' then
            error(string.format('the text that starts at character %d has no end', st.pos), 0)
        elseif ch == quote then
            st.pos = stop + 1
            break
        elseif ch ~= '\\' then
            out[#out + 1] = ch
            at = stop + 1
        else
            local digits = string.match(st.text, '^%d%d?%d?', stop + 1)
            local plain = escapes[string.sub(st.text, stop + 1, stop + 1)]
            if digits and tonumber(digits) <= 255 then
                out[#out + 1] = string.char(tonumber(digits))
                at = stop + 1 + #digits
            elseif plain then
                out[#out + 1] = plain
                at = stop + 2
            else
                error(string.format('an unknown \\ code at character %d', stop), 0)
            end
        end
    end

    local text = table.concat(out)
    if #text > plans.MAX_STRING then
        error(string.format('a text is longer than %d characters', plans.MAX_STRING), 0)
    end

    return text
end

local function readValue(st, depth)
    skipBlank(st)
    st.nodes = st.nodes + 1
    if st.nodes > plans.MAX_NODES then
        error('the text holds too much', 0)
    end

    local ch = string.sub(st.text, st.pos, st.pos)
    if ch == '"' or ch == '\'' then
        return readString(st)
    end

    if ch ~= '{' then
        local number = string.match(st.text, '^%-?%d+%.?%d*', st.pos)
        local word = string.match(st.text, '^%a+', st.pos)
        if number then
            st.pos = st.pos + #number
            return tonumber(number)
        elseif word == 'true' or word == 'false' then
            st.pos = st.pos + #word
            return word == 'true'
        end

        error(string.format('a value was expected at character %d', st.pos), 0)
    end

    if depth >= plans.MAX_DEPTH then
        error('the text is nested too deeply', 0)
    end

    st.pos = st.pos + 1
    local out, count = {}, 0
    while true do
        skipBlank(st)
        ch = string.sub(st.text, st.pos, st.pos)
        if ch == '}' then
            st.pos = st.pos + 1
            return out
        end

        local key = nil
        local word, after = string.match(st.text, '^([%a_][%w_]*)%s*=()', st.pos)
        if ch == '[' then
            st.pos = st.pos + 1
            key = readValue(st, depth + 1)
            if type(key) ~= 'string' and type(key) ~= 'number' then
                error(string.format('a key must be a text or a number (character %d)', st.pos), 0)
            end

            expect(st, ']')
            expect(st, '=')
        elseif word and string.sub(st.text, after, after) ~= '=' then
            key = word
            st.pos = after
        end

        local value = readValue(st, depth + 1)
        if key == nil then
            count = count + 1
            out[count] = value
        else
            out[key] = value
        end

        skipBlank(st)
        ch = string.sub(st.text, st.pos, st.pos)
        if ch == ',' or ch == ';' then
            st.pos = st.pos + 1
        elseif ch ~= '}' then
            error(string.format('a comma or } was expected at character %d', st.pos), 0)
        end
    end
end

-- The value a text describes, or nil and why. A leading 'return' is allowed (a file written as Lua).
plans.read = function(text)
    if type(text) ~= 'string' then
        return nil, 'there is no text'
    end

    if #text > plans.MAX_TEXT then
        return nil, string.format('the text is longer than %d characters', plans.MAX_TEXT)
    end

    local st = { text = text, pos = 1, nodes = 0 }
    skipBlank(st)
    local _, word = string.find(text, '^return%s', st.pos)
    if word then
        st.pos = word + 1
    end

    local ok, value = pcall(readValue, st, 0)
    if not ok then
        return nil, tostring(value)
    end

    skipBlank(st)
    if st.pos <= #text then
        return nil, string.format('there is text left over at character %d', st.pos)
    end

    return value
end

-----------------------------------
-- A plan made safe: only what a plan holds, of the right kind and size
-----------------------------------
-- A name the player chooses: one word of letters and digits, in lower case; nil for anything else
plans.word = function(v, max)
    if type(v) ~= 'string' then
        return nil
    end

    local word = string.lower(v)
    if #word > (max or plans.NAME_MAX) or not string.match(word, '^[a-z0-9]+$') then
        return nil
    end

    return word
end

-- A member's name in lower case, or a slot of the plan ('#2.3': party 2, place 3); nil for anything else
plans.who = function(v)
    if type(v) ~= 'string' or #v > 15 then
        return nil
    end

    local who = string.lower(v)
    if string.match(who, '^[a-z]+$') or string.match(who, '^#[1-3]%.[1-6]$') then
        return who
    end

    return nil
end

-- One line of plain text, at most max characters; nil when nothing is left
plans.line = function(v, max)
    if type(v) ~= 'string' then
        return nil
    end

    local line = string.gsub(string.gsub(v, '[^\32-\126]', ' '), '%s+', ' ')
    line = string.sub(string.gsub(line, '^ ', ''), 1, max)
    line = string.gsub(line, ' $', '')
    if line == '' then
        return nil
    end

    return line
end

-- Is this a name Windows keeps for a device? With any ending it still is one: "con.plan.txt" is the console (reading it
-- waits for a key in the server's window), "nul.plan.txt" is nowhere. Never the name of a share file
plans.DEVICES = { con = true, nul = true, prn = true, aux = true }
plans.deviceName = function(name)
    local key = string.lower(tostring(name or ''))
    return plans.DEVICES[key] == true or string.match(key, '^com[1-9]$') ~= nil or string.match(key, '^lpt[1-9]$') ~= nil
end

-- (2026-12-15, the owner: "the plan should have a default - so that reversing a tactic returns to the plan's defaults";
-- "there's no separate hidden default state. Everything needs to be exposed and understandable") The Defaults of a plan
-- (plan.defaultCalls): an ordered list of calls that says how the alliance stands when no tactic is on. It always starts with
-- one row of each kind below, for everyone: the player changes them (follow -> to marks, assist on -> off ...) but never
-- removes them; a plan read without one gets a new plan's row there. The player's own rows follow ("pt2 to ledge", "hold
-- 2hr", "pt3 assist off"). Nothing else is in force unless a row says so. Applied at form, at a plan loaded or started, and
-- by "reset all" (alliance_calls.lua C.applyDefaults); a tactic turned off gives back to them what it changed.
-- (2026-12-16, the owner; 2026-12-17: nothing is in force that no row shows) twelve rows, for everyone, in the order things happen:
-- Follow me, Join fights, Engage distance, where they stand in a fight (Tank, Melee and Ranged position, Ranged spacing), Wait for Raise, After a Raise, Weakness, Rest between fights, Rest in fights ("Sleep adds" was one until the switch went, 2026-12-16). A value for each member (alliance_calls.lua C.restore makes them), which bots.lua reads before
-- the player's own setting (!squad follow, engage, defend, getup, idlerest: with plans those words change these rows)
plans.BASE =
{
    { new = 'follow', kind = 'place', about = 'Follow me: follow, follow close | far, stay (position here), to marks, to <mark> or layout <name>' },
    -- (2026-12-17, the owner) one row with Defend the party in it; the third row says how far they go
    { new = 'join defend', kind = 'join', about = 'Join fights: join defend (with me, or if attacked) | join me (with me only) | join order (on my order)' },
    { new = 'engagedist 20', kind = 'engagedist', about = 'Engage distance: engage distance <5-60> (yalms from their mark, the camp, else me)' },
    -- (2026-12-17, the owner) where they stand in a fight, by what each does at that moment (alliance_stand.lua)
    { new = 'tankpos front', kind = 'tankpos', about = 'Tank position: tankpos front (in front of it, where the fight is) | tankpos <mark>' },
    { new = 'meleepos behind', kind = 'meleepos', about = 'Melee position: meleepos any | behind | side | front (those up close)' },
    { new = 'rangedpos any', kind = 'rangedpos', about = 'Ranged position: rangedpos any | behind | side | front (those who stand back, at their Range)' },
    { new = 'spacing 3', kind = 'spacing', about = 'Ranged spacing: spacing <0-20> (yalms between those who stand back; 0 = close together)' },
    -- (2026-12-17) a member that fell: how long it waits for a Raise, when it gets up, what it does while it is weakened
    { new = 'raisewait 3', kind = 'raisewait', about = 'Wait for Raise: raisewait <minutes>, then to its Home Point (0 = at once)' },
    -- (2026-12-16, glue: at once, as the release in a party; when safe is the release's default only in an alliance, and
    -- plans.check proposes it there)
    { new = 'getup now', kind = 'getup', about = 'After a Raise: getup now | safe | call' },
    { new = 'weakness rest', kind = 'weakness', about = 'Weakness: weakness rest | act (after a Raise, until it is over)' },
    { new = 'rest 100', kind = 'rest', about = 'Rest between fights: rest off or rest <10-100> (below that HP or MP %)' },
    -- (2026-12-16, F5: the owner) Rest in fights is a row of the Defaults too (it was a member's own value): off, as the release
    { new = 'restfight off', kind = 'restfight', about = 'Rest in fights: restfight off or restfight <10-100> (below that MP %)' },
}
plans.NOTHING_ELSE = 'Nothing else is in force unless a row above says so: no holds, no primary target, no support, no burst element.'

-- which of the base rows a call is (its place in plans.BASE), told from its words alone: nil for any other call (one with a who in front is
-- never a base row). (code review 2026-12-15) "to off" and "layout off" are not ("follow" is), as the launcher reads them
-- (launcher_plans.py base_kind)
plans.BASE_WORDS =
{
    ['follow'] = 'place', ['follow normal'] = 'place', ['follow close'] = 'place', ['follow far'] = 'place', ['stay'] = 'place', ['to marks'] = 'place',
    ['join defend'] = 'join', ['join me'] = 'join', ['join order'] = 'join',
    ['getup safe'] = 'getup', ['getup now'] = 'getup', ['getup call'] = 'getup',
    ['weakness rest'] = 'weakness', ['weakness act'] = 'weakness',
    ['rest off'] = 'rest', ['restfight off'] = 'restfight',
}
plans.DIRECTIONS = { any = true, behind = true, side = true, front = true }
plans.REST_LOW, plans.REST_HIGH = 10, 100 -- (% of Rest between fights and Rest in fights: alliance_calls.lua C.REST)

-- (2026-12-16) the place of the base row of this kind in a plan's Defaults (1 to 12), or nil
plans.baseAt = function(kind)
    for n, row in ipairs(plans.BASE) do
        if row.kind == kind then
            return n
        end
    end

    return nil
end

plans.baseOf = function(call)
    if call == 'to off' or call == 'layout off' then
        return nil
    elseif string.match(call, '^to [%w]+$') or string.match(call, '^layout [%w]+$') then
        return plans.baseAt('place')
    elseif string.match(call, '^tankpos [%w]+$') then
        return plans.baseAt('tankpos')
    end

    local stands, direction = string.match(call, '^(%a+pos) (%a+)$')
    if (stands == 'meleepos' or stands == 'rangedpos') and plans.DIRECTIONS[direction] then
        return plans.baseAt(stands)
    end

    local spacing = tonumber(string.match(call, '^spacing (%d+)$'))
    if spacing ~= nil and spacing <= 20 then
        return plans.baseAt('spacing')
    end

    -- (2026-12-17) "rest 80", "restfight 50": from 10 to 100 %
    local word, below = string.match(call, '^(rest%a*) (%d+)$')
    below = tonumber(below)
    if below ~= nil and below >= plans.REST_LOW and below <= plans.REST_HIGH then
        return (word == 'rest' or word == 'restfight') and plans.baseAt(word) or nil
    end

    local yalms = tonumber(string.match(call, '^engagedist (%d+)$'))
    if yalms ~= nil and yalms >= 5 and yalms <= 60 then
        return plans.baseAt('engagedist')
    end

    local minutes = tonumber(string.match(call, '^raisewait (%d+)$'))
    if minutes ~= nil and minutes >= 0 and minutes <= 999 then
        return plans.baseAt('raisewait')
    end

    local kind = plans.BASE_WORDS[call]
    return kind ~= nil and plans.baseAt(kind) or nil
end

-- (code review 2026-12-15) what a row of a list of calls says, as one who and kind (alliance_calls.lua C.rowKey: one row per
-- who and kind), or nil: a call with no such rule, or the calls not loaded here
plans.rowKey = function(call)
    local calls = rawget(xi.alliance, 'calls')
    if type(calls) ~= 'table' or type(calls.rowKey) ~= 'function' then
        return nil
    end

    local ok, key = pcall(calls.rowKey, call)
    return ok and key or nil
end

-- (second review 2026-12-15) two hold rows for the same who add up ("pt2 hold melee" and "pt2 hold magic" are "pt2 hold"):
-- the row they make together, or nil when they do not add up (one ends a hold, or the first holds all of it already)
plans.mergeHold = function(had, call)
    local calls = rawget(xi.alliance, 'calls')
    if type(calls) ~= 'table' or type(calls.rowKey) ~= 'function' then
        return nil
    end

    local okA, keyA, kindA, heldA, whoA = pcall(calls.rowKey, had)
    local okB, keyB, _, heldB = pcall(calls.rowKey, call)
    if
        not okA or
        not okB or
        keyA == nil or
        keyA ~= keyB or
        kindA ~= 'hold' or
        heldA == nil or
        heldB == nil or
        heldA == 'all' or
        heldA == heldB
    then
        return nil
    end

    return whoA ~= '' and string.format('%s hold', whoA) or 'hold'
end

-- the Defaults of a plan, cleaned: the three base rows first (the first of each kind found, else a new plan's), then the
-- other rows in order, each once, at most plans.DEFAULT_CALLS in all. (code review 2026-12-15) One row per who and kind:
-- a second row of a base kind for everyone ("assist off" after "assist on", "stay" beside "follow"), or a row of the who
-- and kind of an earlier one, is left out, and `left` says so, as for a row past the twelfth
-- (2026-12-16) is this call a word of the sleep adds switch that is gone ("sleep adds", "sleep adds off", "keep asleep", "keep
-- asleep adds", any who in front)? alliance_calls.lua C.sleepWords, or the plain words when that file is not loaded. -> 'on',
-- 'off' or nil
plans.sleepWords = function(call)
    local calls = rawget(xi.alliance, 'calls')
    if type(calls) == 'table' and type(calls.sleepWords) == 'function' then
        return calls.sleepWords(call)
    elseif string.match(call, 'sleep adds off$') then
        return 'off'
    elseif string.match(call, 'sleep adds$') or string.match(call, 'keep asleep$') or string.match(call, 'keep asleep adds$') then
        return 'on'
    end

    return nil
end

-- (review 2026-12-16) notes: a list the rows of a member's own settings that were left out go into (said to the player once).
-- (2026-12-16) gone: a list the rows of the sleep adds switch that is gone go into ("sleep adds", "sleep adds off": plans.clean)
plans.cleanDefaults = function(raw, left, notes, gone)
    local base, rest, seen = {}, {}, {}
    local function drop(call, why)
        if left ~= nil then
            left[#left + 1] = call ~= nil and string.format('the Defaults row %s (%s)', call, why) or 'a row of the Defaults'
        end
    end

    local calls = rawget(xi.alliance, 'calls')
    local notDefault = type(calls) == 'table' and type(calls.notDefault) == 'function' and calls.notDefault or nil
    for _, v in ipairs(type(raw) == 'table' and raw or {}) do
        local call = plans.callText(v)
        local at = call ~= nil and plans.baseOf(call) or nil
        local why = call ~= nil and at == nil and notDefault ~= nil and notDefault(call) or nil
        local sleepWords = call ~= nil and plans.sleepWords(call) or nil
        if call == nil then
            drop(nil)
        elseif sleepWords ~= nil then
            drop(call, 'sleep adds is no switch now')
            if gone ~= nil then
                gone[#gone + 1] = call
            end
        elseif why ~= nil and why ~= calls.BRING_ONCE then -- (2026-12-17: a bring row of a plan from before stays, shown with the reason)
            -- (review 2026-12-16) a member's own setting in the Defaults (a plan from a file, a share code, the launcher)
            drop(call, why)
            if notes ~= nil then
                notes[#notes + 1] = call
            end
        elseif at ~= nil and base[at] ~= nil and base[at] ~= call then
            drop(call, string.format('row %d says that for everyone: %s', at, base[at]))
        elseif at ~= nil then
            base[at] = call
        elseif not seen[call] then -- (the same row twice: once)
            rest[#rest + 1], seen[call] = call, true
        end
    end

    local out, keys = {}, {}
    for n, row in ipairs(plans.BASE) do
        out[n] = base[n] or row.new
        local key = plans.rowKey(out[n])
        if key ~= nil then
            keys[key] = n
        end
    end

    for _, call in ipairs(rest) do
        local key = plans.rowKey(call)
        local other = key ~= nil and keys[key] or nil
        local merged = other ~= nil and plans.mergeHold(out[other], call) or nil
        if merged ~= nil then
            out[other] = merged
        elseif other ~= nil then
            drop(call, string.format('row %d says that for them: %s', other, out[other]))
        elseif #out >= plans.DEFAULT_CALLS then
            drop(call, string.format('%d rows at most', plans.DEFAULT_CALLS))
        else
            out[#out + 1] = call
            if key ~= nil then
                keys[key] = #out
            end
        end
    end

    return out
end

-- (2026-12-16, F5; review 2026-12-16) Rest in fights as rows of the Defaults, from what each member of the plan had: valueOf(slot)
-- gives it (General made now: its own setting), else its slot's value for the job it holds there (a plan saved before). The base
-- row takes the value most members have (off when it ties), and each member that differs gets a row of its own, below the
-- player's own rows. Rows that do not fit (plans.DEFAULT_CALLS) are not made: those members keep the base row, and `notes`
-- (said to the player once) or `left` says who
plans.restRows = function(plan, left, valueOf, notes)
    local members, count = {}, {}
    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = plan.slots[party][place]
            local name = type(slot) == 'table' and slot.name or nil
            local s = type(slot) == 'table' and slot.job ~= nil and type(slot.s) == 'table' and slot.s[slot.job] or nil
            local rest = 0
            if name ~= nil and valueOf ~= nil then
                rest = tonumber(valueOf(slot)) or 0
            elseif name ~= nil then
                rest = type(s) == 'table' and tonumber(s.rest) or 0
            end

            rest = (rest >= plans.REST_LOW and rest <= plans.REST_HIGH) and math.floor(rest) or 0
            if name ~= nil and string.match(name, '^[a-z]+$') then
                members[#members + 1] = { name = name, rest = rest }
                count[rest] = (count[rest] or 0) + 1
            end
        end
    end

    local most = 0
    for rest, n in pairs(count) do
        if n > (count[most] or 0) or (n == (count[most] or 0) and most ~= 0 and rest < most) then
            most = rest
        end
    end

    local function call(rest)
        return rest > 0 and string.format('restfight %d', rest) or 'restfight off'
    end

    local baseAt = plans.baseAt('restfight')
    if #members > 0 and plan.defaultCalls[baseAt] == plans.BASE[baseAt].new then
        plan.defaultCalls[baseAt] = call(most)
    end

    local base = tonumber(string.match(plan.defaultCalls[baseAt] or '', '^restfight (%d+)$')) or 0
    local kept = {}
    for _, member in ipairs(members) do
        local row = member.rest ~= base and string.format('%s %s', member.name, call(member.rest)) or nil
        local key = row ~= nil and plans.rowKey(row) or nil
        for _, had in ipairs(key ~= nil and plan.defaultCalls or {}) do
            row = plans.rowKey(had) == key and nil or row
        end

        if row ~= nil and #plan.defaultCalls >= plans.DEFAULT_CALLS then
            kept[#kept + 1] = member.name
        elseif row ~= nil then
            plan.defaultCalls[#plan.defaultCalls + 1] = row
        end
    end

    if #kept > 0 then
        local line = string.format('Rest in fights: no room for a row of their own (%d rows at most), so %s keep the row for everyone (%s).',
            plans.DEFAULT_CALLS, table.concat(kept, ', '), call(base))
        local into = notes or left
        into[#into + 1] = line
    end
end

-- (review 2026-12-16) what plans.clean left out or decided that the player should hear once, said when the plan is put in use
-- (plans.use): [plan] = { line, ... }. Weak: a plan that is never used takes its notes with it
plans.notesOf = plans.notesOf or setmetatable({}, { __mode = 'k' })

plans.empty = function()
    return
    {
        lineup = { {}, {}, {} }, partyNames = {}, roles = {}, zones = {}, watchlists = {}, tactics = {},
        defaults = {}, macros = {}, cautions = {}, slots = { {}, {}, {} }, defaultCalls = plans.cleanDefaults({}),
        version = plans.PLAN_VERSION, rowOrder = plans.ROW_ORDER, attackWords = 1,
    }
end

-- A list of lines, cleaned: at most `most` entries of at most `max` characters, each once
local function lineList(raw, most, max, lower)
    local out, seen = {}, {}
    for _, v in ipairs(type(raw) == 'table' and raw or {}) do
        local line = plans.line(v, max)
        line = line and lower and string.lower(line) or line
        if line and not seen[line] and #out < most then
            out[#out + 1] = line
            seen[line] = true
        end
    end

    return out
end

-- (2026-12-15) one call of a tactic's list: a party chat line as the player types it after "/p ", in lower case, of
-- letters, digits, blanks and . ' - only (the panel's lines are cut at "|"); nil for anything else or over CALL_TEXT
-- characters (left out, never cut: a call cut short is another call)
plans.converted = plans.converted or 0
plans.callText = function(v)
    if type(v) ~= 'string' or #v > plans.CALL_TEXT * 2 then
        return nil
    end

    local line = string.lower(string.gsub(string.gsub(string.gsub(v, '%s+', ' '), '^ ', ''), ' $', ''))
    if
        line == '' or
        #line > plans.CALL_TEXT or
        not string.match(line, "^[a-z0-9 %.'%-]+$")
    then
        return nil
    end

    -- (2026-12-17) "rest on" of a plan from before is "rest 100" now: one spelling, so one row. plans.converted counts them: a
    -- store that had some is written back once (plans.restore)
    local now, n = string.gsub(line, '%f[%a](rest%a*) on$', function(word)
        return (word == 'rest' or word == 'restfight') and string.format('%s %d', word, plans.REST_HIGH) or nil
    end)
    if n > 0 and now ~= line and #now <= plans.CALL_TEXT then
        plans.converted = plans.converted + 1
        return now
    end

    -- (2026-12-17) the words of before for the row Join fights, one typed alone (a whole plan: plans.joinRows)
    local who, word = plans.oldJoin(line)
    if word ~= nil then
        return string.format('%sjoin %s', who, ({ order = 'order', off = 'me' })[word] or 'defend')
    end

    line = string.gsub(line, '%f[%a]engage distance (%d+)$', 'engagedist %1')
    local rows = plans.standWords(line, false)
    return rows ~= nil and rows[1] or line
end

-- (2026-12-17, the owner) the words of before for where they stand in a fight, as the rows of now: "side", "front", "spread 8", and in the
-- Defaults "stack" and "stand back 15" too (defaults: they are no rows there any more). -> a list of rows (empty: nothing is
-- left of it), what the check says about it ('gather', 'away' or nil); nil for any other call
plans.STAND_FRONT = { 'stand back %d+', 'stand back off', 'away %d+', 'away off', 'position %a+', 'spread %d+', 'spread off', 'stack off', 'side off',
    'front off', 'side', 'front', 'spread', 'stack' }
plans.standWords = function(line, defaults)
    local who, call = nil, nil
    for _, form in ipairs(plans.STAND_FRONT) do
        if call == nil then
            who, call = string.match(line, string.format('^(.-)(%s)$', form))
            call = (call ~= nil and (who == '' or string.sub(who, -1) == ' ')) and call or nil
        end
    end

    -- ("tankpos front", "meleepos side": rows of now)
    if call == nil or string.match(who, 'pos $') then
        return nil
    end

    local word, value = string.match(call, '^(%a+) ?(%w*)$')
    if word == nil or word == 'away' then -- ("stand back 15")
        if defaults then
            return {}, not string.match(call, ' off$') and 'away' or nil
        end

        return nil
    elseif word == 'stack' then
        if defaults then
            return { string.format('%sspacing %d', who, value == 'off' and 3 or 0) }, value ~= 'off' and 'gather' or nil
        end

        return nil
    elseif word == 'spread' then
        return { string.format('%sspacing %d', who, value == 'off' and 3 or math.min(20, tonumber(value) or 6)) }
    end

    local direction = word == 'position' and value or (value == 'off' and 'any' or word)
    direction = direction == 'normal' and 'any' or direction
    if not plans.DIRECTIONS[direction] then
        return nil
    elseif not defaults then
        return { string.format('%sposition %s', who, direction) }
    end

    return { string.format('%smeleepos %s', who, direction), string.format('%srangedpos %s', who, direction) }
end

-- does a member with this Range (the number kept) stand back? 0, auto: by its job ("PLD"), as bots_party.lua P.stayBack
plans.backByRange = function(range, job)
    local caster = type(xi.bots) == 'table' and type(xi.bots.CASTER) == 'table' and xi.bots.CASTER.rows or {}
    local byJob = false
    for id, name in ipairs(plans.JOBS) do
        byJob = byJob or (name == job and caster[id] ~= nil)
    end

    return (range or 0) > 1 or ((range or 0) == 0 and byJob)
end

-- (2026-12-17, review) a row with other words for some of its words: named(word) -> the new word, the same one, or nil (the row cannot be
-- said without it). names: the words in front of its call, which say who. -> the row, in two when it became too long (its names shared
-- between them), or nothing
plans.rowWords = function(row, names, named)
    local words, changed = {}, false
    for word in string.gmatch(row, '%S+') do
        local now = named(word)
        if now == nil then
            return {}
        end

        words[#words + 1], changed = now, changed or now ~= word
    end

    local line = table.concat(words, ' ')
    if not changed or #line <= plans.CALL_TEXT then
        return { changed and line or row }
    elseif names < 2 then
        return {}
    end

    local half, rest = math.floor(names / 2), table.concat(words, ' ', names + 1)
    return { string.format('%s %s', table.concat(words, ' ', 1, half), rest), string.format('%s %s', table.concat(words, ' ', half + 1, names), rest) }
end

-- every row of a plan's Defaults and of its tactics through plans.rowWords. named(word, narrow): narrow: the word stands where the row says
-- who, and is no party, job or role
plans.renameRows = function(plan, named)
    local calls = rawget(xi.alliance, 'calls')
    local function list(rows, most)
        local out = {}
        for _, row in ipairs(rows) do
            local okK, key, _, _, typed = pcall(type(calls) == 'table' and calls.rowKey or tostring, row, true)
            local who = okK and string.match(key or '', '^([^|]+)|') or ''
            local _, names = string.gsub(okK and typed or '', '%S+', '')
            local said = plans.rowWords(row, names, function(word)
                local inWho = string.find(string.format(' %s ', who), string.format(' %s ', word), 1, true) ~= nil
                return named(word, inWho and calls.whoStrength(word) == 3)
            end)
            for _, one in ipairs(said) do
                out[#out + 1] = #out < most and one or nil
            end
        end

        return out
    end

    plan.defaultCalls = list(plan.defaultCalls or {}, plans.DEFAULT_CALLS)
    for _, tactic in pairs(plan.tactics or {}) do
        tactic.on = list(tactic.on or {}, plans.TACTIC_CALLS)
    end
end

-- the rows of a shared plan name places ("slot12 meleepos side"): the place's member by name, once somebody sits there
plans.seatRows = function(plan)
    local found = false
    local lists = { plan.defaultCalls or {} }
    for _, tactic in pairs(plan.tactics or {}) do
        lists[#lists + 1] = type(tactic) == 'table' and tactic.on or nil
    end

    for _, rows in ipairs(lists) do
        for _, row in ipairs(rows) do
            found = found or string.find(row, 'slot%d%d') ~= nil
        end
    end

    if not found then
        return
    end

    plans.renameRows(plan, function(word)
        local party, place = string.match(word, '^slot([123])([1-6])$')
        local slot = party ~= nil and plan.slots[tonumber(party)][tonumber(place)] or nil
        return slot ~= nil and slot.name or word
    end)
end

-- (2026-12-17, the owner) the Position a member had of its own is a row of the Defaults now, read once: members with the same choice in
-- one row (as many names as a row takes). valueOf(slot): for General made now -> position, range, job; nil: from the slot's values for
-- the job it holds. was: what the check says
plans.POSITION_OLD = { [1] = 'behind', [2] = 'ta', [3] = 'withyou', [4] = 'tank', [5] = 'front', [6] = 'side', [7] = 'any' }
plans.ROW_NAMES = 9
plans.positionRows = function(plan, left, valueOf, was)
    local names, order, lost = {}, {}, {}
    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = plan.slots[party][place]
            local name = type(slot) == 'table' and slot.name or nil
            local s = type(slot) == 'table' and slot.job ~= nil and type(slot.s) == 'table' and slot.s[slot.job] or {}
            local pos, range, job = s.pos or 0, s.range or 0, type(slot) == 'table' and slot.job or nil
            if name ~= nil and valueOf ~= nil then
                pos, range, job = valueOf(slot)
            end

            local word = plans.POSITION_OLD[pos or 0]
            if name ~= nil and word ~= nil and string.match(name, '^[a-z]+$') then
                local call = string.format('%s %s', plans.backByRange(range, job) and 'rangedpos' or 'meleepos', word)
                names[call] = names[call] or {}
                if #names[call] == 0 then
                    order[#order + 1] = call
                end

                table.insert(names[call], name)
            elseif name ~= nil and (pos or 0) >= 100 then
                was.away = true
            end

            -- (2026-12-17, review: one that makes no row is named by the check: for another job than it plays in this plan, or of a
            -- place nobody has)
            for _, about in ipairs(plans.JOBS) do
                local values = type(slot) == 'table' and type(slot.s) == 'table' and slot.s[about] or {}
                local made = name ~= nil and about == job
                if not made and (plans.POSITION_OLD[values.pos or 0] ~= nil or (values.pos or 0) >= 100) and #lost < 12 then
                    lost[#lost + 1] = string.format('%s %s', name or string.format('slot%d%d', party, place), about)
                end

                values.pos = nil
            end
        end
    end

    local function keep(list, call)
        local row = string.format('%s %s', table.concat(list, ' '), call)
        if #plan.defaultCalls < plans.DEFAULT_CALLS then
            plan.defaultCalls[#plan.defaultCalls + 1] = row
            was.persons = true
        elseif left ~= nil then
            left[#left + 1] = string.format('the Defaults row %s (%d rows at most)', row, plans.DEFAULT_CALLS)
        end
    end

    for _, call in ipairs(order) do
        local list, length = {}, #call
        for _, name in ipairs(names[call]) do
            if #list >= plans.ROW_NAMES or length + #name + 1 > plans.CALL_TEXT then
                keep(list, call)
                list, length = {}, #call
            end

            list[#list + 1], length = name, length + #name + 1
        end

        keep(list, call)
    end

    was.lost = #lost > 0 and table.concat(lost, ',') or nil
end

-- (2026-12-17) the Attack words of a tactic from before (plan.attackWords is not set): "on" is Melee, "off" ended the hits alone. For a
-- Ranger or a Corsair (the job, or the name of a member whose slot asks for that job) both are Ranged; another "off" stays Off,
-- which ends its shots too, and the check says so (was.shots)
plans.attackRow = function(plan, call, was)
    local who, word = string.match(call, '^(.-)autoattack (%a+)$')
    if word ~= 'on' and word ~= 'off' then
        return call
    end

    local shooter = false
    for name in string.gmatch(who, '%a+') do
        shooter = shooter or name == 'rng' or name == 'cor'
        for party = 1, 3 do
            for _, slot in pairs(plan.slots[party]) do
                shooter = shooter or (slot.name == name and (slot.job == 'RNG' or slot.job == 'COR'))
            end
        end
    end

    was.shots = was.shots or (word == 'off' and not shooter)
    return string.format('%sautoattack %s', who, (shooter and 'ranged') or (word == 'on' and 'melee') or 'off')
end

-- the Defaults of a plan from before in the rows of now. was: what the check says ({ gather = true, away = true })
plans.standRows = function(raw, was)
    local out, changed = {}, false
    for _, row in ipairs(raw) do
        local rows, what = nil, nil
        if type(row) == 'string' then
            rows, what = plans.standWords(string.lower(row), true)
        end

        changed = changed or rows ~= nil
        for _, one in ipairs(rows or { row }) do
            out[#out + 1] = one
        end

        if what ~= nil then
            was[what] = true
        end
    end

    plans.converted = plans.converted + (changed and 1 or 0)
    return changed and out or raw
end

-- (2026-12-17) a call of before for Join fights or Defend the party: -> what stands in front of it ('' or 'pt2 '), and 'engage',
-- 'first', 'order' (join) or 'on', 'off' (defend); nil for any other call
plans.OLD_JOIN = { ['join engage'] = 'engage', ['join first'] = 'first', ['assist on'] = 'engage', ['assist off'] = 'order',
                   ['defend on'] = 'on', ['defend off'] = 'off' }
plans.oldJoin = function(line)
    local who, call = string.match(line, '^(.-)(%a+ %a+)$')
    local word = plans.OLD_JOIN[call or '']
    if word == nil or (who ~= '' and string.sub(who, -1) ~= ' ') then
        return nil
    end

    return who, word
end

-- one row of a list as Join fights said it before: -> its who ('' or 'pt2 '), and 'engage', 'first', 'order' (join) or 'on', 'off'
-- (defend); nil for any other call
local function joinWord(row)
    local who, word = plans.oldJoin(row)
    if word == nil and string.match(row, 'join order$') then
        who = string.match(row, '^(.-)join order$')
        word = (who == '' or string.sub(who, -1) == ' ') and 'order' or nil
    end

    return word ~= nil and who or nil, word
end

-- what the rows of a list say about joining and defending, by who ('' everyone), the first of each: -> { join = { [who] = word },
-- defend = { [who] = 'on' | 'off' }, orders = { who, ... } (the rows "join order" that name somebody) }. The words of now count too
plans.joinSaid = function(list)
    local out = { join = {}, defend = {}, orders = {} }
    for _, v in ipairs(type(list) == 'table' and list or {}) do
        local row = type(v) == 'string' and string.lower(v) or ''
        local who, word = joinWord(row)
        local nowWho, now = string.match(row, '^(.-)join (%a+)$')
        if word == 'on' or word == 'off' then
            out.defend[who] = out.defend[who] or word
        elseif word ~= nil then
            if word == 'order' and who ~= '' and out.join[who] == nil then
                out.orders[#out.orders + 1] = who
            end

            out.join[who] = out.join[who] or word
        elseif now == 'me' or now == 'defend' then
            out.join[nowWho] = out.join[nowWho] or 'engage'
            out.defend[nowWho] = out.defend[nowWho] or (now == 'me' and 'off' or 'on')
        end
    end

    return out
end

-- (2026-12-17, the owner) a list of calls from before, when Join fights and Defend the party were two rows, as one kind: joined when
-- you engage (or after your first hit) and defending -> "join defend", not defending -> "join me", on your order -> "join
-- order". A row of one of them takes the other's value from the row of the same who, else from the row for everyone, else (a
-- tactic) from the plan's Defaults (base: plans.joinSaid of them; nil for the Defaults themselves).
-- (review) The first row that names a member decides, so the rows go in this order: those down to the last "join order", the
-- defend rows, the other join rows, the rows for everyone: a tank of party 2 with "pt2 join engage" and "tanks defend off" does
-- not defend, as before. A defend row for members on your order has nothing left to say and goes.
-- -> the list; was (the check says it): { first = "after my first hit" was said, back = somebody on your order fought back by
-- itself then, lone = such a defend row of a tactic went, cross = rows that may name the same member could not be told apart }
plans.joinRows = function(raw, base, was)
    local list, old, lastOrder = {}, false, 0
    for n, v in ipairs(raw) do
        list[n] = type(v) == 'string' and string.lower(v) or v
        local who, word = nil, nil
        if type(v) == 'string' then
            who, word = joinWord(list[n])
        end

        old = old or (word ~= nil and word ~= 'order')
        lastOrder = (word == 'order' and who ~= '') and n or lastOrder
    end

    if not old then
        return raw
    end

    plans.converted = plans.converted + 1
    local own = plans.joinSaid(list)
    local of = base or own
    local function said(key, who, default)
        return own[key][who] or own[key][''] or of[key][who] or of[key][''] or default
    end

    local function value(who)
        return said('defend', who, 'on') == 'on' and 'defend' or 'me'
    end

    local first, middle, last, everyone = {}, {}, {}, {}
    local at, seen, out = {}, {}, {}
    local function put(into, who, word)
        into[#into + 1] = string.format('%sjoin %s', who, word)
    end

    local joined, defended = {}, {} -- (the rows that name somebody, for was.cross)
    for n, row in ipairs(list) do
        local who, word = nil, nil
        if type(row) == 'string' then
            who, word = joinWord(row)
        end

        local defends = word == 'on' or word == 'off'
        local key = string.format('%s|%s', who or '', defends and 'defend' or 'join')
        if word == nil then
            out[#out + 1] = row
        else
            out[#out + 1] = ''
            at[#at + 1] = #out
        end

        if word == nil or seen[key] then
            -- (another call, or a second one of the same who, which never counted)
        elseif word == 'order' then
            was.back = was.back or said('defend', who, 'on') == 'on'
            put(who == '' and everyone or first, who, 'order')
        elseif not defends then
            was.first = was.first or word == 'first'
            joined[#joined + 1] = who ~= '' and own.defend[who] == nil and who or nil
            if who == '' or n < lastOrder then
                put(who == '' and everyone or first, who, value(who))
            elseif own.defend[who] == nil then
                put(last, who, value(who))
            end
        elseif own.join[who] ~= nil then
            -- (with a join row of the same who: one row; above the others unless that one stands down to the last order)
            local joinAt = nil
            for i, one in ipairs(list) do
                local oneWho, oneWord = joinWord(type(one) == 'string' and one or '')
                joinAt = joinAt or (oneWho == who and oneWord ~= 'on' and oneWord ~= 'off' and i or nil)
            end

            if who ~= '' and own.join[who] ~= 'order' and joinAt > lastOrder then
                put(middle, who, value(who))
            end
        elseif said('join', who, 'engage') == 'order' then
            was.lone = was.lone or base ~= nil
            defended[#defended + 1] = who ~= '' and who or nil
        else
            -- (a tactic's row for everyone does not reach those the Defaults keep on your order)
            for _, waits in ipairs((who == '' and base ~= nil) and base.orders or {}) do
                if own.join[waits] == nil then
                    put(first, waits, 'order')
                end
            end

            put(who == '' and everyone or middle, who, word == 'on' and 'defend' or 'me')
            defended[#defended + 1] = (who ~= '' and lastOrder > 0) and who or nil
        end

        if word ~= nil then
            seen[key] = true
        end
    end

    for _, a in ipairs(joined) do
        for _, b in ipairs(defended) do
            local parties = string.match(a, '^pt%d $') ~= nil and string.match(b, '^pt%d $') ~= nil
            was.cross = was.cross or (a ~= b and not parties)
        end
    end

    local rows = {}
    for _, part in ipairs({ first, middle, last, everyone }) do
        for _, row in ipairs(part) do
            rows[#rows + 1] = row
        end
    end

    -- (into the places the old rows had; the Defaults' rows for everyone find their own: plans.cleanDefaults)
    local back, n = {}, 0
    for i, row in ipairs(out) do
        if i == at[n + 1] then
            n = n + 1
            back[#back + 1] = rows[n]
            for more = n + 1, i == at[#at] and #rows or 0 do
                back[#back + 1] = rows[more]
            end
        else
            back[#back + 1] = row
        end
    end

    return back
end

-- the Engage distance of the plan in use for everyone: the camp's number (squad.lua SQUAD_CAMPX.fightRadius)
plans.engageDistance = function(player)
    local rows = plans.working(player).defaultCalls or {}
    return tonumber(string.match(rows[plans.baseAt('engagedist')] or '', '^engagedist (%d+)$')) or 20
end

-- (2026-12-15) a tactic of a plan: { about = what it is for, on = { call, ... } }: the calls it makes when it is turned on.
-- Turned off, it gives back to the plan's Defaults what they changed (the owner, the same day: no list for turning off; one
-- in a plan saved that day, "off", is dropped when it is read). A plan saved before holds the text only: it is what the
-- tactic is for, with no calls. The same limits for what is written and what is read; a call is in the list once (as the
-- launcher's plans window keeps them). base: what the plan's Defaults say about joining fights (plans.joinRows)
plans.cleanTactic = function(raw, left, name, gone, was, base)
    if type(raw) ~= 'table' then
        return { about = plans.line(raw, plans.TACTIC_ABOUT) or '', on = {} }
    end

    local out = { about = plans.line(raw.about, plans.TACTIC_ABOUT) or '', on = {}, pin = raw.pin == true or nil } -- (pin: on the orders bar)
    local seen = {}
    local calls = rawget(xi.alliance, 'calls')
    for _, v in ipairs(plans.joinRows(type(raw.on) == 'table' and raw.on or {}, base or plans.joinSaid({}), was or {})) do
        local call = plans.callText(v)
        local twice = call ~= nil and seen[call] == true -- (once is enough: a second one is not said)
        -- (2026-12-16) a word of the sleep adds switch that is gone: left out, and said (plans.clean)
        local sleepWords = call ~= nil and plans.sleepWords(call) or nil
        if sleepWords ~= nil then
            if gone ~= nil then
                gone[#gone + 1] = call
            end
        elseif call ~= nil and not twice and #out.on < plans.TACTIC_CALLS then
            seen[call] = true
            out.on[#out.on + 1] = call
        elseif not twice and left ~= nil then
            left[#left + 1] = string.format('a call of the tactic %s', tostring(name))
        end
    end

    return out
end

-- A copy of a plain value an older or newer file may hold, within a budget of entries; nil when it is anything else
local function plainCopy(v, depth, budget)
    local kind = type(v)
    local finite = kind == 'number' and v == v and math.abs(v) ~= math.huge
    if kind == 'boolean' or finite then
        return v
    elseif kind == 'string' then
        return #v <= plans.MAX_STRING and v or nil
    elseif kind ~= 'table' or depth > 5 then
        return nil
    end

    local out = {}
    for k, one in pairs(v) do
        budget.left = budget.left - 1
        local goodKey = type(k) == 'number' or (type(k) == 'string' and #k <= 32)
        if budget.left >= 0 and goodKey then
            out[k] = plainCopy(one, depth + 1, budget)
        end
    end

    return out
end

-- The marks, routes and layouts of one zone
local function cleanZone(raw, left, keepMore)
    local zone = { marks = {}, routes = {}, layouts = {} }
    local marks, routes, layouts = 0, 0, 0
    for name, at in pairs(type(raw.marks) == 'table' and raw.marks or {}) do
        local word = plans.word(name)
        local good = word and type(at) == 'table'
        for _, axis in ipairs({ 'x', 'y', 'z' }) do
            good = good and type(at[axis]) == 'number' and math.abs(at[axis]) < 100000
        end

        if good and marks < plans.MAX_MARKS then
            marks = marks + 1
            zone.marks[word] = { x = at.x, y = at.y, z = at.z }
            -- what else alliance_marks.lua keeps on a mark (numbers and switches), in your own saved plans only
            for key, v in pairs(keepMore and at or {}) do
                local plain = type(v) == 'boolean' or (type(v) == 'number' and math.abs(v) < 100000)
                local short = type(key) == 'string' and string.match(key, '^%a%w*$') and #key <= 12
                if short and plain then
                    zone.marks[word][key] = v
                end
            end
        else
            left[#left + 1] = string.format('the mark %s', tostring(name))
        end
    end

    for name, list in pairs(type(raw.routes) == 'table' and raw.routes or {}) do
        local word, route = plans.word(name), {}
        for _, mark in ipairs(type(list) == 'table' and list or {}) do
            route[#route + 1] = #route < 20 and plans.word(mark) or nil
        end

        if word and #route > 0 and routes < plans.MAX_MARKS / 2 then
            routes = routes + 1
            zone.routes[word] = route
        else
            left[#left + 1] = string.format('the route %s', tostring(name))
        end
    end

    for name, places in pairs(type(raw.layouts) == 'table' and raw.layouts or {}) do
        local word, layout = plans.word(name), {}
        for party = 1, 3 do
            layout[party] = type(places) == 'table' and plans.word(places[party]) or nil
        end

        if word and next(layout) ~= nil and layouts < plans.MAX_MARKS / 2 then
            layouts = layouts + 1
            zone.layouts[word] = layout
        else
            left[#left + 1] = string.format('the layout %s', tostring(name))
        end
    end

    -- (2026-12-14) each party's mark here ("To marks"); a plan from before has none and takes its first layout's
    -- (alliance_marks.lua, when the area is first read)
    if type(raw.assign) == 'table' then
        zone.assign = {}
        for party = 1, 3 do
            local mark = plans.word(raw.assign[party] or raw.assign[tostring(party)])
            zone.assign[party] = (mark ~= nil and zone.marks[mark] ~= nil) and mark or nil
        end
    end

    return zone
end

-- (2026-12-14, item 30) the Rule Set a slot names: 'auto' (the built-in rules: the Stock set, the Stock Alliance set in a
-- formed alliance), 'alliance' (the Stock Alliance set), a set of the player's own by reference { num, hash, job, name }
-- (hash: its id check number, squad_rulesets.lua R.idHash; it is followed when its number changes), or { set = n }: the
-- n-th Rule Set the plan carries (a shared plan). nil: the member keeps its own choice.
plans.cleanRs = function(raw, carried)
    if raw == 'auto' or raw == 'alliance' then
        return raw
    elseif type(raw) ~= 'table' then
        return nil
    end

    local n = tonumber(raw.set)
    if n ~= nil then
        return carried[n] ~= nil and { set = n } or nil
    end

    local num, hash = tonumber(raw.num), tonumber(raw.hash)
    local job = type(raw.job) == 'string' and string.upper(raw.job) or nil
    if
        num == nil or
        hash == nil or
        num < 1 or
        num ~= math.floor(num) or
        not jobIndex[job]
    then
        return nil
    end

    return { num = num, hash = hash, job = job, name = plans.line(raw.name, 40) }
end

-- (2026-12-16, plan format 2) a whole number from low to high, else nil
local function wholeIn(v, low, high)
    if type(v) ~= 'number' or v ~= math.floor(v) or v < low or v > high then
        return nil
    end

    return v
end

-- (2026-12-16, plan format 2) the fields a slot keeps for its member (the top of this file), read into `slot` from `raw`: the
-- gambit per main job (version 1's rs read into it for its job), the settings per main job, the After a Raise exception and
-- the party roles per main job. What is not of its kind is left out.
plans.cleanSlotV2 = function(slot, raw, carried)
    local gambits = {}
    for job, ref in pairs(type(raw.gambits) == 'table' and raw.gambits or {}) do
        local key = type(job) == 'string' and string.upper(job) or nil
        local clean = plans.cleanRs(ref, carried)
        if clean ~= nil and (jobIndex[key] or key == '-') then
            gambits[key] = clean
        end
    end

    -- (version 1: one rs, for the job of its set, else the slot's job; '-' when neither is known. (2026-12-16, review) it
    -- fills only a job with no entry of its own: plans.handChoice and plans.recordSets write the entry, and the rs of that job
    -- is dead from then on)
    if slot.rs ~= nil then
        local key = type(slot.rs) == 'table' and slot.rs.job or nil
        if
            key == nil and
            type(slot.rs) == 'table' and
            slot.rs.set ~= nil and
            carried[slot.rs.set] ~= nil
        then
            key = carried[slot.rs.set].job
        end

        key = key or slot.job or '-'
        if gambits[key] == nil then
            gambits[key] = slot.rs
        else
            slot.rs = nil
        end
    end

    slot.gambits = next(gambits) ~= nil and gambits or nil
    local settings = {}
    for job, s in pairs(type(raw.s) == 'table' and raw.s or {}) do
        local key = type(job) == 'string' and string.upper(job) or nil
        if jobIndex[key] and type(s) == 'table' then
            -- (sub: the support job it had on this main job, 'none' for none: alliance_members.lua S.followJob)
            local sub = type(s.sub) == 'string' and string.upper(s.sub) or nil
            local one =
            {
                sub    = sub == 'NONE' and 'none' or (jobIndex[sub] and sub ~= key and sub or nil),
                range  = wholeIn(s.range, 0, 6),
                attack = wholeIn(s.attack, 0, 5), -- (0 by job, 3 melee, 4 ranged, 5 off; 1 and 2: on and off of before)
                pos    = wholeIn(s.pos, 0, 7) or wholeIn(s.pos, 100, 120),
                rest   = wholeIn(s.rest, 0, 90),
                wait   = wholeIn(s.wait, -1, 10),
            }
            settings[key] = next(one) ~= nil and one or nil
        end
    end

    slot.s = next(settings) ~= nil and settings or nil
    slot.getup = (raw.getup == 'safe' or raw.getup == 'now' or raw.getup == 'call') and raw.getup or nil
    local proles = {}
    for job, letters in pairs(type(raw.proles) == 'table' and raw.proles or {}) do
        local key = type(job) == 'string' and string.upper(job) or nil
        if
            jobIndex[key] and
            type(letters) == 'string' and
            (letters == 'A' or string.match(letters, '^[TMCRH]+$')) and
            #letters <= 5
        then
            proles[key] = letters
        end
    end

    slot.proles = next(proles) ~= nil and proles or nil
    return slot
end

-- (2026-12-16, plan format 2) the camp's settings of a plan: the char var values of plans.CAMP_VARS and the kinds to pull
plans.cleanCamp = function(raw)
    if type(raw) ~= 'table' then
        return nil
    end

    local camp = {}
    for key in pairs(plans.CAMP_VARS) do
        camp[key] = wholeIn(raw[key], -1000, 100000)
    end

    camp.want = type(raw.want) == 'string' and #raw.want <= 300 and not string.find(raw.want, '[|%c]') and raw.want or nil
    return next(camp) ~= nil and camp or nil
end

-- raw: anything a file, a share code or the working plan gives. Returns a new plan and a list of what was left out.
-- keepMore: fields this version does not know are kept when they are plain data (your own saved plans; never an import).
plans.clean = function(raw, keepMore)
    local plan, left = plans.empty(), {}
    if type(raw) ~= 'table' then
        return plan, { 'everything (it is not a plan)' }
    end

    plan.name = plans.word(raw.name)
    -- (2026-12-16) plan format 2: General is the plan of that name (a plan a player saved as "general" before becomes it)
    plan.version = plans.PLAN_VERSION
    plan.general = plan.name == plans.GENERAL or nil
    plan.camp = plans.cleanCamp(raw.camp)
    -- (2026-12-14, items 30 and 31) the Rule Sets a shared plan carries: { job, name, rules = { wire text, ... } }, in the
    -- order its slots name them ({ set = n }). Read as text only; the Rule Set checks run when they are added to a store.
    local carried = {}
    for _, one in ipairs(type(raw.rulesets) == 'table' and raw.rulesets or {}) do
        local job = type(one) == 'table' and type(one.job) == 'string' and string.upper(one.job) or nil
        local rules = {}
        for _, text in ipairs(type(one) == 'table' and type(one.rules) == 'table' and one.rules or {}) do
            if
                type(text) == 'string' and
                #text <= plans.RULE_TEXT and
                #rules < plans.SET_RULES
            then
                rules[#rules + 1] = text
            end
        end

        if jobIndex[job] and #rules > 0 and #carried < plans.MAX_SETS then
            carried[#carried + 1] = { job = job, name = plans.line(one.name, 40) or job, rules = rules }
        else
            left[#left + 1] = 'a Rule Set it carried'
        end
    end

    plan.rulesets = #carried > 0 and carried or nil
    local lined = {}
    for party = 1, 3 do
        local names = type(raw.lineup) == 'table' and type(raw.lineup[party]) == 'table' and raw.lineup[party] or {}
        for _, v in ipairs(names) do
            local name = plans.who(v)
            if
                name and
                string.sub(name, 1, 1) ~= '#' and
                not lined[name] and
                #plan.lineup[party] < plans.PARTY_ROOM[party]
            then
                plan.lineup[party][#plan.lineup[party] + 1] = name
                lined[name] = party
            end
        end

        plan.partyNames[party] = type(raw.partyNames) == 'table' and plans.word(raw.partyNames[party]) or nil
        local slots = type(raw.slots) == 'table' and type(raw.slots[party]) == 'table' and raw.slots[party] or {}
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = slots[place]
            if type(slot) == 'table' then
                local name = plans.who(slot.name)
                local job = type(slot.job) == 'string' and string.upper(slot.job) or nil
                local sub = type(slot.sub) == 'string' and string.upper(slot.sub) or nil
                plan.slots[party][place] =
                {
                    job  = jobIndex[job] and job or nil,
                    sub  = jobIndex[job] and jobIndex[sub] and sub or nil,
                    need = plans.NEEDS[slot.need] and slot.need or nil,
                    name = name and lined[name] == party and name or nil,
                    auto = slot.auto == true or nil,
                    rs   = plans.cleanRs(slot.rs, carried),
                }
                plans.cleanSlotV2(plan.slots[party][place], slot, carried)
            end
        end
    end

    for _, role in ipairs(plans.ROLE_ORDER) do
        local out, seen = {}, {}
        for _, v in ipairs(type(raw.roles) == 'table' and type(raw.roles[role]) == 'table' and raw.roles[role] or {}) do
            local who = plans.who(v)
            if who and not seen[who] and #out < 18 then
                out[#out + 1] = who
                seen[who] = true
            end
        end

        plan.roles[role] = #out > 0 and out or nil
    end

    local zones = 0
    for zoneId, zone in pairs(type(raw.zones) == 'table' and raw.zones or {}) do
        if
            type(zoneId) == 'number' and
            zoneId == math.floor(zoneId) and
            zoneId >= 0 and
            zoneId < 1000 and
            type(zone) == 'table' and
            zones < plans.MAX_ZONES
        then
            local cleaned = cleanZone(zone, left, keepMore)
            if next(cleaned.marks) or next(cleaned.routes) or next(cleaned.layouts) then
                zones = zones + 1
                plan.zones[zoneId] = cleaned
            end
        else
            left[#left + 1] = string.format('the zone %s', tostring(zoneId))
        end
    end

    local lists = 0
    for name, list in pairs(type(raw.watchlists) == 'table' and raw.watchlists or {}) do
        local word = plans.word(name)
        if word and lists < 12 then
            lists = lists + 1
            plan.watchlists[word] = lineList(list, plans.MAX_LIST, 40, true)
        else
            left[#left + 1] = string.format('the watchlist %s', tostring(name))
        end
    end

    -- (2026-12-15) the Defaults. A plan saved before them that kept a party's Assist off ("!squad plan save" wrote
    -- defaults[party].assist = 0) says so in a row of its own now: the per-party value is not read any more
    local rows = {}
    for _, row in ipairs(type(raw.defaultCalls) == 'table' and raw.defaultCalls or {}) do
        rows[#rows + 1] = row
    end

    if type(raw.defaultCalls) ~= 'table' then
        for party = 1, 3 do
            local given = type(raw.defaults) == 'table' and type(raw.defaults[party]) == 'table' and raw.defaults[party] or {}
            if given.assist == 0 or given.assist == false then
                rows[#rows + 1] = string.format('pt%d assist off', party)
            end
        end
    end

    -- (2026-12-16) a party's own engage, defend and follow of plan format 1 (!squad engage first pt2, in a formed alliance:
    -- alliance_calls.lua C.value) are rows of the Defaults now, for that party ("pt2 join engage"); plan.defaults stays empty
    local v1Rows =
    {
        engage = { [1] = 'join engage', first = 'join engage', on = 'join engage', [2] = 'join first', normal = 'join first', off = 'join first' },
        defend = { [1] = 'defend on', [true] = 'defend on', on = 'defend on', [0] = 'defend off', [false] = 'defend off', off = 'defend off' },
        follow = { [0] = 'follow normal', normal = 'follow normal', [1] = 'follow close', close = 'follow close', near = 'follow close',
            [2] = 'follow far', far = 'follow far', loose = 'follow far' },
    }
    for party = 1, 3 do
        local given = type(raw.defaults) == 'table' and type(raw.defaults[party]) == 'table' and raw.defaults[party] or {}
        for _, key in ipairs({ 'engage', 'defend', 'follow' }) do
            local call = v1Rows[key][given[key]]
            if call ~= nil then
                rows[#rows + 1] = string.format('pt%d %s', party, call)
            end
        end

        if given.hold2hr and given.hold2hr ~= 0 then
            rows[#rows + 1] = string.format('pt%d hold 2hr', party)
        end
    end

    local tactics = 0
    local joinWas = {} -- (2026-12-17: plans.joinRows)
    local joinBase = plans.joinSaid(rows) -- (a tactic's old row takes what it does not say from the Defaults)
    local sleepGone = {} -- (2026-12-16: rows of the sleep adds switch that is gone, from the tactics and the Defaults)
    for name, about in pairs(type(raw.tactics) == 'table' and raw.tactics or {}) do
        local word = plans.word(name)
        if word and tactics < plans.MAX_TACTICS then
            tactics = tactics + 1
            plan.tactics[word] = plans.cleanTactic(about, left, word, sleepGone, joinWas, joinBase)
        else
            left[#left + 1] = string.format('the tactic %s', tostring(name))
        end
    end

    local ownSettings = {}
    -- (2026-12-17) Join fights and Defend the party are one row; the camp's Fight radius is the row Engage distance
    local radius = type(raw.camp) == 'table' and wholeIn(raw.camp.fight, 5, 20) or nil
    local hasDistance = false
    for _, row in ipairs(rows) do
        hasDistance = hasDistance or string.match(tostring(row), '^engagedist') ~= nil
    end

    if radius ~= nil and radius ~= 20 and not hasDistance then
        rows[#rows + 1] = string.format('engagedist %d', radius)
    end

    -- (2026-12-17, the owner: no hidden state) a plan saved before the rows Weakness and Wait for Raise gets them once: what its
    -- members did, a plain party acted on while weakened, an alliance rested; and 3 minutes. The check says so
    local weak = nil
    local filled = raw.parties == 3 or #plan.lineup[2] + #plan.lineup[3] > 0
    if type(raw.defaultCalls) == 'table' or type(raw.lineup) == 'table' or type(raw.slots) == 'table' then
        weak = filled and 'rest' or 'act'
        for _, row in ipairs(rows) do
            weak = not string.match(string.lower(tostring(row)), '^weakness %a+$') and weak or nil
        end
    end

    if weak ~= nil then
        rows[#rows + 1] = string.format('weakness %s', weak)
        plans.converted = plans.converted + 1
    end

    -- (2026-12-17, the owner) and where they stand in a fight: the four new rows are said once
    local placed = type(raw.defaultCalls) == 'table' or type(raw.lineup) == 'table' or type(raw.slots) == 'table'
    for _, row in ipairs(rows) do
        placed = placed and not string.match(string.lower(tostring(row)), '^tankpos %w+$')
    end

    rows = plans.standRows(rows, joinWas)
    if placed then
        joinWas.placed = true
        plans.converted = plans.converted + 1
    end

    plan.defaultCalls = plans.cleanDefaults(plans.joinRows(rows, nil, joinWas), left, ownSettings, sleepGone)
    plans.positionRows(plan, left, nil, joinWas)
    if joinWas.persons then
        plans.converted = plans.converted + 1
    end

    -- (review: what a member does "by job" is new too, once: the check names who hits or shoots otherwise now)
    joinWas.attack = placed and raw.attackWords ~= 1
    plan.attackWords = 1
    for _, tactic in pairs(raw.attackWords ~= 1 and plan.tactics or {}) do
        for n, call in ipairs(tactic.on) do
            tactic.on[n] = plans.attackRow(plan, call, joinWas)
        end
    end

    -- what the check says about it, until the player changes a Join fights row (plans.keepDefaults)
    local kept = type(raw.joinWas) == 'table' and raw.joinWas or {}
    plan.joinWas = { first = (joinWas.first or kept.first == true) or nil, back = (joinWas.back or kept.back == true) or nil,
        placed = (joinWas.placed or kept.placed == true) or nil, gather = (joinWas.gather or kept.gather == true) or nil,
        away = (joinWas.away or kept.away == true) or nil, persons = (joinWas.persons or kept.persons == true) or nil,
        shots = (joinWas.shots or kept.shots == true) or nil, attack = (joinWas.attack or kept.attack == true) or nil,
        lost = joinWas.lost or (type(kept.lost) == 'string' and #kept.lost <= 400 and string.match(kept.lost, '^[%w ,]+$')) or nil,
        lone = (joinWas.lone or kept.lone == true) or nil, cross = (joinWas.cross or kept.cross == true) or nil,
        weak = weak or ((kept.weak == 'act' or kept.weak == 'rest') and kept.weak or nil) }
    plan.joinWas = next(plan.joinWas) ~= nil and plan.joinWas or nil
    plan.defaults = {}
    local notes = {}
    if #ownSettings > 0 then
        notes[#notes + 1] = string.format('Left out of the plan\'s Defaults: %s (a member\'s own setting, Plan > Members: a tactic or an order changes it).',
            table.concat(ownSettings, ', '))
    end

    -- (2026-12-16) "sleep adds" is no switch any more: its rows went, and the player is told once; one who had it off is told
    -- that the Stock Alliance sets sleep adds by their rules now, and how to stop it
    local hadOff, listed, seen = false, {}, {}
    for _, call in ipairs(sleepGone) do
        hadOff = hadOff or string.match(call, ' off$') ~= nil
        if not seen[call] then
            seen[call] = true
            listed[#listed + 1] = call
        end
    end

    if #listed > 0 then
        notes[#notes + 1] = string.format('Left out of the plan: %s. Sleep adds is no switch now: Gambits rules sleep adds.',
            table.concat(listed, ', '))
    end

    if hadOff then
        notes[#notes + 1] = 'You had sleep adds off: Stock Alliance sets now sleep adds by their rules. To stop it, use a set without sleep rules, or edit them.'
    end

    -- (2026-12-16, F5) a plan saved before its rows were read from the top: the rows in the order that gives each member what
    -- it had, and its members' own Rest in fights as rows of the Defaults (plans.ROW_ORDER)
    plan.rowOrder = raw.rowOrder == plans.ROW_ORDER and plans.ROW_ORDER or nil
    local calls = rawget(xi.alliance, 'calls')
    if plan.rowOrder == nil and type(calls) == 'table' and type(calls.byOldRule) == 'function' then
        plan.defaultCalls = calls.byOldRule(plan.defaultCalls, #plans.BASE)
        for _, tactic in pairs(plan.tactics) do
            tactic.on = calls.byOldRule(tactic.on, 0)
        end

        plans.restRows(plan, left, nil, notes)
        plan.rowOrder = plans.ROW_ORDER
        -- (review 2026-12-16) with plans the rows decide Rest in fights: a slot's old value is read here only, never applied
        for party = 1, 3 do
            for _, slot in pairs(plan.slots[party]) do
                for _, values in pairs(type(slot) == 'table' and type(slot.s) == 'table' and slot.s or {}) do
                    values.rest = nil
                end
            end
        end
    end

    plans.notesOf[plan] = #notes > 0 and notes or nil

    plan.cleanse = type(raw.cleanse) == 'table' and lineList(raw.cleanse, plans.MAX_LIST, 24, true) or nil
    -- (2026-12-14) the Rule Sets of the slots are in force (set by plan load; plan new and breakup end it). Own plans only.
    plan.rsOn = keepMore and raw.rsOn == true or nil
    -- (2026-12-16, glue) the player's own party roles per main job (alliance_members.lua: !squad plan role me), as a slot's
    local own = {}
    for job, letters in pairs(type(raw.own) == 'table' and type(raw.own.proles) == 'table' and raw.own.proles or {}) do
        local key = type(job) == 'string' and string.upper(job) or nil
        if
            jobIndex[key] and
            type(letters) == 'string' and
            (letters == 'A' or string.match(letters, '^[TMCRH]+$')) and
            #letters <= 5
        then
            own[key] = letters
        end
    end

    plan.own = next(own) ~= nil and { proles = own } or nil
    -- (2026-12-16) whether the orders bar shows the Camp row (commands.camprow): true, false, or nil (never set)
    if type(raw.camprow) == 'boolean' then
        plan.camprow = raw.camprow
    end

    plan.macros = lineList(raw.macros, plans.MAX_LIST, 120, false)
    plan.cautions = lineList(raw.cautions, plans.MAX_LIST, 40, true)

    if keepMore then
        local budget = { left = 300 }
        for key, v in pairs(raw) do
            -- (a name or a cleanse order that was not taken above is not one: it is not kept as something unknown; nor is
            -- careful, the setting removed 2026-12-14: a plan saved before still carries it, and it is dropped here)
            local known = type(key) ~= 'string' or plan[key] ~= nil or key == 'name' or key == 'cleanse' or key == 'rsOn' or key == 'rulesets' or
                key == 'careful' or key == 'general' or key == 'camp' or key == 'version' or key == 'own' or key == 'joinWas' or key == 'attackWords'
            if not known and string.match(key, '^[%a_][%w_]*$') and #key <= 24 then
                plan[key] = plainCopy(v, 1, budget)
            end
        end
    end

    return plan, left
end

-----------------------------------
-- Slots: what each place of a party needs, and who sits in it
-----------------------------------
-- How well a member (info = { job = 'WHM', sub = 'BLM' }, or nil when it is not known) fits a slot:
-- 4 job and support job, 3 job, 2 its kind (healer, tank), 1 the slot takes anyone, 0 it does not fit
plans.fit = function(slot, info)
    if slot.job == nil and (slot.need == nil or slot.need == 'any') then
        return 1
    end

    if info == nil or info.job == nil then
        return 0
    end

    if slot.job ~= nil then
        if slot.job ~= info.job then
            return 0
        end

        return slot.sub ~= nil and slot.sub == info.sub and 4 or 3
    end

    return plans.NEEDS[slot.need][info.job] and 2 or 0
end

-- What a slot needs, in words: 'WHM/BLM', 'any healer', 'anyone'
plans.needText = function(slot)
    if slot.job ~= nil then
        return slot.sub ~= nil and string.format('%s/%s', slot.job, slot.sub) or slot.job
    end

    if slot.need == 'healer' or slot.need == 'tank' then
        return string.format('any %s', slot.need)
    end

    return 'anyone'
end

-- The party and place a lined-up member sits in; nil when it has none
plans.slotOf = function(plan, name)
    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = plan.slots[party][place]
            if slot ~= nil and slot.name == name then
                return party, place
            end
        end
    end

    return nil
end

-- Brings the slots in step with the line-up, in place: a member that left the line-up frees its slot, a member without
-- a slot takes the open one that fits it best (else a new one), and a '#2.3' in a role list becomes the
-- name of the member that now sits there. infoOf(name) -> { job, sub } or nil.
-- (2026-12-16, review) a member's own values (plans.MEMBER_KEYS: its settings, gambits, party roles, After a Raise) leave a
-- place with it: a member moved to another party takes them to its new place, one that left the line-up takes them nowhere
-- (it is new to the plan when it comes back, and starts with what it has then). Only a place nobody sat in keeps what it holds
-- for whoever fills it (a shared plan's places, from an import: those hold no name, so no name ever leaves them).
plans.MEMBER_KEYS = { 's', 'gambits', 'proles', 'getup', 'rs' }
plans.syncSlots = function(plan, infoOf)
    plan.slots = type(plan.slots) == 'table' and plan.slots or {}
    plan.lineup = type(plan.lineup) == 'table' and plan.lineup or {}
    local leaving, seatedIn = {}, {}
    for party = 1, 3 do
        plan.slots[party] = plan.slots[party] or {}
        plan.lineup[party] = plan.lineup[party] or {}
        local slots, lined, seated = plan.slots[party], {}, {}
        seatedIn[party] = seated
        for _, name in ipairs(plan.lineup[party]) do
            lined[name] = true
        end

        for place = 1, plans.PARTY_ROOM[party] do
            local slot = slots[place]
            local name = slot ~= nil and slot.name or nil
            if name ~= nil and lined[name] and not seated[name] then
                seated[name] = true
            elseif name ~= nil then
                local values = {}
                for _, key in ipairs(plans.MEMBER_KEYS) do
                    values[key], slot[key] = slot[key], nil
                end

                leaving[name] = values
                slot.name = nil
                if slot.auto then
                    slots[place] = nil
                end
            end
        end
    end

    for party = 1, 3 do
        local slots, seated = plan.slots[party], seatedIn[party]
        for _, name in ipairs(plan.lineup[party]) do
            if not seated[name] then
                local info = infoOf ~= nil and infoOf(name) or nil
                local best, bestFit, free = nil, -1, nil
                for place = plans.PARTY_ROOM[party], 1, -1 do
                    local slot = slots[place]
                    if slot == nil then
                        free = place
                    elseif slot.name == nil and plans.fit(slot, info) >= bestFit then
                        best, bestFit = place, plans.fit(slot, info)
                    end
                end

                -- a slot that asks for another job is taken only when the party has no place left
                if (best == nil or bestFit == 0) and free ~= nil then
                    best = free
                    slots[best] = { auto = true, job = info and info.job or nil, sub = info and info.sub or nil }
                end

                if best ~= nil then
                    slots[best].name = name
                    seated[name] = true
                    -- (a member moved here from another place: its own values come with it, over what the place held)
                    for key, value in pairs(leaving[name] or {}) do
                        slots[best][key] = value
                    end
                end
            end
        end
    end

    for _, list in pairs(type(plan.roles) == 'table' and plan.roles or {}) do
        local seen = {}
        for _, who in ipairs(list) do
            seen[who] = true
        end

        for i = #list, 1, -1 do
            local party, place = string.match(list[i], '^#(%d)%.(%d)$')
            local slot = party and plan.slots[tonumber(party)][tonumber(place)] or nil
            local name = slot ~= nil and slot.name or nil
            if name ~= nil and seen[name] then
                table.remove(list, i)
            elseif name ~= nil then
                list[i] = name
                seen[name] = true
            end
        end
    end

    plans.seatRows(plan)
end

-- The plan as it is shared: no line-up, no names. Roles name slots, and every slot says what it needs.
-- infoOf(name) -> { job, sub, party } or nil for a member that is not out.
-- (2026-12-14, item 30: "export everything") setsOf(ref) -> { job, name, rules = { wire text } } for a set of the player's
-- own that a slot names, or nil when it is gone: the plan carries one copy of each (built-in sets go by name), and the slots
-- point at it ({ set = n }). Returns the share and the names of the sets it could not carry.
plans.toShare = function(plan, infoOf, setsOf)
    local share = plans.clean(plan, false)
    local carried, byRef, lost = share.rulesets or {}, {}, {}
    local lostSeen = {}
    -- (2026-12-16, plan format 2) a set of the player's own, as the share names it: the copy it carries, or nil (lost)
    local function carry(ref)
        if type(ref) ~= 'table' or ref.num == nil then
            return ref
        end

        local key = string.format('%d/%d', ref.num, ref.hash)
        local copy = byRef[key] == nil and setsOf ~= nil and setsOf(ref) or nil
        if copy ~= nil and #carried < plans.MAX_SETS then
            carried[#carried + 1] = copy
            byRef[key] = #carried
        end

        if byRef[key] == nil then
            lost[#lost + 1] = not lostSeen[key] and (ref.name or string.format('Rule Set %d', ref.num)) or nil
            lostSeen[key] = true
            return nil
        end

        return { set = byRef[key] }
    end

    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = share.slots[party][place]
            if slot ~= nil then
                slot.rs = carry(slot.rs)
                for job, ref in pairs(slot.gambits or {}) do
                    slot.gambits[job] = carry(ref)
                end
            end
        end
    end

    share.rulesets = #carried > 0 and carried or nil
    plans.syncSlots(share, infoOf)
    local function slotWord(who)
        if string.sub(who, 1, 1) == '#' then
            return who
        end

        local party, place = plans.slotOf(share, who)
        local info = infoOf ~= nil and infoOf(who) or nil
        -- named in a role but not lined up: a slot of its own, in its party when that is known and has room
        for _, try in ipairs({ info and info.party or 1, 1, 2, 3 }) do
            for at = 1, plans.PARTY_ROOM[try] or 0 do
                if party == nil and share.slots[try][at] == nil then
                    party, place = try, at
                    share.slots[try][at] = { auto = true, name = who }
                end
            end
        end

        return party and string.format('#%d.%d', party, place) or nil
    end

    for role, list in pairs(share.roles) do
        local out = {}
        for _, who in ipairs(list) do
            out[#out + 1] = slotWord(who)
        end

        share.roles[role] = #out > 0 and out or nil
    end

    -- (2026-12-17, review) and so do its rows: "koten meleepos side" leaves as "slot11 meleepos side"; macro lines that name a member stay here
    local partyWords = {}
    for _, word in pairs(share.partyNames or {}) do
        partyWords[word] = true
    end

    local function rowWord(word, narrow)
        local info = infoOf ~= nil and infoOf(word) or nil
        local known = plans.slotOf(share, word) ~= nil or (info ~= nil and info.name == word)
        if string.match(word, '^slot%d%d$') or partyWords[word] or not (known or narrow) then
            return word
        end

        local at = slotWord(word)
        return at ~= nil and string.format('slot%s', string.gsub(at, '%D', '')) or nil
    end

    plans.renameRows(share, rowWord)
    for i = #(share.macros or {}), 1, -1 do
        local names = false
        for word in string.gmatch(string.lower(share.macros[i]), '%w+') do
            names = names or rowWord(word, false) ~= word
        end

        if names then
            table.remove(share.macros, i)
        end
    end

    if share.joinWas ~= nil then
        share.joinWas.lost = nil
    end

    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = share.slots[party][place]
            local info = slot ~= nil and slot.name ~= nil and infoOf ~= nil and infoOf(slot.name) or nil
            if slot ~= nil then
                if slot.auto and info ~= nil then
                    slot.job, slot.sub = info.job, info.sub
                end

                slot.name, slot.auto = nil, nil
                slot.need = slot.job == nil and (slot.need or 'any') or nil
            end
        end
    end

    share.lineup = nil
    return share, lost
end

-- Fills the open slots of a plan with the members given ({ { name, job, sub, party }, ... }), best fit first, a member
-- of the slot's own party before another. Returns the slots filled and the slots that stayed open, as lines (with the
-- controller given, a member's name as A.shownName shows it).
plans.fill = function(plan, candidates, controller)
    plans.syncSlots(plan)
    local used, filled, open = {}, {}, {}
    for party = 1, 3 do
        for _, name in ipairs(plan.lineup[party]) do
            used[name] = true
        end
    end

    for want = 4, 1, -1 do
        for party = 1, 3 do
            for place = 1, plans.PARTY_ROOM[party] do
                local slot = plan.slots[party][place]
                local pick = nil
                for _, one in ipairs(slot ~= nil and slot.name == nil and candidates or {}) do
                    local better = pick == nil or (one.party == party and pick.party ~= party)
                    if not used[one.name] and plans.fit(slot, one) == want and better then
                        pick = one
                    end
                end

                if pick ~= nil then
                    slot.name = pick.name
                    used[pick.name] = true
                    local shown = pick.shown or pick.name
                    if controller ~= nil and type(xi.alliance.shownName) == 'function' then
                        shown = xi.alliance.shownName(controller, pick.name)
                    end

                    filled[#filled + 1] = string.format('pt%d place %d (%s): %s', party, place, plans.needText(slot), shown)
                end
            end
        end
    end

    -- the line-up in the order of the places
    for party = 1, 3 do
        plan.lineup[party] = {}
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = plan.slots[party][place]
            if slot ~= nil and slot.name ~= nil then
                plan.lineup[party][#plan.lineup[party] + 1] = slot.name
            elseif slot ~= nil then
                open[#open + 1] = string.format('pt%d place %d (%s)', party, place, plans.needText(slot))
            end
        end
    end

    plans.syncSlots(plan)

    return filled, open
end

-----------------------------------
-- Rule Sets carried by a plan (2026-12-14, items 30 and 31; the owner: plans as a preset selection "to avoid the tedium of
-- changing gambits on 18 players", "export everything so that a player can import a complete plan - including all of its
-- gambit rulesets", useful for a single party too)
--   each slot may name the Rule Set its member uses (plans.cleanRs); "plan save" records what each member out uses now;
--   "plan load" puts the slots' sets in force for the whole party or alliance at once (plan.rsOn), "plan new" and the
--   alliance's breakup end it and the members go back to their own choice. squad_rulesets.lua R.choice asks
--   plans.ruleSetOf, so the one decision of which set a member runs stays there. A set that is gone or for another job is
--   skipped (the member keeps its own choice) and named by plan check.
-----------------------------------
local function rulesetsModule()
    local ok, rsMod = pcall(require, 'modules/custom/lua/squad_rulesets')
    return ok and type(rsMod) == 'table' and rsMod or nil
end

local function codec()
    local ok, wire = pcall(require, 'modules/custom/lua/gambits_squad')
    return ok and type(wire) == 'table' and type(wire.encodeRule) == 'function' and wire or nil
end

-- what the plan in use says for this member and main job: 'auto', 'alliance', { num, hash } or nil (nothing: its own
-- choice). Only while the plan's sets are in force. Reads no file: squad_rulesets.lua R.choice asks it on every pass.
-- (2026-12-16, the plan menu: "Gambits and the plan") with plans on (plans.on) the plan in use keeps a gambit per member and
-- main job (slot.gambits[JOB]) and it is always in force: no plan load "with sets" is needed. A job the plan holds nothing for,
-- or a set it carries that is not added yet, leaves the member's own choice.
plans.ruleSetOf = function(controller, member, jobId)
    local c = controller ~= nil and xi.alliance.record(controller) or nil
    local plan = c ~= nil and c.plan or nil
    if plan ~= nil and type(plan.slots) == 'table' and plans.on(controller) then
        local party, place = plans.slotOf(plan, string.lower(member:getName()))
        local slot = party ~= nil and plan.slots[party][place] or nil
        local ref = slot ~= nil and type(slot.gambits) == 'table' and slot.gambits[plans.JOBS[jobId] or '-'] or nil
        if type(ref) == 'table' then
            return ref.num ~= nil and { num = ref.num, hash = ref.hash } or nil
        end

        return ref
    end

    if plan == nil or not plan.rsOn or type(plan.slots) ~= 'table' then
        return nil
    end

    local name = string.lower(member:getName())
    for party = 1, 3 do
        for _, slot in pairs(plan.slots[party] or {}) do
            if slot.name == name and slot.rs ~= nil then
                local rs = slot.rs
                if type(rs) ~= 'table' then
                    return rs
                end

                -- (a set for another job, or one the plan still carries unadded: the member keeps its own choice)
                return (rs.num ~= nil and rs.job == plans.JOBS[jobId]) and { num = rs.num, hash = rs.hash } or nil
            end
        end
    end

    return nil
end

-- (fix 10, the owner: the plan in use is the player's working copy) a Rule Set chosen by hand for a member (!squad ruleset,
-- the Gambits editor's "Use always" and "Back to the Stock set", !bots gambit) while the plan's sets are in force: the member's
-- place in the plan takes the same choice, so that set runs (R.choice asks the plan first), and the plan is changed since it
-- was saved. ref: 'auto', 'alliance' or { num, hash, job, name }. -> true when the plan in use took it; false for a member with
-- no place in it, or while no plan's sets are in force (its own choice runs then, as before)
-- (2026-12-16, the plan menu) with plans on: always, into slot.gambits for the main job (job: its name or id, else the set's
-- job, else the job of the member out by that name), and the version 1 rs of the slot goes (gambits holds it now)
plans.handChoice = function(controller, name, ref, job)
    local c = controller ~= nil and xi.alliance.record(controller) or nil
    local plan = c ~= nil and c.plan or nil
    local always = plan ~= nil and plans.on(controller)
    if plan == nil or not (plan.rsOn or always) or type(plan.slots) ~= 'table' then
        return false
    end

    if always then
        job = plans.JOBS[tonumber(job) or 0] or job
        if job == nil and type(ref) == 'table' then
            job = ref.job
        end

        local _, byName = plans.members(controller)
        local out = byName[string.lower(tostring(name))]
        job = job or (out ~= nil and out.job or nil)
    end

    -- (a recruit is lined up by its character's name, which may not be its name as a squadmate: alliance_form.lua F.find)
    local key = string.lower(tostring(name))
    local form = rawget(xi.alliance, 'form')
    local okF, found = false, nil
    if type(form) == 'table' and type(form.find) == 'function' then
        okF, found = pcall(form.find, controller, key)
    end

    local body = okF and type(found) == 'table' and found.name or key
    for party = 1, 3 do
        for _, slot in pairs(plan.slots[party] or {}) do
            if (slot.name == key or slot.name == body) and always then
                slot.gambits = type(slot.gambits) == 'table' and slot.gambits or {}
                slot.gambits[job or slot.job or '-'] = ref
                slot.rs = nil
                xi.alliance.touch(controller)
                return true
            elseif slot.name == key or slot.name == body then
                slot.rs = ref
                xi.alliance.touch(controller)
                return true
            end
        end
    end

    return false
end

-- a set of the player's own, as a plan carries it: { job, name, rules = { wire text } }, or nil when it is not there
plans.setCopy = function(player, ref)
    local rsMod, wire = rulesetsModule(), codec()
    if rsMod == nil or wire == nil then
        return nil
    end

    local set = rsMod.findChosen(ref.num, ref.hash, rsMod.JOB_IDS[ref.job], nil, true)
    if set == nil or set.owner ~= player:getID() and set.owner ~= nil then
        return nil
    end

    local rules = {}
    for i, rule in ipairs(set.rules) do
        local text = wire.encodeRule(rule, i)
        if type(text) ~= 'string' or #text > plans.RULE_TEXT then
            return nil
        end

        rules[#rules + 1] = text
    end

    return { job = set.job, name = set.name, rules = rules }
end

-- "plan save": the set each member out uses now, in its slot (members not out keep what the slot said)
plans.recordSets = function(player, plan, byName)
    local rsMod = rulesetsModule()
    local okM, memberMod = pcall(require, 'modules/custom/lua/gambits_member')
    if
        rsMod == nil or
        type(rsMod.choice) ~= 'function' or
        not okM or
        type(memberMod) ~= 'table'
    then
        return
    end

    local store = nil
    for party = 1, 3 do
        for _, slot in pairs(plan.slots[party]) do
            local info = slot.name ~= nil and byName[slot.name] or nil
            if info ~= nil then
                local member = info.entity
                local jobId = member:getMainJob()
                local okPick, pick = pcall(rsMod.choice, player, member, memberMod.memberId(member, player), jobId)
                local ref = nil
                if not okPick then
                    print(string.format('[alliance] plans: the Rule Set of %s was not read: %s', member:getName(), tostring(pick)))
                elseif pick.num == rsMod.ALLIANCE_NUM then
                    ref = 'alliance'
                elseif pick.num > 0 then
                    store = store or rsMod.load()
                    local set = rsMod.findChosen(pick.num, pick.hash, jobId, store, true)
                    ref = set and { num = set.num, hash = rsMod.idHash(set.id), job = set.job, name = set.name } or 'auto'
                else
                    ref = 'auto'
                end

                -- (2026-12-16, review) what it runs now is for the job it is on now: filed under that job (plan format 2),
                -- never under the place's job when the member is on another one
                if ref ~= nil then
                    local job = plans.JOBS[jobId] or '-'
                    slot.gambits = type(slot.gambits) == 'table' and slot.gambits or {}
                    slot.gambits[job] = ref
                    -- (a version 1 Rule Set for that job is dead once the job has its own entry)
                    local rsJob = type(slot.rs) == 'table' and slot.rs.job or slot.job
                    if slot.rs ~= nil and rsJob == job then
                        slot.rs = nil
                    end
                end
            end
        end
    end
end

-- (2026-12-16, glue) a Rule Set of the player's was deleted (gambits_squad.lua requests.del): every plan of the player that
-- names it for a member and job gets that job's gambit back to automatic (its job's Stock set), the plan in use too. ->
-- the names of the plans it was taken out of (the plan in use's first), or nil without plans
plans.dropSet = function(player, set, idHash)
    if not plans.on(player) or type(set) ~= 'table' or set.num == nil then
        return nil
    end

    local hash = set.id ~= nil and idHash ~= nil and idHash(set.id) or nil
    local function drop(plan)
        local hit = false
        for party = 1, 3 do
            for _, slot in pairs(type(plan.slots) == 'table' and type(plan.slots[party]) == 'table' and plan.slots[party] or {}) do
                for job, ref in pairs(type(slot.gambits) == 'table' and slot.gambits or {}) do
                    if
                        type(ref) == 'table' and
                        ref.num == set.num and
                        job == set.job and
                        (hash == nil or ref.hash == nil or ref.hash == hash)
                    then
                        slot.gambits[job] = 'auto'
                        hit = true
                    end
                end
            end
        end

        return hit
    end

    local names = {}
    local inUse = xi.alliance.record(player) ~= nil and plans.working(player) or nil
    if inUse ~= nil and drop(inUse) then
        names[#names + 1] = inUse.general and 'General' or tostring(inUse.name)
        xi.alliance.touch(player)
    end

    plans.flush(player)
    local store = plans.readStore()
    local changed = false
    for _, entry in ipairs(store ~= nil and store.entries or {}) do
        if
            entry.owner == player:getID() and
            entry.name ~= plans.WORKING and
            (inUse == nil or entry.name ~= inUse.name) and
            drop(entry.plan)
        then
            names[#names + 1] = entry.name == plans.GENERAL and 'General' or entry.name
            changed = true
        end
    end

    if changed then
        plans.writeStore(store)
    end

    return names
end

-- The Rule Sets a plan carries go into the player's own store, each after the checks any saved set gets (the editor's
-- save: gambits_squad.lua wire.save, squad_rulesets.lua rsMod.setProblems); a set the player already has with the same rules is
-- used instead of a copy; the slots then name the player's sets. Changes the plan; returns lines to say.
plans.adoptSets = function(player, plan)
    if plan.rulesets == nil then
        return {}
    end

    local rsMod, wire = rulesetsModule(), codec()
    if rsMod == nil or wire == nil or type(wire.save) ~= 'function' then
        return { 'The Rule Sets in this plan cannot be added on this server.' }
    end

    -- (fix 9) a set's rules in wire text without their ids: an import renumbers the ids (r1, r2, ...), a set of the player's
    -- keeps the ids it was edited with (r3, r5, ...), and the same rules must still be found the same
    local function rulesKey(job, rules)
        local texts = {}
        for i, rule in ipairs(rules) do
            local bare = {}
            for k, v in pairs(rule) do
                bare[k] = v
            end

            bare.id = nil
            -- (fix 11, regression 4) the conditions in the shape the editor's writer gives them (squad_rulesets.lua
            -- R.setConds: cond / cond2 when they fit, else conds): a set kept with a one-entry conds list and its import,
            -- written with cond, were taken for two sets and a copy was added
            if type(rsMod.condList) == 'function' and type(rsMod.setConds) == 'function' then
                local list = {}
                for n, c in ipairs(rsMod.condList(rule)) do
                    local one = {}
                    for k, v in pairs(type(c) == 'table' and c or {}) do
                        one[k] = v
                    end

                    list[n] = one
                end

                rsMod.setConds(bare, list)
            end

            texts[i] = wire.encodeRule(bare, i) or '?'
        end

        return string.format('%s|%s', job, table.concat(texts, ';'))
    end

    -- the wire text of every set of the player's, to find one with the same rules
    local store, mine = rsMod.load(), {}
    for _, set in ipairs(store.list) do
        if set.owner == player:getID() then
            mine[rulesKey(set.job, set.rules)] = set
        end
    end

    local refs, added, reused, refused = {}, 0, 0, {}
    for n, one in ipairs(plan.rulesets) do
        local rules, why = {}, nil
        for i, text in ipairs(one.rules) do
            local rule, problem = wire.decodeRule(text, i)
            why = why or (rule == nil and problem or nil)
            rules[#rules + 1] = rule
        end

        if why == nil and type(wire.renumberIds) == 'function' then
            wire.renumberIds(rules)
        end

        local same = why == nil and mine[rulesKey(one.job, rules)] or nil
        local set = same
        if set == nil and why == nil then
            local code
            set, code, why = wire.save({ op = 'save', num = 0, job = one.job, name = one.name, rules = rules }, player:getID())
            why = set == nil and string.format('%s (%s)', tostring(why), tostring(code)) or nil
        end

        if set ~= nil then
            refs[n] = { num = set.num, hash = rsMod.idHash(set.id), job = set.job, name = set.name }
            added = added + (same == nil and 1 or 0)
            reused = reused + (same ~= nil and 1 or 0)
        else
            refused[#refused + 1] = string.format('%s: %s', one.name, tostring(why))
        end
    end

    for party = 1, 3 do
        for _, slot in pairs(plan.slots[party]) do
            if type(slot.rs) == 'table' and slot.rs.set ~= nil then
                slot.rs = refs[slot.rs.set]
            end

            -- (2026-12-16) and the gambit of every job (plan format 2): a set not added leaves that job to the member's own choice
            for job, ref in pairs(type(slot.gambits) == 'table' and slot.gambits or {}) do
                if type(ref) == 'table' and ref.set ~= nil then
                    slot.gambits[job] = refs[ref.set]
                end
            end
        end
    end

    plan.rulesets = nil
    local lines = { string.format('Rule Sets of the plan: %d added to yours, %d you had already.', added, reused) }
    for _, line in ipairs(refused) do
        lines[#lines + 1] = string.format('Not added: %s', line)
    end

    return lines
end

-- what plan check says about the slots' Rule Sets: a set that is gone, or for another job than its member's
plans.setProblems = function(player, plan, byName)
    local rsMod = rulesetsModule()
    local out = {}
    if rsMod == nil then
        return out
    end

    -- (2026-12-16, glue) plan format 2: the gambit of each job (slot.gambits[JOB]); a version 1 rs not read into it yet
    -- counts for its own job. A set kept for a job it is not for is a line too (part members)
    local store = nil
    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = plan.slots[party][place]
            local info = slot ~= nil and slot.name ~= nil and byName[slot.name] or nil
            local who = info and info.shown or string.format('pt%d place %d', party, place)
            local chosen = {}
            for job, ref in pairs(slot ~= nil and type(slot.gambits) == 'table' and slot.gambits or {}) do
                chosen[#chosen + 1] = { job = job, rs = ref }
            end

            if slot ~= nil and type(slot.rs) == 'table' then
                chosen[#chosen + 1] = { job = slot.rs.job or slot.job or '-', rs = slot.rs }
            end

            table.sort(chosen, function(a, b)
                return a.job < b.job
            end)

            for _, one in ipairs(chosen) do
                local rs = one.rs
                if
                    type(rs) == 'table' and
                    info ~= nil and
                    one.job ~= info.job and
                    (slot.gambits == nil or slot.gambits[info.job] == nil)
                then
                    out[#out + 1] = string.format('%s: the Rule Set %s is for %s, %s is %s (skipped)', who, tostring(rs.name or rs.num), tostring(rs.job or one.job),
                        info.shown, tostring(info.job))
                elseif type(rs) == 'table' and rs.set ~= nil then
                    out[#out + 1] = string.format('%s: its Rule Set for %s is not added yet (plan load adds it)', who, one.job)
                elseif type(rs) == 'table' then
                    store = store or rsMod.load()
                    local set = rsMod.findChosen(rs.num, rs.hash, xi.job[rs.job], store, true)
                    if set == nil then
                        out[#out + 1] = string.format('%s: the Rule Set %s is gone (skipped: its own choice is used)', who, tostring(rs.name or rs.num))
                    elseif one.job ~= '-' and one.job ~= rs.job then
                        out[#out + 1] = string.format('%s: the Rule Set %s is for %s, chosen for its %s (skipped)', who, tostring(set.name), tostring(rs.job), one.job)
                    end
                end
            end
        end
    end

    return out
end

-- (2026-12-16, glue) does this slot name a Rule Set (a set of the player's or Stock Alliance) for any job?
plans.slotHasSet = function(slot)
    for _, ref in pairs(type(slot.gambits) == 'table' and slot.gambits or {}) do
        if type(ref) == 'table' or ref == 'alliance' then
            return true
        end
    end

    return slot.rs ~= nil and slot.rs ~= 'auto'
end

-----------------------------------
-- Share codes: AP1, then the plan's text with a check number, as letters and digits that survive chat and copying
-----------------------------------
local alphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz' -- (58: no 0, O, I or l)
local digitsFor = { 2, 3, 5, 6, 7 }                                               -- digits that hold 1..5 bytes
local bytesFor = { [2] = 1, [3] = 2, [5] = 3, [6] = 4, [7] = 5 }

plans.checkNumber = function(text)
    local h = 7
    for i = 1, #text do
        h = (h * 31 + string.byte(text, i)) % 4294967291
    end

    return string.format('%08x', h)
end

plans.encode = function(share)
    local text, why = plans.text({ format = plans.FORMAT, version = plans.VERSION, plan = share })
    if text == nil then
        return nil, why
    end

    local payload = string.format('%s%s', plans.checkNumber(text), text)
    local out = { plans.PREFIX }
    for at = 1, #payload, 5 do
        local chunk = string.sub(payload, at, at + 4)
        local n, part = 0, {}
        for i = 1, #chunk do
            n = n * 256 + string.byte(chunk, i)
        end

        for i = digitsFor[#chunk], 1, -1 do
            local digit = n % 58
            part[i] = string.sub(alphabet, digit + 1, digit + 1)
            n = (n - digit) / 58
        end

        out[#out + 1] = table.concat(part)
    end

    local code = table.concat(out)
    if #code > plans.MAX_CODE then
        return nil, string.format('the plan is too large for a share code (%d characters, at most %d): share it as a file', #code, plans.MAX_CODE)
    end

    return code
end

-- The text inside a share code, or nil and why
plans.decode = function(code)
    code = string.gsub(tostring(code or ''), '%s+', '')
    if #code > plans.MAX_CODE then
        return nil, 'the code is too long'
    elseif string.sub(code, 1, 2) ~= string.sub(plans.PREFIX, 1, 2) then
        return nil, 'this is not a plan share code (one starts with AP)'
    elseif string.sub(code, 1, #plans.PREFIX) ~= plans.PREFIX then
        return nil, 'this share code was made by a newer version'
    end

    local body = string.sub(code, #plans.PREFIX + 1)
    if string.find(body, string.format('[^%s]', alphabet)) then
        return nil, 'the code has a character that does not belong in one'
    end

    local out = {}
    for at = 1, #body, 7 do
        local chunk = string.sub(body, at, at + 6)
        local bytes, n, part = bytesFor[#chunk], 0, {}
        if bytes == nil then
            return nil, 'the code was cut'
        end

        for i = 1, #chunk do
            n = n * 58 + string.find(alphabet, string.sub(chunk, i, i), 1, true) - 1
        end

        if n >= 256 ^ bytes then
            return nil, 'the code was changed'
        end

        for i = bytes, 1, -1 do
            local byte = n % 256
            part[i] = string.char(byte)
            n = (n - byte) / 256
        end

        out[#out + 1] = table.concat(part)
    end

    local payload = table.concat(out)
    local text = string.sub(payload, 9)
    if #payload < 9 or plans.checkNumber(text) ~= string.sub(payload, 1, 8) then
        return nil, 'the code was cut or changed (its check number is wrong)'
    end

    return text
end

-- A shared plan from a share code or from a share file's text: a clean plan without names, what was left out, and the
-- name it was shared under. nil and why when the text is not a plan. Nothing in the text is run.
plans.parse = function(text)
    -- (the size first: a megabyte of blanks would keep the patterns below, and the map server, busy for a long time)
    text = tostring(text or '')
    if #text > plans.MAX_TEXT then
        return nil, string.format('the text is longer than %d characters', plans.MAX_TEXT)
    end

    text = string.gsub(string.gsub(text, '^%s+', ''), '%s+$', '')
    if text == '' then
        return nil, 'there is nothing to import'
    end

    if string.match(string.gsub(text, '%s+', ''), '^%w+$') then
        local inner, why = plans.decode(text)
        if inner == nil then
            return nil, why
        end

        text = inner
    end

    local value, why = plans.read(text)
    local isPlan = type(value) == 'table' and value.format == plans.FORMAT and type(value.plan) == 'table'
    if not isPlan then
        return nil, why or 'this is not a plan'
    elseif type(value.version) ~= 'number' or value.version > plans.VERSION then
        return nil, 'this plan was made by a newer version'
    end

    local plan, left = plans.clean(value.plan, false)
    plan.lineup = { {}, {}, {} }
    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = plan.slots[party][place]
            if slot ~= nil then
                slot.name, slot.auto = nil, nil
                slot.need = slot.job == nil and (slot.need or 'any') or nil
                -- (a set of the sender's own by number means nothing here: only what the plan carries, or a built-in)
                slot.rs = (type(slot.rs) ~= 'table' or slot.rs.set ~= nil) and slot.rs or nil
            end
        end
    end

    -- a shared plan names slots only: a member's name in it is dropped
    for role, list in pairs(plan.roles) do
        for i = #list, 1, -1 do
            local party, place = string.match(list[i], '^#(%d)%.(%d)$')
            if party == nil or plan.slots[tonumber(party)][tonumber(place)] == nil then
                table.remove(list, i)
            end
        end

        plan.roles[role] = #list > 0 and list or nil
    end

    return plan, left, plan.name
end

-- The text of a share file: readable, and read back by plans.parse
plans.fileText = function(share)
    local text, why = plans.text(share, true)
    if text == nil then
        return nil, why
    end

    text = string.format('{format="%s",version=%d,plan=%s}', plans.FORMAT, plans.VERSION, text)

    local head = string.format('-- An alliance plan for XI: Forever Offline (%s). Import it in the launcher (Squad tab, Alliance plans), or put this',
        share.name or 'no name')
    local where = string.format('-- file in the server folder %s and type: !squad plan import %s', plans.SHARE_DIR,
        share.name or '<file name>')
    return table.concat({ head, where, text, '' }, '\n')
end

-----------------------------------
-- The saved plans: one file, one plan on each line
-----------------------------------
plans.HEADER = table.concat({
    '-- Saved alliance plans (alliance_plans.lua). One plan on each line: a line that cannot be read is left out and',
    '-- kept below as a comment, the other plans stay. Data only (the map server runs this file). The previous file is kept as .bak.',
    'return {',
}, '\n')

-- The file functions of the Rule Set store (one-step replace on Windows); the tests give their own
plans.files = function()
    local ok, store = pcall(require, 'modules/custom/lua/squad_rulesets_store')
    if ok and type(store) == 'table' and type(store.fs) == 'table' then
        return store.fs
    end

    return nil
end

-- { entries = { { owner, name, saved, shared, plan }, ... }, bad = { line, ... } }; nil and why when the file is there
-- but cannot be opened
plans.readStore = function(path, fs)
    fs = fs or plans.files()
    path = path or plans.PATH
    local store = { entries = {}, bad = {} }
    if fs == nil then
        return nil, 'the file functions are missing (squad_rulesets_store.lua)'
    end

    if not fs.exists(path) then
        return store
    end

    local text, err = fs.read(path)
    if text == nil then
        return nil, string.format('cannot read %s: %s', path, tostring(err))
    end

    local at, before = {}, plans.converted
    for line in string.gmatch(text, '[^\r\n]+') do
        local body = string.gsub(string.gsub(line, '^%s+', ''), '[%s,]+$', '')
        local unreadable = string.match(body, '^%-%- unreadable: (.+)$')
        local written = string.sub(body, 1, 1) == '{' and body or unreadable
        local entry = written ~= nil and plans.read(written) or nil
        local name = nil
        if type(entry) == 'table' and entry.name == plans.WORKING then
            -- the plan in use. A launcher that does not know this entry keeps its line as an "unreadable" comment when
            -- it writes the file: the entry is read from there all the same, and is a line again at the next write
            name = plans.WORKING
        elseif type(entry) == 'table' and unreadable == nil then
            name = plans.word(entry.name)
        end

        if name and type(entry.owner) == 'number' and type(entry.plan) == 'table' then
            -- (a saved plan is called what its entry is called; the plan in use keeps the name it was saved or loaded as)
            -- (2026-12-16) the plan in use of plan format 2 is a pointer, { inUse = <name> }: kept as it is. Version 1 kept the
            -- whole plan there (read as a plan: plans.restore makes it a plan of its own)
            -- (a pointer whose name is no plan name points at nothing: inUse = false)
            local pointer = name == plans.WORKING and entry.plan.inUse ~= nil
            local plan = pointer and { inUse = plans.word(entry.plan.inUse) or false } or plans.clean(entry.plan, true)
            if not pointer and name ~= plans.WORKING then
                plan.name, plan.general = name, name == plans.GENERAL or nil
            end

            local key = string.format('%d %s', entry.owner, name)
            at[key] = at[key] or #store.entries + 1
            store.entries[at[key]] =
            {
                owner = entry.owner, name = name, saved = tonumber(entry.saved) or 0,
                shared = entry.shared == true or nil, plan = plan,
            }
        elseif written ~= nil then
            store.bad[#store.bad + 1] = written
        end
    end

    store.converted = plans.converted > before or nil -- (it held a spelling from before: plans.callText)
    return store
end

plans.storeText = function(store)
    local lines = { plans.HEADER }
    for _, entry in ipairs(store.entries) do
        lines[#lines + 1] = string.format('%s,', valueText(entry, 0, false))
    end

    for _, bad in ipairs(store.bad) do
        lines[#lines + 1] = string.format('-- unreadable: %s', bad)
    end

    lines[#lines + 1] = '}\n'
    return table.concat(lines, '\n')
end

-- Writes the saved plans: a new file beside the old one, read back, the old one kept as .bak, then put in its place.
-- Returns true, or false and why (the file is then as it was).
plans.writeStore = function(store, path, fs)
    fs = fs or plans.files()
    path = path or plans.PATH
    local tmp, bak, old = string.format('%s.tmp', path), string.format('%s.bak', path), string.format('%s.old', path)
    local okText, text = pcall(plans.storeText, store)
    if fs == nil or not okText then
        return false, string.format('cannot write the plans: %s', fs == nil and 'the file functions are missing' or tostring(text))
    end

    local wrote, werr = fs.write(tmp, text)
    if not wrote or fs.read(tmp) ~= text then
        fs.remove(tmp)
        return false, string.format('cannot write %s: %s; nothing was changed', tmp, tostring(werr or 'it did not read back'))
    end

    local had = fs.exists(path)
    local current = had and fs.read(path) or nil
    if had and (current == nil or not fs.write(bak, current)) then
        fs.remove(tmp)
        return false, string.format('cannot keep the previous file as %s; nothing was changed', bak)
    end

    local replaced, rerr = fs.replace(tmp, path)
    if replaced then
        return true
    end

    if replaced ~= nil and had then
        fs.remove(tmp)
        return false, string.format('cannot replace %s: %s; nothing was changed', path, tostring(rerr))
    end

    -- no one-step replace here (or nothing to replace): the old file aside, the new one in, the old one away
    if had and not fs.rename(path, old) then
        fs.remove(tmp)
        return false, string.format('cannot move %s aside; nothing was changed', path)
    end

    if not fs.rename(tmp, path) then
        if had then
            fs.rename(old, path)
        end

        fs.remove(tmp)
        return false, string.format('cannot put the new %s in place; the previous file was kept', path)
    end

    if had then
        fs.remove(old)
    end

    return true
end

-- This character's saved plan of that name and its place in the store; its plans in name order when no name is given
-- (the plan in use, plans.WORKING, is not one of them: it is found by its name only)
plans.saved = function(store, owner, name)
    local mine = {}
    for i, entry in ipairs(store.entries) do
        if entry.owner == owner and entry.name == name then
            return entry, i
        elseif entry.owner == owner and name == nil and entry.name ~= plans.WORKING then
            mine[#mine + 1] = entry
        end
    end

    if name ~= nil then
        return nil
    end

    table.sort(mine, function(a, b)
        return a.name < b.name
    end)

    return mine
end

-- (2026-12-16) the saved plans of a character that count against plans.MAX_PLANS: all but General
plans.count = function(store, owner)
    local n = 0
    for _, entry in ipairs(plans.saved(store, owner)) do
        n = n + (entry.name ~= plans.GENERAL and 1 or 0)
    end

    return n
end

-- Saves (plan a table) or deletes (plan nil) one plan of a character: the file is read, that entry changed, and
-- written. Returns true, or false and why. The plan in use (name plans.WORKING) goes the same way; it does not count
-- as one of the saved plans, and with none to take out the file is left as it is.
plans.keep = function(owner, name, plan, shared, path, fs)
    local store, why = plans.readStore(path, fs)
    if store == nil then
        return false, why
    end

    -- (review 2026-12-16) every plan the server keeps says its rows are read from the top (plans.ROW_ORDER): one that does not
    -- yet is read as plans.clean reads it first (a plan of the rule before is put in order once, then marked)
    if type(plan) == 'table' and plan.rowOrder ~= plans.ROW_ORDER and plan.inUse == nil then
        plan = plans.clean(plan, true)
    end

    local entry, at = plans.saved(store, owner, name)
    if plan == nil and entry == nil and name == plans.WORKING then
        return true
    elseif plan == nil and entry == nil then
        return false, string.format('there is no plan called %s', name)
    elseif plan == nil then
        table.remove(store.entries, at)
    elseif
        entry == nil and
        name ~= plans.WORKING and
        name ~= plans.GENERAL and
        plans.count(store, owner) >= plans.MAX_PLANS
    then
        return false, string.format('you have %d saved plans, the most there can be: delete one first', plans.MAX_PLANS)
    else
        local written =
        {
            owner = owner, name = name, saved = GetSystemTime(), shared = shared == true or nil, plan = plan,
        }
        local problem = plans.entryProblem(written)
        if problem ~= nil then
            return false, string.format('the plan is too big to keep (%s); nothing was changed', problem)
        end

        store.entries[at or #store.entries + 1] = written
    end

    return plans.writeStore(store, path, fs)
end

-- The line a store entry is written as, read back as plans.readStore reads it: nil when it reads, else why. What is
-- written is held to the reader's own limits (MAX_TEXT, MAX_NODES, MAX_STRING, MAX_DEPTH), so it can be read again.
plans.entryProblem = function(entry)
    local text, why = plans.text(entry)
    if text == nil then
        return why
    end

    local _, problem = plans.read(text)
    return problem
end

-- nil when the plan in use can be kept as it is now, else why. alliance_marks.lua asks after it adds a mark, route or
-- layout, and takes it back when there is no room: nothing is dropped later, unsaid, at a save or at the next load.
plans.room = function(plan)
    local zones = 0
    for _, zone in pairs(type(plan) == 'table' and type(plan.zones) == 'table' and plan.zones or {}) do
        local used = type(zone) == 'table' and (next(zone.marks or {}) or next(zone.routes or {}) or next(zone.layouts or {}))
        zones = used and zones + 1 or zones
    end

    if zones > plans.MAX_ZONES then
        return string.format('a plan keeps marks in %d areas at most (delete the marks of an area you no longer need)', plans.MAX_ZONES)
    end

    local problem = plans.entryProblem({ owner = 2 ^ 31, name = plans.WORKING, saved = GetSystemTime(), plan = plans.clean(plan, true) })
    return problem and string.format('the plan would be too big to keep (%s)', problem) or nil
end

-----------------------------------
-- The members a controller has out, and the characters of its whole alliance
-----------------------------------
-- { { name, shown, job, sub, party, entity }, ... } in alliance order, the same by lower-case name, and a function
-- that gives the entry of a name
plans.members = function(controller)
    local list, byName = {}, {}
    local ok, all = pcall(xi.alliance.all, controller)
    for _, member in ipairs(ok and type(all) == 'table' and all or {}) do
        local info =
        {
            name = string.lower(member:getName()), shown = member:getName(), entity = member,
            job = plans.JOBS[member:getMainJob()], sub = plans.JOBS[member:getSubJob()],
            party = xi.alliance.partyOf(member) or 1,
        }
        list[#list + 1] = info
        byName[info.name] = info
    end

    return list, byName, function(who)
        return byName[who]
    end
end

-- Every character of the player's party and, once an alliance is formed, the AI members the player controls in its
-- other parties: { entity, ... } and { [character id] = party number }. Without an alliance it is the party, as before.
plans.walk = function(player)
    local out, partyOf = {}, {}
    for _, member in pairs(player:getParty() or {}) do
        out[#out + 1] = member
        partyOf[member:getID()] = 1
    end

    local ok, formed = pcall(xi.alliance.formed, player)
    if not ok or not formed then
        return out, partyOf
    end

    -- (bots only: another real player of the alliance is nobody's member)
    for _, member in pairs(player:getAlliance() or {}) do
        local id = member:getID()
        local isBot = BotIsBot ~= nil and BotIsBot(id)
        if partyOf[id] == nil and isBot and xi.alliance.controls(player, member) then
            out[#out + 1] = member
            partyOf[member:getID()] = xi.alliance.partyOf(member) or 1
        end
    end

    return out, partyOf
end

-- The working plan, with every table a plan has (alliance.lua may make them only when they are first used)
plans.working = function(player)
    local plan = xi.alliance.plan(player)
    for key, value in pairs(plans.empty()) do
        if type(plan[key]) ~= 'table' then
            plan[key] = value
        end
    end

    return plan
end

-- What a plan holds, as one text to compare: without its name, without the slots that only describe their member, and
-- with the tanks in name order (a swap in a fight turns their order; that is not a change to keep)
plans.fingerprint = function(plan)
    local copy = plans.clean(plan, true)
    copy.name, copy.rsOn = nil, nil
    for party = 1, 3 do
        for place, slot in pairs(copy.slots[party]) do
            slot.name = nil
            -- (fix 10) a slot that only describes its member still counts by the Rule Set it names (a hand choice changes it)
            if slot.auto then
                copy.slots[party][place] = slot.rs ~= nil and { rs = slot.rs } or nil
            end
        end
    end

    if copy.roles.tanks ~= nil then
        table.sort(copy.roles.tanks)
    end

    return plans.text(copy)
end

-- (2026-12-16) Does this player have plans? xi.squad.plansOn: the switch on and New squadmates. Without squad.lua's answer: no
plans.on = function(player)
    local squad = rawget(xi, 'squad')
    if player == nil or type(squad) ~= 'table' or type(squad.plansOn) ~= 'function' then
        return false
    end

    return squad.plansOn(player) == true
end

-- (2026-12-16) a plan keeps itself: nothing is ever "not saved" (the menu's al line keeps the field, always 0)
plans.changed = function()
    return false
end

-----------------------------------
-- The plan in use (2026-12-16, plan format 2): a named plan of the store, written a few seconds after each change, and the
-- pointer entry (plans.WORKING) that names it, so it is in use again at the next log in
-----------------------------------
plans.unwritten = plans.unwritten or {} -- [character id] = the second its changed plan in use is due to be written
plans.written   = plans.written or {}   -- [character id] = the plan in use as the store holds it, as text
plans.pointed   = plans.pointed or {}   -- [character id] = the name the store's pointer holds
plans.looked    = plans.looked or {}    -- [character id] = true: the store was asked for its plan in use (once a server run)
plans.restored  = plans.restored or {}  -- [character id] = true: its plan in use is the one of the last session
plans.unread    = plans.unread or {}    -- [character id] = why: the store could not be read when its plan in use was asked for
plans.tanks     = plans.tanks or {}     -- [character id] = the tanks in the order the player gave them (a swap in a fight turns them)

-- the tanks of the plan in use in the order of the last change the player made (alliance.lua's swap fires no "plan"): what a
-- plan keeps; the order of the moment while it has the same tanks
plans.keptTanks = function(player, tanks)
    local id = player:getID()
    local was = plans.tanks[id]
    if type(tanks) ~= 'table' or type(was) ~= 'table' or #was ~= #tanks then
        return tanks
    end

    local have = {}
    for _, name in ipairs(tanks) do
        have[name] = true
    end

    for _, name in ipairs(was) do
        if not have[name] then
            return tanks
        end
    end

    return was
end

-- the camp's settings as they are now, into the plan (plans.CAMP_VARS; the kinds to pull while a camp stands in this area)
plans.campCapture = function(player, plan)
    local camp = type(plan.camp) == 'table' and plan.camp or {}
    for key, var in pairs(plans.CAMP_VARS) do
        local v = player:getCharVar(var)
        camp[key] = v ~= 0 and v or nil
    end

    local squad = rawget(xi, 'squad')
    local okC, c = false, nil
    if type(squad) == 'table' and type(squad.campInfo) == 'function' then
        okC, c = pcall(squad.campInfo, player)
    end

    if okC and type(c) == 'table' then
        camp.want = c.want
    end

    plan.camp = plans.cleanCamp(camp)
end

-- the plan's camp settings onto the character (a plan without them leaves the character's as they are)
plans.campApply = function(player, plan)
    if type(plan.camp) ~= 'table' then
        return
    end

    for key, var in pairs(plans.CAMP_VARS) do
        if player:getCharVar(var) ~= (plan.camp[key] or 0) then
            player:setCharVar(var, plan.camp[key] or 0)
        end
    end

    local squad = rawget(xi, 'squad')
    if type(squad) == 'table' and type(squad.campInfo) == 'function' then
        local okC, c = pcall(squad.campInfo, player)
        if okC and type(c) == 'table' then
            c.want = plan.camp.want
        end
    end

    if type(rawget(_G, 'SQUAD_CAMPX')) == 'table' and type(SQUAD_CAMPX.push) == 'function' then
        pcall(SQUAD_CAMPX.push, player, true)
    end
end

-- squad.lua's !squad camp and !squad pull: the plan in use takes the camp's settings when it is next written
plans.campSoon = function(player)
    if xi.alliance.record(player) ~= nil and plans.working(player).name ~= nil then
        plans.keepSoon(player)
    end
end

-- Writes the plan in use into its own entry, and the pointer to it, unless the store holds them as they are. Returns true
-- when the store was written.
plans.keepWorking = function(player)
    local id = player:getID()
    local c = xi.alliance.record(player)
    if plans.unwritten[id] == nil or c == nil then
        return false
    end

    -- (the store could not be read at the log in: the last session's plan in use is still in it, and is not written over)
    if plans.unread[id] ~= nil or not plans.on(player) then
        return false
    end

    plans.unwritten[id] = nil
    local name = plans.working(player).name
    if name == nil then
        -- (a plan set up by another command before the first plan command: it becomes General, kept at once)
        plans.ensure(player)
        return plans.working(player).name ~= nil
    end

    plans.campCapture(player, c.plan)
    local plan = plans.clean(c.plan, true)
    plan.roles.tanks = plans.keptTanks(player, plan.roles.tanks)
    plan.name, plan.general = name, name == plans.GENERAL or nil
    local text, whyText = plans.text(plan)
    -- (2026-12-16, review) too big: what its squadmates keep for jobs they do not have goes first (alliance_members.lua S.prune)
    local tooBig = whyText or plans.entryProblem({ owner = id, name = name, saved = GetSystemTime(), plan = plan })
    local members = rawget(xi.alliance, 'memberSettings')
    if
        tooBig ~= nil and
        type(members) == 'table' and
        type(members.prune) == 'function'
    then
        local okP, dropped = pcall(members.prune, player, c.plan)
        if okP and type(dropped) == 'table' and #dropped > 0 then
            local said = string.format('The plan %s was too big: it no longer keeps the settings of jobs these members do not have: %s.', name,
                table.concat(dropped, ', '))
            plans.tell(player, string.sub(said, 1, plans.LINE))
            plan = plans.clean(c.plan, true)
            plan.roles.tanks = plans.keptTanks(player, plan.roles.tanks)
            plan.name, plan.general = name, name == plans.GENERAL or nil
            text, whyText = plans.text(plan)
        end
    end

    if text == nil then
        plans.notKept(player, name, string.format('it is too big (%s)', tostring(whyText)), false)
        return false
    end

    if plans.written[id] == text and plans.pointed[id] == name then
        return false
    end

    local store, why = plans.readStore()
    local entry, at = nil, nil
    if store ~= nil then
        entry, at = plans.saved(store, id, name)
    end

    -- (a plan in use that was deleted elsewhere, in the launcher's plans window, is written again: it is in use)
    if
        store ~= nil and
        entry == nil and
        name ~= plans.GENERAL and
        plans.count(store, id) >= plans.MAX_PLANS
    then
        why = string.format('%d plans are the most there can be', plans.MAX_PLANS)
        store = nil
    end

    local written = { owner = id, name = name, saved = GetSystemTime(), plan = plan }
    -- (a store that could not be read, or the most plans: that can pass, so it is tried again; too big only after a change)
    local passes = why ~= nil
    why = why or plans.entryProblem(written)
    if store == nil or why ~= nil then
        plans.notKept(player, name, passes and tostring(why) or string.format('it is too big (%s)', tostring(why)), passes)
        return false
    end

    store.entries[at or #store.entries + 1] = written
    local _, pointerAt = plans.saved(store, id, plans.WORKING)
    store.entries[pointerAt or #store.entries + 1] = { owner = id, name = plans.WORKING, saved = GetSystemTime(), plan = { inUse = name } }
    local ok, whyWrite = plans.writeStore(store)
    if not ok then
        plans.notKept(player, name, tostring(whyWrite), true)
        return false
    end

    plans.written[id], plans.pointed[id] = text, name
    if plans.failed[id] ~= nil then
        plans.tell(player, string.format('The plan %s is kept again, with every change.', name))
        plans.failed[id] = nil
    end

    return true
end

-- (2026-12-16, review) the plan in use was not written: the player is told once (again when the reason changes), the server log
-- says it every time, and a reason that can pass (a store that could not be read or written, the most plans) is tried again in
-- a while, at most plans.RETRIES times in a row. Changes stay in the plan in use meanwhile; they are kept with the next write.
plans.RETRIES  = 10
plans.RETRY_S  = 30
plans.failed   = plans.failed or {} -- [character id] = { why, tries }
plans.notKept = function(player, name, why, passes)
    local id = player:getID()
    print(string.format('[alliance] plans: the plan %s of %s was not kept: %s', name, player:getName(), tostring(why)))
    local was = plans.failed[id]
    if was == nil or was.why ~= why then
        local text = string.format('The plan %s is not kept just now: %s. Your changes stay in use; they are kept as soon as it can be.', name, why)
        plans.tell(player, string.sub(text, 1, plans.LINE))
        was = { why = why, tries = 0 }
        plans.failed[id] = was
    end

    was.tries = was.tries + 1
    -- (a change before then writes at once, as ever: the try again only stands in for a change that does not come)
    if passes and was.tries <= plans.RETRIES then
        player:timer(plans.RETRY_S * 1000, function(p)
            if plans.failed[id] == was then
                plans.unwritten[id] = plans.unwritten[id] or GetSystemTime()
                plans.keepWorking(p)
            end
        end)
    end
end

-- The plan in use changed: it is written in a few seconds, once for all the changes of a burst. The wait is a timer of
-- the character, which goes with it when it leaves an area: a plan that is still waiting after its time is written at
-- the next change, or when the character comes into the next area (the onGameIn override below).
plans.keepSoon = function(player)
    local id = player:getID()
    local now = GetSystemTime()
    local due = plans.unwritten[id]
    if due == nil then
        plans.unwritten[id] = now + plans.KEEP_AFTER
        player:timer(plans.KEEP_AFTER * 1000, plans.keepWorking)
    elseif now > due then
        plans.keepWorking(player)
    end
end

-- what is waiting to be written of the plan in use, written now (before another plan takes its place)
plans.flush = function(player)
    if plans.unwritten[player:getID()] ~= nil then
        plans.keepWorking(player)
    end
end

-- A plan becomes the plan in use: kept as the store's entry of its name (now: the pointer follows), its camp settings and
-- its members' settings apply, then its Defaults (alliance_calls.lua), as at a load. why: 'plan load', 'log in', ...
plans.use = function(player, plan, why)
    local id = player:getID()
    -- (2026-12-16, review) Save as: the copy is the plan as it is now, so nothing in play changes (orders by hand, tactics on,
    -- the standing values stay); only the plan in use is the copy, under its new name
    if why == 'plan save as' then
        local live = plans.working(player)
        for key in pairs(live) do
            live[key] = plan[key] -- (General's mark goes too: the copy is not General)
        end

        for key, value in pairs(plan) do
            live[key] = value
        end

        xi.alliance.touch(player)
        plans.restored[id] = nil
        plans.unwritten[id] = GetSystemTime()
        plans.keepWorking(player)
        return
    end

    -- (2026-12-16, review) Load and New put another plan in use: the tactics belong to the plan that goes, so every one is off
    -- first and nothing of them stays (alliance_calls.lua C.endTactics); then the new plan's Defaults apply below
    local calls = rawget(xi.alliance, 'calls')
    if
        (why == 'plan load' or why == 'plan new') and
        type(calls) == 'table' and
        type(calls.endTactics) == 'function'
    then
        local ok, err = pcall(calls.endTactics, player)
        if not ok then
            print(string.format('[alliance] plans: the tactics of the plan before: %s', tostring(err)))
        end
    end

    xi.alliance.usePlan(player, plan)
    for _, line in ipairs(plans.notesOf[plan] or {}) do
        plans.tell(player, string.sub(line, 1, plans.LINE))
    end

    plans.notesOf[plan] = nil
    -- (2026-12-16) rules of the player's own Rule Sets that named the sleep adds switch, changed when the sets were read
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    local sleepNote = okR and type(R) == 'table' and type(R.takeSleepNote) == 'function' and R.takeSleepNote(id) or nil
    if sleepNote ~= nil then
        plans.tell(player, string.sub(sleepNote, 1, plans.LINE))
    end

    plans.tanks[id] = type(plan.roles) == 'table' and plan.roles.tanks ~= nil and { unpack(plan.roles.tanks) } or nil
    plans.campApply(player, plan)
    local members = rawget(xi.alliance, 'memberSettings')
    if type(members) == 'table' and type(members.apply) == 'function' then
        local ok, err = pcall(members.apply, player, plan, why)
        if not ok then
            print(string.format('[alliance] plans: the member settings of the plan %s: %s', tostring(plan.name), tostring(err)))
        end
    end

    if type(calls) == 'table' and type(calls.applyDefaults) == 'function' then
        pcall(calls.applyDefaults, player, nil, why)
    end

    plans.restored[id] = nil
    plans.unwritten[id] = GetSystemTime()
    plans.keepWorking(player)
end

-- (2026-12-16) What the player has now, into a plan made from it (General, new empty, new copy of the plan in use), as
-- "!squad plan save" took it before: with no line-up and no alliance formed the party's members are pt1, a slot that only
-- describes its member says that member's job, the Rule Set each member out uses (plans.recordSets), the members' own
-- settings (alliance_members.lua) and the camp's settings
plans.takeNow = function(player, plan)
    local list, byName, infoOf = plans.members(player)
    local lined = #plan.lineup[1] + #plan.lineup[2] + #plan.lineup[3]
    for _, info in ipairs(lined == 0 and not xi.alliance.formed(player) and list or {}) do
        local names = plan.lineup[1]
        names[#names + 1] = info.party == 1 and info.entity:getID() ~= player:getID() and #names < plans.PARTY_ROOM[1] and info.name or nil
    end

    plans.syncSlots(plan, infoOf)
    for party = 1, 3 do
        for _, slot in pairs(plan.slots[party]) do
            local info = slot.auto and slot.name ~= nil and byName[slot.name] or nil
            if info ~= nil then
                slot.job, slot.sub = info.job, info.sub
            end
        end
    end

    plans.recordSets(player, plan, byName)
    -- the tactics that are on now belong to the plan: its quick bar offers them the next time
    local okOn, on = pcall(xi.alliance.tacticsList, player)
    for _, tactics in pairs(okOn and type(on) == 'table' and on or {}) do
        for _, tactic in ipairs(tactics) do
            plan.tactics[tactic] = plan.tactics[tactic] or plans.cleanTactic('')
        end
    end

    local members = rawget(xi.alliance, 'memberSettings')
    if type(members) == 'table' and type(members.capture) == 'function' then
        pcall(members.capture, player, plan)
    end

    plans.campCapture(player, plan)
    return plan
end

-- (2026-12-16) a name the player gives a plan: nil and why when it cannot be one (a word of this command, General's, a name
-- the naming rules keep for something else, or a plan of that name exists)
plans.nameProblem = function(player, store, word)
    local name = plans.word(word)
    if name == nil or plans.WORDS[name] then
        return nil, string.format('a plan name is one word of letters and digits, at most %d, and not a word of this command', plans.NAME_MAX)
    elseif name == plans.GENERAL then
        return nil, 'General is the name of your first plan'
    elseif plans.saved(store, player:getID(), name) ~= nil then
        return nil, string.format('you have a plan called %s already', name)
    end

    local okName, problem = pcall(xi.alliance.nameProblem, player, name, 'plan')
    if okName and problem ~= nil then
        return nil, tostring(problem)
    end

    return name
end

-- A free name for a plan the server makes: the word, else the word with 2, 3 ... after it; nil when none is free
plans.freeName = function(store, owner, word)
    for n = 1, 99 do
        local name = n == 1 and word or string.sub(string.format('%s%d', word, n), -plans.NAME_MAX)
        if
            plans.saved(store, owner, name) == nil and
            not plans.WORDS[name] and
            name ~= plans.GENERAL
        then
            return name
        end
    end

    return nil
end

-- A plan in use of plan format 1 (the whole plan in the pointer's entry): the plan it was loaded as when it holds the same,
-- else it becomes General (no General yet) or a plan of its own, so nothing of it or of a saved plan is lost. The store is
-- written. Returns the plan to use, or nil.
plans.fromWorking = function(player, store, entry)
    local id, working = player:getID(), entry.plan
    local named = working.name ~= nil and plans.saved(store, id, working.name) or nil
    if
        named ~= nil and
        plans.fingerprint(named.plan) == plans.fingerprint(working)
    then
        return plans.clean(named.plan, true)
    end

    -- (never saved under a name: as a new plan, with the example tactic, as version 1 gave it at the log in)
    if working.name == nil then
        plans.addExample(player, working)
    end

    local name = plans.saved(store, id, plans.GENERAL) == nil and plans.GENERAL or plans.freeName(store, id, 'inuse')
    if name == nil then
        return nil
    end

    -- (2026-12-16, review) kept even past the most plans there can be (nothing is lost), and the player is told what to do
    if name ~= plans.GENERAL and plans.count(store, id) >= plans.MAX_PLANS then
        plans.tell(player, string.format('Your plan in use from before is kept as %s, past the %d plans there can be: delete one you no longer need.',
            name, plans.MAX_PLANS))
    end

    working.name, working.general = name, name == plans.GENERAL or nil
    store.entries[#store.entries + 1] = { owner = id, name = name, saved = GetSystemTime(), plan = plans.clean(working, true) }
    local ok, why = plans.writeStore(store)
    if not ok then
        print(string.format('[alliance] plans: the plan in use of %s from before could not be kept as %s: %s', player:getName(), name, tostring(why)))
        return nil
    end

    return working
end

-- The plan in use of the last session is in use again: looked for once a server run for each character, and only for
-- one that has no record yet (a record holds what is newer). The pointer names it; a plan in use of format 1 becomes a
-- named plan first (plans.fromWorking). A character the store keeps no plan in use for gets no record here: General is
-- made at its first use (plans.ensure). Only the plan comes back; calls, tactics that were on, the kill order and the
-- formed alliance are not kept anywhere. Returns true when a plan came back.
plans.restore = function(player)
    local id = player:getID()
    local c = xi.alliance.record(player)
    if not plans.on(player) then
        return false
    end

    if plans.looked[id] or (c ~= nil and plans.unread[id] == nil) then
        plans.looked[id] = true
        return false
    end

    -- a store that cannot be read is asked again (the next area, the next !squad plan), and until then the plan in use
    -- is not written over it (plans.keepWorking): the last session's plan is still in there
    local store, why = plans.readStore()
    if store == nil then
        if plans.unread[id] == nil then
            print(string.format('[alliance] plans: the plan in use of %s from the last session could not be read (%s); it is asked for again, and not written over',
                player:getName(), tostring(why)))
        end

        plans.unread[id] = tostring(why)
        return false
    end

    -- (2026-12-17) spellings from before ("rest on") are written back once, so the launcher reads what the game reads
    if store.converted then
        local okW, whyW = plans.writeStore(store)
        if not okW then
            print(string.format('[alliance] plans: the plans could not be written back in their new words: %s', tostring(whyW)))
        end
    end

    local late = plans.unread[id] ~= nil
    plans.looked[id], plans.unread[id] = true, nil
    local entry = plans.saved(store, id, plans.WORKING)
    if entry == nil then
        return false
    end

    -- (read late, after a plan was set up again in this session: what was set up now stays in use, and that is said)
    if late and c ~= nil and plans.working(player).name ~= nil then
        local text = 'The plan in use of your last session could not be read at the log in. The plan you use since stays in use.'
        print(string.format('[alliance] plans: %s: %s', player:getName(), text))
        player:printToPlayer(text)
        return false
    end

    local plan = nil
    if entry.plan.inUse ~= nil then
        local named = plans.saved(store, id, entry.plan.inUse)
        plan = named ~= nil and plans.clean(named.plan, true) or nil
        plans.pointed[id] = entry.plan.inUse
    else
        plan = plans.fromWorking(player, store, entry)
    end

    -- (the plan it names is gone, deleted in the launcher: General, at the first use)
    if plan == nil then
        return false
    end

    plans.written[id] = plans.text(plan)
    plans.use(player, plan, 'log in')
    plans.restored[id] = true
    return true
end

-- (2026-12-16, glue) General's base rows say what the player had set before plans (the squad's own settings, which the
-- release reads and which the rows stand in for once plans are on), so turning plans on changes nothing he had set: follow
-- distance (SQUAD_FOLLOW), Join fights (SQUAD_FIGHT_OFF, SQUAD_FIGHT_ON), Engage distance (the camp's Fight radius), After a Raise (SQUAD_GETUP; never chosen: a new plan's row, at once, as the release in a party; in an
-- alliance plans.check proposes when safe) and Rest between fights (SQUAD_IDLEREST_OFF). A row the plan says otherwise
-- than a new plan's (a plan of the record from before, "to marks", "assist off") stays. A plan made with New keeps a new
-- plan's rows.
plans.baseFromSettings = function(player, plan)
    local rows = plans.cleanDefaults(plan.defaultCalls)
    local getup = ({ [1] = 'getup call', [2] = 'getup now', [3] = 'getup safe' })[player:getCharVar('SQUAD_GETUP')]
    local own = player:getCharVar('SQUAD_CAMP_FIGHT')
    local had =
    {
        ({ [1] = 'follow close', [2] = 'follow far' })[player:getCharVar('SQUAD_FOLLOW')] or 'follow',
        (player:getCharVar('SQUAD_FIGHT_OFF') == 1 and player:getCharVar('SQUAD_FIGHT_ON') == 0) and 'join me' or 'join defend',
        (own >= 5 and own <= 20) and string.format('engagedist %d', own) or 'engagedist 20',
        getup or 'getup now',
        player:getCharVar('SQUAD_IDLEREST_OFF') == 1 and 'rest off' or 'rest 100',
    }
    for _, row in ipairs(had) do
        local n = plans.baseOf(row)
        if rows[n] == plans.BASE[n].new then
            rows[n] = row
        end
    end

    plan.defaultCalls = rows
    local was = { first = player:getCharVar('TrustEngageType') == 2 or nil } -- (2026-12-17: the check points to a member's Wait)
    local settings = rawget(xi.alliance, 'memberSettings')
    if type(settings) == 'table' and type(settings.oldPosition) == 'function' then
        plans.positionRows(plan, nil, function(slot)
            return settings.oldPosition(player, slot.name)
        end, was)
    end

    plan.joinWas = next(was) ~= nil and was or nil

    -- (2026-12-16, F5) and the members' own Rest in fights (the release's setting of each, alliance_members.lua S.restSetting) as
    -- the base row and their rows: nothing changes in play
    local members = rawget(xi.alliance, 'memberSettings')
    local valueOf = nil
    if type(members) == 'table' and type(members.restSetting) == 'function' then
        valueOf = function(slot)
            return members.restSetting(player, slot.name)
        end
    end

    local notes = {}
    plans.restRows(plan, {}, valueOf, notes)
    plans.notesOf[plan] = #notes > 0 and notes or plans.notesOf[plan]
end

-- (2026-12-16) The plan in use, made when there is none: the plan the last session used (plans.restore), else General: the
-- store's, or made now from what the player has (the plan of the record, who is out in the party, the members' settings,
-- the camp's settings) and kept at once. Returns the record, or nil (the store cannot be read: nothing is made over it).
plans.ensure = function(player)
    local id = player:getID()
    if not plans.on(player) then
        return xi.alliance.record(player)
    end

    plans.restore(player)
    local c = xi.alliance.record(player)
    if
        (c ~= nil and plans.working(player).name ~= nil) or
        plans.unread[id] ~= nil
    then
        return c
    end

    local store, why = plans.readStore()
    if store == nil then
        print(string.format('[alliance] plans: General of %s was not made: %s', player:getName(), tostring(why)))
        return c
    end

    local general = plans.saved(store, id, plans.GENERAL)
    local plan = nil
    if general ~= nil then
        plan = plans.clean(general.plan, true)
    else
        plan = plans.takeNow(player, c ~= nil and plans.clean(c.plan, true) or plans.blank(player))
        plans.baseFromSettings(player, plan)
    end

    plan.name, plan.general = plans.GENERAL, true
    plans.use(player, plan, 'plan general')
    return xi.alliance.record(player)
end

-- (2026-12-16) the menu's answers to an edit (PROTOCOL-plans1.md 4.7): done, with the lines it sent before ...
plans.ok = function(player, what, n)
    plans.tell(player, string.format('squadpanel:alok|%s|%d', tostring(what), tonumber(n) or 0))
end

-- ... or refused: the menu drops what it showed, and the reason is said in chat too
plans.no = function(player, what, member, field, why)
    local text = string.gsub(tostring(why), '|', '/')
    plans.tell(player, string.sub(string.format('squadpanel:alno|%s|%s|%s|%s', tostring(what), member or '-', field or '-', text), 1, plans.LINE))
    plans.tell(player, tostring(why))
end

-- alliance_calls.lua's handler of one call line, or nil without that file
plans.callLine = function()
    local calls = rawget(xi.alliance, 'calls')
    if type(calls) == 'table' and type(calls.line) == 'function' then
        return calls.line
    end

    return nil
end

-----------------------------------
-- !squad plan
-----------------------------------
-- one answer to the player; the session record (alliance_record.lua) keeps it (the menu's own squadpanel: lines it leaves out)
local function tell(player, text)
    local record = rawget(xi, 'record')
    if record ~= nil and next(record.sessions) ~= nil then
        record.answer(player, text)
    end

    -- (2026-12-18) while the plan's answer is made in parts (plans.UI.same below), its lines are kept until it is complete
    local parts = plans.capture
    if parts ~= nil then
        local lines = parts.lines[parts.part]
        if lines == nil then
            lines = {}
            parts.lines[parts.part] = lines
            parts.order[#parts.order + 1] = parts.part
        end

        lines[#lines + 1] = text
        return
    end

    player:printToPlayer(text)
end

plans.tell = tell

-- (2026-12-18) the part of the plan's answer the next lines belong to (plans.UI.same)
plans.part = function(name)
    if plans.capture ~= nil then
        plans.capture.part = name
    end
end

-- A heading and a list, said in as many lines as it needs (a chat line is cut after 150 bytes)
local function sayList(player, head, items, joiner)
    local line, count = head, 0
    for _, item in ipairs(items) do
        if count > 0 and #line + #joiner + #item > plans.LINE then
            tell(player, line)
            line, count = '  ', 0
        end

        line = string.format('%s%s%s', line, count == 0 and ' ' or joiner, item)
        count = count + 1
    end

    tell(player, line)
end

-- The saved plan of that name with its line-up filled from the members that are out, or nil and why
local function shareOf(player, name)
    -- (the plan in use only when no name is given, and from the record: the menu's Share asks for a saved plan, and
    -- that must not make a record)
    local source = nil
    if name == nil then
        source = xi.alliance.record(player) ~= nil and plans.working(player) or plans.empty()
    else
        local store, why = plans.readStore()
        local entry = store ~= nil and plans.saved(store, player:getID(), name) or nil
        if entry == nil then
            return nil, why or string.format('There is no plan called %s.', name)
        end

        source = entry.plan
    end

    local _, _, infoOf = plans.members(player)
    local share, lost = plans.toShare(source, infoOf, function(ref)
        return plans.setCopy(player, ref)
    end)

    share.name = name or share.name
    if #lost > 0 then
        tell(player, string.format('Not carried (no longer saved, or no room): %s.', table.concat(lost, ', ')))
    end

    return share
end

-- Keeps a shared plan among the saved ones; says what happened. Returns the name it got, or nil.
local function keepImport(player, text, asName)
    local plan, left, sharedAs = plans.parse(text)
    if plan == nil then
        tell(player, string.format('Not imported: %s.', tostring(left)))
        return nil
    end

    local name = plans.word(asName) or sharedAs
    if name == nil or plans.WORDS[name] then
        tell(player, 'Not imported: the plan has no name. Give it one: !squad plan import <file> as <name>')
        return nil
    end

    local store, why = plans.readStore()
    if store == nil or plans.saved(store, player:getID(), name) ~= nil then
        tell(player, why or string.format('You have a plan called %s already. Import it under another name (as <name>), or delete yours first.', name))
        return nil
    end

    -- the alliance's naming rules (design 5.5): a name that is a call word, a who-word, a role, a spell, an item or one
    -- of your members would be misread in a call, so what carries it is left out. Each name is checked as what it is
    -- (kind: a party called "pt1" or "tanks" and a mark called "hold" are refused; a watchlist or a plan may be called
    -- "stun"), and against the imported plan alone, not the plan in use. camp and recovery are the reserved marks; a mark
    -- named as the game names one (Hold here: a ... z, a2 ... z2, alliance_marks.lua M.nextName) stays too, though "a" is
    -- a small word party chat skips: a call reads the word after "to" as it is.
    local function vet(list, kind, what)
        for key in pairs(list) do
            local okName, problem = pcall(xi.alliance.nameProblem, player, key, kind, {})
            local gameName = string.match(key, '^%a%d?$') ~= nil
            local reserved = kind == 'mark' and (key == 'camp' or key == 'recovery' or gameName)
            if okName and problem ~= nil and not reserved then
                left[#left + 1] = string.format('the %s %s (%s)', what, tostring(key), tostring(problem))
                list[key] = nil
            end
        end
    end

    local partyNames = {}
    for party, word in pairs(plan.partyNames) do
        partyNames[word] = party
    end

    vet(partyNames, 'party', 'party name')
    for party, word in pairs(plan.partyNames) do
        plan.partyNames[party] = partyNames[word] and word or nil
    end

    vet(plan.tactics, 'tactic', 'tactic')
    -- (code review 2026-12-15) a call no tactic may make (release, the ready check, reset all: alliance_calls.lua C.barred)
    -- is left out of an imported plan, and said: it was checked only when typed through "add"
    local calls = rawget(xi.alliance, 'calls')
    for tacticName, tactic in pairs(type(calls) == 'table' and type(calls.barred) == 'function' and plan.tactics or {}) do
        local kept = {}
        for _, call in ipairs(type(tactic) == 'table' and type(tactic.on) == 'table' and tactic.on or {}) do
            local why = calls.barred(call, tacticName)
            kept[#kept + 1] = why == nil and call or nil
            left[#left + 1] = why ~= nil and string.format('the call "%s" of the tactic %s (%s)', call, tacticName, why) or nil
        end

        if type(tactic) == 'table' then
            tactic.on = kept
        end
    end

    vet(plan.watchlists, 'watchlist', 'watchlist')
    for _, zone in pairs(plan.zones) do
        vet(zone.marks, 'mark', 'mark')
        vet(zone.routes, 'route', 'route')
        vet(zone.layouts, 'layout', 'layout')
        for route in pairs(zone.routes) do
            if zone.marks[route] ~= nil then
                left[#left + 1] = string.format('the route %s (a mark has that name)', route)
                zone.routes[route] = nil
            end
        end
    end

    local okPlan, planProblem = pcall(xi.alliance.nameProblem, player, name, 'plan')
    if okPlan and planProblem ~= nil then
        tell(player, string.format('Not imported: %s. Give it another name: as <name>', tostring(planProblem)))
        return nil
    end

    plan.name = name
    local ok, whyNot = plans.keep(player:getID(), name, plan, true)
    if not ok then
        tell(player, string.format('Not imported: %s.', tostring(whyNot)))
        return nil
    end

    -- (2026-12-14, item 30) once the plan is kept: the Rule Sets it carries go into the player's store, and its slots name them
    local setLines = {}
    if plan.rulesets ~= nil then
        setLines = plans.adoptSets(player, plan)
        plans.keep(player:getID(), name, plan, true)
    end

    local slots = 0
    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            slots = slots + (plan.slots[party][place] ~= nil and 1 or 0)
        end
    end

    tell(player, string.format('Imported the plan %s (%d slots). Use it: !squad plan load %s', name, slots, name))
    for _, line in ipairs(setLines) do
        tell(player, line)
    end

    if #left > 0 then
        sayList(player, 'Left out:', left, ', ')
    end

    return name
end

local commands = {}

commands.show = function(player)
    local plan = plans.working(player)
    local _, byName, infoOf = plans.members(player)
    plans.syncSlots(plan, infoOf)
    tell(player, string.format('Plan in use: %s (changes autosave)', plan.general and 'General' or tostring(plan.name)))
    if plans.restored[player:getID()] then
        tell(player, 'It is as you left it in your last session.')
    end

    for party = 1, 3 do
        local who = {}
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = plan.slots[party][place]
            -- (fix 11, regression 4) a member not out (pt2 / pt3 before form) by its name as the game shows it, not in lower case
            if slot ~= nil and slot.name ~= nil and byName[slot.name] ~= nil then
                who[#who + 1] = byName[slot.name].shown
            elseif slot ~= nil and slot.name ~= nil then
                who[#who + 1] = type(xi.alliance.shownName) == 'function' and xi.alliance.shownName(player, slot.name) or slot.name
            elseif slot ~= nil then
                who[#who + 1] = string.format('(%s)', plans.needText(slot))
            end
        end

        if #who > 0 then
            sayList(player, string.format('%s:', xi.alliance.partyName(player, party)), who, ', ')
        end
    end

    for _, role in ipairs(plans.SHOWN_ROLES) do
        if plan.roles[role] ~= nil then
            local shown = {}
            for i, name in ipairs(plan.roles[role]) do
                shown[i] = type(xi.alliance.shownName) == 'function' and xi.alliance.shownName(player, name) or name
            end

            sayList(player, string.format('%s:', role), shown, ', ')
        end
    end

    local zone = plan.zones[player:getZoneID()] or { marks = {}, routes = {}, layouts = {} }
    local counts = { 0, 0, 0, 0 }
    for i, key in ipairs({ 'marks', 'routes', 'layouts' }) do
        for _ in pairs(zone[key] or {}) do
            counts[i] = counts[i] + 1
        end
    end

    for _ in pairs(plan.zones) do
        counts[4] = counts[4] + 1
    end

    tell(player, string.format('Here: %d marks, %d routes, %d layouts. Zones with marks: %d.', counts[1], counts[2], counts[3], counts[4]))
    local more = {}
    for _, key in ipairs({ 'tactics', 'watchlists' }) do
        local names = {}
        for name in pairs(plan[key]) do
            names[#names + 1] = name
        end

        table.sort(names)
        if #names > 0 then
            more[#more + 1] = string.format('%s %s', key, table.concat(names, ' '))
        end
    end

    if #more > 0 then
        sayList(player, 'With:', more, '; ')
    end

    commands.list(player)
end

commands.list = function(player)
    local store, why = plans.readStore()
    if store == nil then
        tell(player, string.format('Your plans cannot be read: %s', tostring(why)))
        return
    end

    -- (General first, then the others by name)
    local names = {}
    for _, entry in ipairs(plans.saved(store, player:getID())) do
        local shown = entry.shared and string.format('%s (shared, not used yet)', entry.name) or entry.name
        if entry.name == plans.GENERAL then
            table.insert(names, 1, 'General')
        else
            names[#names + 1] = shown
        end
    end

    sayList(player, 'Your plans:', names, ', ')
    tell(player, '!squad plan load <name> [members] | new <name> | save <name> (Save as) | rename [<old>] <new> | delete <name> | preset <1-5> | check')
end

-- (2026-12-16) save <name>: the chat word for a copy of the plan in use (a plan keeps itself: there is nothing to save)
commands.save = function(player, words)
    if words[2] == nil then
        local plan = plans.working(player)
        tell(player, string.format('Plans keep themselves: every change is in the plan %s already. Save as (a copy, in use from then on): !squad plan save <name>',
            plan.general and 'General' or tostring(plan.name)))
        return
    end

    commands.new(player, { 'new', words[2], 'copy' })
end

-- (2026-12-16) the plan's line of the plan list: alp|<name>|<shared>|<pt1>|<pt2>|<pt3>|<saved>|<general>|<in use>
plans.listLine = function(player, entry)
    local counts = { 0, 0, 0 }
    for party = 1, 3 do
        for _ in pairs(entry.plan.slots[party]) do
            counts[party] = counts[party] + 1
        end
    end

    local inUse = xi.alliance.record(player) ~= nil and plans.working(player).name == entry.name
    return string.format('squadpanel:alp|%s|%d|%d|%d|%d|%d|%d|%d', entry.name, entry.shared and 1 or 0, counts[1], counts[2], counts[3],
        entry.saved, entry.name == plans.GENERAL and 1 or 0, inUse and 1 or 0)
end

-- (2026-12-16) new <name> [empty | copy [<other>]]: a plan of its own, in use from now on. Empty: a new plan's Defaults and
-- the members that are out, with the settings they have; copy: of the plan in use, or of another plan
commands.new = function(player, words)
    local id = player:getID()
    local how = string.lower(tostring(words[3] or 'empty'))
    local usage = 'Give the plan a name: !squad plan new <name> [empty | copy [<other plan>]]'
    if words[2] == nil or (how ~= 'empty' and how ~= 'copy') then
        plans.no(player, 'plan', '-', 'name', usage)
        return
    end

    -- (the plan in use as it is now is kept first: a copy of it takes what was changed a moment ago)
    plans.flush(player)
    local store, why = plans.readStore()
    local name, problem = nil, why
    if store ~= nil then
        name, problem = plans.nameProblem(player, store, words[2])
    end

    if name ~= nil and plans.count(store, id) >= plans.MAX_PLANS then
        name, problem = nil, string.format('you have %d plans, the most there can be: delete one first', plans.MAX_PLANS)
    end

    local other = how == 'copy' and words[4] ~= nil and plans.word(words[4]) or nil
    local from = other ~= nil and store ~= nil and plans.saved(store, id, other) or nil
    if name ~= nil and how == 'copy' and words[4] ~= nil and from == nil then
        name, problem = nil, string.format('there is no plan called %s', tostring(words[4]))
    end

    if name == nil then
        plans.no(player, 'plan', '-', 'name', string.format('Not made: %s.', tostring(problem)))
        return
    end

    local plan = nil
    if from ~= nil then
        plan = plans.clean(from.plan, true)
    elseif how == 'copy' then
        -- (the slots in step with the line-up before the copy: a slot that only described a member who left goes)
        local _, _, infoOf = plans.members(player)
        plans.syncSlots(plans.working(player), infoOf)
        plan = plans.takeNow(player, plans.clean(plans.working(player), true))
    else
        -- (an empty plan has the members that are out now, in their parties, with the settings they have)
        plan = plans.blank(player)
        for _, info in ipairs((plans.members(player))) do
            local names = plan.lineup[info.party] or plan.lineup[1]
            local room = plans.PARTY_ROOM[info.party] or plans.PARTY_ROOM[1]
            names[#names + 1] = info.entity:getID() ~= id and #names < room and info.name or nil
        end

        plans.takeNow(player, plan)
    end

    plan.name, plan.general = name, nil
    local ok, whyKeep = plans.keep(id, name, plan)
    if not ok then
        plans.no(player, 'plan', '-', 'name', string.format('Not made: %s.', tostring(whyKeep)))
        return
    end

    -- (2026-12-16, review) a copy of the plan in use (Save as) changes nothing in play; a copy of another plan, or an empty
    -- one, is another plan
    plans.use(player, plan, (how == 'copy' and from == nil) and 'plan save as' or 'plan new')
    local made = from ~= nil and string.format('a copy of %s', other) or (how == 'copy' and 'a copy of the plan you used' or 'empty')
    tell(player, string.format('The plan %s (%s) is in use. Every change is kept in it.', name, made))
    tell(player, plans.summaryLine(player, 'al'))
    -- (2026-12-16, glue) and the whole plan list, so the menu's list is right without asking (alp rows, alps, alpend)
    plans.flush(player)
    plans.UI.plans(player)
    plans.ok(player, 'plan', 1)
end

-- load <name> [keep | members]: another plan in use. keep (the word left out too): who is out stays out, everything else
-- is the plan's. members: the plan's members are called and who is out but not in it is sent home (alliance_form.lua
-- xi.alliance.lineup.bring)
commands.load = function(player, words)
    local id = player:getID()
    local name = plans.word(words[2])
    local how = string.lower(tostring(words[3] or 'keep'))
    if name == nil or (how ~= 'keep' and how ~= 'members') then
        plans.no(player, 'plan', '-', 'load', 'Which plan? !squad plan load <name> [keep | members]   (members: calls its members and sends the others home)')
        return
    end

    plans.flush(player)
    local store, why = plans.readStore()
    local entry = store ~= nil and plans.saved(store, id, name) or nil
    if entry == nil then
        plans.no(player, 'plan', '-', 'load', why or string.format('There is no plan called %s. Yours: !squad plan', name))
        return
    end

    local plan = plans.clean(entry.plan, true)
    local filled, open, keptLine = {}, {}, nil
    -- (2026-12-16, review) keep: who is out joins party 1, the plan's own members stay while there is room (alliance_form.lua
    -- xi.alliance.lineup.keep); without that file, by job as before
    local seam = rawget(xi.alliance, 'lineup')
    if how == 'keep' and type(seam) == 'table' and type(seam.keep) == 'function' and plans.on(player) then
        keptLine = seam.keep(player, plan)
    elseif how == 'keep' then
        filled, open = plans.fill(plan, (plans.members(player)), player)
    end

    -- (2026-12-14, item 30) Rule Sets the plan still carries (imported in the launcher) go into the player's store first, and
    -- the plan names them from then on; then the slots' sets are in force for every member at once (R.choice)
    local setLines = {}
    if plan.rulesets ~= nil then
        setLines = plans.adoptSets(player, plan)
    end

    -- (a place's set holds for whoever sits there, also a member lined up after the load)
    local withSets, seated = 0, 0
    for party = 1, 3 do
        for _, slot in pairs(plan.slots[party]) do
            withSets = withSets + (plans.slotHasSet(slot) and 1 or 0)
            seated = seated + ((plans.slotHasSet(slot) and slot.name ~= nil) and 1 or 0)
        end
    end

    plan.rsOn = withSets > 0 or nil
    plan.name, plan.general = name, name == plans.GENERAL or nil
    plans.use(player, plan, 'plan load')
    local brought = nil
    local lineup = rawget(xi.alliance, 'lineup')
    if
        how == 'members' and
        type(lineup) == 'table' and
        type(lineup.bring) == 'function'
    then
        local okBring, result = pcall(lineup.bring, player, plans.working(player))
        brought = okBring and result or nil
        if not okBring then
            print(string.format('[alliance] plans: the members of the plan %s for %s: %s', name, player:getName(), tostring(result)))
        end
    end

    tell(player, string.format('Using the plan %s%s.', name == plans.GENERAL and 'General' or name,
        how == 'members' and ' with its members' or ', with who is out now'))
    if how == 'members' and brought == nil then
        tell(player, 'Its members are not called on this server yet: call them as before (!squad call), or load it again later.')
    end

    if keptLine ~= nil then
        tell(player, keptLine)
    end

    if #filled > 0 then
        sayList(player, 'Lined up by job:', filled, '; ')
    end

    if #open > 0 then
        sayList(player, 'Still open:', open, '; ')
        tell(player, 'Line a member up in an open place: !squad alliance add <Name> pt2')
    end

    -- (fix 10, the owner) the plan's sleepers, stunners and raisers that are out without a row for it
    for _, role in ipairs(type(xi.alliance.noRuleLines) == 'function' and { 'sleepers', 'stunners', 'raisers' } or {}) do
        for _, line in ipairs(xi.alliance.noRuleLines(player, role, true)) do
            tell(player, line)
        end
    end

    for _, line in ipairs(setLines) do
        tell(player, line)
    end

    if withSets > 0 then
        local _, byName = plans.members(player)
        local skipped = plans.setProblems(player, plan, byName)
        tell(player, string.format('Rule Sets: %d of the plan\'s %d places with a set have a member, who %s it.', seated, withSets,
            seated == 1 and 'follows' or 'follow'))
        for _, line in ipairs(skipped) do
            tell(player, string.format('- %s', string.sub(line, 1, plans.LINE)))
        end
    end

    commands.ui(player, { 'ui' })
    -- (2026-12-16, glue) and the whole plan list, so the menu's list is right without asking (alp rows, alps, alpend)
    plans.flush(player)
    plans.UI.plans(player)
    plans.ok(player, 'plan', 1)
end

-- (2026-12-16) rename <new> (the plan in use) | rename <old> <new>. General keeps its name.
commands.rename = function(player, words)
    local id = player:getID()
    local old, new = plans.working(player).name, words[2]
    if words[3] ~= nil then
        old, new = plans.word(words[2]), words[3]
    end

    if new == nil then
        plans.no(player, 'plan', '-', 'name', '!squad plan rename <new name> (the plan in use) | rename <old> <new>')
        return
    elseif old == plans.GENERAL then
        plans.no(player, 'plan', '-', 'name', 'General keeps its name: it is your first plan. A copy with a name of its own: !squad plan new <name> copy general')
        return
    end

    plans.flush(player)
    local store, why = plans.readStore()
    local entry = store ~= nil and old ~= nil and plans.saved(store, id, old) or nil
    local name, problem = nil, why or string.format('there is no plan called %s', tostring(old or words[2]))
    if entry ~= nil then
        name, problem = plans.nameProblem(player, store, new)
    end

    if name == nil then
        plans.no(player, 'plan', '-', 'name', string.format('Not renamed: %s.', tostring(problem)))
        return
    end

    local inUse = xi.alliance.record(player) ~= nil and plans.working(player).name == old
    entry.name, entry.plan.name = name, name
    local pointer = plans.saved(store, id, plans.WORKING)
    if inUse and pointer ~= nil then
        pointer.plan = { inUse = name }
    end

    local ok, whyWrite = plans.writeStore(store)
    if not ok then
        plans.no(player, 'plan', '-', 'name', string.format('Not renamed: %s.', tostring(whyWrite)))
        return
    end

    if inUse then
        plans.working(player).name = name
        plans.written[id], plans.pointed[id] = plans.text(entry.plan), pointer ~= nil and name or plans.pointed[id]
    end

    tell(player, string.format('The plan %s is called %s now.', old, name))
    tell(player, plans.summaryLine(player, 'al'))
    -- (2026-12-16, glue) and the whole plan list, so the menu's list is right without asking (alp rows, alps, alpend)
    plans.flush(player)
    plans.UI.plans(player)
    plans.ok(player, 'plan', 1)
end

commands.delete = function(player, words)
    local id = player:getID()
    local name = plans.word(words[2])
    if name == plans.GENERAL then
        plans.no(player, 'plan', '-', 'delete', 'General is your first plan: it cannot be deleted.')
        return
    elseif name == nil then
        plans.no(player, 'plan', '-', 'delete', 'Which plan? !squad plan delete <name>')
        return
    end

    local inUse = xi.alliance.record(player) ~= nil and plans.working(player).name == name
    local ok, why = plans.keep(id, name, nil)
    if not ok then
        plans.no(player, 'plan', '-', 'delete', string.format('Not deleted: %s.', tostring(why)))
        return
    end

    -- (the plan in use was deleted: General is in use from now on; (2026-12-16, review) the deleted plan's tactics end first,
    -- as at a load: General has no word of them)
    local calls = rawget(xi.alliance, 'calls')
    if
        inUse and
        type(calls) == 'table' and
        type(calls.endTactics) == 'function'
    then
        pcall(calls.endTactics, player)
    end

    if inUse then
        plans.unwritten[id] = nil
        plans.working(player).name = nil
        plans.ensure(player)
    end

    tell(player, string.format('Deleted the plan %s.%s', name, inUse and ' General is in use now.' or ''))
    tell(player, plans.summaryLine(player, 'al'))
    -- (2026-12-16, glue) and the whole plan list, so the menu's list is right without asking (alp rows, alps, alpend)
    plans.flush(player)
    plans.UI.plans(player)
    plans.ok(player, 'plan', 1)
end

-- (2026-12-16) preset <1-5 or its name>: a party preset of the release (squad_presets.lua) as a plan: its mates in pt1 with
-- their jobs and Rule Sets, their other settings as they are now. Its food stays with the preset (the Squad tab's).
commands.preset = function(player, words)
    local id = player:getID()
    local okP, P = pcall(require, 'modules/custom/lua/squad_presets')
    local n = okP and type(P) == 'table' and P.find(player, words[2] or '') or nil
    if n == nil then
        plans.no(player, 'plan', '-', 'preset', okP and 'There is no such party preset. Yours: !squad preset' or 'Party presets are not available here.')
        return
    end

    plans.flush(player)
    local store, why = plans.readStore()
    local base = plans.word((string.gsub(P.clean(P.name(player, n)), ' ', '')))
    local name = store ~= nil and base ~= nil and plans.freeName(store, id, base) or nil
    local okName, problem = pcall(xi.alliance.nameProblem, player, name, 'plan')
    if store ~= nil and (name == nil or (okName and problem ~= nil)) then
        name = plans.freeName(store, id, string.format('preset%d', n))
    end

    if name ~= nil and plans.count(store, id) >= plans.MAX_PLANS then
        name, why = nil, string.format('you have %d plans, the most there can be: delete one first', plans.MAX_PLANS)
    end

    if name == nil then
        plans.no(player, 'plan', '-', 'preset', string.format('Not made: %s.', tostring(why or 'no free name')))
        return
    end

    local plan = plans.blank(player)
    local list = P.members(player, GetSquad ~= nil and GetSquad(id) or {}, n)
    local form = rawget(xi.alliance, 'form')
    for _, m in ipairs(list) do
        -- (2026-12-16, review) by its character's name, as the line-up names it (alliance_form.lua F.find): a squadmate whose
        -- name was taken has a character called Miraa beside its card Mira (squad_recruits.lua R.NAME_LETTERS)
        local okF, found = false, nil
        if type(form) == 'table' and type(form.find) == 'function' then
            okF, found = pcall(form.find, player, m.mate.name)
        end

        local who = plans.who(okF and type(found) == 'table' and found.name or m.mate.name)
        local job, sub = plans.JOBS[m.mjob], plans.JOBS[m.sjob]
        if who ~= nil and #plan.lineup[1] < plans.PARTY_ROOM[1] then
            plan.lineup[1][#plan.lineup[1] + 1] = who
            local slot = { name = who, job = job, sub = job and sub or nil }
            -- (its Rule Set for the preset's main job: -1 its job rules, a number a set of the player's, 0 not kept)
            if job ~= nil and m.rs == -1 then
                slot.rs = 'auto'
            elseif job ~= nil and m.rs > 0 then
                slot.rs = { num = m.rs, hash = m.rsh, job = job }
            end

            plan.slots[1][#plan.lineup[1]] = slot
        end
    end

    plans.syncSlots(plan)
    local members = rawget(xi.alliance, 'memberSettings')
    if type(members) == 'table' and type(members.capture) == 'function' then
        pcall(members.capture, player, plan)
    end

    plan.name = name
    local ok, whyKeep = plans.keep(id, name, plans.clean(plan, true))
    if not ok then
        plans.no(player, 'plan', '-', 'preset', string.format('Not made: %s.', tostring(whyKeep)))
        return
    end

    tell(player, string.format('The preset %s is the plan %s now: %d members with their jobs. Its food stays with the preset (Squad tab, Food).',
        P.name(player, n), name, #plan.lineup[1]))
    tell(player, string.format('Use it: !squad plan load %s members', name))
    -- (2026-12-16, glue) and the whole plan list, so the menu's list is right without asking (alp rows, alps, alpend)
    plans.flush(player)
    plans.UI.plans(player)
    plans.ok(player, 'plan', 1)
end

-- (2026-12-17, review) somebody pulls for the camp, and who does not take what is brought there by itself (the row Join fights): a line
-- for "With me only" and one for "On my order"
plans.checkPuller = function(player, list, add)
    local calls = rawget(xi.alliance, 'calls')
    local okC, camp = pcall(xi.squad.campInfo or function() end, player)
    camp = okC and type(camp) == 'table' and camp or {}
    if
        ((camp.pullerBot or 0) == 0 and (camp.puller or 0) == 0) or
        type(calls) ~= 'table' or
        type(calls.joinOf) ~= 'function'
    then
        return
    end

    local waits = { me = {}, order = {} }
    for _, info in ipairs(list) do
        local okJ, value = pcall(calls.joinOf, info.entity)
        local names = waits[okJ and value or '']
        if names ~= nil then
            names[#names + 1] = info.shown or info.name
        end
    end

    for _, case in ipairs({ { 'me', 'With me only', 'you fight it too' }, { 'order', 'On my order', 'you order an attack' } }) do
        local names = waits[case[1]]
        if #names > 0 then
            local who = #names == #list and 'everyone' or table.concat(names, ', ')
            add(string.format('Camp with a puller, and Join fights "%s" for %s: what is brought there waits until %s', case[2], who, case[3]), 'camp')
        end
    end
end

-- What the plan in use lacks, as lines: positions from alliance_marks.lua, then roles, slots, kiters and stuns. (2026-12-16) A
-- second list says, for each line, the part of the plan it is about and who: { part, who } (part members, defaults, tactics,
-- marks, roles, camp or plan; who a member as shown, pt1-pt3 or -), for the menu's Check (alck)
plans.check = function(player)
    -- (2026-12-14) a check is a read: a player with no record checks an empty plan, and no record is made
    local plan = plans.empty()
    if xi.alliance.record(player) ~= nil then
        plan = plans.working(player)
    end

    local list, byName, infoOf = plans.members(player)
    local out, tags = {}, {}
    local function add(line, part, who)
        out[#out + 1] = line
        tags[#out] = { part = part, who = who or '-' }
    end

    local marks = rawget(xi.alliance, 'marks')
    if type(marks) == 'table' and type(marks.planCheck) == 'function' then
        local ok, lines = pcall(marks.planCheck, player)
        for _, line in ipairs(ok and type(lines) == 'table' and lines or {}) do
            -- (its lines are about marks and routes, but for a healer standing off and a kiter without a speed tool)
            local text = tostring(line)
            local healer = string.match(text, '^(%S+) %(healer%): away')
            local kiter = string.match(text, '^(%S+) %(kiter%)')
            add(text, (healer and 'members') or (kiter and 'roles') or 'marks', healer or kiter)
        end
    end

    local positions = table.concat(out, ' '):lower()
    plans.syncSlots(plan, infoOf)
    -- (2026-12-16, glue) members not out: before forming, parties 2 and 3 are a line-up (nobody is out there yet: no line),
    -- and party 1's are one line in all; formed, each that did not arrive has its own
    local formed = xi.alliance.formed(player)
    local notOut = {}
    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = plan.slots[party][place]
            local info = slot ~= nil and slot.name ~= nil and byName[slot.name] or nil
            local shown = slot ~= nil and slot.name ~= nil and type(xi.alliance.shownName) == 'function' and xi.alliance.shownName(player, slot.name) or
                (slot ~= nil and slot.name)
            if slot ~= nil and slot.name == nil then
                add(string.format('pt%d place %d (%s) is open', party, place, plans.needText(slot)), 'members', string.format('pt%d', party))
            elseif slot ~= nil and info == nil and not formed and party == 1 then
                notOut[#notOut + 1] = shown
            elseif slot ~= nil and info == nil and formed then
                add(string.format('%s (pt%d) is not out', shown, party), 'members', shown)
            elseif info ~= nil and not slot.auto and plans.fit(slot, info) == 0 then
                add(string.format('pt%d place %d asks for %s, %s is %s', party, place, plans.needText(slot), info.shown, info.job or '?'), 'members', info.shown)
            end
        end
    end

    if #notOut > 0 then
        add(string.format('%d member%s of party 1 %s not out: %s', #notOut, #notOut == 1 and '' or 's', #notOut == 1 and 'is' or 'are',
            table.concat(notOut, ', ')), 'members', #notOut == 1 and notOut[1] or 'pt1')
    end

    -- (2026-12-16, glue: propose, do not act) a plan with a second party whose After a Raise for everyone is at once, and no
    -- party row or tactic says otherwise: "when safe" is proposed (part defaults)
    local alliance = plan.parties == 3 or #plan.lineup[2] + #plan.lineup[3] > 0 or xi.alliance.formed(player)
    local covered = false
    for n, call in ipairs(plan.defaultCalls) do
        covered = covered or (n > #plans.BASE and string.match(tostring(plans.rowKey(call)), '|getup$') ~= nil)
    end

    for _, tactic in pairs(plan.tactics) do
        for _, call in ipairs(type(tactic) == 'table' and type(tactic.on) == 'table' and tactic.on or {}) do
            covered = covered or string.match(tostring(plans.rowKey(call)), '|getup$') ~= nil
        end
    end

    if alliance and not covered and plan.defaultCalls[plans.baseAt('getup')] == 'getup now' then
        add('After a Raise is "at once". In an alliance "when safe" is better: the raised wait till nothing fights near',
            'defaults')
    end

    -- (2026-12-17) what one row Join fights says otherwise than the two rows of before
    if plan.joinWas ~= nil and plan.joinWas.first then
        add('Joining "after my first hit" is no choice any more: give a member a Wait (Plan > Members) to let it join later', 'defaults')
    end

    if plan.joinWas ~= nil and plan.joinWas.back then
        add('Join fights "On my order": they no longer fight back by themselves. "With me, or if attacked" does', 'defaults')
    end

    if plan.joinWas ~= nil and plan.joinWas.lone then
        add('A tactic turned Defend the party on or off: that row is gone. "With me, or if attacked" lets them join', 'tactics')
    end

    if plan.joinWas ~= nil and plan.joinWas.cross then
        add('Join fights: rows of before named some members twice (a party and a role, or a name). Look at who joins when', 'defaults')
    end

    -- (2026-12-17, the owner) where they stand in a fight
    if plan.joinWas ~= nil and plan.joinWas.placed then
        add(string.format('New rows for everyone say where they stand in a fight: Tank position, Melee position "%s", Ranged position "%s" and Ranged spacing %s',
            string.match(plan.defaultCalls[plans.baseAt('meleepos')] or '', '%a+$') or 'behind',
            string.match(plan.defaultCalls[plans.baseAt('rangedpos')] or '', '%a+$') or 'any',
            string.match(plan.defaultCalls[plans.baseAt('spacing')] or '', '%d+$') or '3'), 'defaults')
    end

    if plan.joinWas ~= nil and plan.joinWas.gather then
        add('"Stack up" is no row of the Defaults any more: it is Ranged spacing 0 (close together). "Gather on the tank" is an order or a row of a tactic', 'defaults')
    end

    if plan.joinWas ~= nil and plan.joinWas.away then
        add('"Stand back" is an order or a row of a tactic now and no lasting setting: set their Range instead (Plan > Members)', 'defaults')
    end

    if plan.joinWas ~= nil and plan.joinWas.persons then
        add('The Position of a member is a row of the Defaults now (Melee position or Ranged position, with its name): look at those rows', 'defaults')
    end

    if plan.joinWas ~= nil and plan.joinWas.shots then
        add('A tactic sets Attack to Off: that stops shots too now. "Ranged" lets them shoot and not hit', 'tactics')
    end

    local function lostNames()
        local out = {}
        for who, job in string.gmatch(plan.joinWas.lost, '(%w+) (%u+)') do
            local at, place = string.match(who, '^slot(%d)(%d)$')
            local shown = at ~= nil and string.format('party %s place %s', at, place) or
                (type(xi.alliance.shownName) == 'function' and xi.alliance.shownName(player, who)) or who
            out[#out + 1] = string.format('%s (%s)', shown, job)
        end

        return table.concat(out, ', ')
    end

    if plan.joinWas ~= nil and plan.joinWas.lost then
        add(string.format('These had a Position for a job they do not play in this plan, it is no row now: %s. Add a row for them if you want it', lostNames()), 'defaults')
    end

    -- (2026-12-17, review) Attack "by job" says something else for some jobs than before: once, who
    local quiet, shoots = {}, {}
    for _, info in ipairs(plan.joinWas ~= nil and plan.joinWas.attack and type(xi.alliance.attackNow) == 'function' and list or {}) do
        local okA, attack = pcall(xi.alliance.attackNow, info.entity, player)
        local byJob = okA and attack ~= nil and not attack.chosen
        local into = byJob and ((attack.mode == 'ranged' and info.job == 'COR' and shoots) or (attack.mode == 'off' and info.job ~= 'BLM' and quiet)) or {}
        into[#into + 1] = info.shown or info.name
    end

    if #quiet > 0 then
        add(string.format('Attack "by job" is new: %s no longer hit%s (a hit feeds the monster TP). To let them hit: Attack Melee (Plan > Members)',
            table.concat(quiet, ', '), #quiet == 1 and 's' or ''), 'members', #quiet == 1 and quiet[1] or nil)
    end

    if #shoots > 0 then
        add(string.format('Attack "by job" is new: %s shoot%s and no longer hit%s. To let them hit: Attack Melee (Plan > Members)',
            table.concat(shoots, ', '), #shoots == 1 and 's' or '', #shoots == 1 and 's' or ''), 'members', #shoots == 1 and shoots[1] or nil)
    end

    -- (2026-12-17, the owner) Attack against a member's rules, its weapon and its job
    for _, info in ipairs(type(xi.alliance.attackNow) == 'function' and list or {}) do
        local okA, attack = pcall(xi.alliance.attackNow, info.entity, player)
        local shown = info.shown or info.name
        if not okA or attack == nil then
            -- (not read for it)
        elseif attack.chosen and attack.rule and not attack.rules then
            add(string.format('%s: Attack is %s, so its rule "Ranged attack" is not used', shown, attack.mode == 'melee' and 'Melee' or 'Off'), 'members', shown)
        elseif attack.mode == 'ranged' and attack.missing ~= nil then
            add(string.format('%s: Attack is Ranged and it has %s: it neither shoots nor hits', shown, attack.missing), 'members', shown)
        elseif attack.value == 1 and attack.mode == 'ranged' then
            add(string.format('%s: Attack "on" is Ranged now: it shoots and no longer hits. Melee lets it hit', shown), 'members', shown)
        end

        local away = okA and attack ~= nil and attack.mode == 'ranged' and type(xi.alliance.call) == 'function' and tonumber(xi.alliance.call(info.entity, 'away')) or 0
        if away > 25 then
            add(string.format('%s: stands back %d yalms, further than it can shoot (25)', shown, away), 'members', shown)
        end
    end

    if plan.joinWas ~= nil and plan.joinWas.weak ~= nil then
        add(string.format('Two new rows for everyone: Weakness "%s", as this plan did until now, and Wait for Raise 3 minutes',
            plan.joinWas.weak == 'act' and 'Act normally' or 'Rest'), 'defaults')
    end

    -- (2026-12-17) hold rows add up now: who holds more than its first row says, in one line
    local grown, also = {}, {}
    local calls = rawget(xi.alliance, 'calls')
    local lists = { type(calls) == 'table' and type(calls.readOrder) == 'function' and calls.readOrder(plan.defaultCalls) or {} }
    for _, tactic in pairs(plan.tactics) do
        lists[#lists + 1] = type(tactic) == 'table' and type(tactic.on) == 'table' and tactic.on or nil
    end

    for _, info in ipairs(type(calls) == 'table' and type(calls.holdsGrew) == 'function' and list or {}) do
        local more = nil
        for _, rows in ipairs(lists) do
            more = more or calls.holdsGrew(player, rows, info.entity)
        end

        if more ~= nil then
            grown[#grown + 1], also[more] = info.shown or info.name, true
        end
    end

    if #grown > 0 then
        local what = (also.melee and also.magic) and 'melee and magic' or string.format('%s too', also.magic and 'magic' or 'melee')
        add(string.format('%s hold%s %s: rows add up now', table.concat(grown, ', '), #grown == 1 and 's' or '', what), 'defaults',
            #grown == 1 and grown[1] or nil)
    end

    for _, role in ipairs(plans.SHOWN_ROLES) do
        local ok, members = pcall(xi.alliance.role, player, role)
        local nobody = ok and type(members) == 'table' and #members == 0
        if nobody and plan.roles[role] ~= nil then
            local shown = {}
            for i, name in ipairs(plan.roles[role]) do
                shown[i] = type(xi.alliance.shownName) == 'function' and xi.alliance.shownName(player, name) or name
            end

            add(string.format('%s: nobody in this role is out (%s)', role, table.concat(shown, ', ')), 'roles')
        elseif nobody and #list > 0 and (role == 'tanks' or role == 'healers') then
            add(string.format('%s: nobody (no member is set as one, and no job that is one is out)', role), 'roles')
        end
    end

    -- (2026-12-17, the owner: no hidden block on Provoke and Flash, the check says it) who takes hate without being one of the tanks,
    -- and a tank whose rules hold nothing to take it with
    local tanks = {}
    for _, info in ipairs(type(xi.alliance.hateRows) == 'function' and type(xi.alliance.hasRole) == 'function' and list or {}) do
        local okH, hate = pcall(xi.alliance.hateRows, info.entity)
        local okT, tank = pcall(xi.alliance.hasRole, info.entity, 'tanks')
        local shown = info.shown or info.name
        if not okH or hate == nil or not okT then
            -- (its rules are not known here)
        elseif tank and not hate.any then
            add(string.format('%s is a tank without Provoke, Flash or another hate tool', shown), 'roles', shown)
        elseif tank then
            tanks[#tanks + 1] = { entity = info.entity, shown = shown, turns = hate.turns }
        elseif not tank and hate.loose ~= nil then
            add(string.format('%s has %s but is not in the Tanks', shown, hate.loose), 'roles', shown)
        end
    end

    -- (2026-12-17, review) two tanks, and one that is not the main tank does not ask who the main tank is on
    local okMain, order = pcall(xi.alliance.role, player, 'tanks')
    local main = (okMain and type(order) == 'table' and order[1]) or (tanks[1] ~= nil and tanks[1].entity) or nil
    for _, tank in ipairs(#tanks > 1 and tanks or {}) do
        if tank.turns ~= nil and tank.entity:getID() ~= main:getID() then
            add(string.format('%s and the main tank take the monster from each other by turns: its %s needs "The main tank is not on this monster"', tank.shown, tank.turns),
                'roles', tank.shown)
        end
    end

    plans.checkPuller(player, list, add)

    -- (2026-12-14, item 30) the slots' Rule Sets: gone, or for another job
    for _, line in ipairs(plans.setProblems(player, plan, byName)) do
        add(line, 'members', string.match(line, '^([^:]+):'))
    end

    -- (2026-12-14, roles follow the rows) a formed alliance's sleepers, stunners and raisers without a row for it
    local okGaps, gaps = pcall(xi.alliance.ruleGaps, player)
    for _, line in ipairs(okGaps and type(gaps) == 'table' and gaps or {}) do
        add(tostring(line), 'roles')
    end

    -- a kiter needs something to stay ahead with: Flee, Gravity or Bind, a Mazurka, or faster feet
    local okKite, kiters = pcall(xi.alliance.role, player, 'kiters')
    local covered = string.find(positions, 'kiter', 1, true) ~= nil -- (alliance_marks.lua said it already)
    for _, member in ipairs(okKite and not covered and kiters or {}) do
        local tool = member:getSpeed() > member:getBaseSpeed()
        for _, job in ipairs({ xi.job.THF, xi.job.RDM, xi.job.BLM, xi.job.BRD, xi.job.NIN }) do
            tool = tool or member:getMainJob() == job or member:getSubJob() == job
        end

        if not tool then
            add(string.format('%s is a kiter without a speed tool (Flee, Gravity, Bind, Mazurka, fast feet)', member:getName()), 'roles', member:getName())
        end
    end

    -- the stun watchlist against a target that cannot be stunned: your target when it is a monster, else the kill target
    local target = player:getCursorTarget()
    if target == nil or target:getObjType() ~= xi.objType.MOB then
        local okKill, mob = pcall(xi.alliance.killTarget, player)
        target = okKill and mob or nil
    end

    local stuns = plan.watchlists.stun ~= nil and #plan.watchlists.stun > 0
    if target ~= nil and (stuns or plan.roles.stunners ~= nil) then
        local okImmune, immune = pcall(function()
            return target:hasImmunity(xi.immunity.STUN)
        end)

        if okImmune and immune then
            add(string.format('%s cannot be stunned: the stun watchlist and the stunners do nothing against it', target:getName()), 'roles')
        end
    end

    return out, tags
end

-- (2026-12-16, the orders bar's own buttons) "!squad plan check call <order as typed after /p>": would this order be taken? The
-- check a tactic's row gets (alliance_calls.lua C.check, the who-forms too); nothing is changed. Blanks may be written as _.
-- Answers squadpanel:alok|call|1|<standing 1/0>|<kind or -> (standing: it stays until ended, as a row of its kind; 0: it
-- happens once), or squadpanel:alno|call|-|-|<why> ("not an order" for a "!" or "/" command line)
plans.checkCall = function(player, words)
    local parts = {}
    for i = 3, #words do
        parts[#parts + 1] = tostring(words[i])
    end

    local text = string.gsub(table.concat(parts, ' '), '_', ' ')
    local calls = rawget(xi.alliance, 'calls')
    local why, kind = nil, nil
    if string.match(text, '^%s*[!/]') then
        why = 'not an order'
    elseif words[10] ~= nil then
        why = plans.CUT
    elseif text == '' then
        why = 'which order? !squad plan check call <order as typed after /p>'
    elseif type(calls) ~= 'table' or type(calls.check) ~= 'function' then
        why = 'the calls are not loaded here'
    else
        local okC, problem, k = pcall(calls.check, player, text)
        why = not okC and string.format('the order could not be read (%s)', tostring(problem)) or problem
        kind = k
    end

    if why ~= nil then
        tell(player, string.sub(string.format('squadpanel:alno|call|-|-|%s', (string.gsub(tostring(why), '|', '/'))), 1, plans.LINE))
        return
    end

    -- (a standing order: a row of the Defaults, or a kind kept as an order by hand with its chip, such as "keep asleep <t>")
    local handKinds = type(calls.HAND_KINDS) == 'table' and calls.HAND_KINDS or {}
    local standing = (plans.rowKey(text) ~= nil or handKinds[kind]) and 1 or 0
    tell(player, string.format('squadpanel:alok|call|1|%d|%s', standing, (standing == 1 and kind) or (kind ~= 'once' and kind) or '-'))
end

-- (2026-12-17, soak: a line of the check ended in the middle of a word) a text in parts of at most `room` characters, cut between words;
-- a further part starts with "... "
plans.parts = function(text, room)
    local out, head = {}, ''
    while #head + #text > room do
        local cut = room - #head
        local at = string.find(string.sub(text, 1, cut + 1), ' [^ ]*$') or cut + 1
        out[#out + 1] = string.format('%s%s', head, string.sub(text, 1, at - 1))
        text, head = string.gsub(string.sub(text, at), '^ +', ''), '... '
    end

    out[#out + 1] = string.format('%s%s', head, text)
    return out
end

commands.check = function(player, words)
    if string.lower(tostring(words and words[2] or '')) == 'call' then
        plans.checkCall(player, words)
        return
    end

    local lines, tags = plans.check(player)
    plans.checkCount(player, lines)
    -- (servermenu 1.83, the Setup view: cap word alliance2) "check ui": the same lines for the menu, kept out of the chat log.
    -- (2026-12-16, plans1) with the part of the plan and who at the end: alck|<line, at most 110>|<part>|<who>
    if string.lower(tostring(words and words[2] or '')) == 'ui' then
        for i, line in ipairs(lines) do
            local text = string.gsub(line, '|', '/')
            if plans.on(player) then
                local who = string.sub(string.gsub(tostring(tags[i].who), '[|,]', ' '), 1, 15)
                -- (2026-12-16, review) the text is cut so the whole line fits (plans.LINE), part and who kept whole; the rest comes
                -- as a line of its own (alckend counts the things to look at, not the lines)
                local room = math.min(110, plans.LINE - #'squadpanel:alck|' - 2 - #tostring(tags[i].part) - #who)
                for _, part in ipairs(plans.parts(text, room)) do
                    tell(player, string.format('squadpanel:alck|%s|%s|%s', part, tags[i].part, who))
                end
            else
                for _, part in ipairs(plans.parts(text, plans.LINE - #'squadpanel:alck|')) do
                    tell(player, string.format('squadpanel:alck|%s', part))
                end
            end
        end

        tell(player, string.format('squadpanel:alckend|%d', #lines))
        return
    end

    if #lines == 0 then
        tell(player, 'Plan check: nothing to report.')
        return
    end

    tell(player, string.format('Plan check, %d to look at:', #lines))
    for _, line in ipairs(lines) do
        for n, part in ipairs(plans.parts(line, plans.LINE)) do
            tell(player, string.format('%s%s', n == 1 and '- ' or '  ', part))
        end
    end
end

-- The macro lines kept in the plan, or, when it has none, lines made from what it holds
plans.macroLines = function(plan, zoneId)
    if #plan.macros > 0 then
        return plan.macros, true
    end

    local out = {}
    if plan.roles.tanks ~= nil and #plan.roles.tanks > 1 then
        out[#out + 1] = '/p tank swap'
    end

    local layouts = plan.zones[zoneId] and plan.zones[zoneId].layouts or {}
    local names = {}
    for name in pairs(plan.tactics) do
        names[#names + 1] = name
    end

    for name in pairs(layouts) do
        names[#names + 1] = plan.tactics[name] == nil and name or nil
    end

    table.sort(names)
    for _, name in ipairs(names) do
        if plan.tactics[name] ~= nil and layouts[name] ~= nil then
            out[#out + 1] = string.format('/p tactic %s  +  /p layout %s   (one macro)', name, name)
            out[#out + 1] = string.format('/p tactic %s off', name)
        elseif plan.tactics[name] ~= nil then
            out[#out + 1] = string.format('/p tactic %s   |   /p tactic %s off', name, name)
        else
            out[#out + 1] = string.format('/p layout %s', name)
        end
    end

    for _, line in ipairs({ '/p hold melee   |   /p hold off', '/p 2hr', '/p to recovery', '/p readycheck', '/p reset' }) do
        out[#out + 1] = line
    end

    return out, false
end

commands.macros = function(player, words)
    local c = xi.alliance.ensure(player)
    local plan = plans.working(player)
    local what = string.lower(tostring(words[2] or ''))
    if what == 'add' or what == 'clear' then
        local line = plans.line(table.concat(words, ' ', 3), 120)
        if what == 'add' and (line == nil or #plan.macros >= plans.MAX_LIST) then
            tell(player, string.format('!squad plan macros add <line>   (at most %d lines)', plans.MAX_LIST))
            return
        end

        plan.macros = what == 'add' and plan.macros or {}
        plan.macros[#plan.macros + 1] = what == 'add' and line or nil
        xi.alliance.touch(player)
        tell(player, what == 'add' and string.format('Macro line %d: %s', #plan.macros, line) or 'The plan has no macro lines of its own now.')
        return
    end

    local lines, own = plans.macroLines(plan, player:getZoneID())
    local suggested = 'Suggested macro lines for this plan (copy them into your macros; macros add <line> keeps your own):'
    tell(player, own and 'Macro lines of this plan (copy them into your macros):' or suggested)
    for _, line in ipairs(lines) do
        tell(player, string.format('  %s', line))
    end
end

-- (2026-12-15) how many rows of the rules of the members out name the tactic: in play only while it is on, not in play
-- while it is on, and on how many members. nil when no rules are known here (gambits_member.lua M.tacticRows)
plans.tacticUse = function(player, name)
    local count = xi.alliance.tacticRows
    if type(count) ~= 'function' then
        return nil
    end

    local inRows, notRows, members, known = 0, 0, 0, false
    for _, member in ipairs(xi.alliance.all(player) or {}) do
        local okC, onlyOn, notOn = pcall(count, member, name)
        if okC and onlyOn ~= nil then
            known = true
            inRows, notRows = inRows + onlyOn, notRows + (notOn or 0)
            members = members + ((onlyOn + (notOn or 0) > 0) and 1 or 0)
        end
    end

    if not known then
        return nil
    end

    return inRows, notRows, members
end

-- (2026-12-15) the example in a new, empty plan, so a player sees how a tactic works: off, it changes nothing until it is
-- called. "hold" stops the damage (hate, cures and support go on); "away 20" keeps everyone but the main tank 20 yalms from
-- the monster in fights (alliance_marks.lua: the tank keeps it, a healer still steps in to cure; 20 is a Cure's range, the
-- plan check warns beyond it). Off: the holds and positions go back to the plan's Defaults. Deleted (or renamed) once, it is
-- not put in a new plan again for that character (char var plans.EXAMPLE_VAR)
plans.EXAMPLE     = { name = 'fallback', about = 'stop and step back: hold, everyone but the tank 20 yalms off',
    on = { 'hold', 'away 20' } }
plans.EXAMPLE_VAR = '[Ally]NoExampleTactic'

plans.addExample = function(player, plan)
    local okV, gone = pcall(player.getCharVar, player, plans.EXAMPLE_VAR)
    if
        not okV or
        gone ~= 0 or
        type(plan) ~= 'table' or
        (type(plan.tactics) == 'table' and next(plan.tactics) ~= nil)
    then
        return plan
    end

    local example = plans.EXAMPLE
    plan.tactics = plan.tactics or {}
    plan.tactics[example.name] = plans.cleanTactic({ about = example.about, on = example.on })
    return plan
end

-- (2026-12-15) for whom a tactic is on now: 'all' (everyone), 'parties' ('pt2 pt3': whole parties), 'some' (names) or 'off';
-- and who, for the panel's alts line (it fits the 140-byte cut)
plans.tacticState = function(player, c, name)
    local all = xi.alliance.all(player) or {}
    if #all == 0 then
        local everyone = c ~= nil and c.tactics.default[name] == true
        return everyone and 'all' or 'off', everyone and 'everyone' or '-'
    end

    local onNames, byParty, count = {}, {}, 0
    for _, member in ipairs(all) do
        local party = xi.alliance.partyOf(member)
        local on = (xi.alliance.playerTactics(member) or {})[name] == true
        byParty[party] = byParty[party] or { on = 0, off = 0 }
        byParty[party][on and 'on' or 'off'] = byParty[party][on and 'on' or 'off'] + 1
        onNames[#onNames + 1] = on and member:getName() or nil
        count = count + (on and 1 or 0)
    end

    if count == 0 then
        return 'off', '-'
    elseif count == #all then
        return 'all', 'everyone'
    end

    local whole, parties = true, {}
    for party = 1, 3 do
        local seen = byParty[party]
        if seen ~= nil and seen.on > 0 then
            whole = whole and seen.off == 0
            parties[#parties + 1] = string.format('pt%d', party)
        end
    end

    if whole then
        return 'parties', table.concat(parties, ' ')
    end

    local shown = {}
    for i, who in ipairs(onNames) do
        local text = table.concat(shown, ', ')
        if #text + #who + 8 > 96 then
            return 'some', string.format('%s +%d', text, #onNames - i + 1)
        end

        shown[#shown + 1] = who
    end

    return 'some', table.concat(shown, ', ')
end

-- an empty plan as this character starts one: with the example while it has not deleted it
plans.blank = function(player)
    return plans.addExample(player, plans.empty())
end

-- (2026-12-15) the words of "!squad plan tactic" that are not tactic names
plans.TACTIC_WORDS =
{
    delete = true, show = true, rename = true, about = true, on = true, off = true, add = true, remove = true, up = true,
    down = true, clear = true, set = true, pin = true, unpin = true,
}

-- (2026-12-15) the edits of a list of calls (a tactic's, the plan's Defaults)
plans.EDITS = { add = true, set = true, remove = true, up = true, down = true, clear = true }

-- (said for a call or a description that may have lost its end: see commands.tactic)
plans.CUT = 'a command carries nine words, the end may be missing: write a long text with _ for its blanks (pt2_and_pt3_hold)'

plans.TACTIC_USAGE =
{
    '!squad plan tactic <name> [what it is for] | <name> about <text> | <name> show | <name> rename <new> | <name> delete',
    '!squad plan tactic <name> add <call> | set <n> <call> | remove|up|down <n> | clear  (the calls it makes when turned on)',
}
plans.NO_OFF_LIST = 'A tactic has no list for turning off any more: turning it off returns what it changed to the plan\'s Defaults (!squad plan default).'

-- (2026-12-16, F5) the numbers of the plan's Defaults rows as the player reads them (the rule of the list: read from the top,
-- the first row of a kind that fits a member decides): the player's own rows are 1 to k from the top, the base rows follow,
-- k + 1 to k + 7; the list itself keeps the base rows first (plans.cleanDefaults). -> { stored = shown n -> place in the list,
-- shown = place in the list -> n }
plans.rowNumbers = function(list)
    local base = #plans.BASE
    local own = math.max(#list - base, 0)
    return
    {
        stored = function(n)
            if n == nil then
                return nil
            elseif n <= own then
                return base + n
            end

            return n - own
        end,
        shown = function(i)
            if i <= base then
                return own + i
            end

            return i - base
        end,
    }
end

-- (2026-12-15) one edit of a list of calls, a tactic's or the plan's Defaults: op add | set | remove | up | down | clear, the
-- words from `at` on are <n> and / or <call> (a call may be one word with _ for its blanks, plans.CUT). The first `fixed`
-- rows stay where they are (the Defaults' base rows: set changes them, nothing removes or moves them). check(call, n)
-- says why a call may not stand in row n, or nil. numbers: plans.rowNumbers for the Defaults (the n typed and said are the
-- read order), nil for a tactic's list (the n is the place). -> nil when the list was changed, else why not; and a line to say
-- when two hold rows were made one (plans.mergeHold)
-- (2026-12-16, F5) The list is read from the top (the first row of a kind that fits a member decides): a new row goes to the
-- top of the player's own rows, "up" moves a row towards the top
local function editCalls(list, op, words, at, most, fixed, check, numbers)
    if numbers == nil then
        local function same(n)
            return n
        end

        numbers = { stored = same, shown = same }
    end

    local typed = xi.alliance.number(words[at], 1, #list)
    local n = typed ~= nil and numbers.stored(math.floor(typed)) or nil
    if op == 'clear' then
        for i = #list, fixed + 1, -1 do
            list[i] = nil
        end

        return nil
    elseif op ~= 'add' and n == nil then
        return #list == 0 and 'the list is empty' or string.format('which row? a number from 1 to %d', #list)
    elseif op == 'remove' and n <= fixed then
        return string.format('row %d is always there: change it (set %d <call>), it cannot be removed', numbers.shown(n), numbers.shown(n))
    elseif (op == 'up' or op == 'down') and n <= fixed then
        return 'the rows for everyone come last, after your rows: they can be changed, not moved'
    elseif op == 'up' and n - 1 <= fixed then
        return string.format('row %d is at the top already', numbers.shown(n))
    elseif op == 'down' and n >= #list then
        return string.format('row %d is the last of your rows already', numbers.shown(n))
    elseif op == 'remove' then
        table.remove(list, n)
        return nil
    elseif op == 'up' or op == 'down' then
        local to = op == 'up' and n - 1 or n + 1
        list[n], list[to] = list[to], list[n]
        return nil
    end

    local call = plans.callText(string.gsub(table.concat(words, ' ', op == 'set' and at + 1 or at), '_', ' '))
    local row = op == 'set' and n or nil
    if words[9] ~= nil then
        return plans.CUT
    elseif call == nil then
        return string.format('a call is a party chat line of letters, digits and blanks, %d characters at most', plans.CALL_TEXT)
    end

    for i, had in ipairs(list) do
        if had == call and i ~= row then
            return string.format('%s is in the list already', call)
        end
    end

    local why = check(call, row or fixed + 1)
    if why ~= nil then
        return why
    end

    -- (code review 2026-12-15) one row per who and kind: two rows that say the same thing for the same members contradict
    -- each other. (second review 2026-12-15) Two holds for the same who add up: they become one row, where the first one stood
    local key = plans.rowKey(call)
    for i, had in ipairs(key ~= nil and list or {}) do
        local merged = i ~= row and plans.mergeHold(had, call) or nil
        if merged ~= nil then
            list[i] = merged
            if op == 'set' then
                table.remove(list, row)
            end

            local place = (op == 'set' and row < i) and i - 1 or i
            return nil, string.format('%s and %s add up: row %d is %s now', had, call, numbers.shown(place), merged)
        elseif i ~= row and plans.rowKey(had) == key then
            local who = string.match(key, '^(.-)|')
            return string.format('row %d (%s) says that already for %s: change that row (set %d <call>) or remove it', numbers.shown(i), had,
                who == '' and 'everyone' or who, numbers.shown(i))
        end
    end

    if op == 'add' and #list >= most then
        -- (review 2026-12-16) and what to do
        return fixed > 0 and string.format('%d rows at most: remove a row first', most) or string.format('%d calls at most', most)
    elseif op == 'add' then
        table.insert(list, fixed + 1, call)
        return nil
    end

    list[row] = call
    return nil
end

-- (2026-12-15) why a call may not stand in row n of the plan's Defaults, or nil. Rows 1 to 3 (plans.BASE) take their kind
-- only, for everyone; the other rows take what stands until it is changed: holds, positions, auto-assist,
-- support, a burst element, for everyone or behind a who. Not what happens once (it would be made again at every reset),
-- not a tactic, not a monster of the fight (kill, kite, keep asleep), nothing a tactic may not call either
-- (2026-12-16, F5) n is the place in the list (the base rows first); numbers (plans.rowNumbers) says the rows as the player
-- reads them
plans.defaultProblem = function(player, call, n, numbers)
    local base = plans.baseOf(call)
    local shownN, shownBase = n, base
    if numbers ~= nil then
        shownN, shownBase = numbers.shown(n), base ~= nil and numbers.shown(base) or nil
    end

    if n <= #plans.BASE then
        return base ~= n and string.format('row %d is %s', shownN, plans.BASE[n].about) or nil
    elseif base ~= nil then
        return string.format('row %d says that for everyone: change it there (!squad plan default set %d %s)', shownBase, shownBase,
            (string.gsub(call, ' ', '_')))
    end

    local calls = rawget(xi.alliance, 'calls')
    if type(calls) ~= 'table' or type(calls.check) ~= 'function' then
        return 'the calls are not loaded here'
    end

    local okC, why, kind, word = pcall(calls.check, player, call)
    if not okC then
        return string.format('the call could not be read (%s)', tostring(why))
    elseif why ~= nil then
        return why
    elseif kind == 'once' then
        return string.format('%s happens once: in the Defaults it would be made again at every reset. Call it, or put it in a tactic', call)
    elseif kind == 'tactic' then
        return 'a tactic is turned on by you or by another tactic, not by the Defaults'
    elseif kind == 'kill' or kind == 'kite' or word == 'keep' then
        return string.format('%s is about a monster of the fight: call it, or put it in a tactic', call)
    elseif type(calls.notDefault) == 'function' and calls.notDefault(call) ~= nil then
        return calls.notDefault(call)
    end

    return nil
end

-- (2026-12-16) the plan's Defaults become `list`: kept in the plan, and in force at once for the members out (alliance_calls.lua
-- C.defaultsEdited: what a row that went said goes back, what a row that came says is made; a newer word than an order by
-- hand of that kind). -> nil when kept, else why not; and a line that says what is in force now
plans.keepDefaults = function(player, plan, list)
    local before = plan.defaultCalls
    -- (the Join fights rows changed: the check says no more what they meant before)
    for _, row in ipairs(list) do
        local same = false
        for _, had in ipairs(before) do
            same = same or had == row
        end

        plan.joinWas = (same or not string.match(row, 'join %a+$')) and plan.joinWas or nil
    end

    if plan.joinWas ~= nil then
        plan.joinWas.weak, plan.joinWas.placed, plan.joinWas.gather, plan.joinWas.away, plan.joinWas.persons = nil, nil, nil, nil, nil
        plan.joinWas.attack, plan.joinWas.lost = nil, nil -- (any edit: the player has seen his rows)
        plan.joinWas = next(plan.joinWas) ~= nil and plan.joinWas or nil
    end

    plan.defaultCalls = list
    local room = plans.room(plan)
    if room ~= nil then
        plan.defaultCalls = before
        return room
    end

    xi.alliance.touch(player)
    local calls = rawget(xi.alliance, 'calls')
    if type(calls) ~= 'table' or type(calls.defaultsEdited) ~= 'function' then
        return nil
    end

    local okE, done, problems, out = pcall(calls.defaultsEdited, player, before, list)
    if okE and out > 0 then
        return nil, string.format('In force now for the %d member%s out%s%s.', out, out == 1 and '' or 's',
            #done > 0 and string.format(': %s', table.concat(done, '; ')) or '',
            #problems > 0 and string.format(' | %s', table.concat(problems, '; ')) or '')
    elseif okE then
        return nil, 'Nobody is out: each member gets them as it comes out.'
    end

    return nil
end

-- (2026-12-16, F5) the rule of the Defaults and of a tactic's list, said above the list
plans.ROW_RULE = 'Read from the top: for each member the first row that fits it decides. Hold rows add up. The rows for everyone come last.'

-- the rows of the plan's Defaults in the order they are read, numbered as the player reads them (plans.rowNumbers):
-- { { n, call, base = true for a base row, at = its place in the list, why = why it does nothing, or nil } }
plans.readRows = function(defaultCalls)
    local calls = rawget(xi.alliance, 'calls')
    local list = plans.cleanDefaults(defaultCalls)
    local numbers = plans.rowNumbers(list)
    local out = {}
    for at = #plans.BASE + 1, #list do
        local why = type(calls) == 'table' and type(calls.notDefault) == 'function' and calls.notDefault(list[at]) or nil
        out[#out + 1] = { n = numbers.shown(at), call = list[at], at = at, why = why }
    end

    for at = 1, math.min(#plans.BASE, #list) do
        out[#out + 1] = { n = numbers.shown(at), call = list[at], base = true, at = at }
    end

    return out
end

-- what a command of each kind is about, in the words the menu shows (said when one is cancelled: !squad plan inforce off)
plans.KIND_WORDS =
{
    place = 'where they are', away = 'stand back', side = 'position', spread = 'gather on the tank',
    tankpos = 'tank position', meleepos = 'melee position', rangedpos = 'ranged position', spacing = 'ranged spacing',
    bring = 'bring the enemy', hold = 'hold', hold2hr = 'hold two-hours', join = 'join fights',
    support = 'support a party', mb = 'burst element', engagedist = 'engage distance', getup = 'after a Raise',
    weakness = 'weakness', raisewait = 'wait for Raise', rest = 'rest between fights', restfight = 'rest in fights', keepasleep = 'keep asleep', range = 'range',
    autoattack = 'attack', kite = 'kite', kill = 'primary target',
}

-- (2026-12-17) the In force line of a stop
plans.STOPPED = 'Stopped: until you attack or engage again'

plans.HAND_ORDERS = 'A command you give with /p stays until /p reset (holds, support, burst element) or /p reset all, or until a tactic you turn on gives the same order; In force lists it.'

-- default [show | add <call> | set <n> <call> | remove|up|down <n> | clear | reset]: the plan's Defaults (plans.BASE). The
-- menu's answer (plans1): every aldf line, then alok|default|<rows>; a refusal alno|default|-|<row or ->|<why>
commands.default = function(player, words)
    local plan = plans.working(player)
    local op = string.lower(tostring(words[2] or 'show'))
    if op ~= 'show' and op ~= 'reset' and not plans.EDITS[op] then
        tell(player, '!squad plan default | add <call> | set <n> <call> | remove|up|down <n> | clear | reset')
        return
    end

    local list = plans.cleanDefaults(plan.defaultCalls)
    local now = nil
    local why = nil
    local numbers = plans.rowNumbers(list)
    if op == 'reset' then
        list = plans.cleanDefaults({})
    elseif op ~= 'show' then
        why = editCalls(list, op, words, 3, plans.DEFAULT_CALLS, #plans.BASE, function(call, n)
            return plans.defaultProblem(player, call, n, numbers)
        end, numbers)
    end

    if why == nil and op ~= 'show' then
        why, now = plans.keepDefaults(player, plan, list)
    end

    if why ~= nil then
        plans.no(player, 'default', '-', words[3] or '-', string.format('Not kept: %s.', why))
        return
    end

    -- (2026-12-21, the owner: every Add an order and every change in the Defaults said the whole list in chat, 20 lines and more:
    -- "Jag förstår inte varför vi behöver ett meddelande där alls") an edit says nothing in chat: the menu shows the rows and
    -- In force. Only what could not be put in force on a member is said; a refusal still is (plans.no above). The list itself:
    -- !squad plan default
    if op ~= 'show' then
        local problems = now ~= nil and string.match(now, ' | (.+)%.$') or nil
        if problems ~= nil then
            tell(player, string.sub(string.format('Kept, but not in force on every member: %s.', problems), 1, plans.LINE))
        end

        plans.sayDefaults(player, plan)
        plans.ok(player, 'default', #plan.defaultCalls)
        return
    end

    tell(player, 'The plan\'s Defaults, what holds when no tactic is on (applied at form, at plan load, and by /p reset all):')
    tell(player, plans.ROW_RULE)
    for _, row in ipairs(plans.readRows(plan.defaultCalls)) do
        local note = ''
        if row.base then
            note = '  (for everyone)'
        elseif row.why ~= nil then
            note = string.format('  (does nothing: %s)', row.why)
        end

        tell(player, string.format('  %d %s%s', row.n, row.call, note))
    end

    tell(player, plans.NOTHING_ELSE)
    tell(player, 'Change them: !squad plan default add <call> | set <n> <call> | remove|up|down <n> | clear | reset (a new plan\'s rows).')
    tell(player, plans.HAND_ORDERS)
end

-- (2026-12-16, plans: the release's !squad engage | defend | fighton | follow | idlerest, alliance_calls.lua C.command) the row of
-- this who ('' everyone, 'pt2') and kind becomes `call` (the whole row, without the who), or, for a party's row, goes (call nil).
-- The same keeping as an edit of the Defaults (plans.keepDefaults), the same answer
plans.setRow = function(player, who, kind, call)
    local plan = plans.working(player)
    local list = plans.cleanDefaults(plan.defaultCalls)
    local text = call ~= nil and (who ~= '' and string.format('%s %s', who, call) or call) or nil
    local at = nil
    for n, row in ipairs(list) do
        at = plans.rowKey(row) == string.format('%s|%s', who, kind) and n or at
    end

    for n, row in ipairs(who == '' and plans.BASE or {}) do
        at = (at == nil and row.kind == kind) and n or at
    end

    local why = nil
    local numbers = plans.rowNumbers(list)
    if text == nil and at ~= nil then
        table.remove(list, at)
    elseif text ~= nil and at ~= nil then
        why = plans.defaultProblem(player, text, at, numbers)
        list[at] = why == nil and text or list[at]
    elseif text ~= nil and #list >= plans.DEFAULT_CALLS then
        why = string.format('%d rows at most: remove a row first', plans.DEFAULT_CALLS)
    elseif text ~= nil then
        -- (2026-12-16, F5) a new row goes to the top of the player's own rows: what was just said decides
        why = plans.defaultProblem(player, text, #plans.BASE + 1, numbers)
        if why == nil then
            table.insert(list, #plans.BASE + 1, text)
        end
    end

    local now = nil
    if why == nil then
        why, now = plans.keepDefaults(player, plan, list)
    end

    if why ~= nil then
        plans.no(player, 'default', '-', '-', string.format('Not kept: %s.', why))
        return
    end

    -- (2026-12-17, review) Join fights in words: "!squad engage" may have changed "with me only"
    local calls = rawget(xi.alliance, 'calls')
    local words = kind == 'join' and type(calls) == 'table' and (calls.JOIN_WORDS or {})[string.match(text or '', 'join (%a+)$') or ''] or nil
    tell(player, string.format('The plan\'s Defaults: %s%s.%s', text or string.format('%s as everyone', who), words ~= nil and string.format(' (%s)', words) or '',
        now ~= nil and string.format(' %s', now) or ''))
    plans.sayDefaults(player, plan)
    plans.ok(player, 'default', #plan.defaultCalls)
end

-- (2026-12-16, F5) one member's own row of a kind (who: its name as the rows read it) becomes `call` (the row without the who):
-- the release's !squad restfight and the Members setter's rest= go here with plans (one store: the Defaults). Its old row of
-- that kind goes; the new one goes to the top of the player's own rows, so it decides for the member, unless no other own row
-- of that kind is left and the base row says the same (then the base row is enough). Kept and in force at once as an edit of
-- the Defaults (plans.keepDefaults), said by the caller. -> nil when kept, else why not
plans.memberRow = function(player, who, kind, call)
    local plan = plans.working(player)
    local list = plans.cleanDefaults(plan.defaultCalls)
    local key = string.format('%s|%s', who, kind)
    for n = #list, #plans.BASE + 1, -1 do
        if plans.rowKey(list[n]) == key then
            table.remove(list, n)
        end
    end

    local others, base = false, nil
    for n, row in ipairs(list) do
        local rowKey = plans.rowKey(row) or ''
        if n <= #plans.BASE and plans.BASE[n].kind == kind then
            base = row
        elseif n > #plans.BASE and string.match(rowKey, '|(.*)$') == kind then
            others = true
        end
    end

    if others or base ~= call then
        local text = string.format('%s %s', who, call)
        local why = plans.defaultProblem(player, text, #plans.BASE + 1)
        if why ~= nil then
            return why
        elseif #list >= plans.DEFAULT_CALLS then
            return string.format('%d rows at most: remove a row first', plans.DEFAULT_CALLS)
        end

        table.insert(list, #plans.BASE + 1, text)
    end

    local why = plans.keepDefaults(player, plan, list)
    return why
end

-- (2026-12-17) A character got another name: plans, line-ups and the live records know a member by its character's name.
-- squad_recruits.lua tells it after every BotRename that went through (a squadmate renamed with !squad rename, at its
-- character's next log in; a squadmate's character that takes its own name back; a bot player that gives its name to one, and
-- the undo of that), and when a squadmate's new character gets another name than its card. Told by character id and names, so it
-- works for a player who is away or between areas: the records are kept by id, the other plans are in the store.

-- words of a call after which a name is a monster's, a mark's, a route's or a tactic's, never a member's
plans.NOT_A_MEMBER = { kill = true, primary = true, attack = true, asleep = true, to = true, layout = true, bring = true,
    kite = true, tactic = true, mark = true, route = true }

-- one line of calls ("koten and mira hold", a macro line "/p koten tank swap", '/ma "Cure IV" Koten') with the member `old` called
-- `new` (lower case both; a word written with a capital keeps one). seated: the plan lines a member of that name up, so a name
-- that is a job too ("sam hold") is the member. -> the line as it was when it does not name it, or could not be read with the
-- new name
plans.renameInLine = function(line, old, new, seated)
    local ally = xi.alliance
    local reserved = type(ally.RESERVED) == 'table' and ally.RESERVED[old] and not (seated and (ally.JOB_ID or {})[old])
    if reserved then
        return line
    end

    local hit, about, quoted = false, false, false
    -- (a chat macro other than /p: the name may stand anywhere outside quotes, "/ma "Sleep" Koten")
    local command = string.match(line, '^%s*([/!]%a+)')
    local calls = command == nil or command == '/p' or command == '!p' or command == '/party'
    local out = string.gsub(line, '[^%s;]+', function(word)
        local key = string.lower(word)
        local inside = quoted
        local _, quotes = string.gsub(word, '"', '')
        quoted = (quotes % 2 == 1) ~= quoted
        if calls and plans.NOT_A_MEMBER[key] then
            about = true
        elseif key == old and not inside and not about then
            hit = true
            return word == key and new or string.gsub(new, '^%l', string.upper)
        end

        return word
    end)

    if not hit then
        return line
    end

    -- (a new name that is a word of the calls would make another call of the line)
    local reader = rawget(ally, 'calls')
    if command == nil and type(reader) == 'table' and type(reader.rowKey) == 'function' then
        local okWas, _, kindWas, _, whoWas = pcall(reader.rowKey, line, true)
        local okNow, _, kindNow, _, whoNow = pcall(reader.rowKey, out, true)
        local _, wordsWas = string.gsub(okWas and whoWas or '', '%S+', '')
        local _, wordsNow = string.gsub(okNow and whoNow or '', '%S+', '')
        if not okNow or kindWas ~= kindNow or wordsWas ~= wordsNow then
            return line
        end
    end

    return out
end

-- does this plan line up or name in a role somebody of this name?
plans.namesMember = function(plan, name)
    for party = 1, 3 do
        for _, listed in ipairs(type(plan.lineup) == 'table' and plan.lineup[party] or {}) do
            if listed == name then
                return true
            end
        end

        for _, slot in pairs(type(plan.slots) == 'table' and plan.slots[party] or {}) do
            if type(slot) == 'table' and slot.name == name then
                return true
            end
        end
    end

    for _, list in pairs(type(plan.roles) == 'table' and plan.roles or {}) do
        for _, listed in ipairs(list) do
            if listed == name then
                return true
            end
        end
    end

    return false
end

-- `old` in a list of names becomes `new` at its place (a `new` elsewhere in it goes: below). -> true when it was in it
local function renameInList(list, old, new)
    local had = false
    for _, listed in ipairs(list) do
        had = had or listed == old
    end

    for i = had and #list or 0, 1, -1 do
        if list[i] == new then
            table.remove(list, i)
        elseif list[i] == old then
            list[i] = new
        end
    end

    return had
end

-- every place of one plan that names the member: its seat (line-up and slot; the slot keeps the member's settings per job), the
-- roles and turn orders, the rows of the Defaults, the lists of the tactics, the macro lines. A character's name is nobody
-- else's, so a `new` the plan has already is a member that is gone (or this one under its squad name): the place of `old`
-- stays, that one goes. -> true when the plan named it
plans.renameInPlan = function(plan, old, new)
    local hit, seated = false, plans.namesMember(plan, old)
    for party = 1, 3 do
        local slots = type(plan.slots) == 'table' and plan.slots[party] or {}
        for place, slot in pairs(seated and slots or {}) do
            if type(slot) == 'table' and slot.name == new then
                slot.name = nil
                for _, key in ipairs(plans.MEMBER_KEYS) do
                    slot[key] = nil
                end

                slots[place] = not slot.auto and slot or nil
            elseif type(slot) == 'table' and slot.name == old then
                slot.name, hit = new, true
            end
        end
    end

    local lineup = type(plan.lineup) == 'table' and plan.lineup or {}
    local lined = false
    for party = 1, 3 do
        for _, listed in ipairs(lineup[party] or {}) do
            lined = lined or listed == old
        end
    end

    for party = 1, 3 do
        local list = lineup[party] or {}
        for i = lined and #list or 0, 1, -1 do
            if list[i] == new then
                table.remove(list, i)
            end
        end

        hit = renameInList(list, old, new) or hit
    end

    for _, list in pairs(type(plan.roles) == 'table' and plan.roles or {}) do
        hit = renameInList(list, old, new) or hit
    end

    -- (from: the first row that may name a member)
    local function rows(list, from, max)
        local changed = false
        for n = from, #list do
            local row = plans.renameInLine(list[n], old, new, seated)
            if row ~= list[n] and #row <= max then
                list[n], changed = row, true
            end
        end

        return changed
    end

    local defaults = type(plan.defaultCalls) == 'table' and plan.defaultCalls or {}
    if rows(defaults, #plans.BASE + 1, plans.CALL_TEXT) then
        -- (two rows of one kind for the member, now that both name it so: the first decides, as it does when a plan is read)
        local seen = {}
        hit = true
        for n = #plans.BASE + 1, #defaults do
            local key = plans.rowKey(defaults[n]) or defaults[n]
            defaults[n] = not seen[key] and defaults[n] or false
            seen[key] = true
        end

        for n = #defaults, #plans.BASE + 1, -1 do
            if not defaults[n] then
                table.remove(defaults, n)
            end
        end
    end

    hit = rows(type(plan.macros) == 'table' and plan.macros or {}, 1, 120) or hit
    for _, tactic in pairs(type(plan.tactics) == 'table' and plan.tactics or {}) do
        hit = rows(type(tactic) == 'table' and tactic.on or {}, 1, plans.CALL_TEXT) or hit
    end

    return hit
end

-- this player's squadmate of this card name -> true and its character's name in lower case (nil: it has none yet), or false
plans.mateNamed = function(ownerId, name)
    local recruits = rawget(xi, 'recruits')
    if type(recruits) == 'table' and type(recruits.of) == 'function' and type(recruits.loadState) == 'function' then
        local okS, st = pcall(recruits.loadState)
        for _, id in ipairs(okS and type(st) == 'table' and (recruits.callableIds or recruits.of)(ownerId) or {}) do
            if st[id] ~= nil and string.lower(tostring(st[id].mn or '')) == name then
                return true, string.lower(tostring(st[id].name))
            end
        end
    end

    local okQ, squad = pcall(function()
        return GetSquad(ownerId)
    end)
    for _, mate in ipairs(okQ and type(squad) == 'table' and squad or {}) do
        if string.lower(tostring(mate.name)) == name then
            return true, nil
        end
    end

    return false
end

-- is there another character of this name (a bot player, anyone's squadmate's character)?
local function botNamed(name, butId)
    for id, row in pairs(type(BotList) == 'function' and BotList() or {}) do
        if id ~= butId and string.lower(tostring(row.name or '')) == name then
            return true
        end
    end

    return false
end

-- does this player have another squadmate that goes by this name: another one's character, or a card beside the `cards` that are
-- the member's own?
local function otherMate(ownerId, name, butId, cards)
    local recruits = rawget(xi, 'recruits')
    if type(recruits) == 'table' and type(recruits.of) == 'function' and type(recruits.loadState) == 'function' then
        local okS, st = pcall(recruits.loadState)
        for _, id in ipairs(okS and type(st) == 'table' and recruits.of(ownerId) or {}) do
            if id ~= butId and st[id] ~= nil and string.lower(tostring(st[id].name)) == name then
                return true
            end
        end
    end

    local okQ, squad = pcall(function()
        return GetSquad(ownerId)
    end)
    local count = 0
    for _, mate in ipairs(okQ and type(squad) == 'table' and squad or {}) do
        count = count + (string.lower(tostring(mate.name)) == name and 1 or 0)
    end

    return count > cards
end

-- id: the character (nil: a squadmate's card that has none yet). old, new: its names.
-- ownerId: the player whose squadmate it is; nil: a bot player of the world, which may be in several players' plans.
-- card: `old` is the squadmate's card name, not a character's (a card name may be a bot player's too).
-- The name of a bot player may also be the card name of a player's squadmate. In a plan it is then, as alliance_form.lua F.find
-- reads it, the squadmate, unless the plan in use holds the bot itself (the live record knows ids), or the plan names that
-- squadmate by its character's name already.
-- -> how many plans named it, and the names of the plans that could not take the new name (a card only: another squadmate or a
-- bot player of that name is in them)
plans.characterRenamed = function(id, old, new, ownerId, card)
    old, new = string.lower(tostring(old or '')), string.lower(tostring(new or ''))
    if old == new or plans.who(old) ~= old or plans.who(new) ~= new then
        return 0, {}
    end

    local ally = xi.alliance
    local form, calls = rawget(ally, 'form'), rawget(ally, 'calls')
    form, calls = type(form) == 'table' and form or {}, type(calls) == 'table' and calls or {}
    local records = rawget(ally, 'records') or {}
    local store, why = plans.readStore()
    local owners = {}
    if ownerId ~= nil then
        owners[ownerId] = true
    else
        for _, map in ipairs({ records, form.runs or {}, form.mirrors or {} }) do
            for pid in pairs(map) do
                owners[pid] = true
            end
        end

        for _, entry in ipairs(store ~= nil and store.entries or {}) do
            owners[entry.owner] = true
        end
    end

    local changed, clashes, write = 0, {}, false
    for pid in pairs(owners) do
        local live = type(form.heldAs) == 'function' and form.heldAs(pid, old) or nil
        local mate, body = false, nil
        if ownerId == nil then
            mate, body = plans.mateNamed(pid, old)
        end

        -- (2026-12-17, review) two cards may have one name: a card that has no character yet takes no seat of another squadmate,
        -- and a new character does not take the seat that another one's character or card may mean
        local newHeld = card and id == nil and (botNamed(new, nil) or otherMate(pid, new, nil, 0))
        local oldShared = card and id ~= nil and otherMate(pid, old, id, 1)

        -- does `old` in this plan mean this character?
        local function means(plan, inUse)
            if ownerId ~= nil and not card then
                return true
            elseif card and id == nil and plans.namesMember(plan, old) and plans.namesMember(plan, new) and newHeld then
                clashes[#clashes + 1] = plan.name or plans.GENERAL
                return false
            elseif inUse and live ~= nil then
                return live == id
            elseif card then
                return not oldShared and not (plans.namesMember(plan, new) and botNamed(old, id))
            end

            return not mate or (body ~= nil and body ~= old and plans.namesMember(plan, body))
        end

        local c = records[pid]
        local inUse = c ~= nil and type(c.plan) == 'table' and c.plan or nil
        local named = inUse == nil and (live == nil or live == id) and not mate or (inUse ~= nil and means(inUse, true))
        local hit = named and inUse ~= nil and plans.renameInPlan(inUse, old, new)
        if named and type(plans.tanks[pid]) == 'table' then
            renameInList(plans.tanks[pid], old, new)
        end

        if c ~= nil and type(ally.renameMember) == 'function' then
            ally.renameMember(c, id, old, new, named)
        end

        if type(form.renameMember) == 'function' then
            form.renameMember(pid, id, old, new, named)
        end

        if c ~= nil and named and type(calls.renameMember) == 'function' then
            calls.renameMember(c, old, new)
        end

        plans.checked[pid] = nil
        for _, entry in ipairs(store ~= nil and store.entries or {}) do
            local plan = entry.owner == pid and type(entry.plan) == 'table' and entry.plan.inUse == nil and entry.plan or nil
            local same = plan ~= nil and inUse ~= nil and entry.name == inUse.name
            if plan ~= nil and (same and named or (not same and means(plan, false))) and plans.renameInPlan(plan, old, new) then
                write = true
                changed = changed + (same and 0 or 1)
            end
        end

        if hit then
            changed = changed + 1
            plans.written[pid] = nil
            local player = GetPlayerByID(pid)
            if player ~= nil then
                ally.touch(player)
            else
                plans.unwritten[pid] = plans.unwritten[pid] or GetSystemTime() -- (written when the player is back)
            end
        end
    end

    local ok = store ~= nil
    if write then
        ok, why = plans.writeStore(store)
    end

    if not ok then
        print(string.format('[alliance] plans: %s is called %s now, and the saved plans could not follow: %s', old, new, tostring(why)))
    end

    return changed, clashes
end

-- (review 2026-12-16) a squadmate deleted: every row of the Defaults and of the tactics that names it, in the plan in use and in
-- every plan of the player's in the store, names the others without it (a row that named only it goes). A member that only goes
-- home keeps its rows. names: the lower-case names it went by
plans.memberGone = function(player, names)
    local gone = {}
    for _, name in ipairs(names) do
        gone[name] = name ~= '' or nil
    end

    local function rewrite(row)
        local calls = rawget(xi.alliance, 'calls')
        local okR, _, _, _, typed = false, nil, nil, nil, nil
        if type(calls) == 'table' and type(calls.rowKey) == 'function' then
            okR, _, _, _, typed = pcall(calls.rowKey, row, true)
        end

        if not okR or typed == nil or typed == '' then
            return row, false
        end

        local words, hit, left = {}, false, 0
        for word in string.gmatch(typed, '%S+') do
            if gone[word] then
                hit = true
            else
                words[#words + 1] = word
            end
        end

        if not hit then
            return row, false
        end

        -- (an "and" left at an end or twice is dropped)
        local who = {}
        for _, word in ipairs(words) do
            if word ~= 'and' or (#who > 0 and who[#who] ~= 'and') then
                who[#who + 1] = word
                left = left + (word ~= 'and' and 1 or 0)
            end
        end

        if who[#who] == 'and' then
            who[#who] = nil
        end

        if left == 0 then
            return nil, true
        end

        return string.format('%s %s', table.concat(who, ' '), string.sub(row, #typed + 2)), true
    end

    local function change(plan)
        local hit = false
        for _, list in ipairs({ plan.defaultCalls or {} }) do
            for n = #list, #plans.BASE + 1, -1 do
                local row, changed = rewrite(list[n])
                hit = hit or changed
                if changed and row == nil then
                    table.remove(list, n)
                elseif changed then
                    list[n] = row
                end
            end
        end

        for _, tactic in pairs(type(plan.tactics) == 'table' and plan.tactics or {}) do
            for n = #(type(tactic) == 'table' and tactic.on or {}), 1, -1 do
                local row, changed = rewrite(tactic.on[n])
                hit = hit or changed
                if changed and row == nil then
                    table.remove(tactic.on, n)
                elseif changed then
                    tactic.on[n] = row
                end
            end
        end

        return hit
    end

    local inUse = xi.alliance.record(player) ~= nil and plans.working(player) or nil
    if inUse ~= nil and change(inUse) then
        xi.alliance.touch(player)
    end

    plans.flush(player)
    local store = plans.readStore()
    local changed = false
    for _, entry in ipairs(store ~= nil and store.entries or {}) do
        if
            entry.owner == player:getID() and
            entry.name ~= plans.WORKING and
            (inUse == nil or entry.name ~= inUse.name) and
            type(entry.plan) == 'table' and
            change(entry.plan)
        then
            changed = true
        end
    end

    if changed then
        plans.writeStore(store)
    end
end

-- (2026-12-16, plans1) camprow on | off: whether the orders bar shows the Camp row, kept in the plan (never set: the menu's own
-- default, on once the plan has a camp). Answered with the al line (its last field) and alok|plan|1
commands.camprow = function(player, words)
    local word = string.lower(tostring(words[2] or ''))
    if word ~= 'on' and word ~= 'off' then
        plans.no(player, 'plan', '-', 'camprow', '!squad plan camprow on | off   (the Camp row on the orders bar)')
        return
    end

    plans.working(player).camprow = word == 'on'
    xi.alliance.touch(player)
    tell(player, plans.summaryLine(player, 'al'))
    plans.ok(player, 'plan', 1)
end

-- (2026-12-16, plans1) "In force": what differs from the plan's Defaults now (plans.panelState: each tactic on, each order given
-- by hand). inforce: the alin lines; inforce off <who> <kind>: that order by hand ends (alliance_calls.lua C.cancelOrder: the
-- kind goes back to the Defaults, and to what a tactic still on says, for its members); inforce off <who> tactic <name> turns
-- that tactic off for them; stop: they fight again; lift: their holds count again although the attack goes on (both alliance_calls.lua C.endFor); attack: that order is over (C.endAttack); kill ends as "kill off" does. Answer: the alin lines, alok|inforce|<chips>
commands.inforce = function(player, words)
    local op = string.lower(tostring(words[2] or ''))
    local who = string.lower(tostring(words[3] or ''))
    local kind = string.lower(tostring(words[4] or ''))
    local calls = rawget(xi.alliance, 'calls')
    local c = xi.alliance.record(player)
    if
        op == 'off' and
        who ~= '' and
        kind ~= '' and
        type(calls) == 'table'
    then
        local spoken = who == 'all' and '' or string.format('%s ', string.gsub(who, '_', ' '))
        local line = nil
        if kind == 'tactic' and plans.word(words[5]) ~= nil then
            line = string.format('%stactic %s off', spoken, plans.word(words[5]))
        elseif kind == 'kill' then
            line = 'kill off'
        end

        if line ~= nil then
            calls.line(player, line, true)
        elseif kind == 'attack' then
            if not calls.endAttack(player, who) then
                plans.no(player, 'inforce', who, kind, 'No attack order of yours stands for them.')
                return
            end

            tell(player, string.format('The attack order is over: %s.', who == 'all' and 'everyone' or (string.gsub(who, '_', ' '))))
        elseif kind == 'stop' then
            -- (2026-12-17) the stop is over for them: they fight by their Join fights and Defend the party again
            if not calls.endFor(player, who, 'stopped') then
                plans.no(player, 'inforce', who, kind, 'None of them is stopped.')
                return
            end

            tell(player, string.format('No longer stopped: %s.', who == 'all' and 'everyone' or (string.gsub(who, '_', ' '))))
        elseif kind == 'lift' then
            -- (2026-12-17) their holds count again although the attack goes on
            if not calls.endFor(player, who, 'lift') then
                plans.no(player, 'inforce', who, kind, 'No hold of theirs is lifted.')
                return
            end

            tell(player, string.format('They hold again: %s.', who == 'all' and 'everyone' or (string.gsub(who, '_', ' '))))
        else
            local okC, done, problems = pcall(calls.cancelOrder, player, who, kind)
            if not okC or done == nil then
                plans.no(player, 'inforce', who, kind, string.format('No command of yours for %s is in force (%s).', who, kind))
                return
            end

            -- (2026-12-16, wording) said in the player's words: the members as typed and what the command was about, not the
            -- order's key (place, keepasleep)
            local about = plans.KIND_WORDS[kind] or kind
            local whom = who == 'all' and 'everyone' or string.gsub(who, '_', ' ')
            tell(player, string.sub(string.format('Cancelled for %s: %s%s%s', whom, about,
                #done > 0 and string.format('. Now: %s', table.concat(done, '; ')) or '.',
                #problems > 0 and string.format(' | %s', table.concat(problems, '; ')) or ''), 1, plans.LINE))
        end
    elseif op ~= '' then
        tell(player, '!squad plan inforce | inforce off <members> <order> | inforce off <members> tactic <name>')
        return
    end

    local list = plans.members(player)
    local okS, chips = pcall(plans.chips, player, c, list)
    plans.ok(player, 'inforce', okS and chips or 0)
end

-- one tactic, as the player reads it
local function showTactic(player, plan, name)
    local tactic = plans.cleanTactic(plan.tactics[name])
    tell(player, string.format('Tactic %s%s', name, tactic.about ~= '' and string.format(': %s', tactic.about) or ''))
    local items = {}
    for n, call in ipairs(tactic.on) do
        items[n] = string.format('%d %s', n, call)
    end

    sayList(player, '  turned on, it calls:', #items > 0 and items or { 'nothing' }, '; ')
    tell(player, '  Turned off, what it changed goes back to the plan\'s Defaults (calls that happen once stay done).')

    local inRows, notRows, members = plans.tacticUse(player, name)
    if inRows == nil then
        tell(player, '  Rules: not known here (no member out).')
    elseif inRows + notRows == 0 then
        tell(player, '  Rules: no row of the members out names it (a row is labelled in the Gambits editor: rule > Tactics).')
    else
        tell(player, string.format('  Rules: %d row%s in play only while it is on, %d not in play while it is on, on %d member%s.', inRows,
            inRows == 1 and '' or 's', notRows, members, members == 1 and '' or 's'))
    end

    tell(player, string.format('  /p tactic %s turns it on, /p tactic %s off turns it off (pt2 tactic %s: for pt2); /p tactic: the ones on.', name, name, name))
    tell(player, string.format('  %s', plans.HAND_ORDERS))
end

-- tactic <name> ...: the plan's tactics, what each is for and the calls it makes when it is turned on (above:
-- plans.TACTIC_USAGE). The old forms stay: "tactic <name> <what it is for>", "tactic delete <name>", and the list's edits
-- behind "on" as the Squads menu 1.97-1.99 sends them ("on add <call>"); behind "off" they are answered plans.NO_OFF_LIST
commands.tactic = function(player, words)
    local plan = plans.working(player)
    local deleting = string.lower(tostring(words[2] or '')) == 'delete'
    local name = plans.word(words[deleting and 3 or 2])
    local sub = not deleting and string.lower(tostring(words[3] or '')) or 'delete'
    -- (code review 2026-12-15) an edit word counts only in its exact shape (clear alone; add <call>; set <n> <call>;
    -- remove|up|down <n>): "tactic burn clear the adds first" is what the tactic is for, and the list stays. (second review
    -- 2026-12-15) -> 'edit', or 'usage' for an edit that is incomplete or has the wrong number of words (a bare edit word,
    -- "set 2", "remove 2 3"), or nil: words that cannot be an edit (a description)
    local function shaped(edit, from)
        local n = xi.alliance.number(words[from])
        if not plans.EDITS[edit] then
            return nil
        elseif words[from] == nil then
            return edit == 'clear' and 'edit' or 'usage'
        elseif edit == 'clear' then
            return nil
        elseif edit == 'add' then
            return 'edit'
        elseif n == nil then
            return nil
        elseif edit == 'set' then
            return words[from + 1] ~= nil and 'edit' or 'usage'
        end

        return words[from + 1] == nil and 'edit' or 'usage'
    end

    local op, at = nil, nil
    local second = string.lower(tostring(words[4] or ''))
    local shape = shaped(sub, 4)
    if shape ~= nil then
        op, at = sub, 4
    elseif (sub == 'on' or sub == 'off') and plans.EDITS[second] then
        -- (behind "on" or "off" an edit word is an edit, or the usage)
        op, at, shape = second, 5, shaped(second, 5) or 'usage'
    end

    if sub == 'off' and op ~= nil then
        tell(player, plans.NO_OFF_LIST)
        return
    end

    local listing = shape == 'edit'
    local tactic = name ~= nil and plan.tactics[name] ~= nil and plans.cleanTactic(plan.tactics[name]) or nil
    -- (code review 2026-12-15) a word of this command is refused as the name of a NEW tactic only: one a plan already holds
    -- under such a name (an older plan, an import, the launcher) can still be shown, renamed and deleted
    local reservedNew = name ~= nil and plans.TACTIC_WORDS[name] and tactic == nil
    -- (code review 2026-12-15) "!squad" passes nine words after "plan" and drops the rest without a word, so a longer call
    -- or description was kept cut ("... hold melee off" lost its "off" and became a hold). A text may be written with _
    -- for its blanks (one word, never cut: the menu sends it so); typed with blanks, one that fills the ninth word may
    -- have lost its end and is refused
    local function typed(from)
        return string.gsub(table.concat(words, ' ', from), '_', ' '), words[9] ~= nil
    end

    if
        name == nil or
        reservedNew or
        shape == 'usage' or
        (tactic == nil and (sub == 'delete' or sub == 'show' or sub == 'rename'))
    then
        for _, line in ipairs(plans.TACTIC_USAGE) do
            tell(player, line)
        end

        if shape == 'usage' and name ~= nil and not reservedNew then
            plans.no(player, 'tactic', '-', '-', string.format('Not kept: %s does not read as an edit of the list.', table.concat(words, ' ', 3)))
        elseif reservedNew then
            plans.no(player, 'tactic', '-', '-', string.format('Not kept: %s is a word of this command.', name))
        elseif name ~= nil and tactic == nil and sub ~= '' then
            tell(player, string.format('The plan has no tactic %s.', name))
        end

        return
    end

    if tactic ~= nil and (sub == '' or sub == 'show') then
        showTactic(player, plan, name)
        return
    elseif (sub == 'pin' or sub == 'unpin') and words[4] == nil then
        -- (2026-12-16, plans1) pinned to the orders bar: a button there turns it on and off
        if tactic == nil then
            plans.no(player, 'tactic', '-', 'pin', string.format('The plan has no tactic %s.', name))
            return
        end

        tactic.pin = sub == 'pin' or nil
        plan.tactics[name] = tactic
        xi.alliance.touch(player)
        tell(player, string.format('The tactic %s is %s the orders bar.', name, sub == 'pin' and 'pinned to' or 'no longer on'))
        plans.sayTactics(player, plan, xi.alliance.record(player), name)
        plans.ok(player, 'tactic', math.max(#tactic.on, 1))
        return
    end

    -- (a new one: the name rule, as for every name the player gives)
    if tactic == nil then
        local okName, problem = pcall(xi.alliance.nameProblem, player, name, 'tactic')
        local count = 0
        for _ in pairs(plan.tactics) do
            count = count + 1
        end

        if okName and problem ~= nil then
            plans.no(player, 'tactic', '-', '-', string.format('Not kept: %s.', tostring(problem)))
            return
        elseif count >= plans.MAX_TACTICS then
            plans.no(player, 'tactic', '-', '-', string.format('Not kept: a plan has %d tactics at most.', plans.MAX_TACTICS))
            return
        end

        tactic = plans.cleanTactic('')
    end

    if sub == 'delete' or sub == 'rename' then
        local newName = sub == 'rename' and plans.word(words[4]) or nil
        local okNew, problem = true, nil
        if sub == 'rename' then
            okNew, problem = pcall(xi.alliance.nameProblem, player, tostring(words[4] or ''), 'tactic')
            problem = (newName == nil and string.format('%s: a name is one word of letters and digits', tostring(words[4] or ''))) or
                (newName ~= nil and plans.TACTIC_WORDS[newName] and string.format('%s is a word of this command', newName)) or
                (newName ~= nil and plan.tactics[newName] ~= nil and string.format('the plan has a tactic %s already', newName)) or
                (okNew and problem) or nil
        end

        if problem ~= nil then
            plans.no(player, 'tactic', '-', '-', string.format('Not kept: %s.', tostring(problem)))
            return
        end

        -- (2026-12-16, review) on while it goes: deleted, it is turned off first (what it changed goes back to the Defaults);
        -- renamed, everything of it goes to the new name (alliance_calls.lua C.endTactic, C.renameTactic)
        local calls = rawget(xi.alliance, 'calls')
        calls = type(calls) == 'table' and calls or {}
        if newName == nil and type(calls.endTactic) == 'function' then
            pcall(calls.endTactic, player, name)
        elseif newName ~= nil and type(calls.renameTactic) == 'function' then
            pcall(calls.renameTactic, player, name, newName)
        end

        plan.tactics[name] = nil
        if newName ~= nil then
            plan.tactics[newName] = tactic
        end

        if name == plans.EXAMPLE.name then
            pcall(player.setCharVar, player, plans.EXAMPLE_VAR, 1) -- (the example is not put in a new plan again)
        end

        xi.alliance.touch(player)
        if newName ~= nil then
            tell(player, string.format('The tactic %s is called %s now. Rule rows labelled %s in Gambits keep that label: label them %s.', name,
                newName, name, newName))
        else
            tell(player, string.format('The plan no longer names the tactic %s (rule rows labelled %s keep the label).', name, name))
        end

        -- (2026-12-16, plans1) the menu's answer: the tactic under its new name, or none
        if newName ~= nil then
            plans.sayTactics(player, plan, xi.alliance.record(player), newName)
        end

        plans.ok(player, 'tactic', newName ~= nil and #tactic.on or 0)
        return
    end

    local merged = nil
    if listing then
        local why = nil
        why, merged = editCalls(tactic.on, op, words, at, plans.TACTIC_CALLS, 0, function(call)
            local calls = rawget(xi.alliance, 'calls')
            if type(calls) ~= 'table' or type(calls.check) ~= 'function' then
                return nil
            end

            local okC, problem = pcall(calls.check, player, call, name)
            return okC and problem or (not okC and string.format('the call could not be read (%s)', tostring(problem))) or nil
        end)

        if why ~= nil then
            plans.no(player, 'tactic', '-', '-', string.format('Not kept: %s.', why))
            return
        end
    elseif sub ~= '' then
        local text, cut = typed(sub == 'about' and 4 or 3)
        if cut then
            plans.no(player, 'tactic', '-', '-', string.format('Not kept: %s.', plans.CUT))
            return
        end

        tactic.about = plans.line(text, plans.TACTIC_ABOUT) or ''
    end

    local before = plan.tactics[name]
    plan.tactics[name] = tactic
    local room = plans.room(plan)
    if room ~= nil then
        plan.tactics[name] = before
        plans.no(player, 'tactic', '-', '-', string.format('Not kept: %s.', room))
        return
    end

    xi.alliance.touch(player)
    if listing then
        local items = {}
        for i, call in ipairs(tactic.on) do
            items[i] = string.format('%d %s', i, call)
        end

        if merged ~= nil then
            tell(player, string.format('%s.', merged))
        end

        sayList(player, string.format('Tactic %s, turned on, calls:', name), #items > 0 and items or { 'nothing' }, '; ')
    else
        tell(player, string.format('The plan names the tactic %s. /p tactic %s puts it in play, /p tactic %s off takes it out.', name, name, name))
        tell(player, string.format('What it calls: !squad plan tactic %s add <call> (show: all of it). Turned off, it returns to the plan\'s Defaults.', name))
    end

    plans.sayTactics(player, plan, xi.alliance.record(player), name)
    -- (2026-12-16, glue) 0 is a deleted tactic to the menu: a tactic made now, or with no rows, answers 1
    plans.ok(player, 'tactic', math.max(#tactic.on, 1))
end

commands.slot = function(player, words)
    local c = xi.alliance.ensure(player)
    local plan = plans.working(player)
    local party = xi.alliance.partyWord(player, string.lower(tostring(words[2] or '')))
    local place = xi.alliance.number(words[3], 1, 6)
    local need = string.lower(tostring(words[4] or ''))
    local job, sub = string.match(string.upper(need), '^(%u%u%u)/?(%u*)$')
    if
        party == nil or
        place == nil or
        place > plans.PARTY_ROOM[party] or
        place ~= math.floor(place) or
        not (need == 'off' or plans.NEEDS[need] or jobIndex[job])
    then
        tell(player, '!squad plan slot <pt1|pt2|pt3> <place> <JOB | JOB/SUB | healer | tank | any | off>   what a place of the plan needs')
        return
    end

    plans.syncSlots(plan)
    local slot = plan.slots[party][place] or {}
    if need == 'off' then
        slot.job, slot.sub, slot.need, slot.auto = nil, nil, nil, true
    else
        slot.job, slot.sub, slot.auto = jobIndex[job] and job or nil, jobIndex[job] and jobIndex[sub] and sub or nil, nil
        slot.need = slot.job == nil and need or nil
    end

    plan.slots[party][place] = (need ~= 'off' or slot.name ~= nil) and slot or nil
    xi.alliance.touch(player)
    local asks = need == 'off' and 'nothing now' or plans.needText(slot)
    tell(player, string.format('pt%d place %d asks for %s.', party, place, asks))
end

-- export [name] [ui]: the share file, and for the menu the share code in parts
commands.export = function(player, words)
    local forMenu = string.lower(tostring(words[#words] or '')) == 'ui'
    local name = plans.word(words[2])
    if name == 'ui' then
        name = nil
    end

    local share, why = shareOf(player, name)
    local code, whyCode = nil, nil
    if share ~= nil then
        code, whyCode = plans.encode(share)
    end

    if forMenu then
        if code == nil then
            tell(player, string.format('squadpanel:alcode|0|0|%s', string.sub(tostring(why or whyCode), 1, 110)))
            return
        end

        local parts = math.ceil(#code / plans.CODE_PART)
        for i = 1, parts do
            tell(player, string.format('squadpanel:alcode|%d|%d|%s', i, parts,
                string.sub(code, (i - 1) * plans.CODE_PART + 1, i * plans.CODE_PART)))
        end

        return
    end

    if share == nil then
        tell(player, tostring(why))
        return
    end

    if plans.deviceName(share.name) then
        tell(player, string.format('No file was written: Windows keeps the name %s for a device. Keep the plan under another name first: !squad plan save <name>',
            share.name))
        return
    end

    local fs = plans.files()
    local path = string.format('%s/%s.plan.txt', plans.SHARE_DIR, share.name or 'plan')
    local text, whyText = plans.fileText(share)
    local ok, whyFile = false, whyText
    if fs ~= nil and text ~= nil then
        ok, whyFile = fs.write(path, text)
    end

    if not ok then
        tell(player, string.format('The plan could not be written to %s: %s', path, tostring(whyFile)))
        return
    end

    tell(player, string.format('The plan is in the server folder as %s: a file to share, without your line-up.', path))
    local noCode = string.format('No share code: %s.', tostring(whyCode))
    local where = 'Its share code (to paste in Discord): Squads menu, Alliance tab, Plans; or the launcher, Squad tab, Alliance plans.'
    tell(player, code and where or noCode)
end

-- import <file> [as <name>]: a share file in the server's plan folder
commands.import = function(player, words)
    local file = plans.word(words[2], 32)
    if file ~= nil and plans.deviceName(file) then
        tell(player, string.format('%s is not a file: Windows keeps that name for a device. Give the share file another name.', file))
        return
    end

    local fs = plans.files()
    local text = file ~= nil and fs ~= nil and fs.read(string.format('%s/%s.plan.txt', plans.SHARE_DIR, file)) or nil
    if text == nil then
        tell(player, string.format('!squad plan import <file> [as <name>]   reads %s/<file>.plan.txt (a share code: the Squads menu or the launcher)',
            plans.SHARE_DIR))
        return
    end

    keepImport(player, text, string.lower(tostring(words[3] or '')) == 'as' and words[4] or nil)
end

-- code begin | part <n> <text> | end [name]: a share code from the Squads menu, sent in parts (a chat line is short)
plans.incoming = plans.incoming or {}
commands.code = function(player, words)
    local what = string.lower(tostring(words[2] or ''))
    local id = player:getID()
    if what == 'begin' then
        -- (a menu may say how many parts follow, "code begin <parts>", so a lost last part is noticed; an older one does not)
        plans.incoming[id] = { parts = {}, size = 0, top = 0, total = xi.alliance.number(words[3], 1, plans.CODE_PARTS) }
        return
    end

    -- (a part's number: "nan" is one to tonumber, and a table index made of it is an error)
    local got = plans.incoming[id]
    local n = xi.alliance.number(words[3])
    if what == 'part' and got ~= nil and n ~= nil and type(words[4]) == 'string' then
        if n >= 1 and n <= plans.CODE_PARTS and n == math.floor(n) then
            -- (a part sent twice counts once)
            got.size = got.size - #(got.parts[n] or '') + #words[4]
            got.parts[n] = words[4]
            got.top = math.max(got.top, n)
        else
            got.bad = true
        end

        return
    end

    plans.incoming[id] = nil
    if what ~= 'end' or got == nil then
        return
    end

    -- every part up to the last one, in order; one missing or too much code is said, not read as a broken code
    local parts, missing, last = {}, {}, math.max(got.top, got.total or 0)
    for i = 1, last do
        if got.parts[i] == nil then
            missing[#missing + 1] = i
        end

        parts[#parts + 1] = got.parts[i]
    end

    local name = nil
    if got.size > plans.MAX_CODE then
        tell(player, string.format('Not imported: the code is longer than %d characters.', plans.MAX_CODE))
    elseif got.bad then
        tell(player, string.format('Not imported: a part of the code had no number from 1 to %d. Send the code again.', plans.CODE_PARTS))
    elseif last == 0 then
        tell(player, 'Not imported: no part of the code arrived. Send the code again.')
    elseif #missing > 0 then
        local shown = {}
        for i = 1, math.min(#missing, 10) do
            shown[i] = tostring(missing[i])
        end

        tell(player, string.format('Not imported: part%s %s%s of %d did not arrive. Send the code again.', #missing > 1 and 's' or '',
            table.concat(shown, ', '), #missing > 10 and string.format(' and %d more', #missing - 10) or '', last))
    else
        name = keepImport(player, table.concat(parts), words[3])
    end

    tell(player, string.format('squadpanel:alimp|%s', name or '-'))
    commands.ui(player, { 'ui', 'plans' })
end

-- call <words>: a call from the Squads menu, through the same handler party chat uses ('pt2 stop', 'tactic air off')
commands.call = function(player, words)
    local text = string.lower(table.concat(words, ' ', 2))
    local target = player:getCursorTarget()
    if target ~= nil then
        text = string.gsub(text, '<t>', (string.gsub(string.lower(target:getName()), '%%', '')))
    end

    local line = plans.callLine()
    if line == nil then
        tell(player, 'Calls are not available on this server (alliance_calls.lua).')
        return
    end

    if not line(player, text, true) then
        tell(player, string.format('That is not a call: %s   (!help raid lists them)', text))
    end
end

-----------------------------------
-- The Squads menu (servermenu 1.82: the Alliance tab, the Plans page, the party selector and the quick bar)
--   !squad plan ui          the alliance as it is now       !squad plan ui plans      the saved plans
-- Lines, all behind 'squadpanel:' (the menu keeps them out of the chat log):
--   al|<formed>|<plan or ->|<changed>|<pt1>|<pt2>|<pt3>|<zone>|<c when calls can be sent (alliance_calls.lua), else ->
--   alm|<party>|<place, 0 = not lined up>|<Name>|<JOB>|<level>|<SUB or ->|<state 0 away 1 here 2 another zone>|0|0|0|<its slot asks for, or ->|<1 has MP, 0 none, - not known>
--     (2026-12-16) the three 0s were HP %, MP % and TP: no menu draws them (the game's party list shows them), and as live
--     numbers they made every answer differ from the last, so a menu could never ask less often in play. Kept as 0, so no
--     field moves
--   alo|<party>|<place>|<what the open slot asks for>
--   ald|<Name>|<roles>|<tactics on>|<standing calls>
--   alr|<role>|<names>          alt|<tactic>|<parties it is on in: 1 + 2 + 4>|<what it is for>
--   (2026-12-15, cap word alliance6: a tactic makes calls when it is turned on and off) after each alt line:
--   alts|<tactic>|<all | parties | some | off>|<everyone | pt2 pt3 | Names, ... +n | ->   for whom it is on
--   altu|<tactic>|<rows in play only while it is on>|<rows not in play while it is on>|<members with such rows>  (-|-|-: rules
--       not known here), over the rules of the members out
--   alto|<tactic>|on|<n>|<call>   the n-th call it makes when it is turned on (a party chat line without "/p "). (Until
--       2026-12-15 also "off" rows: an alliance6 server sends them, this one has none)
--   Edited by !squad plan tactic <name> add <call> | set <n> <call> | remove|up|down <n> | clear | about <text> |
--   rename <new> | delete | show (commands.tactic; "on add ..." as the Squads menu 1.97-1.99 sends it still works)
--   (2026-12-15, cap word alliance7: the plan's Defaults, and a tactic turned off returns to them)
--   aldf|<n>|<1 a base row: always there, changed but never removed; 0 a row of the player's own>|<call>   the plan's
--       Defaults in order, before the alt lines (edited by !squad plan default add | set | remove | up | down | clear | reset)
--   altw|<tactic>|<n>|<1 happens once: not undone when it is turned off; 0 goes back to the Defaults>   after its alto line
--   An older pair: a Squads menu 1.97-1.99 (alliance6) against this server shows each tactic's list as its "turned on" list
--   and an empty "turned off" one (its off edits are answered plans.NO_OFF_LIST), and no Defaults; a menu 2.00 against an
--   alliance6 server shows no Defaults and edits the list through "on add" / "on remove" (no change in place)
--   all|<layouts here>          alk|<marks here>          alx|<squad mates that can be lined up>
--   (2026-12-14, cap word alliance3: form calls only the line-up) before alend:
--   alav|<Name>|<JOB or ->|<level>|<state 0 at home 1 here 2 another zone>|<mate, recruit or bot>   one not lined up
--   alfill|<e nothing of the player's own lined up | f as the last Fill by job left it | h changed by hand>
--   algu|safe|call|now       the squad's Getting up (cap word alliance5, 2026-12-15)
--                            (then |1 chosen by the player, |0 the default: safe in an alliance, now in a party)
--   alge|<Name>:<choice>,... the members with a Getting up of their own (in parts; none: no line)
--   alend|<members>          alsum|<the fields of al>   (in !squad panel's answer, see plans.panel)
--   alp|<name>|<1 shared>|<slots in pt1>|<pt2>|<pt3>|<saved, Unix time>          alpend|<plans>
--   alcode|<part>|<parts>|<text>   (0|0|<why> when there is none)          alimp|<name or ->
-- (servermenu 1.83, the raid bar and the click menus; cap word alliance2) in the ui answer too, before alend, while members
-- are out (plans.panelState):
--   alst|<acting main tank or ->|<tanks alive>|<tanks out>|<awake adds nobody fights>|<kill order, names joined by " > ", or ->
--   alpt|<party>|<out>|<down>|0|<0: a healer is out, or ->|<holding melee>|<holding magic>|<sleepers>
--       ((2026-12-16) the 0s were the lowest HP % and the healers' lowest MP %: live numbers no menu draws, kept as 0 as in alm)
--       |<sleepers whose rules hold a sleep row>|<placed: a position call, or staying>|<ready light: g r a>|<the ready line>
--   (2026-12-14, cap word alliance4) alas|<party>|<Auto-assist: 1 on, 0 off, m mixed>|<- following, a mark's name, x mixed>
--   alpm|<party>|<its mark here: where To marks sends it>|<held 1/0: a member of it stands there now>
--   alrl|<role>|<j read from jobs and spells, n named by the player>|<Names out, in turn order>   tanks healers sleepers stunners
--       (a long list in parts: the parts after the first are marked j+ or n+ and add to it)
--   alin|<the call that ends it>|<what is in force, in the call's words>     at most plans.CHIPS of them
--   alkd|<mark>:<yalms>:<direction, or here>,...                               the marks of this area, from where you stand
--   (no alcf line since the careful setting was removed, 2026-12-14: a Squads menu 1.81-1.82 then shows nobody careful)
--   !squad plan check ui -> alck|<a line of the plan check> ..., alckend|<lines>     (the Setup view)
-- Plans have no stages: nothing is said about them.
-----------------------------------
-- the al line (key 'al'), or the same as part of !squad panel's answer (key 'alsum'). A player without a record has no
-- plan in use: the line says so, and no record is made for it. (2026-12-16, plans1) For a player with plans five fields
-- more: |<1 the plan in use is General>|<o one party, l pt2 / pt3 lined up, f formed>|<members out>|<lined up in pt2 and
-- pt3>|<lines of the plan check>; "changed" is always 0 (a plan keeps itself)
plans.summaryLine = function(player, key)
    local c = xi.alliance.record(player)
    local name = c ~= nil and plans.working(player).name or '-'
    local line = string.format('squadpanel:%s|%d|%s|%d|%s|%s|%s|%d|%s', key, xi.alliance.formed(player) and 1 or 0, name,
        plans.changed(player) and 1 or 0, xi.alliance.partyName(player, 1), xi.alliance.partyName(player, 2),
        xi.alliance.partyName(player, 3), player:getZoneID(), plans.callLine() ~= nil and 'c' or '-')
    if not plans.on(player) then
        return line
    end

    local plan = c ~= nil and plans.working(player) or plans.empty()
    local out = 0
    for _, info in ipairs((plans.members(player))) do
        out = out + (info.entity:getID() ~= player:getID() and 1 or 0)
    end

    local lined = #plan.lineup[2] + #plan.lineup[3]
    local state = 'o'
    if xi.alliance.formed(player) then
        state = 'f'
    elseif lined > 0 or plan.parties == 3 then
        state = 'l'
    end

    -- (2026-12-16) last: whether the orders bar shows the Camp row (1, 0, - never set: commands.camprow)
    local camprow = '-'
    if type(plan.camprow) == 'boolean' then
        camprow = plan.camprow and '1' or '0'
    end

    return string.format('%s|%d|%s|%d|%d|%d|%s', line, plan.general and 1 or 0, state, out, lined, plans.checkCount(player), camprow)
end

-- (2026-12-16) the count of the plan check's lines for the al line, which the menu polls every 9 s: plans.check reads the
-- navigation mesh, so it runs again only when something it reads changed (the plan, the roles, who is out: the events below;
-- the area), when the check itself is asked (commands.check), or after plans.CHECK_EVERY seconds (a target that cannot be
-- stunned, a level). plans.checked[character id] = { n, at, zone, out = the ids out, in order }
plans.checked = plans.checked or {}
plans.CHECK_EVERY = 60
plans.checkCount = function(player, lines)
    local id = player:getID()
    local ids = {}
    for _, info in ipairs((plans.members(player))) do
        ids[#ids + 1] = info.entity:getID()
    end

    table.sort(ids)
    local out = table.concat(ids, ',')
    local seen = plans.checked[id]
    if
        lines == nil and
        seen ~= nil and
        seen.zone == player:getZoneID() and
        seen.out == out and
        GetSystemTime() - seen.at < plans.CHECK_EVERY
    then
        return seen.n
    end

    local n = lines ~= nil and #lines or #plans.check(player)
    plans.checked[id] = { n = n, at = GetSystemTime(), zone = player:getZoneID(), out = out }
    return n
end

-- squad.lua's panel answer: one line more for a player who has used an alliance or a plan, so the menu knows whether an
-- alliance is formed and which plan is in use without asking. A player who never did has no record: nothing is said.
-- (2026-12-16) A player with plans always has a plan in use: General is made at the first panel answer
plans.panel = function(player)
    if plans.on(player) then
        plans.ensure(player)
    end

    if xi.alliance.record(player) ~= nil then
        tell(player, plans.summaryLine(player, 'alsum'))
    end
end

-- names in one or more lines of the same kind
-- (fix 5, review 3-B finding 4) a part is sent before the next name would take it past plans.LINE (the cut), not after
local function sayNames(player, key, names)
    local prefix = string.format('squadpanel:%s|', key)
    local line = {}
    for _, name in ipairs(names) do
        if
            #line > 0 and
            #prefix + #table.concat(line, ',') + 1 + #name > plans.LINE
        then
            tell(player, prefix .. table.concat(line, ','))
            line = {}
        end

        line[#line + 1] = name
    end

    if #line > 0 then
        tell(player, prefix .. table.concat(line, ','))
    end
end

plans.sayNames = sayNames

-----------------------------------
-- The raid bar's state (cap word alliance2). Read only: nothing here makes a record (xi.alliance.record, never ensure or
-- plan), and it is said only while members are out. Every line is a chat line, sent every 9 s: kept short.
-----------------------------------
plans.CHIPS = 10
plans.PANEL_ROLES = { 'tanks', 'healers', 'sleepers', 'stunners' }

local function try(fn, ...)
    local ok, a, b = pcall(fn, ...)
    if ok then
        return a, b
    end

    return nil
end

local function isDead(entity)
    return try(entity.isDead, entity) == true
end

-- a monster fights the alliance, is awake, and no member (nor the player) is fighting it: an add the sleepers would keep
-- asleep. -> how many
local SLEEPS = { 'SLEEP_I', 'SLEEP_II', 'LULLABY' }
local function awakeAdds(player, members)
    local everyone = { player }
    for _, member in ipairs(members) do
        everyone[#everyone + 1] = member
    end

    local fought = {}
    for _, who in ipairs(everyone) do
        local target = try(who.isEngaged, who) and try(who.getTarget, who) or nil
        if target ~= nil then
            fought[try(target.getID, target) or 0] = true
        end
    end

    local seen, count = {}, 0
    local effect = xi.effect or {}
    for _, who in ipairs(everyone) do
        for _, mob in pairs(try(who.getNotorietyList, who) or {}) do
            local id = try(mob.getID, mob)
            if id ~= nil and not seen[id] then
                seen[id] = true
                local awake = try(mob.isAlive, mob) == true and try(mob.getObjType, mob) == xi.objType.MOB
                for _, name in ipairs(SLEEPS) do
                    awake = awake and not (effect[name] ~= nil and try(mob.hasStatusEffect, mob, effect[name]) == true)
                end

                count = count + ((awake and not fought[id]) and 1 or 0)
            end
        end
    end

    return count
end

local function mobName(player, id)
    local mob = (xi.v2 and xi.v2.requests and xi.v2.requests.mob) and try(xi.v2.requests.mob, player, id) or nil
    mob = mob or (GetMobByID ~= nil and try(GetMobByID, id) or nil)
    return mob and (string.gsub(tostring(mob:getName()), '_', ' ')) or nil
end

-- the who-words that reach exactly these members (ids) among those out: '' for all of them, else whole parties (pt2) and
-- names, joined by "and"
local function whoOf(ids, list, everyone)
    local count, total = 0, 0
    for _, info in ipairs(list) do
        total = total + 1
        count = count + (ids[info.entity:getID()] and 1 or 0)
    end

    if everyone or count == total then
        return ''
    end

    local parts, covered = {}, {}
    for party = 1, 3 do
        local inParty, all = 0, true
        for _, info in ipairs(list) do
            if info.party == party then
                inParty = inParty + 1
                all = all and ids[info.entity:getID()] == true
            end
        end

        if inParty > 0 and all then
            parts[#parts + 1] = string.format('pt%d', party)
            covered[party] = true
        end
    end

    -- (2026-12-14) then a party's members of one party role ("pt1 mages"): a line is a call only up to 12 words, and
    -- seven names with "and" between them made the line that ends the call talk
    local named = {}
    local hasRole = xi.alliance and xi.alliance.hasRole
    for party = 1, 3 do
        for _, role in ipairs(type(hasRole) == 'function' and not covered[party] and { 'mages', 'healers', 'melee', 'tanks', 'ranged' } or {}) do
            local group, all = {}, true
            for _, info in ipairs(list) do
                local id = info.entity:getID()
                if
                    info.party == party and
                    not named[id] and
                    try(hasRole, info.entity, role)
                then
                    group[#group + 1] = id
                    all = all and ids[id] == true
                end
            end

            if #group > 1 and all then
                parts[#parts + 1] = string.format('pt%d %s', party, role)
                for _, id in ipairs(group) do
                    named[id] = true
                end
            end
        end
    end

    for _, info in ipairs(list) do
        if
            ids[info.entity:getID()] and
            not covered[info.party] and
            not named[info.entity:getID()]
        then
            parts[#parts + 1] = info.name
        end
    end

    return table.concat(parts, ' and ')
end

plans.whoOf = whoOf

-- (fix 5, review 3-B finding 3) the who-words of the chips for one standing call: one chip when its ending line fits,
-- else as many as needed, each for some of the members, so that every ending line is a call (at most W.MAX_WORDS = 12
-- words, as party chat counts them) and the whole alin line stays within plans.LINE (it is cut there).
-- -> { { who = 'pt1 mages and Koten', ids = { [id] = true } }, ... }
plans.MAX_WORDS = 12
local function words(text)
    local n = 0
    for _ in tostring(text):lower():gsub("'", ''):gsub('[^%w]+', ' '):gmatch('%S+') do
        n = n + 1
    end

    return n
end

function plans.chipLine(who, ends, text, count)
    local shown = who
    if #who > 40 then
        shown = string.format('%d members', count)
    end

    return string.format('squadpanel:alin|%s%s|%s%s', who ~= '' and (who .. ' ') or '', ends, shown ~= '' and (shown .. ': ') or '',
        (string.gsub(text, '|', ' ')))
end

function plans.chipsFor(group, list)
    local function fits(who, count)
        local ending = (who ~= '' and (who .. ' ') or '') .. group.ends
        return words(ending) <= plans.MAX_WORDS and #plans.chipLine(who, group.ends, group.text, count) <= plans.LINE
    end

    local function count(ids)
        local n = 0
        for _ in pairs(ids) do
            n = n + 1
        end

        return n
    end

    local who = whoOf(group.ids, list, group.everyone)
    if fits(who, count(group.ids)) then
        return { { who = who, ids = group.ids } }
    end

    local out, chunk, chunkWho, n = {}, {}, nil, 0
    for _, info in ipairs(list) do
        local id = info.entity:getID()
        if group.ids[id] then
            chunk[id] = true
            local tryWho = whoOf(chunk, list, false)
            if n > 0 and not fits(tryWho, n + 1) then
                chunk[id] = nil
                out[#out + 1] = { who = chunkWho, ids = chunk }
                chunk, n = { [id] = true }, 0
                tryWho = whoOf(chunk, list, false)
            end

            chunkWho, n = tryWho, n + 1
        end
    end

    if n > 0 then
        out[#out + 1] = { who = chunkWho, ids = chunk }
    end

    return out
end

-- (2026-12-16, the owner: "In force" lists what differs from the plan's Defaults now) the chips: each tactic that is on, for
-- whom; each order given by hand (alliance_calls.lua c.orders: one per who and kind, its text the chat line that made it); the
-- kill order and attack orders. What the Defaults say is no chip. One line each, at most plans.CHIPS:
-- alin|<call that ends it, or ->|<text>|<who: all, pt2, a name, pt2_and_koten>|<kind>. Removed by who and kind (commands.inforce;
-- a tactic: "inforce off <who> tactic <name>"). -> how many were said
plans.chips = function(player, c, list)
    local ally = xi.alliance
    local chips = {}
    local function chip(ends, text, who, kind)
        local field = who ~= '' and (string.gsub(who, ' ', '_')) or 'all'
        chips[#chips + 1] = string.sub(string.format('squadpanel:alin|%s|%s|%s|%s', ends, (string.gsub(text, '|', '/')), field, kind), 1, plans.LINE)
    end

    local out, byTactic, tactics, attacks, targets, stopped, lifted = {}, {}, {}, {}, {}, {}, {}
    for _, info in ipairs(list) do
        local member, id = info.entity, info.entity:getID()
        out[id] = true
        for tactic in pairs(type(ally.playerTactics) == 'function' and (try(ally.playerTactics, member) or {}) or {}) do
            if byTactic[tactic] == nil then
                byTactic[tactic], tactics[#tactics + 1] = {}, tactic
            end

            byTactic[tactic][id] = true
        end

        -- (an "attack <t>" from party chat: bots.lua xi.bots.memberOrder; "stop" ends it)
        local state = (xi.bots and type(xi.bots.state) == 'function') and try(xi.bots.state, id) or nil
        local target = type(state) == 'table' and state.order or nil
        if target ~= nil and attacks[target] == nil then
            attacks[target], targets[#targets + 1] = {}, target
        end

        if target ~= nil then
            attacks[target][id] = true
        end

        stopped[id] = type(state) == 'table' and state.stopped ~= nil or nil
        local lift = type(ally.liftOf) == 'function' and try(ally.liftOf, member) or 0
        if lift ~= 0 then
            lifted[lift] = lifted[lift] or {}
            lifted[lift][id] = true
        end
    end

    -- (2026-12-17) told to stop (bots.lua xi.bots.stopped): first, it is why nobody fights. Its end is commands.inforce's
    if next(stopped) ~= nil then
        chip('-', plans.STOPPED, whoOf(stopped, list, false), 'stop')
    end

    -- (2026-12-17) holds an attack order lifts (alliance.lua A.liftOf)
    for mobId, ids in pairs(lifted) do
        chip('-', string.format('Holds lifted for the attack on %s', mobName(player, mobId) or 'it'), whoOf(ids, list, false), 'lift')
    end

    table.sort(tactics)
    for _, tactic in ipairs(tactics) do
        local who = whoOf(byTactic[tactic], list, false)
        chip(string.format('%stactic %s off', who ~= '' and string.format('%s ', who) or '', tactic), string.format('tactic %s', tactic), who, 'tactic')
    end

    local keys = {}
    for key in pairs(c ~= nil and c.orders or {}) do
        keys[#keys + 1] = key
    end

    table.sort(keys)
    for _, key in ipairs(keys) do
        local order = c.orders[key]
        local here = false
        for id in pairs(ally.calls ~= nil and ally.calls.orderIds(c, order) or order.ids) do
            here = here or out[id] == true
        end

        if here then
            chip('-', order.line, order.who == 'all' and '' or order.who, order.kind)
        end
    end

    -- (the kill order: what a tactic put in it is the tactic's chip)
    local kill, byTactics = {}, {}
    for _, run in pairs(c ~= nil and c.tacticRuns or {}) do
        for id in pairs(run.kills or {}) do
            byTactics[id] = true
        end
    end

    for _, id in ipairs(type(ally.kill) == 'function' and (try(ally.kill, player) or {}) or {}) do
        kill[#kill + 1] = not byTactics[id] and mobName(player, id) or nil
    end

    if #kill > 1 then
        chip('kill off', string.format('primary target: %s, then %s', kill[1], table.concat(kill, ', ', 2)), '', 'kill')
    elseif #kill == 1 then
        chip('kill off', string.format('primary target: %s', kill[1]), '', 'kill')
    end

    for _, target in ipairs(targets) do
        local who = whoOf(attacks[target], list, false)
        chip('-', string.format('attack %s', mobName(player, target) or 'one'),
            who, 'attack')
    end

    for n = 1, math.min(#chips, plans.CHIPS) do
        tell(player, chips[n])
    end

    return math.min(#chips, plans.CHIPS)
end

-- (2026-12-16, glue) the alrl lines (each turn order as the engine reads it: named by the player, else from jobs and
-- spells). -> { [role] = { [member id] = true } }
plans.sayTurnLines = function(player, c)
    local A = xi.alliance
    local function say(text)
        tell(player, string.sub(text, 1, plans.LINE))
    end

    -- the roles, read as the engine reads them (named by the player, else from jobs and spells)
    local inRole = {}
    for _, role in ipairs(plans.PANEL_ROLES) do
        local out = try(A.role, player, role) or {}
        -- (as "!squad role" says it: a list the player named, else "(by job)")
        local named = type(A.roleNames) == 'function' and #(try(A.roleNames, player, role) or {}) > 0
            or (type(A.roleNames) ~= 'function' and c ~= nil and c.plan ~= nil and c.plan.roles ~= nil and c.plan.roles[role] ~= nil)
        local names = {}
        inRole[role] = {}
        for i, member in ipairs(out) do
            names[i] = member:getName()
            inRole[role][member:getID()] = true
        end

        -- (2026-12-14) a long list goes in parts, cut between names as sayNames cuts: the first part "j" or "n", each
        -- further part "j+" or "n+", which the menu adds to the first (an older menu ignores those)
        -- (fix 5, review 3-B finding 4: a part is sent before the next name would pass the cut)
        local part, mark = {}, named and 'n' or 'j'
        for i, name in ipairs(names) do
            local prefix = string.format('squadpanel:alrl|%s|%s|', role, mark)
            if
                #part > 0 and
                #prefix + #table.concat(part, ',') + 1 + #name > plans.LINE
            then
                say(prefix .. table.concat(part, ','))
                part, mark = {}, (named and 'n' or 'j') .. '+'
            end

            part[#part + 1] = name
            if i == #names then
                say(string.format('squadpanel:alrl|%s|%s|%s', role, mark, table.concat(part, ',')))
            end
        end
    end

    return inRole
end

-- (2026-12-16, glue) the turn orders after "!squad role" (plans1): every alr line (named by the player) and every alrl line,
-- so a menu that keeps them by the last answer has them all, then alok|turn|1 (the menu's edit of a turn order waits for
-- "turn"). A refusal is alno|turn|<role>|-|<why>
plans.sayTurns = function(player)
    local c = xi.alliance.record(player)
    local plan = c ~= nil and plans.working(player) or nil
    for _, role in ipairs(plans.SHOWN_ROLES) do
        if plan ~= nil and plan.roles[role] ~= nil then
            tell(player, string.sub(string.format('squadpanel:alr|%s|%s', role, table.concat(plan.roles[role], ',')), 1, plans.LINE))
        end
    end

    plans.sayTurnLines(player, c)
    plans.ok(player, 'turn', 1)
end

-- the alst, alpt, alrl, alin and alkd lines (see the list above)
plans.panelState = function(player, c, list)
    local A = xi.alliance
    if #list == 0 then
        return
    end

    local members = {}
    for i, info in ipairs(list) do
        members[i] = info.entity
    end

    local function say(text)
        tell(player, string.sub(text, 1, plans.LINE))
    end

    plans.part('turns')
    local inRole = plans.sayTurnLines(player, c)
    plans.part('raid')

    -- the tanks, the adds and the kill order
    local tanks, alive = try(A.role, player, 'tanks') or {}, 0
    for _, member in ipairs(tanks) do
        alive = alive + (isDead(member) and 0 or 1)
    end

    local main = type(A.mainTank) == 'function' and try(A.mainTank, player) or nil
    local kill = {}
    for _, id in ipairs(type(A.kill) == 'function' and (try(A.kill, player) or {}) or {}) do
        kill[#kill + 1] = mobName(player, id)
    end

    say(string.format('squadpanel:alst|%s|%d|%d|%d|%s', main and main:getName() or '-', alive, #tanks, awakeAdds(player, members),
        #kill > 0 and (string.gsub(table.concat(kill, ' > '), '|', ' ')) or '-'))

    -- per party: health, holds, the sleepers, positions, the ready light
    local ready = {}
    local marks = A.marks
    if type(marks) == 'table' and type(marks.readyLines) == 'function' then
        for _, entry in ipairs(try(marks.readyLines, player, members) or {}) do
            ready[entry.party] = entry
        end
    end

    -- (2026-12-16) the sleepers whose rules hold a sleep row now (alliance.lua A.ableTo: no switch any more), for the alpt counts
    local onDuty = {}
    for _, member in ipairs(members) do
        onDuty[member:getID()] = type(A.ableTo) == 'function' and try(A.ableTo, member, 'sleepers') == true
    end

    local stays = {}
    for _, info in ipairs(list) do
        local state = (xi.bots and type(xi.bots.state) == 'function') and try(xi.bots.state, info.entity:getID()) or nil
        stays[info.entity:getID()] = type(state) == 'table' and state.mode == 'stay'
    end

    for party = 1, 3 do
        local out, down, mp, melee, magic, sleepers, asleep, placed = 0, 0, nil, 0, 0, 0, 0, 0
        for _, info in ipairs(list) do
            local member, id = info.entity, info.entity:getID()
            if info.party == party then
                out = out + 1
                local dead = isDead(member)
                down = down + (dead and 1 or 0)
                if inRole.healers[id] and not dead then
                    mp = 0
                end

                local calls = type(A.callsOf) == 'function' and (try(A.callsOf, member) or {}) or {}
                local hold = type(calls.hold) == 'table' and calls.hold or {}
                if type(A.liftOf) == 'function' and (try(A.liftOf, member) or 0) ~= 0 then
                    hold = {} -- (2026-12-17: lifted for an attack)
                end

                melee = melee + (hold.melee and 1 or 0)
                magic = magic + (hold.magic and 1 or 0)
                if inRole.sleepers[id] then
                    sleepers = sleepers + 1
                    asleep = asleep + (onDuty[id] and 1 or 0)
                end

                local at = stays[id]
                for key in pairs(calls) do
                    at = at or (A.POSITION ~= nil and A.POSITION[key] == true) or key == 'kite'
                end

                placed = placed + (at and 1 or 0)
            end
        end

        if out > 0 then
            local r = ready[party]
            say(string.format('squadpanel:alpt|%d|%d|%d|0|%s|%d|%d|%d|%d|%d|%s|%s', party, out, down, mp and tostring(mp) or '-',
                melee, magic, sleepers, asleep, placed, r and r.level or '-', r and (string.gsub(r.line, '|', '/')) or ''))
        end
    end

    -- (2026-12-14, cap word alliance4) each party's Assist and where it is: alas|<party>|<1 on, 0 off, m mixed>|<- following,
    -- s staying at the spots they were told to stay at, the mark's name, x mixed>
    for party = 1, 3 do
        local assist = type(A.partyAssist) == 'function' and try(A.partyAssist, player, party) or nil
        local place = nil
        for _, info in ipairs(list) do
            if info.party == party then
                local calls = type(A.callsOf) == 'function' and (try(A.callsOf, info.entity) or {}) or {}
                local here = '-'
                if stays[info.entity:getID()] then
                    here = 's'
                elseif type(calls.to) == 'string' then
                    here = (string.gsub(calls.to, '|', '/'))
                end

                place = (place == nil or place == here) and here or 'x'
            end
        end

        if assist ~= nil and place ~= nil then
            say(string.format('squadpanel:alas|%d|%s|%s', party, tostring(assist), place))
        end
    end

    -- (2026-12-14, cap word alliance4) alpm|<party>|<its mark here>: where "To marks" sends it. (2026-12-16, F7) and |<held 1/0>:
    -- 1 while a member of the party out stands at it (its call "to" names it: Hold here, to <mark>, To marks), 0 when the party
    -- follows you (a follow order ended the hold; the mark stays the party's mark for To marks and is not removed)
    local assigned = (type(marks) == 'table' and type(marks.assigned) == 'function') and (try(marks.assigned, player, player:getZoneID()) or {}) or {}
    for party = 1, 3 do
        if assigned[party] ~= nil then
            local held = 0
            for _, info in ipairs(list) do
                local calls = info.party == party and type(A.callsOf) == 'function' and (try(A.callsOf, info.entity) or {}) or {}
                held = calls.to == assigned[party] and 1 or held
            end

            say(string.format('squadpanel:alpm|%d|%s|%d', party, assigned[party], held))
        end
    end

    -- (2026-12-16) what differs from the plan's Defaults now, as chips (plans.chips)
    plans.part('chips')
    plans.chips(player, c, list)
    plans.part('markdist')

    -- the marks of this area, with how far and which way from where you stand
    if type(marks) == 'table' and type(marks.list) == 'function' then
        local pos = try(player.getPos, player)
        local parts = {}
        for _, mark in ipairs(try(marks.list, player, player:getZoneID()) or {}) do
            local d = pos and math.sqrt((mark.x - pos.x) ^ 2 + (mark.z - pos.z) ^ 2) or 0
            local dir = (pos and d >= 1 and type(marks.direction) == 'function') and try(marks.direction, pos, mark) or 'here'
            parts[#parts + 1] = string.format('%s:%d:%s', mark.name, math.floor(d + 0.5), dir or 'here')
        end

        sayNames(player, 'alkd', parts)
    end
end

-- (2026-12-16, plans1) the answers of "!squad plan ui <word>", by the word: '' the plan as it is now (the Plan tab, the orders
-- bar), 'plans' the plan list. Another file adds its own (alliance_members.lua: members; the orders catalogue: orders)
-- without changing commands.ui. A word no answer has gets the plan's answer, as before.
plans.UI = type(plans.UI) == 'table' and plans.UI or {}

-- the plan list: an alp line per plan (General first), the release's party presets (alps, plans1), alpend
plans.UI.plans = function(player)
    local store = plans.readStore()
    local mine = store ~= nil and plans.saved(store, player:getID()) or {}
    table.sort(mine, function(a, b)
        if (a.name == plans.GENERAL) ~= (b.name == plans.GENERAL) then
            return a.name == plans.GENERAL
        end

        return a.name < b.name
    end)

    for _, entry in ipairs(mine) do
        tell(player, plans.listLine(player, entry))
    end

    -- alps|<n>|<preset name>|<names, comma, cut with +k>: "Party presets from before" (squad_presets.lua)
    local okP, P = pcall(require, 'modules/custom/lua/squad_presets')
    for n = 1, plans.on(player) and okP and type(P) == 'table' and P.MAX or 0 do
        if P.exists(player, n) then
            local head = string.format('squadpanel:alps|%d|%s|', n, (string.gsub(P.name(player, n), '|', '/')))
            local list = P.members(player, GetSquad ~= nil and GetSquad(player:getID()) or {}, n)
            local names = {}
            for i, m in ipairs(list) do
                if #head + #table.concat(names, ',') + #m.mate.name + 6 > plans.LINE then
                    names[#names + 1] = string.format('+%d', #list - i + 1)
                    break
                end

                names[#names + 1] = m.mate.name
            end

            tell(player, string.format('%s%s', head, table.concat(names, ',')))
        end
    end

    tell(player, string.format('squadpanel:alpend|%d', #mine))
end

commands.ui = function(player, words)
    local answer = plans.UI[string.lower(tostring(words[2] or ''))] or plans.UI['']
    -- (2026-12-16) the squad is read once for the whole answer (alliance.lua A.squadOf)
    local memo = rawget(xi.alliance, 'squadMemo')
    if type(memo) ~= 'table' then
        return answer(player, words)
    end

    local id = player:getID()
    local outer = memo[id]
    memo[id] = outer or (type(GetSquad) == 'function' and GetSquad(id) or {})
    local ok, err = pcall(answer, player, words)
    memo[id] = outer
    if not ok then
        error(err, 0)
    end
end

-- (2026-12-16, plans1) "!squad plan ui orders": the orders the menu offers (aldw lines: alliance_calls.lua C.catalogue), then
-- alok|orders|<n>. Asked once a session
plans.UI.orders = function(player)
    local calls = rawget(xi.alliance, 'calls')
    local list = type(calls) == 'table' and type(calls.catalogue) == 'function' and calls.catalogue() or {}
    for _, entry in ipairs(list) do
        -- (2026-12-16, review) and at the end: |<off: 1 the call takes " off", 0 not, - it has values>|<row: 1 it may be a row of
        -- the Defaults, 0 only a tactic's row or an order>
        local off = '-'
        if entry.values == '-' then
            off = entry.off and '1' or '0'
        end

        -- (2026-12-16, item 8) and last |<who: all (everyone, a party, a role, a job, a member) | member (a member's name, or
        -- none) | none (no who: it is for everyone)>
        tell(player, string.sub(string.format('squadpanel:aldw|%s|%s|%s|%d|%s|%s|%d|%s|%d|%s', entry.id, entry.label, entry.kind,
            entry.once and 1 or 0, entry.call, entry.values, entry.base and 1 or 0, off, entry.row and 1 or 0, entry.who or 'all'), 1, plans.LINE))
    end

    plans.ok(player, 'orders', #list)
end

-- (2026-12-16) the plan's Defaults in the ui answer (aldf lines). Moved here unchanged from the ui answer, so the Defaults task
-- can change its lines without changing the answer
-- (2026-12-16, plans1) each line also says the row's who (all, pt1-3, a name; joined by _), its kind (alliance_calls.lua
-- C.rowKey), the order it is (C.orderOf: the id of the aldw line) and its value ('-' none): aldf|n|base|call|who|kind|id|value
-- (2026-12-16, F5) in the order the rows are read: the player's own rows from the top (n 1 to k, base 0), then the base rows
-- (n k + 1 to k + 7, base 1); n is what !squad plan default set | up | down | remove takes
plans.sayDefaults = function(player, plan)
    for _, row in ipairs(plans.readRows(plan.defaultCalls)) do
        -- (2026-12-17) and a 1 at the end of a row that does nothing (a bring row of a plan from before)
        tell(player, string.sub(string.format('squadpanel:aldf|%d|%d|%s|%s%s', row.n, row.base and 1 or 0, row.call, plans.rowFields(row.call),
            row.why ~= nil and '|1' or ''), 1, plans.LINE))
    end
end

-- (2026-12-16) who|kind|id|value of a row or a call, as aldf and alto end with them ('-' for what is not known)
plans.rowFields = function(call)
    local calls = rawget(xi.alliance, 'calls')
    if type(calls) ~= 'table' or type(calls.rowKey) ~= 'function' then
        return '-|-|-|-'
    end

    local okR, _, kind, _, who = pcall(calls.rowKey, call, true)
    local okO, id, value = pcall(calls.orderOf, call)
    local shown = okR and who ~= nil and who ~= '' and string.gsub(who, ' ', '_') or 'all'
    return string.format('%s|%s|%s|%s', shown, okR and kind or '-', okO and id or '-', okO and value or '-')
end

-- (2026-12-16) the plan's tactics in the ui answer (alt, alts, altu, alto, altw lines), moved here unchanged as sayDefaults.
-- only: that tactic alone (the answer to an edit of it, plans1)
plans.sayTactics = function(player, plan, c, only)
    local calls = rawget(xi.alliance, 'calls')
    local masks = {}
    for name in pairs(plan.tactics) do
        masks[name] = 0
    end

    for party, names in pairs(xi.alliance.tacticsList(player) or {}) do
        for _, name in ipairs(names) do
            masks[name] = (masks[name] or 0) + 2 ^ (party - 1)
        end
    end

    local names = {}
    for name in pairs(masks) do
        names[#names + 1] = (only == nil or only == name) and name or nil
    end

    table.sort(names)
    for _, name in ipairs(names) do
        local tactic = plans.cleanTactic(plan.tactics[name])
        -- (2026-12-16, plans1) and whether it is pinned to the orders bar
        tell(player, string.format('squadpanel:alt|%s|%d|%s|%d', name, masks[name], (string.gsub(tactic.about, '|', ' ')), tactic.pin and 1 or 0))
        -- (2026-12-15, cap word alliance6) for whom it is on, the rows that name it, and the calls it makes
        local state, who = plans.tacticState(player, c, name)
        tell(player, string.format('squadpanel:alts|%s|%s|%s', name, state, who))
        local inRows, notRows, members = plans.tacticUse(player, name)
        if inRows == nil then
            tell(player, string.format('squadpanel:altu|%s|-|-|-', name))
        else
            tell(player, string.format('squadpanel:altu|%s|%d|%d|%d', name, inRows, notRows, members))
        end

        for n, call in ipairs(tactic.on) do
            -- (2026-12-16, F5) and at the end whether it is a standing value (1: the first call of its kind that fits a member
            -- decides for it) or happens once (0: made in its place in the list)
            local standing = plans.rowKey(call) ~= nil and 1 or 0
            tell(player, string.sub(string.format('squadpanel:alto|%s|on|%d|%s|%s|%d', name, n, call, plans.rowFields(call), standing), 1,
                plans.LINE))
            local okK, _, kind = false, nil, nil
            if type(calls) == 'table' and type(calls.check) == 'function' then
                okK, _, kind = pcall(calls.check, player, call, name)
            end

            tell(player, string.format('squadpanel:altw|%s|%d|%d', name, n, (okK and kind == 'once') and 1 or 0))
        end
    end
end

plans.UI[''] = function(player)
    -- The menu asks this every few seconds while its Alliance tab is shown. Looking makes no record: a player who never
    -- used an alliance or a plan gets the answer of an empty plan (nothing formed, the members that are out, no roles),
    -- read from a plan that belongs to nobody. A record changes how party chat is read (alliance_calls.lua), until the
    -- server restarts.
    local c = xi.alliance.record(player)
    local plan = c ~= nil and plans.working(player) or plans.blank(player)
    local list, byName, infoOf = plans.members(player)
    plans.syncSlots(plan, infoOf)
    tell(player, plans.summaryLine(player, 'al'))

    -- (2026-12-14, cap word alliance3) everyone the player could line up (alliance_form.lua F.roster): the alav lines below,
    -- and the job and level of a member lined up at home, which plans.members (the characters out) does not know
    local form = xi.alliance.form
    local roster, home = {}, {}
    if type(form) == 'table' and form.roster ~= nil then
        local okRoster, entries = pcall(form.roster, player)
        roster = okRoster and type(entries) == 'table' and entries or {}
    end

    for _, e in ipairs(roster) do
        home[e.name] = e
    end

    local shown, count = {}, 0
    local function memberLine(party, place, name, slot)
        local info = byName[name]
        local entity = info and info.entity or nil
        local state = entity == nil and 0 or (entity:getZoneID() == player:getZoneID() and 1 or 2)
        local known = home[name]
        count = count + 1
        shown[name] = true
        -- (review, 2026-12-15: "hide the MP bar while max MP is 0") a last field: 1 it has MP (any job with MP gear or a
        -- mage support job), 0 none, - not known (not out). MP % alone reads 0 both for no MP and for MP spent.
        local hasMp = '-'
        if entity ~= nil and type(entity.getMaxMP) == 'function' then
            hasMp = '0'
            if entity:getMaxMP() > 0 then
                hasMp = '1'
            end
        end

        tell(player, string.format('squadpanel:alm|%d|%d|%s|%s|%d|%s|%d|%d|%d|%d|%s|%s', party, place,
            info and info.shown or known and known.show or string.format('%s%s', string.upper(string.sub(name, 1, 1)), string.sub(name, 2)),
            info and info.job or slot and slot.job or known and plans.JOBS[known.job] or '-', entity and entity:getMainLvl() or known and known.level or 0,
            info and info.sub or slot and slot.sub or '-', state, 0, 0, 0, slot and not slot.auto and plans.needText(slot) or '-', hasMp))
        if entity == nil then
            return
        end

        local roles, tactics, calls = {}, {}, {}
        for _, role in ipairs(plans.SHOWN_ROLES) do
            for at, who in ipairs(plan.roles[role] or {}) do
                roles[#roles + 1] = who == name and string.format('%s %d', role, at) or nil
            end
        end

        for tactic in pairs(xi.alliance.playerTactics(entity) or {}) do
            tactics[#tactics + 1] = tactic
        end

        -- (the standing calls as the record keeps them: [member id] = { [key] = value })
        for key, value in pairs(c ~= nil and type(c.calls) == 'table' and c.calls[entity:getID()] or {}) do
            local describe = xi.alliance.describe and xi.alliance.describe[key] or nil
            local okText, text = pcall(describe, value)
            calls[#calls + 1] = okText and type(text) == 'string' and string.gsub(text, '[|,]', ' ') or key
        end

        if #roles + #tactics + #calls > 0 then
            table.sort(tactics)
            table.sort(calls)
            tell(player, string.sub(string.format('squadpanel:ald|%s|%s|%s|%s', info.shown, table.concat(roles, ','),
                table.concat(tactics, ','), table.concat(calls, ',')), 1, plans.LINE))
        end
    end

    plans.part('members')
    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = plan.slots[party][place]
            if slot ~= nil and slot.name ~= nil then
                memberLine(party, place, slot.name, slot)
            elseif slot ~= nil then
                tell(player, string.format('squadpanel:alo|%d|%d|%s', party, place, plans.needText(slot)))
            end
        end
    end

    for _, info in ipairs(list) do
        if not shown[info.name] then
            memberLine(info.party, 0, info.name, nil)
        end
    end

    plans.part('roles')
    for _, role in ipairs(plans.SHOWN_ROLES) do
        if plan.roles[role] ~= nil then
            tell(player, string.sub(string.format('squadpanel:alr|%s|%s', role, table.concat(plan.roles[role], ',')), 1, plans.LINE))
        end
    end

    -- (2026-12-15, cap word alliance7) the plan's Defaults, then the tactics with each call's whether it happens once
    plans.part('defaults')
    plans.sayDefaults(player, plan)
    plans.part('tactics')
    plans.sayTactics(player, plan, c)

    plans.part('places')
    local zone = plan.zones[player:getZoneID()] or { marks = {}, layouts = {} }
    for _, pair in ipairs({ { 'layouts', 'all' }, { 'marks', 'alk' } }) do
        local here = {}
        for name in pairs(zone[pair[1]] or {}) do
            here[#here + 1] = name
        end

        table.sort(here)
        sayNames(player, pair[2], here)
    end

    local mates = {}
    local squadOf = rawget(xi.alliance, 'squadOf')
    for _, mate in ipairs(type(squadOf) == 'function' and squadOf(player) or (GetSquad ~= nil and GetSquad(player:getID()) or {})) do
        mates[#mates + 1] = not shown[string.lower(mate.name)] and plans.who(mate.name) and mate.name or nil
    end

    plans.part('others')
    sayNames(player, 'alx', mates)
    -- (2026-12-14, alliance3) who could come and is not lined up, nor out in the alliance: the Setup view's list to line
    -- members up from (form calls none of them). 1 = out here, 2 = out in another area, 0 = at home. Then whether a Fill by
    -- job would replace changes of the player's own (alliance_form.lua F.fillState: e, f or h)
    for _, e in ipairs(roster) do
        if e.party == nil and not e.theirs and not shown[e.name] then
            local state = e.body == nil and 0 or (e.body:getZoneID() == player:getZoneID() and 1 or 2)
            tell(player, string.format('squadpanel:alav|%s|%s|%d|%d|%s', e.show, plans.JOBS[e.job] or '-', e.level or 0, state,
                tostring(e.kind or 'bot')))
        end
    end

    if type(form) == 'table' and form.fillState ~= nil then
        tell(player, string.format('squadpanel:alfill|%s', form.fillState(player)))
    end

    plans.part('state')
    local okState, why = pcall(plans.panelState, player, c, list)
    if not okState then
        print(string.format('[alliance] plans: the raid bar state for %s: %s', player:getName(), tostring(why)))
    end

    -- (2026-12-15, alliance5) Getting up: the squad's choice (algu|safe|call|now) and the members with one of their own
    -- (alge|<Name>:<choice>,..., in parts): the Setup view and the member menu (bots.lua xi.bots.getUpMode)
    plans.part('getup')
    if type(xi.bots) == 'table' and type(xi.bots.squadGetUp) == 'function' then
        -- (review, 2026-12-15) a second field: 1 the player chose it, 0 it is the default (when safe in an alliance, at
        -- once in a plain party). A menu that knows one field reads the first.
        local chosen = 1
        if type(xi.bots.squadGetUpChosen) == 'function' and not xi.bots.squadGetUpChosen(player) then
            chosen = 0
        end

        tell(player, string.format('squadpanel:algu|%s|%d', xi.bots.squadGetUp(player), chosen))
        local own = {}
        for _, member in ipairs(xi.alliance.all(player) or {}) do
            local mode = xi.bots.ownGetUp(member)
            own[#own + 1] = mode ~= nil and string.format('%s:%s', member:getName(), mode) or nil
        end

        sayNames(player, 'alge', own)
    end

    plans.part('end')
    tell(player, string.format('squadpanel:alend|%d', count))
end

-----------------------------------
-- (2026-12-18) The plan's answer in parts: "!squad plan ui same <n>"
-----------------------------------
-- The menu asks for the plan every 9 to 60 s, and the answer is a chat line per member, row and tactic: about 80 lines with
-- 18 members out. The game sends a player one packet of chat lines at a time (about 1300 bytes), so such an answer held back
-- fights and moves for seconds, again and again. A menu that keeps the parts of its last answer says which one it holds
-- (n; 0 none), and a part that is the same as in that answer is one line:
--   squadpanel:alseq|<new n>                    the answer begins
--   squadpanel:alpart|<part>                    the part's lines follow, as always
--   squadpanel:alsame|<part>,<part>,...         these parts as in answer n: read again from there, in this order
--   squadpanel:alsend|<new n>|<lines>           the answer is complete; lines = all its lines, the repeated ones counted
-- A part with no lines is left out. A menu that holds another answer (or none) gets every part. An older server reads the word
-- "same" as no word and gives the whole answer; without it the answer is as before.
plans.sent = plans.sent or {} -- [character id] = { n, parts = { [part] = its lines, joined } }: the last answer in parts
plans.sentNo = plans.sentNo or os.time() % 1000000 * 100 -- (a restarted server never repeats a number a menu still holds)

plans.UI.same = function(player, words)
    local id = player:getID()
    local held = plans.sent[id]
    local base = held ~= nil and held.n == tonumber(words[3] or '') and held.parts or {}
    plans.capture = { part = 'head', order = {}, lines = {} }
    local ok, err = pcall(plans.UI[''], player, words)
    local made = plans.capture
    plans.capture = nil
    if not ok then
        -- (what was made goes out as before, then the error)
        for _, part in ipairs(made.order) do
            for _, line in ipairs(made.lines[part]) do
                player:printToPlayer(line)
            end
        end

        error(err, 0)
    end

    plans.sentNo = plans.sentNo + 1
    local now = { n = plans.sentNo, parts = {} }
    local same, total = {}, 0
    local function saySame()
        if #same > 0 then
            player:printToPlayer(string.format('squadpanel:alsame|%s', table.concat(same, ',')))
            same = {}
        end
    end

    player:printToPlayer(string.format('squadpanel:alseq|%d', now.n))
    for _, part in ipairs(made.order) do
        local lines = made.lines[part]
        local joined = table.concat(lines, '\n')
        now.parts[part] = joined
        total = total + #lines
        if base[part] == joined then
            same[#same + 1] = part
        else
            saySame()
            player:printToPlayer(string.format('squadpanel:alpart|%s', part))
            for _, line in ipairs(lines) do
                player:printToPlayer(line)
            end
        end
    end

    saySame()
    player:printToPlayer(string.format('squadpanel:alsend|%d|%d', now.n, total))
    plans.sent[id] = now
end

-- (2026-12-16, glue) words of '!squad plan' other files add (alliance_members.lua: member, role): COMMANDS[word] =
-- function(player, words). Run after the checks below, as this file's own; kept when this file is loaded again
plans.COMMANDS = type(plans.COMMANDS) == 'table' and plans.COMMANDS or {}

-- words: what follows '!squad plan'
plans.command = function(player, words)
    -- (2026-12-16) plans are for New squadmates: a Classic player gets one line, and nothing else happens
    if not plans.on(player) then
        tell(player, xi.squad.plansClassic())
        return
    end

    -- (the plan in use of the last session, should the log in not have brought it back: a module loaded later; else
    -- General, at the first use)
    plans.ensure(player)
    local id = player:getID()
    if
        plans.unread[id] ~= nil and
        (xi.alliance.record(player) == nil or plans.working(player).name == nil)
    then
        tell(player, string.format('Your plans cannot be read just now (%s). Try again in a moment.', plans.unread[id]))
        return
    end

    local what = string.lower(tostring(words[1] or 'show'))
    local run = plans.COMMANDS[what] or commands[what]
    if run == nil then
        tell(player, '!squad plan | load <name> [members] | new <name> [empty | copy [<other>]] | save <name> (Save as) | rename | delete <name> | preset <n>')
        tell(player, '!squad plan check | tactic | default | member | role | macros | slot | export [name] | import <file>  (a plan keeps itself)')
        return
    end

    run(player, words)
end

-- (2026-12-16) the seams of the tasks after this one, as stubs that do nothing until their files fill them (a file that
-- defines them first keeps its own): load <name> members asks lineup.bring to call the plan's members and send the others
-- home (nil: not done); a plan made now asks members.capture for the members' settings, a plan put in use members.apply
xi.alliance.lineup = type(rawget(xi.alliance, 'lineup')) == 'table' and xi.alliance.lineup or {}
xi.alliance.lineup.bring = xi.alliance.lineup.bring or function()
    return nil
end

xi.alliance.memberSettings = type(rawget(xi.alliance, 'memberSettings')) == 'table' and xi.alliance.memberSettings or {}
xi.alliance.memberSettings.capture = xi.alliance.memberSettings.capture or function()
    return nil
end

xi.alliance.memberSettings.apply = xi.alliance.memberSettings.apply or function()
    return nil
end

-- The slots follow the line-up whenever the plan changes (a member lined up, kicked or moved by another command), and
-- the changed plan is written to the store a moment later
if type(xi.alliance.listen) == 'function' then
    -- (2026-12-16) what the plan check reads changed: its count is made again at the next ask (plans.checkCount)
    for _, event in ipairs({ 'plan', 'roles', 'member', 'formed', 'ended' }) do
        xi.alliance.listen(event, function(controller)
            if controller ~= nil then
                plans.checked[controller:getID()] = nil
            end
        end, 'alliance_plans_check')
    end

    xi.alliance.listen('plan', function(controller)
        local ok, plan = pcall(plans.working, controller)
        if ok and type(plan) == 'table' then
            local _, _, infoOf = plans.members(controller)
            plans.syncSlots(plan, infoOf)
        end

        plans.keepSoon(controller)
    end, 'alliance_plans')

    -- (2026-12-16) the tanks in the order the player gave them: a "roles" event for the tanks, but not from a swap in a fight
    -- (A.swap turns the order through A.setRole: plans.swapping says so while it runs)
    xi.alliance.listen('roles', function(controller, _, role)
        local id = controller:getID()
        if role == 'tanks' and not plans.swapping then
            local ok, plan = pcall(plans.working, controller)
            local tanks = ok and type(plan) == 'table' and plan.roles.tanks or nil
            plans.tanks[id] = tanks ~= nil and { unpack(tanks) } or nil
        end
    end, 'alliance_plans_tanks')

    -- (alliance.lua's A.swap, around which this file says that a swap runs; once, also when this file is loaded again)
    -- (every value it gives back is passed on: the tank, and why not)
    plans.swapDone = function(ok, ...)
        plans.swapping = false
        if not ok then
            error((...), 0)
        end

        return ...
    end

    if xi.alliance.swap ~= plans.swapWrap then
        plans.swapRaw = xi.alliance.swap
    end

    if type(plans.swapRaw) == 'function' then
        plans.swapWrap = function(...)
            plans.swapping = true
            return plans.swapDone(pcall(plans.swapRaw, ...))
        end

        xi.alliance.swap = plans.swapWrap
    end
end

-- (2026-12-16, review) a step that must not stop the others (a log in, a listener, a timer): run protected, and an error is
-- written to the server log with where it happened (a traceback) and counted (plans.errors: the tests fail on any).
-- -> true when it ran
plans.errors = plans.errors or 0
plans.oops = function(what, err)
    plans.errors = plans.errors + 1
    print(string.format('[alliance] plans: %s failed: %s', tostring(what), (string.gsub(tostring(err), '\n', ' | '))))
end

plans.guard = function(what, fn, ...)
    local args, n = { ... }, select('#', ...)
    local ok, err = xpcall(function()
        return fn(unpack(args, 1, n))
    end, debug.traceback)
    if not ok then
        plans.oops(what, err)
    end

    return ok
end

-- (2026-12-17) once a log in: alliances are switched on, but this player's squad is Classic, so the Squads menu shows no plans
-- and nothing said why. A few seconds in, after the log in's other lines (squad_recruits.lua says what changed at six)
plans.classicNote = function(player)
    if plans.on(player) or type(GetSquad) ~= 'function' or #(GetSquad(player:getID()) or {}) == 0 then
        return
    end

    player:timer(8000, function(p)
        tell(p, xi.squad.plansClassic())
    end)
end

-- A real player comes into an area. At the log in after a server restart the plan in use of the last session comes
-- back; on the way from one area to the next, a plan that was still waiting to be written is written.
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if BotIsBot ~= nil and BotIsBot(player:getID()) then
        return result
    end

    -- (2026-12-16, review) each step on its own: one that fails is said with where (plans.oops) and the others still run
    plans.guard('the plan in use waiting to be written', plans.keepWorking, player)
    plans.guard('the plan in use at the log in', plans.restore, player)
    -- (2026-12-14, the owner: leaving ends positions, as it ends the alliance) at a log in its members follow it again
    if not zoning then
        plans.guard('positions at the log in', xi.alliance.endPlaces, player)
        plans.guard('the line for a Classic squad', plans.classicNote, player)
    end

    -- (2026-12-15) the session record left on: armed again at the log in, in a new file (alliance_record.lua)
    local record = rawget(xi, 'record')
    if not zoning and record ~= nil and type(record.login) == 'function' then
        plans.guard('the session record at the log in', record.login, player)
    end

    -- at a log in with the formed mark and no run: (2026-12-19, the owner's decision) the alliance is formed again a few
    -- seconds later (alliance_form.lua F.restore); only one that ended while he was away ends here, one line (F.endAway)
    local form = rawget(xi.alliance, 'form')
    if
        not zoning and
        type(form) == 'table' and
        type(form.loginNote) == 'function'
    then
        plans.guard('the alliance at the log in', form.loginNote, player)
    end

    return result
end)

xi.alliance.plans = plans

return m
