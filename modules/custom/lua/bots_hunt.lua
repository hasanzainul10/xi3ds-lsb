-----------------------------------
-- FFXI Offline: bot players, step 4.4a - out in the field: fighting monsters for real exp. Used by bots.lua.
--
-- A bot that is not with you sometimes goes hunting (more often the lower its level):
--   alone (any level): monsters "easy prey" to "decent challenge" for its level, in its nation's starting areas,
--     then the next areas out (La Theine / Konschtat / Tahrongi, Valkurm, Jugner, Buburimu, Qufim ...).
--   in a bot party (level 10+): 3-6 bots of about the same level team up (a real party: one invites the others),
--     meet at a camp, the leader pulls, everyone attacks its target, the healer cures, they rest together.
--     From level 10 a bot that wants exp looks for a party, more often with its level (always from 25). It does not
--     wait for one: it hunts alone (or crafts, fishes ...) meanwhile and is invited when a party forms. Every party has
--     a tank, a healer and a damage dealer, and the fewest that set out grows with the level: 3, then 4 at 30, 5 at
--     35, 6 at 40 (one less after 15 minutes of looking; after 30 it stops looking until it next wants exp).
--     (2026-12-04) The best puller leads and pulls from range: a bow, crossbow or gun with its ammunition, a
--     boomerang, chakram or throwing items (bots_gear.lua buys them), a mage with a spell; the pull passes on when
--     the puller runs low.
--     (2026-12-04) A bot that falls in a party waits for a Raise when someone there knows one, else it goes to its
--     Home Point and runs back to the party. A fallen leader lends the lead to a stand-in and gets it back once it
--     is up again at camp. While someone is down, the party pulls on only with a healer and a tank standing.
--     (2026-12-04) A White Mage or Red Mage in the party raises a fallen member between fights (Raise from 25 / 35).
-- Real fights through the same packets a game client sends: real exp, level ups, real deaths (then Home Point).
-- They learn their job's spells as they level (as if they bought the scrolls) and use weapon skills at 100% TP.
-- Same rules as the field parties: never a monster within 40 yalms of you or Kurami (unless you stand at its
-- camp and watch), never a monster someone is fighting, never camps near you, never NMs.
-----------------------------------
local H = {}
-- (2026-12-18) the code is in bots_hunt_data / util / camps / fight / pull / think / parties.lua, loaded here in
-- that order (this one file had reached Lua's limit of 200 locals). P: what the parts share; onSetup /
-- onSetCraft: the parts that keep the brains' state or the market, told when H.setup / H.setCraft hand it over.
local P = { onSetup = {}, onSetCraft = {} }
local DIR = debug.getinfo(1, 'S').source:match('^@(.*[/\\])') or 'modules/custom/lua/'
for _, part in ipairs({ 'data', 'util', 'camps', 'fight', 'pull', 'think', 'parties' }) do
    assert(loadfile(DIR .. 'bots_hunt_' .. part .. '.lua'))(H, P)
end

-- (2026-12-10, camp step 4) a party's camp from the camp table (bots_camps.lua: H.tableCamp, and H.partyCamp wrapped)
pcall(function()
    require('modules/custom/lua/bots_camps').hook(H)
end)

return H
