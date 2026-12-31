-----------------------------------
-- Squad Profile uses the effective merit bonus, independent of gear and training.
-----------------------------------
describe('Squad profile skill caps', function()
    local function paladin()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.PLD, level = 75 })
        for rank = 1, 8 do
            p:setMerits(20)
            assert(p:raiseMerit(xi.merit.SWORD_SKILL) == rank, 'could not train Sword rank ' .. rank)
        end

        assert(p:getMerit(xi.merit.SWORD_SKILL) == 16)
        return p
    end

    it('shows the eight earned ranks on both sides of a capped Sword', function()
        local p = paladin()
        local cap = p:getMaxSkillLevel(75, xi.job.PLD, xi.skill.SWORD)
        assert(cap == 276)
        p:setSkillLevel(xi.skill.SWORD, cap * 10)
        local value = p:getSkillLevel(xi.skill.SWORD)
        assert(value == 292)
        assert(xi.squad.profileSkill(p, xi.skill.SWORD, value, cap) == '3.292.292.16')
    end)

    it('keeps untrained points visible and gear out of the target', function()
        local p = paladin()
        p:addMod(xi.mod.SWORD, 5)
        p:setSkillLevel(xi.skill.SWORD, 2600)
        local value = p:getSkillLevel(xi.skill.SWORD)
        assert(value == 281)
        assert(xi.squad.profileSkill(p, xi.skill.SWORD, value, 276) == '3.281.292.16')
        assert(xi.squad.profileSkill(p, xi.skill.DAGGER, 120, 160) == '2.120.160')
        assert(xi.squad.profileSkill(p, xi.skill.SWORD, 16, 0) == '3.16.0')
        p:raiseMerit(xi.merit.SWORD_SKILL, true)
        assert(xi.squad.profileSkill(p, xi.skill.SWORD, p:getSkillLevel(xi.skill.SWORD), 276) == '3.279.290.14')
    end)

    it('leaves away and Classic mates alone', function()
        local trust = { getObjType = function() return xi.objType.TRUST end }
        assert(xi.squad.profileSkill(nil, xi.skill.SWORD, 276, 276) == '3.276.276')
        assert(xi.squad.profileSkill(trust, xi.skill.SWORD, 280, 276) == '3.280.276')
    end)

    it('uses the effective merit value for defense and magic', function()
        local bonuses =
        {
            [xi.merit.GUARDING_SKILL]      = 2,
            [xi.merit.PARRYING_SKILL]      = 4,
            [xi.merit.HEALING_MAGIC_SKILL] = 6,
        }
        local mate =
        {
            getObjType = function() return xi.objType.PC end,
            getMerit = function(_, id) return bonuses[id] or 0 end,
        }

        assert(xi.squad.profileSkill(mate, xi.skill.GUARD, 10, 20) == '28.10.22.2')
        assert(xi.squad.profileSkill(mate, xi.skill.PARRY, 10, 20) == '31.10.24.4')
        assert(xi.squad.profileSkill(mate, xi.skill.HEALING_MAGIC, 10, 20) == '33.10.26.6')
    end)
end)
