local fails, n = 0, 0
local function ok(c, m) n = n + 1; if not c then fails = fails + 1; print('FAIL ' .. m) end end
local overrides = {}
package.preload['modules/module_utils'] = function()
  Module = {}; function Module:new() return { addOverride = function(_, k, f) overrides[k] = f end } end
end
xi = { msg = { channel = { SYSTEM_3 = 7 } } }
local sent, code, known = {}, 0, true
SendItemToDeliveryBox = function(name, item, qty, from) sent[#sent + 1] = { name, item, qty, from }; return code end
GetItemByID = function(id) return known and {} or nil end
dofile(os.getenv('MOD'))
super = function() return 'r' end
local function P(name) local p = { name = name, vars = {}, bag = {}, said = {} }
  function p:getCharVar(v) return self.vars[v] or 0 end
  function p:setCharVar(v, x) self.vars[v] = x end
  function p:hasItem(id) return self.bag[id] == true end
  function p:getName() return self.name end
  function p:getID() return 1 end
  function p:printToPlayer(t) self.said[#self.said + 1] = t end
  return p end
local login, create = overrides['xi.player.onGameIn'], overrides['xi.player.charCreate']
local V, F, K, OLD = '[CB]DuelGift', '[CB]FlappyGift', '[CB]SeasonsGift', '[CB]FolkGift'   -- (2026-12-17: 8112 is the Seasons Recollection)
local a = P('Old')
ok(login(a, false, true) == 'r' and #sent == 0, 'zoning: nothing')
login(a, false, false)
ok(#sent == 3 and sent[1][2] == 8110 and sent[2][2] == 8111 and sent[3][2] == 8112 and sent[1][3] == 1 and a.vars[V] == 1 and a.vars[F] == 1 and a.vars[K] == 1,
   'an existing character: Duel, Flappy and Seasons in the delivery box, marked 1')
ok(#a.said == 4 and a.said[1]:find('Duel Recollection') and a.said[2]:find('Moogle Recollection') and a.said[3]:find('Seasons Recollection') and not a.said[3]:find('Folk') and a.said[4]:find('Bluffnix'), 'told, with where to get a Crystal Boy')
for _, l in ipairs(a.said) do ok(#l <= 150, 'line fits') end
login(a, false, false); ok(#sent == 3, 'only once')
local b = P('Owner'); b.bag[8100] = true; login(b, false, false); ok(#b.said == 3, 'no Bluffnix hint for a Crystal Boy owner')
local dueled = P('HadDuel'); dueled.vars[V] = 1; local before = #sent; login(dueled, false, false)
ok(#sent == before + 2 and sent[#sent - 1][2] == 8111 and sent[#sent][2] == 8112 and dueled.vars[F] == 1, 'a character that had the Duel gift gets Flappy and Seasons only')
local c = P('Made'); create(c); ok(c.vars[V] == 2 and c.vars[F] == 2, 'a new character is marked 2')
before = #sent; login(c, true, false); login(c, false, false); ok(#sent == before and c.vars[V] == 2, 'and never gets the delivery (Bluffnix has it)')
local d = P('First'); login(d, true, false); ok(d.vars[V] == 2 and d.vars[F] == 2 and #sent == before, 'a first log in without the creation hook: also new')
local e = P('Has'); e.bag[8110] = true; e.bag[8111] = true; e.bag[8112] = true; login(e, false, false); ok(e.vars[V] == 2 and e.vars[F] == 2 and #sent == before, 'one already: only marked')
local f = P('Bot'); f.vars['[Bot]Started'] = 1; login(f, false, false); ok(f.vars[V] == nil and #sent == before, 'bots: nothing')
code = 3; local g = P('Fail'); login(g, false, false); ok(g.vars[V] == 0 and g.vars[F] == 0 and #g.said == 0, 'a failed send is tried again')
code = 0; login(g, false, false); ok(g.vars[V] == 1 and g.vars[F] == 1, 'and then goes through')
known = false; local h = P('Wait'); before = #sent; login(h, false, false); ok(#sent == before and h.vars[V] == nil, 'item not on the server yet: waits')
known = true; login(h, false, false); ok(#sent == before + 3 and h.vars[V] == 1, 'and is sent once it is')
-- (2026-12-15) Hex Pop: only for a character that had finished Gobbiebag Part V; a copy in XITrove counts as had
xi.quest = { id = { jeuno = { THE_GOBBIEBAG_PART_V = 55 } } }; xi.questLog = { JEUNO = 3 }
XiTrovePage = function(p, after, count) local rows = {}; for i, it in ipairs(p.trove or {}) do if i > after then rows[#rows + 1] = { id = i, itemId = it } end end; return { ok = true, rows = rows, more = false } end
local function Pv(name, done) local p = P(name); for _, m in ipairs({ V, F, K }) do p.vars[m] = 2 end
  function p:hasCompletedQuest(log, id) return done and log == 3 and id == 55 end; return p end
local H = '[CB]HexPopGift'
before = #sent; local r1 = Pv('DidV', true); login(r1, false, false)
ok(#sent == before + 1 and sent[#sent][2] == 8113 and r1.vars[H] == 1 and r1.said[1]:find('Spire Recollection'), 'finished Part V before: Hex Pop sent, marked 1')
login(r1, false, false); ok(#sent == before + 1, 'only once')
local r2 = Pv('NotYet', false); login(r2, false, false); ok(#sent == before + 1 and r2.vars[H] == 2, 'Part V not finished: nothing sent, marked 2 (Bluffnix gives it)')
r2.hasCompletedQuest = function() return true end; login(r2, false, false); ok(#sent == before + 1, 'and finishing Part V later sends nothing (it came with the part)')
local r3 = Pv('Stored', true); r3.trove = { 4096, 8113 }; login(r3, false, false); ok(#sent == before + 1 and r3.vars[H] == 2, 'one already in the trove: only marked')
local r4 = Pv('BoyInTrove', true); r4.trove = { 8100 }; login(r4, false, false); ok(#sent == before + 2 and not r4.said[2], 'Crystal Boy in the trove: no "No Crystal Boy yet?" hint')
local r5 = P('Fresh'); create(r5); ok(r5.vars[H] == 2, 'a new character is marked 2 for Hex Pop too')
-- (2026-12-17, Hurami: "replace foreverfolk with this one ... make sure everyone gets it") the same tablet, a new game
local function Ps(name, old, has) local p = Pv(name, false); p.vars[K] = nil; p.vars[H] = 2; p.vars[OLD] = old; if has then p.bag[8112] = true end; return p end
before = #sent
local s1 = Ps('HasTablet', 1, true); login(s1, false, false)
ok(#sent == before and s1.vars[K] == 2 and #s1.said == 1 and s1.said[1]:find('Your Folk Recollection is now the Seasons Recollection', 1, true), 'has the Folk tablet: nothing sent, told that it plays the new game')
login(s1, false, false); ok(#s1.said == 1 and #sent == before, 'told once')
local s2 = Ps('InBox', 1, false); login(s2, false, false)
ok(#sent == before and s2.vars[K] == 2 and #s2.said == 1 and s2.said[1]:find('delivery box is now the Seasons Recollection', 1, true), 'sent as the Folk Recollection earlier (maybe still in the delivery box): no second copy, told')
local s3 = Ps('Earned', 2, true); login(s3, false, false); ok(#sent == before and s3.vars[K] == 2 and s3.said[1]:find('is now the Seasons'), 'earned from Bluffnix: told too')
local s4 = Ps('Without', 2, false); login(s4, false, false)
ok(#sent == before + 1 and sent[#sent][2] == 8112 and s4.vars[K] == 1 and s4.said[1]:find('Seasons Recollection'), 'a character without the tablet gets one by delivery box')
login(s4, false, false); ok(#sent == before + 1, 'once')
local s5 = Ps('Trove', 2, false); s5.trove = { 8112 }; login(s5, false, false); ok(#sent == before + 1 and s5.vars[K] == 2, 'one in the trove counts as had')
local s6 = P('Newborn'); create(s6); ok(s6.vars[K] == 2 and s6.vars[OLD] == nil, 'a new character earns it from Bluffnix; the old Folk marker is no longer set')
for _, p in ipairs({ s1, s2, s3, s4 }) do for _, l in ipairs(p.said) do ok(#l <= 150, 'line fits') end end
print(string.format('crystal boy gifts: %d checks, %d failed', n, fails)); if fails > 0 then os.exit(1) end
