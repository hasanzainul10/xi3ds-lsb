-----------------------------------
-- Live squad edits from the paired app. Only these four changes and a
-- roster read are accepted. The existing game command owns all saves.
-----------------------------------
local rules = require('modules/custom/lua/squad_rulesets')
local appSquad = {}

local function mainJob(mate)
    return rules.jobName(mate.mjob)
end

local function supportJob(mate)
    if not mate.sjob or mate.sjob == 0 then
        return 'NONE'
    end

    return rules.jobName(mate.sjob)
end

local function roster(mates)
    local out = {}
    for _, mate in ipairs(mates) do
        local name = tostring(mate.name):gsub('[^A-Za-z]', ''):sub(1, 15)
        table.insert(out, string.format('MATE|%d|%d|%s|%s|%s', mate.slot, mate.id, name, mainJob(mate), supportJob(mate)))
    end

    table.insert(out, 'MATES|OK')
    return out
end

local function validName(name)
    return name and #name >= 3 and #name <= 15 and name:match('^[A-Za-z]+$') ~= nil
end

local function refusal(text)
    return { string.format('!refused %s', text) }
end

local function current(mates, slot, id)
    for _, mate in ipairs(mates) do
        if tostring(mate.slot) == slot and tostring(mate.id) == id then
            return mate
        end
    end

    return nil
end

local function matches(mate, action, value)
    if action == 'job' then
        return mainJob(mate) == value
    elseif action == 'sub' then
        return supportJob(mate) == value
    end

    return mate.name:lower() == value:lower()
end

function appSquad.run(player, words)
    local command = xi.commands and xi.commands.squad
    if
        player:isJailed() or
        not command or
        not command.cmdprops or
        command.cmdprops.permission ~= 0 or
        type(command.onTrigger) ~= 'function' or
        type(xi.squad) ~= 'table' or
        type(xi.squad.command) ~= 'function' or
        type(GetSquad) ~= 'function'
    then
        return refusal('Squad controls are unavailable.')
    end

    local owner = player:getID()
    local action = words[2]
    local mates = GetSquad(owner)
    if action == 'list' and #words == 2 then
        return roster(mates)
    end

    local adding = action == 'new'
    local slot, id, value = words[3], words[4], words[5]
    if adding then
        if #words ~= 4 or not validName(words[3]) or not rules.JOB_IDS[words[4]] then
            return refusal('Choose a name of 3-15 letters and a valid job.')
        end
    elseif
        #words ~= 5 or
        (action ~= 'job' and action ~= 'sub' and action ~= 'rename')
    then
        return refusal('Unsupported squad change.')
    elseif not current(mates, slot, id) then
        return refusal('Your squad changed. Refresh the roster before editing.')
    elseif action == 'rename' then
        if not validName(value) then
            return refusal('Names use 3-15 letters.')
        end
    elseif not rules.JOB_IDS[value] and not (action == 'sub' and value == 'none') then
        return refusal('Choose a valid job.')
    end

    if player:isInEvent() then
        return refusal('Finish the current event before changing your squad.')
    end

    if adding or action == 'rename' then
        local name = adding and words[3] or value
        for _, mate in ipairs(mates) do
            if
                mate.name:lower() == name:lower() and
                (adding or tostring(mate.id) ~= id)
            then
                return refusal('That name is already on your squad.')
            end
        end
    end

    if adding then
        xi.squad.command(player, 'new', words[3], words[4])
    else
        xi.squad.command(player, action, slot, value)
    end

    -- The normal command can refuse a change, e.g. a locked job or a
    -- Hardcore restriction. Only acknowledge what a fresh roster confirms.
    local saved = GetSquad(owner)
    if adding then
        for _, mate in ipairs(saved) do
            if mate.name:lower() == words[3]:lower() and mainJob(mate) == words[4] then
                return roster(saved)
            end
        end
    else
        local mate = current(saved, slot, id)
        local expected = action == 'sub' and value:upper() or value
        if mate and matches(mate, action, expected) then
            return roster(saved)
        end
    end

    return refusal('Change not confirmed. Check the in-game message and refresh your squad.')
end

-- The paired editor assigns a set by number. Numbers alone do not show
-- whether it belongs to the connected character or another Hub player.
function appSquad.ruleCommandAllowed(player, words)
    if words[2] == 'reapply' then
        return #words == 2 or (#words == 3 and words[3]:match('^[1-9]%d?$') ~= nil)
    end

    if words[2] ~= 'ruleset' or #words ~= 4 or not words[3]:match('^[1-9]%d?$') then
        return false
    end

    local choice = words[4]
    if choice == 'off' or choice == 'alliance' then
        return true
    end

    if not choice:match('^[1-9]%d*$') then
        return false
    end

    local set = rules.load().byNum[tonumber(choice)]
    return set ~= nil and (set.owner == nil or set.owner == player:getID())
end

return appSquad
