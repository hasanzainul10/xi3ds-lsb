-----------------------------------
-- !squad panel, only what changed (2026-12-13; servermenu 1.78, cap3 paneldiff)
--
-- The Squads menu asks for the whole squad every 15 seconds while it is shown: about 54 chat lines, nearly all of them the
-- same as last time. On some PCs every such answer is a hitch of a third of a second. A menu that can says which answer it
-- still holds, and gets only the lines that differ:
--
--   !squad panel <slots | all> k<id>          id = the answer it holds, 0 = none
--
--   the whole answer:   squadpanel:full|<id>|<lines>, the lines as always, squadpanel:end
--   only the changes:   squadpanel:dlt|<id it holds>|<new id>|<map>, squadpanel:d|<line> for each new line,
--                       squadpanel:dend|<new id>|<new lines>
--
-- The map builds the new answer, in order, from the old one and the new lines: "1-20,+2,23-54" = lines 1-20 of the old
-- answer, two new lines, lines 23-54 of the old answer. The menu then reads the rebuilt answer as it reads a whole one, so
-- both always say the same. An add-on that knows nothing of this sees no mate line and no "end", so it never takes a short
-- answer for the whole squad. The whole answer is sent when the menu holds another answer (or page), when a mate came or
-- left, and when the changes would not be much shorter.
-----------------------------------
local D = {}

D.LINE_MAX = 140 -- bytes of one line (the game cuts a chat line after 150)
D.KEEP     = 64  -- how many players' last answers are kept
D.PREFIX   = 'squadpanel:'

local held = {}                 -- [character id] = { id, page, lines, at }
local lastId = os.time() % 1000000 * 100 -- (a restarted server never repeats the ids a menu still holds)
local clock = 0

local function nextId()
    lastId = lastId + 1
    return lastId
end

-- how the lines of `new` are built from `old`: the map, and the lines that are new
function D.map(old, new)
    local at = {}
    for i = #old, 1, -1 do
        at[old[i]] = i
    end

    local runs, fresh = {}, {}
    local from, to, plus = nil, nil, 0
    local function close()
        if from ~= nil then
            runs[#runs + 1] = from == to and tostring(from) or (from .. '-' .. to)
        elseif plus > 0 then
            runs[#runs + 1] = '+' .. plus
        end

        from, to, plus = nil, nil, 0
    end

    for _, line in ipairs(new) do
        -- (the line after the last one first: a line that is there twice does not break a run)
        local i = (to ~= nil and old[to + 1] == line) and to + 1 or at[line]
        if i == nil then
            if from ~= nil then
                close()
            end

            plus = plus + 1
            fresh[#fresh + 1] = line
        elseif to ~= nil and i == to + 1 then
            to = i
        else
            close()
            from, to = i, i
        end
    end

    close()
    return table.concat(runs, ','), fresh
end

-- the mates an answer lists, as "1 Ann,2 Bob" (a mate that came, left or changed its name: the whole answer is sent)
local function mates(lines)
    local out = {}
    for _, line in ipairs(lines) do
        local slot, name = string.match(line, '^(%d+)|([^|]+)|')
        if slot ~= nil then
            out[#out + 1] = slot .. ' ' .. name
        end
    end

    return table.concat(out, ',')
end

-- the changes from `was` to `lines` as chat lines, or nil when the whole answer is the better one
function D.changes(was, lines, id)
    if mates(was.lines) ~= mates(lines) then
        return nil
    end

    local map, fresh = D.map(was.lines, lines)
    if #fresh + 2 > #lines / 2 then
        return nil
    end

    local out = { string.format('%sdlt|%d|%d|%s', D.PREFIX, was.id, id, map) }
    for _, line in ipairs(fresh) do
        out[#out + 1] = D.PREFIX .. 'd|' .. line
    end

    out[#out + 1] = string.format('%sdend|%d|%d', D.PREFIX, id, #fresh)
    for _, line in ipairs(out) do
        if #line > D.LINE_MAX then
            return nil
        end
    end

    return out
end

local function keep(charId, rec)
    clock = clock + 1
    rec.at = clock
    held[charId] = rec

    local count, oldest = 0, nil
    for id, r in pairs(held) do
        count = count + 1
        if oldest == nil or r.at < held[oldest].at then
            oldest = id
        end
    end

    if count > D.KEEP then
        held[oldest] = nil
    end
end

-- word = the "k<id>" of the question, nil when it is not one
function D.holds(word)
    return tonumber(string.match(tostring(word or ''), '^k(%d+)$') or '')
end

-- answer !squad panel <slots> k<id>. build() says the whole answer as always; what it says to this player is taken here
-- (xi.squad.panelTake, asked by xi.squad.say and the recruits' lines) and sent whole or as changes.
function D.answer(player, slots, holds, build)
    local charId, lines, other = player:getID(), {}, {}
    xi.squad.panelTake = function(who, text)
        if who:getID() ~= charId then
            return false
        end

        local line = tostring(text)
        if string.sub(line, 1, #D.PREFIX) == D.PREFIX then
            lines[#lines + 1] = string.sub(line, #D.PREFIX + 1)
        else
            other[#other + 1] = line
        end

        return true
    end

    local ok, err = pcall(build)
    xi.squad.panelTake = nil

    for _, line in ipairs(other) do
        player:printToPlayer(line)
    end

    -- (a part that failed: what was said until then goes out as it is, and no menu holds it)
    if not ok or lines[#lines] ~= 'end' then
        held[charId] = nil
        for _, line in ipairs(lines) do
            player:printToPlayer(D.PREFIX .. line)
        end

        if not ok then
            error(err, 0)
        end

        return
    end

    lines[#lines] = nil -- ("end" belongs to the sending, not to the answer)

    local was, page, id = held[charId], tostring(slots or 'all'), nextId()
    local out = nil
    if was ~= nil and holds ~= 0 and was.id == holds and was.page == page then
        out = D.changes(was, lines, id)
    end

    keep(charId, { id = id, page = page, lines = lines })
    if out ~= nil then
        for _, line in ipairs(out) do
            player:printToPlayer(line)
        end

        return
    end

    player:printToPlayer(string.format('%sfull|%d|%d', D.PREFIX, id, #lines))
    for _, line in ipairs(lines) do
        player:printToPlayer(D.PREFIX .. line)
    end

    player:printToPlayer(D.PREFIX .. 'end')
end

return D
