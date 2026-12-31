-- luajit modules/custom/tests/test_toau_battlefield_status_area.lua   (from the server folder)
-- (2026-12-14, kentutan85: ToAU 35's Rock Slab in Talacca Cove would not open) a mission battlefield that names its own
-- mission log must also read the mission status from that log; otherwise the player's nation status is used. Checks
-- every battlefield that sets requiredMissionStatus with a missionArea that is not a nation's.
local NATIONS = { SANDORIA = true, BASTOK = true, WINDURST = true }
local pass, fail = 0, 0
local files = io.popen('grep -rl requiredMissionStatus scripts/battlefields'):read('*a')
for f in files:gmatch('[^\n]+') do
    local text = io.open(f):read('*a')
    local area = text:match('missionArea%s*=%s*xi%.mission%.log_id%.([%u_]+)')
    if area and not NATIONS[area] then
        local status = text:match('missionStatusArea%s*=%s*xi%.mission%.log_id%.([%u_]+)')
        if status == area then
            pass = pass + 1
        else
            fail = fail + 1
            print('FAIL: ' .. f .. ' reads its mission status from the nation log, not ' .. area)
        end
    end
end
print(string.format('%d passed, %d failed', pass, fail))
os.exit(fail == 0 and 0 or 1)
