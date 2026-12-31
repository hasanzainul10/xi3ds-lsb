-----------------------------------
-- Requires a disposable world with bot logins enabled.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('Bot equipped linkshells at login', function()
    local id
    after_each(function()
        if id then
            BotLogout(id)
            xi.test.world:tick()
            id = nil
        end
    end)

    it('restores two independent linkpearls from inventory on a fresh login', function()
        xi.test.world:setSetting('main.NEW_CHARACTER_CUTSCENE', 0)
        local area = xi.zone.WEST_RONFAURE
        xi.test.world:spawnPlayer({ zone = area, job = xi.job.WAR, level = 75 })
        local shells = {}
        local names = { 'ProbeRose', 'ProbeGold' }
        for i, name in ipairs(names) do
            shells[i] = BotMakeLinkshell(name, 100 + i)
            assert(shells[i] ~= 0, 'failed to create shell ' .. i)
        end

        assert(shells[1] ~= shells[2])
        id = BotCreate('Pearlprobe', xi.race.HUME_M, 0, xi.job.WAR, xi.nation.BASTOK, area, 5, 0, 10)
        assert(id and id > 0)
        assert(BotLogin(id))
        local bot = assert(GetPlayerByID(id))
        -- The free bot may otherwise re-equip its own randomly joined shell in slot 2.
        -- Keep today's decision at no automatic membership while testing these two pearls.
        bot:setCharVar('[Bot]LS', -1)
        bot:setCharVar('[Bot]LSDay', math.floor(os.time() / 86400))
        for i, name in ipairs(names) do
            assert(bot:addLinkpearl(name, false))
            assert(BotEquipPearl(id, shells[i], i), 'failed to equip pearl ' .. i)
            assert(WornLinkshells(id)['ls' .. i] == shells[i])
        end

        xi.test.world:tick()
        xi.test.world:skipTime(3)
        BotLogout(id)
        xi.test.world:tick()
        xi.test.world:skipTime(11)
        assert(BotLogin(id))
        local reloaded = assert(WornLinkshells(id))
        for i = 1, 2 do
            assert(reloaded['ls' .. i] == shells[i], 'missing worn pearl ' .. i)
        end
    end)
end)
