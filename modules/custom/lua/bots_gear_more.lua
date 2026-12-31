-----------------------------------
-- Bot players: gear for the optional jobs (2026-12-27; Dancer 19, Scholar 20, Geomancer 21, Rune Fencer 22).
--
-- The bots' gear tables are generated files that know the era's 18 jobs: bots_gear_data.lua (what a bot buys) and
-- bots_gear_index.lua (every piece, scored per job: what it keeps, wears and lots on). They are left as they are.
-- bots_gear_optional.lua (modules/custom/tools/gen_bots_gear_optional.py) holds the same two things for the four
-- jobs, and this file lays them over the loaded tables, once:
--   bots_gear_data:  four more job lists (DNC, SCH, GEO, RUN). No list of another job changes.
--   bots_gear_index: a score under job id 19-22 in the rows of pieces these jobs can wear. No row is added and no
--                    score of another job changes.
-- Read with require by the files that read those tables (bots_gear.lua, bots_live_keep.lua, bots_live_market.lua),
-- before they use them. Whether a bot may HAVE one of the jobs is bots_jobs.lua's business (J.open, the two launcher
-- switches): with a switch off no bot is on the job, so its lists are never asked for.
-----------------------------------
local M = { merged = false, lists = 0, scores = 0 }

local function merge()
    local okO, more = pcall(require, 'modules/custom/lua/bots_gear_optional')
    if not okO or type(more) ~= 'table' then
        return -- (no file: bots of these jobs find no gear, as before it)
    end

    local okD, data = pcall(require, 'modules/custom/lua/bots_gear_data')
    if okD and type(data) == 'table' and type(more.data) == 'table' then
        for job, lists in pairs(more.data) do
            if data[job] == nil then
                data[job] = lists
                M.lists = M.lists + 1
            end
        end
    end

    local okI, index = pcall(require, 'modules/custom/lua/bots_gear_index')
    if okI and type(index) == 'table' and type(more.index) == 'table' then
        for id, scores in pairs(more.index) do
            local row = index[id]
            if type(row) == 'table' and type(row[6]) == 'table' then
                for job, score in pairs(scores) do
                    if job >= 19 and job <= 22 and row[6][job] == nil then
                        row[6][job] = score
                        M.scores = M.scores + 1
                    end
                end
            end
        end
    end
end

if not M.merged then
    M.merged = true
    local ok, err = pcall(merge)
    if not ok then
        print('[bots] gear for the optional jobs was not laid over the gear tables: ' .. tostring(err))
    end
end

return M
