-----------------------------------
-- XI: Forever Offline: Pankration (2026-12-12). Zandjarl's skill rings, the build plan's phase 4 (Hurami's choice,
-- Dec 12): "expensive rings that speed up skill-ups, one each for the 8 crafts, fishing, magic and weapons", each
-- +50% skill-up chance in its area while worn, 10,000 jettons each and sold only after 30 match wins, so they are earned
-- in matches rather than bought with Imperial coins.
-- Not retail: our own items (23876-23886, sql/pankration_rings.sql; their game files come from the kit's
-- pankration_rings.py) and our numbers, set below. Wins count when you confirm them at a registration officer
-- (pankration_match.lua), from phase 4 on. Bought from the !pitshop menu (pankration_shop.lua), one of each.
-- The +50% works where the game rolls skill-ups: COMBAT_SKILLUP_RATE and MAGIC_SKILLUP_RATE (retail mods), and our
-- WOODWORKING_SKILLUP_RATE..COOKING_SKILLUP_RATE and FISHING_SKILLUP_RATE (synthutils.cpp, fishingutils.cpp), which
-- Craftzilla's rolls read too.
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

xi.pankration.RING_JETTONS = 10000
xi.pankration.RING_WINS    = 30
xi.pankration.RINGS_A_PAGE = 4

-- In shop order: the 8 crafts, fishing, magic, combat.
xi.pankration.skillRings =
{
    { itemId = 23876, name = 'Woodworking Pit Ring',  area = 'Woodworking'  },
    { itemId = 23877, name = 'Smithing Pit Ring',     area = 'Smithing'     },
    { itemId = 23878, name = 'Goldsmithing Pit Ring', area = 'Goldsmithing' },
    { itemId = 23879, name = 'Clothcraft Pit Ring',   area = 'Clothcraft'   },
    { itemId = 23880, name = 'Leathercraft Pit Ring', area = 'Leathercraft' },
    { itemId = 23881, name = 'Bonecraft Pit Ring',    area = 'Bonecraft'    },
    { itemId = 23882, name = 'Alchemy Pit Ring',      area = 'Alchemy'      },
    { itemId = 23883, name = 'Cooking Pit Ring',      area = 'Cooking'      },
    { itemId = 23884, name = 'Fishing Pit Ring',      area = 'Fishing'      },
    { itemId = 23885, name = 'Magic Pit Ring',        area = 'magic'        },
    { itemId = 23886, name = 'Combat Pit Ring',       area = 'combat'       },
}

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        -- (2026-12-18) made to fit the one chat packet a menu travels in (pankration_shop.lua fitMenu)
        p:customMenu(xi.pankration.fitMenu and xi.pankration.fitMenu(p, menu) or menu)
    end)
end

xi.pankration.pitWins = function(player)
    return player:getCharVar(xi.pankration.vars.WINS)
end

-- Why the player can't buy skill rings yet, or nil.
xi.pankration.ringsLockedReason = function(player)
    local wins = xi.pankration.pitWins(player)
    if wins < xi.pankration.RING_WINS then
        return string.format('Zandjarl sells skill rings to trainers with %d Pit wins. You have %d. Wins count when you confirm them at a registration officer.',
            xi.pankration.RING_WINS, wins)
    end

    return nil
end

xi.pankration.buyRing = function(player, ring)
    local reason = xi.pankration.ringsLockedReason(player)
    if reason then
        system(player, reason)
        return false
    end

    if not xi.pankration.canPay(player, xi.pankration.RING_JETTONS) then
        return false
    end

    if player:hasItem(ring.itemId) then
        system(player, string.format('You already have the %s, and you can only hold one.', ring.name))
        return false
    end

    if not npcUtil.giveItem(player, ring.itemId) then
        return false
    end

    player:delCurrency('jetton', xi.pankration.RING_JETTONS)
    system(player, string.format('Zandjarl took %d jettons for the %s. You have %d left.', xi.pankration.RING_JETTONS, ring.name, player:getCurrency('jetton')))

    return true
end

-- The rings, a page at a time (the menu holds only a few lines).
xi.pankration.ringsMenu = function(player, page)
    local reason = xi.pankration.ringsLockedReason(player)
    if reason then
        system(player, reason)
        return
    end

    page = page or 1
    local rings = xi.pankration.skillRings
    local pages = math.ceil(#rings / xi.pankration.RINGS_A_PAGE)
    local first = (page - 1) * xi.pankration.RINGS_A_PAGE + 1
    local options = {}

    for i = first, math.min(#rings, first + xi.pankration.RINGS_A_PAGE - 1) do
        local ring  = rings[i]
        local label = ring.name
        if player:hasItem(ring.itemId) then
            label = string.format('%s (you have it)', ring.name)
        end

        table.insert(options, { label, function(p)
            xi.pankration.confirmBuy(p, string.format('Buy the %s (+50%% %s skill-up chance while worn) for %d jettons?', ring.name, ring.area, xi.pankration.RING_JETTONS), function(buyer)
                xi.pankration.buyRing(buyer, ring)
            end)
        end })
    end

    if page < pages then
        table.insert(options, { 'More rings', function(p)
            xi.pankration.ringsMenu(p, page + 1)
        end })
    else
        table.insert(options, { 'Back', function(p)
            xi.pankration.shopMenu(p)
        end })
    end

    sendMenu(player, { title = string.format('Skill rings, %d jettons each (%d/%d)', xi.pankration.RING_JETTONS, page, pages), options = options })
end
