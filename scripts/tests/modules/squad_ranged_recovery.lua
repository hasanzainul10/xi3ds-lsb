-----------------------------------
-- V2 ranged gambits. Drive the native zone clock one logic tick at a time.
-----------------------------------
describe('Squad ranged recovery', function()
    local world = xi.test.world
    local function setup(gun, rabbit)
        world:setSetting('main.RANGED_ATTACK_FREE_PHASE_DELAY', 1200)
        local player = world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.COR, level = 75 })
        player:changesJob(xi.job.RNG)
        player:setsLevel(37)
        assert(player:getSubJob() == xi.job.RNG and player:getSubLvl() == 37)
        player:setUnkillable(true)
        player:setSkillLevel(xi.skill.DAGGER, 1000)
        player:setSkillLevel(xi.skill.MARKSMANSHIP, 2000)
        local function equip(slot, id, count)
            player:addItem(id, count or 1)
            player:equipItem(id, nil, slot)
            assert(player:getEquipID(slot) == id, string.format('could not equip item %d', id))
        end

        equip(xi.slot.MAIN, xi.item.BRONZE_KNIFE)
        equip(xi.slot.RANGED, gun)
        equip(xi.slot.AMMO, xi.item.STEEL_BULLET, 50)
        local mob = player.entities:moveTo(rabbit)
        mob:spawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        world:skipTime(1)
        world:tick()
        mob:updateClaim(player)
        player:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
        player:lookAt(mob:getPos())
        player:setGambitsEnabled(true)
        player:removeAllGambits()
        player:setLocalVar('SQUAD_WS_BYRULES', 1)
        return player, mob
    end

    local function run(gun, rabbit)
        local player, mob = setup(gun, rabbit)
        local starts = {}
        local shots = {}
        local skills = 0
        player:addListener('WEAPONSKILL_USE', 'TEST_NO_WS', function()
            skills = skills + 1
        end)
        player:addListener('RANGE_START', 'TEST_START', function()
            table.insert(starts, world:getSteadyTime())
        end)
        player:addListener('RANGE_STATE_EXIT', 'TEST_RELEASE', function(_, target)
            if target then
                table.insert(shots, world:getSteadyTime())
            end
        end)
        player:addGambit(ai.t.TARGET, { ai.c.ALWAYS, 0 }, { ai.r.RATTACK, ai.s.SPECIFIC, 0 })
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        for _ = 1, 280 do
            world:tick()
            if #starts >= 13 then
                break
            end
        end

        assert(#starts == 13, string.format('only %d shot starts', #starts))
        assert(#shots == 12, string.format('only %d shot releases', #shots))
        assert(skills == 0, 'a weapon skill interrupted the ranged-only test')
        -- The return takes 0.8 s and the free phase 1.2 s. Events are observed
        -- on 400 ms ticks. A fresh 2-3 s gambit wait would miss this window.
        for i = 2, #starts do
            local wait = starts[i] - shots[i - 1]
            assert(wait > 1.5 and wait < 2.6, string.format('gun %d, shot %d, %.3f s from release to next start', gun, i, wait))
        end

        player:setGambitsEnabled(false)
    end

    it('Peacemaker with Steel Bullets', function()
        run(18706, 17186828)
    end)

    it('Martial Gun with Steel Bullets', function()
        run(xi.item.MARTIAL_GUN, 17186829)
    end)

    it('rechecks a higher priority weapon skill before another shot', function()
        local player, mob = setup(18706, 17186830)
        -- The simulation also counts real time. A longer free phase keeps a slow computer
        -- from starting the second shot before the TP below has arrived.
        world:setSetting('main.RANGED_ATTACK_FREE_PHASE_DELAY', 1900)
        local fired, released, skill = 0, false, nil
        player:addListener('RANGE_START', 'TEST_PRIORITY_START', function()
            fired = fired + 1
        end)
        player:addListener('RANGE_STATE_EXIT', 'TEST_PRIORITY_END', function(_, target)
            released = target ~= nil
        end)
        player:addListener('WEAPONSKILL_USE', 'TEST_PRIORITY_WS', function(_, _, action)
            skill = action:getID()
        end)
        player:addGambit(ai.t.SELF, { ai.c.TP_GTE, 3000 }, { ai.r.WS, ai.s.SPECIFIC, xi.weaponskill.HOT_SHOT })
        player:addGambit(ai.t.TARGET, { ai.c.ALWAYS, 0 }, { ai.r.RATTACK, ai.s.SPECIFIC, 0 })
        player:setTP(0)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        for _ = 1, 40 do
            world:tick()
            if released then
                break
            end
        end

        assert(released and fired == 1 and not skill)
        for _ = 1, 4 do
            world:tick()
        end

        assert(fired == 1 and not skill, 'the second shot started before the TP arrived')
        player:setTP(3000)
        for _ = 1, 20 do
            world:tick()
            if skill or fired > 1 then
                break
            end
        end

        assert(fired == 1 and skill == xi.weaponskill.HOT_SHOT, 'weapon skill did not take priority on recovery')
        player:setGambitsEnabled(false)
    end)
end)
