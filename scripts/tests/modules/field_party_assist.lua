-----------------------------------
-- Drive the field party and player-claim checks in a private Lua environment.
-----------------------------------
describe('Beadeaux field party assistance', function()
    it('keeps the melee active after tank loss and yields to a player claim', function()
        local env =
        {
            os   = setmetatable({}, { __index = os }),
            math = setmetatable({}, { __index = math }),
            arg  = {},
        }
        env._G = env
        setmetatable(env, { __index = _G })

        function env.dofile(path)
            return setfenv(assert(loadfile(path)), env)()
        end

        env.dofile('modules/custom/tests/test_crowds_field.lua')
    end)
end)
