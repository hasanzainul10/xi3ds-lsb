-- (2026-12-11, Hurami) a hardcore or Randomized character gets in only in a session started from its own card, and such
-- a session takes only that mode's characters; the hub and co-op visitors are let in. Run from a folder holding
-- hardcore.lua and the harness (see hardcore_test.lua), with modules/custom/lua/ in it:  luajit hardcore_session_test.lua
dofile('hardcore_harness.lua')
bit = bit or require('bit')
local function check(c, msg) if not c then error('FAIL: ' .. msg, 2) end; print('ok  ' .. msg) end
local function world(text) local f = io.open('modules/custom/lua/hardcore_world.lua', 'w'); f:write(text); f:close() end
local function load(text)
    world(text)
    xi.module.registry = {}
    xi.player.onGameIn = function() return 'base' end
    xi.hardcore = nil
    dofile('hardcore.lua')
    applyAll()
    kicked, timers = {}, {}
end

local function enter(id, name, mode, zoning)
    local p = newPlayer(id, name)
    p:setCharVar('[HC]Mode', mode)
    xi.player.onGameIn(p, false, zoning or false)
    runTimers()
    return kicked[id] == true
end

load('return { session = 0 }')
check(not enter(1, 'Plain', 0), 'plain PLAY: a regular character gets in')
check(enter(2, 'Steelo', 2), 'plain PLAY: a Steel character is taken out')
check(enter(3, 'Rando', 4), 'plain PLAY: a Randomized character is taken out')
check(not enter(4, 'Steelz', 2, true), 'a zone change is never stopped')

load('return { session = 2 }')
check(not enter(5, 'Steela', 2), 'a Steel session: a Steel character gets in')
check(enter(6, 'Plainb', 0), 'a Steel session: a regular character is taken out')
check(enter(7, 'Irona', 1), 'a Steel session: an Iron character is taken out')

load('return { session = 0, hub = true }')
check(not enter(8, 'Hubby', 3), 'the hub lets a Silver character in')

load('return { session = 0 }')
xi.coop = { isGuest = function() return true end }
check(not enter(9, 'Guest', 2), 'a visitor in a friend\'s world gets in')
xi.coop = nil

load('return { hardcore_only = false }')
check(not enter(10, 'Olden', 2), 'an older launcher (no session in the file): nothing is checked')

-- (2026-12-17) a switch for each kind of visitor
xi.coop = { isGuest = function() return true end }
load('return { session = 0, hardcore_only = true }')
check(enter(11, 'Plainc', 0), 'hardcore only (an older launcher): a regular visitor is sent home')
check(not enter(12, 'Erac', 6), 'hardcore only (an older launcher): an Era visitor gets in')
load('return { session = 0, visitors = { [0] = false, [1] = false, [2] = false, [3] = false, [4] = false, [6] = true } }')
check(not enter(13, 'Erad', 6), 'Era only: an Era visitor gets in')
check(enter(14, 'Plaind', 0), 'Era only: a regular visitor is sent home')
check(enter(15, 'Irond', 1), 'Era only: an Iron visitor is sent home')
check(enter(16, 'Randd', 4), 'Era only: a Randomized visitor is sent home')
load('return { session = 0, visitors = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [6] = false } }')
check(enter(17, 'Erae', 6), 'everyone but Era: an Era visitor is sent home')
check(not enter(18, 'Plaine', 0), 'everyone but Era: a regular visitor gets in')
xi.coop = nil
load('return { session = 0, visitors = { [0] = false, [6] = true } }')
check(not enter(19, 'Homeb', 0), 'the switches are for visitors only: the world\'s own regular character plays')
print('SESSION PASSED')
