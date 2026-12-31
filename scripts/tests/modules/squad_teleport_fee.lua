-----------------------------------
-- A recruit that immediately hands its gil to this player should not collect a round-trip fare.
-----------------------------------
describe('Teleport-Dem by party chat', function()
    local player
    local whm
    local holder
    local shares
    local era
    local accepted
    local dem = xi.magic.spell.TELEPORT_DEM

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTHERN_SAN_DORIA, job = xi.job.WAR, level = 75 })
        whm = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTHERN_SAN_DORIA, job = xi.job.WHM, level = 75 })
        whm:setPos(player:getPos())
        whm:addSpell(dem)
        whm:setMP(whm:getMaxMP())
        player:setGil(2000)
        whm:setGil(100)
        holder = player:getID()
        shares = true
        era = false
        accepted = false
        -- Each case is an independent chat line, even when the runner reuses an ID.
        stub('xi.squad.requestTaken', function()
            return false
        end)
        stub('xi.squad.requestClaim', function(_, spell)
            accepted = spell == dem
        end)
        stub('BotIsBot', function(id)
            return id == whm:getID()
        end)
        stub('xi.bots.lineParty', function()
            return { player, whm }
        end)
        stub('xi.v2.member.heldBy', function()
            return holder
        end)
        stub('xi.v2.member.perk', function(_, name)
            return name == 'noShare' and shares
        end)
        stub('xi.hardcore.mode', function()
            return era and xi.hardcore.ERA or 0
        end)
    end)

    it('does not take and then return a fee from the owner', function()
        xi.bots.partyWords(player, 'tele dem')
        local paid = 2000 - player:getGil()
        assert(whm:getGil() == 100 + paid)
        local returned = xi.recruits.handOver(whm:getID(), whm, player, {}, 100)
        assert(player:getGil() == 2000 and whm:getGil() == 100)
        assert(paid == 0 and not returned, string.format('charged and returned %d gil', paid))
        assert(accepted, 'request was not accepted')
    end)

    it('accepts the owner request with an empty purse', function()
        player:setGil(0)
        xi.bots.partyWords(player, 'dem')
        assert(accepted, 'owner was asked for a fare')
        assert(player:getGil() == 0 and whm:getGil() == 100)
    end)

    for _, kind in ipairs({ 'hired caster', 'another owner', 'gil sharing disabled', 'Era owner' }) do
        it('preserves the fee for ' .. kind, function()
            if kind == 'hired caster' then
                holder = nil
                shares = false
            elseif kind == 'another owner' then
                holder = player:getID() + 100
            elseif kind == 'gil sharing disabled' then
                shares = false
            else
                era = true
            end

            xi.bots.partyWords(player, 'tele dem')
            local fee = 2000 - player:getGil()
            assert(accepted, 'request did not reach the caster')
            assert(fee >= 500 and fee <= 1200 and fee % 100 == 0, string.format('fee %d', fee))
            assert(whm:getGil() == 100 + fee)
        end)
    end
end)
