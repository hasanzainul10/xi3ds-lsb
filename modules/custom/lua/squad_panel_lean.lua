-----------------------------------
-- !squad panel lean (2026-12-23; the 3DS Hub client)
--
-- The whole answer to "!squad panel" is the Squads menu's: about 72 chat lines with six squadmates, 160 with seventeen. A
-- handheld client shows the roster and the camp and reads twelve of those lines; the rest it drops. The game hands a client
-- only so many chat lines at a time, so its Squad page waited for lines nobody read, after every order it sent.
--
--   !squad panel lean      each squadmate's own line, the camp's lines, auto-equip, then "end"
--
-- The lines themselves are the whole answer's, unchanged and in the same order, so a client reads both the same way. A
-- server without this file reads "lean" as no page and says the whole answer.
-----------------------------------
local L = {}

L.WORD   = 'lean'
L.PREFIX = 'squadpanel:'

-- the lines a handheld's Squad and Camp pages read (xi-on-3dswitch zone_main.c, panel_line), besides each squadmate's own
L.KEEP =
{
    camp      = true,
    campst    = true,
    camprange = true,
    adv       = true,
    auto      = true,
    ['end']   = true,
}

-- line = one line of the answer, without the prefix. -> true when the lean answer keeps it
function L.wanted(line)
    local head = string.match(tostring(line), '^([^|]*)') or ''
    return string.find(head, '^%d+$') ~= nil or L.KEEP[head] == true
end

-- word = the word after "panel". -> true when it asks for the lean answer
function L.asks(word)
    return string.lower(tostring(word or '')) == L.WORD
end

-- answer "!squad panel lean". build() says the whole answer as always; what it says to this player is taken here
-- (xi.squad.panelTake, as squad_panel_diff.lua does) and only the wanted lines go on. A line that is not the panel's goes
-- on too, and so does every line for somebody else. A taker that was set before this one gets the lines first, as it would
-- have without the word.
function L.answer(player, build)
    local charId, out = player:getID(), {}
    local before = xi.squad.panelTake
    local function outer(who, text)
        return type(before) == 'function' and before(who, text) or false
    end

    xi.squad.panelTake = function(who, text)
        if who == nil or who:getID() ~= charId then
            return outer(who, text)
        end

        local line = tostring(text)
        if string.sub(line, 1, #L.PREFIX) ~= L.PREFIX or L.wanted(string.sub(line, #L.PREFIX + 1)) then
            out[#out + 1] = line
        end

        return true
    end

    local ok, err = pcall(build)
    xi.squad.panelTake = before

    -- (a part that failed: what was said until then goes out as it is)
    for _, line in ipairs(out) do
        if not outer(player, line) then
            player:printToPlayer(line)
        end
    end

    if not ok then
        error(err, 0)
    end
end

return L
