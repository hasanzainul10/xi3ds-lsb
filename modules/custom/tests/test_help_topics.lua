-- Run with LuaJIT and the server root as the first argument.
local root = assert(arg[1], 'usage: test_help_topics.lua <server root>')
local help
package.preload['modules/module_utils'] = function()
    return true
end

Module =
{
    new = function()
        return { addOverride = function() end }
    end,
}

xi =
{
    msg = { channel = { SYSTEM_3 = 3 } },
    module =
    {
        registerCommand = function(name, command)
            assert(name == 'help')
            help = command
        end,
    },
    squad =
    {
        alliancesOn = function()
            return false
        end,
    },
}

dofile(string.format('%s/modules/custom/late/help_command.lua', root))

local function output(topic)
    local lines = {}
    local player =
    {
        getGMLevel = function()
            return 0
        end,
        printToPlayer = function(self, text, channel)
            assert(channel == xi.msg.channel.SYSTEM_3)
            table.insert(lines, text)
        end,
    }
    help.onTrigger(player, topic)
    return table.concat(lines, '\n')
end

local recent = output('NEW')
assert(recent:find('!newyear', 1, true), 'New Year status missing from !help new')
assert(recent:find('/trove', 1, true) and recent:find('Craft', 1, true), 'Craft tab missing from !help new')
assert(recent:find('/craftzilla', 1, true), 'previous crafting command missing')
assert(output('addons'):find('/trove', 1, true), 'XITrove missing from the add-on list')
assert(output('me'):find('!newyear', 1, true), 'New Year status missing from character help')
assert(output('bots'):find('leave the ls', 1, true), 'linkpearl command missing from bot help')
assert(output():find('!help new', 1, true), 'new topic is undiscoverable')
assert(not output('gm'):find('!additem', 1, true), 'GM commands shown to a regular player')
assert(recent:find('/l2', 1, true) and recent:find('Discord', 1, true), 'Stinkshell public audience missing')
assert(output('addons'):find('/stink pearl', 1, true), 'Stinkshell recovery missing')
print('help topics: 10 checks passed')
