-----------------------------------
-- Optional jobs (2026-12-26): Guslam makes a player a Dancer, Scholar, Geomancer or Rune Fencer for a trade.
-- modules/custom/late/optional_jobs_unlock.lua has the jobs, what he asks, and his words. No quest log entry.
-----------------------------------
local quest = HiddenQuest:new('OptionalJobsUnlock')

quest.sections =
{
    {
        check = function(player, questVars, vars)
            -- (a job still to become, or a Dancer's piece to change for the other cut: optional_jobs_unlock.lua)
            return type(rawget(xi, 'optionalUnlock')) == 'table' and xi.optionalUnlock.busy(player)
        end,

        [xi.zone.UPPER_JEUNO] =
        {
            ['Guslam'] =
            {
                onTrade = function(player, npc, trade)
                    if xi.optionalUnlock.onTrade(player, npc, trade) then
                        return quest:noAction()
                    end
                end,
            },
        },
    },
}

return quest