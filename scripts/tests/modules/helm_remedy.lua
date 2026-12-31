-----------------------------------
-- HELM remedy (modules/custom/late/helm_remedy.lua): off by default, one extra roll per kill when it is on, the monster's own
-- loot stays, and nothing extra while a Hardcore, Randomized or Era character is in on the kill.
-----------------------------------
describe('Module: helm_remedy', function()
    local player

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.GUSGEN_MINES, job = xi.job.WAR, level = 75 })
    end)

    local function monster(zone)
        for id, group in pairs(xi.helmRemedy.byMob) do
            local mob = math.floor(id / 4096) % 4096 == zone and player.entities:get(id) or nil
            if mob then
                return mob, group
            end
        end
    end

    -- kills it and counts what goes into the pool
    local function kill(mob, times)
        local seen, total = {}, 0
        mob:addListener('TREASUREPOOL', 'HELM_COUNT', function(_, _, itemId)
            seen[itemId] = (seen[itemId] or 0) + 1
            total        = total + 1
        end)

        for _ = 1, times do
            player:delContainerItems(xi.inv.INVENTORY)
            mob:spawn()
            player:claimAndKillMob(mob, { waitForDespawn = true })
        end

        mob:removeListener('HELM_COUNT')

        return seen, total
    end

    -- runs fn with one item only in the monster's group, at a chance in thousandths of a percent
    local function withChance(chance, fn)
        xi.helmRemedy.attach(xi.zone.GUSGEN_MINES)
        local mob, group = monster(xi.zone.GUSGEN_MINES)
        local keep = { total = group.total }
        for i = #group, 1, -1 do
            keep[i], group[i] = group[i], nil
        end

        group[1], group.total = { xi.item.CHUNK_OF_ADAMAN_ORE, chance }, chance
        local ok, err = pcall(fn, mob)
        group[1] = nil
        for i, entry in ipairs(keep) do
            group[i] = entry
        end

        group.total = keep.total
        assert(ok, err)
    end

    it('is off by default and touches no monster then', function()
        assert(xi.settings.main.HELM_REMEDY == 0, 'the default')
        assert(xi.helmRemedy.attached == nil, 'nothing was attached at the start')
    end)

    it('finds its monsters by id and name', function()
        for _, zone in ipairs({ xi.zone.GUSGEN_MINES, xi.zone.PASHHOW_MARSHLANDS, xi.zone.YUHTUNGA_JUNGLE, xi.zone.ULEGUERAND_RANGE, xi.zone.BHAFLAU_THICKETS }) do
            xi.test.world:spawnPlayer({ zone = zone, job = xi.job.WAR, level = 75 })
            local done, skipped = xi.helmRemedy.attach(zone)
            assert(done > 0 and skipped == 0, string.format('zone %d: %d found, %d skipped', zone, done, skipped))
        end
    end)

    it('gives one more item at a sure roll', function()
        withChance(100000, function(mob)
            local seen = kill(mob, 10)
            assert(seen[xi.item.CHUNK_OF_ADAMAN_ORE] == 10, 'extra items: ' .. tostring(seen[xi.item.CHUNK_OF_ADAMAN_ORE]))
        end)
    end)

    it('leaves the monster its own loot', function()
        withChance(0, function(mob)
            local seen, any = kill(mob, 60)
            assert(seen[xi.item.CHUNK_OF_ADAMAN_ORE] == nil, 'nothing extra')
            assert(any > 0, 'its own loot')
        end)
    end)

    it('gives a Hardcore, Randomized or Era character nothing', function()
        withChance(100000, function(mob)
            for _, mode in ipairs({ 1, 2, 3, 4, 6 }) do
                player:setCharVar('[HC]Mode', mode)
                assert(kill(mob, 5)[xi.item.CHUNK_OF_ADAMAN_ORE] == nil, 'mode ' .. mode)
            end

            player:setCharVar('[HC]Mode', 0)
            assert(kill(mob, 5)[xi.item.CHUNK_OF_ADAMAN_ORE] == 5, 'and a normal character again after them')
        end)
    end)

    it('gives nothing while such a character is in the party', function()
        local friend = xi.test.world:spawnPlayer({ zone = xi.zone.GUSGEN_MINES, job = xi.job.WHM, level = 75 })
        player.actions:inviteToParty(friend)
        friend.actions:acceptPartyInvite()
        withChance(100000, function(mob)
            assert(kill(mob, 5)[xi.item.CHUNK_OF_ADAMAN_ORE] == 5, 'two normal characters')
            friend:setCharVar('[HC]Mode', 1)
            assert(kill(mob, 5)[xi.item.CHUNK_OF_ADAMAN_ORE] == nil, 'an Ironman in the party')
            friend:setCharVar('[HC]Mode', 0)
        end)
    end)
end)
