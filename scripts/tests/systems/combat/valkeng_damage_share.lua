describe('Talacca Cove Valkeng', function()
    it('changes frames on time without damage and still adapts after a hit', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.TALACCA_COVE })
        local fight  = xi.zones.Talacca_Cove.mobs.Valkeng.onMobFight
        local vars   = {}
        local mods   = {}
        local model  = 1977
        local share
        local change
        local function ignore()
        end

        -- Capture shares before the integer conversion in the server's setMod binding.
        local mob =
        {
            getCurrentAction       = function() return xi.action.category.NONE end,
            isPC                   = function() return false end,
            actionQueueEmpty       = function() return true end,
            hasStatusEffect        = function() return false end,
            isAlive                = function() return true end,
            getModelId             = function() return model end,
            setModelId             = function(_, id) model = id end,
            getLocalVar            = function(_, k) return vars[k] or 0 end,
            setLocalVar            = function(_, k, v) vars[k] = v end,
            getMod                 = function(_, k) return mods[k] or 0 end,
            setMod                 = function(_, k, v) mods[k] = v end,
            showText               = function(_, _, _, v) share = v end,
            timer                  = function(_, delay, callback)
                assert(delay == 3300, 'frame delay changed')
                change = callback
            end,
            setMobAbilityEnabled   = ignore,
            setMagicCastingEnabled = ignore,
            setDelay               = ignore,
            setMobMod              = ignore,
            useMobAbility          = ignore,
        }

        fight(mob, player)
        assert(share == 0, 'no damage should show a zero share')
        assert(mods[xi.mod.UDMGPHYS] == 0 and mods[xi.mod.UDMGRANGE] == 0 and mods[xi.mod.UDMGMAGIC] == 0, 'unexpected mitigation')
        assert(change and vars.nextManeuverTime == GetSystemTime() + 50, 'frame change not scheduled')
        change(mob)
        assert(model == 1983, 'the first tied check should choose Valoredge')

        vars.meleeDamage      = 1
        vars.nextManeuverTime = 0
        fight(mob, player)
        assert(share == 100 and mods[xi.mod.UDMGPHYS] == -9000, 'a melee hit should give the normal reduction')
        assert(vars.maneuvers == 1 and vars.nextManeuverTime == GetSystemTime() + 25, 'expected the next maneuver')
    end)
end)
