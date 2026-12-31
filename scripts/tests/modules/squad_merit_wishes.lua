-----------------------------------
-- Apply queued launcher merits a whole wish at a time, within the shared budget.
-----------------------------------
local function fixture()
    local tick = 0
    local cost = 0
    local lines = {}
    local output = { writes = 0 }
    local env = setmetatable({
        xi = { merit = { MAX_HP = 64, WHM_TEST = 512, THF_TEST = 704 }, settings = { map = {} } },
        require = function() end,
        os = { clock = function() return tick end },
        io =
        {
            open = function(path, mode)
                if mode == 'r' and path:find('wishes', 1, true) then
                    local data = table.concat(lines, '\n')
                    return
                    {
                        seek  = function() return #data end,
                        read  = function() return data end,
                        close = function() end,
                    }
                elseif mode == 'w' and path:find('sheet', 1, true) then
                    return
                    {
                        write = function(_, text)
                            output.text = text
                            output.writes = output.writes + 1
                        end,
                        close = function() end,
                    }
                end
            end,
        },
    }, { __index = _G })

    setfenv(assert(loadfile('modules/custom/lua/squad_recruit_merits.lua')), env)()
    local merits = env.xi.recruits.merits
    local function recruit(id)
        local bot = { hpRanks = 15, job = 3, level = 75 }
        function bot:getID() return id end
        function bot:getMainJob() return self.job end
        function bot:getMainLvl() return self.level end
        function bot:getMeritCount() return 0 end
        function bot:getMerit() return 0 end
        function bot:isEngaged() return self.fighting end
        function bot:getMeritUpgrade(merit)
            return { count = merit == 64 and self.hpRanks or 0, max = 15 }
        end

        function bot:raiseMerit(_, down)
            assert(down)
            tick = tick + cost
            self.hpRanks = self.hpRanks - 1
            return self.hpRanks
        end

        function bot:pass(t)
            merits.pass(id, self, {}, { owner = 1, name = 'Mate' }, t, false)
        end

        function bot:queue(count)
            lines[#lines + 1] = string.format('%d|%d|1|64|-%d', 200000 + #lines, id, count)
        end

        bot:pass(100)
        return bot
    end

    return merits, recruit(901), recruit(902), function(seconds) cost = seconds end, output
end

describe('Queued recruit merit wishes', function()
    it('refreshes job groups on the next pass without rewriting an unchanged sheet', function()
        local _, a, b, _, output = fixture()
        local before = output.writes
        assert(output.text:find('M|901|512|8|WHM_TEST|', 1, true))
        a.job = 6
        a:pass(105)
        assert(output.writes == before + 1, 'stale job within the usual 30-second refresh interval')
        assert(output.text:find('R|901|1|Mate|6|75|', 1, true))
        assert(output.text:find('M|901|704|11|THF_TEST|', 1, true))
        assert(not output.text:find('M|901|512|8|WHM_TEST|', 1, true))
        assert(output.text:find('M|902|512|8|WHM_TEST|', 1, true))
        a:pass(110)
        b:pass(110)
        assert(output.writes == before + 1, 'unchanged recruits must stay cached')
    end)

    it('refreshes a level change without replaying an earlier wish', function()
        local _, a, _, _, output = fixture()
        a:queue(1)
        a:pass(101)
        assert(a.hpRanks == 14)
        a.level = 52
        a:pass(106)
        assert(output.text:find('R|901|1|Mate|3|52|', 1, true))
        assert(a.hpRanks == 14 and output.text:find('D|200000|901|64|ok|14|101', 1, true))
    end)

    it('defers a whole wish across recruits and does not replay it', function()
        local merits, a, b = fixture()
        a:queue(8)
        b:queue(9)
        a:pass(101)
        b:pass(101)
        assert(a.hpRanks == 7 and b.hpRanks == 15)
        assert(merits.busy(902))
        b:pass(102)
        b:pass(103)
        assert(b.hpRanks == 6 and not merits.busy(902))
    end)

    it('stops after a slow wish and keeps the fight check', function()
        local merits, a, _, setCost = fixture()
        setCost(0.20)
        a:queue(1)
        a:queue(2)
        a:pass(101)
        assert(a.hpRanks == 14 and merits.busy(901))
        a.fighting = true
        a:pass(102)
        assert(a.hpRanks == 14 and not merits.busy(901))
        a.fighting = false
        a:pass(103)
        assert(a.hpRanks == 12 and not merits.busy(901))
    end)
end)
