-- (2026-12-16, the plan menu: "Menu and chat are equal") the release's words for a member's settings (!squad range |
-- autoattack | position | restfight | delay | job | sub) tell the plan's member settings what changed
-- (xi.alliance.memberSettings.changed, alliance_members.lua) right after they wrote the char var, only for a player with plans
-- (xi.squad.plansOn); without plans they answer and store exactly as before and tell nobody. (glue) The Squad options
-- (town, mount, chat) and the camp's wait send their state lines with plans only. A bot player of the party takes
-- !squad autoattack only with plans (xi.squad.BOT_ACTIONS 'plans'). The real squad.lua, with the stand-ins of
-- test_squad_item_commands.lua (its set-up part is run first); no server, nothing written.
--   luajit test_alliance_members_words.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                          <server>/scripts/enum/job_ability.lua <server>/sql
arg[0] = arg[0] or string.format('%s/../tests/test_alliance_members_words.lua', arg[1])
local here = arg[0]:match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)

local body = [==[
do
local ON = true
rawset(xi, 'hardcore', {}) -- (no Randomized mode)
local TOLD = {}
xi.squad.plansOn = function() return ON end
xi.squad.alliancesOn = function() return ON end
rawset(xi, 'alliance', { memberSettings = { changed = function(player, who, field)
    TOLD[#TOLD + 1] = { who = who, field = field, range = player:getCharVar('SQUAD_RANGE_7'), job = who.mjob }
end } })
-- (a bot player of the party, as gambits_member.lua's xi.squad.botMember gives it)
local kelin = { getID = function() return 21000101 end, getName = function() return 'Kelin' end }
xi.squad.botMember = function(_, word)
    if tostring(word) == '21000101' or string.lower(tostring(word)) == 'kelin' then
        return { id = 21000101, slot = 21000101, name = 'Kelin', mjob = 4, sjob = 0, jobs = {}, bot = true, entity = kelin }
    end

    return nil
end

local function words(p, ...)
    TOLD = {}
    return run(p, ...)
end

section('each release word tells the plan, after it wrote the char var (plans on)')
local p = reset()
local said = words(p, 'range', '1', 'near')
check(#TOLD == 1 and TOLD[1].field == 'range' and TOLD[1].range == 5 and p.vars.SQUAD_RANGE_7 == 5, 'range: stored, then told')
check(not has(said, 'Dismiss and call them again'), 'range with plans: no "call them again" (the body takes it at once): ' .. said)
words(p, 'autoattack', '1', 'off')
check(#TOLD == 1 and TOLD[1].field == 'attack' and p.vars.SQUAD_AUTOATK_7 == 2, 'autoattack: told')
words(p, 'position', '1', 'behind')
check(#TOLD == 1 and TOLD[1].field == 'pos' and p.vars.SQUAD_POS_7 == 1, 'position: told')
words(p, 'restfight', '1', '40')
check(#TOLD == 1 and TOLD[1].field == 'rest' and p.vars.SQUAD_RESTFIGHT_7 == 40, 'restfight: told')
said = words(p, 'delay', '1', '3')
check(#TOLD == 1 and TOLD[1].field == 'wait' and p.vars.SQUAD_DELAY_7 == 3 and p.vars.SQUAD_DELAYSET_7 == 1 and
    not has(said, 'Dismiss'), 'delay: told: ' .. said)
said = words(p, 'delay', '1', 'job')
check(#TOLD == 1 and TOLD[1].field == 'wait' and p.vars.SQUAD_DELAYSET_7 == 0 and has(said, 'waits as its job does'), 'delay job: back to the job\'s wait: ' .. said)
words(p, 'job', '1', 'WHM')
check(#TOLD == 1 and TOLD[1].field == 'job' and TOLD[1].job == 3, 'job: told after the change (the mate is on WHM)')
words(p, 'sub', '1', 'BLM')
check(#TOLD == 1 and TOLD[1].field == 'sub', 'sub: told')
words(p, 'range', '1', 'nowhere')
check(#TOLD == 0, 'a word that changes nothing tells nothing')

section('a bot player of the party: Attack only with plans')
p = reset()
words(p, 'autoattack', 'Kelin', 'off')
check(#TOLD == 1 and TOLD[1].field == 'attack' and p.vars.SQUAD_AUTOATK_21000101 == 2, 'autoattack Kelin off: stored under its id, told')
words(p, 'range', 'Kelin', 'far')
check(#TOLD == 1 and p.vars.SQUAD_RANGE_21000101 == 3, 'range for a bot, as before, and told')

section('(glue) the Squad options and the Camp part: their state lines with plans')
package.loaded['modules/custom/lua/squad_camp_prio'] = dofile(LUA .. '/squad_camp_prio.lua')
p = reset()
said = words(p, 'town', 'on')
check(has(said, 'squadpanel:town|1'), 'town on: town|1 (wait outside): ' .. said)
said = words(p, 'town', 'off')
check(has(said, 'squadpanel:town|0'), 'town off: town|0 (come in)')
said = words(p, 'mount', 'wait')
check(has(said, 'squadpanel:mount|1'), 'mount wait: mount|1')
said = words(p, 'chat', 'off')
check(has(said, 'squadpanel:chat|0'), 'chat off: chat|0')
said = words(p, 'camp', 'wait', 'on')
check(has(said, 'squadpanel:campprio|0|0|1'), 'camp wait on: the campprio line ends with the wait (1): ' .. said)
section('without plans: the release, nobody told')
ON = false
p = reset()
said = words(p, 'town', 'on') .. words(p, 'mount', 'wait') .. words(p, 'chat', 'off') .. words(p, 'camp', 'wait', 'on')
check(not has(said, 'squadpanel:'), 'town, mount, chat, camp wait: no panel line without plans: ' .. said)
ON = false
p = reset()
said = words(p, 'range', '1', 'near')
check(#TOLD == 0 and p.vars.SQUAD_RANGE_7 == 5 and has(said, 'Dismiss and call them again to apply it.'), 'range: the release\'s answer: ' .. said)
said = words(p, 'delay', '1', 'job')
check(#TOLD == 0 and p.vars.SQUAD_DELAYSET_7 == nil and has(said, '!squad delay <slot> <0-10>'), 'delay job: the release\'s usage: ' .. said)
words(p, 'autoattack', 'Kelin', 'off')
check(#TOLD == 0 and p.vars.SQUAD_AUTOATK_21000101 == nil, 'autoattack for a bot: refused as the release does')
words(p, 'job', '1', 'WHM')
words(p, 'position', '1', 'behind')
check(#TOLD == 0, 'job, position: nobody told')
end
]==]

local chunk = assert(loadstring(prefix .. body .. '\nio.write(string.format("\\n%d passed, %d failed\\n", passed, failed))\nos.exit(failed == 0 and 0 or 1)\n'))
chunk()
