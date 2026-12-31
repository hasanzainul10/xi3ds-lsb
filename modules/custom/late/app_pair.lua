-----------------------------------
-- !app (XI: Forever Offline, 2026-12-25; Hurami: "will the ps2 page have an app pairing option ??? for those who only
-- make ps2 characters")
--
-- A pairing code for the XIFO app, for a character that lives on The Hub (made on a PS2, a New 3DS or an Android
-- phone). Such a character has no launcher to pair with, so the Hub's own service stands in for one (its private
-- service files, not part of this repository) and hands the code over through server_variables:
--   [APP]hub           set while that service runs (renewed every few seconds)
--   [APP]ask<charid>   this command: the time it asked
--   [APP]code<charid>  the answer, for 10 minutes: the code as a number (1 + the code in base 32, the armory's own
--                      alphabet), -1 when the character's home is a PC (it pairs from its launcher), -2 when it failed
-- In a PC's own world nothing answers, so the command says where the launcher's button is. A line sent to a PS2 is cut
-- at 150 bytes: every line here is shorter.
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- A command and nothing else, so there is no Module:new here (see stinkshell.lua): a module without overrides is
-- logged as an error at every server start.

local CH       = xi.msg.channel.SYSTEM_3
local ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
local ALIVE    = '[APP]hub'
local ASK      = '[APP]ask'
local ANSWER   = '[APP]code'
local TRIES    = 20 -- one look a second
local AGAIN    = 20 -- seconds before the same character can ask again

local asked = {}

local function say(player, text)
    player:printToPlayer(text, CH)
end

local function decode(number)
    number = number - 1
    local out = {}
    for i = 6, 1, -1 do
        local digit = number % 32
        out[i] = string.sub(ALPHABET, digit + 1, digit + 1)
        number = math.floor(number / 32)
    end

    return table.concat(out)
end

local function answered(player, value)
    if value > 0 then
        local code = decode(value)
        say(player, string.format('[App] Your XIFO app code: %s %s (10 minutes, once).', string.sub(code, 1, 3), string.sub(code, 4, 6)))
        say(player, '[App] In the app: Me, type the code, Pair. The app: xiforever.com/get-the-app.html')
    elseif value == -1 then
        say(player, '[App] This character\'s home is your PC: pair the app from the launcher (Characters page, PAIR APP).')
    else
        say(player, '[App] The code could not be made right now. Try again in a minute, or use xiforever.com/my-hub')
    end
end

local function wait(player, id, left)
    player:timer(1000, function(p)
        local value = GetServerVariable(ANSWER .. id)
        if value ~= 0 then
            SetServerVariable(ANSWER .. id, 0)
            answered(p, value)
        elseif left > 1 then
            wait(p, id, left - 1)
        else
            say(p, '[App] No answer from The Hub yet. Try again in a minute, or use xiforever.com/my-hub')
        end
    end)
end

local command = {}
command.cmdprops = { permission = 0, parameters = '' }

command.onTrigger = function(player)
    if GetServerVariable(ALIVE) == 0 then
        say(player, '[App] Pair the XIFO app from your launcher: Characters page, PAIR APP.')
        return
    end

    local id  = player:getID()
    local now = os.time()
    if asked[id] and now - asked[id] < AGAIN then
        say(player, '[App] A code is on its way. Wait a few seconds.')
        return
    end

    asked[id] = now
    SetServerVariable(ANSWER .. id, 0)
    SetServerVariable(ASK .. id, now, now + 120)
    say(player, '[App] Making your XIFO app code...')
    wait(player, id, TRIES)
end

xi.module.registerCommand('app', command)
