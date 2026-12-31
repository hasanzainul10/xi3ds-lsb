-----------------------------------
-- Print a member's route between two areas (realistic travel). For trying the route finder by hand.
--   luajit modules/custom/tools/travel_route_cli.lua <server root> <from area> <to area> [option ...]
-- Areas by key (southern_san_doria) or id (230). Run from anywhere; the root is where modules/ is.
-- Options (the trip's context, see travel_route.lua; none: overland on foot, level 75):
--   level=N        the member's level
--   hp=all|i,j,..  Home Point warps on, with all or these Home Points touched (indexes from homepoint.lua)
--   guides=all|i,j Survival Guide warps on, with all or these guides registered
--   nation=0|1|2   outposts=all|r,s,..  jeuno   the player's outpost warps (regions), the Lower Jeuno warper
--   pass  kazham   the airship pass, the Kazham pass
--   license        the Chocobo License (rental chocobos)    mounts   mounts on
--   run=N ride=N   yalms a second                             now=N    Earth seconds since 1009810800
--   keys=all|A,B   the player's key items (xi.keyItem names), for doors and gated lines
--   missions=all|LOG.ID,..   missions completed     access=all|chateau   scripted checks passed
--   battlefield    the player is inside a battlefield
--   all            every fast travel at once: hp=all guides=all outposts=all pass kazham license mounts (not the key
--                  items, missions or access: add keys=all missions=all access=all)
--   stretches      also print the route's stretches (positions and times)
--   at=x,y,z       the member's position in the start area; to=x,y,z the player's in the target area
-----------------------------------
local root = arg[1]
if not root or not arg[3] then
    print('usage: travel_route_cli.lua <server root> <from area> <to area> [option ...]')
    return
end

package.path = string.format('%s/?.lua;%s', root, package.path)
local route = dofile(string.format('%s/modules/custom/lua/travel_route.lua', root))
local showStretches = false
for i = 4, #arg do
    showStretches = showStretches or arg[i] == 'stretches'
end

route.setData(dofile(string.format('%s/modules/custom/lua/travel_data.lua', root)),
    dofile(string.format('%s/modules/custom/lua/gates_data.lua', root)),
    dofile(string.format('%s/modules/custom/lua/travel_mesh.lua', root)))

local function area(text)
    local zone = tonumber(text) or route.zoneId(text)
    if not zone then
        error(string.format('unknown area %s', text))
    end

    return zone
end

local function set(text)
    if text == 'all' then
        return true
    end

    local s = {}
    for v in text:gmatch('[^,]+') do
        s[tonumber(v)] = true
    end

    return s
end

-- a set of names ('all': true)
local function names(text)
    if text == 'all' then
        return true
    end

    local s = {}
    for v in text:gmatch('[^,]+') do
        s[v] = true
    end

    return s
end

local function pos(text)
    local x, y, z = text:match('^([-%d.]+),([-%d.]+),([-%d.]+)$')
    return { x = tonumber(x), y = tonumber(y), z = tonumber(z) }
end

local ctx = { level = 75 }
local fromPos, toPos = nil, nil
for i = 4, #arg do
    local k, v = arg[i]:match('^(%w+)=(.*)$')
    k = k or arg[i]
    if k == 'level' or k == 'nation' or k == 'now' then
        ctx[k] = tonumber(v)
    elseif k == 'run' then
        ctx.runSpeed = tonumber(v)
    elseif k == 'ride' then
        ctx.rideSpeed = tonumber(v)
    elseif k == 'hp' then
        ctx.homepointWarp, ctx.homepoints = true, set(v)
    elseif k == 'guides' then
        ctx.guideWarp, ctx.guides = true, set(v)
    elseif k == 'outposts' then
        ctx.outposts = set(v)
    elseif k == 'jeuno' then
        ctx.jeunoWarper = true
    elseif k == 'pass' then
        ctx.airshipPass = true
    elseif k == 'kazham' then
        ctx.kazhamPass = true
    elseif k == 'license' then
        ctx.chocoboLicense = true
    elseif k == 'mounts' then
        ctx.mounts = true
    elseif k == 'keys' then
        ctx.keyItems = names(v)
    elseif k == 'missions' then
        ctx.missions = names(v)
    elseif k == 'access' then
        ctx.access = names(v)
    elseif k == 'battlefield' then
        ctx.inBattlefield = true
    elseif k == 'stretches' then
        -- read above
    elseif k == 'at' then
        fromPos = pos(v)
    elseif k == 'to' then
        toPos = pos(v)
    elseif k == 'all' then
        ctx.homepointWarp, ctx.homepoints, ctx.guideWarp, ctx.guides = true, true, true, true
        ctx.outposts, ctx.nation = true, ctx.nation or 0
        ctx.airshipPass, ctx.kazhamPass, ctx.chocoboLicense, ctx.mounts = true, true, true, true
    else
        error(string.format('unknown option %s', arg[i]))
    end
end

local from, to = { zone = area(arg[2]) }, { zone = area(arg[3]) }
if fromPos then
    from.x, from.y, from.z = fromPos.x, fromPos.y, fromPos.z
end

if toPos then
    to.x, to.y, to.z = toPos.x, toPos.y, toPos.z
end

local res = route.find(from, to, ctx)
print(route.describe('The member', from, res))
if res.ok then
    for _, leg in ipairs(res.legs) do
        print(string.format('  %6.0f s  %s%s', leg.seconds, leg.text,
            leg.wait and string.format(' (waits %d s)', math.floor(leg.wait)) or ''))
    end

    local a = res.arrival
    print(string.format('  arrives by %s at %.1f %.1f %.1f in %s after %.0f s%s; walk in %.0f s, total %.1f min',
        a.by, a.x, a.y, a.z, route.name(a.zone), res.seconds, res.mounted and ', mounted' or '', res.walkIn,
        res.total / 60))
    if showStretches then
        for i, st in ipairs(res.stretches) do
            print(string.format('  %2d %6.0f-%6.0f s  %-5s %s%s  %.0f,%.0f,%.0f -> %.0f,%.0f,%.0f', i, st.t0, st.t1,
                st.mode, route.name(st.area), st.toArea ~= st.area and string.format(' -> %s', route.name(st.toArea)) or '',
                st.from.x, st.from.y, st.from.z, st.to.x, st.to.y, st.to.z))
        end
    end
end
