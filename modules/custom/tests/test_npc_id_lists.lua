-- Our own files that name NPCs by number (modules/custom/data/zones, no_voidwatch.lua, starlight_smilebringers.lua) must
-- mean the NPCs they were written for. A game update moves NPC numbers; data/zones follows with the Phoenix update, these
-- files do not (the Qufim home points in November 2026, five files in December 2026). Nothing else notices: a wrong number
-- just hides or shows another NPC. Reads files only: no server, no database.
--   luajit test_npc_id_lists.lua <server root>
local ROOT = arg[1] or '.'

local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. label)
    end
end

local function read(path)
    local handle = io.open(ROOT .. '/' .. path, 'r')
    if handle == nil then
        return nil
    end

    local text = handle:read('*a')
    handle:close()

    return (text:gsub('\r', ''))
end

-- zone folder names by zone id: the zone is in the NPC number itself (0x01ZZZNNN), the folder from the enum
local folders = {}
for name, id in read('data/enums/zone.yaml'):gmatch('\n  ([%l%d_]+):%s+(%d+)') do
    folders[tonumber(id)] = name
end

-- [number] = script name, of one data file
local function scriptsOf(path)
    local text = read(path)
    if text == nil then
        return nil
    end

    local out, current = {}, nil
    for line in text:gmatch('[^\n]+') do
        local id = line:match('^  (%d+):')
        if id then
            current = tonumber(id)
            out[current] = ''
        elseif current and out[current] == '' then
            out[current] = line:match('^%s+script:%s*(.-)%s*$') or ''
        end
    end

    return out
end

local cache = {}
local function zoneNpcs(zoneId)
    if cache[zoneId] == nil then
        cache[zoneId] = folders[zoneId] and scriptsOf('data/zones/' .. folders[zoneId] .. '/npcs.yaml') or false
    end

    return cache[zoneId]
end

local function scriptOf(id)
    local npcs = zoneNpcs(math.floor(id / 4096) % 4096)

    return npcs and npcs[id] or nil
end

-----------------------------------
-- the overlays that bring NPCs back: every home point of the area, and nothing else
-----------------------------------
for _, case in ipairs({
    { folder = 'qufim_island',          zone = 126, what = '^HomePoint#%d+$', count = 5 },
    { folder = 'rulude_gardens',        zone = 243, what = '^HomePoint#%d+$', count = 5 },
    { folder = 'eastern_altepa_desert', zone = 114, what = '^Lokpix$',        count = 1 },
}) do
    local path, listed, n = 'modules/custom/data/zones/' .. case.folder .. '/npcs.yaml', {}, 0
    for id in read(path):gmatch('\n  (%d+):') do
        id = tonumber(id)
        listed[id], n = true, n + 1
        local script = scriptOf(id)
        check(script ~= nil and script:match(case.what) ~= nil,
            string.format('%s: %d is %s', path, id, tostring(script)))
    end

    check(n == case.count, string.format('%s: %d numbers, %d expected', path, n, case.count))
    for id, script in pairs(zoneNpcs(case.zone) or {}) do
        if script:match(case.what) then
            check(listed[id] == true, string.format('%s: %s (%d) is not listed', path, script, id))
        end
    end
end

-----------------------------------
-- Voidwatch off: every number is one of the NPCs the comment beside its line names
-----------------------------------
local lines = 0
for zone, ids, names in read('modules/custom/lua/no_voidwatch.lua'):gmatch('\n%s+%[(%d+)%]%s*=%s*{([^}]*)},%s*%-%-%s*([^\n]+)') do
    lines = lines + 1
    local wanted = {}
    for name in names:gmatch('[^,]+') do
        wanted[name:match('^%s*(.-)%s*$'):gsub(' ', '_')] = true
    end

    for id in ids:gmatch('%d+') do
        local script = scriptOf(tonumber(id))
        check(script ~= nil and wanted[script] == true,
            string.format('no_voidwatch.lua [%s]: %s is %s', zone, id, tostring(script)))
    end
end

check(lines > 40, string.format('no_voidwatch.lua: %d area lines read', lines))

-----------------------------------
-- the Starlight boot camps: the Smile Helpers
-----------------------------------
local helpers = 0
for ids in read('modules/custom/lua/starlight_smilebringers.lua'):gmatch('helpers%s*=%s*{([^}]*)}') do
    for id in ids:gmatch('%d+') do
        helpers = helpers + 1
        check(scriptOf(tonumber(id)) == 'Smile_Helper',
            string.format('starlight_smilebringers.lua: %s is %s', id, tostring(scriptOf(tonumber(id)))))
    end
end

check(helpers == 6, string.format('starlight_smilebringers.lua: %d helpers, 6 expected', helpers))

print(string.format('test_npc_id_lists: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
