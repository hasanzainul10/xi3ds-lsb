if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('Issue 108 - offline special ladder rollover', function()
    it('rebuilds an absent ladder after missing Monday, advances once and accepts further ticks', function()
        local pit = xi.pankration
        local key = '[PitSpecial]Week'
        local time = 2971 * 604800 + pit.LADDER_WEEK_OFFSET + 60
        local original = pit.specialLadder
        local before = GetServerVariable(key)
        SetServerVariable(key, 2971)
        pit.specialLadder = nil
        pit.specialTick(time)
        assert(GetServerVariable(key) == 2972, 'old week never closed')
        local ladder = assert(pit.specialLadder, 'new ladder missing')
        assert(ladder.week == 2971, 'wrong special ladder')
        pit.specialTick(time + 1)
        assert(pit.specialLadder == ladder and GetServerVariable(key) == 2972, 'new week restarted')
        pit.specialLadder = original
        SetServerVariable(key, before or 0)
    end)
end)
