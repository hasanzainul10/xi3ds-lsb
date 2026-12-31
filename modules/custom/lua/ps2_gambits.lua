-----------------------------------
-- Select existing rule sets through the normal game commands. The app
-- handles detailed editing. A missing mate always fails closed.
-----------------------------------
local squad = require('modules/custom/lua/ps2_squad')
local gambits = {}

local function own(player, ui, line)
    local command = ui.command('gambits')
    if not command then
        ui.say(player, 'Personal gambits are unavailable on this world.')
        return
    end

    command(player, line)
end

local function visible(player, set, job)
    return set and set.job == job and (set.owner == nil or set.owner == player:getID())
end

local function selectSet(player, ui, mate, choice, oldId, oldJob)
    local job = player:getMainJob()
    if mate then
        local current = squad.find(player, ui, tostring(mate.slot), mate.id)
        if not current then
            return
        end

        job = current.mjob
    end

    if oldJob and oldJob ~= job then
        ui.say(player, 'The job changed. Reopen the gambits menu.')
        return
    end

    -- The original number may now belong to another rule set or player.
    if choice == 'alliance' then
        if not mate or not xi.squad.alliancesOn() then
            ui.say(player, 'Alliance rules are unavailable.')
            return
        end
    elseif choice ~= 'off' then
        local rules = require('modules/custom/lua/squad_rulesets')
        local set = rules.load().byNum[tonumber(choice)]
        if
            not visible(player, set, rules.jobName(job)) or
            (oldId and oldId ~= set.id)
        then
            ui.say(player, 'That rule set is unavailable for this job. Check !ps2 gambits.')
            return
        end
    end

    if mate then
        xi.squad.command(player, 'ruleset', tostring(mate.slot), choice)
    else
        own(player, ui, string.format('set %s', choice))
    end
end

local function ruleMenu(player, ui, mate, back)
    local rules = require('modules/custom/lua/squad_rulesets')
    local job = mate and mate.mjob or player:getMainJob()
    local jobName = rules.jobName(job)
    local options = {}
    local function add(label, choice, oldId)
        table.insert(options, { label, function(p)
            selectSet(p, ui, mate, choice, oldId, job)
        end })
    end

    add('Use job rules', 'off')
    if mate and xi.squad.alliancesOn() then
        add('Use alliance rules', 'alliance')
    end

    local count = #options
    for _, set in ipairs(rules.load().list) do
        if visible(player, set, jobName) then
            local name = tostring(set.name):gsub('[^A-Za-z0-9 _%-]', ' ')
            add(string.format('%d %s', set.num, name):sub(1, 22), tostring(set.num), set.id)
        end
    end

    if #options == count then
        ui.say(player, 'No saved sets for this job. You can edit rules in the companion app.')
    end

    table.insert(options, { 'Back', back })
    ui.menu(player, string.format('%s rule sets', jobName), options)
end

function gambits.member(player, ui, slot, id, back)
    local mate = squad.find(player, ui, slot, id)
    if not mate then
        return
    end

    local function again(p)
        gambits.member(p, ui, slot, id, back)
    end

    local function status(p)
        if squad.find(p, ui, slot, id) then
            xi.squad.command(p, 'ruleset', slot)
        end
    end

    local function rules(p)
        local current = squad.find(p, ui, slot, id)
        if current then
            ruleMenu(p, ui, current, again)
        end
    end

    local function apply(p)
        if squad.find(p, ui, slot, id) then
            xi.squad.command(p, 'reapply', slot)
        end
    end

    local function confirm(p)
        ui.say(p, 'Apply now may dismiss and recall this mate. Other mates stay out.')
        ui.menu(p, 'Reapply gambits?',
        {
            { 'Apply now', apply },
            { 'Back', again },
        })
    end

    ui.say(player, string.format('Slot %s. Check with !ps2 ruleset %s or use !ps2 ruleset %s off to restore job rules.', slot, slot, slot))
    ui.menu(player, 'Mate gambits',
    {
        { 'Status', status },
        { 'Choose rule set', rules },
        { 'Apply now', confirm },
        { 'Back', back },
    })
end

function gambits.open(player, ui)
    local function again(p)
        gambits.open(p, ui)
    end

    local function status(p)
        own(p, ui, '')
    end

    local function toggle(line)
        return function(p)
            own(p, ui, line)
        end
    end

    local function enable(p)
        ui.say(p, 'Gambits use actions for you and stay on after logout. Use !ps2 gambits off to stop.')
        ui.menu(p, 'Enable my gambits?',
        {
            { 'Enable', toggle('on') },
            { 'Back', again },
        })
    end

    local function rules(p)
        if ui.command('gambits') then
            ruleMenu(p, ui, nil, again)
        else
            ui.say(p, 'Personal gambits are unavailable on this world.')
        end
    end

    local function members(p)
        squad.members(p, ui, again, true)
    end

    local enabled = player:getCharVar('GAMBITS_ON') == 1
    ui.say(player, 'Shortcuts: !ps2 gambits on, !ps2 gambits off or !ps2 gambits set 3. Pair the app to edit rules.')
    ui.menu(player, 'Gambits',
    {
        { 'My status', status },
        { enabled and 'Disable mine' or 'Enable mine', enabled and toggle('off') or enable },
        { 'My rule set', rules },
        { 'Squad mates', members },
        { 'Back', ui.home },
    })
end

function gambits.shortcut(player, ui, action, words)
    local arg = (words[2] or ''):lower()
    local choice = (words[3] or ''):lower()
    local number = choice:match('^[1-9]%d*$')
    if action == 'gambits' then
        if #words == 2 and (arg == 'on' or arg == 'off' or arg == 'status') then
            own(player, ui, arg == 'status' and '' or arg)
        elseif #words == 3 and arg == 'set' and (choice == 'off' or number) then
            selectSet(player, ui, nil, choice)
        else
            ui.say(player, 'Use !ps2 gambits on, off, status, set 3 or set off.')
        end

        return
    end

    local mate = squad.find(player, ui, arg)
    if not mate then
        return
    end

    if action == 'apply' and #words == 2 then
        xi.squad.command(player, 'reapply', arg)
    elseif action == 'ruleset' and #words == 2 then
        xi.squad.command(player, 'ruleset', arg)
    elseif
        action == 'ruleset' and
        #words == 3 and
        (choice == 'off' or choice == 'alliance' or number)
    then
        selectSet(player, ui, mate, choice)
    else
        ui.say(player, 'Check slot 1 with !ps2 ruleset 1. Pick !ps2 ruleset 1 3 or !ps2 ruleset 1 off. Reapply with !ps2 apply 1.')
    end
end

return gambits
