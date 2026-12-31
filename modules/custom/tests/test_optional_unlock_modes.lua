-- Who Guslam makes a Dancer, Scholar, Geomancer or Rune Fencer (late/optional_jobs_unlock.lua): Era+ characters like
-- anyone else, plain Era characters never, nobody with the switch off (2026-12-27, Hurami).
--   luajit test_optional_unlock_modes.lua <server root>
local ROOT = assert(arg[1], 'usage: test_optional_unlock_modes.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l)
    if c then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. l)
    end
end

local ids, nextId = {}, 1000
xi =
{
    settings = { main = { ENABLE_SCH_DNC = 1, ENABLE_GEO_RUN = 1 } },
    job      = { DNC = 19, SCH = 20, GEO = 21, RUN = 22 },
    item     = setmetatable({}, { __index = function(_, k)
        if ids[k] == nil then
            nextId = nextId + 2
            ids[k] = nextId
        end

        return ids[k]
    end }),
    msg      = { channel = { SYSTEM_3 = 1 } },
    player   = {},
}
Module = { new = function() return { addOverride = function() end } end }
package.preload['modules/module_utils'] = function() return true end
npcUtil =
{
    tradeHasExactly = function(trade, want)
        return type(want[1]) == 'table' and trade.id == want[1][1] and trade.n == want[1][2]
    end,
    giveItem = function(player, id)
        player.items[id] = true
        return true
    end,
}
dofile(ROOT .. '/modules/custom/late/optional_jobs_unlock.lua')
local U = xi.optionalUnlock

-- the modes as late/hardcore.lua answers them
local modes = { ERA = 6, mode = function(p) return p.hc end, eraPlus = function(p) return p.hc == 6 and p.plus end }
local function player(mode, plus)
    local p = { hc = mode, plus = plus == true, jobs = {}, items = {}, said = {}, taken = false }
    p.hasJob            = function(self, job) return self.jobs[job] == true end
    p.unlockJob         = function(self, job) self.jobs[job] = true end
    p.getMainLvl        = function() return 30 end
    p.getFreeSlotsCount = function() return 5 end
    p.confirmTrade      = function(self) self.taken = true end
    p.printToPlayer     = function(self, text) self.said[#self.said + 1] = text end
    return p
end

local function hand(row)
    return { id = row.trade[1][1], n = row.trade[1][2], getItemCount = function() return row.trade[1][2] end }
end

local cases = { { 0, false, 'a regular character', true }, { 1, false, 'Iron', true }, { 4, false, 'Randomized', true },
                { 6, true, 'Era+', true }, { 6, false, 'Era', false } }
for _, withModes in ipairs({ true, false }) do
    xi.hardcore = withModes and modes or nil
    for _, c in ipairs(cases) do
        local may = c[4] or not withModes
        for _, row in ipairs(U.JOBS) do
            local p = player(c[1], c[2])
            check(#U.lines(p) == (may and 4 or 0), c[3] .. ': the lines of !af')
            check((U.onTrade(p, nil, hand(row)) == true) == may, c[3] .. ': Guslam and ' .. row.title)
            check(p:hasJob(row.job) == may and p.taken == may, c[3] .. ': becomes a ' .. row.title .. ', and pays only then')
        end
    end
end

xi.hardcore = modes
xi.settings.main.ENABLE_SCH_DNC, xi.settings.main.ENABLE_GEO_RUN = 0, 0
for _, row in ipairs(U.JOBS) do
    local p = player(6, true)
    check(not U.onTrade(p, nil, hand(row)) and not p:hasJob(row.job), 'switch off: no ' .. row.title .. ' for Era+')
end

print(string.format('optional unlock modes: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
