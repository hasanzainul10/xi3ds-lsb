-----------------------------------
-- !help (XI: Forever Offline, 2026-11-29; Quaiton: "get !help command system message on login ... show an ingame
-- window with all currently available common and gm commands ... maybe highlight new commands")
--
--   !help                 the topics, and one line on how to read them
--   !help <topic>         squad, gear, fight, camp, chat, raid, bots, me, addons, gm (GM characters), new
--   !help raid more       the second page of a topic that has one
--   !help hint off | on   the reminder line at log in
--
-- At log in (not when zoning) one line says that !help exists, until "!help hint off". The texts follow the
-- #in-game-commands post and https://xiforever.com/guides/commands.html: keep them in step when a command changes.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('xifo_help')

local CH = xi.msg.channel.SYSTEM_3
local HINT_OFF = '[Help]HintOff'
local GUIDE = 'xiforever.com/guides/commands.html'

local TOPICS =
{
    { 'squad', 'your mates', {
        '!squad  list your mates  |  !squad call [slot | all]  |  !squad dismiss [slot]',
        '!squad new <name> <job> [level]  a new mate, e.g. !squad new Bob WAR 10',
        '!squad job <slot> <job>  |  !squad sub <slot> <job | none>  |  !squad levels <slot>',
        '!squad look <slot> <race> <face 1-16>  |  !squad size <slot> small | medium | large  (once each)',
        '!squad rename <slot> <name>  |  !squad delete <slot>  |  !squad food  |  !squad lore <slot>',
        '!squad sync <name> | off  Level Sync your party  |  !squad chat on | off | test',
        '!squad order 3,1,2  |  !squad town on | off  |  !squad random  (Randomized: each mate\'s jobs)',
        '!squad avatar [mate] [avatar | auto]  |  !date  the romance menu',
        'Changes apply when you call the mate again. !squad help prints every squad command.',
    } },
    { 'gear', 'dressing your squad', {
        '!squad give <item>  once, and every mate can wear it  |  !squad unlocked',
        '!squad equip <slot> <item> [equip slot]  |  !squad unequip <slot> <equip slot | all>  |  !squad gear <slot>',
        'Equip slots: head body hands legs feet main sub range ammo neck waist ear1 ear2 ring1 ring2 back',
        '!squad autoequip on | off  |  !squad gearlock <slot> [<equip slot> | all] [on | off]',
        '!squad autoequip never <item> | allow <item> | list  pieces auto-equip never puts on your mates',
        '!squad weapon <slot> main <type>  |  !squad lockstyle <slot> <item>',
        '!startergear me | squad  basic level 1 gear  |  !squad spells  spells learned from scrolls',
    } },
    { 'fight', 'how your mates fight', {
        -- (2026-12-08) what a mate does is its Gambits Rule Set (the Stock set of its job when it has none): !squad ai,
        -- role, mode, sw and ws are gone
        'What a mate does in a fight is its Rule Set: /gambits (with none of its own it runs the Stock set of its job)',
        '!squad autoattack <slot> auto | on | off  normal attacks  |  !squad engage first | normal',
        '!squad range <slot> melee | close | near | mid | long | far | auto  |  !squad follow close | normal | far',
        '!squad restfight <slot> off | 10-90  |  !idle on | off  the whole squad stops',
        '!squad ruleset [slot] [number | off]  which Gambits Rule Set a mate follows  |  !squad reapply',
    } },
    { 'camp', 'camping and pulling', {
        '!squad camp  set a camp where you stand  |  !squad camp start  the first pull',
        '!squad camp off | pause | resume | status  |  !squad camp rest on | off',
        '!squad pull <slot> | me | <bot name>  |  !squad camp range <yalms>  |  !squad camp fight <5-20>',
        '!squad camp want <Monster_Name | any>  |  !squad camp levels <low> <high> | reset',
        '!squad camp opener auto | ranged | spell | provoke [slot]  how the puller opens',
    } },
    { 'chat', 'party chat orders (/p)', {
        '/p cure  |  /p cure me  |  /p cure ii Altair  |  /p Kasumi cure  |  /p all protect',
        '/p provoke (any job ability)  |  /p 2hr  |  /p all 2hr  |  /p raise <name>',
        '/p sleepga ii, /p dia, any nuke: on the monster you target',
        '/p d2 (warp ii, warp, go home)  |  /p tele holla | dem | mea | yhoat | altep | vahzl  |  /p escape',
        'Summoners: /p Ifrit  |  /p all Shiva  |  /p release  |  /p avatar auto',
        '/p !note <text>  a memory for your mates\' journal  |  /p release  dead bot players go home',
    } },
    -- (alliances, 2026-12-13) the raid calls, one line each: the lines are alliance_calls.lua's, read when asked.
    -- (2026-12-14) Two pages: what a fight is led with (C.HELP), and "!help raid more" for the rest (C.HELP_MORE)
    -- (2026-12-14) alliance = true: with alliances switched off (xi.squad.alliancesOn) the topic is not listed and answers
    -- that they are off
    { 'raid', 'leading an alliance, or one party (/p calls)', {
        'The raid calls are not loaded on this server.',
    }, alliance = true, lines = function(page)
        local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or {}
        return page == 'more' and calls.HELP_MORE or calls.HELP
    end },
    { 'bots', 'bot players and the living world', {
        '/tell <Name> leave the ls  ask a bot wearing your linkpearl to leave your linkshell',
        '!bots list  |  !bots online <n>  |  !bots on | off  |  !bots invites on | off  |  !bots story <Name>',
        '!bots party  |  !bots gambit <Name> <Rule Set | off>  |  !bots set <Name> role ... | range ...',
        '!crowd  |  !crowd on | off | count  |  !crowd mark fish  |  !crowd unmark',
        '!extras  the living-world switches  |  !extras <name> on | off  |  !extras all on | off',
        '!rse <race | own>  |  !rse day  |  shout "need tele holla" and a bot White Mage may answer',
    } },
    { 'me', 'your character', {
        '!newyear  check the New Year event (on | off | auto to force it)',
        '!hardcore  your run: mode, rates and milestones  |  /hcicons  the mode shields beside names',
        '!mounts  the mounts you have and how to earn the rest  |  /mount  ride one',
        '!helm  your gathering skills and where they can rise  |  !helm mining  every mining area',
        '!choco  call your raised chocobo or send it home  |  !choco ride | stable | home',
        '!dropsub  Randomized only: take your support job off (Mog House or a Nomad Moogle)',
        '!deliverybox  everything waiting in your delivery box at once',
        '!app  a pairing code for the XIFO app, for characters made on a PS2, New 3DS or phone (PC: the launcher\'s PAIR APP)',
        '!merits up <name> [n]  |  !merits down <name>  |  !merits <name>  raise past the era limits with Expanded merit caps (Mog House)',
        '!squadgearfix [yes]  after "Squad gets all gear" was on: take off what your squad wears but was never given',
        '!betagifts  any Forever gift you are missing (shirt, patch, track pants, gloves)',
        '!skip <nation | rank | fame | zilart | promy | cop | toau | all> [yes]  skip story steps (not Hardcore)',
    } },
    { 'addons', 'add-on commands (no "!")', {
        '/stink pearl  replace a lost Stinkshell pearl  |  Equip in LS1 or LS2 for public chat with Discord, the app and the web',
        '/l (LS1) or /l2 (LS2)  |  /sl <text> or Alt+L  |  /stink  members and chat  |  Unequip to leave',
        '/trove  open the Trove  |  /trove bag <slot>  a squad mate\'s bag  |  /craftzilla  the crafting window',
        '/menu  the Squads menu  |  /sq  the Squad tab  |  /sq sheet <slot>  |  /menu scale <0.75-3>',
        '/gambits (or /gv2)  the Gambits window  |  /gambits on | off  |  /autobox  |  /fm',
        '/venture  the Ventures window  |  /venture size 1.5-4  |  /venture sound | music | volume 0-100',
        '/tm  Tetra Master  |  /tm play easy | normal | hard  |  /tm scale 1-4',
        '/cb  Crystal Boy  |  /vanasync open  |  /port  the Port travel window (if installed)',
        '/weather (or /wx)  Biscuit\'s weather window  |  /sqtrade  give gear and scrolls to your squad  |  /sqexp  squad exp bars',
    } },
    { 'new', 'recent commands', {
        '!app  XIFO app code for Hub characters  |  xiforever.com/my-hub  your PS2, 3DS and phone characters in one place',
        '!helm  your gathering skills, HELM points and where to go  (Gathering skills, on by default: RULES > Skills & crafting)',
        '!newyear  New Year event status  |  /tell <Name> leave the ls  ask a bot to leave your linkshell',
        '/trove  use the Craft tab for materials and crystals when crafting from storage',
        'Stinkshell add-on  Equip the green pearl from login in LS1 (/l) or LS2 (/l2). Public across worlds, Discord, app and web.',
        '/sl <text> (Alt+L) requires the pearl  |  /stink pearl  replace it  |  /stink ignore <Name>  |  /stink unignore <Name>',
        '/craftzilla  the crafting window (add-on)  |  /gambits  your own gambits too: !gambits on | off',
        '!pitbots  |  !pitwatch  |  !pitshop  the Pit ladders and Zandjarl\'s wares for jettons',
        '!merits up <name> [n]  |  !merits down <name>  with Expanded merit caps (Mog House)',
        '!bountyhunters on | off  Goblin Bounty Hunters in your world  |  !squad autoequip never <item>',
        '!mounts  |  !choco  |  !squad random on  (Randomized)  |  !help hint off  stops the reminder at log in',
    } },
    { 'gm', 'GM commands (GM characters only)', {
        'GM commands start with ! too, e.g. !pos, !zone, !additem, !addkeyitem, !setplayerlevel, !exec.',
        '!homepoints [name] [all]  unlock every Home Point crystal for a character (all: also expansions switched off)',
        '!helmspots next  walk through the gathering spots of the new areas and keep, move or drop them',
        'The full list with examples is in the Discord\'s #gm-commands channel.',
        'A Limit Break done by command: !exec player:setLevelCap(55)  (60, 65, 70, 75 for the later ones)',
    }, gmOnly = true },
}

local function say(player, text)
    player:printToPlayer(text, CH)
end

local function isGM(player)
    local ok, level = pcall(function() return player:getGMLevel() end)
    return ok and (tonumber(level) or 0) > 0
end

local function topicList(player)
    local names = {}
    for _, t in ipairs(TOPICS) do
        if
            (not t.gmOnly or isGM(player)) and
            not (t.alliance and not xi.squad.alliancesOn())
        then
            names[#names + 1] = t[1]
        end
    end

    return table.concat(names, ', ')
end

local command = {}
command.cmdprops = { permission = 0, parameters = 'ss' }

command.onTrigger = function(player, word, arg)
    word = string.lower(tostring(word or ''))
    arg = string.lower(tostring(arg or ''))

    if word == 'hint' then
        if arg == 'off' then
            player:setCharVar(HINT_OFF, 1)
            say(player, '[Help] The reminder at log in is off. !help still works any time.')
        elseif arg == 'on' then
            player:setCharVar(HINT_OFF, 0)
            say(player, '[Help] The reminder at log in is on.')
        else
            say(player, '[Help] !help hint off | on')
        end

        return
    end

    if word ~= '' then
        for _, t in ipairs(TOPICS) do
            if t[1] == word and t.alliance and not xi.squad.alliancesOn() then
                say(player, string.format('[Help] %s', xi.squad.ALLIANCES_OFF))
                return
            elseif t[1] == word and (not t.gmOnly or isGM(player)) then
                say(player, string.format('[Help] %s: %s', t[1], t[2]))
                for _, line in ipairs(t.lines ~= nil and t.lines(arg) or t[3]) do
                    say(player, '  ' .. line)
                end

                return
            end
        end

        say(player, string.format('[Help] No topic "%s". Topics: %s', word, topicList(player)))
        return
    end

    say(player, '[Help] Type !help <topic> for its commands. <slot> is the mate\'s number from !squad.')
    say(player, '[Help] Topics: ' .. topicList(player))
    say(player, '[Help] Newest commands: !help new  |  Everything with examples: ' .. GUIDE)
end

xi.module.registerCommand('help', command)

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)

    if zoning then
        return
    end

    pcall(function()
        if player:getCharVar(HINT_OFF) == 0 then
            player:timer(6000, function(p)
                say(p, '[XI: Forever Offline] Type !help for the list of commands (!help new for this update\'s). !help hint off hides this line.')
            end)
        end
    end)
end)

return m
