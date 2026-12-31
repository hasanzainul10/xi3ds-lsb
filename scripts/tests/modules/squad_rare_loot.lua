-----------------------------------
-- (2026-12-21, the owner: "I wear an Emperor Hairpin and want another for a mate; it drops, but as I have one it is lost")
-- With squad bags, a squad mate's body lots on a Rare that every player of the pool already holds, instead of passing
-- (modules/custom/cpp/bots.cpp rareLotFor, behind the "Bots pass all loot" loop). The players pass for it, so it is
-- handed out at once. Here the mate is a second test player that the hook counts as a bot player of the pool.
-----------------------------------
local EMPEROR_HAIRPIN = 12486 -- Rare, not Ex
local HI_POTION       = 4116

describe('Module: a squad mate takes a Rare its player holds', function()
    local owner
    local mate

    before_each(function()
        owner = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        mate  = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        owner.actions:inviteToParty(mate)
        mate.actions:acceptPartyInvite()
        xi.test.world:tick()
    end)

    it('the player holds one: the mate lots and wins it, the player keeps theirs', function()
        assert(owner:addItem(EMPEROR_HAIRPIN), 'the owner has one')
        owner:addTreasure(EMPEROR_HAIRPIN)
        xi.test.world:tick()
        assert(BotsTestRareLot(mate:getID(), 0, { owner:getID() }) == true, 'the mate lotted')
        xi.test.world:tick()
        assert(mate:getItemCount(EMPEROR_HAIRPIN) == 1, 'the mate won it')
        assert(owner:getItemCount(EMPEROR_HAIRPIN) == 1, 'the owner kept its own, no second one')
    end)

    it('the player has none: the mate does not lot, the player can still take it', function()
        owner:addTreasure(EMPEROR_HAIRPIN)
        xi.test.world:tick()
        assert(BotsTestRareLot(mate:getID(), 0, { owner:getID() }) == false, 'no lot')
        assert(mate:getItemCount(EMPEROR_HAIRPIN) == 0 and owner:getItemCount(EMPEROR_HAIRPIN) == 0, 'nobody has it yet')
    end)

    it('the mate holds one already: no lot', function()
        assert(owner:addItem(EMPEROR_HAIRPIN) and mate:addItem(EMPEROR_HAIRPIN), 'both have one')
        owner:addTreasure(EMPEROR_HAIRPIN)
        xi.test.world:tick()
        assert(BotsTestRareLot(mate:getID(), 0, { owner:getID() }) == false, 'no lot')
        assert(mate:getItemCount(EMPEROR_HAIRPIN) == 1, 'still one')
    end)

    it('an item that is not Rare: no lot (the usual pass)', function()
        owner:addTreasure(HI_POTION)
        xi.test.world:tick()
        assert(BotsTestRareLot(mate:getID(), 0, { owner:getID() }) == false, 'no lot')
    end)
end)
