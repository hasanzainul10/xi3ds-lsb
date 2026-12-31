-----------------------------------
-- A squad mate's body ("Gil and drops") passes on every drop. Its passes are not told in the log, a player's are, and the
-- drop still goes to whoever did not pass (src/map/treasure_pool.cpp, passItem).
-----------------------------------
local ffi    = require('ffi')
local reader = require('scripts/tests/helpers/packet_reader')

local PASSED      = 0xFFFF
local HI_POTION   = 4116
local LOT         = 0x041
local ABSENCE     = 0x042
local SOLUTION    = 0x0D3

describe('Module: squad mates pass without a line in the log', function()
    local owner
    local mate

    local function send(player, opcode, slot)
        local packet = ffi.new('uint8_t[8]')
        packet[4] = slot
        player.packets:send(opcode, packet, ffi.sizeof(packet))
        xi.test.world:tick()
    end

    -- how many "passed" lines about `who` the player got
    local function passesSeen(player, who)
        local n = 0
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == SOLUTION and reader.readU32(packet.data, 0x08) == who:getID() and reader.readU16(packet.data, 0x12) == PASSED then
                n = n + 1
            end
        end

        return n
    end

    before_each(function()
        owner = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        mate  = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        owner.actions:inviteToParty(mate)
        mate.actions:acceptPartyInvite()
        xi.test.world:tick()
    end)

    after_each(function()
        V2BodyNoShare(mate:getID(), false)
    end)

    it('a player\'s pass is told', function()
        owner:addTreasure(HI_POTION)
        owner.packets:clear()
        send(mate, ABSENCE, 0)
        assert(passesSeen(owner, mate) == 1, 'lines: ' .. passesSeen(owner, mate))
    end)

    it('a squad mate\'s pass is not, and the drop goes to the owner', function()
        V2BodyNoShare(mate:getID(), true)
        owner:addTreasure(HI_POTION)
        owner.packets:clear()
        send(mate, ABSENCE, 0)
        assert(passesSeen(owner, mate) == 0, 'lines: ' .. passesSeen(owner, mate))
        send(owner, LOT, 0)
        xi.test.world:skipTime(5)
        xi.test.world:tick()
        assert(owner:getItemCount(HI_POTION) == 1 and mate:getItemCount(HI_POTION) == 0, 'the owner has it')
    end)

    it('a lot it takes back is told', function()
        owner:addTreasure(HI_POTION)
        send(mate, LOT, 0)
        V2BodyNoShare(mate:getID(), true)
        owner.packets:clear()
        send(mate, ABSENCE, 0)
        assert(passesSeen(owner, mate) == 1, 'lines: ' .. passesSeen(owner, mate))
    end)
end)
