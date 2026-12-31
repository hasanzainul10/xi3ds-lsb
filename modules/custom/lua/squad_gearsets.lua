-----------------------------------
-- squad_gearsets.lua (2026-12-14, gear swaps stage 3): a player's named gear sets, per job.
--
-- A set belongs to the player and a job, so every squad mate of that job shares the list. It has a number (1-16, its
-- place in the list), a name and pieces { [equip slot] = item id }; a slot that is not named keeps what the mate wears
-- ("no change"). Rule Sets point at a set by its NAME (the owner's decision), so a name is taken once per job, whatever
-- its capitals.
--
-- The database is the map server's (modules/custom/cpp/squad_gearsets.h: GetSquadGearSets, SaveSquadGearSet,
-- DeleteSquadGearSet). They are looked up when they are used, never when this file loads: the Lua modules load before
-- the C++ ones register their functions. On a map server without them G.engine() is false and nothing here writes.
--
-- A library: registers nothing. What a mate may wear of a set is decided where it is put on (modules/custom/v2).
-----------------------------------
local G = {}

G.MAX = 16          -- sets per job
G.NAME_MAX = 16     -- letters in a name
-- what a set may hold: weapons, an instrument or other ranged piece, armour, accessories. Not ammunition (slot 3): the
-- rule "Ranged attack with <ammunition>" chooses that.
G.SLOTS = { 0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }
G.WEAPON_SLOTS = { [0] = true, [1] = true, [2] = true }

local allowed = {}
for _, slot in ipairs(G.SLOTS) do
    allowed[slot] = true
end

local cache = {} -- [charid .. ':' .. job] = { [set_no] = { name, items } }

local function fn(name)
    local f = rawget(_G, name)
    return type(f) == 'function' and f or nil
end

function G.engine()
    return fn('GetSquadGearSets') ~= nil and fn('SaveSquadGearSet') ~= nil and fn('DeleteSquadGearSet') ~= nil
end

local function idOf(owner)
    return type(owner) == 'number' and owner or owner:getID()
end

-- every set of a job: { [set_no] = { name, items } }, or nil when it cannot be read
local function load(owner, job)
    local key = idOf(owner) .. ':' .. job
    if cache[key] ~= nil then
        return cache[key]
    end

    local get = fn('GetSquadGearSets')
    if get == nil then
        return nil
    end

    local ok, sets = pcall(get, idOf(owner), job)
    if not ok or type(sets) ~= 'table' then
        return nil
    end

    local clean = {}
    for no, set in pairs(sets) do
        no = tonumber(no)
        if no and no >= 1 and no <= G.MAX and type(set) == 'table' then
            local items = {}
            for slot, id in pairs(type(set.items) == 'table' and set.items or {}) do
                slot, id = tonumber(slot), tonumber(id)
                if slot and allowed[slot] and id and id > 0 then
                    items[slot] = id
                end
            end

            clean[no] = { name = tostring(set.name or ''), items = items }
        end
    end

    cache[key] = clean
    return clean
end

-- (tests, and after something else wrote the tables)
function G.forget(owner, job)
    if owner == nil then
        cache = {}
    else
        cache[idOf(owner) .. ':' .. job] = nil
    end
end

-- the sets of a job in list order: { { no, name, items } ... }, or nil when they cannot be read
function G.list(owner, job)
    local sets = load(owner, job)
    if sets == nil then
        return nil
    end

    local out = {}
    for no, set in pairs(sets) do
        out[#out + 1] = { no = no, name = set.name, items = set.items }
    end

    table.sort(out, function(a, b) return a.no < b.no end)
    return out
end

local function key(name)
    return string.lower(tostring(name or ''))
end

-- a set by its name (capitals do not matter): { no, name, items } | nil
function G.find(owner, job, name)
    local want = key(name)
    if want == '' then
        return nil
    end

    for _, set in ipairs(G.list(owner, job) or {}) do
        if key(set.name) == want then
            return set
        end
    end

    return nil
end

-- a name as it is kept: letters, digits, spaces, - and . only (what a rule line carries to and from the Gambits editor,
-- gambits_squad.lua), one space between words; a "_" typed in a chat
-- command stands for a space. -> name | nil, why
function G.cleanName(text)
    local name = tostring(text or ''):gsub('_', ' '):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
    if name == '' then
        return nil, 'a set needs a name'
    elseif #name > G.NAME_MAX then
        return nil, string.format('a name has at most %d letters', G.NAME_MAX)
    elseif name:find('[^%w %-%.]') then
        return nil, 'a name may have letters, digits, spaces, - and . only'
    elseif key(name) == 'no change' or key(name) == 'none' then
        return nil, 'that name is taken by the choice "No change"'
    end

    return name
end

local function cleanItems(items)
    local out = {}
    for slot, id in pairs(type(items) == 'table' and items or {}) do
        slot, id = tonumber(slot), tonumber(id)
        if slot and allowed[slot] and id and id > 0 then
            out[slot] = math.floor(id)
        end
    end

    return out
end

local function write(owner, job, no, name, items)
    local save = fn('SaveSquadGearSet')
    if save == nil then
        return false, 'this server does not keep gear sets yet'
    end

    local ok, done = pcall(save, idOf(owner), job, no, name, items)
    G.forget(owner, job)
    if not ok or not done then
        return false, 'the set could not be saved'
    end

    return true
end

-- a new set, or one that is there already (by its name) with new pieces. -> the set { no, name, items } | nil, why
function G.save(owner, job, name, items)
    local clean, why = G.cleanName(name)
    if clean == nil then
        return nil, why
    end

    local sets = load(owner, job)
    if sets == nil then
        return nil, 'your gear sets could not be read'
    end

    local no = nil
    for n, set in pairs(sets) do
        if key(set.name) == key(clean) then
            no, clean = n, set.name -- (its name stays as it was written)
        end
    end

    if no == nil then
        for n = 1, G.MAX do
            if sets[n] == nil then
                no = n
                break
            end
        end

        if no == nil then
            return nil, string.format('a job has at most %d gear sets: delete one first', G.MAX)
        end
    end

    local pieces = cleanItems(items)
    local ok, whyW = write(owner, job, no, clean, pieces)
    if not ok then
        return nil, whyW
    end

    return { no = no, name = clean, items = pieces }
end

-- one slot of a set: an item, or 0 = "no change" there. -> the set | nil, why
function G.setPiece(owner, job, name, slot, itemId)
    local set = G.find(owner, job, name)
    if set == nil then
        return nil, 'there is no gear set of that name for this job'
    end

    slot, itemId = tonumber(slot), tonumber(itemId) or 0
    if not slot or not allowed[slot] then
        return nil, 'a gear set has no such slot (ammunition is chosen by the rule "Ranged attack with ...")'
    end

    local items = {}
    for s, id in pairs(set.items) do
        items[s] = id
    end

    items[slot] = itemId > 0 and itemId or nil
    local ok, why = write(owner, job, set.no, set.name, items)
    if not ok then
        return nil, why
    end

    return { no = set.no, name = set.name, items = items }
end

-- -> the set under its new name | nil, why. (The Rule Sets that name it are the caller's to change.)
function G.rename(owner, job, name, newName)
    local set = G.find(owner, job, name)
    if set == nil then
        return nil, 'there is no gear set of that name for this job'
    end

    local clean, why = G.cleanName(newName)
    if clean == nil then
        return nil, why
    end

    local other = G.find(owner, job, clean)
    if other ~= nil and other.no ~= set.no then
        return nil, string.format('there is a gear set "%s" for this job already', other.name)
    end

    local ok, whyW = write(owner, job, set.no, clean, set.items)
    if not ok then
        return nil, whyW
    end

    return { no = set.no, name = clean, items = set.items }
end

-- -> the copy | nil, why
function G.copy(owner, job, name, newName)
    local set = G.find(owner, job, name)
    if set == nil then
        return nil, 'there is no gear set of that name for this job'
    end

    local clean, why = G.cleanName(newName)
    if clean == nil then
        return nil, why
    elseif G.find(owner, job, clean) ~= nil then
        return nil, string.format('there is a gear set "%s" for this job already', clean)
    end

    return G.save(owner, job, clean, set.items)
end

-- -> true | false, why
function G.delete(owner, job, name)
    local set = G.find(owner, job, name)
    if set == nil then
        return false, 'there is no gear set of that name for this job'
    end

    local del = fn('DeleteSquadGearSet')
    if del == nil then
        return false, 'this server does not keep gear sets yet'
    end

    local ok, done = pcall(del, idOf(owner), job, set.no)
    G.forget(owner, job)
    if not ok or not done then
        return false, 'the set could not be deleted'
    end

    return true
end

-- does the set hold a weapon (Main, Sub or the ranged slot)? Changing one of those empties the TP.
function G.hasWeapon(set)
    for slot in pairs(type(set) == 'table' and set.items or {}) do
        if G.WEAPON_SLOTS[slot] then
            return true
        end
    end

    return false
end

return G
