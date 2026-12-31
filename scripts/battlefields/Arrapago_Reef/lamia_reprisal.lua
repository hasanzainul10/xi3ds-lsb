-----------------------------------
-- Lamia Reprisal: bring the Astral Candescence back from the lamiae
-- !pos -60 -10.649 -360 54
--
-- See scripts/globals/candescence.lua
-----------------------------------
require('scripts/globals/candescence')
-----------------------------------

return xi.candescence.battle({
    zoneId        = xi.zone.ARRAPAGO_REEF,
    battlefieldId = 2813, -- our own number
    entryNpc      = 'Tidal_Gate', -- the point in front of the door. The door itself can't be targeted, as on retail
    exitNpc       = 'Tidal_Gate',
    door          = { -60, -10.649, -360 }, -- other doors share the name
    ownMove       = xi.mobSkill.BELLY_DANCE,
    title         = xi.title.SUBDUER_OF_THE_UNDEAD_SWARM,

    mobs =
    {
        16998835, -- Lamia_No11
        16998836, -- Lamia_No24
        16998837, -- Lamia_No18
    },

    -- Ranger (Eagle Eye Shot, Belly Dance), black mage (Manafont), corsair (Wild Card)
    immunities =
    {
        { xi.immunity.LIGHT_SLEEP, xi.immunity.DARK_SLEEP, xi.immunity.GRAVITY, xi.immunity.BIND },
        { xi.immunity.SILENCE },
    },
})
