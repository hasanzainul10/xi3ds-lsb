-- texluajit modules/custom/tests/test_crafting_torques.lua   (from the server folder)
-- The torque module on stand-in fights: one new 5% group per fight, nothing else touched, never added twice.
local started
Module = { new = function() return { addOverride = function(_, name, fn) if name == 'xi.server.onServerStart' then started = fn end end } end }
package.loaded['modules/module_utils'] = true
local ids, items = {}, { NONE = 0 }
local names = { 'COME_INTO_MY_PARLOR', 'E_VASE_IVE_ACTION', 'CACTUAR_SUAVE', 'SCARLET_KING', 'COMPLIMENTS_TO_THE_CHEF', 'HOLY_COW',
    'SHELL_WE_DANCE', 'BIONIC_BUG', 'HAPPY_CASTER' }
local torques = { 'WEAVERS_TORQUE', 'ALCHEMISTS_TORQUE', 'CARVERS_TORQUE', 'GOLDSMITHS_TORQUE', 'CULINARIANS_TORQUE', 'TANNERS_TORQUE',
    'BONEWORKERS_TORQUE', 'SMITHYS_TORQUE', 'FISHERS_TORQUE' }
local contents = {}
for i, n in ipairs(names) do
    ids[n] = 100 + i
    items[torques[i]] = 10900 + i
    contents[100 + i] = { loot = { { { itemId = 65535, weight = 10000, amount = 100 } }, { quantity = 2, { itemId = 0, weight = 5000 }, { itemId = 7, weight = 5000 } } } }
end
contents[ids.BIONIC_BUG] = nil -- a fight this server does not have
xi = { battlefield = { id = ids, contents = contents }, item = items }
super = function() end
local printed = {}
local realPrint = print
print = function(text) printed[#printed + 1] = text end
dofile('modules/custom/late/crafting_torques.lua')
started()
print = realPrint
local pass, fail = 0, 0
local function check(ok, what) if ok then pass = pass + 1 else fail = fail + 1 print('FAIL: ' .. what) end end
local c = contents[ids.COME_INTO_MY_PARLOR]
check(#c.loot == 3, 'one group more')
check(c.loot[3][1].itemId == 0 and c.loot[3][1].weight == 9500 and c.loot[3][2].itemId == items.WEAVERS_TORQUE and c.loot[3][2].weight == 500, '95% nothing, 5% the torque')
check(c.loot[1][1].weight == 10000 and c.loot[2].quantity == 2 and #c.loot[2] == 2, 'the fight\'s own groups are as they were')
check(contents[ids.HAPPY_CASTER].loot[3][2].itemId == items.FISHERS_TORQUE, 'the Fisher\'s Torque is at Happy Caster')
check(printed[1] ~= nil and printed[1]:find('8 of 9') ~= nil and printed[1]:find('BIONIC_BUG') ~= nil, 'a missing fight is named, the others still get theirs: ' .. tostring(printed[1]))
started()
check(#c.loot == 3, 'a second start adds nothing')
check(select(1, xi.craftingTorques.place('NO_SUCH', 'WEAVERS_TORQUE')) == nil, 'an unknown fight is refused')
print(string.format('%d passed, %d failed', pass, fail))
