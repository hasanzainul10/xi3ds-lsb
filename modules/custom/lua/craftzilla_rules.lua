-- Craftzilla's rules, in Lua: the same as the XIFO app's src/crafting/engine.ts, which is a port of the server's own
-- src/map/utils/synthutils.cpp (calculateSynthResult, handleMaterialLoss, doSynthSkillUp). The plain skill, unless the
-- caller gives the character's bonuses (gear, guild support, food: see skillFor). One file, three copies that must stay alike (dev/craftzilla/test_craftzilla_game.py
-- checks): the kit's dev/craftzilla/craftzilla_rules.lua, the server's modules/custom/lua/craftzilla_rules.lua and the
-- add-on's addons-src/craftzilla/rules.lua.
--
-- A recipe is the data file's row: { id, key item, { { craft 0-7, level }, ... }, crystal, { ingredients },
-- { NQ, HQ1, HQ2, HQ3 }, { quantities }, tag }. Skills are { skill = { [0..7] = tenths }, rank = { [0..7] = rank } }.
-- A world is { rate, hq, cap, spec, modern, ahRate, ah }. rng() gives 0 <= n < 1 (math.random when left out).
local R = {};

R.CRAFT_SECONDS = 30;
R.CRAFTS = { [0] = 'Woodworking', 'Smithing', 'Goldsmithing', 'Clothcraft', 'Leathercraft', 'Bonecraft', 'Alchemy', 'Cooking' };
R.ELEMENTS = { [0] = 'Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water', 'Light', 'Dark' };
R.HQ_CRYSTAL_STEP = 142;

local floor, min, max = math.floor, math.min, math.max;

function R.difficulty(level, skill) return level - floor(skill / 10); end

-- the chance (percent) that one craft's part of a synthesis does not break
function R.successRate(diff)
    local rate = 95;
    if diff >= 4 then rate = 80 - 10 * (diff - 3);
    elseif diff >= 1 then rate = 95 - 5 * diff; end
    return min(rate, 99);
end

-- 0 = no HQ (the recipe is above the skill); 1-4 = 0-10, 11-30, 31-50, 51+ levels over
function R.hqTier(diff)
    if diff >= 1 then return 0; end
    if diff >= -10 then return 1; end
    if diff >= -30 then return 2; end
    if diff >= -50 then return 3; end
    return 4;
end

local HQ_CHANCE = { [0] = 0, 1.5625, 6.25, 25, 50 };
-- (extra: SYNTH_HQ_RATE, in 512ths, added before the world's rate as the server does)
function R.hqChance(tier, world, extra) return min((HQ_CHANCE[tier] + 100 * (extra or 0) / 512) * world.hq, 80); end

local function ordered(recipe)
    local out = {};
    for i, s in ipairs(recipe[3]) do out[i] = s; end
    table.sort(out, function(a, b) return a[1] < b[1]; end);
    return out;
end

-- the craft a recipe belongs to (its highest skill) and that level
function R.mainOf(recipe)
    local craft, level = 0, 0;
    for _, s in ipairs(recipe[3]) do
        if s[2] > level then craft, level = s[1], s[2]; end
    end
    return craft, level;
end

-- (2026-12-04) gear: s.bonus[c] whole skill points the game adds to the skill a recipe is measured against (not to
-- skill-ups); s.ring[c] a guild craft ring in that craft: +1% success, no HQ. Both optional (the app's engine.ts skillFor).
-- (2026-12-12) s.up[c], optional: percent more skill-up chance in that craft (a Pankration skill ring: +50), as the
-- server's doSynthSkillUp multiplies it in.
-- (2026-12-28) what food, advanced guild support and some gear add, all optional: s.success (percent, SYNTH_SUCCESS_RATE),
-- s.hq (512ths, SYNTH_HQ_RATE), s.gain (percent points of skill-up chance, SYNTH_SKILL_GAIN) and s.loss, the percent a
-- material is less likely to be lost: { all = n, element = { [0..7] = n }, craft = { [0..7] = n } } (SYNTH_MATERIAL_LOSS*).
function R.skillFor(s, c) return s.skill[c] + 10 * ((s.bonus and s.bonus[c]) or 0); end
local function ringed(s, c) return s.ring ~= nil and s.ring[c] == true; end
local function successWith(s, c, d) return min(99, R.successRate(d) + (s.success or 0) + (ringed(s, c) and 1 or 0)); end

-- the server refuses a recipe more than 15 levels above any of its crafts
function R.skillOk(recipe, s)
    for _, e in ipairs(recipe[3]) do
        if R.skillFor(s, e[1]) < e[2] * 10 - 150 then return false; end
    end
    return true;
end

-- success and HQ chance for showing (percent), and the HQ tier
function R.odds(recipe, s, world)
    local success, tier, ring = 100, 4, false;
    for _, e in ipairs(recipe[3]) do
        local d = R.difficulty(e[2], R.skillFor(s, e[1]));
        success = success * successWith(s, e[1], d) / 100;
        tier = min(tier, R.hqTier(d));
        if ringed(s, e[1]) then ring = true; end
    end
    if ring or tier == 0 then return success, 0, 0; end
    return success, R.hqChance(tier, world, s.hq), tier;
end

-- one synthesis: 'fail' (and the craft it broke on), 'nq', 'hq1', 'hq2' or 'hq3'
function R.rollSynth(recipe, s, world, rng)
    rng = rng or math.random;
    local tier, canHq = 4, true;
    for _, e in ipairs(ordered(recipe)) do
        local d = R.difficulty(e[2], R.skillFor(s, e[1]));
        if d >= 1 or ringed(s, e[1]) then canHq = false; end
        tier = min(tier, R.hqTier(d));
        if rng() * 100 > successWith(s, e[1], d) then return 'fail', e[1]; end
    end
    if not canHq then return 'nq', -1; end
    if rng() * 100 > R.hqChance(tier, world, s.hq) then return 'nq', -1; end
    if tier <= 1 then return 'hq1', -1; end
    local up = 0;
    for _ = 1, (tier == 2 and 1 or 2) do
        if rng() * 100 <= 25 then up = up + 1; else break; end
    end
    return ({ [0] = 'hq1', 'hq2', 'hq3' })[up], -1;
end

-- base chance (percent) an ingredient is lost in a break; unlisted materials 50; 0 = always kept
local LOSS = { [489] = 0, [722] = 100, [860] = 100, [1288] = 100, [1289] = 100, [1290] = 100, [1291] = 100, [1292] = 100, [1409] = 100,
               [2169] = 100, [9091] = 0 };
-- the element (0-7) of a crystal or its HQ crystal; nil for anything else
function R.elementOf(crystal)
    if crystal >= 4096 + R.HQ_CRYSTAL_STEP then crystal = crystal - R.HQ_CRYSTAL_STEP; end
    if crystal >= 4096 and crystal <= 4103 then return crystal - 4096; end
    return nil;
end

-- how much less likely (percent) a material is lost when the synthesis breaks on `craft`
function R.lossCut(recipe, s, craft)
    local l = s and s.loss;
    if not l then return 0; end
    local element = R.elementOf(recipe[4]);
    return (l.all or 0) + (element and l.element and l.element[element] or 0) + (craft and l.craft and l.craft[craft] or 0);
end

-- the ingredients lost in a break (the crystal is always used up). s and craft (the one it broke on) are optional
function R.rollLoss(recipe, rng, s, craft)
    rng = rng or math.random;
    local lost = {};
    local cut = R.lossCut(recipe, s, craft);
    for _, id in ipairs(recipe[5]) do
        local base = LOSS[id] or 50;
        if base ~= 0 then
            if 1 + floor(rng() * 100) <= max(20, min(100, base - cut)) then lost[#lost + 1] = id; end
        end
    end
    return lost;
end

-- percent chance of +0.1 to +0.5 once a skill-up happens, by how far the recipe is above the skill (0-14+)
local AMOUNT = { [0] = { 85, 15, 0, 0, 0 }, { 85, 15, 0, 0, 0 }, { 85, 15, 0, 0, 0 }, { 80, 20, 0, 0, 0 }, { 80, 20, 0, 0, 0 }, { 70, 30, 0, 0, 0 },
                 { 70, 30, 0, 0, 0 }, { 60, 40, 0, 0, 0 }, { 60, 40, 0, 0, 0 }, { 50, 40, 10, 0, 0 }, { 40, 40, 20, 0, 0 }, { 40, 40, 20, 0, 0 },
                 { 15, 45, 30, 10, 0 }, { 10, 40, 25, 25, 0 }, { 0, 40, 30, 20, 10 } };

-- the skill-ups of one synthesis: changes s.skill and returns { { craft, amount }, ... } in the order it happened
-- (a negative amount is the specialization rule taking it from another craft)
function R.rollSkillUps(recipe, s, world, outcome, rng)
    rng = rng or math.random;
    local out = {};
    for _, e in ipairs(ordered(recipe)) do
        local c, level = e[1], e[2];
        local cap = (s.rank[c] + 1) * 100;
        local have = s.skill[c];
        local base = level - floor(have / 10);
        local skip = have >= cap or base <= (world.modern and -11 or 0) or (outcome == 'fail' and (base > 5 or base <= 0));
        if not skip then
            local chance;
            if world.modern then
                if base > 1 then chance = base * (3 - math.log(1.2 + have / 100)) / 5;
                else chance = (3 - math.log(1.2 + have / 100)) / (6 - base); end
            else
                chance = have < 500 and 0.6 or 0.25;
            end
            chance = chance + (s.gain or 0) / 100;                       -- food (SYNTH_SKILL_GAIN)
            chance = chance * world.rate;
            chance = chance * (100 + ((s.up and s.up[c]) or 0)) / 100;   -- a skill ring in that craft (s.up, below)
            if outcome == 'fail' then chance = chance / 2; end
            if rng() < chance then
                local amount = 1;
                if have < 600 then
                    local weights = AMOUNT[max(0, min(14, base))];
                    local roll, sum = floor(rng() * 100), 0;
                    for i = 1, #weights do
                        sum = sum + weights[i];
                        if roll < sum then amount = i; break; end
                    end
                end
                local more = max(0, min(20, floor(world.rate / 5)));       -- a rate of 10x and up: bigger skill-ups too
                if more > 1 then amount = min(255, amount + amount * more); end
                amount = min(amount, cap - have);
                -- the specialization rule: points above the common cap are shared by all crafts
                local over, highest, highestValue = amount, c, world.cap;
                if have + amount > world.cap then
                    for i = 0, 7 do
                        if s.skill[i] > world.cap then
                            over = over + s.skill[i] - world.cap;
                            if i ~= c and s.skill[i] > highestValue then highest, highestValue = i, s.skill[i]; end
                        end
                    end
                end
                s.skill[c] = s.skill[c] + amount;
                out[#out + 1] = { c, amount };
                if over > world.spec then
                    s.skill[highest] = s.skill[highest] - amount;
                    out[#out + 1] = { highest, -amount };
                end
            end
        end
    end
    return out;
end

-- where one of an item is cheapest: 'shop' (an NPC or guild shop) or 'ah' (the auction house: never for hardcore
-- characters, world.ah false), and its price; nil when nobody sells it. `item` is the data file's row:
-- { name, stack, flags, shop price, auction price, NPC sell price }.
function R.offerOf(item, world)
    if not item then return nil; end
    local source, price = nil, nil;
    if item[4] > 0 then source, price = 'shop', item[4]; end
    if world.ah and item[5] > 0 then
        local ah = max(floor(item[5] * world.ahRate), item[6] + 1);
        if item[4] > 0 and ah > item[4] then ah = item[4]; end           -- (as the simulator: never above the shop's price)
        if not price or ah < price then source, price = 'ah', ah; end
    end
    return source, price;
end

-- { item = how many } of a recipe's ingredients
function R.needOf(recipe)
    local need = {};
    for _, id in ipairs(recipe[5]) do need[id] = (need[id] or 0) + 1; end
    return need;
end

local INDEX = { nq = 1, hq1 = 2, hq2 = 3, hq3 = 4 };
-- what a finished synthesis gives: item, quantity
function R.resultOf(recipe, outcome)
    local i = INDEX[outcome] or 1;
    local item = recipe[6][i];
    if not item or item == 0 then item = recipe[6][1]; end
    local qty = recipe[7][i];
    if not qty or qty == 0 then qty = recipe[7][1]; end
    if not qty or qty == 0 then qty = 1; end
    return item, qty;
end

function R.elementOf(crystal)
    local e = crystal - 4096;
    if e >= R.HQ_CRYSTAL_STEP then e = e - R.HQ_CRYSTAL_STEP; end
    return e % 8;
end

return R;
