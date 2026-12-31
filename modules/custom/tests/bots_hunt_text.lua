-- (2026-12-18) bots_hunt.lua loads its code from parts (bots_hunt_<part>.lua, in the order it lists them). The tests
-- that read the hunting code as text use this file: text() is every part in that order, then bots_hunt.lua itself,
-- so a search or a cut-out finds the code as it was in the one file; compiles() compiles each file on its own (each
-- one under Lua's limits of 200 locals and 60 upvalues).
--   local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua')
local M = {}

local function readFile(path)
    local f = assert(io.open(path, 'rb'))
    local s = f:read('*a')
    f:close()

    return (s:gsub('\r\n', '\n'))
end

-- the part names, as bots_hunt.lua lists them, and bots_hunt.lua itself
function M.parts(root)
    local main = readFile(root .. '/modules/custom/lua/bots_hunt.lua')
    local list = assert(main:match('for _, part in ipairs%((%b{})%) do'), 'bots_hunt.lua: its list of parts not found')
    local names = {}
    for name in list:gmatch("'([%w_]+)'") do
        names[#names + 1] = name
    end

    return names, main
end

-- { name = file name, text = its code } for each part in order, then bots_hunt.lua
function M.files(root)
    local names, main = M.parts(root)
    local out = {}
    for _, name in ipairs(names) do
        local file = 'bots_hunt_' .. name .. '.lua'
        out[#out + 1] = { name = file, text = readFile(root .. '/modules/custom/lua/' .. file) }
    end

    out[#out + 1] = { name = 'bots_hunt.lua', text = main }

    return out
end

function M.text(root)
    local all = {}
    for _, f in ipairs(M.files(root)) do
        all[#all + 1] = f.text
    end

    return table.concat(all, '\n')
end

-- true when every file compiles, else nil and the first error
function M.compiles(root)
    for _, f in ipairs(M.files(root)) do
        local ok, err = (loadstring or load)(f.text, '=' .. f.name)
        if not ok then
            return nil, err
        end
    end

    return true
end

return M
