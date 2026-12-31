-----------------------------------
-- The Red Mage checks the selected target's immunity as well as its current status.
-----------------------------------
describe('Squad Red Mage stock enfeebles', function()
    it('uses the Slow and Paralyze immunity bits in the party and alliance sets', function()
        local rules = require('modules/custom/lua/squad_rulesets')
        local stock = require('modules/custom/lua/squad_default_sets')

        for _, sets in ipairs({ stock.sets, stock.alliance }) do
            local expected = { SLOW = xi.immunity.SLOW, PARALYZE = xi.immunity.PARALYZE }
            for _, row in ipairs(sets.RDM.rules) do
                local family = row.action[2]
                if row.action[1] == 'family' and expected[family] then
                    local condition = row.cond2
                    assert(row.on and row.target == 'TARGET' and row.retry == 60)
                    assert(condition and condition[1] == 'NOT_IMMUNE_TO' and not condition.of, family)
                    assert(rules.immunityArg(condition[2]) == expected[family], family)
                    expected[family] = nil
                end
            end

            assert(next(expected) == nil)
        end
    end)
end)
