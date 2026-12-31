dofile('hardcore_harness.lua')
dofile('hardcore.lua')
applyAll()
local H = xi.hardcore
local function check(c, msg) if not c then error('FAIL: ' .. msg, 2) end; print('ok  ' .. msg) end

-- becoming hardcore
local iron = newPlayer(1, 'Ironhide'); xi.player.onGameIn(iron, true, false)
check(iron:getCharVar('[HC]Mode') == 1, 'pending Iron applied at first login')
local steel = newPlayer(2, 'Steely'); xi.player.onGameIn(steel, true, false)
check(H.mode(steel) == 2, 'Steel applied')
local silver = newPlayer(3, 'Silvia'); xi.player.onGameIn(silver, true, false)
check(H.mode(silver) == 3, 'Silver applied')
local lv = newPlayer(4, 'Leveled'); lv.jobs[3] = 5; xi.player.onGameIn(lv, true, false)
check(H.mode(lv) == 0, 'a character with a level gained is refused')
local normal = newPlayer(5, 'Normal'); xi.player.onGameIn(normal, true, false)
check(H.mode(normal) == 0, 'not in the list: stays normal')

-- rates swapped only for the call, and restored
check(npcUtil.completeQuest(steel) == 2.0, 'Steel quest gil rate 2.0 during the call')
check(xi.settings.main.GIL_RATE == 1, 'world GIL_RATE restored after')
check(npcUtil.completeQuest(normal) == 1, 'normal character keeps the world rate')
check(xi.homepoint.onTrigger(steel) == 0, 'Steel: no Home Point teleports')
check(xi.homepoint.onTrigger(iron) == 1, 'Iron keeps Home Point teleports')
check(xi.survivalGuide.onTrigger(silver) == 0, 'Silver: no Survival Guides')
check(H.noFastTravel(steel) and not H.noFastTravel(iron), 'noFastTravel')
check(xi.regime.checkRegime(silver) == 3.0, 'Silver tabs 3.0')
-- an error inside still restores
local okErr = pcall(H.withRates, steel, function() error('boom') end)
check(not okErr and xi.settings.main.GIL_RATE == 1, 'restored after an error')

-- milestones
steel.jobs[1] = 10; xi.player.onPlayerLevelUp(steel)
check(#sent == 2, 'Steel level 10: 2 cosmetics sent, got ' .. #sent)
check(sent[1][3] == 'Hardcore' and sent[1][2] ~= sent[2][2], 'sender Hardcore, two different items')
steel.jobs[1] = 11; xi.player.onPlayerLevelUp(steel)
check(#sent == 2, 'level 11 pays nothing')
silver.jobs[1] = 30; xi.player.onPlayerLevelUp(silver)
check(#sent == 2 + 9, 'Silver jump to 30 pays 10,20,30 x3 = 9, got ' .. (#sent - 2))
iron.jobs[1] = 75; xi.player.onPlayerLevelUp(iron)
check(#sent == 11 + 7, 'Iron to 75 pays up to 70 (7), got ' .. (#sent - 11))

-- Steel death: job back to 1 when up, milestone not paid again
sent = {}
steel.jobs[1] = 14; steel.dead = true; xi.player.onPlayerDeath(steel)
check(steel:getCharVar('[HC]Reset') == 101, 'reset waiting for WAR')
runTimers(); check(steel.jobs[1] == 14, 'not reset while still dead')
steel.dead = false; runTimers()
check(steel.jobs[1] == 1 and steel:getCharVar('[HC]Reset') == 0, 'reset to 1 once up')
check(steel:getCharVar('[HC]Resets') == 1, 'reset counted')
steel.jobs[1] = 10; xi.player.onPlayerLevelUp(steel)
check(#sent == 0, 'milestone 10 not paid twice after a delevel')
steel.jobs[1] = 20; xi.player.onPlayerLevelUp(steel)
check(#sent == 2, 'next milestone 20 pays')

-- Silver death: locked, kicked, login refused
silver.dead = true; xi.player.onPlayerDeath(silver)
check(silver:getCharVar('[HC]Dead') > 0, 'Silver death recorded')
runTimers(); check(kicked[3], 'Silver logged out after death')
kicked[3] = nil; silver.dead = false; timers = {}
xi.player.onGameIn(silver, false, false); runTimers()
check(kicked[3], 'locked Silver cannot log in')
local deaths = 0; for _, t in ipairs(area) do if t:find('has fallen') then deaths = deaths + 1 end end
check(deaths == 1, 'one fall announcement')

-- (2026-12-14, Hurami) a job that reached 75 is safe: Steel keeps it, Silver lives on; another job is not safe below 75
steel.jobs[1] = 75; xi.player.onPlayerLevelUp(steel)
check(steel:getCharVar('[HC]Safe1') == 1, 'Steel WAR at 75 is marked safe')
steel.dead = true; xi.player.onPlayerDeath(steel); steel.dead = false; runTimers()
check(steel.jobs[1] == 75 and steel:getCharVar('[HC]Reset') == 0, 'Steel: a knock-out on a safe job keeps its levels')
steel.jobs[1] = 40; steel.dead = true; xi.player.onPlayerDeath(steel); steel.dead = false; runTimers()
check(steel.jobs[1] == 40, 'safe stays safe below 75 (level sync, capped areas)')
steel.mjob = 2; steel.jobs[2] = 30; steel.dead = true; xi.player.onPlayerDeath(steel)
check(steel:getCharVar('[HC]Reset') == 102, 'Steel: another job under 75 still goes back to 1')
steel.dead = false; runTimers(); steel.mjob = 1
local safeSilver = newPlayer(31, 'Silvane'); safeSilver.vars['[HC]Mode'] = 3; safeSilver.jobs[1] = 75
safeSilver.dead = true; xi.player.onPlayerDeath(safeSilver); safeSilver.dead = false
check(safeSilver:getCharVar('[HC]Dead') == 0, 'Silver: knocked out on a job at 75, the character lives on')
safeSilver.mjob = 3; safeSilver.jobs[3] = 20; safeSilver.dead = true; xi.player.onPlayerDeath(safeSilver)
check(safeSilver:getCharVar('[HC]Dead') > 0, 'Silver: on a job under 75 it still falls for good')

-- (2026-12-21) a knock-out in a Ballista match is no death, for Steel or for Silver
steel.mjob = 2; steel.jobs[2] = 30; steel.vars['[HC]Reset'] = 0
local steelDeaths = steel:getCharVar('[HC]Deaths')
steel.inMatch = true; steel.dead = true; xi.player.onPlayerDeath(steel); steel.dead, steel.inMatch = false, nil; runTimers()
check(steel:getCharVar('[HC]Reset') == 0 and steel.jobs[2] == 30, 'Steel: a knock-out in a Ballista match keeps the level')
check(steel:getCharVar('[HC]Deaths') == steelDeaths, 'Steel: a knock-out in a Ballista match is not counted')
steel.mjob = 1
local matchSilver = newPlayer(32, 'Silmatch'); matchSilver.vars['[HC]Mode'] = 3; matchSilver.jobs[1] = 20
matchSilver.inMatch = true; matchSilver.dead = true; xi.player.onPlayerDeath(matchSilver)
check(matchSilver:getCharVar('[HC]Dead') == 0, 'Silver: knocked out in a Ballista match, the character lives on')
matchSilver.inMatch = false; xi.player.onPlayerDeath(matchSilver)
check(matchSilver:getCharVar('[HC]Dead') > 0, 'Silver: a fall before the match begins still counts')

xi.player.onPlayerDeath(iron); check(iron:getCharVar('[HC]Deaths') == 1 and iron:getCharVar('[HC]Reset') == 0, 'Iron death counted only')

-- out file
local f = io.open('modules/custom/lua/hardcore_out.txt'); local text = f:read('*a'); f:close()
check(text:find('|milestone|Steely|Steel|WAR|10||Test World') ~= nil, 'out line written')
check(text:find('|death|Silvia|Silver|WAR|30|') ~= nil, 'death line written')

-- bot guard and squad gear
BotJoinParty = function(bot, playerId) return true end
squadAllGear = function() return true end
xi.server.onServerStart()
check(BotJoinParty(99, 2) == true, 'Steel can party with bots')
check(table.concat(iron.msgs, '\n'):find('receiving a free linkpearl from a bot', 1, true),
    'Iron receives the linkpearl exception in its introduction')
check(BotJoinParty(99, 1) == true, 'bots fine for Iron')
check(squadAllGear() == false, 'all gear off while hardcore online')

-- hub incoming
local f2 = io.open('modules/custom/lua/hardcore_in.txt', 'w'); f2:write('5|old line\n'); f2:close()
area = {}; xi.server.onTimeServerTick(); check(#area == 0, 'first look replays nothing')
local f3 = io.open('modules/custom/lua/hardcore_in.txt', 'a'); f3:write('6|Bob (Silver) has fallen.\n'); f3:close()
xi.hardcore = H; -- tick waits 10 s
local t0 = os.time; os.time = function() return t0() + 20 end
xi.server.onTimeServerTick(); check(#area == 1 and area[1]:find('Bob'), 'new hub line shown')
os.time = t0

-- command
xi.module.commands.hardcore.onTrigger(steel, '', nil)
check(steel.msgs[#steel.msgs]:find('Steel hardcore for'), '!hardcore status')
print('ALL PASSED')
-- icons
local zoneList = { iron, steel, normal }
for _, p in ipairs(zoneList) do p.lv = {}; function p:getZone() return { getPlayers = function() return zoneList end } end
  function p:getLocalVar(k) return self.lv[k] or 0 end; function p:setLocalVar(k, v) self.lv[k] = v end end
normal.msgs = {}
xi.module.commands.hcicons.onTrigger(normal)
local got = normal.msgs[#normal.msgs]
check(got:find('%[HC%-ICONS%] !~own~', 1) == 1 and got:find('Ironhide=1') and got:find('Steely=2') and not got:find('Normal'), 'icons list for the area: ' .. got)
iron.msgs = {}; H.tellIcons(steel)
check(#iron.msgs == 0, 'no icon line to a player without the add-on')
check(normal.msgs[#normal.msgs] == '[HC-ICONS] Steely=2', 'icon line to a player whose add-on asked')
print('ICONS PASSED')
