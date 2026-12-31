-----------------------------------
-- Doll Festival 2008: Festival Dolls and Bonbori (XI: Forever Offline)
-----------------------------------
-- Out of era (the March 2008 version update), so it lives with the weddings behind the dev launcher's
-- Era > Out-of-era content switch: this folder only loads while that switch is on. With it on, the Doll Festival
-- (modules/custom/lua/doll_festival.lua) also sends every character a set of Festival Dolls and a Bonbori lantern
-- through the delivery box, once a festival, as the M.H.M.U. did in 2008.
-- (2026-12-17, the owner) the gifts are on for everyone now (doll_festival.lua D.outOfEra): this file is no longer
-- what switches them on, and stays only so the flag is set as before.
-----------------------------------
xi = xi or {}
xi.dollFestival = xi.dollFestival or {}
xi.dollFestival.furnishings = true

return {}
