-----------------------------------
-- Mamook Incursion: bring the Astral Candescence back from the Mamool Ja
-- !pos 200 46.938 140 65
--
-- See scripts/globals/candescence.lua
-----------------------------------
require('scripts/globals/candescence')
-----------------------------------

return xi.candescence.battle({
    zoneId        = xi.zone.MAMOOK,
    battlefieldId = 2811, -- our own number
    entryNpc      = 'Mahogany_Door', -- the point in front of the door. The door itself can't be targeted, as on retail
    exitNpc       = 'Mahogany_Door',
    door          = { 200, 46.938, 140 }, -- other doors share the name
    title         = xi.title.SUBDUER_OF_THE_MAMOOL_JA,

    mobs =
    {
        17043872, -- Sagelord_Molaal_Ja
        17043873, -- Shadelurking_Zolool_Ja
        17043874, -- Forbidding_Koheel_Ja
    },

    -- Black mage, ninja (Mijin Gakure), thief
    immunities =
    {
        { xi.immunity.LIGHT_SLEEP, xi.immunity.DARK_SLEEP, xi.immunity.SILENCE, xi.immunity.GRAVITY, xi.immunity.BIND },
        { xi.immunity.GRAVITY, xi.immunity.BIND },
        { xi.immunity.GRAVITY, xi.immunity.BIND },
    },
})
