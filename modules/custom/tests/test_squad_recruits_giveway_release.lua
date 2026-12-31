-- Every old launcher setting now uses the same V2 naming policy on the first summon.
--   luajit test_squad_recruits_giveway_release.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_recruits_giveway_release.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

print = function() end
local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
-- one scene: a world bot "Ayame" holds the name of the player's squad mate Ayame; the player enlists it
local function scene(setting, how)
    local state = string.format('%s/test_giveway_release_%s_%s.lua', tmp, tostring(setting), how)
    for _, p in ipairs({ state, state .. '.bak', state .. '.tmp' }) do os.remove(p) end
    local bots, made, renamed = { [16000001] = { name = 'Ayame' } }, {}, {}
    BotIsBot = function(id) return id >= 16000000 end
    BotList = function()
        local out = {}
        for id, b in pairs(bots) do out[id] = { name = b.name, online = false } end
        return out
    end
    BotRename = function(id, name) renamed[#renamed + 1] = name; bots[id].name = name; return true, 'renamed' end
    BotNameTaken = function(name)
        for _, b in pairs(bots) do if string.lower(b.name) == string.lower(name) then return true end end
        return false
    end
    BotCreateSquad = function(name)
        for _, b in pairs(bots) do if string.lower(b.name) == string.lower(name) then return 0, 'that name is taken' end end
        made[#made + 1] = name
        bots[16000100 + #made] = { name = name }
        return 16000100 + #made, ''
    end
    BotJoinParty, BotLogin, BotLogout = function() return true end, function() return true end, function() end
    local vars = {}
    GetCharVar = function(id, k) return (vars[id] or {})[k] or 0 end
    SetCharVar = function(id, k, v) vars[id] = vars[id] or {}; vars[id][k] = v end
    local sv = {}
    GetServerVariable = function(k) return sv[k] or 0 end
    SetServerVariable = function(k, v) sv[k] = v end
    GetSquad = function(charid)
        if charid ~= 22 then return {} end
        return { { id = 1, slot = 1, name = 'Ayame', race = 2, face = 1, mjob = 3, sjob = 0, nation = 0, jobs = {} } }
    end
    SetSquadJob = function() end
    package.loaded['modules/custom/lua/bots_friends'] = { isFriendBot = function() return false end, friendsOf = function() return {} end, botsOf = function() return {} end }
    package.preload['modules/module_utils'] = function()
        Module = { new = function(_, name) return setmetatable({ name = name }, { __index = function() return function() end end }) end }
        return true
    end
    package.loaded['modules/module_utils'] = nil
    xi = { recruits = { STATE_PATH = state, RENAMES_PATH = state .. '.renames' }, squad = { MAX_SLOTS = 18 }, settings = { main = { SQUAD_BODIES = setting } } }
    dofile(SERVER .. '/modules/custom/tests/squad_body_fixture.lua')
    dofile(SERVER .. '/modules/custom/lua/squad_recruits.lua')
    local R = xi.recruits
    local pv, told = { SQUAD_BODYMODE = how == 'new' and 2 or 1 }, {}
    local player = {
        getID = function() return 22 end, getName = function() return 'Player' end,
        getGMLevel = function() return how == 'gm' and 5 or 0 end,
        getCharVar = function(_, k) return pv[k] or 0 end, setCharVar = function(_, k, v) pv[k] = v end,
        printToPlayer = function(_, text) told[#told + 1] = text end,
        getPartyWithTrusts = function() return {} end, isInMogHouse = function() return false end,
        getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end, getZoneID = function() return 100 end,
    }
    local card = GetSquad(22)[1]
    local calls = {}
    R.call = function(_, word) calls[#calls + 1] = tonumber(word) return true end
    local context = 'world ' .. tostring(setting) .. ', choice ' .. how
    check(R.callMate(player, card) == true, context .. ': first summon handled')
    local entry = R.loadState()[16000101]
    check(entry and entry.mate == card.id and entry.owner == 22, context .. ': link persisted')
    R.forgetState()
    check(R.callMate(player, card) == true and calls[#calls] == 16000101, context .. ': same V2 character after reload')
    check(#made == 1 and made[1] == 'Ayame', context .. ': squad keeps its name and only one character is created')
    check(#renamed == 1 and renamed[1] == 'Ayamea', context .. ': ordinary bot gives way once')
    check(pv.SQUAD_BODYMODE == (how == 'new' and 2 or 1), context .. ': old value untouched')
    for _, p in ipairs({ state, state .. '.bak', state .. '.tmp', state .. '.renames' }) do os.remove(p) end
end

for _, value in ipairs({ false, 0, 1, 2 }) do
    scene(value or nil, 'new')
    scene(value or nil, 'classic')
end

io.write(string.format('test_squad_recruits_giveway_release: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
