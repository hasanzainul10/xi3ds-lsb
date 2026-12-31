-----------------------------------
-- Only New mates returning on the same login share an order. Keep other players and calls in place.
-----------------------------------
describe('Module: squad login order', function()
    it('orders each player separately and leaves all other entries in place', function()
        local state, active, original = {}, {}, {}
        for id = 1, 8 do
            state[id] = { owner = 1, mate = id, out = 1 }
        end

        -- Use the original visit order, whatever the Lua table layout.
        for id in pairs(state) do
            original[#original + 1] = id
        end

        state[original[2]].owner = 2
        state[original[7]].owner = 2
        state[original[3]].mate = 0
        state[original[4]].out = 0
        state[original[5]].off = 1
        for pos, id in ipairs(original) do
            if pos ~= 6 then
                active[id] = { loginRank = 9 - pos }
            end
        end

        local ordered = xi.recruits.passIds(state, active)
        assert(#ordered == #original)
        for pos, old in ipairs({ 8, 7, 3, 4, 5, 6, 2, 1 }) do
            assert(ordered[pos] == original[old], string.format('unexpected member in position %d', pos))
        end
        assert(table.concat(xi.recruits.passIds(state, {}), ',') == table.concat(original, ','))
    end)
end)
