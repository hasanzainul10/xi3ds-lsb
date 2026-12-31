-----------------------------------
-- Halvung Invasion: bring the Astral Candescence back from the trolls
-- !pos 300.005 19.999 -398.276 62
--
-- See scripts/globals/candescence.lua
-----------------------------------
require('scripts/globals/candescence')
-----------------------------------

return xi.candescence.battle({
    zoneId        = xi.zone.HALVUNG,
    battlefieldId = 2812, -- our own number
    entryNpc      = '_1qu', -- the point in front of the door. The door itself can't be targeted, as on retail
    exitNpc       = '_1qu',
    door          = { 300.005, 19.999, -398.276 }, -- other doors share the name
    title         = xi.title.SUBDUER_OF_THE_TROLLS,

    mobs =
    {
        17031565, -- Chiliarch_Gordarvor
        17031566, -- Hetairoi_Vuryargur
        17031567, -- Hetairoi_Zarwarkur
    },

    -- Paladin (Invincible), monk (Hundred Fists), red mage (Chainspell)
    immunities = {},
})
