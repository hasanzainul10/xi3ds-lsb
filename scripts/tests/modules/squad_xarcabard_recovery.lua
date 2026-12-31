-----------------------------------
-- Use the Dynamis timer callbacks and the V2 ownership rule in a private Xarcabard run.
-----------------------------------
describe('Xarcabard mate hourglass recovery', function()
    local function run()
        local area = xi.zone.DYNAMIS_XARCABARD
        local start = 100
        local dyna = {}
        local member = { items = {}, vars = {}, timers = {} }
        local owner = { items = {}, zone = area }
        local party = { held = true, finish = 1200, started = start, member = member, owner = owner }
        local env =
        {
            xi = { dynamis = dyna, item = xi.item, inv = xi.inv, effect = xi.effect, region = xi.region, alliance = {}, v2 = { member = {} } },
            Module = {},
        }
        setmetatable(env, { __index = _G })
        env._G = env

        function env.require()
            return true
        end

        function env.Module:new()
            return self
        end

        function env.Module:addOverride(path, fn)
            local name = path:match('^xi%.dynamis%.(%w+)$')
            if name and dyna[name] then
                local scope = setmetatable({ super = dyna[name] }, { __index = env })
                dyna[name] = setfenv(fn, scope)
            end
        end

        function env.GetSystemTime()
            return 200
        end

        function env.GetServerVariable(key)
            if key == string.format('[DYNA]StartTime_%s', area) then
                return party.started
            end

            if key == string.format('[DYNA]ExpirationTime_%s', area) then
                return party.finish
            end

            return 0
        end

        function env.GetPlayerByID(id)
            if id == 1 then
                return owner
            end
        end

        function env.xi.v2.member.heldBy(entity)
            if entity == member and party.held then
                return 1
            end
        end

        function dyna.isGM()
            return false
        end

        function dyna.debugPrint()
        end

        function member:getID()
            return 2
        end

        function member:getZoneID()
            return area
        end

        function member:getName()
            return 'Member'
        end

        function member:getCurrentRegion()
            return xi.region.DYNAMIS
        end

        function member:timer(ms, callback)
            self.timers[ms] = callback
        end

        function member:getLocalVar(key)
            return self.vars[key] or 0
        end

        function member:setLocalVar(key, value)
            self.vars[key] = value
        end

        member.setCharVar = member.setLocalVar

        function member:disengage()
            self.removed = true
        end

        function member:findItems()
            return self.items
        end

        owner.findItems = member.findItems
        owner.getName = member.getName
        function owner:getZoneID()
            return self.zone
        end

        function owner:addItem(item)
            self.items[#self.items + 1] =
            {
                getExData = function()
                    return item.exdata
                end,
            }
        end

        for _, path in ipairs({
            'scripts/globals/dynamis/ejection.lua',
            'scripts/globals/dynamis/hourglass.lua',
            'modules/custom/lua/alliance_entry.lua',
            'modules/custom/late/dynamis_squad_mates.lua',
        }) do
            setfenv(assert(loadfile(path)), env)()
        end

        function party:warn()
            assert(not dyna.hasHourglass(member, start, area, self.finish))
            assert(member.timers[30000])
            dyna.makeGlass(owner, area, start, self.finish)
        end

        function party:check()
            return dyna.hasHourglass(member, start, area, self.finish)
        end

        party.dyna = dyna
        party.entry = env.xi.alliance.entry
        party.zone = area
        return party
    end

    it('keeps a vouched mate after the owner restores the run glass during grace', function()
        local party = run()
        party:warn()
        for _ = 1, 3 do
            assert(party:check())
        end

        local member = party.member
        member.timers[30000](member)
        assert(not member.removed, 'old timer removed a cleared mate')
        assert(member:getLocalVar('Received_Eject_Warning') == 0)
        assert(#member.items == 0 and #party.owner.items == 1)
    end)

    it('still removes a mate that lost the owner or belongs to another run', function()
        for _, cause in ipairs({ 'owner', 'run', 'expiry', 'ordinary' }) do
            local party = run()
            party:warn()
            if cause == 'owner' then
                party.owner.zone = xi.zone.XARCABARD
            elseif cause == 'run' then
                party.started = 101
            elseif cause == 'expiry' then
                party.finish = 199
            else
                party.held = false
            end

            party.member.timers[30000](party.member)
            assert(party.member.removed, cause)
        end
    end)

    it('retains one replacement on a held member across repeated admissions during grace', function()
        local party = run()
        local member = party.member
        local entry = party.entry
        party:warn()
        party.owner.items = {}
        member.addItem = party.owner.addItem
        function entry.refusal()
            return nil
        end

        function party.dyna.getParticipants()
            return { [member:getID()] = true }
        end

        local current = { zone = party.zone, start = party.started, finish = party.finish, instance = party.zone }
        for _ = 1, 4 do
            assert(not entry.admit(member, xi.zone.XARCABARD, { enteredVar = 'entered' }, current))
            assert(party:check() and #member.items == 1 and member.vars.entered == 1)
        end

        member.timers[30000](member)
        assert(not member.removed, 'the active personal glass was ignored by the grace timer')
        assert(#member.items == 1 and member:getLocalVar('Received_Eject_Warning') == 0)
    end)

    it('rejects old personal glasses when the owner also has no current glass', function()
        local party = run()
        party:warn()
        party.owner.items = {}
        party.member.addItem = party.owner.addItem
        party.dyna.makeGlass(party.member, party.zone, party.started - 1, party.finish)
        party.member.timers[30000](party.member)
        assert(party.member.removed)
    end)

    it('does not revoke current clearance for discarding an obsolete glass', function()
        local party = run()
        party.held = false
        party.dyna.isValidDynamisZone = function(zone) return zone == party.zone end
        local member = party.member
        member.addItem = party.owner.addItem
        party.dyna.makeGlass(member, party.zone, party.started, party.finish)
        for _, old in ipairs({ { party.zone, 99 }, { xi.zone.DYNAMIS_BASTOK, party.started }, { 0, 0 } }) do
            local dropped = { getExData = function() return { zoneId = old[1], startTime = old[2] } end }
            party.dyna.onGlassDrop(member, dropped)
            assert(party:check())
            assert(not member.timers[30000], 'discarding an unrelated glass started an ejection')
        end

        local valid = table.remove(member.items)
        party.dyna.onGlassDrop(member, valid)
        assert(member.timers[30000], 'discarding the last active glass must start the warning')
    end)

    it('invalidates a previous grace timer after re-entry into the same zone', function()
        local party = run()
        local member = party.member
        party:warn()
        local first = member.timers[30000]
        party.dyna.resetEjectState(member)
        party.owner.items = {}
        assert(not party:check())
        local second = member.timers[30000]
        first(member)
        assert(not member.removed, 'old timer shortened the new grace period')
        second(member)
        assert(member.removed, 'current timer did not eject')
    end)

    it('does not consume a stored glass when there is no room in Inventory', function()
        local party = run()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.XARCABARD, level = 75 })
        p:changeContainerSize(xi.inv.MOG_CASE, 30)
        party.dyna.makeGlass(p, party.zone, party.started - 1, party.finish)
        local id = xi.item.PERPETUAL_HOURGLASS
        p.actions:moveItem(xi.inv.INVENTORY, p:findItem(id):getSlotID(), xi.inv.MOG_CASE, 1)
        xi.test.world:tick()
        assert(#p:findItems(id, xi.inv.MOG_CASE) == 1)
        for _ = 1, p:getFreeSlotsCount() do
            assert(p:addItem(xi.item.BRONZE_DAGGER))
        end

        party.dyna.settings = { MIN_LEVEL = 65 }
        function party.dyna.getParticipants()
            return { [p:getID()] = true }
        end

        local current = { zone = party.zone, start = party.started, finish = party.finish, instance = party.zone }
        local why = party.entry.admit(p, xi.zone.XARCABARD, { enteredVar = 'entered' }, current)
        assert(#p:findItems(id, xi.inv.MOG_CASE) == 1, 'out-of-bag glass consumed for an impossible replacement')
        assert(why == 'no room in its bag for the hourglass')
        p.actions:dropItem(xi.inv.INVENTORY, p:getItemInvSlot(xi.item.BRONZE_DAGGER, 1), 1)
        xi.test.world:tick()
        function party.dyna.registerPlayer()
        end

        assert(not party.entry.admit(p, xi.zone.XARCABARD, { enteredVar = 'entered' }, current))
        assert(#p:findItems(id) == 1 and #party.dyna.getMatchingGlasses(p, current.zone, current.start) == 1)
    end)

    it('does not undo a forced removal', function()
        local party = run()
        party.dyna.makeGlass(party.owner, party.zone, party.started, party.finish)
        party.dyna.ejectPlayer(party.member, true)
        party.member.timers[2000](party.member)
        assert(party.member.removed)
    end)

    it('does not create another glass after an old one refuses removal', function()
        local party = run()
        local member = party.member
        local entry = party.entry
        member.addItem = party.owner.addItem
        party.dyna.makeGlass(member, party.zone, 99, party.finish)
        local old = member.items[1]
        function old:getLocationID()
            return xi.inv.INVENTORY
        end

        function old:getSlotID()
            return 1
        end

        function member:delItemAt()
            return false
        end

        function entry.refusal()
            return nil
        end

        function party.dyna.getParticipants()
            return { [member:getID()] = true }
        end

        local current = { zone = party.zone, start = party.started, finish = party.finish, instance = party.zone }
        local why = entry.admit(member, xi.zone.XARCABARD, { enteredVar = 'entered' }, current)
        assert(#member.items == 1 and member.items[1] == old, 'duplicate glass granted')
        assert(why and entry.tidying == nil and not member.vars.entered)
    end)
end)
