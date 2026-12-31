-----------------------------------
-- Gambits v2, M2: !gsq, the in-game squad Rule Set editor's server side (XI: Forever Offline).
--
-- The Gambits addon (SQUAD tab) edits a Rule Set locally and talks to this command only to load, save, check and
-- delete. The server stays the authority: it checks every set with squad_rulesets.lua (M1.1), decides who may change
-- what (squad_rulesets_store.lua) and writes squad_rulesets_data.lua. Choosing a set for a mate and applying it use the
-- existing commands (!squad ruleset <slot> <num>, !squad reapply), unchanged.
--
-- Every reply is one chat line "GSQ|<request id>|<kind>|..." that the addon hides. The game's chat message carries at
-- most 150 bytes (GP_SERV_COMMAND_CHAT_STD Mes[150]) and silently cuts the rest, so every reply line is at most
-- REPLY_MAX (140) bytes, framing included; a reply that would be longer is never cut - it becomes an error for that
-- request. Requests (one chat line, at most 128 bytes from the game client; the addon keeps them at 120):
--   ping  <n> [t]                    -> GSQ|n|pong|t|<server time>
--   hello <n>                        -> GSQ|n|hello|4|<max rules>|<max line>|<max x chunks>
--   mates <n>                        -> GSQ|n|mate|slot|mateId|name|JOB|level|SUB or -|chosen set num|out 0/1|sub level or -
--                                       ... GSQ|n|end|count  (version 4: the levels a call uses without Level Sync,
--                                       squad.lua's levelsFor; SUB only once the mate's sub job is unlocked)
--   catm  <n> <slot>                 -> (version 4) the catalog for ONE squad mate, as cat, kinds t c f j s u: j = only the
--                                       job abilities the U13 rules allow it (squad_ability_rules.lua A.reason: level, two-
--                                       hour, main-only, the owner's merits); s = the spells it has by trustutils.cpp's rules
--                                       (group, scroll item, main/sub level, learned when spells come from scrolls); u =
--                                       spells its jobs and levels allow but that are not confirmed (not learned yet, or blue
--                                       magic, which is set when it is called). Normal levels: Level Sync is not applied.
--   list  <n> <JOB>                  -> GSQ|n|set|num|JOB|rules|flags|rev|id|name ... GSQ|n|end|count
--                                       flags: o = yours (editable), m = written by hand (copy only), r = read-only
--   get   <n> <num>                  -> GSQ|n|hdr|num|JOB|flags|rev|id|name, GSQ|n|rule|i|<seg>/<segs>|<part of rule i>
--                                       ..., GSQ|n|end|count  (version 3: a long rule comes in several segments)
--   cat   <n> <JOB> [SUB]            -> GSQ|n|cat|<seq>|<kind>|e1,e2,... (seq 1, 2, ...; kinds t c f j s in this order;
--                                       an entry is never split), GSQ|n|end|<lines>|<t.c.f.j.s entry counts>|<check>
--                                       (check = G.check over every "kind:entry" in order: the addon rejects a catalog
--                                       with a missing, repeated, reordered, cut or changed line)
--   chk   <n> <slot> <num>           -> GSQ|n|chk|i|why ... GSQ|n|end|count   (the mate must be out)
--   rst   <n> <slot>                 -> GSQ|n|rst|row:state:argument:used:target;... GSQ|n|end|count|set|rules|looked
--   w     <token> <seq> <total> <data>  a save in 1..total parts (see below) -> GSQ|token|ack|seq|total, at the end
--                                       GSQ|token|ok|num|rev|id  or  GSQ|token|err|code|text
--   x     <token> <seq> <total> <chunk>  (version 2) the same save as one text stream cut into 1..total chunks at any
--                                       byte: the server joins the chunks in order without a separator. One long rule may
--                                       span chunks, so 32 rules of any valid form fit (at most 64 chunks, 6144 bytes).
--                                       Answers, tokens, retries and expiry are exactly those of w.
--   del   <token> <num> <rev>        -> GSQ|token|ok|num|-|-  or  GSQ|token|err|code|text
--   abort <token>                    -> GSQ|token|aborted
-- (version 5, Gambits WAR/PLD/RDM/WS batch; squad_ws.lua) weapon skill settings per mate and main job:
--   catm  <n> <slot> j               -> as above; the extra word "j" says the addon reads conditions with a job ability
--                                       argument (JA_ON_COOLDOWN:j). Without it they are left out (older addons reject them).
--   wsg   <n> <slot>                 -> GSQ|n|ws|slot|JOB|src|ctl|mode|tp|ws|ltp|lws|out|usable|applied|eng, GSQ|n|end|1
--                                       src c = Custom, d = Squad default (chosen in Gambits), l = no Gambits setting
--                                       (the !squad ws values ltp/lws apply); ctl/mode/tp/ws = the stored setting (kept
--                                       while Squad default is chosen); out 0/1; usable 1/0 = the chosen weapon skill is in
--                                       the called mate's list now, - = not known or Best; applied 1/0 = the called mate
--                                       runs the stored setting, - = not called; eng 1/0 = this map server has the triggers
--   wsl   <n> <slot>                 -> GSQ|n|wsl|id:Name,id:Name,... (as many lines as needed), GSQ|n|end|<lines>|<count>:
--                                       every weapon skill the called mate can use now (err notout when it is not called)
--   wss   <n> <slot> <ctl> <mode> <tp> <ws>  stores the setting for the mate's main job -> the wsg answer
--                                       (ctl 0 = Squad default, 1 = Custom; mode 1-4; tp 1000/1500/2000/3000; ws 0 = Best)
--   wsa   <n> <slot>                 -> puts the stored setting on the called mate now (no new call) -> the wsg answer
-- (version 7, party roles; squad_jobs.lua) who the Rule Sets' Tank/Melee/Mage/Ranged targets mean (!squad partyrole):
--   prl   <n>                        -> GSQ|n|pr|who|name|JOB|level|set|auto|out|live for you (who 0) and each of your squad
--                                       mates (who = slot), then GSQ|n|pm|name|JOB|kind|targets for every OTHER member of
--                                       your party now (kind p = a player character, t = a trust; read-only), GSQ|n|end|count
--                                       set = the stored role (0 auto, 1 tank, 2 melee, 3 mage, 4 ranged); auto = the targets
--                                       the main job alone gives (letters T tank, M melee, C mage, R ranged: PLD "TM"); out
--                                       0/1; live = the role the engine reads now, - when the mate is not out; targets = what
--                                       that member counts as now (its role, else its main job)
--   prs   <n> <who> <role>           -> stores the role of you (who 0) or the mate in that slot of YOUR squad and sets it at
--                                       once (on you, or on the mate when it is out) -> that one pr line, read back; GSQ|n|end|1
-- (alliances, 2026-12-13, cap ally1; squad_rulesets.lua "what a rule may carry beside its conditions") a rule may have 28
-- fields: the 16 of the long form, the gear set and the start set (fields 17 and 18 as upstream's 18-field form, "" = none;
-- v0.4.29), then COND5,ARG5 .. COND8,ARG8, SCOPE and TACTICS. (The 27 fields of before v0.4.29, without the start set, are
-- still read.)
--   SCOPE    "" = the member's own party, "A" = the alliance, "1" / "2" / "3" = that party
--   TACTICS  the tactics the rule is in, joined by ".", then "-" and a name for each it is not in: "air.cleave-burn", "-cleave"
--   FLAGS    may also hold "t" = in turn and "x" = fires on its own (a two-hour "hold 2hr" does not stop), after w, o, e
-- A rule that uses none of these is sent as before (8 to 11 fields, or 16), so an older addon reads every rule it could read
-- before and shows the others as "?" (read-only); an older server refuses the 28 fields, so nothing is saved half.
-- ENEMY_EFFECTS carries its effects joined by "." ("CHAINSPELL.MANAFONT"); ENEMY_WATCH the watchlist's name ("STUN").
--   awd   <n>                        -> the actions whose data reaches past the caster's own party (the editor greys the scope
--                                       out for every other one): GSQ|n|cat|<seq>|<kind>|e1,e2,... kinds f (spell families),
--                                       s (spells), j (job abilities), then GSQ|n|end|<lines>|<f.s.j counts>|<check>, as cat
-- Errors of a request: GSQ|<id>|err|code|text.
-- Save data: part 1 starts with "num,rev,JOB,rules,name;" (num 0 = a new set, rev - for a new set), then rules
-- separated by ';', each "on,TARGET,COND,ARG,COND2,ARG2,kind,NAME,RETRY[,LEVEL[,ID]]" (on 1/0; kind f = best of a spell
-- family, s = a specific spell, j = job ability, r = ranged attack, n = best nuke, b = magic burst - r/n/b without a NAME;
-- LEVEL = the rule's own minimum level, ID = the rule's id when it is not "r<position>"; empty fields allowed). Version 3
-- carries every M1.1 rule form except table arguments ({ main, sub }, flags, ecosystems): such a rule is sent as "?" and
-- the addon keeps it read-only. A part can be sent again (same seq, same data: answered again); the set is checked and
-- written only when all parts are there, once (the same last part again gets the same answer); a save not finished
-- within 120 s is dropped; nothing is written before that.
-- This file only registers the command; it defines no globals.
-----------------------------------
local VERSION      = 12    -- 12 (feedback batch B7-F24, 2026-11-27): the long rule form (16 fields: conditions 3 and 4, a
                           --   subject suffix ".S" / ".E", FLAGS "w" = Wake to act), kind c = burst tier cap, catm "jmfs"
                           --   offers ERASABLE and the target ENEMY_ADD; all of it needs the feedback batch's map server
                           -- 11 (community feedback milestone, 2026-11-25): ENEMY_FAMILY "FAMILY", PARTY_COUNT
                           --   "CMP.n[.STATUS]", ENEMY_COUNT "CMP.n[.hp[.radius]]" (G.decodeCount); offered in catm "jmf"
                           --   as kinds y, p, q; saving them needs the map server that has them (R.engine3Ready)
                           -- 10 (UI milestone): hello carries capability words (G.caps), mates carries the live Rule
                           --   Set state of each mate (fields 13-17). Older editors ignore both.
                           -- 2: x; 3: spells, ranged/nuke/burst, level and id, 140-byte replies; 4: mates sub level, catm;
                           -- 5: weapon skill settings (wsg, wsl, wss, wsa), catm "j", PARTY_LOWEST_HPP, HAS_MP*
                           -- 6 (job expansion): MOD_LT ("m", argument MODIFIER.number), TRIGGER_SELF_ACTION_TARGET, more
                           --   families, abilities and spells of content this server has not enabled are left out
                           -- 7 (party roles): prl, prs
                           -- 8 (Bard song tiers): STATUS / NOT_STATUS may carry "EFFECT.tier" (one song of a song type,
                           --   { effect = 'MARCH', tier = 2 }); a plain "EFFECT" is any tier, as before. Saving such a
                           --   rule needs the map server that reads tiers (squad_rulesets.lua R.tierReady).
                           -- 9 (Bard role targeting): a role target may carry included / excluded roles in the TARGET field,
                           --   "MELEE-TANK" (melee, not tanks), "TANK.CASTER" (tanks or mages); saving needs the map server
                           --   that reads them (R.roleFilterReady). An older server refuses such a target as unknown.
local MAX_LINE     = 120
local MAX_PARTS    = 16    -- w: parts that end on a rule boundary
local MAX_CHUNKS   = 64    -- x: 32 rules of the most complex valid form (~140 bytes each) need about 49 chunks of 93 bytes
local MAX_STREAM   = 6144  -- x: bytes of one save (32 of the most complex valid rules are about 4.5 kB)
local MAX_CHUNK    = 110   -- x: bytes of one chunk
local MAX_DRAFTS   = 64    -- unfinished saves kept in memory at once (all characters; at most 6 kB each)
local DRAFT_SECS   = 120
local REPLY_MAX    = 140   -- bytes of one reply line; the game cuts a chat message after 150
local SPELL_MAX_LV = 75    -- spells offered in the catalog: learnable at this level or below
-- (version 12, F10) c = burstcap: a magic burst of at most tier NAME (a number 1-6)
-- (2026-11-29, cap gaweak) g = gaweak: the best -ga nuke against the enemy's weakness, without a NAME
-- (2026-11-30, cap pact1) p = pact: a Blood Pact of a squad Summoner's avatar, NAME = the pact (squad_summoner.lua S.PACTS)
-- (2026-12-03, cap healer1) e = enweak: the Enspell of the enemy's weakest element, on the mate itself, without a NAME
-- (2026-12-03, cap item1) i = item: "Use item" on the mate itself, NAME = the item (squad_item_rule.lua: ECHO_DROPS, ORANGE_JUICE ...)
-- (Gambits-only plan, cap pet1) t = pet: a pet command of the mate itself, NAME = the command (CALL, FIGHT, HEEL, REWARD, REPAIR,
-- RELEASE, MANEUVER; squad_pet_rule.lua)
-- (Gambits-only plan, cap ws1) w = ws: a weapon skill on the mate's enemy, NAME = BEST or the weapon skill (xi.weaponskill)
-- (2026-12-09, cap smart1) h = curefit: the Cure tier that fits the target's missing HP, without a NAME; a = cleanse: the
-- spell that removes one of the ailments ticked in NAME (a number 1-511, squad_smart.lua S.AILMENTS)
-- (2026-12-26, cap smart3) u = keepbuffs: NAME = the ticked buffs (1-65535, squad_smart.lua S.BUFFS); d = weaken: NAME = the ticked
-- enfeebles + 128 x what to do about resists (S.WEAKEN, S.RESIST)
-- (2026-12-26, cap smart4) l = regenfit: the Regen tier that fits the target's missing HP, without a NAME; q = curagafit: the Curaga
-- tier that NAME hurt members (2-6) need
local ACTIONS      = { f = 'family', j = 'ja', s = 'spell', r = 'ranged', n = 'nuke', b = 'burst', c = 'burstcap', g = 'gaweak', p = 'pact', e = 'enweak', i = 'item',
                       t = 'pet', w = 'ws', h = 'curefit', a = 'cleanse', z = 'erase', u = 'keepbuffs', d = 'weaken', l = 'regenfit', q = 'curagafit', -- (2026-12-12, cap shot1) x = shot: a ranged attack with the ammunition NAME (custom/v2/ammo.lua)
                       k = 'sata', -- (2026-12-12, cap sata1) k = sata: Sneak + Trick Attack, then the weapon skill NAME (BEST or one by name)
                       y = 'rune', -- (2026-12-27, cap rune1) y = rune: Rune to fit, without a NAME (squad_rulesets.lua)
                       x = 'shot' } -- (2026-12-10, cap smart2) z = erase: NAME = the ticked erasable effects (1-32767)
local ACTION_CODE  = { family = 'f', ja = 'j', spell = 's', ranged = 'r', nuke = 'n', burst = 'b', burstcap = 'c', gaweak = 'g', pact = 'p', enweak = 'e', item = 'i',
                       pet = 't', ws = 'w', curefit = 'h', cleanse = 'a', erase = 'z', keepbuffs = 'u', weaken = 'd', regenfit = 'l', curagafit = 'q', shot = 'x', sata = 'k', rune = 'y' }
local NAMED        = { family = true, ja = true, spell = true, burstcap = true, pact = true, item = true, pet = true, ws = true, cleanse = true, erase = true, shot = true, sata = true, keepbuffs = true, weaken = true, curagafit = true }  -- the kinds with a NAME (squad_rulesets.lua ACTION_KINDS)
-- the targets the editor offers (ai.t names; the engine's job groups: TANK = PLD/RUN, CASTER = WHM BLM RDM BRD SMN BLU
-- SCH GEO RUN, MELEE = the melee jobs, RANGED = RNG/COR; PARTY takes the first member in party order that matches;
-- PARTY_LOWEST_HPP the member with the lowest HP% that matches - only with the batch's map server)
-- (version 6) TRIGGER_SELF_ACTION_TARGET: the conditions are checked on the mate itself, the action goes to the enemy
-- ("my HP below 60% -> Drain"); the engine's own target, offered as "Self, act on enemy"
local TARGETS      = { 'SELF', 'PARTY', 'PARTY_LOWEST_HPP', 'TANK', 'CASTER', 'MELEE', 'RANGED', 'TOP_ENMITY', 'TARGET', 'MASTER',
                       'TRIGGER_SELF_ACTION_TARGET' }
-- spell families offered for "Best of family" (only names xi.magic.spellFamily has are sent; the rest of this list stays for
-- older servers' names). (version 6) nukes, dark magic, ninjutsu and songs for the job expansion's jobs.
local FAMILIES     = { 'CURE', 'CURAGA', 'CURA', 'REGEN', 'PROTECT', 'SHELL', 'PROTECTRA', 'SHELLRA', 'HASTE', 'BLINK',
                       'STONESKIN', 'AQUAVEIL', 'REFRESH', 'RAISE', 'RERAISE', 'POISONA', 'PARALYNA', 'BLINDNA', 'SILENA',
                       'STONA', 'VIRUNA', 'CURSNA', 'ERASE', 'ESUNA', 'SACRIFICE', 'AUSPICE', 'DIA', 'BANISH',
                       'BANISHGA', 'HOLY', 'FLASH', 'REPOSE', 'SLOW', 'PARALYZE', 'SILENCE',
                       'PHALANX', 'ENFIRE', 'ENBLIZZARD', 'ENAERO', 'ENSTONE', 'ENTHUNDER', 'ENWATER', 'DISTRACT', 'FRAZZLE',
                       'FIRE', 'BLIZZARD', 'AERO', 'STONE', 'THUNDER', 'WATER', 'FIRAGA', 'BLIZZAGA', 'AEROGA', 'STONEGA',
                       'THUNDAGA', 'WATERGA', 'POISON', 'POISONGA', 'BIO', 'DRAIN', 'ASPIR', 'ABSORB', 'SLEEP', 'SLEEPGA',
                       'BLIND',
                       'UTSUSEMI', 'KATON', 'HYOTON', 'HUTON', 'DOTON', 'RAITON', 'SUITON', 'JUBAKU', 'HOJO', 'KURAYAMI',
                       'DOKUMORI', 'TONKO',
                       'VALOR_MINUET', 'MARCH', 'KNIGHTS_MINNE', 'ARMYS_PAEON', 'MAGES_BALLAD', 'MADRIGAL', 'PRELUDE',
                       'ELEGY', 'FOE_REQUIEM', 'FOE_LULLABY', 'HORDE_LULLABY' }
-- (version 6) families whose every spell belongs to an expansion (sql/spell_list.sql content_tag): left out when that
-- content is off (Cura, Sacrifice, Esuna, Auspice and Repose are Wings of the Goddess spells)
local FAMILY_CONTENT = { CURA = 'WOTG', SACRIFICE = 'WOTG', ESUNA = 'WOTG', AUSPICE = 'WOTG', REPOSE = 'WOTG' }

-- (version 6) luautils::IsContentEnabled in Lua: an empty tag is always on; otherwise ENABLE_<TAG>, unless the server
-- does not restrict content at all
local function contentEnabled(tag)
    if tag == nil or tag == '' then
        return true
    end

    local main = xi and xi.settings and xi.settings.main
    if type(main) ~= 'table' then
        return true -- (no settings to read: as before)
    end

    local function on(v)
        return v == true or (type(v) == 'number' and v ~= 0)
    end

    return on(main['ENABLE_' .. tag]) or not on(main.RESTRICT_CONTENT)
end

-- (version 6) a job ability this server has loaded (abilities of disabled content are not loaded at all, ability.cpp)
local function abilityLoaded(id)
    local get = rawget(_G, 'GetAbility')
    if type(get) ~= 'function' then
        return true -- (no way to tell: as before)
    end

    local ok, a = pcall(get, id)
    return ok and a ~= nil
end

local G = {}  -- exported for the tests only (returned below)
-- (2026-12-25) Scholar, Dancer, Geomancer, Rune Fencer: which are open here, and their data overlay
-- (2026-12-26) asked for by name, and done without where the file cannot be found (the kit's Gambits tests load this
-- file by itself): then the optional jobs are simply closed
local okOptionalJobs, optionalJobs = pcall(require, 'modules/custom/lua/squad_optional_jobs')
if not okOptionalJobs or type(optionalJobs) ~= 'table' then
    optionalJobs =
    {
        LAST           = 22,
        open           = function() return false end,
        openNames      = function() return '' end,
        patchAbilities = function(data) return data end,
        patchSpells    = function(data) return data end,
    }
end
G.contentEnabled, G.abilityLoaded = contentEnabled, abilityLoaded
local unpackList = unpack or table.unpack -- (LuaJIT / Lua 5.4)

local function rulesets()
    local ok, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    return ok and type(R) == 'table' and R or nil
end

-- (version 11, F1/F2) the wire form of the enemy family and count conditions' values:
--   ENEMY_FAMILY  "GOBLIN"                     <-> { family = 'GOBLIN' }
--   PARTY_COUNT   "AT_LEAST.2" / "AT_LEAST.2.ASLEEP"   <-> { cmp = 'AT_LEAST', count = 2, status = 'ASLEEP' }
--   ENEMY_COUNT   "AT_LEAST.3" / "AT_LEAST.3.30" / "AT_LEAST.3.30.10"  <-> { cmp, count, hp_above = 30, radius = 10 }
-- decodeCount returns nil for any other condition (the value is then left as it is), and the raw text for a value it
-- cannot read (the Rule Set check then refuses it with a clear reason).
function G.decodeCount(name, raw)
    if type(raw) ~= 'string' and type(raw) ~= 'number' then
        return nil
    end

    raw = tostring(raw)
    if name == 'ENEMY_FAMILY' then
        return string.match(raw, '^[A-Z][A-Z0-9_]*$') and { family = raw } or raw
    elseif name == 'ENEMY_ECOSYSTEM' or name == 'NOT_ENEMY_ECOSYSTEM' then -- (2026-11-29) "UNDEAD" <-> { ecosystem = 'UNDEAD' }
        return string.match(raw, '^[A-Z][A-Z0-9_]*$') and { ecosystem = raw } or raw
    elseif name == 'IMMUNE_TO' or name == 'NOT_IMMUNE_TO' then -- (2026-12-03) "SLOW" <-> { immunity = 'SLOW' }
        return string.match(raw, '^[A-Z][A-Z0-9_]*$') and { immunity = raw } or raw
    elseif name == 'PARTY_COUNT' then
        local cmp, n, status = string.match(raw, '^([A-Z_]+)%.(%d+)%.?([A-Z0-9_]*)$')
        if cmp == nil then
            return raw
        end

        -- (2026-11-29, cap pchp) "AT_LEAST.3.HPLT40" = 3 or more members below 40% HP
        local hpBelow = string.match(status, '^HPLT(%d+)$')
        if hpBelow ~= nil then
            return { cmp = cmp, count = tonumber(n), hp_below = tonumber(hpBelow) }
        end

        return { cmp = cmp, count = tonumber(n), status = status ~= '' and status or nil }
    elseif name == 'ENEMY_COUNT' then
        local cmp, n, rest = string.match(raw, '^([A-Z_]+)%.(%d+)(.*)$')
        if cmp == nil then
            return raw
        end

        local hp, radius = string.match(rest, '^%.(%d+)%.(%d+)$')
        if hp == nil then
            hp = string.match(rest, '^%.(%d+)$')
            if hp == nil and rest ~= '' then
                return raw
            end
        end

        return { cmp = cmp, count = tonumber(n), hp_above = hp and tonumber(hp) or nil, radius = radius and tonumber(radius) or nil }
    end

    return nil
end

-- the other way: a table value of those conditions -> its text, or nil when it holds anything else
function G.encodeCount(v)
    local function word(x)
        return type(x) == 'string' and string.match(x, '^[A-Z][A-Z0-9_]*$') ~= nil
    end

    local function whole(x)
        return type(x) == 'number' and x == math.floor(x) and x >= 0 and x < 1000
    end

    if v.family ~= nil then
        for key in pairs(v) do
            if key ~= 'family' then
                return nil
            end
        end

        return word(v.family) and v.family or nil
    end

    if v.immunity ~= nil then -- (2026-12-03) IMMUNE_TO / NOT_IMMUNE_TO { immunity = 'SLOW' } <-> "SLOW"
        for key in pairs(v) do
            if key ~= 'immunity' then
                return nil
            end
        end

        return word(v.immunity) and v.immunity or nil
    end

    if v.ecosystem ~= nil then
        for key in pairs(v) do
            if key ~= 'ecosystem' then
                return nil
            end
        end

        return word(v.ecosystem) and v.ecosystem or nil
    end

    local allowed = { cmp = true, count = true, status = true, hp_above = true, radius = true, hp_below = true }
    for key in pairs(v) do
        if not allowed[key] then
            return nil
        end
    end

    if not whole(v.count) or (v.cmp ~= nil and not word(v.cmp)) then
        return nil
    end

    local head = string.format('%s.%d', v.cmp or 'AT_LEAST', v.count)
    if v.hp_below ~= nil then
        if not whole(v.hp_below) or v.status ~= nil or v.hp_above ~= nil or v.radius ~= nil then
            return nil
        end

        return string.format('%s.HPLT%d', head, v.hp_below)
    end

    if v.status ~= nil then
        if not word(v.status) or v.hp_above ~= nil or v.radius ~= nil then
            return nil
        end

        return head .. '.' .. v.status
    end

    if v.radius ~= nil then
        if not whole(v.radius) or (v.hp_above ~= nil and not whole(v.hp_above)) then
            return nil
        end

        return string.format('%s.%d.%d', head, v.hp_above or 0, v.radius)
    elseif v.hp_above ~= nil then
        return whole(v.hp_above) and string.format('%s.%d', head, v.hp_above) or nil
    end

    return head
end

local function store()
    local ok, St = pcall(require, 'modules/custom/lua/squad_rulesets_store')
    return ok and type(St) == 'table' and St or nil
end

local function channel()
    return (xi and xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 0
end

G.REPLY_MAX = REPLY_MAX

-- one reply line. Never cut: a line over REPLY_MAX becomes an error for that request (the addon then fails it cleanly
-- instead of reading part of an answer).
-- (2026-12-15) alliances switched on (squad.lua xi.squad.alliancesOn): off, the editor's lines are the release's
local function alliancesOn()
    return type(xi.squad) == 'table' and type(xi.squad.alliancesOn) == 'function' and xi.squad.alliancesOn()
end

-- (2026-12-16, plans) this player has plans (squad.lua xi.squad.plansOn: the switch on and New squadmates): the cap savenow1,
-- a save that every member running the set takes at once (G.afterSave) and the request pln. Off: the release's editor lines
local function plansOn(player)
    local squad = rawget(xi, 'squad')
    return type(squad) == 'table' and type(rawget(squad, 'plansOn')) == 'function' and squad.plansOn(player) == true
end

function G.reply(player, ...)
    local parts = { 'GSQ' }
    for _, v in ipairs({ ... }) do
        -- (2026-12-15, the owner's client test) a whole number goes out with %d: the server's own tostring writes a negative
        -- whole number as an unsigned one (-1 as 4294967295), so the editor saw Rule Set 4294967295 for a member on the
        -- Stock Alliance set (chosen number -1), never confirmed the choice and then asked for that set
        local text = tostring(v)
        if
            type(v) == 'number' and
            v == math.floor(v) and
            math.abs(v) < 2147483648 and
            alliancesOn() -- (2026-12-15: off, tostring as in the release)
        then
            text = string.format('%d', v)
        end

        parts[#parts + 1] = (string.gsub(text, '[|\r\n]', ' '))
    end

    local line = table.concat(parts, '|')
    local textLast = (parts[3] == 'err' and #parts >= 5) or (parts[3] == 'prob' and #parts >= 4)
    if #line > REPLY_MAX and textLast then
        -- an error's or a set problem's last field is text for the player: shortened (data lines are never shortened).
        -- (2026-12-07) A long problem line was turned into an error, and the addon then never finished loading the list.
        local keep = #parts[#parts] - (#line - REPLY_MAX) - 3
        parts[#parts] = string.sub(parts[#parts], 1, math.max(0, keep)) .. '...'
        line = table.concat(parts, '|')
    end

    if #line > REPLY_MAX then
        print(string.format('[squad] Rule Sets editor: an answer of %d bytes was not sent (at most %d): %s', #line, REPLY_MAX,
            string.sub(line, 1, 60)))
        line = 'GSQ|' .. (parts[2] or '-') .. '|err|toolong|an answer did not fit one chat line'
    end

    -- (2026-12-15) the session record: the editor's error lines whole; at level full every answer by its request word
    local record = rawget(xi, 'record')
    local sess = record ~= nil and next(record.sessions) ~= nil and record.sessions[player:getID()] or nil
    if sess ~= nil and parts[3] == 'err' then
        record.answer(player, line)
    elseif sess ~= nil and sess.level == 2 then
        record.write(sess, 'ans', 'who', 'editor', 'word', parts[2], 'what', parts[3])
    end

    -- (2026-12-18, XIFO app) a line the app's Gambits page asked for is answered to the app, not into the chat
    -- (app_gambits.lua: xi.appGambitsTap says true when it took the line)
    local tap = rawget(xi, 'appGambitsTap')
    if type(tap) == 'function' and tap(player, line) == true then
        return #line
    end

    player:printToPlayer(line, channel())
    return #line
end

-- The catalog check: the same number on both sides, over every "kind:entry" in order (Lua 5.1 and 5.4 give the same)
function G.check(text, h)
    h = h or 7
    for i = 1, #text do
        h = (h * 31 + string.byte(text, i)) % 1000000007
    end

    return h
end

-- The catalog: kinds in order, each as few lines as fit, entries whole: GSQ|id|cat|seq|kind|a,b,c ; then the end line
local CAT_KINDS  = { 't', 'c', 'f', 'j', 's' }
local CATM_KINDS = { 't', 'c', 'f', 'j', 's', 'u' }
local function replyCatalog(player, id, lists, kinds)
    local seq, counts, check = 0, {}, 7
    for _, kind in ipairs(kinds or CAT_KINDS) do
        local items = lists[kind] or {}
        counts[#counts + 1] = #items
        local line = {}
        local budget = REPLY_MAX - #string.format('GSQ|%s|cat|%d|%s|', id, 999, kind)
        local size = 0
        local function flush()
            if #line > 0 then
                seq = seq + 1
                G.reply(player, id, 'cat', seq, kind, table.concat(line, ','))
                line, size = {}, 0
            end
        end

        for _, item in ipairs(items) do
            check = G.check(kind .. ':' .. item .. '\n', check)
            local add = #item + (#line > 0 and 1 or 0)
            if #line > 0 and size + add > budget then
                flush()
                add = #item
            end

            line[#line + 1] = item
            size = size + add
        end

        flush()
    end

    G.reply(player, id, 'end', seq, table.concat(counts, '.'), check)
end

local JOBS = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6, PLD = 7, DRK = 8, BST = 9, BRD = 10, RNG = 11, SAM = 12,
               NIN = 13, DRG = 14, SMN = 15, BLU = 16, COR = 17, PUP = 18,
               DNC = 19, SCH = 20, GEO = 21, RUN = 22 } -- (2026-12-25) optional jobs (squad_optional_jobs.lua)
local function jobName(id)
    for name, value in pairs(JOBS) do
        if value == id then
            return name
        end
    end

    return '-'
end

G.JOBS = JOBS

-- ---------------------------------------------------------------- the rule codec (shared with the addon by design)
local function splitPlain(text, sep)
    local out, start = {}, 1
    while true do
        local at = string.find(text, sep, start, true)
        if not at then
            out[#out + 1] = string.sub(text, start)
            return out
        end

        out[#out + 1] = string.sub(text, start, at - 1)
        start = at + #sep
    end
end

G.splitPlain = splitPlain

local function argValue(text)
    if text == nil or text == '' then
        return nil
    end

    local n = tonumber(text)
    if n ~= nil then
        return n
    end

    return text
end

-- (version 9, Bard role targeting) the TARGET field may carry role filters: "MELEE-TANK" = MELEE, exclude TANK;
-- "TANK.CASTER" = TANK, include CASTER; "MELEE.RANGED-TANK-CASTER". -> target, include list or nil, exclude list or nil;
-- nil for a malformed field (an empty part, a part that is not a name)
function G.splitTarget(token)
    local parts = splitPlain(token or '', '-')
    local head = splitPlain(parts[1], '.')
    for _, list in ipairs({ head, parts }) do
        for i, name in ipairs(list) do
            if (list ~= parts or i > 1) and not string.match(name, '^[A-Z][A-Z_]*$') then
                return nil
            end
        end
    end

    local include, exclude = nil, nil
    for i = 2, #head do
        include = include or {}
        include[#include + 1] = head[i]
    end

    for i = 2, #parts do
        exclude = exclude or {}
        exclude[#exclude + 1] = parts[i]
    end

    return head[1], include, exclude
end

function G.joinTarget(target, include, exclude)
    local text = tostring(target)
    for _, role in ipairs(include or {}) do
        text = text .. '.' .. tostring(role)
    end

    for _, role in ipairs(exclude or {}) do
        text = text .. '-' .. tostring(role)
    end

    return text
end

-- (version 12, 2026-11-27, F22 / F18 / F10) a rule may have 16 fields:
--   on,TARGET,COND,ARG,COND2,ARG2,kind,NAME,RETRY,LEVEL,ID,COND3,ARG3,COND4,ARG4,FLAGS
-- A condition name may end in ".S" (about the mate itself) or ".E" (about the mate's combat target): "MPP_GTE.S". FLAGS:
-- "w" = Wake to act. Kind "c" = a magic burst of at most tier NAME (1-6, squad_rulesets.lua 'burstcap'). A rule that uses
-- any of these is always sent with all 16 fields: an older server refuses the field count, an older addon shows it as
-- "?" (read-only), so neither runs nor edits it without what it does not understand.
-- (2026-12-01) ".T": the one the mate's enemy is attacking (ENEMY_TARGET); an older server refuses the rule
-- (Gambits-only plan, cap pet1) ".P": the mate's own pet (PET); an older server refuses the rule
G.SUBJECT_SUFFIX = { S = 'SELF', E = 'ENEMY', T = 'ENEMY_TARGET', P = 'PET' }
G.SUFFIX_OF = { SELF = 'S', ENEMY = 'E', ENEMY_TARGET = 'T', PET = 'P' }

local function condOf(name, arg)
    if name == nil or name == '' then
        return nil
    end

    -- (2026-12-01) ".O" after the subject letter (or alone): joined to the condition before it by "or" (orPrev)
    local base, suffix, orMark = string.match(name, '^([A-Z][A-Z0-9_]*)%.([SETP]?)(O?)$')
    if base ~= nil and suffix == '' and orMark == '' then
        base, suffix, orMark = nil, nil, nil -- ("NAME.": not a condition this server knows; refused as an unknown name)
    end

    local c = { base or name, argValue(arg) }
    if c[2] == nil then
        c[2] = nil
    end

    if suffix ~= nil and suffix ~= '' then
        c.of = G.SUBJECT_SUFFIX[suffix]
    end

    if orMark == 'O' then
        c.orPrev = true
    end

    return c
end

-- "1,PARTY,HPP_LT,50,,,f,CURE,[,LEVEL[,ID]]" -> a M1.1 rule table, or nil + why
function G.decodeRule(text, index)
    local f = splitPlain(text, ',')
    -- (2026-12-14, gear swaps, cap gearset1) a 17th field: the name of the rule's gear set, "_" for a space ("MP_recovery")
    -- (alliances, cap ally1) the wide form: 28 fields, fields 1 to 18 as upstream's 18-field form ("" = no gear set, no
    -- start set), then conditions 5 to 8, scope, tactics
    -- (2026-12-15) the wide form (alliances) only while they are switched on: off, the release's answer
    if
        not alliancesOn() and
        (#f < 8 or (#f > 11 and #f ~= 16 and #f ~= 17 and #f ~= 18))
    then
        return nil, 'rule ' .. index .. ' has ' .. #f .. ' fields (8 to 11, 16 or 17 expected)'
    end

    if
        #f < 8 or
        (#f > 11 and #f ~= 16 and #f ~= 17 and #f ~= 18 and #f ~= 27 and #f ~= 28)
    then
        return nil, string.format('rule %d has %d fields (8 to 11, 16, 17, 18 or 28 expected)', index, #f)
    end

    -- (v0.4.29) the 27-field wide form of before upstream's 18th field (the start set): read with no start set
    if #f == 27 then
        table.insert(f, 18, '')
    end

    for _, field in ipairs(f) do
        if not string.match(field, '^[%w_%-%.]*$') then
            return nil, 'rule ' .. index .. ' has a character that is not allowed'
        end
    end

    local kind = ACTIONS[f[7]]
    if kind == nil then
        return nil, 'rule ' .. index .. ': the action must be f, s, j, r, n, b, c, g, p, e, i, t, w, h, a, z, x, k, u, d, l or q'
    end

    if f[1] ~= '1' and f[1] ~= '0' then
        return nil, 'rule ' .. index .. ': on must be 1 or 0'
    end

    if f[3] == '' then
        return nil, 'rule ' .. index .. ' needs a condition'
    end

    if NAMED[kind] and f[8] == '' then
        return nil, 'rule ' .. index .. ' needs an action name'
    elseif not NAMED[kind] and f[8] ~= '' then
        return nil, 'rule ' .. index .. ': ' .. kind .. ' takes no name'
    end

    local target, include, exclude = G.splitTarget(f[2])
    if target == nil then
        return nil, 'rule ' .. index .. ': the target must be TARGET, TARGET.ROLE or TARGET-ROLE'
    end

    local action = NAMED[kind] and { kind, f[8] } or { kind }
    if kind == 'burstcap' then
        action = { kind, tonumber(f[8]) }
        if action[2] == nil then
            return nil, 'rule ' .. index .. ': a burst tier cap must be a number'
        end
    elseif kind == 'cleanse' then
        action = { kind, tonumber(f[8]) }
        if action[2] == nil then
            return nil, 'rule ' .. index .. ': Remove ailment needs its ailments as a number'
        end
    elseif kind == 'erase' then
        action = { kind, tonumber(f[8]) }
        if action[2] == nil then
            return nil, 'rule ' .. index .. ': Erase needs its effects as a number'
        end
    elseif kind == 'curagafit' then
        action = { kind, tonumber(f[8]) }
        if action[2] == nil then
            return nil, 'rule ' .. index .. ': Curaga to fit needs how many members must be hurt'
        end
    elseif kind == 'keepbuffs' or kind == 'weaken' then
        action = { kind, tonumber(f[8]) }
        if action[2] == nil then
            return nil, 'rule ' .. index .. ': ' .. (kind == 'weaken' and 'Weaken enemy' or 'Keep buffs up') .. ' needs its spells as a number'
        end
    end

    local rule = { id = 'r' .. index, on = f[1] == '1', target = target, include = include, exclude = exclude,
                   cond = { f[3], argValue(f[4]) }, action = action }
    if f[10] ~= nil and f[10] ~= '' then
        rule.level = tonumber(f[10])
        if rule.level == nil then
            return nil, 'rule ' .. index .. ': level must be a number'
        end
    end

    if f[11] ~= nil and f[11] ~= '' then
        rule.id = f[11]
    end
    if rule.cond[2] == nil then
        rule.cond = { f[3] }
    end

    if f[5] ~= '' then
        rule.cond2 = { f[5], argValue(f[6]) }
        if rule.cond2[2] == nil then
            rule.cond2 = { f[5] }
        end
    end

    -- (version 6, job expansion) MOD_LT carries "MODIFIER.number" ({ mod = 'UTSUSEMI', below = 2 })
    -- (version 8, Bard song tiers) STATUS / NOT_STATUS carry "EFFECT.tier" ({ effect = 'MARCH', tier = 2 })
    -- (version 11, F1/F2) ENEMY_FAMILY carries "FAMILY" ({ family = 'GOBLIN' }); PARTY_COUNT "CMP.n[.STATUS]"
    -- ({ cmp, count, status }); ENEMY_COUNT "CMP.n[.hp[.radius]]" ({ cmp, count, hp_above, radius })
    for _, c in ipairs({ rule.cond, rule.cond2 }) do
        local decoded = c and G.decodeCount(c[1], c[2]) or nil
        if decoded ~= nil then
            c[2] = decoded
        end
    end

    for _, c in ipairs({ rule.cond, rule.cond2 }) do
        if c and c[1] == 'MOD_LT' and type(c[2]) == 'string' then
            local mod, below = string.match(c[2], '^([A-Z][A-Z0-9_]*)%.(%d+)$')
            c[2] = mod and { mod = mod, below = tonumber(below) } or c[2]
        elseif c and (c[1] == 'STATUS' or c[1] == 'NOT_STATUS') and type(c[2]) == 'string' and string.find(c[2], '.', 1, true) then
            local effect, tier = string.match(c[2], '^([A-Z][A-Z0-9_]*)%.(%d+)$')
            if effect == nil then
                return nil, 'rule ' .. index .. ': a song tier must be EFFECT.number'
            end

            c[2] = { effect = effect, tier = tonumber(tier) }
        end
    end

    if f[9] ~= nil and f[9] ~= '' then
        rule.retry = tonumber(f[9])
        if rule.retry == nil then
            return nil, 'rule ' .. index .. ': retry must be a number'
        end
    end

    -- (version 12) the long form: subjects, conditions 3 and 4, flags. Back to the rule's shape: cond / cond2 when that
    -- still says it all (squad_rulesets.lua R.setConds), else conds.
    -- (2026-12-15) an 18th field: the gear set for the start of the cast (rule.gss). The 17th is then empty when the rule has
    -- no set of its own.
    if
        #f == 17 or
        #f == 18 or
        (#f == 28 and (f[17] ~= '' or f[18] ~= ''))
    then
        local okG, Rg = pcall(require, 'modules/custom/lua/squad_rulesets')
        local usable = okG and type(Rg) == 'table' and type(Rg.gearSetName) == 'function'
        local name = string.gsub(f[17], '_', ' ')
        if (f[17] == '' and #f == 17) or (f[17] ~= '' and not (usable and Rg.gearSetName(name))) then
            return nil, 'rule ' .. index .. ': the gear set must be a set\'s name'
        end

        if f[17] ~= '' then
            rule.gs = name
        end

        if #f == 18 or (#f == 28 and f[18] ~= '') then
            local start = string.gsub(f[18], '_', ' ')
            if f[18] == '' or not (usable and Rg.gearSetName(start)) then
                return nil, 'rule ' .. index .. ': the gear set for the start must be a set\'s name'
            end

            rule.gss = start
        end
    end

    if #f >= 16 then
        local list, gap = {}, false
        local pairsOf = { { 3, 4 }, { 5, 6 }, { 12, 13 }, { 14, 15 } }
        if #f == 28 then
            -- (alliances) conditions 5 to 8 (fields 19 to 26; fields 17 and 18 are the gear sets')
            for at = 19, 25, 2 do
                pairsOf[#pairsOf + 1] = { at, at + 1 }
            end
        end

        for _, pair in ipairs(pairsOf) do
            local c = condOf(f[pair[1]], f[pair[2]])
            if c == nil and f[pair[2]] ~= '' then
                return nil, 'rule ' .. index .. ': a value without a condition'
            end

            if c == nil then
                gap = true
            else
                if gap then
                    return nil, 'rule ' .. index .. ': the conditions must come in order (no empty one before another)'
                end

                -- the value forms of the first two conditions (counts, MOD_LT, song tiers) for every one of them
                local decoded = G.decodeCount(c[1], c[2])
                if decoded ~= nil then
                    c[2] = decoded
                elseif c[1] == 'MOD_LT' and type(c[2]) == 'string' then
                    local mod, below = string.match(c[2], '^([A-Z][A-Z0-9_]*)%.(%d+)$')
                    c[2] = mod and { mod = mod, below = tonumber(below) } or c[2]
                elseif (c[1] == 'STATUS' or c[1] == 'NOT_STATUS') and type(c[2]) == 'string' and string.find(c[2], '.', 1, true) then
                    local effect, tier = string.match(c[2], '^([A-Z][A-Z0-9_]*)%.(%d+)$')
                    if effect == nil then
                        return nil, 'rule ' .. index .. ': a song tier must be EFFECT.number'
                    end

                    c[2] = { effect = effect, tier = tonumber(tier) }
                end

                list[#list + 1] = c
            end
        end

        -- (2026-12-05) FLAGS may also hold "o" = Also out of combat ("w", "o", "wo")
        -- (w, o, e in that order, each at most once; e = Refresh early, 2026-12-08)
        -- (alliances) t = in turn, x = fires on its own; only with the 28 fields
        local flagForm = #f == 28 and '^w?o?e?t?x?$' or '^w?o?e?$'
        if string.match(f[16], flagForm) == nil then
            return nil, 'rule ' .. index .. ': unknown flags ' .. f[16]
        end

        local okR, Rs = pcall(require, 'modules/custom/lua/squad_rulesets')
        if not okR or type(Rs) ~= 'table' or type(Rs.setConds) ~= 'function' then
            return nil, 'rule ' .. index .. ': this server cannot read the long rule form'
        end

        Rs.setConds(rule, list)
        rule.wake = string.find(f[16], 'w', 1, true) ~= nil or nil
        rule.ooc = string.find(f[16], 'o', 1, true) ~= nil or nil
        rule.early = string.find(f[16], 'e', 1, true) ~= nil or nil -- (2026-12-08) Refresh early
    end

    -- (alliances, cap ally1) the scope, the tactics gate, "in turn" and "fires on its own"
    if #f == 28 then
        local scopes = { [''] = false, A = 'ALLIANCE', ['1'] = 'PARTY1', ['2'] = 'PARTY2', ['3'] = 'PARTY3' }
        if scopes[f[27]] == nil then
            return nil, string.format('rule %d: the scope must be A, 1, 2, 3 or empty', index)
        end

        rule.scope = scopes[f[27]] or nil
        if f[28] ~= '' then
            local parts = splitPlain(f[28], '-')
            local tin = parts[1] ~= '' and splitPlain(parts[1], '.') or nil
            local tnot = nil
            for i = 2, #parts do
                tnot = tnot or {}
                tnot[#tnot + 1] = parts[i]
            end

            for _, name in ipairs(tin or {}) do
                if not string.match(name, '^[a-z][a-z0-9]*$') then
                    return nil, string.format('rule %d: a tactic name is a lower-case word', index)
                end
            end

            for _, name in ipairs(tnot or {}) do
                if not string.match(name, '^[a-z][a-z0-9]*$') then
                    return nil, string.format('rule %d: a tactic name is a lower-case word', index)
                end
            end

            rule.tactics, rule.notTactics = tin, tnot
        end

        rule.turn = string.find(f[16], 't', 1, true) ~= nil or nil
        rule.free2hr = string.find(f[16], 'x', 1, true) ~= nil or nil
    end

    -- (alliances) ENEMY_EFFECTS carries "EFFECT.EFFECT": a list of names
    for _, c in ipairs(rule.conds or { rule.cond, rule.cond2 }) do
        if type(c) == 'table' and c[1] == 'ENEMY_EFFECTS' and type(c[2]) == 'string' then
            c[2] = splitPlain(c[2], '.')
        end
    end

    return rule
end

-- a M1.1 rule table -> "1,PARTY,HPP_LT,50,,,f,CURE,[,LEVEL[,ID]]", or nil when it has anything the wire cannot carry
-- exactly (a table argument, a field this version does not know, a fraction, an odd value): the addon then shows the
-- rule as "?" and keeps it read-only, so nothing is ever lost by an edit.
local RULE_KEYS = { id = true, on = true, target = true, cond = true, cond2 = true, action = true, retry = true, level = true,
                    include = true, exclude = true, conds = true, wake = true, ooc = true, early = true, -- (version 9: role filters; 12: conds, wake; ooc 2026-12-05)
                    scope = true, tactics = true, notTactics = true, turn = true, free2hr = true, -- (alliances, cap ally1)
                    gs = true, gss = true } -- (gear swaps: the rule's gear set, the 17th field; 2026-12-15 its start set, the 18th)
-- (2026-12-15) the keys above that only alliances use: with alliances switched off a rule with one is not carried, as the
-- release carries no key it does not know
local allyRuleKeys = { scope = true, tactics = true, notTactics = true, turn = true, free2hr = true }
function G.encodeRule(rule, index)
    if type(rule) ~= 'table' or type(rule.action) ~= 'table' or (type(rule.cond) ~= 'table' and type(rule.conds) ~= 'table') then
        return nil
    end

    local on = alliancesOn()
    for key in pairs(rule) do
        if not RULE_KEYS[key] or (allyRuleKeys[key] and not on) then
            return nil
        end
    end

    local kind = ACTION_CODE[rule.action[1] or '']
    if kind == nil or #rule.action ~= (NAMED[rule.action[1]] and 2 or 1) then
        return nil
    end

    if (rule.wake ~= nil and type(rule.wake) ~= 'boolean') or (rule.ooc ~= nil and type(rule.ooc) ~= 'boolean')
        or (rule.early ~= nil and type(rule.early) ~= 'boolean') then
        return nil
    end

    local function word(v)
        return type(v) == 'string' and string.match(v, '^[%w_]+$') ~= nil
    end

    local function whole(v)
        return type(v) == 'number' and v == math.floor(v) and v >= 0 and v < 100000
    end

    local function value(v)
        if v == nil then
            return ''
        elseif whole(v) then
            return string.format('%d', v)
        elseif word(v) then
            return v
        elseif type(v) == 'table' and #v >= 1 and #v <= 3 and next(v, #v) == nil then
            -- (alliances) a plain list of names -> "A.B.C" (ENEMY_EFFECTS); anything else in it: not carried
            for _, name in ipairs(v) do
                if not (word(name) and string.match(name, '%a')) then
                    return nil
                end
            end

            return table.concat(v, '.')
        elseif type(v) == 'table' and word(v.mod) and whole(v.below) then
            -- (version 6) { mod = 'UTSUSEMI', below = 2 } -> "UTSUSEMI.2" (MOD_LT); any other key: not carried
            for key in pairs(v) do
                if key ~= 'mod' and key ~= 'below' then
                    return nil
                end
            end

            return string.format('%s.%d', v.mod, v.below)
        elseif type(v) == 'table' and (v.family ~= nil or v.ecosystem ~= nil or v.immunity ~= nil or v.cmp ~= nil or v.count ~= nil) then
            return G.encodeCount(v) -- (version 11) ENEMY_FAMILY / PARTY_COUNT / ENEMY_COUNT; nil = not carried
        elseif type(v) == 'table' and word(v.effect) and whole(v.tier) and v.tier >= 1 then
            -- (version 8) { effect = 'MARCH', tier = 2 } -> "MARCH.2" (STATUS / NOT_STATUS); any other key: not carried
            for key in pairs(v) do
                if key ~= 'effect' and key ~= 'tier' then
                    return nil
                end
            end

            return string.format('%s.%d', v.effect, v.tier)
        end

        return nil
    end

    -- (version 12) every condition, old shape or conds; each { NAME, arg[, of = SELF|ENEMY|TARGET] }
    local list = type(rule.conds) == 'table' and rule.conds or { rule.cond, rule.cond2 }
    if type(rule.conds) == 'table' and (rule.cond ~= nil or rule.cond2 ~= nil) then
        return nil
    end

    local conds, long = {}, type(rule.conds) == 'table' or rule.wake == true or rule.ooc == true or rule.early == true
    for i = 1, 8 do
        local c = list[i]
        if c ~= nil then
            if type(c) ~= 'table' or not word(c[1]) or #c > 2 then
                return nil
            end

            for k in pairs(c) do
                if k ~= 1 and k ~= 2 and k ~= 'of' and k ~= 'orPrev' then
                    return nil
                end
            end

            local suffix = ''
            if c.of ~= nil and c.of ~= 'TARGET' then
                suffix = G.SUFFIX_OF[c.of] and ('.' .. G.SUFFIX_OF[c.of]) or nil
                if suffix == nil then
                    return nil
                end

                long = true
            end

            -- (2026-12-01) "or" with the condition before: ".O" (".SO", ".EO", ".TO" with a subject)
            if c.orPrev == true then
                suffix = (suffix ~= '' and suffix or '.') .. 'O'
                long = true
            end

            local a = value(c[2])
            if a == nil then
                return nil
            end

            conds[i] = { c[1] .. suffix, a }
        elseif i <= #list then
            return nil
        end
    end

    -- (2026-12-15) 5 to 8 conditions only with alliances switched on: off, 4 as in the release
    local most = 4
    if on then
        most = 8
    end

    if #list > most or conds[1] == nil then
        return nil
    end

    -- (alliances, cap ally1) the 28-field form: more than four conditions, a scope, a tactics gate, "in turn", "fires on its own"
    local scopeCode = { ALLIANCE = 'A', PARTY1 = '1', PARTY2 = '2', PARTY3 = '3' }
    local wide = #list > 4 or rule.scope ~= nil or rule.tactics ~= nil or rule.notTactics ~= nil or rule.turn ~= nil or rule.free2hr ~= nil
    local tacticsText = ''
    if wide then
        if
            (rule.scope ~= nil and scopeCode[rule.scope] == nil) or
            (rule.turn ~= nil and rule.turn ~= true) or
            (rule.free2hr ~= nil and rule.free2hr ~= true)
        then
            return nil
        end

        for _, key in ipairs({ 'tactics', 'notTactics' }) do
            local names = rule[key]
            if names ~= nil then
                if type(names) ~= 'table' or #names == 0 or next(names, #names) ~= nil then
                    return nil
                end

                for _, name in ipairs(names) do
                    if type(name) ~= 'string' or not string.match(name, '^[a-z][a-z0-9]*$') then
                        return nil
                    end
                end

                -- ("air.cleave" for the ones it is in, then "-burn" for each it is not in)
                if key == 'tactics' then
                    tacticsText = table.concat(names, '.')
                else
                    tacticsText = string.format('%s-%s', tacticsText, table.concat(names, '-'))
                end
            end
        end
    end

    local name = NAMED[rule.action[1]] and rule.action[2] or nil
    if rule.action[1] == 'burstcap' then
        name = whole(name) and name >= 1 and name <= 6 and string.format('%d', name) or nil
        if name == nil then
            return nil
        end
    elseif rule.action[1] == 'cleanse' then
        name = whole(name) and name >= 1 and name <= 511 and string.format('%d', name) or nil
        if name == nil then
            return nil
        end
    elseif rule.action[1] == 'erase' then
        name = whole(name) and name >= 1 and name <= 32767 and string.format('%d', name) or nil
        if name == nil then
            return nil
        end
    elseif rule.action[1] == 'curagafit' then
        name = whole(name) and name >= 2 and name <= 6 and string.format('%d', name) or nil
        if name == nil then
            return nil
        end
    elseif rule.action[1] == 'keepbuffs' or rule.action[1] == 'weaken' then
        name = whole(name) and name >= 1 and name <= (rule.action[1] == 'weaken' and 383 or 65535) and string.format('%d', name) or nil
        if name == nil then
            return nil
        end
    end

    local retry, level = value(rule.retry), value(rule.level)
    if retry == nil or level == nil or not word(rule.target)
        or (name ~= nil and not word(name)) or (rule.on ~= nil and type(rule.on) ~= 'boolean')
        or (rule.retry ~= nil and not whole(rule.retry)) or (rule.level ~= nil and not whole(rule.level)) then
        return nil
    end

    local c1, a1 = conds[1][1], conds[1][2]
    local c2, a2 = conds[2] and conds[2][1] or '', conds[2] and conds[2][2] or ''

    local id = ''
    if rule.id ~= nil and rule.id ~= 'r' .. tostring(index or '') then
        if type(rule.id) ~= 'string' or #rule.id > 24 or not string.match(rule.id, '^[%w_%-%.]+$') then
            return nil
        end

        id = rule.id
    end

    -- (version 9) include / exclude: plain lists of role names, carried in the TARGET field ("MELEE-TANK")
    for _, key in ipairs({ 'include', 'exclude' }) do
        local list = rule[key]
        if list ~= nil then
            if type(list) ~= 'table' or #list == 0 then
                return nil
            end

            for k, role in pairs(list) do
                if type(k) ~= 'number' or k < 1 or k > #list or not (type(role) == 'string' and string.match(role, '^[A-Z][A-Z_]*$')) then
                    return nil
                end
            end
        end
    end

    local fields = { rule.on == false and '0' or '1', G.joinTarget(rule.target, rule.include, rule.exclude), c1, a1,
                     c2, a2, kind, name or '', retry }
    -- (2026-12-14, gear swaps) the rule's gear set: always the long form, with the name as a 17th field ("_" for a space)
    local gearSet = nil
    if rule.gs ~= nil then
        if type(rule.gs) ~= 'string' or rule.gs == '' or string.find(rule.gs, '[^%w %-%.]') then
            return nil
        end

        gearSet = string.gsub(rule.gs, ' ', '_')
        long = true
    end

    local startSet = nil -- (2026-12-15) the set for the start of the cast: an 18th field
    if rule.gss ~= nil then
        if type(rule.gss) ~= 'string' or rule.gss == '' or string.find(rule.gss, '[^%w %-%.]') then
            return nil
        end

        startSet = string.gsub(rule.gss, ' ', '_')
        long = true
    end

    if long and not wide then
        -- (version 12) the long form, always all 16 fields
        fields[10], fields[11] = level, id
        fields[12], fields[13] = conds[3] and conds[3][1] or '', conds[3] and conds[3][2] or ''
        fields[14], fields[15] = conds[4] and conds[4][1] or '', conds[4] and conds[4][2] or ''
        fields[16] = (rule.wake == true and 'w' or '') .. (rule.ooc == true and 'o' or '') .. (rule.early == true and 'e' or '')
        fields[17] = gearSet or (startSet and '' or nil)
        fields[18] = startSet
        return table.concat(fields, ',')
    end

    if wide then
        -- (fields 17 and 18: the gear set and the start set, "" for none, as upstream's 18-field form has them)
        fields[10], fields[11] = level, id
        fields[12], fields[13] = conds[3] and conds[3][1] or '', conds[3] and conds[3][2] or ''
        fields[14], fields[15] = conds[4] and conds[4][1] or '', conds[4] and conds[4][2] or ''
        fields[16] = string.format('%s%s%s%s%s', rule.wake == true and 'w' or '', rule.ooc == true and 'o' or '', rule.early == true and 'e' or '',
            rule.turn == true and 't' or '', rule.free2hr == true and 'x' or '')
        fields[17] = gearSet or ''
        fields[18] = startSet or ''
        for i = 5, 8 do
            fields[#fields + 1] = conds[i] and conds[i][1] or ''
            fields[#fields + 1] = conds[i] and conds[i][2] or ''
        end

        fields[27] = rule.scope ~= nil and scopeCode[rule.scope] or ''
        fields[28] = tacticsText
        return table.concat(fields, ',')
    end

    if level ~= '' or id ~= '' then
        fields[#fields + 1] = level
    end

    if id ~= '' then
        fields[#fields + 1] = id
    end

    return table.concat(fields, ',')
end
-- part 1 header "num,rev,JOB,rules,name" -> table or nil + why
-- (r79's Gambits 0.4.22 sent a 6th field, A / N, for "normal attacks" on the set; that setting is the mate's own now, so
-- the field is accepted and not read)
function G.decodeHeader(text)
    local f = splitPlain(text, ',')
    if #f ~= 5 and #f ~= 6 then
        return nil, 'the header needs 5 fields'
    end

    if f[6] ~= nil and f[6] ~= 'A' and f[6] ~= 'N' then
        return nil, 'the header has a bad setting'
    end

    local num, count = tonumber(f[1]), tonumber(f[4])
    if num == nil or num < 0 or num ~= math.floor(num) or count == nil or count < 1 or count ~= math.floor(count) then
        return nil, 'the header has a bad number'
    end

    if JOBS[f[3]] == nil then
        return nil, 'unknown job ' .. f[3]
    end

    if not string.match(f[5], '^[%w_%-]+$') or #f[5] > 24 then
        return nil, 'the name must be 1-24 letters, digits, - or _'
    end

    return { num = num, rev = f[2] ~= '-' and f[2] or nil, job = f[3], count = count, name = (string.gsub(f[5], '_', ' ')) }
end

-- ---------------------------------------------------------------- saves in parts (one draft per player)
local drafts  = {}  -- [character id] = { token, total, parts = { [seq] = data }, at }
local results = {}  -- [character id] = { token, reply = { ... }, at }
G._drafts, G._results = drafts, results
G.now = os.time

local function expire(charId)
    local t = G.now()
    local d = drafts[charId]
    if d and t - d.at > DRAFT_SECS then
        drafts[charId] = nil
    end

    local r = results[charId]
    if r and t - r.at > DRAFT_SECS then
        results[charId] = nil
    end
end

-- Memory bound: drops every expired draft and result (all characters); returns how many unfinished saves remain
local function sweep()
    local t, count = G.now(), 0
    for id, d in pairs(drafts) do
        if t - d.at > DRAFT_SECS then
            drafts[id] = nil
        else
            count = count + 1
        end
    end

    for id, r in pairs(results) do
        if t - r.at > DRAFT_SECS then
            results[id] = nil
        end
    end

    return count
end

G.sweep = sweep

-- (2026-12-11) a position id ("r" and a number) becomes the rule's row number; returns how many changed
function G.renumberIds(rules)
    local changed = 0
    for i, rule in ipairs(rules) do
        if type(rule) == 'table' and type(rule.id) == 'string' and string.match(rule.id, '^r%d+$') and rule.id ~= 'r' .. i then
            rule.id = 'r' .. i
            changed = changed + 1
        end
    end

    return changed
end

-- Builds the edit from all parts: edit | nil, code, why (stream: the chunks of x, joined without a separator)
function G.assemble(parts, total, stream)
    for seq = 1, total do
        if parts[seq] == nil then
            return nil, 'incomplete', 'part ' .. seq .. ' of ' .. total .. ' is missing'
        end
    end

    local text = table.concat(parts, stream and '' or ';', 1, total)
    local items = splitPlain(text, ';')
    local header, why = G.decodeHeader(items[1])
    if header == nil then
        return nil, 'badreq', why
    end

    local rules = {}
    for i = 2, #items do
        if items[i] ~= '' then
            local rule, rwhy = G.decodeRule(items[i], #rules + 1)
            if rule == nil then
                return nil, 'badreq', rwhy
            end

            rules[#rules + 1] = rule
        end
    end

    if #rules ~= header.count then
        return nil, 'incomplete', string.format('%d rules arrived, %d were announced', #rules, header.count)
    end

    -- (2026-12-11, Discord Truth / blitz "id r6 used twice") an id like "r6" only says where the rule once stood: a
    -- shared code carries it, and after a rule is added above it, it clashes with the new row's own number. A rule id
    -- has no use in a fight, so on a save every such id becomes the rule's row number again; other ids are kept.
    G.renumberIds(rules)

    return { op = 'save', num = header.num, rev = header.rev, job = header.job, name = header.name, rules = rules }
end

local function finish(player, token, kind, ...)
    local charId = player:getID()
    local reply = { token, kind, ... }
    results[charId] = { token = token, reply = reply, at = G.now() }
    drafts[charId] = nil
    G.reply(player, unpackList(reply))
end

-- (2026-12-16, review R2/R3) whether the editor of a character asked its last Rule Set with "get <n> <num> h" (Gambits
-- 0.4.55 and later know the rows of alliances). An older editor gets "?" for such a row and G.save puts it back
local heldAware = {} -- [character id] = true / false
G._heldAware = heldAware

-- Writes through squad_rulesets_store.lua; G.save can be replaced by the tests
function G.save(edit, charId)
    local St, R = store(), rulesets()
    if St == nil or R == nil then
        return nil, 'server', 'the Rule Set files are missing on the server'
    end

    -- (2026-12-16) a row of alliances sent by the editor while they are switched off is refused, as the release refused what
    -- it did not know (only a row saved before is held)
    for i, rule in ipairs(edit.op == 'save' and type(edit.rules) == 'table' and type(R.heldRow) == 'function' and edit.rules or {}) do
        if R.heldRow(rule) then
            return nil, 'invalid', string.format('rule %d: %s', i, R.ALLIANCES_OFF_WHY)
        end
    end

    -- (2026-12-16) a save over a set with rows held while alliances are switched off (R.heldRow): the editor never sends them,
    -- so they go back at their old places, waiting for the switch. (review R2) The same for every row of alliances when the
    -- editor did not ask with "h" (an older Gambits got "?" for them), unless it sent such a row itself
    if
        edit.op == 'save' and
        (tonumber(edit.num) or 0) > 0 and
        type(R.heldRow) == 'function' and
        type(edit.rules) == 'table'
    then
        local knows = heldAware[charId] == true
        for _, rule in ipairs(edit.rules) do
            if R.allianceRow(rule) then
                knows = true
            end
        end

        local okL, old = pcall(function()
            return R.load().byNum[tonumber(edit.num)]
        end)

        local kept = 0
        for i, rule in ipairs(okL and old ~= nil and old.rules or {}) do
            if R.heldRow(rule) or (not knows and R.allianceRow(rule)) then
                table.insert(edit.rules, math.min(i, #edit.rules + 1), rule)
                kept = kept + 1
            end
        end

        if kept > 0 then
            local why = 'switched off'
            if R.alliancesOn() then
                why = 'the editor does not show them'
            end

            -- (review R4) they count toward the limit: say so rather than a bare "at most 32 rules"
            if #edit.rules > R.MAX_RULES then
                return nil, 'invalid', string.format('at most %d rules: %d of yours and %d kept that need alliances (%s) count too',
                    R.MAX_RULES, #edit.rules - kept, kept, why)
            end

            G.renumberIds(edit.rules)
            print(string.format('[squad] Rule Sets editor: set %d keeps %d rows that need alliances (%s)', edit.num, kept, why))
        end
    end

    local result, how, why = St.save(edit, charId, R)
    if result == nil then
        return nil, how, why
    end

    if edit.op == 'delete' then
        print(string.format('[squad] Rule Sets editor: character %d deleted set %d (%s)', charId, edit.num, how))
        return { num = edit.num }
    end

    print(string.format('[squad] Rule Sets editor: character %d saved set %d [%s] %s, %d rules (%s)', charId, result.num,
        result.id, result.job, #result.rules, how))
    return result
end

local function part(player, token, seqText, totalText, data, stream)
    local charId = player:getID()
    expire(charId)
    local seq, total = tonumber(seqText), tonumber(totalText)
    if token == nil or not string.match(token, '^%d+$') or seq == nil or total == nil or seq < 1 or seq > total
        or seq ~= math.floor(seq) or total ~= math.floor(total)
        or total > (stream and MAX_CHUNKS or MAX_PARTS) or data == nil
        or (stream and (#data > MAX_CHUNK or not string.match(data, '^[%w_%-%.,;]+$'))) then
        G.reply(player, token or '-', 'err', 'badreq', 'bad save part')
        return
    end

    -- this save was finished already: the same answer again (a lost reply, a retried last part)
    local done = results[charId]
    if done and done.token == token then
        G.reply(player, unpackList(done.reply))
        -- (plans, cap savenow1) and who took the new rules, as said after the first answer (the editor waits for that line)
        if done.now ~= nil then
            G.reply(player, unpackList(done.now))
        end

        return
    end

    local d = drafts[charId]
    if d == nil or d.token ~= token then
        if d == nil and sweep() >= MAX_DRAFTS then
            G.reply(player, token, 'err', 'busy', 'too many unfinished saves on the server; try again in two minutes')
            return
        end

        d = { token = token, total = total, parts = {}, at = G.now(), stream = stream == true, bytes = 0 }  -- a new save replaces an unfinished one
        drafts[charId] = d
    end

    if d.total ~= total or d.stream ~= (stream == true) then
        drafts[charId] = nil
        G.reply(player, token, 'err', 'badreq', d.total ~= total and 'the number of parts changed' or 'w and x parts mixed in one save')
        return
    end

    if stream then
        local old = d.parts[seq]
        if old ~= nil and old ~= data then
            drafts[charId] = nil
            G.reply(player, token, 'err', 'badreq', 'chunk ' .. seq .. ' arrived twice with different data')
            return
        end

        if old == nil then
            d.bytes = d.bytes + #data
            if d.bytes > MAX_STREAM then
                drafts[charId] = nil
                G.reply(player, token, 'err', 'toolong', 'the Rule Set is larger than ' .. MAX_STREAM .. ' bytes')
                return
            end
        end
    end

    d.parts[seq] = data
    d.at = G.now()

    for s = 1, total do
        if d.parts[s] == nil then
            G.reply(player, token, 'ack', seq, total)
            return
        end
    end

    local edit, code, why = G.assemble(d.parts, total, d.stream)
    if edit == nil then
        finish(player, token, 'err', code, why)
        return
    end

    local set, scode, swhy = G.save(edit, charId)
    if set == nil then
        finish(player, token, 'err', scode, swhy)
        return
    end

    local St = store()
    finish(player, token, 'ok', set.num, St and St.rev(set) or '-', set.id)

    -- (2026-12-16, plans: cap savenow1, DESIGN-plan-menu.md "One Save in Gambits") every member that runs the set takes the new
    -- rules where it stands, and the editor is told who: always one now line after the ok (count 0 when nobody runs it)
    if plansOn(player) then
        local okA, count, names = pcall(G.afterSave, player, set)
        if not okA then
            print(string.format('[squad] Rule Sets editor: the members running set %s were not rebuilt: %s', tostring(set.num),
                tostring(count)))
            count, names = 0, {}
        end

        local now = G.nowLine(token, count, names)
        results[charId].now = now
        G.reply(player, unpackList(now))
    end
end

-- ---------------------------------------------------------------- read-only requests
-- (alliances, step A6) the player's party and, in an alliance, its members in the other parties (gambits_member.lua
-- xi.squad.partyWalk, alliance_plans.lua); the second value is { [character id] = party number }
local function partyWalk(player)
    local walk = type(xi.squad) == 'table' and rawget(xi.squad, 'partyWalk') or nil
    if type(walk) == 'function' then
        return walk(player)
    end

    return player:getParty() or {}, {}
end

local function mateOut(player, mateId)
    for _, member in pairs(player:getPartyWithTrusts() or {}) do
        if member:getObjType() == xi.objType.TRUST and member:getLocalVar('SQUAD_ID') == mateId then
            return member
        end
    end

    -- Card IDs and real character IDs are independent counters. Another player can share the
    -- ID of a card, even when that player has Gambits on. Only match the editor itself or a bot.
    if
        type(xi.squad) == 'table' and
        type(xi.squad.memberId) == 'function' and
        type(xi.squad.extraMembers) == 'function'
    then
        for _, member in pairs(partyWalk(player)) do
            if
                xi.squad.memberId(member, player) == mateId and
                (member:getID() == player:getID() or (BotIsBot and BotIsBot(member:getID()))) and
                member.getGambitsEnabled ~= nil and
                member:getGambitsEnabled()
            then
                return member
            end
        end
    end

    -- (Squadmates V2, 2026-12-11, parity P1) the mate-body playing this card: the card's settings live under the card id
    -- (xi.v2.member.settingsId), so step 2 never found it and the editor took the mate for "not out". In the player's
    -- zone, as a called mate is. Callers that act on a trust only ask isTrust.
    local v2 = rawget(xi, 'v2')
    if type(v2) == 'table' and type(v2.member) == 'table' and type(v2.member.settingsId) == 'function' then
        for _, member in pairs(partyWalk(player)) do
            if
                member:getID() ~= player:getID() and
                member:getObjType() ~= xi.objType.TRUST and
                member:getZoneID() == player:getZoneID() and
                BotIsBot and
                BotIsBot(member:getID()) and
                v2.member.settingsId(member, player) == mateId
            then
                return member
            end
        end
    end

    return nil
end

-- (parity P1) a squad-mate trust (true) or a mate-body (false): the trust-only calls (its WS set ledger, its avatar switch)
local function isTrust(entity)
    return entity ~= nil and entity:getObjType() == xi.objType.TRUST
end

-- (parity P6) the Summoner section's avatar choice: a trust takes it at once in squad_summoner.lua; a mate-body calls the
-- fixed avatar now through bots_pets.lua (Keep, None and Auto it settles itself between pulls and at its next fight)
local function smnChoose(player, Smn, mate, avatar, out)
    local has = xi.squad and xi.squad.avatarHas and xi.squad.avatarHas(player) or nil
    Smn.setChoice(player, mate.id, mate.name, avatar ~= 0 and avatar or nil, (avatar ~= Smn.KEEP and isTrust(out)) and out or nil, has, false)
    if out ~= nil and not isTrust(out) and Smn.AVATARS[avatar] ~= nil then
        local okP, Pets = pcall(require, 'modules/custom/lua/bots_pets')
        if okP and type(Pets) == 'table' and type(Pets.swapTo) == 'function' then
            out:setLocalVar('SMN_RELEASED_UNTIL', 0) -- (2026-12-21: chosen after "release" in party chat)
            pcall(Pets.swapTo, out, Smn.AVATARS[avatar])
        end
    end
end

local function visible(set, charId)
    return set.owner == nil or set.owner == charId
end

local function flags(set, charId)
    local f = set.owner == nil and 'm' or (set.owner == charId and 'o' or 'x')
    if set.readonly then
        f = f .. 'r'
    end

    return f
end

-- the squad mates, then (unified gambits) the gambit-engine members: you (slot 99) and the bots of your party
-- (slot = the bot's character id), so the editor's member screens (Rule Set, weapon skills, party role) work for them as for a mate
local function squadOf(player)
    local list = (GetSquad and GetSquad(player:getID())) or {}
    -- (2026-12-13, Discord blitz) in your call order, as the Squads menu lists them
    if xi and xi.squad and type(xi.squad.orderedSquad) == 'function' then
        local okO, ordered = pcall(xi.squad.orderedSquad, player, list)
        list = okO and type(ordered) == 'table' and ordered or list
    end

    -- (review #68 S6) members1: gambits_member.lua is loaded; the member list itself is only sent to an editor that asks
    if xi and xi.squad and type(xi.squad.extraMembers) == 'function' then
        local copy = {}
        for i, m in ipairs(list) do
            copy[i] = m
        end

        local okE, extra = pcall(xi.squad.extraMembers, player)
        for _, m in ipairs(okE and extra or {}) do
            copy[#copy + 1] = m
        end

        return copy
    end

    return list
end

-- (2026-12-06, Discord Ichirou) a deleted set is no longer anyone's choice: each of this character's mates that had it
-- chosen (its number, and its id check when one is stored) goes back to "none" (its job rules). Before, the choice stayed,
-- and a new set given the same number was refused as "a different set" while the editor thought it was already in use.
function G.clearChoicesOf(player, set)
    local R = rulesets()
    if R == nil or type(set) ~= 'table' or set.num == nil or set.id == nil then
        return 0
    end

    local jobId = R.JOB_IDS and R.JOB_IDS[set.job] or nil
    if jobId == nil then
        return 0
    end

    local cleared, hash = 0, R.idHash(set.id)
    for _, mate in ipairs(squadOf(player)) do
        if mate.id and R.selectedNum(player, mate.id, jobId) == set.num then
            local stored = tonumber(player:getCharVar(R.hashVarName(mate.id, jobId))) or 0
            if stored == 0 or stored == hash then
                R.select(player, mate.id, jobId, 0)
                cleared = cleared + 1
            end
        end
    end

    return cleared
end

-- ---------------------------------------------------------------- (2026-12-16, plans: cap savenow1) one Save
-- Whether this member, out on a character (a New squadmate's body, a bot of the party, you with !gambits on), runs `set`: the
-- set its next build would install (squad_rulesets.lua R.choice, then R.findChosen; a set the plan names that is gone falls
-- back to its own choice, as R.forMob does). The Stock sets are never a saved set.
function G.runsSet(player, entity, memberId, set, rsStore)
    local R = rulesets()
    if R == nil or type(R.choice) ~= 'function' or type(R.findChosen) ~= 'function' then
        return false
    end

    local jobId = entity:getMainJob()
    local pick = R.choice(player, entity, memberId, jobId)
    local found, reason = R.findChosen(pick.num, pick.hash, jobId, rsStore, true, memberId)
    if found == nil and pick.plan and reason ~= nil then
        pick = R.choice(player, entity, memberId, jobId, true)
        found = R.findChosen(pick.num, pick.hash, jobId, rsStore, true, memberId)
    end

    return found ~= nil and found.id == set.id
end

-- After a save (plans on): every member out that runs the saved set builds its rules again where it stands, by the path an
-- alliance forming or "!squad reapply" uses (GAMBIT_REBUILD is part of gambits_member.lua M.settingsKey, which the body, the
-- bot and your own engine compare on each pass). Nobody is called again or sent off: a cast or ability under way finishes.
-- Members that run another set are not touched. A Classic squadmate (a trust) does not occur with plans (they need New).
-- -> how many, their names in the editor's member order
function G.afterSave(player, set)
    local R = rulesets()
    local rsStore = R ~= nil and R.load() or nil
    local names = {}
    for _, rec in ipairs(squadOf(player)) do
        local entity = rec.id ~= nil and mateOut(player, rec.id) or nil
        if
            entity ~= nil and
            not isTrust(entity) and
            G.runsSet(player, entity, rec.id, set, rsStore)
        then
            entity:setLocalVar('GAMBIT_REBUILD', entity:getLocalVar('GAMBIT_REBUILD') + 1)
            names[#names + 1] = rec.name
        end
    end

    if #names > 0 then
        print(string.format('[squad] Rule Sets editor: set %d saved by %s: %s take the new rules now', set.num, player:getName(),
            table.concat(names, ', ')))
    end

    return #names, names
end

-- The now line's fields: { token, 'now', count, names }. Names comma separated, as many as fit one reply line; the rest is
-- counted on the last shown name ("Mira,Wabu+2"), or alone ("+6") when none fits. '-' when nobody runs the set.
function G.nowLine(token, count, names)
    if count == 0 or #names == 0 then
        return { token, 'now', count, '-' }
    end

    local room = REPLY_MAX - #string.format('GSQ|%s|now|%d|', tostring(token), count)
    for shown = #names, 0, -1 do
        local text = table.concat(names, ',', 1, shown)
        if shown < count then
            text = string.format('%s+%d', text, count - shown)
        end

        if #text <= room then
            return { token, 'now', count, text }
        end
    end

    return { token, 'now', count, '-' }
end

-- (plans, request pln) the names of the player's plans whose members run the set with this number: a plan's per-job gambit
-- choices (slot.gambits, plan format 2) and version 1's slot.rs. The plan in use is read as it is now (it is written to the
-- file a few seconds after a change). A reference matches by the set's id check number; one without it by the number.
function G.plansUsing(player, num, plans)
    local R = rulesets()
    local set = (R ~= nil and num > 0) and R.load().byNum[num] or nil
    if set == nil then
        return {}
    end

    local hash = R.idHash(set.id)
    local function names(ref)
        if type(ref) ~= 'table' or ref.set ~= nil then
            return false
        end

        local refHash = tonumber(ref.hash) or 0
        return (refHash ~= 0 and refHash == hash) or (refHash == 0 and tonumber(ref.num) == num)
    end

    local planList = {}
    local inUse = plans.working(player)
    local seen = false
    local store = plans.readStore()
    for _, entry in ipairs(store ~= nil and plans.saved(store, player:getID()) or {}) do
        if entry.name == inUse.name then
            seen = true
            planList[#planList + 1] = { name = entry.name, plan = inUse }
        else
            planList[#planList + 1] = { name = entry.name, plan = entry.plan }
        end
    end

    if not seen and inUse.name ~= nil then
        planList[#planList + 1] = { name = inUse.name, plan = inUse }
    end

    local out = {}
    for _, item in ipairs(planList) do
        local plan = item.plan
        local uses = false
        for party = 1, 3 do
            for _, slot in pairs(type(plan.slots) == 'table' and plan.slots[party] or {}) do
                uses = uses or names(slot.rs)
                for _, ref in pairs(type(slot.gambits) == 'table' and slot.gambits or {}) do
                    uses = uses or names(ref)
                end
            end
        end

        if uses then
            out[#out + 1] = item.name
        end
    end

    return out
end

local requests = {}
G.requests = requests -- (2026-12-14: for the tests of single requests)

requests.ping = function(player, w)
    G.reply(player, w[2], 'pong', w[3] or '-', G.now())
end

-- (version 10) what this server can do beyond the protocol number, as words in one field of the hello answer:
--   live      the mates answer carries what each mate really runs (squad_rulesets.lua R.liveStatus)
--   reapply1  squad.lua has "!squad reapply <slot>" (one mate) and the map server can send one mate off
-- A client uses a newer form only after it has read its word here. '-' = none.
function G.caps()
    local R = rulesets()
    local words = {}
    if R ~= nil and type(R.liveStatus) == 'function' then
        words[#words + 1] = 'live'
    end

    if type(xi) == 'table' and type(rawget(xi, 'squad')) == 'table' and rawget(xi.squad, 'reapplySlot') == true
        and rawget(_G, 'SquadDismissMate') ~= nil then
        words[#words + 1] = 'reapply1'
    end

    -- (2026-11-29) pchp: "Party members ... below N% HP" (PARTY_COUNT "CMP.n.HPLTn"); ecosys: ENEMY_ECOSYSTEM; gaweak: the
    -- -ga nuke against the enemy's weakness (action "gaweak"). Each needs this map server (squad.cpp registers the marker).
    if R ~= nil and type(R.partyHpReady) == 'function' and R.partyHpReady() then
        words[#words + 1] = 'pchp'
    end

    if type(rawget(_G, 'SquadEcosystemEngine')) == 'function' then
        words[#words + 1] = 'ecosys'
        words[#words + 1] = 'gaweak'
    end

    -- (2026-11-30) pact1: a Summoner's Rule Set rules may use Blood Pacts (action kind p, NAME = the pact)
    if R ~= nil and type(R.pactReady) == 'function' and R.pactReady() then
        words[#words + 1] = 'pact1'
        -- (2026-11-30) pact2: the pact name BURST ("Burst pact": the magic pact of the open window's element)
        local okB, SmnB = pcall(require, 'modules/custom/lua/squad_summoner')
        if okB and type(SmnB) == 'table' and SmnB.BURST ~= nil then
            words[#words + 1] = 'pact2'
        end
    end

    -- (2026-11-30) cor1: the roll conditions (ROLL_BELOW, ROLL_BELOW_LUCKY, ROLL_UNLUCKY) and rolls for party roles
    if R ~= nil and type(R.corReady) == 'function' and R.corReady() then
        words[#words + 1] = 'cor1'
    end

    -- (2026-12-01) rcond: ROLL_LUCKY / ROLL_NOT_LUCKY, the role conditions (IN_ROLE_*) and the subject ".T" (its enemy's target)
    if R ~= nil and type(R.roleCondReady) == 'function' and R.roleCondReady() then
        words[#words + 1] = 'rcond'
    end

    -- (2026-12-01) prmulti: several party roles per member (prs role 17-31 = 16 + mask), one role per job by default, and the
    -- conditions NOT_IN_ROLE_* (Party role is not ...)
    if R ~= nil and type(R.roleNotReady) == 'function' and R.roleNotReady() then
        words[#words + 1] = 'prmulti'
    end

    -- (2026-12-01) logic1: conditions joined by "or" (the ".O" suffix, orPrev) and DISPELLABLE
    if R ~= nil and type(R.logicReady) == 'function' and R.logicReady() then
        words[#words + 1] = 'logic1'
    end

    -- (F13) smn: the Summoner section (smg, sms, smr, smd, smm, smp); (F12) wsset: the WS gear set (wxg, wxs, wxc, wxl)
    local okS, Smn = pcall(require, 'modules/custom/lua/squad_summoner')
    if okS and type(Smn) == 'table' and type(Smn.getRules) == 'function' then
        words[#words + 1] = 'smn'
        if type(Smn.replaceAll) == 'function' then
            words[#words + 1] = 'smn1' -- (a starter saved as one change: smb / smbs / smbr / smbc / smba)
            words[#words + 1] = 'smn2' -- (B8: smbs avatar "-" keeps the mate's avatar choice)
            words[#words + 1] = 'smn3' -- (2026-11-28: rswitch 2 = all pacts; the smn line ends with switchAll 0/1)
            if Smn.NONE ~= nil then
                words[#words + 1] = 'smn4' -- (2026-11-30: avatar 10 = None, an avatar only for a pact)
            end
        end
    end

    local okX, Wx = pcall(require, 'modules/custom/lua/squad_wsset')
    if okX and type(Wx) == 'table' and Wx.engineReady() then
        words[#words + 1] = 'wsset'
    end

    -- (version 12, 2026-11-27) the long rule form can run here: conditions 3-4, subjects, Wake to act, the burst tier cap,
    -- ERASABLE and ENEMY_ADD (the feedback batch's map server)
    if R ~= nil and type(R.subjectReady) == 'function' and R.subjectReady() then
        words[#words + 1] = 'subj'
    end


    return #words > 0 and table.concat(words, ',') or '-'
end

-- (2026-12-03) the hello line is full (its caps reached the 140-byte limit of one chat line), so capabilities added from
-- now on go on a line of their own sent BEFORE the hello line: GSQ|id|caps|word,word,... The editor (Gambits 0.4.13+)
-- reads both; an older editor keeps the line among the answer's items and ignores it, and still gets every word it
-- knows on the hello line, as before.
--   healer1  the party role Healer (prs role 5, or the 16 bit of 16 + mask), the target HEALER, the conditions
--            IN_ROLE_HEALER / NOT_IN_ROLE_HEALER, IMMUNE_TO / NOT_IMMUNE_TO (argument i), PHYSICAL_IMMUNE / MAGIC_IMMUNE and
--            the action "enweak" (the Enspell for the enemy's weakness, kind e)
function G.capsMore()
    local R = rulesets()
    local words = {}
    if R ~= nil and type(R.healerReady) == 'function' and R.healerReady() then
        words[#words + 1] = 'healer1'
    end

    -- (2026-12-03, squad bags step 5) item1: the action "Use item" (kind i, NAME = the item; target SELF)
    if R ~= nil and type(R.itemReady) == 'function' and R.itemReady() then
        words[#words + 1] = 'item1'
    end

    -- (2026-12-05, Discord Tetsu / Akiraheaven) ooc1: the rule flag "o" = Also out of combat (Rule Set ooc = true)
    if R ~= nil and type(R.alsoOocReady) == 'function' and R.alsoOocReady() then
        words[#words + 1] = 'ooc1'
    end

    -- (2026-12-09, Discord blitz) wspref1: a mate's preferred weapon skills (wpg / wps; squad_ws_pref.lua). Only with the
    -- map server that narrows by the list: without it the list would be stored and do nothing.
    do
        local okP, Pw = pcall(require, 'modules/custom/lua/squad_ws_pref')
        if okP and type(Pw) == 'table' and Pw.engineReady() then
            words[#words + 1] = 'wspref1'
            -- (2026-12-10) wspref2: the list also works for you (!gambits) and for bots (this map server narrows a character's list)
            if type(rawget(_G, 'SquadPreferWeaponSkillsChar')) == 'function' then
                words[#words + 1] = 'wspref2'
            end
        end
    end

    -- (2026-12-09, Discord blitz) smart1: the actions "curefit" (kind h) and "cleanse" (kind a, NAME = the ailments)
    if R ~= nil and type(R.smartReady) == 'function' and R.smartReady() then
        words[#words + 1] = 'smart1'
        words[#words + 1] = 'smart2' -- (2026-12-10) the action "erase" (kind z, NAME = the ticked erasable effects)
    end

    -- (2026-12-10, Discord #suggestions) sugg1: the conditions UNDER_TWO_HOUR, WEAK_TO / RESISTS_TO (argument a damage type name:
    -- SLASHING ... DARK, R.WEAKNESS_TYPES) and the mate position "tank" (Behind the tank)
    if R ~= nil and type(R.suggestReady) == 'function' and R.suggestReady() then
        words[#words + 1] = 'sugg1'
    end

    -- (2026-12-08, owner S5) early1: the rule flag "e" = Refresh early (Rule Set early = true)
    if R ~= nil and type(R.earlyReady) == 'function' and R.earlyReady() then
        words[#words + 1] = 'early1'
    end

    -- (2026-12-06) noteco1: the condition NOT_ENEMY_ECOSYSTEM (Enemy ecosystem "is not") and the role HEALER in a role target's
    -- include / exclude ("MELEE.HEALER", "CASTER-HEALER"); the target HEALER may have them too
    if R ~= nil and type(R.notEcoReady) == 'function' and R.notEcoReady() then
        words[#words + 1] = 'noteco1'
    end

    -- (review #68 S6) members1: "mates m1" lists you and your party's bots with a kind and a presence (gambits_member.lua)
    if
        type(xi) == 'table' and
        type(rawget(xi, 'squad')) == 'table' and
        type(rawget(xi.squad, 'extraMembers')) == 'function'
    then
        words[#words + 1] = 'members1'
    end

    -- (Gambits-only plan, phase 2) stock1: a member with no Rule Set of its own runs the Stock set of its job (squad_default_sets.lua;
    -- the live name of the "job" state is that set's name); Role, Mode and the switches are gone
    if R ~= nil and type(R.stockSet) == 'function' and R.stockSet('WAR') ~= nil then
        words[#words + 1] = 'stock1'
    end

    -- (Gambits-only plan, phase 2c) pet1: the action "pet" (kind t), the subject PET (".P") and the pet conditions
    if R ~= nil and type(R.petReady) == 'function' and R.petReady() then
        words[#words + 1] = 'pet1'
    end

    -- (Gambits-only plan, phase 2b) ws1: the action "ws" (kind w) and the condition SC_PARTNER_READY
    if R ~= nil and type(R.wsReady) == 'function' and R.wsReady() then
        words[#words + 1] = 'ws1'
    end

    -- (owner, 2026-12-07) stock2: the Stock sets hold the ranged attack of a mate at a range as a rule, and a Summoner with a
    -- set uses a Blood Pact only by a rule (the built-in Rage / Ward choice is gone: mode Auto = Rules only)
    -- (owner, 2026-12-07) petname1: a pet command may name its jug pet / avatar / maneuver ("CALL__GARUDA", R.petArg)
    if R ~= nil and type(R.petArg) == 'function' and type(R.petReady) == 'function' and R.petReady() then
        words[#words + 1] = 'petname1'
    end

    -- (r79 also sent setopt1, a set's own "normal attacks" setting; gone: it is the mate's setting in the Squads menu)
    if R ~= nil and type(R.stockSet) == 'function' and type(R.wsOnlyReady) == 'function' and R.stockSet('WAR') ~= nil then
        words[#words + 1] = 'stock2'
    end

    -- (owner, 2026-12-07) wsonly1: weapon skills only by rules (a set without a weapon skill rule uses none) and the conditions
    -- NOT_IN_MELEE_REACH / IN_MELEE_REACH
    if R ~= nil and type(R.wsOnlyReady) == 'function' and R.wsOnlyReady() and type(R.stockSet) == 'function' and R.stockSet('WAR') ~= nil then
        words[#words + 1] = 'wsonly1'
    end

    return #words > 0 and table.concat(words, ',') or '-'
end

-- squad_rule_notes.lua as squad.lua loaded it (it holds what was put in at each call), nil without it or on an older map server
function G.ruleNotes()
    local notes = xi and xi.squad and rawget(xi.squad, 'ruleNotes') or nil
    return type(notes) == 'table' and notes.ready() and notes or nil
end

-- (Squadmates V2, 2026-12-11) a second caps line: the first one (G.capsMore) is full (REPLY_MAX). The editor reads every
-- caps line sent before the hello line (squad_editor.lua, 0.4.13).
function G.capsMore2()
    local words = {}
    -- (owner: "invited bots should have the same Gambits functions as a mate-body") botsec1: the Summoner section and the
    -- WS gear set are offered for the party's bots too (a bot's avatar choice goes through bots_pets.lua, its set is worn
    -- from what it carries: modules/custom/v2/wsset.lua). Never for you: your own character.
    local v2 = rawget(xi, 'v2')
    if type(v2) == 'table' and type(rawget(v2, 'wsset')) == 'table' then
        words[#words + 1] = 'botsec1'
    end

    -- (Squadmates V2, 2026-12-12, the owner: every item) items2: "Use item" takes any item unlocked for your squad (request
    -- itl lists them with the targets each allows: custom/v2/items.lua), on itself, an enemy or a party member
    if type(v2) == 'table' and type(rawget(v2, 'items')) == 'table' then
        words[#words + 1] = 'items2'
    end

    -- (Squadmates V2, 2026-12-12) shot1: the action "Ranged attack with <ammunition>" (kind x; request aml lists the names)
    if type(v2) == 'table' and type(rawget(v2, 'ammo')) == 'table' and v2.ammo.ready() then
        words[#words + 1] = 'shot1'
    end

    -- (2026-12-12) sata1: the action "Sneak + Trick Attack, then weapon skill" (kind k)
    local R = rulesets()
    if R and type(R.sataReady) == 'function' and R.sataReady() then
        words[#words + 1] = 'sata1'
    end

    -- (2026-12-26) smart3: the actions "keepbuffs" (kind u) and "weaken" (kind d)
    if R ~= nil and type(R.smartKeepReady) == 'function' and R.smartKeepReady() then
        words[#words + 1] = 'smart3'
    end

    -- (2026-12-26) smart4: the actions "regenfit" (kind l) and "curagafit" (kind q)
    if R ~= nil and type(R.smartFitReady) == 'function' and R.smartFitReady() then
        words[#words + 1] = 'smart4'
    end

    -- (2026-12-13) fallen1: the target PARTY_FALLEN (a knocked out member, for a Raise). Not in the target list of "cat" / "catm":
    -- an older editor would offer it without knowing it; the one that knows this word adds it itself
    if R and type(R.fallenReady) == 'function' and R.fallenReady() then
        words[#words + 1] = 'fallen1'
    end

    -- (2026-12-13) rulestat1: request rst, what each rule of a member out is doing now (squad_rule_notes.lua)
    if G.ruleNotes() ~= nil then
        words[#words + 1] = 'rulestat1'
    end

    -- (2026-12-14, gear swaps for squads) gearset1: a rule line may have a 17th field, the name of its gear set; the requests
    -- gsets (the player's gear sets of a job), gmode and gmodeset (a Rule Set's sets for Fighting, Idle and Resting). Only
    -- with the map server that keeps the sets and tells the engine a rule's set (squad_gearsets.lua, custom/v2/gearswap.lua)
    if G.gearSets() ~= nil then
        words[#words + 1] = 'gearset1'
        -- (2026-12-15) gearset2: an 18th field on a rule line, the gear set for the start of a cast or a shot (rule.gss)
        local v2 = rawget(xi, 'v2')
        local swap = type(v2) == 'table' and rawget(v2, 'gearswap') or nil
        if R ~= nil and type(R.GEAR_START_ACTIONS) == 'table' and type(swap) == 'table' and type(swap.started) == 'function' then
            words[#words + 1] = 'gearset2'
        end
    end

    -- (2026-12-13) hatename1: the conditions HATE_LT / HATE_GTE, ENEMY_NAMED / NOT_ENEMY_NAMED and ENEMY_MOVE; offered in catm
    -- "jmfsohgw" (w = a plain name, squad_rulesets.lua R.plainName)
    if R ~= nil and type(R.hateNameReady) == 'function' and R.hateNameReady() then
        words[#words + 1] = 'hatename1'
    end

    -- (alliances, 2026-12-13) ally1: the 28-field rule form (conditions 5-8, scope, tactics, in turn, fires on its own), the
    -- targets MAIN_TANK / OFF_TANK, the conditions ENEMY_WATCH, ENEMY_EFFECTS, ENEMY_KILL_NEXT, the request
    -- awd and the rule states 13-16 of rst. Not in the lists of "cat" / "catm": the editor that knows the word adds them itself.
    -- (2026-12-14) none of the four alliance words with alliances switched off (xi.squad.alliancesOn): the editor then offers
    -- no alliance field, condition, target or Stock Alliance set, as with a server before them
    local allies = type(xi.squad) == 'table' and type(xi.squad.alliancesOn) == 'function' and xi.squad.alliancesOn()
    if
        allies and
        R ~= nil and
        type(R.allianceReady) == 'function' and
        R.allianceReady()
    then
        words[#words + 1] = 'ally1'
    end

    -- (alliances, 2026-12-14) ally2: the conditions NOT_FOUGHT, READYING_MS_AOE and CASTING_MA_AOE (R.ALLY_STOCK_NAMES), offered in
    -- catm "jmfsohgab" / "jmfsohgwab"; the built-in tactic alliance exists (the Stock sets' gate; sleepadds is gone, 2026-12-16)
    if
        allies and
        R ~= nil and
        type(R.allyStockReady) == 'function' and
        R.allyStockReady() and
        R.allianceReady()
    then
        words[#words + 1] = 'ally2'
    end

    -- (alliances, 2026-12-14) allyhate1: the condition HATE_LT_TANK ("my hate below N% of the tank's", R.ALLY_HATE_NAMES),
    -- offered in catm "jmfsohgabt" / "jmfsohgwabt" only
    if
        allies and
        R ~= nil and
        type(R.allyHateReady) == 'function' and
        R.allyHateReady() and
        R.allianceReady()
    then
        words[#words + 1] = 'allyhate1'
    end

    -- (2026-12-17) maintank1: the condition MAIN_TANK_NOT_ON ("the main tank is not on this monster", R.MAIN_TANK_NAMES), offered in
    -- catm "jmfsohgabtk" / "jmfsohgwabtk" only
    if
        allies and
        R ~= nil and
        type(R.mainTankReady) == 'function' and
        R.mainTankReady() and
        R.allianceReady()
    then
        words[#words + 1] = 'maintank1'

        -- (2026-12-17) tankyou1: the player counts as the main tank while he tanks with the role Tank (alliance_stand.lua S.tellEngine):
        -- the editor says so beside that condition
        local stand = rawget(xi, 'alliance') ~= nil and xi.alliance.stand or nil
        if type(stand) == 'table' and type(stand.tellEngine) == 'function' then
            words[#words + 1] = 'tankyou1'
        end
    end

    -- (alliances, 2026-12-14) allyset1: the built-in Stock Alliance sets (squad_default_sets.lua `alliance`): a member with no
    -- Rule Set of its own runs it in a formed alliance; "!squad ruleset <slot> alliance" chooses it (chosen = -1 in the mate
    -- line); field 22 of the mate line names the built-in set running (s Stock, a Stock Alliance), field 23 "p" when the plan
    -- in use chose the set
    if
        allies and
        R ~= nil and
        type(R.choice) == 'function' and
        type(R.stockSet) == 'function' and
        R.stockSet('WAR', 'alliance') ~= nil
    then
        words[#words + 1] = 'allyset1'
    end

    -- (2026-12-11, Discord thecursedcometh / Jaymz) pact3: the pact names WEAK_PHYSICAL / WEAK_ELEMENT ("Weakness pact": the
    -- enemy's weakness decides, squad_summoner.lua S.rulePact)
    if R and type(R.pactReady) == 'function' and R.pactReady() then
        local okW, smnW = pcall(require, 'modules/custom/lua/squad_summoner')
        if okW and type(smnW) == 'table' and type(smnW.WEAK_IDS) == 'table' then
            words[#words + 1] = 'pact3'
        end

        -- (2026-12-21) smn5: the avatar choice 11 = Diabolos, and his pacts (here: the hello line is full)
        if okW and type(smnW) == 'table' and type(smnW.AVATARS) == 'table' and smnW.AVATARS[11] ~= nil then
            words[#words + 1] = 'smn5'
        end
    end

    -- (2026-12-27, the optional jobs; here since 2026-12-28: the first caps line is full) rune1: the action "rune" (kind y, Rune to fit); optjobs1: the conditions
    -- PET_FAR_FROM_ENEMY (r:5:30) and NO_RUNE_FOR_CAST, with the map server that has them
    -- (2026-12-28) both only while Geomancer and Rune Fencer are switched on: the editor of an era world shows nothing of them
    if
        G.optionalJobOpen(22) and
        ai ~= nil and ai.s ~= nil and ai.s.RUNE_DAY ~= nil and R ~= nil and R.ACTION_KINDS ~= nil and R.ACTION_KINDS.rune ~= nil
    then
        words[#words + 1] = 'rune1'
    end

    if G.optionalJobOpen(21) and R ~= nil and type(R.optJobsReady) == 'function' and R.optJobsReady() then
        words[#words + 1] = 'optjobs1'
    end

    return #words > 0 and table.concat(words, ',') or '-'
end

-- ---------------------------------------------------------------- (2026-12-14, capability "gearset1") gear sets
-- squad_gearsets.lua when this map server keeps the sets and can tell the engine a rule's set, else nil
function G.gearSets()
    local ok, Gs = pcall(require, 'modules/custom/lua/squad_gearsets')
    if not ok or type(Gs) ~= 'table' or type(Gs.engine) ~= 'function' or not Gs.engine() or rawget(_G, 'SetGambitGearSet') == nil then
        return nil
    end

    return Gs
end

local function wireName(name)
    return (string.gsub(tostring(name or ''), ' ', '_'))
end

local function plainName(word)
    if word == nil or word == '' or word == '-' then
        return nil
    end

    return (string.gsub(word, '_', ' '))
end

-- (2026-12-15, the owner's screenshot: the 0 TP warning stood on a Rule Set whose Idle set held the very staff the mate wears
-- anyway) do the weapons a mate holds in a fight and out of one really differ? Asked of every squad mate of the player that
-- has this Rule Set chosen for its job: its outfit for that job (the Squads menu's Gear view) with each mode's set laid over
-- it, as modules/custom/v2/gearswap.lua does (overlay), Main, Sub and Ranged compared. A mate with Lock weapons never differs.
--   -> 1, <mate name>   that mate begins every fight with 0 TP
--      0, '-'           no mate that runs it changes weapon
--      2, '-'           no mate runs it: it cannot be said
function G.gearWeaponsDiffer(player, set, gear)
    local R, Gs = rulesets(), G.gearSets()
    local jobId = R and R.JOB_IDS and R.JOB_IDS[set.job] or nil
    local v2 = rawget(xi, 'v2')
    local swap = type(v2) == 'table' and rawget(v2, 'gearswap') or nil
    if Gs == nil or jobId == nil or type(swap) ~= 'table' or type(swap.overlay) ~= 'function' or type(R.resolve) ~= 'function' then
        return 2, '-'
    end

    local function weapons(name)
        local found = name and Gs.find(player, jobId, name) or nil
        local out = {}
        for slot = 0, 2 do
            out[slot] = found and found.items[slot] or nil
        end

        return out
    end

    local inFight, outOf = weapons(gear.fight), weapons(gear.idle)
    local runs = 0
    local store = R.load()
    for _, mate in ipairs(squadOf(player)) do
        local okR, chosen = false, nil
        if mate.id and not mate.me and not mate.bot then
            okR, chosen = pcall(R.resolve, player, mate.id, jobId, store, true)
        end

        if okR and type(chosen) == 'table' and chosen.num == set.num then
            runs = runs + 1
            if player:getCharVar((swap.LOCK_VAR or 'SQUAD_GSLOCK_') .. mate.id) ~= 1 then
                local outfit = type(mate.equip) == 'table' and mate.equip[jobId] or {}
                local function held(pieces)
                    local base = {}
                    for slot = 0, 2 do
                        base[slot] = tonumber(outfit[slot]) ~= 0 and tonumber(outfit[slot]) or nil
                    end

                    local okO, worn = pcall(swap.overlay, base, pieces)
                    return (okO and type(worn) == 'table') and worn or base
                end

                local a, b = held(inFight), held(outOf)
                for slot = 0, 2 do
                    if a[slot] ~= b[slot] then
                        return 1, wireName(mate.name or '?')
                    end
                end
            end
        end
    end

    return runs > 0 and 0 or 2, '-'
end

local function modeReply(player, id, set, gear)
    local differ, who = 2, '-'
    local ok, d, name = pcall(G.gearWeaponsDiffer, player, set, gear)
    if ok and d ~= nil then
        differ, who = d, name
    end

    G.reply(player, id, 'gmode', gear.fight and wireName(gear.fight) or '-', gear.idle and wireName(gear.idle) or '-',
        gear.rest and wireName(gear.rest) or '-', differ, who)
    G.reply(player, id, 'end', 1) -- (the editor's read request ends with the count of lines)
end

-- !gsq <id> gsets <JOB>: the player's gear sets of that job -> gset|<no>|<name>|<1 = it holds a weapon>|<pieces> ..., end|<n>
requests.gsets = function(player, w)
    local Gs, R = G.gearSets(), rulesets()
    local job = R and R.JOB_IDS and R.JOB_IDS[w[3] or ''] or nil
    if Gs == nil or job == nil then
        G.reply(player, w[2], 'err', 'badreq', Gs == nil and 'this server does not keep gear sets' or 'gsets needs a job')
        return
    end

    local list = Gs.list(player, job)
    if list == nil then
        G.reply(player, w[2], 'err', 'server', 'your gear sets could not be read')
        return
    end

    for _, set in ipairs(list) do
        local n = 0
        for _ in pairs(set.items) do
            n = n + 1
        end

        G.reply(player, w[2], 'gset', set.no, wireName(set.name), Gs.hasWeapon(set) and 1 or 0, n)
    end

    G.reply(player, w[2], 'end', #list)
end

-- !gsq <id> gmode <num>: the gear sets a Rule Set names for its mate's modes -> gmode|<fight>|<idle>|<rest>|<differ>|<mate>
-- ("-" = none; differ and mate: G.gearWeaponsDiffer; an editor before 0.4.44 reads the first three)
requests.gmode = function(player, w)
    local R = rulesets()
    local set = R and R.load().byNum[tonumber(w[3] or '') or -1] or nil
    if G.gearSets() == nil or set == nil or not visible(set, player:getID()) then
        G.reply(player, w[2], 'err', set == nil and 'missing' or 'badreq', 'no usable Rule Set with that number')
        return
    end

    modeReply(player, w[2], set, type(set.gear) == 'table' and set.gear or {})
end

-- !gsq <id> gmodeset <num> <fight|-> <idle|-> <rest|->: saved on the Rule Set (its rules are not touched)
requests.gmodeset = function(player, w)
    local R, St = rulesets(), store()
    local num = tonumber(w[3] or '')
    if G.gearSets() == nil or R == nil or St == nil or num == nil or type(St.setGear) ~= 'function' then
        G.reply(player, w[2], 'err', 'badreq', 'gmodeset needs a Rule Set number')
        return
    end

    local gear = { fight = plainName(w[4]), idle = plainName(w[5]), rest = plainName(w[6]) }
    local problems = R.gearProblems(gear)
    if #problems > 0 then
        G.reply(player, w[2], 'err', 'invalid', problems[1])
        return
    end

    local ok, code, why = St.setGear(num, gear, player:getID())
    if not ok then
        G.reply(player, w[2], 'err', code or 'server', why or 'the Rule Set could not be saved')
        return
    end

    -- (2026-12-15, the owner: an Idle set chosen while the mate was out never went on) the mates that are out and run this
    -- Rule Set are told now, not at their next call (modules/custom/v2/gearswap.lua S.changed)
    local v2 = rawget(xi, 'v2')
    local swap = type(v2) == 'table' and rawget(v2, 'gearswap') or nil
    if type(swap) == 'table' and type(swap.changed) == 'function' and type(R.resolve) == 'function' then
        pcall(swap.changed, player, gear, function(mateId, jobId)
            local set = R.resolve(player, mateId, jobId)
            return type(set) == 'table' and set.num == num
        end)
    end

    local saved = R.load().byNum[num]
    modeReply(player, w[2], type(saved) == 'table' and saved or { num = num, job = '' }, gear)
end

-- (2026-12-18, the owner's client test of dev: "The Squad editor needs the server update with !gsq") a caps line longer than
-- REPLY_MAX was never sent (G.reply), and the editor took the server for an old one and did not open. With alliances on,
-- the second caps line had grown to 146 bytes. The words go out on as many caps lines as they need: the editor reads
-- every caps line sent before the hello line (squad_editor.lua, Gambits 0.4.13+), and an older one ignores them.
function G.replyCaps(player, id, list)
    if list == nil or list == '-' or list == '' then
        return
    end

    local room = REPLY_MAX - #string.format('GSQ|%s|caps|', tostring(id))
    local line = ''
    for word in string.gmatch(list, '[^,]+') do
        if line ~= '' and #line + 1 + #word > room then
            G.reply(player, id, 'caps', line)
            line = ''
        end

        line = line == '' and word or (line .. ',' .. word)
    end

    if line ~= '' then
        G.reply(player, id, 'caps', line)
    end
end

requests.hello = function(player, w)
    local R = rulesets()
    G.replyCaps(player, w[2], G.capsMore())
    G.replyCaps(player, w[2], G.capsMore2())

    -- (2026-12-16, plans) savenow1: a save is taken at once by every member running the set and answered with a now line
    -- after the ok (G.afterSave); the request pln. Only for a player with plans: the switch on and New squadmates
    -- (2026-12-16, speed) chan1: this map server takes the addon channel packet (xi.addonChannel), so the window sends its lines
    -- that way at once, without asking first (!gsq ping). On the same caps line, only with plans
    if plansOn(player) then
        G.reply(player, w[2], 'caps', type(rawget(xi, 'addonChannel')) == 'table' and 'savenow1,chan1' or 'savenow1')
    end

    G.reply(player, w[2], 'hello', VERSION, R and R.MAX_RULES or 32, MAX_LINE, MAX_CHUNKS, G.caps())
end

-- (2026-12-16, plans: cap savenow1) "pln <n> <num>": the plan in use (its name, 1 for General), the plans whose members run set
-- num (any job; none for 0: the Stock set, the Stock Alliance set, an unsaved set), the plan's tactic names ('.' between,
-- more ptc lines when long; none without tactics), then end with the count of the lines before it. Without plans: an
-- unknown request, as on the release
requests.pln = function(player, w)
    local ally = rawget(xi, 'alliance')
    local plans = type(ally) == 'table' and rawget(ally, 'plans') or nil
    if not plansOn(player) or type(plans) ~= 'table' then
        G.reply(player, w[2], 'err', 'badreq', 'unknown request')
        return
    end

    plans.ensure(player)
    local plan = plans.working(player)
    G.reply(player, w[2], 'pln', plan.name or '-', plan.general and 1 or 0)
    local lines = 1
    for _, name in ipairs(G.plansUsing(player, tonumber(w[3] or '') or 0, plans)) do
        G.reply(player, w[2], 'plu', name)
        lines = lines + 1
    end

    local tactics = {}
    for name in pairs(type(plan.tactics) == 'table' and plan.tactics or {}) do
        tactics[#tactics + 1] = name
    end

    table.sort(tactics)
    local room = REPLY_MAX - #string.format('GSQ|%s|ptc|', w[2])
    local text = nil
    for _, name in ipairs(tactics) do
        if text ~= nil and #text + 1 + #name > room then
            G.reply(player, w[2], 'ptc', text)
            lines = lines + 1
            text = nil
        end

        text = text == nil and name or string.format('%s.%s', text, name)
    end

    if text ~= nil then
        G.reply(player, w[2], 'ptc', text)
        lines = lines + 1
    end

    G.reply(player, w[2], 'end', lines)
end

requests.mates = function(player, w)
    local R = rulesets()
    local count = 0
    local liveStore = nil -- (the Rule Set store, read once for this answer)
    -- (review #68 S6) you and the bots are listed only for an editor that asks ("mates m1", with cap members1): an older
    -- editor never sees slot 99 or a character-id slot
    local listed = {}
    for _, mate in ipairs(squadOf(player)) do
        if w[3] == 'm1' or not (mate.me or mate.bot) then
            listed[#listed + 1] = mate
        end
    end

    for _, mate in ipairs(listed) do
        local level = mate.jobs and mate.jobs[mate.mjob] and mate.jobs[mate.mjob].level or 1
        local subName, subLevel = mate.sjob ~= 0 and jobName(mate.sjob) or '-', '-'
        local okL, main, sub, sl = G.levels(mate, player)
        if okL then
            level, subName, subLevel = main, sub ~= 0 and jobName(sub) or '-', sub ~= 0 and sl or '-'
        end

        local chosen = R and R.selectedNum(player, mate.id, mate.mjob) or 0
        -- (2026-12-06, Discord Ichirou) the set the next call really uses: a choice whose number now names another set
        -- (or none) is 0, and a set that only got a new number is reported by that number. The editor counts a set as
        -- "in use" when its number is the chosen one; with the bare number it never offered Assign for a new set that
        -- had taken a deleted set's number, and the server kept refusing that set as "a different set".
        if R ~= nil and chosen > 0 and type(R.resolve) == 'function' then
            liveStore = liveStore or R.load()
            local okR, selSet = pcall(R.resolve, player, mate.id, mate.mjob, liveStore, true)
            chosen = (okR and type(selSet) == 'table') and selSet.num or 0
        end

        local trust = mateOut(player, mate.id)
        -- (review #68 S6, cap members1) what kind of member this is (mate / me / bot) and where it is: a mate out or not,
        -- you with !gambits on or off, a bot out (engine on), off (engine off) or away (another zone). Fields 18-19, sent
        -- only to an editor that asked ("mates m1"): an older one gets the line as before.
        local kind = (mate.me and 'me') or (mate.bot and 'bot') or 'mate'
        local presence = trust and 'out' or 'off'
        if kind ~= 'mate' and mate.entity ~= nil then
            local inZone = mate.entity:getZoneID() == player:getZoneID()
            presence = (not inZone and 'away') or (mate.entity:getGambitsEnabled() and 'out') or 'off'
        end

        -- (version 10, capability "live") what this mate really runs, by the same rules as the Squads menu's Rules line:
        -- state | why | number of the set running (0 = job rules) | fallback reason | rules left out. Fields 13-17; an
        -- older editor reads fields by position up to 12 and ignores them.
        -- (2026-12-12, Discord Dragus) field 20, after kind and presence: 1 = this member never leaves for an Apply, it builds its
        -- rules again where it stands (a squad mate that is a character; gambits_member.lua M.reapplyBodies). 0 = it is called again
        local okT, character = pcall(function()
            return trust ~= nil and trust:getObjType() == xi.objType.PC
        end)
        local stays = (okT and character) and 1 or 0
        -- (alliances, step A6) field 21: the party the member is in (1 to 3; 1 outside an alliance), so the editor lists
        -- the members by party. A squad mate's card: the party its character stands in.
        local party = mate.party or 1
        local walk = type(xi.squad) == 'table' and rawget(xi.squad, 'partyWalk') or nil
        if mate.party == nil and trust ~= nil and type(walk) == 'function' then
            local _, partyOf = walk(player)
            party = partyOf[trust:getID()] or 1
        end

        local live = nil
        if R ~= nil and type(R.liveStatus) == 'function' then
            liveStore = liveStore or R.load()
            local okLive, s = pcall(R.liveStatus, player, mate, trust, liveStore)
            live = okLive and type(s) == 'table' and s or nil
        end

        if live then
            if w[3] == 'm1' then
                -- (alliances, cap allyset1) fields 22-23: the built-in set running (s / a / -), "p" when the plan in use chose it
                local builtin = live.builtin == 'alliance' and 'a' or (live.builtin == 'stock' and 's' or '-')
                -- (2026-12-15) fields 21-23 (party, built-in set, from a plan) only with alliances switched on: off, the release's line
                if alliancesOn() then
                    G.reply(player, w[2], 'mate', mate.slot, mate.id, mate.name, jobName(mate.mjob), level,
                        subName, chosen, trust and 1 or 0, subLevel, live.state, live.why, live.live, live.fb, live.dropped, kind, presence, stays, party,
                        builtin, live.fromPlan and 'p' or '-')
                else
                    G.reply(player, w[2], 'mate', mate.slot, mate.id, mate.name, jobName(mate.mjob), level,
                        subName, chosen, trust and 1 or 0, subLevel, live.state, live.why, live.live, live.fb, live.dropped, kind, presence, stays)
                end
            else
                G.reply(player, w[2], 'mate', mate.slot, mate.id, mate.name, jobName(mate.mjob), level,
                    subName, chosen, trust and 1 or 0, subLevel, live.state, live.why, live.live, live.fb, live.dropped)
            end
        elseif w[3] == 'm1' then
            -- (review #68) without the live fields, an editor that asked still gets kind and presence as fields 18-19
            if alliancesOn() then
                G.reply(player, w[2], 'mate', mate.slot, mate.id, mate.name, jobName(mate.mjob), level,
                    subName, chosen, trust and 1 or 0, subLevel, '-', '-', '-', '-', '-', kind, presence, stays, party)
            else
                G.reply(player, w[2], 'mate', mate.slot, mate.id, mate.name, jobName(mate.mjob), level,
                    subName, chosen, trust and 1 or 0, subLevel, '-', '-', '-', '-', '-', kind, presence, stays)
            end
        else
            G.reply(player, w[2], 'mate', mate.slot, mate.id, mate.name, jobName(mate.mjob), level,
                subName, chosen, trust and 1 or 0, subLevel)
        end

        count = count + 1
    end

    G.reply(player, w[2], 'end', count)
end

requests.list = function(player, w)
    local R, St = rulesets(), store()
    if R == nil or St == nil then
        G.reply(player, w[2], 'err', 'server', 'the Rule Set files are missing on the server')
        return
    end

    local charId = player:getID()
    local loaded = R.load()
    local count = 0
    for _, set in ipairs(loaded.list) do
        if (w[3] == nil or set.job == w[3]) and visible(set, charId) then
            G.reply(player, w[2], 'set', set.num, set.job, #set.rules, flags(set, charId), St.rev(set), set.id,
                (string.gsub(set.name, '|', ' ')))
            count = count + 1
        end
    end

    for _, problem in ipairs(loaded.problems) do
        G.reply(player, w[2], 'prob', problem)
    end

    G.reply(player, w[2], 'end', count)
end

requests.get = function(player, w)
    local R, St = rulesets(), store()
    local num = tonumber(w[3] or '')
    if R == nil or St == nil or num == nil then
        G.reply(player, w[2], 'err', 'badreq', 'get needs a Rule Set number')
        return
    end

    local charId = player:getID()
    local set = R.load().byNum[num]
    if set == nil or not visible(set, charId) then
        G.reply(player, w[2], 'err', 'missing', 'no usable Rule Set with that number')
        return
    end

    G.reply(player, w[2], 'hdr', set.num, set.job, flags(set, charId), St.rev(set), set.id, set.name)
    local count = 0
    -- (2026-12-16) "get <n> <num> h": the editor shows a row held while alliances are switched off (R.heldRow) as what it is,
    -- GSQ|n|held|i|<what it does>; it keeps it on a save (G.save puts it back). Without "h", as the release: "?"
    local knowsHeld = w[4] == 'h' and type(R.heldRow) == 'function'
    heldAware[charId] = knowsHeld
    for i, rule in ipairs(set.rules) do
        if knowsHeld and R.heldRow(rule) then
            local action = type(rule.action) == 'table' and rule.action or {}
            G.reply(player, w[2], 'held', i, string.format('%s -> %s %s', tostring(rule.target), tostring(action[1]), tostring(action[2] or '')))
        else
            -- a rule longer than one line comes in segments: GSQ|n|rule|i|seg/segs|part
            -- (review R2/R3) a row of alliances to an editor without "h": "?" (it keeps the row as it is and the set read-only),
            -- whatever the switch; G.save puts it back
            local text = nil
            if knowsHeld or type(R.allianceRow) ~= 'function' or not R.allianceRow(rule) then
                text = G.encodeRule(rule, i)
            end

            text = text or '?'
            local room = REPLY_MAX - #string.format('GSQ|%s|rule|%d|9/9|', w[2], i)
            local segs = math.max(1, math.ceil(#text / room))
            for seg = 1, segs do
                G.reply(player, w[2], 'rule', i, seg .. '/' .. segs, string.sub(text, (seg - 1) * room + 1, seg * room))
            end
        end

        count = count + 1
    end

    G.reply(player, w[2], 'end', count)
end

-- the targets, conditions and families of a catalog (cat and catm alike). withJa: the addon reads job ability arguments
-- (catm "j", version 5). Names that need the batch's map server (R.ENGINE_NAMES) only when it is there.
-- (version 6) withMod: the addon reads modifier arguments (catm "jm"); an older addon's check refuses a whole catalog
-- with an entry kind it does not know, so MOD_LT is only sent when asked for
-- (version 11) withCount: the addon reads the enemy family (y) and count (p, q) arguments (catm "jmf")
-- (version 12) withV12: the addon reads the long rule form (catm "jmfs"): ERASABLE and the target ENEMY_ADD are offered, with
-- the feedback batch's map server (R.subjectReady)
-- (2026-11-29) withEco: the addon reads the ecosystem argument (o) of ENEMY_ECOSYSTEM (catm "jmfso")
-- (2026-12-03) withHealer: the addon knows the target HEALER, the Healer role conditions and the immunity argument (i) of
-- IMMUNE_TO / NOT_IMMUNE_TO (catm "jmfsoh"); offered with this map server (R.healerReady)
-- (Gambits-only plan) withGo: the addon knows pet rows and weapon skill rows (catm "jmfsohg"): the pet conditions and
-- SC_PARTNER_READY are offered, with this map server (R.petReady / R.wsReady)
-- (2026-12-13) withName: the addon knows the hate conditions and the name argument (w) (catm "jmfsohgw"); R.hateNameReady
-- (alliances, 2026-12-13) withAlly: the addon knows the conditions ENEMY_WATCH, ENEMY_EFFECTS and ENEMY_KILL_NEXT,
-- the name argument (w) and the effect list argument (x) (catm "jmfsohga" / "jmfsohgwa"); R.allianceReady
-- (alliances, 2026-12-14) withAlly2: the addon knows NOT_FOUGHT, READYING_MS_AOE and CASTING_MA_AOE (catm "jmfsohgab" /
-- "jmfsohgwab"); R.allyStockReady
-- (alliances, 2026-12-14) withAllyHate: the addon knows HATE_LT_TANK (catm "jmfsohgabt" / "jmfsohgwabt"); R.allyHateReady
local function baseLists(R, withJa, withMod, withCount, withV12, withEco, withHealer, withGo, withName, withAlly, withAlly2, withAllyHate, withMainTank)
    local engineOk = R.engineReady == nil or R.engineReady()
    local healerOk = withHealer and R.healerReady ~= nil and R.healerReady()
    local engine2Ok = R.engine2Ready == nil or R.engine2Ready()
    local engine3Ok = R.engine3Ready == nil or R.engine3Ready()
    local engine4Ok = withV12 and R.subjectReady ~= nil and R.subjectReady()
    local function offered(name)
        return (engineOk or not (R.ENGINE_NAMES and R.ENGINE_NAMES[name]))
            and (engine2Ok or not (R.ENGINE2_NAMES and R.ENGINE2_NAMES[name]))
            and (engine3Ok or not (R.ENGINE3_NAMES and R.ENGINE3_NAMES[name]))
            and (engine4Ok or not (R.ENGINE4_NAMES and R.ENGINE4_NAMES[name]))
    end

    local lists = {}
    lists.t = {}
    local targets = {}
    for i, t in ipairs(TARGETS) do
        targets[i] = t
    end
    targets[#targets + 1] = 'ENEMY_ADD' -- (version 12, F21: offered only with withV12 and the map server, see offered)
    targets[#targets + 1] = 'HEALER'    -- (2026-12-03: only with withHealer and this map server)
    for _, t in ipairs(targets) do
        if (ai == nil or ai.t == nil or ai.t[t] ~= nil) and offered(t) and (t ~= 'HEALER' or healerOk) then
            lists.t[#lists.t + 1] = t
        end
    end

    -- every condition a Rule Set may hold: no argument (n), a whole number range (r:low:high), a status effect (e) or
    -- (version 5, withJa) a job ability (j); the addon offers the agreed subset for new rules and shows the others in
    -- existing rules
    lists.c = {}
    for name, spec in pairs(R.CONDITIONS) do
        if not offered(name) or (ai ~= nil and ai.c ~= nil and ai.c[name] == nil)
            or (name == 'OUT_OF_COMBAT' and not (withV12 and R.ecosystemReady ~= nil and R.ecosystemReady()))
            or (R.COR_NAMES ~= nil and R.COR_NAMES[name] and not (withV12 and R.corReady ~= nil and R.corReady()))
            or (R.ROLE_COND_NAMES ~= nil and R.ROLE_COND_NAMES[name] and not (withV12 and R.roleCondReady ~= nil and R.roleCondReady()))
            or (R.ROLE_NOT_NAMES ~= nil and R.ROLE_NOT_NAMES[name] and not (withV12 and R.roleNotReady ~= nil and R.roleNotReady()))
            or (R.LOGIC_NAMES ~= nil and R.LOGIC_NAMES[name] and not (withV12 and R.logicReady ~= nil and R.logicReady()))
            or (R.HEALER_NAMES ~= nil and R.HEALER_NAMES[name] and not healerOk)
            -- (2026-12-05) takes physical / magic damage: with the editor that knows the immunity conditions and this map server
            or (R.DMGTAKE_NAMES ~= nil and R.DMGTAKE_NAMES[name] and not (healerOk and R.dmgTakeReady ~= nil and R.dmgTakeReady()))
            or (R.PET_COND_NAMES ~= nil and R.PET_COND_NAMES[name] and not (withGo and R.petReady ~= nil and R.petReady()))
            or (R.HATENAME_NAMES ~= nil and R.HATENAME_NAMES[name] and not (withName and R.hateNameReady ~= nil and R.hateNameReady()))
            or (R.ALLY_COND_NAMES ~= nil and R.ALLY_COND_NAMES[name] and not (withAlly and R.allianceReady ~= nil and R.allianceReady()))
            or (R.ALLY_STOCK_NAMES ~= nil and R.ALLY_STOCK_NAMES[name] and not (withAlly2 and R.allyStockReady ~= nil and R.allyStockReady()))
            or (R.ALLY_HATE_NAMES ~= nil and R.ALLY_HATE_NAMES[name] and not (withAllyHate and R.allyHateReady ~= nil and R.allyHateReady()))
            or (R.MAIN_TANK_NAMES ~= nil and R.MAIN_TANK_NAMES[name] and not (withMainTank and R.mainTankReady ~= nil and R.mainTankReady()))
            or (name == 'SC_PARTNER_READY' and not (withGo and R.wsReady ~= nil and R.wsReady()))
            -- (2026-12-16) "Ability ready": with an editor of the name conditions (0.4.40+) and this map server
            or (name == 'JA_READY' and not (withName and R.jaReadyReady ~= nil and R.jaReadyReady()))
            -- (2026-12-27) the luopan and rune conditions of the optional jobs: with this map server
            or (R.OPT_JOB_NAMES ~= nil and R.OPT_JOB_NAMES[name] and not (R.optJobsReady ~= nil and R.optJobsReady()))
            -- (2026-12-28) a condition only an optional job can meet is listed only while that job's switch is on: with
            -- it off the editor of an era world offers nothing of these jobs
            or (G.OPTIONAL_JOB_CONDS[name] ~= nil and not G.optionalJobOpen(G.OPTIONAL_JOB_CONDS[name]))
            or (R.REACH_NAMES ~= nil and R.REACH_NAMES[name] and not (withGo and R.wsOnlyReady ~= nil and R.wsOnlyReady()))
            -- (2026-12-10) the 2-hour and weakness conditions: with an editor of the immunity conditions and this map server
            or (R.SUGGEST_NAMES ~= nil and R.SUGGEST_NAMES[name] and not (healerOk and R.suggestReady ~= nil and R.suggestReady())) then
            -- (not on this server; 2026-11-29: OUT_OF_COMBAT needs that map server; 2026-11-30: the roll conditions too;
            -- 2026-12-01: lucky / not lucky and the role conditions too)
        elseif spec == 'ja' then
            if withJa then
                lists.c[#lists.c + 1] = name .. ':j'
            end
        elseif spec == 'none' then
            lists.c[#lists.c + 1] = name .. ':n'
        elseif spec == 'effect' then
            lists.c[#lists.c + 1] = name .. ':e'
        elseif spec == 'mod' then
            if withMod then
                lists.c[#lists.c + 1] = name .. ':m' -- (version 6: the addon knows the modifiers and their ranges, R.MODS)
            end
        elseif spec == 'family' or spec == 'pcount' or spec == 'ecount' then
            if withCount then
                -- (version 11, F1/F2) y = a monster family name (xi.mobFamily), p = a party count, q = an enemy count
                lists.c[#lists.c + 1] = name .. ':' .. ({ family = 'y', pcount = 'p', ecount = 'q' })[spec]
            end
        elseif spec == 'ecosys' then
            -- (2026-12-06) NOT_ENEMY_ECOSYSTEM only with the map server that has it (R.notEcoReady)
            if withEco and R.ecosystemReady ~= nil and R.ecosystemReady()
                and (name ~= 'NOT_ENEMY_ECOSYSTEM' or (R.notEcoReady ~= nil and R.notEcoReady())) then
                lists.c[#lists.c + 1] = name .. ':o' -- o = an ecosystem name (xi.ecosystem)
            end
        elseif spec == 'immunity' then
            if healerOk then
                lists.c[#lists.c + 1] = name .. ':i' -- (2026-12-03) i = an immunity name (xi.immunity: SLOW, BLIND ...)
            end
        elseif spec == 'dmgtype' or spec == 'twohour' then
            -- (2026-12-10) k = a name from a list the editor knows for that condition: a damage type (R.WEAKNESS_TYPES:
            -- SLASHING ... DARK) or a 2-hour (R.TWO_HOUR_TYPES: ANY, CHAINSPELL ...)
            lists.c[#lists.c + 1] = name .. ':k'
        elseif spec == 'name' then
            lists.c[#lists.c + 1] = name .. ':w' -- (2026-12-13) w = a monster's or a move's plain name
        elseif spec == 'effects' then
            lists.c[#lists.c + 1] = string.format('%s:x', name) -- (alliances) x = one to three status effects, joined by "."
        elseif type(spec) == 'table' then
            lists.c[#lists.c + 1] = string.format('%s:r:%d:%d', name, spec[1], spec[2])
        end
    end

    table.sort(lists.c)
    lists.f = {}
    local known = xi and xi.magic and xi.magic.spellFamily
    for _, name in ipairs(FAMILIES) do
        if (known == nil or known[name] ~= nil) and contentEnabled(FAMILY_CONTENT[name]) then
            lists.f[#lists.f + 1] = name
        end
    end

    return lists
end

requests.cat = function(player, w)
    local R = rulesets()
    local job, sub = JOBS[w[3] or ''], JOBS[w[4] or '']
    if R == nil or job == nil then
        G.reply(player, w[2], 'err', 'badreq', 'cat needs a job like WHM')
        return
    end

    local lists = baseLists(R)

    -- job abilities of the job (and the given sub job): name:level (s = sub job), from the U13 table; the server still
    -- checks each one when the mate is called (level, sub job, merits)
    lists.j = {}
    local okData, data = pcall(require, 'modules/custom/lua/squad_ja_jobs_data')
    optionalJobs.patchAbilities(okData and data or nil) -- (2026-12-25) this world's levels for the optional jobs
    local ids = xi and (rawget(xi, 'jobAbility') or rawget(xi, 'ja'))
    if okData and type(data) == 'table' and type(data.abilities) == 'table' and type(ids) == 'table' then
        local names = {}
        for name, id in pairs(ids) do
            names[id] = names[id] or name
        end

        local rows = {}
        for id, row in pairs(data.abilities) do
            if type(row) == 'table' and (row[1] == job or (sub ~= nil and row[1] == sub)) and id < 512 and id ~= 55
                and names[id] and abilityLoaded(id) then
                rows[#rows + 1] = { name = names[id], level = row[2] or 0, main = row[1] == job }
            end
        end

        table.sort(rows, function(a, b)
            if a.main ~= b.main then
                return a.main
            end

            if a.level ~= b.level then
                return a.level < b.level
            end

            return a.name < b.name
        end)
        for _, row in ipairs(rows) do
            lists.j[#lists.j + 1] = string.format('%s:%d%s', row.name, row.level, row.main and '' or 's')
        end
    end

    -- specific spells the job (and sub job) learn by SPELL_MAX_LV: name:level (s = sub job), from squad_spell_jobs_data.lua
    -- (made from sql/spell_list.sql); only names the server knows (xi.magic.spell). A spell both jobs learn is listed once,
    -- for the main job.
    lists.s = {}
    local okSp, spells = pcall(require, 'modules/custom/lua/squad_spell_jobs_data')
    optionalJobs.patchSpells(okSp and spells or nil) -- (2026-12-25) this world's tags and levels for the optional jobs
    local spellIds = xi and xi.magic and xi.magic.spell
    if okSp and type(spells) == 'table' and type(spells.spells) == 'table' then
        local rows = {}
        for _, row in pairs(spells.spells) do
            local name, levels = row[1], row[2]
            if type(name) == 'string' and type(levels) == 'table' and (type(spellIds) ~= 'table' or spellIds[name] ~= nil)
                and contentEnabled(row.ct) then
                local mainLv, subLv = levels[job], sub and levels[sub] or nil
                if mainLv and mainLv <= SPELL_MAX_LV then
                    rows[#rows + 1] = { name = name, level = mainLv, main = true }
                elseif subLv and subLv <= SPELL_MAX_LV then
                    rows[#rows + 1] = { name = name, level = subLv, main = false }
                end
            end
        end

        table.sort(rows, function(a, b)
            if a.main ~= b.main then
                return a.main
            end

            if a.level ~= b.level then
                return a.level < b.level
            end

            return a.name < b.name
        end)

        for _, row in ipairs(rows) do
            lists.s[#lists.s + 1] = string.format('%s:%d%s', row.name, row.level, row.main and '' or 's')
        end
    end

    replyCatalog(player, w[2], lists)
end
-- ---------------------------------------------------------------- (version 4) one squad mate's own catalog
-- The levels a call uses, without Level Sync: squad.lua's levelsFor (exported as xi.squad.levelsFor). ok, main, sub, subLevel
function G.levels(mate, player)
    -- (unified gambits) a gambit-engine member: its own levels
    if mate.entity ~= nil then
        return true, mate.entity:getMainLvl(), mate.entity:getSubJob(), mate.entity:getSubLvl()
    end

    local levelsFor = xi and xi.squad and xi.squad.levelsFor
    if type(levelsFor) ~= 'function' then
        return false
    end

    local ok, main, sub, subLevel = pcall(levelsFor, mate, nil, player)
    if not ok or type(main) ~= 'number' then
        return false
    end

    return true, main, sub or 0, subLevel or 0
end

-- trustutils.cpp's spell groups (spell.h SPELLGROUP_*)
local GROUP_BLUE, GROUP_SUMMONING, GROUP_GEOMANCY, GROUP_TRUST = 3, 5, 7, 8
local SCROLL_LEVEL = 18 -- with spells from scrolls: from this level only learned spells (trustutils.cpp)
G.SQUAD_SPELL_KEY = 60000 -- squad_unlock rows of learned spells (squad.lua SQUAD_SPELL_KEY)

-- The spells a mate has, by the rules trustutils.cpp uses when it builds a squad mate's spell list, and the spells its
-- jobs and levels allow that cannot be confirmed here. Returns s, u (lists of "NAME:level" / "NAME:levels")
-- (unified gambits, 2026-12-09 test: Mage's Ballad showed "not confirmed" for a Bard bot that knew it) character: a bot of
-- the party or the player. A character learns its own spells, so it is asked (hasSpell) instead of the squad's scroll list.
-- (2026-12-28) the conditions only one optional job can meet -> that job; G.optionalJobOpen: is its switch on
G.OPTIONAL_JOB_CONDS = { NO_SAMBA = 19, NO_MAX_RUNE = 22, HAS_RUNES = 22, NO_RUNE_FOR_CAST = 22, PET_FAR_FROM_ENEMY = 21 }
function G.optionalJobOpen(job)
    return okOptionalJobs and type(optionalJobs) == 'table' and optionalJobs.open(job) == true
end

-- (2026-12-28, optional jobs) the spells only the optional jobs learn (optional_jobs_spells_data.lua): taught at their
-- level, never from a scroll
G.optionalOwnSpells = nil
function G.optionalOwnSpell(id)
    if G.optionalOwnSpells == nil then
        G.optionalOwnSpells = {}
        local okO, own = pcall(require, 'modules/custom/lua/optional_jobs_spells_data')
        for _, list in pairs(okO and type(own) == 'table' and own or {}) do
            for _, row in ipairs(list) do
                G.optionalOwnSpells[row[2]] = true
            end
        end
    end

    return G.optionalOwnSpells[id] == true
end

function G.mateSpells(player, mjob, main, sub, subLevel, character)
    local s, u = {}, {}
    local okSp, data = pcall(require, 'modules/custom/lua/squad_spell_jobs_data')
    optionalJobs.patchSpells(okSp and data or nil) -- (2026-12-25) this world's tags and levels for the optional jobs
    if not okSp or type(data) ~= 'table' or type(data.spells) ~= 'table' then
        return s, u
    end

    local flags = (tonumber(data.version) or 1) >= 2 -- (version 1 has no group or scroll flags: nothing can be confirmed)
    local scrollsKnown, scrolls = type(rawget(_G, 'squadScrollsOn')) == 'function', false
    if scrollsKnown then
        local okS, on = pcall(squadScrollsOn, player) -- (2026-11-30: the player's own rule, Hardcore or not)
        scrollsKnown, scrolls = okS, okS and on == true
    end

    local learned = {}
    if scrolls then
        local okU, unlocks = pcall(function() return GetSquadUnlocks(player:getID()) end)
        if okU and type(unlocks) == 'table' then
            for key in pairs(unlocks) do
                if type(key) == 'number' and key > G.SQUAD_SPELL_KEY then
                    learned[key - G.SQUAD_SPELL_KEY] = true
                end
            end
        else
            scrollsKnown = false
        end
    end

    local spellIds = xi and xi.magic and xi.magic.spell
    local rows = {}
    for id, row in pairs(data.spells) do
        local name, levels, group = row[1], row[2], row.g
        if type(name) == 'string' and type(levels) == 'table' and (type(spellIds) ~= 'table' or spellIds[name] ~= nil)
            and contentEnabled(row.ct) then
            local byMain = levels[mjob] ~= nil and levels[mjob] <= main
            local bySub = sub ~= 0 and levels[sub] ~= nil and levels[sub] <= subLevel
            if byMain or bySub then
                local at = math.min(byMain and levels[mjob] or 255, bySub and levels[sub] or 255)
                local kind
                if not flags then
                    kind = 'u'
                elseif group == GROUP_TRUST or group == GROUP_SUMMONING or (group == GROUP_GEOMANCY and mjob ~= 21) then
                    kind = nil -- never in a squad mate's spell list (Geomancy: only a main Geomancer's, 2026-12-25)
                elseif group == GROUP_BLUE then
                    -- blue magic only for a Blue Mage, and which of it is SET is decided when it is called (slots, points)
                    kind = (mjob == 16 or sub == 16) and 'u' or nil
                elseif character == nil and G.optionalOwnSpell(id) then
                    kind = 's' -- (2026-12-28) an optional job's own spell: known by level, no scroll (trustutils.cpp optionalOwn)
                elseif row.sc ~= true and not G.optionalOwnSpell(id) then
                    kind = nil -- no scroll: a monster's version that only shares the job levels
                elseif character ~= nil then
                    local okH, has = pcall(function()
                        return character:hasSpell(id)
                    end)
                    kind = (okH and has) and 's' or 'u'
                elseif at < SCROLL_LEVEL or (scrollsKnown and not scrolls) then
                    kind = 's'
                elseif scrollsKnown and learned[id] then
                    kind = 's'
                else
                    kind = 'u' -- needs its scroll (or the scroll option could not be read)
                end

                if kind then
                    rows[#rows + 1] = { kind = kind, name = name, level = at, main = byMain }
                end
            end
        end
    end

    table.sort(rows, function(a, b) return a.name < b.name end)
    for _, row in ipairs(rows) do
        local list = row.kind == 's' and s or u
        list[#list + 1] = string.format('%s:%d%s', row.name, row.level, row.main and '' or 's')
    end

    return s, u
end

-- The job abilities a mate may use by the U13 rules (the same A.reason squad.lua's addGambit applies when it is called)
-- (2026-12-18, Discord blitz "New squadmate merit abilities...") outMate: the mate's character when it is out (mateOut), so a
-- body with the Owner Merits perk off is checked against its own merits (A.meritHolder); nil: the player's, as before
function G.mateAbilities(player, mjob, main, sub, subLevel, outMate)
    local out = {}
    local okA, A = pcall(require, 'modules/custom/lua/squad_ability_rules')
    local okData, data = pcall(require, 'modules/custom/lua/squad_ja_jobs_data')
    optionalJobs.patchAbilities(okData and data or nil) -- (2026-12-25) this world's levels for the optional jobs
    local ids = xi and (rawget(xi, 'jobAbility') or rawget(xi, 'ja'))
    if not okA or type(A) ~= 'table' or type(A.reason) ~= 'function' or not okData or type(data) ~= 'table'
        or type(data.abilities) ~= 'table' or type(ids) ~= 'table' then
        return out -- fail closed: nothing offered without the rules
    end

    local names = {}
    for name, id in pairs(ids) do
        names[id] = names[id] or name
    end

    local holder = player
    if outMate ~= nil and type(A.meritHolder) == 'function' then
        local okH, who = pcall(A.meritHolder, player, outMate)
        holder = (okH and who ~= nil) and who or player
    end

    local m = { job = mjob, level = main, subJob = sub, subLevel = subLevel, owner = holder }
    local rows = {}
    for id, row in pairs(data.abilities) do
        if type(row) == 'table' and (row[1] == mjob or (sub ~= 0 and row[1] == sub)) and id < 512 and id ~= 55 and names[id]
            and abilityLoaded(id) then
            local okR, why = pcall(A.reason, m, id, names[id])
            if okR and why == nil then
                rows[#rows + 1] = { name = names[id], level = row[2] or 0, main = row[1] == mjob }
            end
        end
    end

    table.sort(rows, function(a, b) return a.name < b.name end)
    for _, row in ipairs(rows) do
        out[#out + 1] = string.format('%s:%d%s', row.name, row.level, row.main and '' or 's')
    end

    return out
end

requests.catm = function(player, w)
    local R = rulesets()
    local slot = tonumber(w[3] or '')
    if R == nil or slot == nil then
        G.reply(player, w[2], 'err', 'badreq', 'catm needs a squad slot')
        return
    end

    local mate
    for _, m in ipairs(squadOf(player)) do
        if m.slot == slot then
            mate = m
        end
    end

    if mate == nil then
        G.reply(player, w[2], 'err', 'missing', 'no squad mate in that slot')
        return
    end

    local ok, main, sub, subLevel = G.levels(mate, player)
    if not ok then
        G.reply(player, w[2], 'err', 'server', 'this server cannot tell the mate\'s levels (squad.lua without xi.squad.levelsFor)')
        return
    end

    -- "j" (version 5) / "jm" (version 6) / "jmf" (version 11) / "jmfs" (version 12): which argument kinds the addon reads
    -- (2026-11-29) "jmfso": as jmfs, and the addon reads the ecosystem argument (o) of ENEMY_ECOSYSTEM
    -- (2026-12-03) "jmfsoh": as jmfso, and the addon knows the Healer role, the target HEALER and the immunity argument (i)
    -- (Gambits-only plan) "jmfsohg": as jmfsoh, and the addon knows pet rows and weapon skill rows
    local flags = w[4] or ''
    -- (2026-12-13) "jmfsohgw": as jmfsohg, and the addon knows the hate conditions and the name argument (w)
    -- (alliances, 2026-12-13) a trailing "a" ("jmfsohga", "jmfsohgwa"): the addon knows the alliance conditions too
    -- (alliances, 2026-12-14) "ab" ("jmfsohgab", "jmfsohgwab"): and the Stock sets' alliance conditions (cap ally2)
    -- (alliances, 2026-12-14) "abt" ("jmfsohgabt", "jmfsohgwabt"): and the tank-relative hate condition (cap allyhate1)
    -- (2026-12-17) "abtk": and "the main tank is not on this monster" (cap maintank1)
    local mainTank = flags == 'jmfsohgabtk' or flags == 'jmfsohgwabtk'
    flags = mainTank and string.sub(flags, 1, -2) or flags
    local allyHate = flags == 'jmfsohgabt' or flags == 'jmfsohgwabt'
    local allies2 = flags == 'jmfsohgab' or flags == 'jmfsohgwab' or allyHate
    local allies = flags == 'jmfsohga' or flags == 'jmfsohgwa' or allies2
    local names = flags == 'jmfsohgw' or flags == 'jmfsohgwa' or flags == 'jmfsohgwab' or flags == 'jmfsohgwabt'
    local go = flags == 'jmfsohg' or names or allies
    local healer = flags == 'jmfsoh' or go
    local v12 = flags == 'jmfs' or flags == 'jmfso' or healer
    local v11 = flags == 'jmf' or v12
    local lists = baseLists(R, flags == 'j' or flags == 'jm' or v11, flags == 'jm' or v11, v11, v12, flags == 'jmfso' or healer,
        healer, go, names, allies, allies2, allyHate, mainTank)
    -- (2026-12-18, Discord blitz "New squadmate merit abilities...") its character when out: a body's own merits count
    local okOut, outMate = pcall(mateOut, player, mate.id)
    lists.j = G.mateAbilities(player, mate.mjob, main, sub, subLevel, okOut and outMate or nil)
    lists.s, lists.u = G.mateSpells(player, mate.mjob, main, sub, subLevel, (mate.bot or mate.me) and mate.entity or nil)
    replyCatalog(player, w[2], lists, CATM_KINDS)
end
requests.chk = function(player, w)
    local R = rulesets()
    local slot, num = tonumber(w[3] or ''), tonumber(w[4] or '')
    if R == nil or slot == nil or num == nil then
        G.reply(player, w[2], 'err', 'badreq', 'chk needs a slot and a Rule Set number')
        return
    end

    local mate
    for _, m in ipairs(squadOf(player)) do
        if m.slot == slot then
            mate = m
        end
    end

    local set = R.load().byNum[num]
    if mate == nil or set == nil then
        G.reply(player, w[2], 'err', 'missing', 'no such squad mate or Rule Set')
        return
    end

    local mob = mateOut(player, mate.id)
    if mob == nil then
        G.reply(player, w[2], 'err', 'notout', 'call the squad mate first; the check uses its levels now')
        return
    end

    -- (2026-12-26) whose merits count, as the build of its rules asks (squad_rulesets.lua R.forMob)
    local okA, A = pcall(require, 'modules/custom/lua/squad_ability_rules')
    local holder = player
    if okA and type(A) == 'table' and type(A.meritHolder) == 'function' then
        local okH, who = pcall(A.meritHolder, player, mob)
        holder = (okH and who ~= nil) and who or player
    end

    local m = { job = mob:getMainJob(), level = mob:getMainLvl(), subJob = mob:getSubJob() or 0, subLevel = mob:getSubLvl() or 0,
                owner = holder }
    local _, dropped = R.usableRules(set, m)
    for _, d in ipairs(dropped) do
        -- the reason is text for the player: shortened to fit one line (data is never shortened)
        local room = REPLY_MAX - #string.format('GSQ|%s|chk|%s|', w[2], tostring(d[1]))
        local why = (string.gsub(tostring(d[2]), '[|\r\n]', ' '))
        if #why > room then
            why = string.sub(why, 1, room - 3) .. '...'
        end

        G.reply(player, w[2], 'chk', d[1], why)
    end

    -- (version 4) the levels it was checked at: the summoned mate's current ones, Level Sync included
    G.reply(player, w[2], 'end', #dropped, m.level, m.subJob ~= 0 and jobName(m.subJob) or '-', m.subLevel)
end

-- ---------------------------------------------------------------- (version 5) weapon skill settings (squad_ws.lua)
local function mateInSlot(player, slotText)
    local slot = tonumber(slotText or '')
    for _, m in ipairs(squadOf(player)) do
        if slot ~= nil and m.slot == slot then
            return m
        end
    end

    return nil
end

-- (2026-12-13, cap rulestat1) what each rule of a member out is doing now; the editor asks every few seconds while the running
-- set is shown. rst lines of "row:state:argument:used:target;..." (squad_rule_notes.lua), then the number of the set that
-- runs (0 = the Stock set, '-' = not known), how many rules it has and the seconds since the engine looked at them ('-' = never)
-- (alliances, cap ally1) the spell families, spells and job abilities the game lets reach past the caster's own party (their
-- targets include the alliance, or the dead): squad_rulesets.lua R.scopeWide. Every other action keeps a rule in its own party.
requests.awd = function(player, w)
    -- (2026-12-15) with alliances switched off the release's answer to a request it does not know
    if not alliancesOn() then
        G.reply(player, w[2] or '-', 'err', 'badreq', 'unknown request')
        return
    end

    local R = rulesets()
    if R == nil or type(R.scopeWide) ~= 'function' or not R.allianceReady() then
        G.reply(player, w[2], 'err', 'badreq', 'awd needs the updated map server')
        return
    end

    local lists = { f = {}, s = {}, j = {} }
    for kind, from in pairs({ f = { 'family', xi.magic.spellFamily }, s = { 'spell', xi.magic.spell }, j = { 'ja', xi.jobAbility or xi.ja } }) do
        for name, id in pairs(type(from[2]) == 'table' and from[2] or {}) do
            -- (spell ids from 896 on are Trusts: their names are people, not spells)
            if type(name) == 'string' and type(id) == 'number' and (kind ~= 's' or id < 896) and R.scopeWide({ from[1], name }) then
                lists[kind][#lists[kind] + 1] = name
            end
        end

        table.sort(lists[kind])
    end

    replyCatalog(player, w[2], lists, { 'f', 's', 'j' })
end

requests.rst = function(player, w)
    local notes, mate = G.ruleNotes(), mateInSlot(player, w[3])
    if notes == nil or mate == nil then
        G.reply(player, w[2], 'err', 'badreq', 'rst needs the slot of a squad mate and the updated map server')
        return
    end

    local mob = mateOut(player, mate.id)
    local now = mob ~= nil and notes.read(mob) or nil
    if now == nil then
        G.reply(player, w[2], 'err', 'notout', 'no rules are known for this squad mate now')
        return
    end

    local lines = notes.lines(now.rows, REPLY_MAX - #string.format('GSQ|%s|rst|', w[2]))
    for _, line in ipairs(lines) do
        G.reply(player, w[2], 'rst', line)
    end

    G.reply(player, w[2], 'end', #lines, mob:getLocalVar('SQUAD_RS_LIVE'), now.total, now.looked or '-')
end

-- (owner, 2026-12-07, the sweep) the Weapon Skills settings are gone (Control, Mode, TP, the chosen weapon skill; the file
-- squad_ws.lua): when a member uses a weapon skill, and which one, are the weapon skill rules of its Rule Set. The three
-- requests of the old panel answer that; "wsl" (the weapon skills a called member can use now) stays, for the editor's
-- "Weapon skill: <name>" rule.
local function wsGone(player, w)
    G.reply(player, w[2], 'err', 'gone', 'the Weapon Skills settings are gone: a weapon skill rule in the Rule Set says when and which')
end

requests.wsg = wsGone
requests.wss = wsGone
requests.wsa = wsGone

-- the ids and names of the weapon skills a called member can use now (nil: this map server cannot list them)
local function usableWeaponSkills(trust)
    local fn = rawget(_G, 'GetSquadWeaponSkillIds')
    if trust == nil or type(fn) ~= 'function' then
        return nil
    end

    local ok, list = pcall(fn, trust)
    return (ok and type(list) == 'table') and list or nil
end
-- the weapon skill names a reply carries: letters, digits and _ only ("Tachi: Enpi" -> Tachi_Enpi)
function G.wsWireName(name)
    return (string.gsub(string.gsub(tostring(name or ''), ' ', '_'), '[^%w_]', ''))
end

requests.wsl = function(player, w)
    local mate = mateInSlot(player, w[3])
    if mate == nil then
        G.reply(player, w[2], 'err', 'missing', 'no squad mate in that slot')
        return
    end

    local trust = mateOut(player, mate.id)
    local list = trust and usableWeaponSkills(trust)
    if trust == nil then
        G.reply(player, w[2], 'err', 'notout', 'call the squad mate first; its weapon skills depend on what it holds now')
        return
    elseif list == nil then
        G.reply(player, w[2], 'err', 'server', 'this map server cannot list a mate\'s weapon skills')
        return
    end

    local lines, line, size = 0, {}, 0
    local budget = REPLY_MAX - #string.format('GSQ|%s|wsl|', w[2])
    local function flush()
        if #line > 0 then
            G.reply(player, w[2], 'wsl', table.concat(line, ','))
            lines, line, size = lines + 1, {}, 0
        end
    end

    for _, e in ipairs(list) do
        local entry = string.format('%d:%s', tonumber(e.id) or 0, G.wsWireName(e.name))
        local add = #entry + (#line > 0 and 1 or 0)
        if #line > 0 and size + add > budget then
            flush()
            add = #entry
        end

        line[#line + 1] = entry
        size = size + add
    end

    flush()
    G.reply(player, w[2], 'end', lines, #list)
end

-- ---------------------------------------------------------------- (F13, capability "smn") the Summoner section
-- smg <n> <slot>      -> GSQ|n|smn|slot|JOB|avatar|engage|rage|ward|between|idle|rswitch|out|cur|intent|mp|maxmp|eng
--                        avatar 0 Auto, 1-8 and 11 (squad_summoner.lua S.AVATARS), 9 Keep; engage/idle/rswitch 1/0; rage/ward
--                        0 Auto, 1 Off, 2 Rules only; between 0 keep out, 1 release, 2 release when MP is low; cur =
--                        the avatar out now or -, intent = the pact it is on its way to or -; eng 1/0 = this map server
--                        charges perpetuation; then GSQ|n|smr|i|on|PACT|TARGET|COND|ARG|WHEN|protect per rule;
--                        GSQ|n|end|<rules + 1> (every line counted)
-- sms <n> <slot> <avatar> <engage> <rage> <ward> <between> <idle> <rswitch>  -> the smg answer
-- smr <n> <slot> <i> <on> <PACT> <TARGET> <COND> <ARG> <WHEN> <protect>     -> set rule i (1 .. count + 1): smg answer
-- smd <n> <slot> <i>  /  smm <n> <slot> <i> <-1|1>                           -> delete / move rule i: the smg answer
-- smp <n> <slot>      -> GSQ|n|smp|NAME:AVATAR:LEVEL:KIND:AIM:EFFECT:usable,... (lines), GSQ|n|end|lines|count
local function summoner()
    local ok, Smn = pcall(require, 'modules/custom/lua/squad_summoner')
    return ok and type(Smn) == 'table' and type(Smn.getRules) == 'function' and Smn or nil
end

local function smnMate(player, w)
    local Smn, mate = summoner(), mateInSlot(player, w[3])
    if Smn == nil then
        G.reply(player, w[2], 'err', 'server', 'the Summoner file is missing on the server')
    elseif mate == nil then
        G.reply(player, w[2], 'err', 'missing', 'no squad mate in that slot')
    elseif mate.me or (mate.bot and not (rawget(xi, 'v2') and rawget(xi.v2, 'wsset'))) then
        -- (unified gambits, review #68 S1) you are a real character: the section's avatar switch would dismiss your real
        -- avatar (S.release -> despawnPet). (Squadmates V2, botsec1) a bot of the party has the section as a mate-body has:
        -- its choice is stored under its character id, read by bots_pets.lua (smnPrefs), and a fixed avatar is called
        -- through bots_pets.lua (smnChoose), never through the trust switch.
        G.reply(player, w[2], 'err', 'notmate', 'the Summoner section is for squad mates')
    elseif mate.mjob ~= ((xi.job and xi.job.SMN) or 15) then
        G.reply(player, w[2], 'err', 'notsmn', mate.name .. ' is not a Summoner')
    else
        return Smn, mate
    end

    return nil, nil
end

-- (2026-11-30, cap pact1) how many Blood Pact rules the mate's chosen Rule Set has for its main job (0 = none, or no set):
-- with any, the pacts come from the Rule Set and the Summoner section keeps only its avatar settings
-- (2026-12-21) the set it really runs (R.choice: the plan's, its own, else the built-in one): a mate on the Stock set counted as
-- having no pact rules, and the section offered settings and old pact rules that do nothing for it
local function setPactRules(player, mate)
    local R = rulesets()
    if R == nil or type(R.resolve) ~= 'function' or type(R.pactReady) ~= 'function' or not R.pactReady() then
        return 0
    end

    local ok, set = pcall(function()
        if type(R.choice) ~= 'function' or type(R.findChosen) ~= 'function' or type(R.stockSet) ~= 'function' then
            return (R.resolve(player, mate.id, mate.mjob, nil, true))
        end

        local pick = R.choice(player, mateOut(player, mate.id), mate.id, mate.mjob)
        return R.findChosen(pick.num, pick.hash, mate.mjob, nil, true) or R.stockSet(mate.mjob, pick.kind)
    end)
    local n = 0
    for _, rule in ipairs(ok and type(set) == 'table' and type(set.rules) == 'table' and set.rules or {}) do
        if rule.on ~= false and type(rule.action) == 'table' and rule.action[1] == 'pact' then
            n = n + 1
        end
    end

    return n
end

local function replySmn(player, id, Smn, mate)
    local s = Smn.getSettings(player, mate.id)
    local trust = mateOut(player, mate.id)
    local live = trust and Smn.live(trust) or nil
    G.reply(player, id, 'smn', mate.slot, jobName(mate.mjob), player:getCharVar(Smn.choiceVar(mate.id)), s.engage and 1 or 0,
        s.rage, s.ward, s.between, s.idle and 1 or 0, s.ruleSwitch and 1 or 0, trust and 1 or 0,
        live and live.avatar or '-', live and (live.intent or live.sent) or '-', live and live.mp or '-', live and live.maxmp or '-',
        Smn.engineReady() and 1 or 0, s.switchAll and 1 or 0, -- (cap smn3: an older editor ignores the fields it does not know)
        setPactRules(player, mate)) -- (cap pact1: the chosen Rule Set's Blood Pact rules)
    local rules = Smn.getRules(player, mate.id)
    for i, r in ipairs(rules) do
        G.reply(player, id, 'smr', i, r.on and 1 or 0, r.pact, r.target, r.cond, tostring(r.arg), r.when, r.protect and 1 or 0)
    end

    G.reply(player, id, 'end', #rules + 1) -- (the smn line and the rule lines: the editor counts every line)
end

requests.smg = function(player, w)
    local Smn, mate = smnMate(player, w)
    if Smn then
        replySmn(player, w[2], Smn, mate)
    end
end

requests.sms = function(player, w)
    local Smn, mate = smnMate(player, w)
    if Smn == nil then
        return
    end

    local avatar = tonumber(w[4] or '')
    -- (2026-11-30, cap smn4) 10 = None: an avatar only for a pact
    -- (2026-12-21, cap smn5) 11 = Diabolos
    if avatar == nil or avatar < 0 or (avatar > (Smn.NONE or Smn.KEEP) and Smn.AVATARS[avatar] == nil) or avatar ~= math.floor(avatar) then
        G.reply(player, w[2], 'err', 'badreq', 'the avatar must be 0-11')
        return
    end

    local ok, why = Smn.setSettings(player, mate.id, { engage = w[5] ~= '0', rage = tonumber(w[6] or ''), ward = tonumber(w[7] or ''),
        between = tonumber(w[8] or ''), idle = w[9] == '1', ruleSwitch = w[10] ~= '0', switchAll = w[10] == '2' })
    if not ok then
        G.reply(player, w[2], 'err', 'badreq', why)
        return
    end

    -- the Gambits avatar setting is a setting, not an order: no manual hold (an out mate takes it at once, unless it is
    -- already out; S.setChoice checks eligibility and the cost before it releases anything)
    smnChoose(player, Smn, mate, avatar, mateOut(player, mate.id))
    replySmn(player, w[2], Smn, mate)
end

requests.smr = function(player, w)
    local Smn, mate = smnMate(player, w)
    if Smn == nil then
        return
    end

    local n = tonumber(w[4] or '')
    local arg = w[9]
    if arg ~= nil and string.match(arg, '^%d+$') then
        arg = tonumber(arg)
    end

    local ok, why = Smn.setRule(player, mate.id, n, { on = w[5] ~= '0', pact = w[6], target = w[7], cond = w[8], arg = arg,
        when = w[10], protect = w[11] == '1' })
    if not ok then
        G.reply(player, w[2], 'err', 'badreq', why)
        return
    end

    replySmn(player, w[2], Smn, mate)
end

requests.smd = function(player, w)
    local Smn, mate = smnMate(player, w)
    if Smn == nil then
        return
    end

    local ok, why = Smn.deleteRule(player, mate.id, tonumber(w[4] or '') or 0)
    if not ok then
        G.reply(player, w[2], 'err', 'badreq', why)
        return
    end

    replySmn(player, w[2], Smn, mate)
end

requests.smm = function(player, w)
    local Smn, mate = smnMate(player, w)
    if Smn == nil then
        return
    end

    local dir = tonumber(w[5] or '')
    local ok, why = Smn.moveRule(player, mate.id, tonumber(w[4] or '') or 0, (dir == -1 or dir == 1) and dir or 0)
    if not ok then
        G.reply(player, w[2], 'err', 'badreq', why)
        return
    end

    replySmn(player, w[2], Smn, mate)
end

requests.smp = function(player, w)
    local Smn, mate = smnMate(player, w)
    if Smn == nil then
        return
    end

    local okL, level = G.levels(mate, player)
    local has = xi.squad and xi.squad.avatarHas and xi.squad.avatarHas(player) or nil
    -- (2026-12-21) the level 75 pacts need a merit: the player's or the mate's own (squad_ability_rules.lua)
    local holder = player
    local okA, A = pcall(require, 'modules/custom/lua/squad_ability_rules')
    if okA and type(A) == 'table' and type(A.meritHolder) == 'function' then
        local okH, who = pcall(A.meritHolder, player, mateOut(player, mate.id))
        holder = okH and who or player
    end

    local list = Smn.catalog(okL and level or 1, has, holder)
    local lines, line, size = 0, {}, 0
    local budget = REPLY_MAX - #string.format('GSQ|%s|smp|', w[2])
    for _, e in ipairs(list) do
        local entry = string.format('%s:%s:%d:%s:%s:%s:%d', e.name, e.avatar, e.level, e.kind, e.aim, e.effect or '-', e.usable and 1 or 0)
        local add = #entry + (#line > 0 and 1 or 0)
        if #line > 0 and size + add > budget then
            G.reply(player, w[2], 'smp', table.concat(line, ','))
            lines, line, size = lines + 1, {}, 0
            add = #entry
        end

        line[#line + 1] = entry
        size = size + add
    end

    if #line > 0 then
        G.reply(player, w[2], 'smp', table.concat(line, ','))
        lines = lines + 1
    end

    G.reply(player, w[2], 'end', lines, #list)
end

-- (F13) a starter saved as ONE change: nothing is written until the commit, and the commit checks everything first, so a
-- refused part leaves the mate's settings and pact rules exactly as they were (no partial replacement).
-- smb  <n> <slot>                                   -> begin (drops an older unfinished one): GSQ|n|smb|slot|begun, end|1
-- smbs <n> <slot> <avatar> <engage> <rage> <ward> <between> <idle> <rswitch>  -> staged: GSQ|n|smb|slot|settings, end|1
--      <rswitch> 0 off, 1 buffs only, (cap smn3) 2 all pacts
--      (cap smn2) <avatar> "-" keeps the mate's saved avatar choice
-- smbr <n> <slot> <i> <on> <PACT> <TARGET> <COND> <ARG> <WHEN> <protect>     -> staged: GSQ|n|smb|slot|rule|i, end|1
-- smbc <n> <slot> <rules>                            -> commit (all checked, then written): the smg answer
-- smba <n> <slot>                                    -> drop it: GSQ|n|smb|slot|dropped, end|1
-- Each staged part is checked when it arrives (a bad one is refused at once); an unfinished one expires after 120 s.
local staged = {}
local STAGE_SECS = 120

local function stageOf(player, w, Smn, mate)
    local st = staged[player:getID()]
    if st == nil or st.slot ~= mate.slot or os.time() > st.at + STAGE_SECS then
        staged[player:getID()] = nil
        G.reply(player, w[2], 'err', 'nostage', 'no starter save is open for that mate (begin again)')
        return nil
    end

    return st
end

requests.smb = function(player, w)
    local Smn, mate = smnMate(player, w)
    if Smn then
        staged[player:getID()] = { slot = mate.slot, at = os.time(), rules = {} }
        G.reply(player, w[2], 'smb', mate.slot, 'begun')
        G.reply(player, w[2], 'end', 1)
    end
end

requests.smbs = function(player, w)
    local Smn, mate = smnMate(player, w)
    local st = Smn and stageOf(player, w, Smn, mate)
    if st == nil then
        return
    end

    -- (B8, 2026-11-27, cap smn2) avatar "-" = keep the mate's saved avatar choice: a starter changes it only when you
    -- picked one in the draft
    local keepChoice = w[4] == '-'
    local avatar = tonumber(w[4] or '')
    local s = { engage = w[5] ~= '0', rage = tonumber(w[6] or ''), ward = tonumber(w[7] or ''), between = tonumber(w[8] or ''),
                idle = w[9] == '1', ruleSwitch = w[10] ~= '0', switchAll = w[10] == '2' }
    local packed, why = Smn.packSettings(s)
    if not keepChoice and (avatar == nil or avatar < 0 or (avatar > (Smn.NONE or Smn.KEEP) and Smn.AVATARS[avatar] == nil) or avatar ~= math.floor(avatar)) then
        packed, why = nil, 'the avatar must be 0-11 or -'
    end

    if packed == nil then
        G.reply(player, w[2], 'err', 'badreq', why)
        return
    end

    st.settings, st.avatar = s, avatar
    G.reply(player, w[2], 'smb', mate.slot, 'settings')
    G.reply(player, w[2], 'end', 1)
end

requests.smbr = function(player, w)
    local Smn, mate = smnMate(player, w)
    local st = Smn and stageOf(player, w, Smn, mate)
    if st == nil then
        return
    end

    local n = tonumber(w[4] or '')
    local arg = w[9]
    if arg ~= nil and string.match(arg, '^%d+$') then
        arg = tonumber(arg)
    end

    local rule = { on = w[5] ~= '0', pact = w[6], target = w[7], cond = w[8], arg = arg, when = w[10], protect = w[11] == '1' }
    local v, why = Smn.encodeRule(rule)
    if n == nil or n < 1 or n > Smn.MAX_RULES or n ~= math.floor(n) then
        v, why = nil, 'rule number 1-' .. Smn.MAX_RULES
    end

    if v == nil then
        G.reply(player, w[2], 'err', 'badreq', why)
        return
    end

    st.rules[n] = rule
    G.reply(player, w[2], 'smb', mate.slot, 'rule', n)
    G.reply(player, w[2], 'end', 1)
end

requests.smbc = function(player, w)
    local Smn, mate = smnMate(player, w)
    local st = Smn and stageOf(player, w, Smn, mate)
    if st == nil then
        return
    end

    local count = tonumber(w[4] or '')
    local list = {}
    for i = 1, count or 0 do
        list[i] = st.rules[i]
    end

    local why = nil
    if st.settings == nil then
        why = 'the settings were not sent'
    elseif count == nil or #list ~= count then
        why = 'a rule of the starter is missing'
    end

    local ok = false
    if why == nil then
        ok, why = Smn.replaceAll(player, mate.id, st.settings, list)
    end

    staged[player:getID()] = nil
    if not ok then
        G.reply(player, w[2], 'err', 'badreq', 'nothing changed: ' .. tostring(why))
        return
    end

    -- (B8) st.avatar nil = "-": the mate's own avatar choice stays as it was
    if st.avatar ~= nil then
        smnChoose(player, Smn, mate, st.avatar, mateOut(player, mate.id))
    end

    replySmn(player, w[2], Smn, mate)
end

requests.smba = function(player, w)
    local Smn, mate = smnMate(player, w)
    if Smn then
        staged[player:getID()] = nil
        G.reply(player, w[2], 'smb', mate.slot, 'dropped')
        G.reply(player, w[2], 'end', 1)
    end
end

-- ---------------------------------------------------------------- (2026-12-09, capability "wspref1") preferred weapon skills
-- wpg <n> <slot>                 -> GSQ|n|wp|slot|JOB|<id:NAME,id:NAME or ->|out|eng|used, GSQ|n|end|1
--                                   the mate's ordered list for its main job (squad_ws_pref.lua); out 0/1; eng 1/0 = this map
--                                   server narrows by it; used = how many of the listed ones the called mate can use now
--                                   (0 = the list is not applied: it chooses among all), - when it is not called
-- wps <n> <slot> <id.id.id or -> -> stores the list (at most 6, in order; - clears it) and, when the mate is out, puts it
--                                   on at once: the wpg answer
local function wsPref()
    local ok, P = pcall(require, 'modules/custom/lua/squad_ws_pref')
    return ok and type(P) == 'table' and P or nil
end

local function replyWp(player, id, P, mate)
    local trust = mateOut(player, mate.id)
    local job = trust and trust:getMainJob() or mate.mjob
    local ids = P.get(player, mate.id, job)
    local text = {}
    for i, wsId in ipairs(ids) do
        text[i] = string.format('%d:%s', wsId, P.name(wsId)) -- (6 entries at most: well inside one reply line)
    end

    G.reply(player, id, 'wp', mate.slot, jobName(job), #text > 0 and table.concat(text, ',') or '-', trust and 1 or 0,
        P.engineReady() and 1 or 0, trust and string.format('%d', trust:getLocalVar('SQUAD_WSP_USED')) or '-')
    G.reply(player, id, 'end', 1)
end

local function wpMate(player, w)
    local P, mate = wsPref(), mateInSlot(player, w[3])
    if P == nil then
        G.reply(player, w[2], 'err', 'server', 'the preferred weapon skills file is missing on the server')
    elseif mate == nil then
        G.reply(player, w[2], 'err', 'missing', 'no squad mate in that slot')
    else
        return P, mate
    end

    return nil, nil
end

requests.wpg = function(player, w)
    local P, mate = wpMate(player, w)
    if P then
        replyWp(player, w[2], P, mate)
    end
end

requests.wps = function(player, w)
    local P, mate = wpMate(player, w)
    if P == nil then
        return
    end

    local ids, word = {}, tostring(w[4] or '')
    if word ~= '-' then
        if word == '' or string.match(word, '^[%d%.]+$') == nil then
            G.reply(player, w[2], 'err', 'badreq', 'wps needs weapon skill ids joined by dots, or -')
            return
        end

        for part in string.gmatch(word, '%d+') do
            ids[#ids + 1] = tonumber(part)
        end
    end

    local trust = mateOut(player, mate.id)
    local job = trust and trust:getMainJob() or mate.mjob
    local ok, why = P.set(player, mate.id, job, ids)
    if not ok then
        G.reply(player, w[2], 'err', 'badreq', why)
        return
    end

    if trust then
        P.apply(player, trust, mate.id, job) -- (in use at once: no new call)
    end

    replyWp(player, w[2], P, mate)
end

-- ---------------------------------------------------------------- (F12, capability "wsset") the WS gear set
-- wxg <n> <slot>                 -> GSQ|n|wx|slot|JOB|pieces|out|eng|active, then GSQ|n|wxp|eqslot|itemId|ok|name|why per
--                                   stored piece (ok 1 = it passes for the mate now; why = the reason it is left out),
--                                   GSQ|n|end|<pieces + 1> (every line counted)
-- wxs <n> <slot> <eqslot> <item> -> stores one piece (item 0 = none; eqslot 4-15) for the mate's main job: the wxg answer
-- wxc <n> <slot>                 -> clears the set: the wxg answer
-- wxl <n> <slot> <eqslot>        -> GSQ|n|wxl|id:level:Name,... (lines), GSQ|n|end|lines|count: what may go in that slot
local function wsSet()
    local ok, Wx = pcall(require, 'modules/custom/lua/squad_wsset')
    return ok and type(Wx) == 'table' and Wx or nil
end

local function wxMate(player, w)
    local Wx, mate = wsSet(), mateInSlot(player, w[3])
    if Wx == nil then
        G.reply(player, w[2], 'err', 'server', 'the WS gear set file is missing on the server')
    elseif mate == nil then
        G.reply(player, w[2], 'err', 'missing', 'no squad mate in that slot')
    else
        return Wx, mate
    end

    return nil, nil
end

local function itemName(itemId)
    local ok, info = pcall(function() return GetSquadItemInfo(itemId) end)
    return G.wsWireName(ok and type(info) == 'table' and info.name or tostring(itemId))
end

local function replyWx(player, id, Wx, mate)
    local trust = mateOut(player, mate.id)
    local job = trust and trust:getMainJob() or mate.mjob
    local set = Wx.get(player, mate.id, job)
    local okL, level = G.levels(mate, player)
    local outfit = mate.equip and mate.equip[job] or {}
    local liveLevel = trust and trust:getMainLvl() or (okL and level or 1)
    local _, problems = Wx.check(player, job, set, outfit, liveLevel, nil, mate.id) -- (mate.id: its bag at level 3)
    -- (botsec1) a bot of the party wears its set from what it carries (nothing is issued to it): a piece it does not carry
    -- is named here as well as in its player's log at its weapon skill
    if mate.bot and mate.entity ~= nil then
        for slot = Wx.FIRST_SLOT, Wx.LAST_SLOT do
            local itemId = set[slot]
            if itemId and problems[slot] == nil then
                local okC, count = pcall(mate.entity.getItemCount, mate.entity, itemId)
                if okC and (tonumber(count) or 0) == 0 then
                    problems[slot] = 'it does not carry this: a bot wears its set from its own bags'
                end
            end
        end
    end

    local active = false
    if isTrust(trust) and type(rawget(_G, 'SquadWsSetInfo')) == 'function' then
        local okI, info = pcall(SquadWsSetInfo, trust)
        active = okI and type(info) == 'table' and info.active == true
    elseif trust ~= nil then
        -- (parity P1, B) a mate-body reads its set at each weapon skill (modules/custom/v2/wsset.lua): in effect when a
        -- piece passes now
        for slot = Wx.FIRST_SLOT, Wx.LAST_SLOT do
            active = active or (set[slot] ~= nil and problems[slot] == nil)
        end
    end

    G.reply(player, id, 'wx', mate.slot, jobName(job), Wx.count(set), trust and 1 or 0, Wx.engineReady() and 1 or 0, active and 1 or 0)
    local n = 0
    for slot = Wx.FIRST_SLOT, Wx.LAST_SLOT do
        if set[slot] then
            local why = problems[slot]
            local text = why and string.sub((string.gsub(why, '|', ' ')), 1, 56) or '-'
            G.reply(player, id, 'wxp', slot, set[slot], why and 0 or 1, string.sub(itemName(set[slot]), 1, 24), text)
            n = n + 1
        end
    end

    G.reply(player, id, 'end', n + 1) -- (the wx line and the piece lines: the editor counts every line)
end

requests.wxg = function(player, w)
    local Wx, mate = wxMate(player, w)
    if Wx then
        replyWx(player, w[2], Wx, mate)
    end
end

requests.wxs = function(player, w)
    local Wx, mate = wxMate(player, w)
    if Wx == nil then
        return
    end

    local slot, itemId = tonumber(w[4] or ''), tonumber(w[5] or '')
    if slot == nil or itemId == nil or itemId < 0 or itemId > 65535 then
        G.reply(player, w[2], 'err', 'badreq', 'wxs needs an equipment slot and an item id')
        return
    end

    local trust = mateOut(player, mate.id)
    local job = trust and trust:getMainJob() or mate.mjob
    local okL, level = G.levels(mate, player)
    local ok, why = Wx.setPiece(player, mate, job, slot, itemId, okL and level or 1)
    if not ok then
        G.reply(player, w[2], 'err', 'badreq', why)
        return
    end

    if isTrust(trust) then
        Wx.liveApply(player, mate, trust) -- (in use at once: no new call; a mate-body reads it at its next weapon skill)
    end

    replyWx(player, w[2], Wx, mate)
end

requests.wxc = function(player, w)
    local Wx, mate = wxMate(player, w)
    if Wx == nil then
        return
    end

    local trust = mateOut(player, mate.id)
    Wx.clear(player, mate.id, trust and trust:getMainJob() or mate.mjob)
    if isTrust(trust) then
        Wx.liveApply(player, mate, trust)
    end

    replyWx(player, w[2], Wx, mate)
end

requests.wxl = function(player, w)
    local Wx, mate = wxMate(player, w)
    if Wx == nil then
        return
    end

    local slot = tonumber(w[4] or '')
    if not Wx.isSetSlot(slot) then
        G.reply(player, w[2], 'err', 'badreq', 'only the slots 4-15 (head to back)')
        return
    end

    local trust = mateOut(player, mate.id)
    local okL, level = G.levels(mate, player)
    local list = Wx.choices(player, trust and trust:getMainJob() or mate.mjob, slot, okL and level or 1, 40, mate.id) -- (its bag at level 3)
    local lines, line, size = 0, {}, 0
    local budget = REPLY_MAX - #string.format('GSQ|%s|wxl|', w[2])
    for _, e in ipairs(list) do
        local entry = string.format('%d:%d:%s', e.id, e.level or 0, string.sub(G.wsWireName(e.name), 1, 30))
        local add = #entry + (#line > 0 and 1 or 0)
        if #line > 0 and size + add > budget then
            G.reply(player, w[2], 'wxl', table.concat(line, ','))
            lines, line, size = lines + 1, {}, 0
            add = #entry
        end

        line[#line + 1] = entry
        size = size + add
    end

    if #line > 0 then
        G.reply(player, w[2], 'wxl', table.concat(line, ','))
        lines = lines + 1
    end

    G.reply(player, w[2], 'end', lines, #list)
end

-- (Squadmates V2, 2026-12-12, cap items2) "itl <id>": the items unlocked for your squad, for the "Use item" picker. Lines
-- GSQ|id|itl|<item id>:<NAME>:<targets>,... (NAME as a rule names it, xi.item; targets: s = itself, e = an enemy, p = a
-- party member), then GSQ|id|end|<lines>|<items>
requests.itl = function(player, w)
    local v2 = rawget(xi, 'v2')
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    local list = {}
    if type(IT) == 'table' then
        for _, id in ipairs((IT.editorList or IT.list)(player)) do
            local name = IT.why(id) == nil and IT.ruleName(id) or nil
            if name then
                local t = (IT.targets(id, 'self') and 's' or '') .. (IT.targets(id, 'enemy') and 'e' or '') .. (IT.targets(id, 'party') and 'p' or '')
                list[#list + 1] = string.format('%d:%s:%s', id, string.sub(name, 1, 40), t ~= '' and t or 's')
            end
        end
    end

    local lines, line, size = 0, {}, 0
    local budget = REPLY_MAX - #string.format('GSQ|%s|itl|', w[2])
    for _, entry in ipairs(list) do
        local add = #entry + (#line > 0 and 1 or 0)
        if #line > 0 and size + add > budget then
            G.reply(player, w[2], 'itl', table.concat(line, ','))
            lines, line, size = lines + 1, {}, 0
            add = #entry
        end

        line[#line + 1] = entry
        size = size + add
    end

    if #line > 0 then
        G.reply(player, w[2], 'itl', table.concat(line, ','))
        lines = lines + 1
    end

    G.reply(player, w[2], 'end', lines, #list)
end

-- (Squadmates V2, 2026-12-12, cap shot1) "aml <id> <slot>": the ammunition for the "Ranged attack with" picker. For a member
-- that is out (a squad mate's body, a bot): what fits its ranged weapon; else everything your squad may wear. Lines
-- GSQ|id|aml|<item id>:<NAME>,... then GSQ|id|end|<lines>|<items>
requests.aml = function(player, w)
    local v2 = rawget(xi, 'v2')
    local AM = type(v2) == 'table' and rawget(v2, 'ammo') or nil
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    local entity, slot = nil, tonumber(w[3] or '')
    pcall(function()
        local rec = slot and slot >= xi.squad.MEMBER_SLOT_BOTS and xi.squad.botMember(player, slot) or nil
        entity = rec and rec.entity or nil
        if slot and not rec then
            local mateId = nil
            for _, m in ipairs(GetSquad(player:getID()) or {}) do
                mateId = m.slot == slot and m.id or mateId
            end

            for _, b in ipairs(require('modules/custom/lua/gambits_member').mateBodies(player)) do
                entity = b.mateId == mateId and b.entity or entity
            end
        end
    end)

    local lines, line, size, n = 0, {}, 0, 0
    local budget = REPLY_MAX - #string.format('GSQ|%s|aml|', w[2])
    for _, id in ipairs(type(AM) == 'table' and type(IT) == 'table' and AM.editorList(player, entity) or {}) do
        local name = IT.ruleName(id)
        if name then
            local entry = string.format('%d:%s', id, string.sub(name, 1, 40))
            if #line > 0 and size + #entry + 1 > budget then
                G.reply(player, w[2], 'aml', table.concat(line, ','))
                lines, line, size = lines + 1, {}, 0
            end

            size = size + #entry + (#line > 0 and 1 or 0)
            line[#line + 1], n = entry, n + 1
        end
    end

    if #line > 0 then
        G.reply(player, w[2], 'aml', table.concat(line, ','))
        lines = lines + 1
    end

    G.reply(player, w[2], 'end', lines, n)
end
-- ---------------------------------------------------------------- (version 7) party roles (squad_jobs.lua)
local function partyRoles()
    local ok, J = pcall(require, 'modules/custom/lua/squad_jobs')
    return ok and type(J) == 'table' and type(J.setRole) == 'function' and J or nil
end

-- names on the wire: letters, digits, _ and - only
local function wireName(name)
    local s = string.gsub(tostring(name or ''), '[^%w_%-]', '')
    return s ~= '' and s or '?'
end

-- entity:method(...) that cannot fail the request: its result, or the fallback when it errors or gives nil
local function call(entity, method, fallback, ...)
    local args = { ... }
    local ok, v = pcall(function()
        return entity[method](entity, (table.unpack or unpack)(args))
    end)

    return ok and v ~= nil and v or fallback
end

-- the member is a trust (false when that cannot be told)
local function isTrustEntity(member)
    local ok, yes = pcall(function()
        return member:getObjType() == xi.objType.TRUST
    end)

    return ok and yes == true
end

-- the pr line of you (mate nil) or one of your squad mates, read from where the role is kept
local function replyRole(player, id, J, mate)
    local state = J.roleState(player, mate)
    if mate == nil then
        local job = call(player, 'getMainJob', 0)
        G.reply(player, id, 'pr', 0, wireName(call(player, 'getName', 'you')), jobName(job),
            call(player, 'getMainLvl', 0), state.set, J.autoTargets(job), 1, state.live or 0)
        return
    end

    local okL, main = G.levels(mate, player)
    local level = okL and main or (mate.jobs and mate.jobs[mate.mjob] and mate.jobs[mate.mjob].level) or 0
    G.reply(player, id, 'pr', mate.slot, wireName(mate.name), jobName(mate.mjob), level, state.set, J.autoTargets(mate.mjob),
        state.out and 1 or 0, state.live ~= nil and state.live or '-')
end

requests.prl = function(player, w)
    local J = partyRoles()
    if J == nil then
        G.reply(player, w[2], 'err', 'server', 'party roles are not available on this server (squad_jobs.lua)')
        return
    end

    local squad, count = squadOf(player), 0
    replyRole(player, w[2], J, nil)
    count = count + 1
    for _, mate in ipairs(squad) do
        -- (unified gambits) you are the line above (who 0), not again as the member "me"
        if not mate.me then
            replyRole(player, w[2], J, mate)
            count = count + 1
        end
    end

    -- everyone else in the party now (a dualbox character, another player, their trusts, a trust that is not a squad
    -- mate): read-only, as the engine sees them, so a summary of "who counts as tank" is never missing them
    local own, ownBots = {}, {}
    for _, mate in ipairs(squad) do
        -- (unified gambits) the engine-run bots listed above by character id, apart: a mate id can equal a character id
        if mate.bot then
            ownBots[mate.id] = true
        else
            own[mate.id] = true
        end
    end

    local me = call(player, 'getID', -1)
    for _, member in pairs(call(player, 'getPartyWithTrusts', {})) do
        local memberId = call(member, 'getID', -2)
        local isTrust = isTrustEntity(member)
        local mine = false
        if isTrust then
            local master = call(member, 'getMaster', nil)
            local masterId = master and type(master) ~= 'number' and call(master, 'getID', -3) or -3
            mine = masterId == me and own[call(member, 'getLocalVar', 0, 'SQUAD_ID')] == true
        else
            mine = ownBots[memberId] == true
        end

        if memberId ~= me and not mine then
            local job = call(member, 'getMainJob', 0)
            local name = isTrust and call(member, 'getPacketName', nil) or nil
            name = name or call(member, 'getName', '?')
            G.reply(player, w[2], 'pm', wireName(name), jobName(job), isTrust and 't' or 'p',
                J.effectiveTargets(call(member, 'getLocalVar', 0, 'SQUAD_ROLE'), job))
            count = count + 1
        end
    end

    G.reply(player, w[2], 'end', count)
end

requests.prs = function(player, w)
    local J = partyRoles()
    if J == nil then
        G.reply(player, w[2], 'err', 'server', 'party roles are not available on this server (squad_jobs.lua)')
        return
    end

    local whoText, roleText = w[3] or '', w[4] or ''
    if
        not string.match(whoText, '^%d+$') or
        not string.match(roleText, '^%d+$') or
        w[5] ~= nil
    then
        G.reply(player, w[2], 'err', 'badreq', 'prs needs who (0 = you, or a squad slot) and a role (0-5, or 17-47 for several)')
        return
    end

    local role = tonumber(roleText)
    if not (J.validRole and J.validRole(role) or J.ROLE_NAME[role] ~= nil) then -- (2026-12-01: 17-31 = several roles, cap prmulti)
        G.reply(player, w[2], 'err', 'badreq', 'the role must be 0 auto, 1 tank, 2 melee, 3 mage, 4 ranged, 5 healer, or 16 + a mask (1 tank, 2 melee, 4 mage, 8 ranged, 16 healer)')
        return
    end

    -- only you, or a mate of YOUR squad (the slot is looked up in the sender's own squad)
    local mate = nil
    if tonumber(whoText) ~= 0 then
        mate = mateInSlot(player, whoText)
        if mate == nil then
            G.reply(player, w[2], 'err', 'missing', 'no squad mate in that slot')
            return
        end

        if mate.me then
            mate = nil -- (unified gambits: the member "me" is you, who 0)
        end
    end

    local state, why = J.setRole(player, mate, role)
    if state == nil then
        G.reply(player, w[2], 'err', 'badreq', why or 'the role was not set')
        return
    end

    -- (2026-12-16, the plan menu) with plans the plan in use keeps it for the member and its main job, as !squad plan role does
    -- (alliance_members.lua; your own too, in the plan's roles of yours)
    local members = rawget(xi, 'alliance') ~= nil and rawget(xi.alliance, 'memberSettings') or nil
    if
        xi.squad.plansOn ~= nil and
        xi.squad.plansOn(player) and
        type(members) == 'table' and
        type(members.changed) == 'function'
    then
        members.changed(player, mate or { me = true }, 'proles')
    end

    replyRole(player, w[2], J, mate)
    G.reply(player, w[2], 'end', 1)
end

requests.w = function(player, w, rest)
    if w[6] ~= nil then
        G.reply(player, w[2], 'err', 'badreq', 'save data must not contain spaces')
        return
    end

    part(player, w[2], w[3], w[4], rest)
end

requests.x = function(player, w, rest)
    if w[6] ~= nil then
        G.reply(player, w[2], 'err', 'badreq', 'save data must not contain spaces')
        return
    end

    part(player, w[2], w[3], w[4], rest, true)
end

requests.del = function(player, w)
    local token, num = w[2], tonumber(w[3] or '')
    local charId = player:getID()
    expire(charId)
    local done = results[charId]
    if done and done.token == token then
        G.reply(player, unpackList(done.reply))
        return
    end

    if token == nil or not string.match(token, '^%d+$') or num == nil then
        G.reply(player, token or '-', 'err', 'badreq', 'del needs a token, a number and a revision')
        return
    end

    local R = rulesets()
    local okB, before = pcall(function() return R and R.load().byNum[num] or nil end)
    before = okB and before or nil
    local set, code, why = G.save({ op = 'delete', num = num, rev = w[4] }, charId)
    if set == nil then
        finish(player, token, 'err', code, why)
        return
    end

    G.clearChoicesOf(player, before)
    -- (2026-12-16, plans) the plans that named it take that job's gambit back to automatic; the answer names them at its end
    -- (GSQ|n|ok|<num>|-|-|<plans, comma, or ->; a reader of three fields reads as before)
    local ally = rawget(xi, 'alliance')
    local planFile = type(ally) == 'table' and rawget(ally, 'plans') or nil
    if
        xi.squad.plansOn ~= nil and
        xi.squad.plansOn(player) and
        type(planFile) == 'table' and
        type(planFile.dropSet) == 'function'
    then
        local okD, names = pcall(planFile.dropSet, player, before, R and R.idHash or nil)
        local list = okD and type(names) == 'table' and #names > 0 and table.concat(names, ',') or '-'
        finish(player, token, 'ok', num, '-', '-', string.sub(list, 1, 80))
        return
    end

    finish(player, token, 'ok', num, '-', '-')
end

requests.abort = function(player, w)
    local charId = player:getID()
    if drafts[charId] and drafts[charId].token == w[2] then
        drafts[charId] = nil
    end

    G.reply(player, w[2] or '-', 'aborted')
end

-- the whole text after "!gsq "
function G.handle(player, line)
    line = tostring(line or '')
    if #line > 160 then
        G.reply(player, '-', 'err', 'toolong', 'request too long')
        return
    end

    local w = {}
    for word in string.gmatch(line, '%S+') do
        w[#w + 1] = word
    end

    local fn = requests[w[1] or '']
    if fn == nil or w[2] == nil or not string.match(w[2], '^%d+$') then
        G.reply(player, w[2] or '-', 'err', 'badreq', 'unknown request')
        return
    end

    -- the save data is the 5th word of "w <token> <seq> <total> <data>" (it has no spaces)
    local ok, err = pcall(fn, player, w, w[5])
    if not ok then
        print('[squad] Rule Sets editor: request failed: ' .. tostring(err))
        G.reply(player, w[2], 'err', 'server', 'the server could not do that (see its log)')
    end
end

-- repair a save that a crash interrupted, once at start-up
do
    local St = store()
    if St then
        local okRec, done = pcall(St.recover)
        if okRec then
            for _, what in ipairs(done) do
                print('[squad] Rule Sets editor: ' .. what)
            end
        end
    end
end

local command = {}
command.cmdprops = { permission = 0, parameters = 's' }
command.onTrigger = function(player, line)
    -- (2026-12-15) the session record: the editor's requests as sent
    local record = rawget(xi, 'record')
    if record ~= nil and next(record.sessions) ~= nil then
        record.typed(player, 'gsq', string.format('!gsq %s', tostring(line or '')))
    end

    G.handle(player, line)
end

if xi and xi.module and xi.module.registerCommand then
    xi.module.registerCommand('gsq', command)
end

G._requests = requests
-- (2026-12-18, XIFO app) the app's Gambits page hands its lines to this same G.handle (app_gambits.lua)
rawset(xi, 'gambitsEditor', G)
return G
