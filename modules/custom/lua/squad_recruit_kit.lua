-----------------------------------
-- Recruits, the kit (plan: claude/PLAN-recruits-and-bot-alliance-2026-12-10.md, build order steps 3 and 7).
-- What an ENLISTED squad mate brings to its character, so that it plays as the mate you set up and not as a bot
-- player off the shelf:
--
--   (Squadmates V2 step 3: the settings below are no longer copied. The body reads its card's settings itself,
--   xi.v2.member.settingsId; K.settingsHome moves what an older server left under the character id home once.)
--   * its settings: the owner's variables that are named for the mate (SQUAD_<LETTERS>_<mate id>[_<n>], the co-op
--     passport's own rule, launcher_passport.py MATE_VAR) are kept the same as the ones with its character id, which is
--     where a bot player's rules and settings are read (gambits_member.lua): its Rule Set choice per job, weapon skill
--     settings, range, position, delay, role, avatar and automaton setup. Both ways, at each look (once a minute): a
--     change on the mate's own card reaches the recruit, and one made for the recruit reaches the mate. The mate's side
--     is the record (it is what a backup and a co-op passport carry); at release nothing stays under the character id.
--   * its outfit: the pieces the mate wears on its job (squad_equip, world gear levels 1 and 2) are ISSUED to the
--     character and put on. An issued piece cannot leave it: the bots' own keep list holds it (never sold, never given),
--     the bots' own gear shopping and dressing leave an enlisted mate alone while it has an outfit for its job (a mate
--     with none is dressed as any bot player), and at release every issued piece is taken back. When the mate's job or
--     outfit changes, pieces it no longer wears are taken back too.
--   * ammunition that does not run out: the ammunition of its outfit is issued as a full stack and filled up again; and
--     EVERY recruit (a recruited bot player too) gets its job supplies free and topped up in the field (ammunition,
--     ninja tools, cards), whatever the owner's "!bots supplies" says (world gear levels 1 and 2; level 3: below).
--   * its automaton: a Puppetmaster's frame, head and attachments are the squad setup of the mate (squad_puppet.lua,
--     the Squads menu's Automaton view and the launcher's Automaton page), not a bot's own random build.
-- A Beastmaster needs nothing here: a bot calls a jug pet for its level, or the one a rule names, without a jug item.
--   * (2026-12-11, Discord bug report: squad mates on the new system no longer ate) its food, at world gear levels 1 and
--     2 with the "Supplies" perk: the meal a Classic squad mate eats free (the food chosen for it in the Squads menu, else
--     the squad's own pick for its job and level) is issued as real items, K.FOOD_KEEP of them, and filled up again.
--     The character eats them as any bot does (bots_party.lua P.upkeep, P.foodRule names the meal). Issued food is
--     counted ([RF]<item id>) and taken back at release, at level 3, with the perk off and when the meal changes.
--   * (2026-12-12, the owner: the "Supplies" perk makes everything free) its juice, medicine and the items its "Use item"
--     rules ask for, issued the same way (K.supplies), and the juice and medicine you traded to it moved into its bag,
--     never copied (back to your count at release). See the block above K.wrap.
--
-- NOT here: gear of world gear level 3 (the squad bag's real items; that outfit is left to a later stage), and the
-- mate's body size.
-- (2026-12-11) World level 3, "nothing is free" (squad_bags.lua B.worldOn): nothing is issued, and pieces issued
-- before are taken back. At level 3 the mate's squad_equip lists pieces that lie in its bag (squad_bag_gear.lua), so
-- issuing them made free copies while the originals stayed in the bag. Until the bag reaches recruits, a recruit at
-- level 3 is dressed by the bots' own lists, as any bot player, and buys its job supplies ('stocked', not 'free').
-- Its owner pays for those supplies (the owner, 2026-12-11): the gil a recruit earns in its owner's party goes to the
-- owner (squad_recruits.lua handGil), so when it cannot afford its next stack of ammunition or tools, what it lacks
-- comes from its owner's purse (K.allowance). Gear it buys with its own gil, as before.
-- (2026-12-11, recruits' bags; recruit-bags-s1-plan-2026-12-11.md) Since the bags reach recruits: at level 3 an enlisted
-- mate's squad bag goes into its character's own inventory and Mog Wardrobes (squad_recruits.lua R.fillBag), so the
-- outfit of its squad gear is PUT ON from what it carries (K.wear: nothing issued, nothing bought; a piece it does not
-- carry is named to its owner once). Such a recruit (K.owned) carries its owner's things: the bots' own selling,
-- trashing, storing in the Mog Safe or Case and gear shopping leave it alone, it eats as the mate's food settings say
-- (bots_party.lua P.foodRule), and the allowance below is a world switch, off by default (!recruit allowance on|off).
-- (2026-12-11) A piece the character had already when the outfit wanted it (its starting gear) is marked 3: at
-- release, a job change or level 3 it is only taken off, never deleted. An issued piece is deleted as many times as
-- it was issued ([RN]<item id>), not every copy the character has.
--
-- Wiring: one init.txt line after custom/lua/squad_recruits.lua; squad_recruits.lua calls xi.recruits.kit.pass (after a
-- mate's row was put on its character, and at each look) and .leave (release); bots_pets.lua asks .automaton (one
-- marked place). Lua only.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = {} -- (a plain table: this file overrides nothing, and a Module:new with no overrides logs "No overrides declared" as an error at every server start)

xi = xi or {}
xi.recruits = xi.recruits or {}
local R = xi.recruits
R.kit = R.kit or {}
local K = R.kit

K.GEAR_PREFIX = '[RG]'             -- bot var [RG]<item id> = 1 an issued piece, 2 issued ammunition (a stack),
                                   -- 3 (2026-12-11) a piece it had already: the outfit's while it serves, never deleted
K.COUNT_PREFIX = '[RN]'            -- (2026-12-11) bot var [RN]<item id> = how many of a piece (kind 1) were issued
K.OWN_PREFIX  = '[RO]'             -- (2026-12-15) bot var [RO]<item id> = 1 its own piece (once kind 3): never handed out
K.needNow     = K.needNow or {}    -- (2026-12-15) [bot id] = { [item id] = copies } its outfit and gear sets need (K.outfit)
K.ALLOWANCE_MAX = 30000            -- (2026-12-11) the most gil one hand-out for supplies takes from the owner
K.SHORT_TELL_S  = 600              -- (2026-12-11) an owner who cannot pay is told at most this often per recruit
K.AMMO_STACK  = 99
K.AMMO_LOW    = 50                 -- issued ammunition is filled up again below this
K.FOOD_PREFIX = '[RF]'             -- (2026-12-11) bot var [RF]<item id> = how many of that food were issued
K.FOOD_KEEP   = 2                  -- issued food is filled up again to this many
K.NOT_MATE    = { SQUAD_FOODU_ = true, SQUAD_FOODX_ = true, SQUAD_FOODD_ = true, SQUAD_BLUB_ = true, -- (not mate ids)
    SQUAD_ITEMU_ = true, -- V2 unlocks are keyed by item id on the owner (launcher_passport.py uses the same rule).
    -- the mate's merit record (squad_recruit_merits.lua M.carry): the mate's own, never copied to its character's id
    SQUAD_RM_ = true, SQUAD_RMS_ = true, SQUAD_RMP_ = true }
K.RANGED, K.AMMO = 2, 3
K.KIT_AMMO    = 'SQUAD_AMMO_KIT'   -- (2026-12-15, Discord Jaymz) local var: the ammunition its outfit names, which this kit
                                   -- issues and puts on (0: none); bots_live_fixes.lua restocks no ammunition over it
K.SLOTS       = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 } -- main first: a two-handed weapon decides the sub slot
K.AMMO_SKILLS = { [25] = true, [26] = true, [27] = true } -- archery, marksmanship, throwing: ammunition that is used up
-- (2026-12-15, Discord Syfin / the owner: a mate's bag at world levels 1 and 2, K.bagKeep)
K.RESERVE     = 5                  -- free inventory places a mate body keeps for loot and supplies
K.HARD_MIN    = 2                  -- below this, cheap junk is thrown away (last resort)
K.TRASH_MAX   = 200                -- the most gil a whole stack thrown away may be worth
K.DEEP_S      = 60                 -- its wardrobes and Mog Case are looked through at most this often
K.FULL_TELL_S = 600                -- "its bag is nearly full" at most this often per mate
K.CASE_PREFIX = '[RC]'             -- bot var [RC]<item id> = how many it put in its Mog Case for its owner
K.CLEAN_VAR   = '[Recruit]BagClean' -- bot var: 1 when a recruited bot player's old bag was cleaned out

local function tell(player, text)
    if type(R.tell) == 'function' then
        R.tell(player, text)
    end
end

-- (2026-12-11) is this world at gear level 3, "nothing is free"? (squad_bags.lua; no bags module: not level 3)
K.levelThree = function()
    local ok, on = pcall(function()
        local B = require('modules/custom/lua/squad_bags')
        return type(B) == 'table' and type(B.worldOn) == 'function' and B.worldOn() == true
    end)

    return ok and on == true
end

-----------------------------------
-- settings
-----------------------------------
-- a variable that is named for a mate: its prefix, the id and the tail ('' or _<n>), or nil
K.mateVar = function(name)
    local prefix, id = string.match(name, '^(SQUAD_[A-Z_]*_)(%d+)$')
    local tail = ''
    if not prefix then
        prefix, id, tail = string.match(name, '^(SQUAD_[A-Z_]*_)(%d+)(_%d+)$')
    end

    if not prefix or K.NOT_MATE[prefix] then
        return nil
    end

    return prefix, tonumber(id), tail
end

-- The mate's variables and its character's are kept the same, both ways (the mate's card and the recruit are two
-- doors to one set of settings):
--   * the first look after it logged in (and after a restart): the MATE'S side is the record and is written over the
--     character's. What was changed on the recruit in an earlier stay was written to the mate then.
--   * every later look: a variable that changed on one side since the last look is written to the other. Changed on
--     both: the mate's card wins.
-- A variable that is gone counts as 0. -> how many variables were written
local seen = {} -- [bot id] = { [prefix .. '#' .. tail] = value } as both sides stood after the last look

local function sides(owner, mateId, botId)
    local okV, vars = pcall(owner.getCharVarsWithPrefix, owner, 'SQUAD_')
    local mate, bot = {}, {}
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        local prefix, id, tail = K.mateVar(name)
        if prefix and (id == mateId or id == botId) then
            -- (asked of the character, not taken from the list: what it holds now is what counts)
            local value = owner:getCharVar(name)
            if value ~= 0 then
                (id == mateId and mate or bot)[prefix .. '#' .. tail] = value
            end
        end
    end

    return mate, bot
end

local function nameOf(key, id)
    local prefix, tail = string.match(key, '^(.-)#(.*)$')
    return prefix .. id .. tail
end

K.syncVars = function(owner, botId, mateId)
    local mate, bot = sides(owner, mateId, botId)
    local last = seen[botId]
    local keys, now, n = {}, {}, 0
    for key in pairs(mate) do keys[key] = true end
    for key in pairs(bot) do keys[key] = true end
    for key in pairs(last or {}) do keys[key] = true end

    for key in pairs(keys) do
        local mv, bv = mate[key] or 0, bot[key] or 0
        local want = mv
        if last ~= nil then
            local sv = last[key] or 0
            if mv == sv and bv ~= sv then
                want = bv -- (changed for the recruit only)
            end
        end

        if mv ~= want then
            owner:setCharVar(nameOf(key, mateId), want)
            n = n + 1
        end

        if bv ~= want then
            owner:setCharVar(nameOf(key, botId), want)
            n = n + 1
        end

        if want ~= 0 then
            now[key] = want
        end
    end

    seen[botId] = now
    return n
end

-- at release: one last look, then nothing stays under the character id
K.settingsOut = function(owner, botId, mateId)
    if seen[botId] ~= nil then
        K.syncVars(owner, botId, mateId) -- (what was changed on the recruit in its last minute)
    end

    local _, bot = sides(owner, mateId, botId)
    local n = 0
    for key in pairs(bot) do
        owner:setCharVar(nameOf(key, botId), 0)
        n = n + 1
    end

    seen[botId] = nil
    return n
end

-- before it leaves (a dismissal): what was changed for the recruit since the last look still reaches the mate
-- (Squadmates V2 step 3: nothing is copied any more, see K.settingsHome; kept for a caller from before)
K.settle = function(botId, owner, mateId)
    if seen[botId] ~= nil then
        return K.syncVars(owner, botId, mateId)
    end

    return 0
end

-- (Squadmates V2 step 3, design 5.1: "reads them directly, no second set") The body reads its card's settings itself
-- (xi.v2.member.settingsId: bots_party.lua, gambits_member.lua), so nothing is copied between the two ids any more.
-- What still lies under the character id (written by a server from before this) goes home to the card once per stay:
-- a setting the card does not have is moved over, one the card has is kept as the card says; then the character id's
-- copy is removed. -> how many variables were written
K.settingsHome = function(owner, botId, mateId)
    local mate, bot = sides(owner, mateId, botId)
    local n = 0
    for key, value in pairs(bot) do
        if (mate[key] or 0) == 0 then
            owner:setCharVar(nameOf(key, mateId), value)
            n = n + 1
        end

        owner:setCharVar(nameOf(key, botId), 0)
        n = n + 1
    end

    seen[botId] = nil
    return n
end

-- its character logged out: the next look is a first look again
K.forget = function(botId)
    seen[botId] = nil
end

-----------------------------------
-- the outfit
-----------------------------------
-- what the mate wears on its main job: { [slot] = item id }
K.wanted = function(mate)
    local out = {}
    local list = type(mate.equip) == 'table' and mate.equip[mate.mjob] or nil
    for slot, id in pairs(type(list) == 'table' and list or {}) do
        slot, id = tonumber(slot), tonumber(id)
        if slot and slot >= 0 and slot <= 15 and id and id > 0 then
            out[slot] = id
        end
    end

    return out
end

-- (2026-12-12, Discord blitz) what it wears NOW: Auto-equip picks again when it was called, levelled or changed jobs, and below
-- its own level (a Level Sync, a level cap) the pieces it cannot wear are swapped until that ends (squad.lua xi.squad.bodyGear, a
-- Classic squad mate's own choice). Nothing of the swap is saved. Out of a fight only (K.dress).
K.PICKED = '[Recruit]KitPicked' -- local var: the job and level Auto-equip last picked for in this stay
K.SWAP_KEEP_S = 600             -- the swapped outfit is chosen again at most this often while nothing changed
local swaps = {}                -- [bot id] = { key, outfit, at }

-- (2026-12-19, Discord Yurial: "does not carry magic slacks of a gear set" at a level up) choose: Auto-equip may pick now. Only
-- K.dress says so, as it hands the pieces out right after; gear swaps (gearswap.lua S.apply) ask in a fight too and get the outfit
-- as it is until then.
K.wearing = function(bot, mate, owner, choose)
    local want = K.wanted(mate)
    local squad = rawget(xi, 'squad')
    if owner == nil or type(squad) ~= 'table' or type(squad.bodyGear) ~= 'function' then
        return want
    end

    local ok, live = pcall(function()
        return { job = bot:getMainJob(), own = bot:getJobLevel(mate.mjob), level = bot:getMainLvl(), sub = bot:getSubJob(), subLevel = bot:getSubLvl() }
    end)
    local row = type(mate.jobs) == 'table' and mate.jobs[mate.mjob] or nil
    if not ok or live.job ~= mate.mjob or not row or row.level ~= live.own then
        return want -- (it is not built from its card yet: a job change that waits for a town, a level that waits for the fight to end)
    end

    local mark = live.job * 1000 + live.own
    live.pick = bot:getLocalVar(K.PICKED) ~= mark
    live.synced = live.level < live.own
    if live.pick and choose ~= true then
        if not live.synced then
            return want
        end

        live.pick = false
    end

    local picks = live.pick
    if not live.pick and not live.synced then
        swaps[bot:getID()] = nil
        return want
    end

    local function key()
        local parts = { live.job, live.level, live.sub, live.subLevel }
        for slot = 0, 15 do
            parts[#parts + 1] = K.wanted(mate)[slot] or 0
        end

        return table.concat(parts, ',')
    end

    local kept = swaps[bot:getID()]
    if not live.pick and kept and kept.key == key() and os.time() - kept.at < K.SWAP_KEEP_S then
        return kept.outfit
    end

    local okG, outfit = pcall(squad.bodyGear, owner, mate, live)
    if picks then
        bot:setLocalVar(K.PICKED, mark)
    end

    if not okG or type(outfit) ~= 'table' then
        print('[recruits] kit gear: ' .. tostring(outfit))
        return K.wanted(mate)
    end

    if not live.synced then
        return K.wanted(mate) -- (picked and saved: its card has it now)
    end

    swaps[bot:getID()] = { key = key(), outfit = outfit, at = os.time() }
    return outfit
end

-- what was issued to this character: { [item id] = 1 | 2 }
K.issued = function(bot)
    local out = {}
    local okV, vars = pcall(bot.getCharVarsWithPrefix, bot, K.GEAR_PREFIX)
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        local id = tonumber(string.match(name, '^%[RG%](%d+)$'))
        if id then
            local kind = bot:getCharVar(name)
            if kind ~= 0 then
                out[id] = kind
            end
        end
    end

    return out
end

-- is this ammunition that is used up (arrows, bolts, bullets, things thrown from the ammunition slot)?
local function usedUp(id)
    local ok, yes = pcall(function()
        return K.AMMO_SKILLS[GetReadOnlyItem(id):getSkillType()] == true
    end)

    return ok and yes
end

-- where a copy of the item is that is not worn (else where a worn one is): its container, or nil
local function whereIs(bot, id)
    local ok, items = pcall(bot.findItems, bot, id)
    local worn
    for _, it in ipairs((ok and type(items) == 'table') and items or {}) do
        local okL, loc, state = pcall(function()
            return it:getLocationID(), it:state()
        end)
        if okL then
            if state ~= (xi.itemState and xi.itemState.EQUIPPED) then
                return loc
            end

            worn = worn or loc
        end
    end

    return worn
end

-- delItem searches by ID and may remove the first matching piece in a wardrobe.
-- When an original shares that ID, reclaim only a free, unsigned, plain instance.
local function takePlainCopy(bot, id)
    for _, item in ipairs(bot:findItems(id)) do
        if item:state() == (xi.itemState.FREE or 0) and item:getQuantity() == 1 and item:getSignature() == '' then
            local raw = item:getExDataRaw()
            local plain = true
            for i = 0, 23 do
                if raw[i] ~= 0 then
                    plain = false
                    break
                end
            end

            if plain then
                return bot:delItemAt(id, 1, item:getLocationID(), item:getSlotID())
            end
        end
    end

    return false
end

-- every copy it has of an issued item is taken back (off first)
local function takeBack(bot, id)
    local kind = bot:getCharVar(K.GEAR_PREFIX .. id)
    for _, slot in ipairs(K.SLOTS) do
        if bot:getEquipID(slot) == id then
            pcall(bot.unequipItem, bot, slot)
        end
    end

    -- (2026-12-11) a piece it had already (3) stays its own; an issued piece goes as many times as it was issued (a
    -- mark from before [RN]: every copy, as before); issued ammunition (2) goes whole
    local count = bot:getCharVar(K.COUNT_PREFIX .. id)
    local left = math.huge
    if kind ~= 2 and count > 0 then
        left = count
    elseif kind == 3 then
        left = 0
    end
    -- (2026-12-15, the owner: "no risk we duplicate gear now that mates give what they carry?") a piece it had already is
    -- marked for good ([RO]): K.bagKeep never hands it to its owner, though it is no longer the outfit's
    if kind == 3 then
        bot:setCharVar(K.OWN_PREFIX .. id, 1)
    end

    local failed = false
    for _ = 1, 20 do -- (a piece may sit in more than one bag)
        local loc = whereIs(bot, id)
        local have = tonumber(bot:getItemCount(id)) or 0
        -- A kind-3 record predates its issued duplicates. Never reclaim the last original
        -- if the recorded duplicate has already disappeared.
        local reclaimable = kind == 3 and have - 1 or have
        if left <= 0 or reclaimable <= 0 then
            break
        end
        if not loc then
            failed = true
            break
        end

        if kind == 3 or (kind == 1 and have > left) then
            -- Keep the claim pending if all copies have instance data or the API is missing.
            local ok, done = pcall(takePlainCopy, bot, id)
            if not ok or not done then
                failed = true
                break
            end

            left = left - 1
        else
            local n = math.min(reclaimable, left)
            local ok, done = pcall(bot.delItem, bot, id, n, loc)
            if ok and done then
                left = left - n
            else
                -- (not that many in this one bag: one at a time)
                ok, done = pcall(bot.delItem, bot, id, 1, loc)
                if not ok or not done then
                    failed = true
                    break
                end

                left = left - 1
            end
        end
    end

    -- (2026-12-15) a copy that could not be deleted keeps its mark (how many are left to take back): unmarked, K.bagKeep
    -- would hand an issued piece to its owner, and the kit would issue another. Tried again at its next look
    if failed then
        if left ~= math.huge then
            bot:setCharVar(K.COUNT_PREFIX .. id, left)
        end

        return false
    end

    bot:setCharVar(K.GEAR_PREFIX .. id, 0)
    bot:setCharVar(K.COUNT_PREFIX .. id, 0)
    return true
end

-- (2026-12-15, Discord Syfin/Jaymz: "has no room for 9 pieces of its outfit (its bag is full)", and a player without squad
-- bags cannot reach its bag to empty it) issued pieces live in its Mog Wardrobes 1-7 (80 places each on a mate's body), so
-- its inventory stays free for loot and supplies. The game wears from them (whereIs finds a piece there). bots.cpp
-- BotMoveItem moves a piece as a client drag does; without it, or when it fails, a piece stays in the inventory, as before.
K.WARDROBES = { 'WARDROBE', 'WARDROBE_2', 'WARDROBE_3', 'WARDROBE_4', 'WARDROBE_5', 'WARDROBE_6', 'WARDROBE_7' }

local function wardrobes()
    local out = {}
    for _, name in ipairs(K.WARDROBES) do
        local c = xi.inv and xi.inv[name]
        if c ~= nil then
            out[#out + 1] = c
        end
    end

    return out
end

local function freeIn(bot, container)
    local ok, n = pcall(bot.getFreeSlotsCount, bot, container)
    return ok and tonumber(n) or 0
end

-- free places in its wardrobes (0 without BotMoveItem: nothing goes there)
K.wardrobeRoom = function(bot)
    if type(BotMoveItem) ~= 'function' then
        return 0
    end

    local n = 0
    for _, c in ipairs(wardrobes()) do
        n = n + freeIn(bot, c)
    end

    return n
end

-- one copy of the piece in its inventory, not worn, into the first wardrobe with room. -> true when it moved
K.toWardrobe = function(bot, id)
    if type(BotMoveItem) ~= 'function' then
        return false
    end

    local inv = xi.inv and xi.inv.INVENTORY or 0
    local ok, items = pcall(bot.findItems, bot, id)
    for _, it in ipairs((ok and type(items) == 'table') and items or {}) do
        local okL, loc, state, slot, qty = pcall(function()
            return it:getLocationID(), it:state(), it:getSlotID(), it:getQuantity()
        end)
        if okL and loc == inv and state ~= (xi.itemState and xi.itemState.EQUIPPED) and slot ~= nil then
            for _, c in ipairs(wardrobes()) do
                if freeIn(bot, c) > 0 then
                    local okM, moved = pcall(BotMoveItem, bot:getID(), inv, slot, c, math.max(1, tonumber(qty) or 1))
                    return okM and moved == true
                end
            end

            return false
        end
    end

    return false
end

-- issued pieces (1) and its own pieces the outfit uses (3) that sit in its inventory, not worn, go to a wardrobe with room
-- (ammunition, 2, stays: it stacks). Frees a bag that filled up before this. -> how many moved
K.tidyIssued = function(bot, have)
    if type(BotMoveItem) ~= 'function' then
        return 0
    end

    local n = 0
    for id, kind in pairs(have or K.issued(bot)) do
        if kind == 1 or kind == 3 then
            for _ = 1, 20 do -- (one copy a move)
                if not K.toWardrobe(bot, id) then
                    break
                end

                n = n + 1
            end
        end
    end

    return n
end

-- (Squadmates V2, 2026-12-11, Gambits on bot bodies B) the pieces of the mate's WS gear set for its main job that pass the
-- set's own rules now (squad_wsset.lua W.check: given to the squad, its job and level, no Rare clash with the outfit):
-- { [slot] = item id }. Issued with the outfit, so the body carries them; modules/custom/v2/wsset.lua puts them on for
-- the weapon skill.
K.wsPieces = function(owner, mate, bot, want)
    local okW, W = pcall(require, 'modules/custom/lua/squad_wsset')
    if owner == nil or not okW or type(W) ~= 'table' or type(W.get) ~= 'function' or type(W.check) ~= 'function' then
        return {}
    end

    local set = W.get(owner, mate.id, mate.mjob)
    if next(set) == nil then
        return {}
    end

    local okL, level = pcall(bot.getMainLvl, bot)
    local ok, keep = pcall(W.check, owner, mate.mjob, set, want or K.wanted(mate), okL and level or mate.mlvl or 1, mate.race, mate.id)
    return (ok and type(keep) == 'table') and keep or {}
end

-- (2026-12-14, gear swaps stage 3: modules/custom/v2/gearswap.lua) a body's gear sets: its mode's set (Fighting, Idle,
-- Resting) is laid over its outfit here, so the kit dresses it in both and hands out the pieces of every set it uses.
K.swap = function()
    local v2 = rawget(xi, 'v2')
    local swap = type(v2) == 'table' and rawget(v2, 'gearswap') or nil
    return type(swap) == 'table' and swap or nil
end

-- its outfit with its mode's set over it (want: its outfit)
K.layered = function(bot, owner, mate, want)
    local swap = K.swap()
    if swap == nil or type(swap.layer) ~= 'function' or owner == nil then
        return want
    end

    local ok, out = pcall(swap.layer, bot, owner, mate.id, want)
    return (ok and type(out) == 'table') and out or want
end

-- a rule's set is on for an action: its gear is left alone until that is over
K.swapActing = function(bot)
    local swap = K.swap()
    if swap == nil or type(swap.acting) ~= 'function' then
        return false
    end

    local ok, on = pcall(swap.acting, bot)
    return ok and on == true
end

-- the most copies of each piece it wears at once with any of its sets on: { [item id] = n }. Every mode's set over the
-- outfit, and every rule's set over each of those.
K.swapNeed = function(bot, owner, mate)
    local need = {}
    local swap = K.swap()
    local okG, G = pcall(require, 'modules/custom/lua/squad_gearsets')
    if swap == nil or type(swap.setsFor) ~= 'function' or owner == nil or not okG or type(G) ~= 'table' or type(G.find) ~= 'function' then
        return need
    end

    local okU, used = pcall(swap.setsFor, bot)
    if not okU or type(used) ~= 'table' then
        return need
    end

    local function items(name)
        local okF, set = pcall(G.find, owner, mate.mjob, name)
        return (okF and type(set) == 'table' and type(set.items) == 'table') and set.items or {}
    end

    local modes, rules = { {} }, { {} }
    for _, name in ipairs(used.modes or {}) do
        modes[#modes + 1] = items(name)
    end

    for _, name in ipairs(used.rules or {}) do
        rules[#rules + 1] = items(name)
    end

    if #modes == 1 and #rules == 1 then
        return need
    end

    local base = K.wanted(mate)
    for _, mode in ipairs(modes) do
        for _, rule in ipairs(rules) do
            local worn = {}
            for slot, id in pairs(base) do
                worn[slot] = id
            end

            for slot, id in pairs(mode) do
                worn[slot] = id
            end

            for slot, id in pairs(rule) do
                worn[slot] = id
            end

            local count = {}
            for _, id in pairs(worn) do
                count[id] = (count[id] or 0) + 1
            end

            for id, n in pairs(count) do
                if n > (need[id] or 0) then
                    need[id] = n
                end
            end
        end
    end

    return need
end

-- it fights, so its gear is left alone. (2026-12-12) Not when a Level Sync took its weapon off in the fight and there is one for it
K.fighting = function(bot, want)
    local ok, engaged = pcall(bot.isEngaged, bot)
    return ok and engaged and not (want and want[0] and bot:getEquipID(0) == 0)
end

-- Native EquipItem refuses to move the exact copy worn on the opposite hand.
-- Free a saved main worn in the offhand before applying the saved pair.
-- No inventory changes. Restore the original pair if either native action fails.
-- Returns changed, handled. A refused pair must not be retried piecemeal below.
K.restoreHands = function(bot, want)
    local main, sub = want[0], want[1]
    local previous = bot:getEquipID(0)
    if not main or not sub or main == sub or main <= 0 or sub <= 0 or
        previous == 0 or previous == main or bot:getEquipID(1) ~= main
    then
        return false, false
    end

    if K.fighting(bot, want) or whereIs(bot, sub) == nil then
        return false, true
    end

    local function put(id, slot)
        if bot:getEquipID(slot) ~= id then
            local loc = whereIs(bot, id)
            if loc ~= nil then
                pcall(bot.equipItem, bot, id, loc, slot)
            end
        end
        return bot:getEquipID(slot) == id
    end

    pcall(bot.unequipItem, bot, 1)
    if bot:getEquipID(1) == 0 then
        if put(main, 0) and put(sub, 1) then
            return true, true
        end
        if put(previous, 0) then
            put(main, 1)
        end
    end

    return false, true
end

-- The mate's outfit on its character. full: every slot is looked at (its log in, a job change); else only what is
-- missing is put right, and the ranged and ammunition slots are left alone while something is worn there (a puller's
-- own pull weapon). owner: its player, for the WS gear set's pieces (issued too, not put on). -> true when something
-- was issued, taken back or put on. outfit: what it wears now (K.wearing); without it, its card's
K.outfit = function(bot, mate, full, owner, outfit)
    local want, need = outfit or K.wanted(mate), {}
    if K.fighting(bot, want) then
        return false
    end

    for _, id in pairs(want) do
        need[id] = (need[id] or 0) + 1
    end

    -- (B) and the WS gear set's pieces: as many copies as the outfit with the set on wears at once
    local withSet = {}
    for slot, id in pairs(want) do
        withSet[slot] = id
    end

    for slot, id in pairs(K.wsPieces(owner, mate, bot, want)) do
        withSet[slot] = id
    end

    local setNeed = {}
    for _, id in pairs(withSet) do
        setNeed[id] = (setNeed[id] or 0) + 1
    end

    for id, n in pairs(setNeed) do
        if n > (need[id] or 0) then
            need[id] = n
        end
    end

    -- (2026-12-14, gear swaps stage 3) and the pieces of every gear set its Rule Set uses (modules/custom/v2/gearswap.lua):
    -- as many copies as it wears at once with any of them on
    for id, n in pairs(K.swapNeed(bot, owner, mate)) do
        if n > (need[id] or 0) then
            need[id] = n
        end
    end

    -- (2026-12-15, the owner: no duplicated gear) what its outfit and sets need now, so K.bagKeep never hands such a piece
    -- out even without its mark (else it would go to its owner and be issued again)
    K.needNow[bot:getID()] = need

    local changed = false
    local have = K.issued(bot)
    -- A recruit's own armor frees no bag space when taken off. Keep it
    -- through a failed issue or equip, then retire its mark on success.
    -- Hands and ammunition have separate swap and refill rules.
    local function stillWorn(id)
        for slot, replacement in pairs(want) do
            if slot > K.AMMO and replacement > 0 and bot:getEquipID(slot) == id then
                return true
            end
        end

        return false
    end

    local pending = {}
    for id, kind in pairs(have) do
        if not need[id] then
            if kind == 3 and bot:getCharVar(K.COUNT_PREFIX .. id) == 0 and stillWorn(id) then
                pending[id] = true
            else
                takeBack(bot, id)
                changed = true
            end
        end
    end

    -- (2026-12-15, Discord Syfin) what was issued before into its inventory goes to its wardrobes (K.tidyIssued)
    K.tidyIssued(bot, K.issued(bot))

    local missing, triedRoom = 0, false
    local function issue(id, n)
        local stack = want[K.AMMO] == id and usedUp(id)
        local count = tonumber(bot:getItemCount(id)) or 0
        local add = 0
        if stack then
            add = (count < K.AMMO_LOW) and (K.AMMO_STACK - count) or 0
        elseif count < n then
            add = n - count
        end

        if add > 0 then
            local free = tonumber(bot:getFreeSlotsCount()) or 0
            -- (2026-12-12) a full bag: the game puts new ammunition in a free slot only, never on the stack it has, so a body
            -- with a full bag ran out. What is left of the issued stack goes back first: that is the free slot
            if stack and free < 1 and have[id] == 2 and whereIs(bot, id) == (xi.inv and xi.inv.INVENTORY or 0) then
                takeBack(bot, id)
                count = tonumber(bot:getItemCount(id)) or 0 -- compare the refill against what remained after takeBack
                free, add = tonumber(bot:getFreeSlotsCount()) or 0, K.AMMO_STACK
            end

            -- At recall the recruit can have zero staging slots even with
            -- empty wardrobes. Move at most one unworn piece, never sell or
            -- hand over an item to make room here.
            if free < 1 and not triedRoom then
                triedRoom = true
                if K.makeOutfitRoom(bot) then
                    free = tonumber(bot:getFreeSlotsCount()) or 0
                end
            end

            -- (2026-12-15, Discord Syfin) a piece goes in through its inventory (one free place) and on into a wardrobe
            -- (K.toWardrobe): room is a free place and wardrobe room for every copy. Else the inventory, as before
            local staged = not stack and free >= 1 and K.wardrobeRoom(bot) >= add
            if not staged and free < (stack and 1 or add) then
                missing = missing + 1
            elseif stack then
                pcall(bot.addItem, bot, id, add)
                if (tonumber(bot:getItemCount(id)) or 0) > count then
                    bot:setCharVar(K.GEAR_PREFIX .. id, 2)
                    changed = true
                else
                    missing = missing + 1
                end
            else
                local given = 0
                for _ = 1, add do -- (a piece does not stack: one at a time)
                    pcall(bot.addItem, bot, id, 1)
                    if (tonumber(bot:getItemCount(id)) or 0) > count + given then
                        given = given + 1
                        if staged and not K.toWardrobe(bot, id) and (tonumber(bot:getFreeSlotsCount()) or 0) < 1 then
                            break -- (it stayed in the inventory, which is full now)
                        end
                    end
                end

                if given < add then
                    missing = missing + 1
                end

                -- An issue mark without a count means 'take all' on legacy saves.
                -- A failed addition must never claim a piece acquired later.
                if given > 0 then
                    if have[id] == nil and count > 0 then
                        -- The first outfit can request two matching rings when the mate already
                        -- owns one. Keep that original out of the bag hand-back after the swap.
                        bot:setCharVar(K.GEAR_PREFIX .. id, 3)
                        bot:setCharVar(K.OWN_PREFIX .. id, 1)
                    elseif have[id] ~= 3 then
                        bot:setCharVar(K.GEAR_PREFIX .. id, 1)
                    end

                    bot:setCharVar(K.COUNT_PREFIX .. id, bot:getCharVar(K.COUNT_PREFIX .. id) + given)
                    changed = true
                end
            end
        elseif have[id] == nil and count > 0 then
            -- (it had one already, its starting gear: the outfit's while it serves; 2026-12-11: marked 3, it is only
            -- taken off at release, never deleted)
            bot:setCharVar(K.GEAR_PREFIX .. id, stack and 2 or 3)
            if not stack then
                bot:setCharVar(K.OWN_PREFIX .. id, 1) -- (2026-12-15) its own for good: never handed out (K.bagKeep)
            end
        end
    end

    -- A new ammo stack stays in the inventory. Let the other pieces
    -- pass through the last slot before filling it permanently.
    local ammo = want[K.AMMO]
    for id, n in pairs(need) do
        if id ~= ammo then
            issue(id, n)
        end
    end

    if ammo and need[ammo] then
        issue(ammo, need[ammo])
    end

    local moved, handled = K.restoreHands(bot, want)
    changed = moved or changed
    for _, slot in ipairs(K.SLOTS) do
        local id = want[slot]
        if id and not (handled and slot <= 1) then
            local worn = bot:getEquipID(slot)
            local leave = not full and worn ~= 0 and (slot == K.RANGED or slot == K.AMMO)
            if worn ~= id and not leave then
                local loc = whereIs(bot, id)
                if loc ~= nil then
                    pcall(bot.equipItem, bot, id, loc, slot)
                    if bot:getEquipID(slot) == id then
                        changed = true
                    end
                end
            end
        end
    end

    for old in pairs(pending) do
        if not stillWorn(old) then
            takeBack(bot, old)
        end
    end

    return changed, missing
end

-- at release: every issued piece is taken back
K.strip = function(bot)
    local n = 0
    for id in pairs(K.issued(bot)) do
        takeBack(bot, id)
        n = n + 1
    end

    return n
end

-- (2026-12-11, recruits' bags) an enlisted mate whose own bags hold its owner's things (world level 3)
local function owned(bot)
    local ok, id = pcall(bot.getID, bot)
    if not ok or type(R.bagOf) ~= 'function' or type(R.ownerOf) ~= 'function' or type(R.mateOf) ~= 'function' then
        return false
    end

    local mateId, ownerId = R.mateOf(id), R.ownerOf(id)
    return mateId ~= nil and ownerId ~= nil and R.bagOf(ownerId, mateId) == id
end
K.owned = owned

-- (2026-12-15, Discord Syfin / the owner: "mate inventory must be right") an enlisted or recruited squad mate's body (a
-- character with a squad card and an owner)
K.mateBody = function(bot)
    local ok, id = pcall(bot.getID, bot)
    return ok and type(R.mateOf) == 'function' and type(R.ownerOf) == 'function' and R.mateOf(id) ~= nil and R.ownerOf(id) ~= nil
end

-- (2026-12-15) levels 1 and 2: a mate body's bag is the squad's too (its player cannot reach it), so the kit keeps it
-- (K.bagKeep) and its supplies; the bots' own tidying, selling, shopping and sell trips leave it alone
K.kitBag = function(bot)
    return K.mateBody(bot) and not K.levelThree()
end

-- whose rules its bag follows: its owner's (owned at level 3, a mate body at levels 1 and 2), or the bots' own
K.squadBag = function(bot)
    return owned(bot) or K.kitBag(bot)
end

-- (2026-12-11, recruits' bags) the outfit put on from what it carries; nothing issued. full: every slot (its log in, a
-- job change); else the ranged and ammunition slots are left alone while something is worn there. -> changed, how many
-- pieces of the outfit it does not carry
K.wear = function(bot, want, full)
    local changed, handled = K.restoreHands(bot, want)
    local missing = 0
    for _, slot in ipairs(K.SLOTS) do
        local id = want[slot]
        if id and handled and slot <= 1 then
            if bot:getEquipID(slot) ~= id and whereIs(bot, id) == nil then
                missing = missing + 1
            end
        elseif id then
            local worn = bot:getEquipID(slot)
            local leave = not full and worn ~= 0 and (slot == K.RANGED or slot == K.AMMO)
            if worn ~= id and not leave then
                local loc = whereIs(bot, id)
                if loc ~= nil then
                    pcall(bot.equipItem, bot, id, loc, slot)
                end

                -- (none, or its only copy is worn in another slot: a second ring, a second earring)
                if bot:getEquipID(slot) == id then
                    changed = true
                else
                    missing = missing + 1
                end
            end
        end
    end

    return changed, missing
end

-----------------------------------
-- its automaton: the squad setup of the mate (squad_puppet.lua PU.record), asked by bots_pets.lua before it would fit
-- a bot's own build. True when it was taken care of here.
-----------------------------------
local fitted = {} -- [bot id] = what its automaton was last built from

-- the squad setup of the mate this character is: its owner and the record (squad_puppet.lua PU.record: frame, head, attach,
-- maneuvers as elements 1-8); nil when it is no squad mate's character, or its owner is not here
K.puppet = function(bot)
    local id = bot:getID()
    local mateId = type(R.mateOf) == 'function' and R.mateOf(id) or nil
    local ownerId = type(R.ownerOf) == 'function' and R.ownerOf(id) or nil
    if not mateId or not ownerId or type(SQUAD_PUPPET) ~= 'table' or type(SQUAD_PUPPET.record) ~= 'function' or
        type(R.mateRow) ~= 'function'
    then
        return nil
    end

    local owner = GetPlayerByID(ownerId)
    local mate = owner and R.mateRow(ownerId, mateId, nil) or nil
    if not owner or not mate then
        return nil
    end

    local okR, rec = pcall(SQUAD_PUPPET.record, owner, mate)
    if not okR or type(rec) ~= 'table' then
        return nil
    end

    return owner, rec
end

K.automaton = function(bot)
    local id = bot:getID()
    local _, rec = K.puppet(bot)
    if type(BotSetAttachments) ~= 'function' or rec == nil or type(rec.frame) ~= 'string' or type(rec.head) ~= 'string' then
        return false
    end

    local built = rec.built or (rec.frame .. '|' .. rec.head .. '|' .. table.concat(rec.attach or {}, ','))
    if fitted[id] == built then
        return true
    end

    local frame, head = string.upper(rec.frame), string.upper(rec.head)
    local frameId, headId = xi.automaton.frame[frame], xi.automaton.head[head]
    if not frameId or not headId then
        return false
    end

    for _, item in ipairs({ frame .. '_FRAME', head .. '_HEAD' }) do
        if xi.item[item] and not bot:hasAttachment(xi.item[item]) then
            bot:unlockAttachment(xi.item[item])
        end
    end

    if bot:getAutomatonFrame() ~= frameId then
        bot:setAutomatonFrame(frameId)
    end

    if bot:getAutomatonHead() ~= headId then
        bot:setAutomatonHead(headId)
    end

    local list = {}
    for i, item in ipairs(rec.attach or {}) do
        list[i] = item
        if not bot:hasAttachment(item) then
            bot:unlockAttachment(item)
        end
    end

    BotSetAttachments(id, list, 12)
    fitted[id] = built
    return true
end

-----------------------------------
-- (2026-12-11, the owner: option c) world level 3: its owner pays for its job supplies. When it cannot afford its next
-- stack of ammunition or tools (bots_live_fixes.lua L.supplyNeed: what it lacks, its keep-back included), that much
-- goes from the owner's purse to it; it buys them itself in town, as any bot player. -> gil handed over
-----------------------------------
local short = {} -- [bot id] = os.time() its owner was last told it could not pay

K.allowance = function(bot, owner)
    -- (2026-12-11, the owner: D3) a world switch, off by default: a recruit uses what is in its bags
    if not K.levelThree() or not owner or type(R.allowanceOn) ~= 'function' or not R.allowanceOn() then
        return 0
    end

    local okL, L = pcall(require, 'modules/custom/lua/bots_live')
    if not okL or type(L) ~= 'table' or type(L.supplyNeed) ~= 'function' then
        return 0
    end

    local okN, need = pcall(L.supplyNeed, bot)
    local gil = (okN and type(need) == 'table') and math.min(tonumber(need.gil) or 0, K.ALLOWANCE_MAX) or 0
    if gil <= 0 then
        return 0
    end

    local id = bot:getID()
    local what = need.what == 'ammo' and 'ammunition' or 'ninja tools'
    if (tonumber(owner:getGil()) or 0) < gil or owner:delGil(gil) ~= true then
        if os.time() - (short[id] or 0) >= K.SHORT_TELL_S then
            short[id] = os.time()
            tell(owner, string.format('%s needs %d gil for its %s, and you do not have it.', bot:getName(), gil, what))
        end

        return 0
    end

    bot:addGil(gil)
    short[id] = nil
    tell(owner, string.format('%s: %d gil from you for its %s.', bot:getName(), gil, what))
    return gil
end

-----------------------------------
-- called by squad_recruits.lua
-----------------------------------
local told = {} -- [bot id] = true: its owner was told once that its bag is full
local dressed = {} -- [bot id] = true: the mate has an outfit for its job, so the bots' own dressing keeps off

-- (Squadmates V2 step 5, design 3.3) the "Gear" perk: one collection worn by many (issued copies). Off: one item, one
-- wearer, as at level 3: nothing is issued, what was issued goes back, and it wears what it carries.
K.sharedGear = function(bot)
    local v2 = rawget(xi, 'v2')
    if type(v2) ~= 'table' or type(v2.member) ~= 'table' or type(v2.member.perk) ~= 'function' then
        return true -- (a server without the V2 folder: as before)
    end

    return v2.member.perk(bot, 'sharedGear') == true
end

-- after its row was put on it (why 'apply': its log in or a job change) and at each look ('sync')
-- (2026-12-12, the owner: "it must be enough that the player visited a town") the owner was in a town since this was last
-- asked (SQUAD_TOWN_AT, squad_town.lua): the Rare items it used up can come again ([RX] marks, as after its own visit)
K.TOWN_VAR = '[Recruit]TownAt'
K.townVisit = function(bot, owner)
    local at = owner and tonumber(owner:getCharVar('SQUAD_TOWN_AT')) or 0
    if at == 0 or bot:getCharVar(K.TOWN_VAR) == at then
        return false
    end

    bot:setCharVar(K.TOWN_VAR, at)
    local okV, vars = pcall(bot.getCharVarsWithPrefix, bot, '[RX]')
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        bot:setCharVar(name, 0)
    end

    return true
end

local ownerDresses = nil -- (below)
local worn = {} -- [bot id] = the outfit of its last look (K.list): another one is put on whole, the ranged slots too

K.list = function(want)
    local parts = {}
    for slot = 0, 15 do
        parts[#parts + 1] = want[slot] or 0
    end

    return table.concat(parts, ',')
end

-- (2026-12-12) its level just changed (bots.lua: a level up, a Level Sync that began, moved or ended): dressed now, not at the next
-- look. -> false while it has to wait for the fight to end
K.now = function(bot)
    if not ownerDresses(bot) or type(R.mateRow) ~= 'function' or type(R.mateOf) ~= 'function' then
        return true
    end

    local engaged = bot:isEngaged()
    if engaged and bot:getEquipID(0) ~= 0 then
        return false
    end

    local id = bot:getID()
    local mateId, ownerId = R.mateOf(id), R.ownerOf(id)
    local owner = ownerId and GetPlayerByID(ownerId) or nil
    local mate = owner and mateId and R.mateRow(ownerId, mateId) or nil
    if mate then
        K.dress(bot, owner, { name = bot:getName() }, mate, 'apply')
    end

    return not engaged
end

K.pass = function(bot, owner, e, mate, why)
    local id = bot:getID()
    -- (2026-12-12, the owner) its ammunition, ninja tools and cards: used up or not (battleutils.cpp HasFreeSupplies)
    bot:setLocalVar('SQUAD_FREE_SUPPLIES', K.freeSupplies(bot) and 1 or 0)
    local v2 = rawget(xi, 'v2')
    if type(v2) == 'table' and type(rawget(v2, 'ammo')) == 'table' then
        pcall(v2.ammo.restore, bot) -- (a rule's ammunition left on after a zone change)
    end

    -- (2026-12-12, the owner) gear given to it before a trade unlocked it for the squad: unlocked now, once
    if type(v2) == 'table' and type(rawget(v2, 'items')) == 'table' and type(v2.items.oldGear) == 'function' then
        local okG, whyG = pcall(v2.items.oldGear, bot, owner)
        if not okG then
            print(string.format('[recruits] gear given earlier: %s', tostring(whyG)))
        end
    end

    -- (2026-12-11) its free food, before the outfit (which returns early on some paths)
    local okF, whyF = pcall(K.food, bot, owner, mate)
    if not okF then
        print(string.format('[recruits] kit food: %s', tostring(whyF)))
    end

    -- (2026-12-12) its juice, medicine and other items (K.supplies)
    local okS, whyS = pcall(K.supplies, bot, owner, mate)
    if not okS then
        print(string.format('[recruits] kit supplies: %s', tostring(whyS)))
    end

    -- (Squadmates V2 step 3) its settings are read from its card; leftovers under the character id go home once a stay
    if bot:getLocalVar('[Recruit]KitVars') == 0 then
        K.settingsHome(owner, id, mate.id)
    end

    bot:setLocalVar('[Recruit]KitVars', 1)
    K.townVisit(bot, owner)
    return K.dress(bot, owner, e, mate, why)
end

-- the ammunition K.reload (below) puts on again when the slot is empty, and the one its outfit last had
local loaded = {} -- [bot id] = { item id, the ranged weapon it was worn with }
local carded = {} -- [bot id] = item id

-- A full look can fail to replace the previous stack. Normally a quiet
-- look leaves both ranged slots alone for pulls. Allow one more attempt
-- only if the old stack, weapon and requested ammunition still match.
local retryStack = {}
local function retryAmmo(bot, want, full)
    local id, ammoId = bot:getID(), want[K.AMMO]
    local pending = retryStack[id]
    retryStack[id] = nil
    if (not full and not pending) or not ammoId or bot:getLocalVar('SQUAD_AMMO_ON') ~= 0 then
        return false
    end

    local current, weapon = bot:getEquipID(K.AMMO), bot:getEquipID(K.RANGED)
    if current == 0 or current == ammoId or weapon == 0 or weapon ~= want[K.RANGED] then
        return false
    end

    local ammo = xi.v2 and xi.v2.ammo
    if type(ammo) ~= 'table' or type(ammo.carried) ~= 'function' or type(ammo.fits) ~= 'function' or bot:isEngaged() then
        return false
    end

    if full then
        if ammo.carried(bot, ammoId) ~= nil then
            retryStack[id] = { before = current, desired = ammoId, weapon = weapon }
        end
    elseif
        current == pending.before and
        ammoId == pending.desired and
        weapon == pending.weapon and
        ammo.fits(bot, ammoId)
    then
        local loc = ammo.carried(bot, ammoId)
        if loc ~= nil then
            pcall(bot.equipItem, bot, ammoId, loc, K.AMMO)
            return bot:getEquipID(K.AMMO) == ammoId
        end
    end

    return false
end

-- (2026-12-12) its outfit had ammunition and has none any more: you took it off, it is not used up. It comes off (K.wear only
-- puts things on) and stays off, also after a rule's ammunition
local function ammoChosen(bot, want)
    local id = bot:getID()
    local had = carded[id]
    if had and not want[K.AMMO] then
        loaded[id] = nil
        if bot:getLocalVar('SQUAD_AMMO_BASE') == had then
            bot:setLocalVar('SQUAD_AMMO_BASE', 0)
        end

        if bot:getEquipID(K.AMMO) == had then
            pcall(bot.unequipItem, bot, K.AMMO)
        end
    end

    carded[id] = want[K.AMMO]
end

-- its outfit, on its character (K.pass at each look, K.now at once). -> true when something changed
K.dress = function(bot, owner, e, mate, why)
    -- (2026-12-14, gear swaps stage 3) a rule's gear set is on for an action: its gear is left alone until that is over
    if K.swapActing(bot) then
        return false
    end

    local id = bot:getID()
    local last = worn[id]
    -- (2026-12-11) level 3: no issued outfit; what was issued at a free level goes back (the header). (Squadmates V2
    -- step 5) the same with the "Gear" perk off, at any level.
    if K.levelThree() or not K.sharedGear(bot) then
        bot:setLocalVar(K.KIT_AMMO, 0) -- (nothing issued: the bots' own ammunition restock as before)
        local okE, engaged = pcall(bot.isEngaged, bot)
        if not owned(bot) then
            dressed[id] = false
            if okE and engaged then
                return false
            end

            return K.strip(bot) > 0
        end

        -- (2026-12-11, recruits' bags) its owner's things are its own bags: the outfit is put on from them
        dressed[id] = next(K.wanted(mate)) ~= nil
        if okE and engaged and bot:getEquipID(0) ~= 0 then
            return false
        end

        local want = K.layered(bot, owner, mate, K.wearing(bot, mate, owner, true)) -- (its mode's gear set over its outfit)
        dressed[id] = dressed[id] or next(want) ~= nil
        if K.fighting(bot, want) then
            return false
        end

        worn[id] = K.list(want)
        ammoChosen(bot, want)
        local stripped = K.strip(bot) > 0
        local full = why == 'apply' or worn[id] ~= last or bot:getLocalVar('[Recruit]KitJob') ~= mate.mjob
        local changed, missing = K.wear(bot, want, full)
        if full then
            bot:setLocalVar('[Recruit]KitJob', mate.mjob)
            if missing > 0 and not told[id] then
                told[id] = true
                tell(owner, string.format('%s does not carry %d piece%s of its outfit: put %s in its bag (the Bag window).',
                    e.name, missing, missing == 1 and '' or 's', missing == 1 and 'it' or 'them'))
            elseif missing == 0 then
                told[id] = nil
            end
        end

        return retryAmmo(bot, want, full) or stripped or changed
    end

    dressed[id] = next(K.wanted(mate)) ~= nil
    local okE, engaged = pcall(bot.isEngaged, bot)
    if okE and engaged and bot:getEquipID(0) ~= 0 then
        return false
    end

    local want = K.layered(bot, owner, mate, K.wearing(bot, mate, owner, true)) -- (its mode's gear set over its outfit)
    dressed[id] = dressed[id] or next(want) ~= nil
    if K.fighting(bot, want) then
        return false
    end

    worn[id] = K.list(want)
    ammoChosen(bot, want)
    bot:setLocalVar(K.KIT_AMMO, want[K.AMMO] or 0)
    local full = why == 'apply' or worn[id] ~= last or bot:getLocalVar('[Recruit]KitJob') ~= mate.mjob
    local changed, missing = K.outfit(bot, mate, full, owner, want)
    changed = retryAmmo(bot, want, full) or changed
    if full then
        bot:setLocalVar('[Recruit]KitJob', mate.mjob)
    end

    if (missing or 0) > 0 and not told[id] then
        told[id] = true
        -- (2026-12-15, the owner) said as what its owner can do: room in their bag lets it hand over what it holds for them
        tell(owner, string.format('%s has no room for %d piece%s of its outfit: make room in your bag and it hands you what it carries for you.',
            e.name, missing, missing == 1 and '' or 's'))
    elseif missing == 0 then
        told[id] = nil -- (2026-12-15) its outfit is whole again: a bag that fills up later is said again
    end

    return changed
end

-- (2026-12-12, Discord Dragus: a Ranger stopped shooting in the middle of a fight) the worn stack is used up: the game empties
-- the slot (battleutils.cpp RemoveAmmo), and its outfit is put on out of a fight only. So the next stack of the same ammunition it
-- carries goes on at once, in a fight too, while it holds the same ranged weapon. Nothing is issued here. A rule's own ammunition
-- (custom/v2/ammo.lua) goes first while it is asked for; when that is used up, the usual one comes back. -> true when one was put on
K.reload = function(bot)
    if not ownerDresses(bot) then
        return false
    end

    local id, now, ranged = bot:getID(), bot:getEquipID(K.AMMO), bot:getEquipID(K.RANGED)
    local ruled = bot:getLocalVar('SQUAD_AMMO_ON')
    if now ~= 0 then
        local usual = (ruled ~= 0 and now == ruled) and bot:getLocalVar('SQUAD_AMMO_BASE') or now
        local kept = loaded[id]
        if not kept or kept[1] ~= usual or kept[2] ~= ranged then
            loaded[id] = (usual ~= 0 and usedUp(usual)) and { usual, ranged } or nil
        end

        return false
    end

    local kept = loaded[id]
    if not kept or kept[2] ~= ranged or (ruled ~= 0 and os.time() < bot:getLocalVar('SQUAD_AMMO_UNTIL')) then
        return false
    end

    local v2 = rawget(xi, 'v2')
    local ammo = type(v2) == 'table' and rawget(v2, 'ammo') or nil
    local loc
    if type(ammo) == 'table' and type(ammo.carried) == 'function' then
        loc = ammo.carried(bot, kept[1]) -- (only a bag it can wear from)
    else
        loc = whereIs(bot, kept[1])
    end

    if loc == nil then
        return false
    end

    pcall(bot.equipItem, bot, kept[1], loc, K.AMMO)
    return bot:getEquipID(K.AMMO) == kept[1]
end

-- release: its settings back to the mate, its issued gear taken back (when it is in the world)
K.leave = function(id, bot, owner, e)
    local mateId = e.mate or 0
    if owner and mateId ~= 0 then
        K.settingsOut(owner, id, mateId)
    end

    if bot then
        bot:setLocalVar('SQUAD_FREE_SUPPLIES', 0)
        bot:setLocalVar(K.KIT_AMMO, 0)
        K.strip(bot)
        pcall(K.foodBack, bot)
        pcall(K.suppliesBack, bot, owner, mateId) -- (2026-12-12) free items back, yours back to your count
        pcall(K.bagOut, bot, owner) -- (2026-12-15) what it put in its Mog Case for you comes to you (K.bagKeep)
    end

    fitted[id], told[id], dressed[id], worn[id], swaps[id] = nil, nil, nil, nil, nil
    loaded[id], carded[id], retryStack[id] = nil, nil, nil
end

-----------------------------------
-- the bots' own systems leave an enlisted mate's outfit alone, and every recruit has free supplies
-----------------------------------
-- (Squadmates V2 step 3, design 3.2) not "is it a squad mate?" but "who decides what it wears?" (xi.v2.member.control;
-- its owner, for every squad mate's body until autonomy is switched on for it)
pcall(require, 'modules/custom/v2/member')
ownerDresses = function(bot)
    local v2 = rawget(xi, 'v2')
    if type(v2) ~= 'table' or type(v2.member) ~= 'table' or type(v2.member.control) ~= 'function' then
        local ok, id = pcall(bot.getID, bot)
        return ok and type(R.mateOf) == 'function' and R.mateOf(id) ~= nil -- (a server without the V2 folder)
    end

    return v2.member.control(bot, 'gear') == 'owner'
end

local function perkOn(bot, name)
    local v2 = rawget(xi, 'v2')
    if type(v2) ~= 'table' or type(v2.member) ~= 'table' or type(v2.member.perk) ~= 'function' then
        local ok, id = pcall(bot.getID, bot)
        return ok and type(R.isRecruit) == 'function' and R.isRecruit(id) and R.ownerOf(id) ~= nil
    end

    return v2.member.perk(bot, name)
end

-- its owner dresses it and its squad outfit is on it: the bots' own shopping and dressing keep off. A mate with no
-- outfit for its job is dressed by the bots' own lists, as any bot player.
-- (2026-12-11) A recruit that carries its owner's things (owned) is never dressed, stocked or sold for by them either.
local function outfitted(bot)
    return ownerDresses(bot) and (dressed[bot:getID()] == true or owned(bot))
end

-- (2026-12-11, Discord bug report) the meal a Classic squad mate of this card would eat now, free: the food chosen for it
-- (squad_meals.lua, SQUAD_FOOD_<mate id> on its owner) when the owner still has it, else the squad's pick for the
-- character's job and level (squad.lua chooseFood). nil below the food level, with squad food off, or none fits.
K.mealFor = function(bot, owner, mate)
    local okF, food = pcall(require, 'modules/custom/lua/squad_food')
    if
        not okF or
        type(food) ~= 'table' or
        not food.enabled or
        bot:getMainLvl() < (food.minLevel or 11)
    then
        return nil
    end

    local okM, meals = pcall(require, 'modules/custom/lua/squad_meals')
    local pick = okM and type(meals) == 'table' and owner:getCharVar(meals.pickVar(mate.id)) or 0
    if pick ~= 0 then
        local meal = meals.byId(food, pick, owner)
        if meal ~= nil then
            return meal
        end
    end

    local squad = rawget(xi, 'squad')
    if type(squad) ~= 'table' or type(squad.chooseFood) ~= 'function' then
        return nil
    end

    return squad.chooseFood(bot:getMainJob(), bot:getMainLvl())
end

-- what food was issued to this character: { [item id] = how many }
local function foodIssued(bot)
    local out = {}
    local okV, vars = pcall(bot.getCharVarsWithPrefix, bot, K.FOOD_PREFIX)
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        local id = tonumber(string.match(name, '^%[RF%](%d+)$'))
        local n = id and bot:getCharVar(name) or 0
        if n > 0 then
            out[id] = n
        end
    end

    return out
end

-- issued food goes back: as many as were issued and are still there (its own food stays). keep: the item id not to
-- take (the meal it eats now), or nil for all. -> true when something was taken
K.foodBack = function(bot, keep)
    local changed = false
    for id, n in pairs(foodIssued(bot)) do
        if id ~= keep then
            local left = math.min(n, tonumber(bot:getItemCount(id)) or 0)
            for _ = 1, 20 do -- (a stack may sit in more than one bag)
                local loc = whereIs(bot, id)
                if left <= 0 or not loc then
                    break
                end

                local okD, done = pcall(bot.delItem, bot, id, 1, loc)
                if not okD or not done then
                    break
                end

                left = left - 1
            end

            bot:setCharVar(string.format('%s%d', K.FOOD_PREFIX, id), 0)
            changed = true
        end
    end

    return changed
end

-- its free food (world gear levels 1 and 2, the "Supplies" perk): the meal K.mealFor names, filled up to K.FOOD_KEEP; food
-- issued before for another meal goes back. Level 3 or the perk off: nothing is free, issued food goes back.
-- -> true when something was issued or taken back
K.food = function(bot, owner, mate)
    if K.levelThree() or not perkOn(bot, 'supplies') then
        return K.foodBack(bot)
    end

    local meal = K.mealFor(bot, owner, mate)
    local id = meal and tonumber(meal.id) or nil
    local changed = K.foodBack(bot, id)
    if id == nil then
        return changed
    end

    local have = tonumber(bot:getItemCount(id)) or 0
    local add = K.FOOD_KEEP - have
    -- (2026-12-15) a new stack never takes the last K.SUPPLY_ROOM places (room for loot); one it has is filled up
    if add <= 0 or (tonumber(bot:getFreeSlotsCount()) or 0) < (have > 0 and 1 or 1 + K.SUPPLY_ROOM) then
        return changed
    end

    local now = have
    if pcall(bot.addItem, bot, id, add) then
        now = tonumber(bot:getItemCount(id)) or 0
    end

    if now > have then
        -- (what was issued before and is not eaten yet, plus the new ones: the count never grows past what it carries)
        local var = string.format('%s%d', K.FOOD_PREFIX, id)
        bot:setCharVar(var, math.min(bot:getCharVar(var), have) + now - have)
        changed = true
    end

    return changed
end

-----------------------------------
-- (2026-12-12, the owner: the "Supplies" perk makes everything free; world level 3 stays "nothing is free") juice,
-- medicine and the other items a squad mate uses, in its own bag as real items, one model for all of them:
--   * free (levels 1 and 2, the perk on), of what is unlocked for the squad (trade one first: custom/v2/items.lua): a base
--     stock, the juice for its level and Echo Drops when it casts, Antidote, Eye Drops and Holy Water, plus every item one of
--     its "Use item" rules has asked for ([RW]<id>), each kept at K.SUPPLY_KEEP (a Rare one: 1, filled only in a town). Issued items are counted ([RS]<id>) and go back with the perk off, at level 3 and at release.
--   * yours (levels 1 and 2, any perk): what you traded to the squad mate while it was Classic (squad_juice.lua /
--     squad_meds.lua counts on you) is moved into its bag, never copied: the count goes down by what its bag took, and
--     the rest stays for the next pass. Counted ([RT]<id>); what is left goes back to your count at release.
--   * one item from both: yours are used first (the free stock is only filled up to K.SUPPLY_KEEP in all) and yours go
--     back first.
-- The body uses them as any bot does: bots_party.lua P.upkeep (medicine, juice) and its "Use item" rules
-- (gambits_member.lua SQUAD_ITEM_REQUEST, K.supplyFor). Classic squad mates are not changed.
-----------------------------------
K.SUPPLY_PREFIX = '[RS]'  -- bot var [RS]<item id> = how many were issued free and are not used yet
K.MOVED_PREFIX  = '[RT]'  -- bot var [RT]<item id> = how many came from its owner's traded counts
K.WANT_PREFIX   = '[RW]'  -- bot var [RW]<item id> = 1: a "Use item" rule asked for it, kept topped up
K.ISSUED_AT     = 'KIT_ISSUED_'  -- (2026-12-12) bot local var KIT_ISSUED_<item id> = when a free one came (os.time)
K.SUPPLY_HOLD   = 30      -- seconds an issued free item stays for its use before it goes back
K.SPENT_PREFIX  = '[RX]'  -- (2026-12-12) bot var [RX]<item id> = 1: its free Rare one is used; none until its next town
K.SUPPLY_KEEP   = 2       -- free items are filled up again to this many
K.SUPPLY_ROOM   = K.RESERVE -- (2026-12-15) your traded supplies and its food take a new place only while more than
                            -- this many are free: they never take the last K.RESERVE places (room for loot)
K.SUPPLY_STACK  = 12      -- items are added at most this many at a time
K.SUPPLY_BATCH  = 20      -- the same upper bound in both directions
K.MEDS_BASE     = { 4148, 4150, 4154 } -- Antidote, Eye Drops, Holy Water
K.ECHO_DROPS    = 4151                 -- for a character with MP

local function supplyLibs()
    local okM, meds = pcall(require, 'modules/custom/lua/squad_meds')
    local okJ, juice = pcall(require, 'modules/custom/lua/squad_juice')
    return (okM and type(meds) == 'table') and meds or nil, (okJ and type(juice) == 'table') and juice or nil
end

-- the traded count an item belongs to on its owner ([SqM] / [SqJ], squad_meds.lua / squad_juice.lua), or nil
local function countVar(mateId, id)
    local meds, juice = supplyLibs()
    if meds and meds.items[id] then
        return string.format('[SqM]%d:%d', mateId, id)
    elseif juice and juice.items[id] then
        return string.format('[SqJ]%d:%d', mateId, id)
    end
end

-- { [item id] = n } of a bot var prefix
local function marks(bot, prefix)
    local out = {}
    local okV, vars = pcall(bot.getCharVarsWithPrefix, bot, prefix)
    local pattern = '^' .. prefix:gsub('%p', '%%%0') .. '(%d+)$'
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        local id = tonumber(string.match(name, pattern))
        local n = id and bot:getCharVar(name) or 0
        if n > 0 then
            out[id] = n
        end
    end

    return out
end

local function mark(bot, prefix, id, n)
    bot:setCharVar(string.format('%s%d', prefix, id), math.max(0, n))
end

local function carried(bot, id)
    return tonumber(bot:getItemCount(id)) or 0
end

-- n copies out of its bags (not worn ones first): how many went
local function remove(bot, id, n)
    local gone = 0
    for _ = 1, math.min(n, K.SUPPLY_BATCH * K.SUPPLY_STACK) do
        local loc = gone < n and whereIs(bot, id)
        if not loc then
            break
        end

        local okD, done = pcall(bot.delItem, bot, id, 1, loc)
        if not okD or not done then
            break
        end

        gone = gone + 1
    end

    return gone
end

-- up to n copies into its bags: how many came in (what its bags really took). room: free places a new stack must leave
-- (2026-12-15: K.SUPPLY_ROOM for your traded supplies; none for an item a rule asks for, used at once)
local function add(bot, id, n, room)
    local before = carried(bot, id)
    local left = n
    for _ = 1, K.SUPPLY_BATCH do
        if left <= 0 then
            break
        end

        local chunk = math.min(left, K.SUPPLY_STACK)
        local now = carried(bot, id)
        if now == 0 and (tonumber(bot:getFreeSlotsCount()) or 0) < 1 + (room or 0) then
            break
        end

        pcall(bot.addItem, bot, id, chunk)
        local grown = carried(bot, id) - now
        if grown <= 0 then
            break
        end

        left = left - grown
    end

    return carried(bot, id) - before
end

local function isRareItem(id)
    local v2 = rawget(xi, 'v2')
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    return type(IT) == 'table' and IT.isRare(id)
end

-- the marks follow what it really carries: a used item was a free one first, then one of yours
K.supplyCheck = function(bot)
    local free, moved = marks(bot, K.SUPPLY_PREFIX), marks(bot, K.MOVED_PREFIX)
    local ids = {}
    for id in pairs(free) do ids[id] = true end
    for id in pairs(moved) do ids[id] = true end

    for id in pairs(ids) do
        local f, m = free[id] or 0, moved[id] or 0
        local over = f + m - carried(bot, id)
        if over > 0 then
            local df = math.min(f, over)
            if df > 0 and isRareItem(id) then
                mark(bot, K.SPENT_PREFIX, id, 1) -- (2026-12-12) its free Rare one was used: none until its next town
            end
            mark(bot, K.SUPPLY_PREFIX, id, f - df)
            mark(bot, K.MOVED_PREFIX, id, m - math.min(m, over - df))
        end
    end
end

-- (2026-12-12, the owner: trade one first) only what is unlocked for the squad (custom/v2/items.lua) is free
local function unlockedFor(owner, id)
    local v2 = rawget(xi, 'v2')
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    return type(IT) == 'table' and owner ~= nil and IT.why(id) == nil and IT.unlocked(owner, id)
end

-- the body stands in a town (zone type CITY; as bots_inventory.lua)
K.inTown = function(bot)
    local ok, town = pcall(function()
        return bit.band(bot:getZone():getTypeMask(), xi.zoneType.CITY) ~= 0
    end)

    return ok and town == true
end

local function isRare(id)
    local v2 = rawget(xi, 'v2')
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    return type(IT) == 'table' and IT.isRare(id)
end

-- the free stock it should have now: { [item id] = true }, of what is unlocked for its owner's squad
K.supplyBase = function(bot, owner)
    local want = {}
    for _, id in ipairs(K.MEDS_BASE) do
        want[id] = true
    end

    local okMp, maxMp = pcall(bot.getMaxMP, bot)
    if okMp and (tonumber(maxMp) or 0) > 0 then
        want[K.ECHO_DROPS] = true
        local _, juice = supplyLibs()
        local level, drink = bot:getMainLvl(), nil
        for _, tier in ipairs((juice and juice.freeTiers) or {}) do
            if level >= tier.from then
                drink = tier.item
            end
        end

        if drink then
            want[drink] = true
        end
    end

    for id in pairs(marks(bot, K.WANT_PREFIX)) do
        want[id] = true
    end

    for id in pairs(want) do
        if not unlockedFor(owner, id) or (isRare(id) and carried(bot, id) == 0) then
            want[id] = nil -- (a Rare one: kept only while an issued one is still unused)
        end
    end

    return want
end

-- one free item filled up to K.SUPPLY_KEEP (what it carries counts, yours too): true when some came in
K.supplyIssue = function(bot, id)
    -- (2026-12-12, the owner, second model) never kept in its bag: issued when a rule or a /p asks (K.supplyFor), used at
    -- once, then none until its next town ([RX]; K.supplies clears it there). One slot is enough: it is used at once.
    local rare = isRare(id)
    if rare and bot:getCharVar(K.SPENT_PREFIX .. id) > 0 then
        return false
    end

    local have = carried(bot, id)
    local need = 1 - have -- (2026-12-12: one, used at once; one free slot is enough)
    if need <= 0 or (have == 0 and (tonumber(bot:getFreeSlotsCount()) or 0) < 1) then
        return false
    end

    local came = add(bot, id, need)
    if came > 0 then
        bot:setLocalVar(K.ISSUED_AT .. id, os.time())
        mark(bot, K.SUPPLY_PREFIX, id, bot:getCharVar(K.SUPPLY_PREFIX .. id) + came)
    end

    return came > 0
end

-- free items go back (yours stay): every one, or those not in keep ({ [id] = true }). -> true when some went
K.supplyFreeBack = function(bot, keep)
    K.supplyCheck(bot)
    local moved, changed = marks(bot, K.MOVED_PREFIX), false
    for id, n in pairs(marks(bot, K.SUPPLY_PREFIX)) do
        if not (keep and keep[id]) then
            local gone = remove(bot, id, math.min(n, math.max(0, carried(bot, id) - (moved[id] or 0))))
            mark(bot, K.SUPPLY_PREFIX, id, n - gone)
            changed = changed or gone > 0
        end
    end

    if not keep then
        for id in pairs(marks(bot, K.WANT_PREFIX)) do
            mark(bot, K.WANT_PREFIX, id, 0)
        end
    end

    return changed
end

-- your traded juice and medicine into its bag (levels 1 and 2): never copied. -> true when some moved
K.supplyMoveIn = function(bot, owner, mate)
    if not owner or not mate or not mate.id or K.levelThree() then
        return false
    end

    local meds, juice = supplyLibs()
    local changed = false
    for _, lib in ipairs({ meds or false, juice or false }) do
        if lib and type(lib.stock) == 'function' then
            for id, n in pairs(lib.stock(owner, mate.id) or {}) do
                local var = countVar(mate.id, id)
                if var and n > 0 then
                    local came = add(bot, id, n, K.SUPPLY_ROOM)
                    if came > 0 then
                        owner:setCharVar(var, math.max(0, owner:getCharVar(var) - came))
                        mark(bot, K.MOVED_PREFIX, id, bot:getCharVar(K.MOVED_PREFIX .. id) + came)
                        changed = true
                    end
                end
            end
        end
    end

    return changed
end

-- what is left of yours goes back to your count (release). Without its owner the marks stay for the next time.
K.supplyMoveBack = function(bot, owner, mateId)
    if not owner or not mateId or mateId == 0 then
        return false
    end

    K.supplyCheck(bot)
    local changed = false
    for id, n in pairs(marks(bot, K.MOVED_PREFIX)) do
        local var = countVar(mateId, id)
        local gone = var and remove(bot, id, math.min(n, carried(bot, id))) or 0
        if gone > 0 then
            owner:setCharVar(var, owner:getCharVar(var) + gone)
            changed = true
        end

        -- A partial or failed removal must leave the balance marked for a retry.
        mark(bot, K.MOVED_PREFIX, id, n - gone)
    end

    return changed
end

-- each pass (K.pass): the free stock filled up or taken back; your counts moved in only without the perk
-- (2026-12-12, the owner: "with unlimited supply it needs no counter") the perk on: your Classic counts stay yours (any
-- moved in before go back to them), the body lives on the free stock of what is unlocked. The perk off (levels 1-2):
-- your counts move into its bag as before, so it has something to use. Level 3: nothing moved, nothing free.
K.supplies = function(bot, owner, mate)
    K.supplyCheck(bot)
    if K.levelThree() then
        return K.supplyFreeBack(bot)
    end

    if not perkOn(bot, 'supplies') then
        local moved = K.supplyMoveIn(bot, owner, mate)
        return K.supplyFreeBack(bot) or moved
    end

    if K.inTown(bot) then
        for id in pairs(marks(bot, K.SPENT_PREFIX)) do
            mark(bot, K.SPENT_PREFIX, id, 0) -- (2026-12-12) a town: its Rare items can be asked for again
        end
    end

    -- (2026-12-12, the owner: everything on demand) nothing is kept in its bag: a rule or a /p asks (K.supplyFor), one
    -- comes and is used at once. What is left over goes back at this look, unless it came in the last K.SUPPLY_HOLD seconds
    -- (an item use takes a moment).
    local changed = (owner and mate and mate.id) and K.supplyMoveBack(bot, owner, mate.id) or false
    local keep, now = {}, os.time()
    for id in pairs(marks(bot, K.SUPPLY_PREFIX)) do
        if now - bot:getLocalVar(K.ISSUED_AT .. id) < K.SUPPLY_HOLD and unlockedFor(owner, id) then
            keep[id] = true
        end
    end

    return K.supplyFreeBack(bot, keep) or changed
end

-- release: free items back, yours back to your count
K.suppliesBack = function(bot, owner, mateId)
    local a = K.supplyFreeBack(bot)
    local b = K.supplyMoveBack(bot, owner, mateId)
    return a or b
end

-- a "Use item" rule asks for an item it does not carry (gambits_member.lua): with the perk, at levels 1 and 2, it is issued
-- now and kept from then on. -> true when it carries one now
-- (2026-12-12, the owner: option 1) the items of a body's "Use item" rules, when its rules are built (gambits_member.lua
-- M.install): kept topped up from now on, as one a rule asked for ([RW] marks; K.supplyBase keeps only unlocked ones;
-- a Rare one is never kept: it comes when asked, see K.supplyIssue)
K.wantItems = function(bot, ids)
    for _, id in ipairs(ids or {}) do
        if (tonumber(id) or 0) > 0 and bot:getCharVar(K.WANT_PREFIX .. id) == 0 then
            mark(bot, K.WANT_PREFIX, id, 1)
        end
    end
end

K.supplyFor = function(bot, id)
    local v2 = rawget(xi, 'v2')
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    local owner = type(IT) == 'table' and IT.bodyOwner(bot:getID()) or nil
    if K.levelThree() or not perkOn(bot, 'supplies') or not unlockedFor(owner, id) then
        return false
    end

    K.supplyCheck(bot) -- (a Rare one used since the last look counts as spent now)
    mark(bot, K.WANT_PREFIX, id, 1)
    K.supplyIssue(bot, id)
    return carried(bot, id) > 0
end

-- (2026-12-12, the owner: as a Classic squad mate) the "Supplies" perk at world levels 1 and 2 on a map server that has it:
-- ammunition, ninja tools and cards are not used up, so no tools or cards lie in its bag
K.freeSupplies = function(bot)
    return type(rawget(_G, 'SquadAmmoEngine')) == 'function' and not K.levelThree() and perkOn(bot, 'supplies') == true
end

-- a stack of ammunition a rule or a /p asks for (custom/v2/ammo.lua, which checked that your squad may wear it). Marked as
-- issued ammunition: K.outfit takes it back at the first look out of combat. -> true when it came
K.ammoFor = function(bot, id)
    if not K.freeSupplies(bot) or (tonumber(bot:getFreeSlotsCount()) or 0) < 1 then
        return false
    end

    local ok, done = pcall(bot.addItem, bot, id, isRare(id) and 1 or K.AMMO_STACK)
    if not ok or done == false then
        return false
    end

    bot:setCharVar(K.GEAR_PREFIX .. id, 2)
    return true
end

-- (2026-12-12) its free Rare item is used up: none until its next town
K.rareSpent = function(bot, id)
    K.supplyCheck(bot)
    return isRare(id) and bot:getCharVar(K.SPENT_PREFIX .. id) > 0
end

-- (2026-12-15, the owner: mate inventory) levels 1 and 2 with the "Supplies" perk off: nothing is free, so no field top-up
-- (bots_live_fixes.lua L.fieldTopUp), and in a town it still buys its ammunition and ninja tools with its own gil
-- (bots_live_inventory.lua; no ranged weapon, no gear, no scrolls)
K.buysSupplies = function(bot)
    return K.kitBag(bot) and not perkOn(bot, 'supplies')
end

-----------------------------------
-- (2026-12-15, Discord Syfin: "No shop would take what I have, and my auction listings are full"; the owner: mate inventory
-- must be right) At world levels 1 and 2 nobody can reach a mate body's bag, so it is kept here (K.bagKeep), at each pass
-- while it is in its owner's party (squad_recruits.lua step). K.RESERVE places stay free for loot and supplies:
--   a) its stacks merged (bots_stack.lua) and issued pieces into its wardrobes (K.tidyIssued);
--   b) what carries no kit mark goes to its owner while the owner has a free place: from its inventory, its Mog Wardrobes
--      1-7 and what it put in its Mog Case. Never a worn or busy item, an issued one ([RG]), its food ([RF]), its supplies
--      ([RS] [RT] [RW]), its outfit's ammunition, INV.NEVER (linkshells, seals ...), a Rare one its owner holds. With the
--      "Gear" perk off it wears what it carries, so its gear stays: only the rest goes.
--   c) still K.RESERVE free or fewer (a new stack of food or supplies needs one more): what an NPC buys (not Rare, not Ex) is sold in place at the shop price, the gil to its
--      owner; what no shop takes goes in its Mog Case (BotMoveItem; [RC] marks), back to its owner when there is room or
--      at release (K.bagOut);
--   d) still fewer than K.HARD_MIN free: cheap junk (K.TRASH_MAX gil the stack at most; never gear, Rare, Ex or NO_SALE) is
--      thrown away.
-- This replaces the bots' own keep rules and sell trips for a mate body, and the hand-back of pool wins (watchLoot / giveWon).
-----------------------------------
local deepAt, fullTold = {}, {} -- [bot id] = os.time() of its last look in its wardrobes / of "it has things for you"

local function itemName(id)
    local ok, name = pcall(function()
        return GetReadOnlyItem(id):getName()
    end)

    return (ok and type(name) == 'string') and string.gsub(name, '_', ' ') or string.format('item %d', id)
end

-- what an item is: { rare, ex, nosale, linkshell, gear, usable, skill }
local function itemInfo(id)
    local info = { rare = false, ex = false, nosale = false, linkshell = false, gear = false, usable = false, skill = 0 }
    pcall(function()
        local item = GetReadOnlyItem(id)
        local f = tonumber(item:getFlag()) or 0
        local F = xi.itemFlag or {}
        local function has(flag)
            return flag ~= nil and bit.band(f, flag) ~= 0
        end

        info.rare, info.ex, info.nosale, info.linkshell = has(F.RARE), has(F.EXCLUSIVE), has(F.NO_SALE), has(F.LINKSHELL)
        local T = xi.itemType or {}
        info.gear = (T.ARMOR ~= nil and item:isType(T.ARMOR)) or (T.WEAPON ~= nil and item:isType(T.WEAPON)) or false
        info.usable = (T.USABLE ~= nil and item:isType(T.USABLE)) or false
        info.skill = tonumber(item:getSkillType()) or 0
    end)

    return info
end

-- (2026-12-16, the owner's test on DEV r176: Mira handed over her Shihei and ninja tools) what a job uses up, whatever job
-- the mate has now: Shihei and every ninja tool (the tool of each ninjutsu, spells 318-354), the Corsair's cards, the
-- medicines and juices the squad hands out, and arrows, bolts, bullets and anything thrown. Kept, never handed out.
local AMMO_SKILLS = { [25] = true, [26] = true, [27] = true } -- archery, marksmanship, throwing
local supplySet
local function jobSupply(id, info)
    if info and AMMO_SKILLS[info.skill or 0] then
        return true
    end

    if supplySet == nil then
        supplySet = {}
        local I = xi.item or {}
        if I.SHIHEI then
            supplySet[I.SHIHEI] = true
        end

        for spell = 318, 354 do
            pcall(function()
                local tool = tonumber(GetSpell(spell):getMPCost()) or 0
                if tool > 0 then
                    supplySet[tool] = true
                end
            end)
        end

        for _, name in ipairs({ 'FIRE_CARD', 'ICE_CARD', 'WIND_CARD', 'EARTH_CARD', 'THUNDER_CARD', 'WATER_CARD', 'LIGHT_CARD', 'DARK_CARD' }) do
            if I[name] then
                supplySet[I[name]] = true
            end
        end

        for _, lib in ipairs({ 'squad_meds', 'squad_juice' }) do
            local ok, L = pcall(require, 'modules/custom/lua/' .. lib)
            for itemId in pairs((ok and type(L) == 'table' and type(L.items) == 'table') and L.items or {}) do
                supplySet[itemId] = true
            end
        end
    end

    return supplySet[id] == true
end
K.jobSupply = function(id)
    return jobSupply(id, itemInfo(id))
end

-- one bag's items: { id, slot, qty, container, busy } (gil and worn or busy items are marked busy)
local function bagRows(bot, container)
    local out = {}
    local inv = xi.inv and xi.inv.INVENTORY or 0
    local free = xi.itemState and xi.itemState.FREE or 0
    local ok, items = pcall(bot.getItems, bot, container)
    for _, it in ipairs((ok and type(items) == 'table') and items or {}) do
        local okR, r = pcall(function()
            local id, slot = it:getID(), it:getSlotID()
            if not id or id == 0 or id == 65535 or slot == nil or (container == inv and slot == 0) then
                return nil
            end

            return { id = id, slot = slot, qty = math.max(1, tonumber(it:getQuantity()) or 1), container = container,
                busy = (tonumber(it:state()) or 0) ~= free }
        end)
        if okR and r then
            out[#out + 1] = r
        end
    end

    return out
end

-- the items the kit keeps on it: { [item id] = true }
local function kitItems(bot)
    local keep = {}
    for id in pairs(K.issued(bot)) do
        keep[id] = true
    end

    for _, prefix in ipairs({ K.FOOD_PREFIX, K.SUPPLY_PREFIX, K.MOVED_PREFIX, K.WANT_PREFIX, K.OWN_PREFIX }) do
        for id in pairs(marks(bot, prefix)) do
            keep[id] = true
        end
    end

    -- (2026-12-15, the owner: no duplicated gear) what its outfit and gear sets need now stays, mark or not
    for id in pairs(K.needNow[bot:getID()] or {}) do
        keep[id] = true
    end

    local ammo = tonumber(bot:getLocalVar(K.KIT_AMMO)) or 0
    if ammo ~= 0 then
        keep[ammo] = true
    end

    local okI, INV = pcall(require, 'modules/custom/lua/bots_inventory')
    for id in pairs((okI and type(INV) == 'table' and type(INV.NEVER) == 'table') and INV.NEVER or {}) do
        keep[id] = true
    end

    return keep
end

local function freeOf(who)
    local ok, n = pcall(who.getFreeSlotsCount, who)
    return ok and tonumber(n) or 0
end

local function caseOf()
    return xi.inv and xi.inv.MOG_CASE or nil
end

-- one row to its owner: on the owner first, then off the body (a failed removal takes it back). -> true when it went
local function handRow(bot, owner, r)
    local okA, added = pcall(owner.addItem, owner, r.id, r.qty)
    if not okA or added == false then
        return false
    end

    local okD, done = pcall(bot.delItemAt, bot, r.id, r.qty, r.container, r.slot)
    if okD and done then
        return true
    end

    pcall(owner.delItem, owner, r.id, r.qty, xi.inv and xi.inv.INVENTORY or 0)
    return false
end

-- what an NPC pays for one, or 0 (xi.shop, as bots_inventory.lua sellRow)
local function npcPrice(bot, id)
    local ok, price = pcall(function()
        return xi.shop.onSellPriceCheck(bot, id, bot:getNation())
    end)

    return (ok and tonumber(price)) or 0
end

local function worthOf(id)
    local ok, p = pcall(function()
        return GetReadOnlyItem(id):getBasePrice()
    end)

    return (ok and tonumber(p)) or 0
end

local function label(r)
    return r.qty > 1 and string.format('%s x%d', itemName(r.id), r.qty) or itemName(r.id)
end

local function listText(names)
    if #names <= 4 then
        if #names <= 1 then
            return names[1] or ''
        end

        return table.concat(names, ', ', 1, #names - 1) .. ' and ' .. names[#names]
    end

    return string.format('%s and %d more', table.concat(names, ', ', 1, 3), #names - 3)
end

-- may this row leave it? (not the kit's, not worn or busy, not a linkshell)
-- (2026-12-16, the owner's test on DEV r176: its starting gear, a Ninja's tools and an Ex item were handed over) only loot
-- and gifts leave it: never gear (it goes to its wardrobes: gearToWardrobes), never an Ex item, never what a job uses up
-- (jobSupply). Food, medicines and scrolls (usable items) are not handed to you either; forRoom: when its bag is short of
-- room they may be sold or put away like loot.
local function loose(r, keep, ownGear, forRoom)
    -- The starter coupon and Dynamis glass belong to the member, including during a full clean-out.
    if r.busy or keep[r.id] or r.id == xi.item.PERPETUAL_HOURGLASS or r.id == xi.item.ADVENTURER_COUPON then
        return false
    end

    local info = itemInfo(r.id)
    r.info = info
    if info.linkshell or info.gear or info.ex or jobSupply(r.id, info) then
        return false
    end

    return forRoom == true or not info.usable
end

-- (2026-12-16) gear it carries that the kit did not issue (its starting gear, what it bought or won) goes from its inventory
-- to its Mog Wardrobes, as issued pieces do; not arrows, bolts, bullets or anything thrown (they stack and are its job's).
-- -> how many moved
local function gearToWardrobes(bot, rows, limit)
    if type(BotMoveItem) ~= 'function' then
        return 0
    end

    local n = 0
    for _, r in ipairs(rows) do
        if not r.busy then
            local info = itemInfo(r.id)
            if info.gear and not jobSupply(r.id, info) and K.toWardrobe(bot, r.id) then
                n = n + 1
                if limit and n >= limit then
                    return n
                end
            end
        end
    end

    return n
end

-- Only bags maintained by the shared kit may be reorganized. Free bots,
-- personal bags, disabled gear sharing and cosmetic wardrobes are excluded.
K.makeOutfitRoom = function(bot)
    if not K.kitBag(bot) or not K.sharedGear(bot) or K.wardrobeRoom(bot) == 0 then
        return false
    end

    return gearToWardrobes(bot, bagRows(bot, xi.inv.INVENTORY), 1) == 1
end

-- b) what carries no kit mark to its owner. rows: { row, ... } -> names handed
local function handOut(bot, owner, rows, keep, ownGear, done)
    for _, r in ipairs(rows) do
        if freeOf(owner) < 1 then
            return
        end

        if loose(r, keep, ownGear) and not (r.info.rare and owner:hasItem(r.id)) and handRow(bot, owner, r) then
            done.handed[#done.handed + 1] = label(r)
        end
    end
end

-- the Mog Case rows it put there for its owner ([RC] marks)
local function caseRows(bot)
    local case = caseOf()
    if case == nil then
        return {}
    end

    local left, out = marks(bot, K.CASE_PREFIX), {}
    for _, r in ipairs(bagRows(bot, case)) do
        -- A previous version may have marked a personal item for delivery.
        if
            (left[r.id] or 0) >= r.qty and not r.busy and
            r.id ~= xi.item.PERPETUAL_HOURGLASS and r.id ~= xi.item.ADVENTURER_COUPON
        then
            left[r.id] = left[r.id] - r.qty
            out[#out + 1] = r
        end
    end

    return out
end

-- Mog Case items back to its owner while the owner has room. -> names handed
K.caseBack = function(bot, owner, done)
    done = done or { handed = {} }
    for _, r in ipairs(caseRows(bot)) do
        if freeOf(owner) < 1 then
            break
        end

        -- (2026-12-16) never gear, an Ex item or a job's supplies (one put there by r175, before the narrower rule)
        local info = itemInfo(r.id)
        local mayGo = not info.gear and not info.ex and not jobSupply(r.id, info)
        if mayGo and not (info.rare and owner:hasItem(r.id)) and handRow(bot, owner, r) then
            mark(bot, K.CASE_PREFIX, r.id, bot:getCharVar(K.CASE_PREFIX .. r.id) - r.qty)
            done.handed[#done.handed + 1] = label(r)
        end
    end

    return done.handed
end

-- c) and d): room in its inventory when its owner could not take everything. all: the whole inventory (a clean-out)
local function makeRoom(bot, owner, keep, ownGear, all, done)
    local inv = xi.inv and xi.inv.INVENTORY or 0
    local target = K.RESERVE + 1 -- (and one place for its food and your supplies: K.SUPPLY_ROOM)
    local list = {}
    for _, r in ipairs(bagRows(bot, inv)) do
        if loose(r, keep, ownGear, true) then
            r.price = (r.info.rare or r.info.ex or r.info.nosale) and 0 or npcPrice(bot, r.id)
            r.value = (r.price > 0 and r.price or worthOf(r.id)) * r.qty
            list[#list + 1] = r
        end
    end

    table.sort(list, function(a, b)
        return a.value < b.value
    end)

    local purse = tonumber(R.GIL_MAX) or 999999999
    local case = caseOf()
    for _, r in ipairs(list) do
        if not all and freeOf(bot) >= target then
            break
        end

        if r.price > 0 then
            local gil = r.price * r.qty
            if (tonumber(owner:getGil()) or 0) + gil <= purse then
                local okD, gone = pcall(bot.delItemAt, bot, r.id, r.qty, r.container, r.slot)
                if okD and gone then
                    owner:addGil(gil)
                    r.done = true
                    done.gil = done.gil + gil
                    done.sold[#done.sold + 1] = label(r)
                end
            end
        elseif case ~= nil and type(BotMoveItem) == 'function' then
            local okF, room = pcall(bot.getFreeSlotsCount, bot, case)
            if okF and (tonumber(room) or 0) > 0 then
                local okM, moved = pcall(BotMoveItem, bot:getID(), inv, r.slot, case, r.qty)
                if okM and moved == true then
                    mark(bot, K.CASE_PREFIX, r.id, bot:getCharVar(K.CASE_PREFIX .. r.id) + r.qty)
                    r.done = true
                    done.cased[#done.cased + 1] = label(r)
                end
            end
        end
    end

    -- d) the last resort: cheap junk, never gear, Rare or Ex
    for _, r in ipairs(list) do
        if freeOf(bot) >= K.HARD_MIN then
            break
        end

        -- (2026-12-15, code review of r175) never a NO_SALE item either: its base price of 0 is no sign it is junk
        if not r.done and not r.info.gear and not r.info.rare and not r.info.ex and not r.info.nosale and
            worthOf(r.id) * r.qty <= K.TRASH_MAX then
            local okD, gone = pcall(bot.delItemAt, bot, r.id, r.qty, r.container, r.slot)
            if okD and gone then
                done.trashed[#done.trashed + 1] = label(r)
            end
        end
    end
end

local function says(done)
    local parts = {}
    if #done.handed > 0 then
        parts[#parts + 1] = 'hands you the ' .. listText(done.handed)
    end

    if #done.sold > 0 then
        parts[#parts + 1] = string.format('sells the %s for %d gil (yours: your bag is full)', listText(done.sold), done.gil)
    end

    if #done.cased > 0 then
        parts[#parts + 1] = string.format('puts the %s in its Mog Case (yours when you have room)', listText(done.cased))
    end

    if #done.trashed > 0 then
        parts[#parts + 1] = 'throws away the ' .. listText(done.trashed)
    end

    return parts
end

-- (2026-12-15, the owner: what does it cost?) [bot id] = { sig, at }: its inventory and its owner's room at its last whole
-- look. A pass that finds both unchanged does nothing (no char var reads, which go to the database) until K.DEEP_S passed
local lastLook = {}

-- its inventory as one string (item ids and counts) and whether its owner has room: what decides whether a look is needed
local function bagSig(bot, owner, rows)
    local parts = {}
    for _, r in ipairs(rows) do
        parts[#parts + 1] = r.id .. ':' .. r.qty .. (r.busy and 'b' or '')
    end

    table.sort(parts)
    return table.concat(parts, ',') .. '|' .. (freeOf(owner) > 0 and 1 or 0)
end

-- its bag kept, at each pass (squad_recruits.lua step; levels 1 and 2). opts.all: a clean-out of its whole inventory (a
-- recruited bot player's first pass as a mate). -> what was done: { handed, sold, gil, cased, trashed, free }
K.bagKeep = function(bot, owner, opts)
    opts = opts or {}
    local done = { handed = {}, sold = {}, gil = 0, cased = {}, trashed = {}, free = 0 }
    if bot == nil or owner == nil or not K.kitBag(bot) or owned(bot) then
        return done
    end

    local id = bot:getID()
    local inv = xi.inv and xi.inv.INVENTORY or 0
    local now = os.time()
    -- (2026-12-15) nothing changed since its last whole look (its inventory, its owner's room): nothing to do this pass
    local last = lastLook[id]
    if not opts.all and last and now - last.at < K.DEEP_S and last.sig == bagSig(bot, owner, bagRows(bot, inv)) then
        done.free = freeOf(bot)
        done.skipped = true
        return done
    end

    -- a) merged and tidied
    if freeOf(bot) < K.RESERVE then
        local okS, S = pcall(require, 'modules/custom/lua/bots_stack')
        if okS and type(S) == 'table' and type(S.stack) == 'function' then
            pcall(S.stack, bot)
        end
    end

    pcall(K.tidyIssued, bot)
    pcall(gearToWardrobes, bot, bagRows(bot, inv))

    -- b) to its owner: its inventory at each pass, its wardrobes and Mog Case now and then
    local keep = kitItems(bot)
    local ownGear = not K.sharedGear(bot)
    handOut(bot, owner, bagRows(bot, inv), keep, ownGear, done)
    if (opts.all or now - (deepAt[id] or 0) >= K.DEEP_S) and freeOf(owner) > 0 then
        deepAt[id] = now
        for _, c in ipairs(wardrobes()) do
            handOut(bot, owner, bagRows(bot, c), keep, ownGear, done)
        end

        K.caseBack(bot, owner, done)
    end

    -- c) d) its owner could not take it all and its bag is short of room (a clean-out: all that is left)
    -- (2026-12-15, code review of r175) the same mark as a new stack of food or supplies needs (1 + K.SUPPLY_ROOM free): at
    -- exactly K.RESERVE free nothing could come in, and nothing made room
    if opts.all or freeOf(bot) < K.RESERVE + 1 then
        makeRoom(bot, owner, keep, ownGear, opts.all, done)
    end

    done.free = freeOf(bot)
    -- (2026-12-15, the owner: "how does it help the player if they can't reach the bags anyway?") its owner hears only
    -- what they can use: what they were handed, and, while their bag is full, that it holds things for them and that
    -- room in their bag brings them. What it sold, cased or threw away it sorts out itself: printed for the log only.
    if #done.handed > 0 then
        tell(owner, string.format('%s hands you the %s.', bot:getName(), listText(done.handed)))
    end

    local quiet = { handed = {}, sold = done.sold, gil = done.gil, cased = done.cased, trashed = done.trashed }
    local parts = says(quiet)
    if #parts > 0 then
        print(string.format('[recruits] %s %s', bot:getName(), table.concat(parts, ', ')))
    end

    if freeOf(owner) < 1 and now - (fullTold[id] or 0) >= K.FULL_TELL_S then
        local waiting = 0
        for _, r in ipairs(bagRows(bot, inv)) do
            if loose(r, keep, ownGear) then
                waiting = waiting + 1
            end
        end

        waiting = waiting + #caseRows(bot)
        if waiting > 0 then
            fullTold[id] = now
            tell(owner, string.format('%s has %d thing%s for you: make room in your bag and it hands %s over.', bot:getName(),
                waiting, waiting == 1 and '' or 's', waiting == 1 and 'it' or 'them'))
        end
    end

    lastLook[id] = { sig = bagSig(bot, owner, bagRows(bot, inv)), at = now }
    return done
end

-- (2026-12-15) a recruited bot player's first pass as a mate: its old life (materials, auction stock, gear) goes as above,
-- its whole inventory at once. Its auction listings are left as they are. -> true when it ran
K.cleanOut = function(bot, owner)
    if bot:getCharVar(K.CLEAN_VAR) ~= 0 or not K.kitBag(bot) or owned(bot) then
        return false
    end

    K.bagKeep(bot, owner, { all = true })
    bot:setCharVar(K.CLEAN_VAR, 1)
    return true
end

K.forgetBag = function(id)
    deepAt[id], fullTold[id], lastLook[id], K.needNow[id] = nil, nil, nil, nil
end

-- its log out, a dismiss or a release: what it put in its Mog Case for you comes to you (what does not fit stays marked for
-- the next time). released (squad_recruits.lua freeBot only): its next enlistment as a recruited bot player cleans out
-- again. (2026-12-15, code review of r175: cleared at every log out and dismiss, the clean-out ran again each time and sold
-- or cased what was waiting for its owner)
K.bagOut = function(bot, owner, released)
    if owner ~= nil then
        local handed = K.caseBack(bot, owner)
        if #handed > 0 then
            tell(owner, string.format('%s hands you the %s from its Mog Case.', bot:getName(), listText(handed)))
        end
    end

    if released then
        bot:setCharVar(K.CLEAN_VAR, 0)
    end

    K.forgetBag(bot:getID())
end

K.wrap = function()
    -- bots_gear.lua: no shopping, no dressing from its own lists
    local okG, GR = pcall(require, 'modules/custom/lua/bots_gear')
    if okG and type(GR) == 'table' and not GR._recruitKit then
        GR._recruitKit = true
        local quiet = { check = false, equipOwned = 0, catchUp = 0, fillEmpty = 0, weaponFirst = false }
        for name, answer in pairs(quiet) do
            local base = GR[name]
            if type(base) == 'function' then
                GR[name] = function(bot, ...)
                    if outfitted(bot) then
                        return answer
                    end

                    return base(bot, ...)
                end
            end
        end

        local forRole = GR.forRole
        if type(forRole) == 'function' then
            GR.forRole = function(bot, ...)
                if outfitted(bot) then
                    return type(GR.hasWeapon) ~= 'function' or GR.hasWeapon(bot)
                end

                return forRole(bot, ...)
            end
        end
    end

    -- (2026-12-15, the owner: mate inventory) a mate body at levels 1 and 2 with no outfit for its job is still dressed from
    -- what it carries, but buys nothing: its gil is its owner's and its bag the squad's (K.kitBag)
    if okG and type(GR) == 'table' and not GR._mateBag then
        GR._mateBag = true
        local function hasWeapon(bot)
            return type(GR.hasWeapon) ~= 'function' or GR.hasWeapon(bot)
        end

        local noBuy = {
            check = function() return false end,
            catchUp = function() return 0 end,
            weaponFirst = function(bot)
                if not hasWeapon(bot) and type(GR.fillEmpty) == 'function' then
                    GR.fillEmpty(bot) -- (one it carries)
                end

                return hasWeapon(bot)
            end,
            forRole = function(bot) return hasWeapon(bot) end,
        }
        for name, answer in pairs(noBuy) do
            local base = GR[name]
            if type(base) == 'function' then
                GR[name] = function(bot, ...)
                    if K.kitBag(bot) then
                        return answer(bot, ...)
                    end

                    return base(bot, ...)
                end
            end
        end
    end

    -- bots_inventory.lua: an issued piece is kept, never sold or given
    local okI, INV = pcall(require, 'modules/custom/lua/bots_inventory')
    if okI and type(INV) == 'table' and type(INV.addNeeds) == 'function' then
        INV.addNeeds('recruit kit', function(bot)
            local out = {}
            if ownerDresses(bot) then
                for id, kind in pairs(K.issued(bot)) do
                    out[id] = kind == 2 and K.AMMO_STACK or 2
                end
            end

            return out
        end)
    end

    -- (2026-12-11, recruits' bags) what an owned recruit carries is its owner's: no tidying (selling, trashing, storing
    -- in the Mog Safe or Case, where the Bag window does not reach), no giving up for room, no market sales
    -- (2026-12-15, Discord Syfin) and a mate body at levels 1 and 2 (K.squadBag): its bag is kept by K.bagKeep, so no bag-full
    -- question, no sell trip, no auction listings of its own
    if okI and type(INV) == 'table' and not INV._recruitBags then
        INV._recruitBags = true
        local tidy, room, giveable = INV.tidy, INV.makeRoomFor, INV.giveable
        if type(tidy) == 'function' then
            INV.tidy = function(bot, ...)
                if K.squadBag(bot) then
                    return tonumber(bot:getFreeSlotsCount()) or 0
                end

                return tidy(bot, ...)
            end
        end

        if type(room) == 'function' then
            INV.makeRoomFor = function(bot, need, ...)
                if K.squadBag(bot) then
                    return (tonumber(bot:getFreeSlotsCount()) or 0) >= (tonumber(need) or 1)
                end

                return room(bot, need, ...)
            end
        end

        if type(giveable) == 'function' then
            INV.giveable = function(bot, ...)
                if K.squadBag(bot) then
                    return {}
                end

                return giveable(bot, ...)
            end
        end
    end

    local okC, C = pcall(require, 'modules/custom/lua/bots_craft')
    if okC and type(C) == 'table' and not C._recruitBags then
        C._recruitBags = true
        local quietC = {
            sellables = function() return {} end,
            sellPlan = function() return {}, {}, false, {}, {} end,
            hasSellables = function() return false end,
            sellNow = function(bot) return tonumber(bot:getFreeSlotsCount()) or 0, { shopped = 0, shopGil = 0, sold = 0, learned = 0 } end,
        }
        for name, answer in pairs(quietC) do
            local base = C[name]
            if type(base) == 'function' then
                C[name] = function(bot, ...)
                    if K.squadBag(bot) then
                        return answer(bot, ...)
                    end

                    return base(bot, ...)
                end
            end
        end
    end

    -- (2026-12-11, the owner: D5) an enlisted mate at level 3 eats as its squad food settings say (squad_meals.lua:
    -- SQUAD_FOOD_<mate id> the food it was told to eat, SQUAD_FOODM_<mate id> its mode, on its owner)
    local okP, P = pcall(require, 'modules/custom/lua/bots_party')
    if okP and type(P) == 'table' and P.foodRule == nil then
        P.foodRule = function(bot)
            local ok, id = pcall(bot.getID, bot)
            local mateId = ok and type(R.mateOf) == 'function' and R.mateOf(id) or nil
            local ownerId = mateId and type(R.ownerOf) == 'function' and R.ownerOf(id) or nil
            local owner = ownerId and GetPlayerByID(ownerId) or nil
            if not owner then
                return nil
            end

            -- (2026-12-11, Discord bug report) levels 1 and 2: the meal it is issued (K.food), eaten first; the mode is a
            -- level 3 setting, as for a Classic mate
            if not K.levelThree() then
                local okMeal, meal = pcall(K.mealFor, bot, owner, { id = mateId })
                return (okMeal and meal) and { pick = tonumber(meal.id) or 0, mode = 0 } or nil
            end

            return { pick = owner:getCharVar('SQUAD_FOOD_' .. mateId), mode = owner:getCharVar('SQUAD_FOODM_' .. mateId) }
        end
    end

    -- bots_live_fixes.lua: job supplies are free for a recruit (ammunition, ninja tools, cards), in the field too
    -- (bots_live_fixes.lua puts supplyMode on the bot-live module's own table, bots_live.lua). (2026-12-11) Not at
    -- world level 3: there nothing is free, and a recruit buys them ('stocked'), whatever the owner's "!bots supplies".
    local okL, L = pcall(require, 'modules/custom/lua/bots_live')
    if okL and type(L) == 'table' and type(L.supplyMode) == 'function' and not L._recruitKit then
        L._recruitKit = true
        local base = L.supplyMode
        L.supplyMode = function(bot, ...)
            -- (Squadmates V2 step 3) the "Supplies" perk (design 3.3), not "is it a recruit?"
            if perkOn(bot, 'supplies') then
                return K.levelThree() and 'stocked' or 'free'
            end

            return base(bot, ...)
        end
    end

    -- (2026-12-13, Discord blitz: a level 1 hat and body on a mate that was given a cloak) bots_live_keep.lua L.dress puts the
    -- best piece it carries in every slot after a level change and every few minutes. The head slot is empty on purpose under a
    -- cloak: the hat it put there took the cloak off. Its owner dresses it, so this keeps off like bots_gear.lua above.
    if okL and type(L) == 'table' and type(L.dress) == 'function' and not L._recruitDress then
        L._recruitDress = true
        local dress = L.dress
        L.dress = function(bot, ...)
            if outfitted(bot) then
                return 0
            end

            return dress(bot, ...)
        end
    end
end

pcall(K.wrap)

return m
