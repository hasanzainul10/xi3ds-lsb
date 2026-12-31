-----------------------------------
-- The same ambient pool is used in every town. Check travel at the
-- speaker's location, without changing any player or bot names.
-----------------------------------
local context = {}
local towns = {}

local function register(names, zones)
    for _, id in pairs(zones) do
        towns[id] = names
    end
end

local z = xi and xi.zone or {}
register({ 'windurst', 'windy' }, { z.WINDURST_WATERS, z.WINDURST_WALLS, z.PORT_WINDURST, z.WINDURST_WOODS, z.HEAVENS_TOWER })
register({ 'san doria', 'sandoria', 'sandy' }, { z.SOUTHERN_SAN_DORIA, z.NORTHERN_SAN_DORIA, z.PORT_SAN_DORIA, z.CHATEAU_DORAGUILLE })
register({ 'bastok' }, { z.BASTOK_MINES, z.BASTOK_MARKETS, z.PORT_BASTOK, z.METALWORKS })
register({ 'jeuno' }, { z.RULUDE_GARDENS, z.UPPER_JEUNO, z.LOWER_JEUNO, z.PORT_JEUNO })
register({ 'whitegate', 'aht urhgan whitegate' }, { z.AHT_URHGAN_WHITEGATE })
register({ 'al zahbi' }, { z.AL_ZAHBI })
register({ 'nashmau' }, { z.NASHMAU })
register({ 'selbina' }, { z.SELBINA })
register({ 'mhaura' }, { z.MHAURA })
register({ 'kazham' }, { z.KAZHAM })
register({ 'norg' }, { z.NORG })
register({ 'rabao' }, { z.RABAO })
register({ 'tavnazian safehold' }, { z.TAVNAZIAN_SAFEHOLD })

local travel =
{
    'travel', 'traveling', 'travelling', 'trip', 'trek', 'walk', 'walking', 'go', 'going', 'head', 'heading',
    'headed', 'get', 'ride', 'airship', 'ferry', 'boat', 'return', 'back', 'way', 'warp', 'teleport', 'run',
}

function context.fits(line, zoneId)
    if type(line) ~= 'string' or line == '' then
        return false
    end

    -- MNS is not a job. SMN, SMNs and MNK are all normal player shorthand.
    local text = line:lower():gsub("'", ''):gsub('%s+', ' ')
    if text:find('%f[%a]mnss?%f[%A]') then
        return false
    end

    for _, city in ipairs(towns[zoneId] or {}) do
        if text:find(string.format('%%f[%%a]how far is %s from here%%f[%%A]', city)) then
            return false
        end

        local start, last = text:find(string.format('%%f[%%a]to %s%%f[%%A]', city))
        if start then
            -- A named district can be a real destination within the city.
            local district = text:sub(last + 1):match('^ (%a+)')
            if district ~= 'walls' and district ~= 'waters' and district ~= 'woods' and
                district ~= 'markets' and district ~= 'mines' then
                if text:find(string.format('%%f[%%a]from %s%%f[%%A]', city)) then
                    return false
                end

                local lead = text:sub(1, start - 1)
                for _, word in ipairs(travel) do
                    if lead:find(string.format('%%f[%%a]%s%%f[%%A]', word)) then
                        return false
                    end
                end
            end
        end
    end

    return true
end

return context
