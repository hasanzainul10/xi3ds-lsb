-----------------------------------
-- XI: Forever Offline: squad rewards (2026-12-04, squad bags levels step 6b, D23)
--
-- Level 3 of the launcher's choice (squad bags: nothing is free) only. A one-time Rare/Ex quest reward - an AF piece,
-- an AF weapon, a quest's ring - can be won only once, by the player. Once the player has COMPLETED the quest that gives
-- it, a copy can be bought for one of the player's squad mates; it goes straight into that mate's bag.
-- (D24) Job quests go by tier instead: ANY job's AF1 quest completed opens every job's AF1 rewards, the same for AF2 and
-- AF3, and ANY Borghertz quest completed opens every job's hands and coffer AF pieces (squad_rewards_tiers.lua).
--   price = the item's level x 500 gil (R.PRICE_PER_LEVEL), at least 500
--   only the gear in squad_rewards_data.lua (made by modules/custom/tools/gen_squad_rewards.py from the server's own
--   quest scripts and the item tables: Rare and/or Ex, equippable, given by a quest); NOT for NM drops (D23: kill again)
--   one at a time in a mate's bag: a copy is refused while that mate's bag holds the item
--   the gil is taken first and handed back when the bag refuses the item
--
--   !squad reward <slot>              what that mate can get (chat)
--   !squad reward <slot> buy <id>     buy one (chat)
--   !squad reward ui <slot> [buy <id>]   the Squads menu's Rewards tab (squadreward: lines, below)
--
-- Below level 3 squad.lua does not route the word here, except `ui`, which answers "not in this world" (D15: no bags).
-- A library: no globals, registers nothing.
-----------------------------------
local R = {}

R.PRICE_PER_LEVEL = 500
R.LINE_MAX        = 140 -- the game cuts a chat line after 150 bytes

local okData, data = pcall(require, 'modules/custom/lua/squad_rewards_data')
R.data = okData and type(data) == 'table' and data or {}
if not okData then
    print('[squad_rewards] could not load squad_rewards_data.lua: ' .. tostring(data))
end

-- (2026-12-28) The optional jobs' artifact gear. squad_rewards_data.lua is made from the server's quest scripts and
-- knows the Dancer's and Scholar's closed Crystal War quests only (two usable rows); the artifact road these jobs have
-- in this world (Guslam, coffers, Borghertz: optional_jobs_artifact.lua) is a hidden quest in no quest log, so nothing
-- of it was listed and a mate of these jobs could get its artifact gear only from the player's own piece. The rows
-- are laid over the generated table here, in the tiers the other jobs' pieces have: the armour with "any Borghertz
-- quest", the weapons with "any job's first AF quest". Only while the job's switch is on (R.optionalRows).
-- { item, level, jobs, slot, name, tier }
R.OPTIONAL =
{
    { 15002, 52, 262144, 64, 'dancers bangles', 'bh' }, { 15003, 52, 262144, 64, 'dancers bangles', 'bh' },
    { 16138, 54, 262144, 16, 'dancers tiara', 'bh' }, { 16139, 54, 262144, 16, 'dancers tiara', 'bh' },
    { 15746, 56, 262144, 256, 'dancers toe shoes', 'bh' }, { 15747, 56, 262144, 256, 'dancers toe shoes', 'bh' },
    { 15659, 58, 262144, 128, 'dancers tights', 'bh' }, { 15660, 58, 262144, 128, 'dancers tights', 'bh' },
    { 14578, 60, 262144, 32, 'dancers casaque', 'bh' }, { 14579, 60, 262144, 32, 'dancers casaque', 'bh' },
    { 15004, 52, 524288, 64, 'scholars bracers', 'bh' }, { 15748, 54, 524288, 256, 'scholars loafers', 'bh' },
    { 16311, 56, 524288, 128, 'scholars pants', 'bh' }, { 14580, 58, 524288, 32, 'scholars gown', 'bh' },
    { 16140, 60, 524288, 16, 'scholars mortarboard', 'bh' },
    { 24348, 52, 1048576, 64, 'geomancers mitaines', 'bh' }, { 24349, 54, 1048576, 256, 'geomancers sandals', 'bh' },
    { 24350, 56, 1048576, 16, 'geomancers galero', 'bh' }, { 24351, 58, 1048576, 128, 'geomancers pants', 'bh' },
    { 24352, 60, 1048576, 32, 'geomancers tunic', 'bh' },
    { 24363, 52, 2097152, 64, 'runeists mitons', 'bh' }, { 24364, 54, 2097152, 16, 'runeists bandeau', 'bh' },
    { 24365, 56, 2097152, 256, 'runeists bottes', 'bh' }, { 24366, 58, 2097152, 128, 'runeists trousers', 'bh' },
    { 24367, 60, 2097152, 32, 'runeists coat', 'bh' },
    { 19203, 40, 262144, 4, 'war hoop', 'af1' }, { 21124, 40, 1048576, 3, 'dowsers wand', 'af1' },
    { 20776, 40, 2097152, 1, 'beorc sword', 'af1' }, { 21460, 1, 1048576, 4, 'matre bell', 'af1' },
    { 21461, 70, 1048576, 4, 'filiae bell', 'af1' },
}

local OPTIONAL_JOB_BITS = { [262144] = 19, [524288] = 20, [1048576] = 21, [2097152] = 22 }

-- lays the rows over R.data for the jobs that are open now, and takes away those of a job that is closed (the generated
-- file's own two rows for these jobs included: a closed job has no gear to buy). Asked before every list and purchase.
function R.optionalRows()
    local okJobs, jobs = pcall(require, 'modules/custom/lua/squad_optional_jobs')
    for _, row in ipairs(R.OPTIONAL) do
        local open = okJobs and type(jobs) == 'table' and jobs.open(OPTIONAL_JOB_BITS[row[3]]) == true
        if open then
            R.data[row[1]] = { 0, 0, row[2], row[3], true, true, 'Guslam\'s task', row[5], row[6], row[4] }
        else
            R.data[row[1]] = nil
        end
    end
end

local okBags, bags = pcall(require, 'modules/custom/lua/squad_bags')
if not okBags or type(bags) ~= 'table' then
    bags = nil
end

R.bags = bags -- (tests put a stand-in here)

-- (2026-12-04, D24) the job quests by tier: a row with a tier (af1/af2/af3/bh) is bought once the player has completed
-- ANY quest of that tier, on any job - else the player would have to level every job. Rows without a tier: that quest.
local okTiers, tiers = pcall(require, 'modules/custom/lua/squad_rewards_tiers')
R.tiers = okTiers and type(tiers) == 'table' and tiers or {}
if not okTiers then
    print('[squad_rewards] could not load squad_rewards_tiers.lua: ' .. tostring(tiers))
end

R.TIER_WORDS =
{
    af1 = 'any job\'s first AF quest',
    af2 = 'any job\'s second AF quest',
    af3 = 'any job\'s third AF quest',
    bh  = 'any Borghertz quest',
}

local function commas(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub('(%d%d%d)', '%1,'):reverse()
    return (out:gsub('^,', ''))
end

R.commas = commas

-- one entry: { log, quest, level, jobs, rare, ex, title }
function R.entry(itemId)
    if R.optionalAt ~= os.time() then -- (once a second at most: a list asks for every row)
        R.optionalAt = os.time()
        pcall(R.optionalRows)
    end

    local e = R.data[tonumber(itemId) or 0]
    if type(e) ~= 'table' then
        return nil
    end

    return { id = tonumber(itemId), log = e[1], quest = e[2], level = e[3], jobs = e[4], rare = e[5], ex = e[6], title = e[7],
        name = e[8], tier = e[9], slot = tonumber(e[10]) or 0 }
end

local function questDone(player, log, quest)
    local ok, done = pcall(function()
        return player:hasCompletedQuest(log, quest)
    end)
    return ok and done == true
end

-- which tiers this player has opened: { af1 = true, ... } (asks each tier's quests until one is completed)
function R.tierDone(player)
    local out = {}
    for tier, list in pairs(R.tiers) do
        for _, q in ipairs(list) do
            if questDone(player, q[1], q[2]) then
                out[tier] = true
                break
            end
        end
    end

    return out
end

-- what opens this row, for the player's words: the quest's title, or the tier's words
function R.needs(entry)
    return entry.tier and R.TIER_WORDS[entry.tier] or entry.title
end

function R.price(entry)
    return math.max(1, tonumber(entry.level) or 1) * R.PRICE_PER_LEVEL
end

-- is this row open to the player? `done` (optional) = R.tierDone(player), so a list asks each tier once
function R.completed(player, entry, done)
    if entry.tier and R.tiers[entry.tier] then
        done = done or R.tierDone(player)
        return done[entry.tier] == true
    end

    return questDone(player, entry.log, entry.quest)
end

-- can a mate of job `job` at `level` wear it?
function R.fits(entry, job, level)
    job = tonumber(job) or 0
    if job < 1 then
        return false
    end

    return bit.band(tonumber(entry.jobs) or 0, bit.lshift(1, job - 1)) ~= 0 and (tonumber(level) or 0) >= (entry.level or 0)
end

function R.level3()
    local b = R.bags
    return b ~= nil and b.worldOn() == true
end

local function mateLevel(mate)
    return (mate.jobs and mate.jobs[mate.mjob] and mate.jobs[mate.mjob].level) or 1
end

-- What the player can buy for this mate: a list of { entry, price, inBag, fits }, the mate's wearable ones first, then by
-- level and id; plus how many listed rewards are still behind a quest the player has not completed. nil + code when
-- the bag cannot be read.
function R.offer(player, mate)
    local have = R.bags.stock(player, mate.id)
    if have == nil then
        return nil, 'nobags'
    end

    pcall(R.optionalRows) -- (before the table is walked: the optional jobs' rows as the switches stand now)
    R.optionalAt = os.time()
    local list, locked = {}, 0
    local level = mateLevel(mate)
    local done = R.tierDone(player)
    for itemId in pairs(R.data) do
        local e = R.entry(itemId)
        if e and R.completed(player, e, done) then
            list[#list + 1] = { entry = e, price = R.price(e), inBag = (have[e.id] or 0) > 0, fits = R.fits(e, mate.mjob, level) }
        elseif e then
            locked = locked + 1
        end
    end

    table.sort(list, function(a, b)
        if a.fits ~= b.fits then
            return a.fits
        end

        if a.entry.level ~= b.entry.level then
            return a.entry.level > b.entry.level
        end

        return a.entry.id < b.entry.id
    end)
    return list, locked
end

-- the item's name from the data file (the item table's name, words capitalised: GetItemByID does not work from Lua here)
local function itemName(itemId)
    local e = R.data[tonumber(itemId) or 0]
    local name = type(e) == 'table' and e[8] or nil
    if type(name) ~= 'string' or name == '' then
        return 'item ' .. tostring(itemId)
    end

    return (name:gsub('(%a)([%w\']*)', function(a, b) return a:upper() .. b end))
end

R.itemName = itemName

-- Buy one copy for a mate. ok + the words for the player.
function R.buy(player, mate, itemId)
    if not R.level3() then
        return false, 'Rewards are not bought in this world.'
    end

    local e = R.entry(itemId)
    if e == nil then
        return false, 'That item is not a quest reward that can be bought.'
    end

    local name = itemName(e.id)
    if not R.completed(player, e) then
        return false, string.format('%s is bought only after you have completed %s.', name, R.needs(e))
    end

    if not R.bags.ready() then
        return false, string.format('%s\'s bag cannot be reached: %s.', mate.name, R.bags.reason('nobags'))
    end

    local have = R.bags.stock(player, mate.id)
    local used, capacity = R.bags.used(player, mate.id)
    if have == nil or used == nil then
        return false, string.format('%s\'s bag cannot be read right now.', mate.name)
    end

    if (have[e.id] or 0) > 0 then
        return false, string.format('%s already has %s in its bag.', mate.name, name)
    end

    if used >= capacity then
        return false, string.format('%s\'s bag is full (%d of %d).', mate.name, used, capacity)
    end

    local cost = R.price(e)
    if player:getGil() < cost then
        return false, string.format('%s costs %s gil and you have %s.', name, commas(cost), commas(player:getGil()))
    end

    if not player:delGil(cost) then
        return false, 'Your gil could not be taken; nothing was bought.'
    end

    local ok, code = R.bags.add(player, mate.id, e.id, 1, 'reward')
    if not ok then
        local back = pcall(function() return player:addGil(cost) end)
        print(string.format('[squad_rewards] %s: item %d for mate %d refused by the bag (%s); %d gil handed back: %s',
            player:getName(), e.id, mate.id, tostring(code), cost, tostring(back)))
        return false, string.format('%s\'s bag refused %s: %s. Your %s gil are back.', mate.name, name, R.bags.reason(code), commas(cost))
    end

    print(string.format('[squad_rewards] %s bought item %d for mate %d (%d gil)', player:getName(), e.id, mate.id, cost))
    return true, string.format('%s now has %s in its bag (%s gil).', mate.name, name, commas(cost))
end

local function mateIn(squad, slot)
    for _, m in ipairs(squad or {}) do
        if m.slot == slot then
            return m
        end
    end

    return nil
end

-- several parts on lines of at most R.LINE_MAX bytes, each line starting with head
local function packed(out, head, parts, sep)
    sep = sep or ','
    local line, n = head, 0
    for _, part in ipairs(parts) do
        if n > 0 and #line + #sep + #part > R.LINE_MAX then
            out[#out + 1] = line
            line, n = head, 0
        end

        line = line .. (n > 0 and sep or '') .. part
        n = n + 1
    end

    if n > 0 then
        out[#out + 1] = line
    end
end

-- The Rewards tab (servermenu 1.55+, cap word reward1):
--   squadreward:slot|<slot>
--   squadreward:hdr|<1 = level 3>|<gil>|<bag stacks used>|<bag capacity>|<rewards still behind a quest>
--   squadreward:r|<id>.<price>.<1 = in the bag>.<1 = this mate can wear it now>.<slot bits>,...   (no r line: nothing yet)
--     (the slot bits came in 2026-12-05 for the tab's part filter; a tab before that reads the first four and skips them)
--   squadreward:q|<id>~<quest title>^<id>~<quest title>...                             (the quest each one came from)
--   squadreward:note|<ok or bad>|<words>
--   squadreward:end
-- No hdr at all when the bag cannot be read (the note says why). change: buy <id>.
function R.uiLines(player, squad, slotArg, word, value)
    local out = {}
    local slot = tonumber(slotArg) or 0
    out[#out + 1] = 'squadreward:slot|' .. slot
    local mate = mateIn(squad, slot)
    if mate == nil then
        out[#out + 1] = string.format('squadreward:note|bad|You have no squad mate in slot %d.', slot)
        out[#out + 1] = 'squadreward:end'
        return out
    end

    if not R.level3() then
        out[#out + 1] = 'squadreward:hdr|0|0|0|0|0'
        out[#out + 1] = 'squadreward:note|bad|Rewards are not bought in this world.'
        out[#out + 1] = 'squadreward:end'
        return out
    end

    local ok, words = nil, nil
    word = string.lower(tostring(word or ''))
    if word == 'buy' then
        ok, words = R.buy(player, mate, tonumber(value))
    elseif word ~= '' then
        ok, words = false, 'Unknown reward change.'
    end

    local list, locked = R.offer(player, mate)
    if list == nil then
        out[#out + 1] = string.format('squadreward:note|bad|%s\'s bag cannot be read right now.', mate.name)
        out[#out + 1] = 'squadreward:end'
        return out
    end

    local used, capacity = R.bags.used(player, mate.id)
    out[#out + 1] = string.format('squadreward:hdr|1|%d|%d|%d|%d', player:getGil(), used or 0, capacity or 0, locked)
    local parts, titles = {}, {}
    for _, one in ipairs(list) do
        parts[#parts + 1] = string.format('%d.%d.%d.%d.%d', one.entry.id, one.price, one.inBag and 1 or 0, one.fits and 1 or 0,
            one.entry.slot or 0)
        titles[#titles + 1] = string.format('%d~%s', one.entry.id, (tostring(one.entry.title):gsub('[|~^]', ' ')))
    end

    packed(out, 'squadreward:r|', parts)
    packed(out, 'squadreward:q|', titles, '^')
    if words ~= nil then
        out[#out + 1] = string.format('squadreward:note|%s|%s', ok and 'ok' or 'bad', (tostring(words):gsub('|', '/')))
    end

    out[#out + 1] = 'squadreward:end'
    return out
end

function R.ui(player, squad, slotArg, word, value, say)
    for _, line in ipairs(R.uiLines(player, squad, slotArg, word, value)) do
        say(player, line)
    end
end

-- !squad reward <slot> [buy <id>] (chat; level 3 only - squad.lua does not route it here below)
function R.command(player, squad, slotArg, word, value, say)
    local slot = tonumber(slotArg)
    if slot == nil then
        say(player, 'Usage: !squad reward <slot> lists the quest rewards you can buy for that mate (for quests you have'
            .. ' completed); !squad reward <slot> buy <item id> buys one into its bag (item level x 500 gil).')
        return
    end

    local mate = mateIn(squad, slot)
    if mate == nil then
        say(player, string.format('You have no squad mate in slot %d.', slot))
        return
    end

    word = string.lower(tostring(word or ''))
    if word == 'buy' then
        local _, words = R.buy(player, mate, tonumber(value))
        say(player, words)
        return
    end

    local list, locked = R.offer(player, mate)
    if list == nil then
        say(player, string.format('%s\'s bag cannot be read right now.', mate.name))
        return
    end

    if #list == 0 then
        say(player, string.format('No quest rewards to buy for %s yet: they come with the quests (AF and others) you complete'
            .. ' (%d known).', mate.name, locked))
        return
    end

    say(player, string.format('Quest rewards for %s (you have %s gil; buy with !squad reward %d buy <id>):', mate.name,
        commas(player:getGil()), slot))
    for _, one in ipairs(list) do
        say(player, string.format('  %d %s - %s gil%s%s (%s)', one.entry.id, itemName(one.entry.id), commas(one.price),
            one.inBag and ', in its bag' or '', one.fits and '' or ', not for its job/level now', one.entry.title))
    end

    if locked > 0 then
        say(player, string.format('  (%d more come with other quests.)', locked))
    end
end

return R
