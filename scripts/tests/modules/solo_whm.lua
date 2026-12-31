-----------------------------------
-- A solo hunter uses itself as leader. Check the controller flag and
-- rule cache without replacing global bot bindings or touching a roster.
-----------------------------------
describe('Module: solo White Mage attacks', function()
    local function fixture()
        local bot = { size = 1, choice = 0, job = xi.job.WHM, isBot = true }
        local pick = { num = 0, hash = 0, kind = 'stock' }
        local rules = { memberRules = {} }
        local env = setmetatable({ xi = { job = xi.job, squad = {}, v2 = { member = {} } } }, { __index = _G })
        env._G = env

        function bot:getID()
            return 21000001
        end

        function bot:getMainJob()
            return self.job
        end

        function bot:getPartySize()
            return self.size
        end

        function bot:getCharVar(key)
            if key:find('^SQUAD_AUTOATK_') then
                return self.choice
            end

            return 0
        end

        function bot:getLocalVar()
            return 0
        end

        function env.BotIsBot()
            return bot.isBot
        end

        function env.BotAutoAttack(id, on)
            assert(id == bot:getID())
            bot.swing = on
        end

        function env.xi.squad.plansOn()
            return true
        end

        function env.xi.squad.settingNow(_, _, key)
            if key == 'autoattack' then
                return bot.order
            end
        end

        function env.xi.v2.member.heldBy()
            return bot.owner
        end

        function rules.choice()
            return pick
        end

        function rules.varName()
            return 'TEST_RULE_SET'
        end

        function env.require(name)
            if name == 'modules/custom/lua/squad_rulesets' then
                return rules
            end

            assert(name == 'modules/custom/v2/member')
            return env.xi.v2.member
        end

        local gm = setfenv(assert(loadfile('modules/custom/lua/gambits_member.lua')), env)()
        return gm, bot, pick, rules
    end

    it('enables the default solo hunter and rebuilds when the bot leads a party', function()
        local gm, bot = fixture()
        local solo = gm.settingsKey(bot, bot)
        gm.autoAttack(bot, bot, false)
        assert(bot.swing == true, 'solo WHM must swing')
        bot.size = 2
        assert(gm.settingsKey(bot, bot) ~= solo, 'the old solo flag must not survive forming a party')
        gm.autoAttack(bot, bot, false)
        assert(bot.swing == false, 'party WHM must stay back')
        bot.size = 0
        assert(gm.settingsKey(bot, bot) == solo)
        gm.autoAttack(bot, bot, false)
        assert(bot.swing == true, 'resume when alone again')
    end)

    it('preserves selected attacks, orders, rules, ownership and player controls', function()
        local gm, bot, pick, rules = fixture()
        for choice, enabled in ipairs({ true, false, true, false, false }) do
            bot.choice = choice
            gm.autoAttack(bot, bot, false)
            assert(bot.swing == enabled, string.format('attack choice %d', choice))
        end

        bot.choice = 0
        bot.order = 5
        gm.autoAttack(bot, bot, false)
        assert(bot.swing == false, 'hold Off')
        bot.order = nil
        pick.num = 7
        gm.autoAttack(bot, bot, false)
        assert(bot.swing == false, 'custom rule set')
        pick.num = 0
        pick.plan = true
        gm.autoAttack(bot, bot, false)
        assert(bot.swing == false, 'plan rule set')
        pick.plan = nil
        rules.memberRules[bot:getID()] = { { action = { 'ranged' } } }
        gm.autoAttack(bot, bot, false)
        assert(bot.swing == false, 'ranged rule')
        rules.memberRules[bot:getID()] = nil
        bot.owner = 5
        gm.autoAttack(bot, bot, false)
        assert(bot.swing == false, 'owned body')
        bot.owner = nil
        bot.isBot = false
        bot.swing = nil
        gm.autoAttack(bot, bot, false)
        assert(bot.swing == nil, 'real player')
    end)
end)
