-----------------------------------
-- A tank choosing a new foe must account for sleep applied outside its duty rules.
-----------------------------------
describe('Automatic Dia on the active fight', function()
    local mobs = {}
    after_each(function()
        for _, mob in ipairs(mobs) do
            mob:delStatusEffect(xi.effect.SLEEP_II)
            mob:delStatusEffect(xi.effect.DIA)
            mob:respawn()
        end
    end)

    it('executes a combat Dia rule against the chosen opponent', function()
        local mage = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WHM, level = 60 })
        local tank = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.PLD, level = 60 })
        mage.actions:inviteToParty(tank)
        tank.actions:acceptPartyInvite()
        xi.test.world:tick()
        tank:setLocalVar('SQUAD_ROLE', 1)
        local awake = mage.entities:moveTo(17186823)
        local add = mage.entities:get(17186843)
        mobs = { awake, add }
        for _, mob in ipairs(mobs) do
            mob:respawn()
        end

        xi.test.world:skipTime(5)
        xi.test.world:tick()
        local x, y, z = awake:getXPos(), awake:getYPos(), awake:getZPos()
        mage.actions:move(x + 6, y, z)
        tank.actions:move(x + 2, y, z)
        add:setPos(x + 4, y, z)
        awake:updateClaim(mage)
        for _, mob in ipairs(mobs) do
            mob:setMobMod(xi.mobMod.NO_MOVE, 1)
            mob:setAutoAttackEnabled(false)
            mob:setUnkillable(true)
            mob:addEnmity(tank, 500, 1000)
        end

        xi.test.world:skipTime(3)
        xi.test.world:tick()
        assert(mage:hasClaim(awake), 'active fight lost claim')
        assert(add:addStatusEffect(xi.effect.SLEEP_II, { power = 1, duration = 60, origin = mage }))
        add:setLocalVar('ALLY_SLEPT', 0)
        local selected = xi.bots.awakeDefense(tank, mage, add, mage:getPos(), 20, nil)
        assert(selected:getID() == awake:getID(), 'a sleeping add was selected')
        mage:addSpell(xi.magic.spell.DIA)
        mage:setMP(mage:getMaxMP())
        mage:lookAt(selected:getPos())
        -- The previous input was movement. A stationary position packet resets
        -- m_lastMoveDistance before the magic state samples it, as BotCast does.
        local pos = mage:getPos()
        mage.actions:move(pos.x, pos.y, pos.z, pos.rot)
        xi.test.world:tick()
        local started, cast, before = nil, nil, mage:getMP()
        local attempts, interrupted = 0, 0
        mage:addListener('MAGIC_INTERRUPTED', 'TEST_DIA_INTERRUPTS', function()
            interrupted = interrupted + 1
        end)
        mage:addListener('MAGIC_START', 'TEST_UNMARKED_START', function(_, target, spell)
            if spell:getID() == xi.magic.spell.DIA then
                started, attempts = target:getID(), attempts + 1
            end
        end)

        mage:addListener('MAGIC_USE', 'TEST_UNMARKED_DIA', function(_, target, spell)
            if spell:getID() == xi.magic.spell.DIA then
                cast = target:getID()
            end
        end)

        mage:setGambitsEnabled(true)
        mage:removeAllGambits()
        mage:engage(selected:getTargID())
        xi.test.world:tick()
        mage:addGambit(ai.t.TARGET, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.DIA })
        for _ = 1, 15 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            if cast then
                break
            end
        end

        local report = mage:getGambitReports()[1] or {}
        mage:setGambitsEnabled(false)
        mage:removeAllGambits()
        assert(cast == awake:getID(), string.format('Dia reason %s, detail %s, start %s, before %d after %d, on target %s, effect %s, attempts %d, interrupts %d, target HP %d',
            tostring(report.reason), tostring(report.detail), tostring(started), before, mage:getMP(), tostring(mage:isEngaged()),
            tostring(awake:hasStatusEffect(xi.effect.DIA)), attempts, interrupted, awake:getHP()))

        assert(started == awake:getID(), string.format('Dia start %s, MP %d -> %d, job %d, range %.2f',
            tostring(started), before, mage:getMP(), mage:getMainJob(), mage:checkDistance(selected)))
        assert(awake:hasStatusEffect(xi.effect.DIA), 'the selected opponent lacks Dia')
        assert(add:hasStatusEffect(xi.effect.SLEEP_II) and not add:hasStatusEffect(xi.effect.DIA))
        mage:removeListener('TEST_DIA_INTERRUPTS')
        mage:removeListener('TEST_UNMARKED_START')
        mage:removeListener('TEST_UNMARKED_DIA')
    end)
end)
