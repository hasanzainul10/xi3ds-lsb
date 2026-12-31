-----------------------------------
-- Tavnazian Salad has a defense bonus and belongs with the tank foods.
-----------------------------------
describe('Squad food categories', function()
    it('lists Tavnazian Salad once under tank food', function()
        local food  = require('modules/custom/lua/squad_food')
        local meals = require('modules/custom/lua/squad_meals')
        local count = 0

        for _, kind in ipairs(food.kinds) do
            for _, meal in ipairs(meals.ofKind(food, kind)) do
                if meal.id == xi.item.TAVNAZIAN_SALAD then
                    assert(kind == 'tank', 'Tavnazian Salad is in the wrong menu')
                    count = count + 1
                end
            end
        end

        assert(count == 1)
    end)
end)
