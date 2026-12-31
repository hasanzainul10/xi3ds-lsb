"""(2026-12-01) comforts.lua xi.lootSwap: off = no change; on = the Rare/Ex drop becomes its tradeable original; never
for Hardcore or Randomized characters; every pair really has the same equipment row and stats (from the sql files).
Run from the server folder: python modules/custom/tests/test_tradeable_drops.py   (needs: pip install lupa)"""
import collections
import os
import re
import unittest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))


class TradeableDropsTest(unittest.TestCase):
    def setUp(self):
        try:
            import lupa.luajit21 as lupa
        except ImportError:
            self.skipTest("lupa with LuaJIT is not installed")
        os.chdir(ROOT)
        self.lua = lupa.LuaRuntime()
        self.lua.execute(r"""
          xi = { settings = { main = { TRADEABLE_DROPS = 0 } } }
          package.loaded['modules/module_utils'] = true
          package.loaded['scripts/globals/caskets'] = true
          package.loaded['scripts/globals/guild_shops'] = true
          package.loaded['scripts/globals/ancestry_moogle'] = true
          package.loaded['scripts/effects/level_restriction'] = true
          package.loaded['scripts/effects/signet'] = true
          package.loaded['scripts/effects/sanction'] = true
          package.loaded['scripts/effects/sigil'] = true
          Module = { new = function() return { addOverride = function() end } end }
          xi.hardcore = { mode = function(p) return p.mode end }
        """)
        self.lua.execute(open("modules/custom/late/comforts.lua", encoding="utf-8").read())

    def swap(self, mode, item):
        return self.lua.eval("function(m, i) return xi.lootSwap({ mode = m }, i) end")(mode, item)

    def test_off_by_default_then_on(self):
        self.assertIsNone(self.swap(0, 15351))
        self.lua.execute("xi.settings.main.TRADEABLE_DROPS = 1")
        self.assertEqual(self.swap(0, 15351), 13014)        # Bounding Boots -> Leaping Boots
        self.assertIsNone(self.swap(0, 13014))              # the original stays itself
        self.assertIsNone(self.swap(0, 4096))               # anything else too
        for mode in (1, 2, 3, 4):
            self.assertIsNone(self.swap(mode, 15351), mode)  # Hardcore and Randomized keep their rules

    def test_every_pair_has_the_same_stats(self):
        def rows(path, pattern):
            out = {}
            for line in open(path, encoding="utf-8"):
                m = re.match(pattern, line)
                if m:
                    out[int(m[1])] = m[2].replace(" ", "")
            return out
        equip = rows("sql/item_equipment.sql", r"INSERT INTO `item_equipment` VALUES \((\d+),'[^']*',(.*)\);")
        weapon = rows("sql/item_weapon.sql", r"INSERT INTO `item_weapon` VALUES \((\d+),'[^']*',(.*)\);")
        mods = collections.defaultdict(set)
        for line in open("sql/item_mods.sql", encoding="utf-8"):
            m = re.match(r"INSERT INTO `item_mods` VALUES \((\d+),(\d+),(-?\d+)\)", line)
            if m:
                mods[int(m[1])].add((int(m[2]), int(m[3])))
        pairs = self.lua.eval("xi.comfortsTradeable")
        self.assertEqual(len(list(pairs.keys())), 9)
        for ex, orig in pairs.items():
            self.assertEqual(equip[ex], equip[orig], (ex, orig))
            self.assertEqual(weapon.get(ex), weapon.get(orig), (ex, orig))
            self.assertEqual(mods[ex], mods[orig], (ex, orig))


if __name__ == "__main__":
    unittest.main()
