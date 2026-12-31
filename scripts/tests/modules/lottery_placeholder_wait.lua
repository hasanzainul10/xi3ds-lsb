-----------------------------------
-- XI: Forever Offline (2026-12-24, Blastinrails: "nm phs in dungeon areas only repop when i reload the world")
-- "Monster respawn wait" (main.MOB_RESPAWN_RATE) also sets how long a lottery slot waits after its NM is killed:
-- what comes back then is the placeholder, a regular monster. Before, that one wait stayed at the era length
-- (5 minutes outdoors, 10 to 16 in a dungeon) while every other monster followed the setting.
-- Covers: src/map/spawn_handler.cpp (SpawnHandler::registerForRespawn, isLotteryNotorious)
--
-- The Golden Bat shares a spawn slot with a Giant Bat in Valkurm Dunes: both wait 300 seconds, and the Golden Bat
-- sits out the roll for an hour after a kill. custom/lua/claim_shield.lua keeps it unkillable for 5 seconds after it
-- spawns.
-----------------------------------
local function waitOutClaimShield(mob)
    xi.test.world:skipTime(5)
    xi.test.world:tickEntity(mob)
end

local function killAndRespawn(player, mob, respawnSeconds)
    player:claimAndKillMob(mob)
    xi.test.world:skipTime(respawnSeconds)
    xi.test.world:tick(xi.tick.SPAWN)
end

-- A despawn the mob survives.
local function leaveAlive(mob)
    DespawnMob(mob:getID())
    for _ = 1, 3 do
        xi.test.world:skipTime(5)
        xi.test.world:tickEntity(mob)
    end
end

describe('Lottery placeholder wait', function()
    ---@type CClientEntityPair
    local player
    ---@type CTestEntity
    local bat
    ---@type CTestEntity
    local batPh

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.VALKURM_DUNES })
        local ID = zones[xi.zone.VALKURM_DUNES]
        bat   = player.entities:get(ID.mob.GOLDEN_BAT)
        batPh = player.entities:get(ID.mob.GOLDEN_BAT - 2)

        xi.test.world:setSlotChance(bat, 100)

        -- every case starts with the placeholder up, the NM off cooldown and no roll left over
        xi.test.world:skipTime(3600)
        xi.test.world:tick(xi.tick.SPAWN)
        if bat:isSpawned() then
            leaveAlive(bat)
        end

        if not batPh:isSpawned() then
            SpawnMob(batPh:getID())
        end

        killAndRespawn(player, batPh, 305)
        bat.assert:isSpawned()
        waitOutClaimShield(bat)
    end)

    -- Leaves the Golden Bat up and off cooldown, as the other spawn tests expect to find it.
    local function bringTheBatBack()
        xi.test.world:skipTime(3600)
        killAndRespawn(player, batPh, 305)
        bat.assert:isSpawned()
        waitOutClaimShield(bat)
    end

    it('keeps the era wait after the NM is killed at the default setting', function()
        player:claimAndKillMob(bat)
        xi.test.world:skipTime(65)
        xi.test.world:tick(xi.tick.SPAWN)
        batPh.assert.no:isSpawned()

        xi.test.world:skipTime(240)
        xi.test.world:tick(xi.tick.SPAWN)
        batPh.assert:isSpawned()
        bat.assert.no:isSpawned()

        bringTheBatBack()
    end)

    it('brings the placeholder back on the shorter wait after the NM is killed', function()
        -- the Golden Bat's 300 seconds at 0.2 are 60
        xi.test.world:setSetting('main.MOB_RESPAWN_RATE', 0.2)

        player:claimAndKillMob(bat)
        xi.test.world:skipTime(20)
        xi.test.world:tick(xi.tick.SPAWN)
        batPh.assert.no:isSpawned()

        xi.test.world:skipTime(45)
        xi.test.world:tick(xi.tick.SPAWN)
        batPh.assert:isSpawned()
        bat.assert.no:isSpawned()

        bringTheBatBack()
    end)

    it('never goes under 30 seconds', function()
        -- 300 seconds at 0.05 would be 15
        xi.test.world:setSetting('main.MOB_RESPAWN_RATE', 0.05)

        player:claimAndKillMob(bat)
        xi.test.world:tick(xi.tick.SPAWN)
        batPh.assert.no:isSpawned()

        xi.test.world:skipTime(35)
        xi.test.world:tick(xi.tick.SPAWN)
        batPh.assert:isSpawned()

        bringTheBatBack()
    end)
end)
