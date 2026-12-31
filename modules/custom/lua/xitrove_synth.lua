-----------------------------------
-- XITrove: crafting straight out of storage (XI: Forever Offline, 2026-12-19; wildthing: "a crafting interface in the
-- trove that knows every recipe you can craft right now with what it holds").
--
-- The requests behind the XITrove window's Recipes button (modules/custom/lua/xitrove.lua hands them here). The C++ module
-- (xitrove.cpp, "Crafting straight out of storage") knows the recipes and moves the things in one transaction. This file
-- decides whether the character may craft the recipe, rolls the outcome and raises the skill.
--
--   rec                           rec|rate|hq|modern 0/1|skill cap|content tags on|seconds a craft|seconds until the next may be made
--                                 rsk|8 skills (tenths)|8 ranks
--                                 rgr|8 skill bonuses of gear|craft rings (8 digits 0/1)|8 skill-up bonuses|desynthesis success bonus
--   rec 2                         the same, then (2026-12-28)
--                                 rbo|success|HQ rate (512ths)|skill-up chance|less loss: all|8 elements|8 crafts
--   have <scope> <after item>     hv|<item>,<in craft storage>,<in the trove>|...   (base 36; several lines), then
--                                 hp|rows|rev|more 0/1   (items in rising order; more: ask again after the last one)
--   synth <scope> <reqid> <recipe> <0/1: the result into storage>
--                                 syn|reqid|recipe|fail, nq, hq1, hq2 or hq3|item|qty|c, t, i or -|rev|replay 0/1|seconds until the next
--                                 syl|<item lost in a break>|...          (only when something was lost)
--                                 syu|<c, t or i><item>x<qty>|...         (what was used up and from where; not for a replay)
--                                 syk|<craft>:<tenths>|...                (the skill-ups; a minus: the specialization rule)
--                                 rsk|...                                 (the skills now)
-- Refusals besides a withdrawal's: norecipe, content, key, skill, dead, wait, materials, rare, full, invfull, stack.
--
-- * The numbers are the game's own, as Craftzilla uses them (craftzilla_rules.lua, Hurami's: read here, never changed; the
--   character's skill with crafting gear, rings, guild support and food). Desynthesis is not in that file: its
--   numbers below are the server's (src/map/utils/synthutils.cpp, calculateDesynthResult and doSynthSkillUp).
-- * One craft every 30 seconds a character, SHARED with Craftzilla (the same '[CZ]next'): the two together are no faster.
-- * The same request sent again makes nothing twice: the C++ module answers with what it did the first time.
-----------------------------------
local M = {}

M.COOLDOWN = 29          -- (craftzilla.lua COOLDOWN: the window's 30 seconds, less one for the way here)
M.NEXT_VAR = '[CZ]next'  -- (craftzilla.lua NEXT_VAR)
M.HAVE_LINES = 40        -- "hv" lines in one answer (the addon accepts 64 lines)
M.SKILL0   = 49          -- xi.skill.WOODWORKING; the eight crafts follow it
M.TAGS     = { 'ROTZ', 'COP', 'TOAU', 'WOTG', 'ABYSSEA', 'SOA', 'ROV', 'TVR' } -- (the add-on's recipes.lua numbers them the same way)
M.MOD_DESYNTH = xi and xi.mod and xi.mod.SYNTH_SUCCESS_RATE_DESYNTHESIS or 0

local OUTCOME = { fail = 0, nq = 1, hq1 = 2, hq2 = 3, hq3 = 4 }
local floor, min, max = math.floor, math.min, math.max

local function rules()
    local ok, R = pcall(require, 'modules/custom/lua/craftzilla_rules')
    local CZ = type(xi) == 'table' and xi.craftzilla or nil
    if not ok or type(R) ~= 'table' or type(CZ) ~= 'table' or type(CZ.worldOf) ~= 'function' or type(CZ.skillsOf) ~= 'function'
        or type(rawget(_G, 'XiTroveSynth')) ~= 'function' then
        return nil
    end

    return R, CZ
end
M.rules = rules

-- the C++ module's recipe in the shape craftzilla_rules.lua reads
local function rowOf(r)
    local levels = {}
    for c = 1, 8 do
        if (r.levels[c] or 0) > 0 then
            levels[#levels + 1] = { c - 1, r.levels[c] }
        end
    end

    local parts = {}
    for i, id in ipairs(r.ingredients) do
        parts[i] = id
    end

    return { r.id, r.keyItem, levels, r.crystal, parts, { r.results[1], r.results[2], r.results[3], r.results[4] },
        { r.counts[1], r.counts[2], r.counts[3], r.counts[4] }, 0 }
end

-- ---------------------------------------------------------------------------------------------------------------
-- Desynthesis
-- ---------------------------------------------------------------------------------------------------------------
function M.desynthRate(diff)
    if diff >= 8 then
        return 10 - 10 * (diff - 7) / 3
    elseif diff >= 1 then
        return 40 - 5 * (diff - 1)
    end

    return 40
end

function M.desynthHq(world, extra)
    return min((60 + 100 * (extra or 0) / 512) * world.hq, 80)
end

function M.rollDesynth(R, recipe, s, world, bonus, rng)
    local canHq = true
    for _, e in ipairs(recipe[3]) do
        local rate = M.desynthRate(R.difficulty(e[2], R.skillFor(s, e[1]))) + (bonus or 0)
        if s.ring and s.ring[e[1]] then
            rate, canHq = rate + 1, false
        end

        if rng() * 100 > rate then
            return 'fail', e[1]
        end
    end

    if not canHq or rng() * 100 > M.desynthHq(world, s.hq) then
        return 'nq'
    end

    if rng() * 100 < 50 then
        return rng() * 100 < 100 / 3 and 'hq3' or 'hq2'
    end

    return 'hq1'
end

-- a desynthesis raises a skill at a flat 5% (times the world's rate and a skill ring), broken or not. Everything else is
-- the rule of any synthesis, so craftzilla_rules.lua does it: `first` answers its chance roll, the rest are its own rolls.
function M.desynthSkillUps(R, recipe, s, world, outcome, rng)
    local out = {}
    for _, e in ipairs(recipe[3]) do
        local c, level = e[1], e[2]
        local chance = (0.05 + (s.gain or 0) / 100) * world.rate * (100 + ((s.up and s.up[c]) or 0)) / 100
        local first, happens = true, rng() < chance
        local ups = R.rollSkillUps({ recipe[1], 0, { { c, level } } }, s, world, outcome, function()
            if first then
                first = false
                return happens and -math.huge or math.huge -- (below every chance, or above every one)
            end

            return rng()
        end)

        for _, up in ipairs(ups) do
            out[#out + 1] = up
        end
    end

    return out
end

-- ---------------------------------------------------------------------------------------------------------------
-- Requests
-- ---------------------------------------------------------------------------------------------------------------
local function join(t, from, to, fn)
    local out = {}
    for i = from, to do
        out[#out + 1] = tostring(fn and fn(t[i]) or t[i] or 0)
    end

    return table.concat(out, ',')
end

local function truthy(v)
    return v == true or (type(v) == 'number' and v ~= 0)
end

local function waitOf(player)
    return max(0, player:getLocalVar(M.NEXT_VAR) - os.time())
end

local function addSkills(answer, s)
    answer.add('rsk', join(s.skill, 0, 7), join(s.rank, 0, 7))
end

local function desynthBonus(player)
    return M.MOD_DESYNTH ~= 0 and tonumber(player:getMod(M.MOD_DESYNTH)) or 0
end

-- (`h`: xitrove.lua's helpers: call, number, reqid, scopeWord, scopeOf, b36, REPLY_MAX)
function M.rec(player, w, answer, h)
    local R, CZ = rules()
    if (#w ~= 3 and not (#w == 4 and w[4] == '2')) or R == nil then
        return answer.add('err', 'badreq', '-')
    end

    if h.call(answer, 'XiTroveCraft', player) == nil then
        return
    end

    local world, s = CZ.worldOf(player), CZ.skillsOf(player)
    local main, tags = xi.settings and xi.settings.main or {}, '0'
    for i, tag in ipairs(M.TAGS) do
        if truthy(main['ENABLE_' .. tag]) or not truthy(main.RESTRICT_CONTENT) then
            tags = tags .. i
        end
    end

    answer.add('rec', string.format('%.6g', world.rate), string.format('%.6g', world.hq), world.modern and 1 or 0, world.cap, tags, R.CRAFT_SECONDS, waitOf(player))
    addSkills(answer, s)
    answer.add('rgr', join(s.bonus, 0, 7), (string.gsub(join(s.ring, 0, 7, function(v) return v and 1 or 0 end), ',', '')), join(s.up, 0, 7), desynthBonus(player))
    if #w == 4 then
        local loss = s.loss or { element = {}, craft = {} }
        answer.add('rbo', s.success or 0, s.hq or 0, s.gain or 0, loss.all or 0, join(loss.element, 0, 7), join(loss.craft, 0, 7))
    end
end

function M.have(player, w, answer, h)
    local scope, after = h.scopeWord(w[4]), h.number(w[5], 0, 65535)
    if #w ~= 5 or scope == nil or after == nil or rules() == nil then
        return answer.add('err', 'badreq', '-')
    end

    local r = h.call(answer, 'XiTroveStock', player)
    if r == nil then
        return
    elseif scope ~= h.scopeOf(player) then
        return answer.add('err', 'epoch', '-')
    end

    local room = h.REPLY_MAX - (#'XT1' + 1 + #answer.tag + 1 + 3 + 1 + 2)
    local line, used, n, lines, more = {}, 0, 0, 0, 0
    for _, row in ipairs(r.rows or {}) do
        if row.itemId > after then
            local text = h.b36(row.itemId) .. ',' .. h.b36(row.craft) .. ',' .. h.b36(row.trove)
            if used + 1 + #text > room and #line > 0 then
                answer.add('hv', (unpack or table.unpack)(line))
                line, used, lines = {}, 0, lines + 1
                if lines >= M.HAVE_LINES then
                    more = 1
                    break
                end
            end

            line[#line + 1], used, n = text, used + 1 + #text, n + 1
        end
    end

    if #line > 0 then
        answer.add('hv', (unpack or table.unpack)(line))
    end

    answer.add('hp', n, r.rev or 0, more)
end

function M.synth(player, w, answer, h, rng)
    local R, CZ = rules()
    local scope, id, recipeId, put = h.scopeWord(w[4]), h.reqid(w[5]), h.number(w[6], 1, 16777215), h.number(w[7], 0, 1)
    if #w ~= 7 or scope == nil or id == nil or recipeId == nil or put == nil or R == nil then
        return answer.add('err', 'badreq', '-')
    end

    -- sent again? Then it is only answered: no rule is asked (the wait it started itself would refuse it), nothing is rolled
    local earlier = h.call(answer, 'XiTroveStatus', player, scope, id)
    if earlier == nil then
        return
    end

    local world, s = CZ.worldOf(player), CZ.skillsOf(player)
    local recipe, desynth, outcome, lostMask = nil, false, 'fail', 0
    if earlier.found ~= true then
        local r = h.call(answer, 'XiTroveRecipe', player, recipeId)
        if r == nil then
            return
        end

        recipe, desynth = rowOf(r), r.desynth == true
        local why = nil
        if r.enabled ~= true then
            why = 'content'
        elseif r.keyItem ~= 0 and not player:hasKeyItem(r.keyItem) then
            why = 'key'
        elseif not R.skillOk(recipe, s) then
            why = 'skill'
        elseif player:isDead() then
            why = 'dead'
        elseif waitOf(player) > 0 then
            why = 'wait'
        end

        if why ~= nil then
            return answer.add('err', why, '-')
        end

        rng = rng or math.random
        local broke
        if desynth then
            outcome, broke = M.rollDesynth(R, recipe, s, world, desynthBonus(player), rng)
        else
            outcome, broke = R.rollSynth(recipe, s, world, rng)
        end

        if outcome == 'fail' then
            -- (one ingredient at a time, so that each of several alike has its own bit)
            for i, item in ipairs(recipe[5]) do
                if #R.rollLoss({ 0, 0, {}, recipe[4], { item } }, rng, s, broke) > 0 then
                    lostMask = lostMask + 2 ^ (i - 1)
                end
            end
        end
    end

    local r = h.call(answer, 'XiTroveSynth', player, scope, id, recipeId, put, OUTCOME[outcome], lostMask)
    if r == nil then
        return
    end

    -- it is done: the wait and the skill follow
    local ups = {}
    if r.replay ~= true then
        player:setLocalVar(M.NEXT_VAR, os.time() + M.COOLDOWN)
        ups = desynth and M.desynthSkillUps(R, recipe, s, world, outcome, rng) or R.rollSkillUps(recipe, s, world, outcome, rng)
        local changed = {}
        for _, up in ipairs(ups) do
            changed[up[1]] = true
        end

        for c in pairs(changed) do
            player:setSkillLevel(M.SKILL0 + c, s.skill[c])
        end
    end

    answer.add('syn', id, recipeId, r.out or 'fail', r.item or 0, r.qty or 0, r.at or '-', r.rev or 0, r.replay == true and 1 or 0, waitOf(player))
    local lost = tostring(r.lost or '-')
    if lost ~= '-' then
        answer.add('syl', (string.gsub(lost, '%.', ',')))
    end

    local used = {}
    for _, u in ipairs(r.used or {}) do
        used[#used + 1] = string.format('%s%dx%d', u.from, u.itemId, u.qty)
    end

    -- (at most nine materials, each from at most a few places: a line holds eight)
    for i = 1, #used, 8 do
        answer.add('syu', table.concat(used, ',', i, min(i + 7, #used)))
    end

    local gained = {}
    for _, up in ipairs(ups) do
        gained[#gained + 1] = up[1] .. ':' .. up[2]
    end

    if #gained > 0 then
        answer.add('syk', table.concat(gained, ','))
    end

    addSkills(answer, s)
end

return M
