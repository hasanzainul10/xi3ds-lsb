-----------------------------------
-- Exercise the profile and !squad spells locked with real test characters.
-- Only the squad link and the set of shared unlocks are synthetic.
-----------------------------------
describe('Module: squad spell ownership', function()
    local spellKey = 60000
    local spell = xi.magic.spell

    local function profile(job, level)
        local zone = xi.zone.SOUTHERN_SAN_DORIA
        local owner = xi.test.world:spawnPlayer({ job = xi.job.WAR, level = 75, zone = zone })
        local body = xi.test.world:spawnPlayer({ job = job, level = level, zone = zone })
        local context =
        {
            spellKey = spellKey,
            jobNames = { [xi.job.RDM] = 'RDM', [xi.job.NIN] = 'NIN', [xi.job.BLM] = 'BLM' },
        }
        local messages = {}
        function context.say(_, line)
            messages[#messages + 1] = line
        end

        function context.pretty(name)
            return name
        end

        function context.levelsFor(card)
            return card.level, 0, 0
        end

        local env = setmetatable({ xi = { objType = xi.objType, squad = {}, v2 = { member = {} } } }, { __index = _G })
        function env.xi.squad.partyWalk()
            return { owner, body }
        end

        function env.xi.v2.member.cardOf(member)
            if member:getID() == body:getID() then
                return 7, owner:getID()
            end
        end

        local locked = setfenv(assert(loadfile('modules/custom/lua/squad_spells_locked.lua')), env)()
        return body, function(card, shared, command)
            messages = {}
            if command then
                locked(owner, { card }, shared, context)
            else
                locked.sheet(owner, card, card.level, 0, 0, shared, context)
            end

            return table.concat(messages, '\n')
        end
    end

    it('reports a personal RDM spell and a missing scroll until a pending NIN change takes effect', function()
        local body, read = profile(xi.job.RDM, 31)
        local card = { id = 7, mjob = xi.job.NIN, level = 25 }
        local shared = {}
        body:addSpell(spell.GRAVITY)
        assert(body:hasSpell(spell.GRAVITY) and not body:hasSpell(spell.DIA_II))
        local text = read(card, shared)
        assert(text:find('lockedspell|dia_ii|31|RDM', 1, true))
        assert(not text:find('lockedspell|kurayami_ichi', 1, true))
        assert(not text:find('lockedspell|gravity', 1, true))
        assert(text:find('|1|gravity', 1, true))
        local command = read(card, shared, true)
        assert(command:find('dia_ii', 1, true) and not command:find('kurayami_ichi', 1, true))
        shared[spellKey + spell.GRAVITY] = true
        assert(not read(card, shared):find('|1|gravity', 1, true))
        assert(body:hasSpell(spell.GRAVITY) and card.mjob == xi.job.NIN)
    end)

    it('waits for the active Ninja to reach the scroll level before listing Kurayami', function()
        local body, read = profile(xi.job.NIN, 18)
        local card = { id = 7, mjob = xi.job.NIN, level = 25 }
        assert(not read(card, {}):find('lockedspell|kurayami_ichi', 1, true))
        body:setLevel(19)
        assert(read(card, {}):find('lockedspell|kurayami_ichi|19|NIN', 1, true))
        body:addSpell(spell.KURAYAMI_ICHI)
        assert(read(card, {}):find('|1|kurayami_ichi', 1, true))
        assert(not read(card, {}, true):find('kurayami_ichi', 1, true))
    end)

    it('distinguishes personal Aspir on the live BLM from the saved RDM job', function()
        local body, read = profile(xi.job.BLM, 25)
        local card = { id = 7, mjob = xi.job.RDM, level = 31 }
        assert(read(card, {}):find('lockedspell|aspir|25|BLM', 1, true))
        body:addSpell(spell.ASPIR)
        assert(read(card, {}):find('|1|aspir', 1, true))
        assert(not read(card, { [spellKey + spell.ASPIR] = true }):find('|1|aspir', 1, true))
    end)
end)
