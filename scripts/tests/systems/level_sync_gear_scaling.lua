-----------------------------------
-- Gear above the synced level with map.DISABLE_GEAR_SCALING false (XI: Forever Offline, 2026-12-15, the owner)
-- Stats are scaled to the level, effects (Refresh, additional effects) count in full, and the weapon's own powers
-- (its weapon skill, aftermath, occasional extra damage) give nothing. Everything is back when the limit ends.
-----------------------------------
local ARES     = 14546 -- Ares' Cuirass, level 75: DEF 55, STR 12, VIT 12, ATT 24, Refresh 1
local BRAVURA  = 18294 -- Bravura, level 75: its weapon skill, aftermath, extra damage, an additional effect
local WATCHED  =
{
    'DEF', 'STR', 'VIT', 'ATT', 'REFRESH',
    'ADDS_WEAPONSKILL', 'AFTERMATH', 'EXTRA_DMG_CHANCE', 'OCC_DO_EXTRA_DMG', 'ITEM_ADDEFFECT_TYPE',
}

local function mods(player)
    local out = {}
    for _, name in ipairs(WATCHED) do
        out[name] = player:getMod(xi.mod[name])
    end

    return out
end

local function expectGain(name, before, now, gain)
    local got = now[name] - before[name]
    assert(got == gain, string.format('%s: expected +%d over naked, got +%d', name, gain, got))
end

describe('Level Sync gear scaling', function()
    ---@type CClientEntityPair
    local player

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.KUFTAL_TUNNEL, job = xi.job.WAR, level = 75 })
    end)

    -- its mods with nothing on, at 75 and at 30 (some of a character's own, DEF among them, follow its level)
    local function dress()
        local naked = mods(player)
        player:levelRestriction(30)
        local naked30 = mods(player)
        player:levelRestriction(0)
        player:addItem(BRAVURA)
        player:equipItem(BRAVURA, nil, xi.slot.MAIN)
        player:addItem(ARES)
        player:equipItem(ARES)
        assert(player:getEquipID(xi.slot.MAIN) == BRAVURA, 'Bravura is not worn')
        assert(player:getEquipID(xi.slot.BODY) == ARES, 'the cuirass is not worn')
        return naked, mods(player), naked30
    end

    it('scales stats, keeps effects and drops the weapon powers at level 30', function()
        xi.test.world:setSetting('map.DISABLE_GEAR_SCALING', false)
        local naked, full, naked30 = dress()
        expectGain('STR', naked, full, 12)
        expectGain('REFRESH', naked, full, 1)
        assert(full.ADDS_WEAPONSKILL > 0, 'Bravura gives no weapon skill at level 75')

        player:levelRestriction(30)
        assert(player:getMainLvl() == 30, 'not at level 30')
        assert(player:getEquipID(xi.slot.MAIN) == BRAVURA, 'Bravura came off')
        assert(player:getEquipID(xi.slot.BODY) == ARES, 'the cuirass came off')

        local synced = mods(player)
        expectGain('DEF', naked30, synced, math.floor(math.floor(55 * 3 / 4) * 30 / 75)) -- 16
        expectGain('STR', naked30, synced, math.floor(math.floor(12 / 3) * 30 / 75))     -- 1
        expectGain('VIT', naked30, synced, math.floor(math.floor(12 / 3) * 30 / 75))     -- 1
        expectGain('ATT', naked30, synced, math.floor(math.floor(24 / 3) * 30 / 75))     -- 3
        expectGain('REFRESH', naked30, synced, 1)
        expectGain('ITEM_ADDEFFECT_TYPE', naked30, synced, full.ITEM_ADDEFFECT_TYPE - naked.ITEM_ADDEFFECT_TYPE)
        for _, name in ipairs({ 'ADDS_WEAPONSKILL', 'AFTERMATH', 'EXTRA_DMG_CHANCE', 'OCC_DO_EXTRA_DMG' }) do
            expectGain(name, naked30, synced, 0)
        end

        player:levelRestriction(0)
        assert(player:getMainLvl() == 75, 'not back at level 75')
        local after = mods(player)
        for _, name in ipairs(WATCHED) do
            assert(after[name] == full[name], string.format('%s: %d before the limit, %d after it', name, full[name], after[name]))
        end
    end)

    it('takes the gear off at level 30 with scaling off (the era)', function()
        xi.test.world:setSetting('map.DISABLE_GEAR_SCALING', true)
        local _, _, naked30 = dress()
        player:levelRestriction(30)
        assert(player:getEquipID(xi.slot.MAIN) == 0, 'Bravura stayed on')
        assert(player:getEquipID(xi.slot.BODY) == 0, 'the cuirass stayed on')
        local synced = mods(player)
        for _, name in ipairs(WATCHED) do
            assert(synced[name] == naked30[name], string.format('%s: %d naked, %d with the gear taken off', name, naked30[name], synced[name]))
        end
    end)

    -- (2026-12-15) a party synced to a New squad mate follows its level up. Its body's level is set from its squad row as
    -- squad_recruits.lua putJob does it (setLevel, then the limit laid again), not by the game's level up. A player stands in
    -- for the body here.
    it('follows a sync target whose level was set from its row', function()
        local target = xi.test.world:spawnPlayer({ zone = xi.zone.KUFTAL_TUNNEL, job = xi.job.WAR, level = 20 })
        player.actions:inviteToParty(target)
        target.actions:acceptPartyInvite()
        player.actions:setLevelSync(target)
        assert(player:getMainLvl() == 20, string.format('expected sync to 20, level=%d', player:getMainLvl()))

        local cap = target:levelRestriction()
        target:setLevel(21)
        if cap > 0 then
            target:levelRestriction(cap)
        end

        SquadSyncLevelled(target, target:getName(), 21)
        assert(player:getMainLvl() == 21, string.format('expected the party at 21, level=%d', player:getMainLvl()))
        assert(target:getMainLvl() == 21, string.format('expected the target at 21, level=%d', target:getMainLvl()))

        SquadSyncLevelled(target, target:getName(), 21)
        assert(player:getMainLvl() == 21, 'a second call changed the level')
    end)
end)