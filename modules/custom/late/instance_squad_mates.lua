-----------------------------------
-- New squad mates and bot players in instances: Assault, Nyzul Isle, Salvage, the TOAU mission instances
-- (XI: Forever Offline, 2026-12-15, Discord Soldier3rdclass: "my recruits didn't have assault tags and were unable to
-- enter")
--
-- Before an instance is made, the game checks every party member at the entrance against that instance's own entry
-- rules (scripts/globals/instance.lua checkEntryReqs: Assault orders of this mission, the Nyzul orders, a Remnants
-- permit, the mission step). A mate's body cannot talk to the Assault officer or Nashmeira, so it holds none of them and
-- the whole party was turned away ("a party member does not meet the requirements").
--
-- Here a squad mate's body passes that check when its player is in the same zone and passes the same instance's rules
-- (to register it or to join it). A bot player in a party led by a player passes the same way, for any player of that
-- party who is in the zone and passes. Nothing is given to either (no key item, no orders); one whose player left or does not
-- qualify gets the normal check. Battlefields (BCNMs, ENMs, Limbus) need nothing here: mates enter those
-- through modules/custom/v2/arena.lua, and Dynamis has dynamis_squad_mates.lua.
--
-- How: instance.lua asks GetCachedInstanceScript(zone, name) for the instance's rules each time; only instance.lua
-- calls it. This hands back the same rules with entryRequirements wrapped (everything else is read through from the
-- original). (2026-12-27: an instance is its zone and its name in that zone's instances.yaml now, no longer a number.)
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('instance_squad_mates')

-- the players here who may pass for this member: a squad mate's own player, or for a bot player the players of its party
-- (not in a party led by a bot: its members go their own way and do not follow a guest)
local function vouchers(member)
    local function isBot(person)
        return type(BotIsBot) == 'function' and BotIsBot(person:getID())
    end

    local members = xi.v2 ~= nil and xi.v2.member or nil
    local ownerId = members ~= nil and type(members.heldBy) == 'function' and tonumber(members.heldBy(member)) or 0
    local people  = {}
    if ownerId > 0 then
        people = { GetPlayerByID(ownerId) }
    elseif isBot(member) then
        local leader = member:getPartyLeader()
        people = leader ~= nil and not isBot(leader) and member:getParty() or {}
    end

    local here = {}
    for _, person in pairs(people) do
        if
            person:getID() ~= member:getID() and
            person:getZoneID() == member:getZoneID() and
            not isBot(person)
        then
            here[#here + 1] = person
        end
    end

    return here
end

local function passes(fn, who)
    if type(fn) ~= 'function' then
        return false
    end

    local ok, yes = pcall(fn, who)
    return ok and yes == true
end

local wrapped = {}   -- [original rules table] = the wrapped one (made once per instance script)

m:addOverride('GetCachedInstanceScript', function(zoneId, instanceName)
    local rules = super(zoneId, instanceName)
    if type(rules) ~= 'table' then
        return rules
    end

    local mine = wrapped[rules]
    if mine == nil then
        mine = setmetatable({}, { __index = rules })
        mine.entryRequirements = function(player)
            if passes(rules.entryRequirements, player) then
                return true
            end

            for _, person in ipairs(vouchers(player)) do
                if passes(rules.entryRequirements, person) or passes(rules.registryRequirements, person) then
                    return true
                end
            end

            return false
        end
        wrapped[rules] = mine
    end

    return mine
end)

return m
