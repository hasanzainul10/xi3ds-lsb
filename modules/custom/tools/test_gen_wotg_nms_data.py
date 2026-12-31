"""Tests for gen_wotg_nms_data.py: made-up data in a temp folder, then the real list against the real data.

  python -I modules/custom/tools/test_gen_wotg_nms_data.py
"""

import os
import shutil
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_wotg_nms_data as gen  # noqa: E402

ZONE = """# yaml-language-server: $schema=../../schemas/mobs.schema.json

templates:

  Old_Nm:
    id:         1
    type:       [notorious]
    loot:
      drops:
        - chance: common
          item:   shiny_ore # a comment
    content: wotg

  Plain_Nm:
    id:         2
    type:       [notorious]
    loot:
      drops:
        - chance: common
          item:   dull_ore

  Wotg_Mob:
    id:         3
    type:       [normal]
    content: wotg

spawns:
  - id: 17000000
    template: Old_Nm
"""

ITEMS = """INSERT INTO `item_basic` VALUES (100,0,'shiny_ore','shiny_ore','x',@GENERAL_TYPE,12,0,@NONE,0);
INSERT INTO `item_basic` VALUES (101,0,'dull_ore','dull_ore','x',@GENERAL_TYPE,12,0,@NONE,0);
"""


def recipe(rid, desynth, ingredients, result, name, tag):
    parts = [rid, desynth, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4096, 4238] + (ingredients + [0] * 8)[:8] + [result, result, result, result, 1, 1, 1, 1]
    escaped = name.replace("'", "\\'")
    return f"INSERT INTO `synth_recipes` VALUES ({','.join(str(p) for p in parts)},'{escaped}','{tag}');\n"


class Fake(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        os.makedirs(os.path.join(self.root, "data", "zones", "old_zone"))
        os.makedirs(os.path.join(self.root, "sql"))
        with open(os.path.join(self.root, "data", "zones", "old_zone", "mobs.yaml"), "w", encoding="utf-8") as f:
            f.write(ZONE)
        with open(os.path.join(self.root, "sql", "item_basic.sql"), "w", encoding="utf-8") as f:
            f.write(ITEMS)
        self.write_recipes(recipe(500, 0, [100, 200], 9000, "Shiny Ring", "WOTG"))

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def write_recipes(self, *lines):
        with open(os.path.join(self.root, "sql", "synth_recipes.sql"), "w", encoding="utf-8") as f:
            f.write("-- " + recipe(1, 0, [100], 9000, "Commented", "WOTG"))
            f.write("".join(lines))

    def build(self, rows):
        return gen.build(rows, root=self.root)

    def patch(self, files):
        return files[os.path.join(self.root, "modules", "custom", "data", "wotg_nms", "zones", "old_zone", "mobs.yaml")]

    def sql(self, files):
        return files[os.path.join(self.root, "modules", "custom", "sql", "wotg_nms_recipes.sql")]

    def test_patch_clears_content(self):
        files, problems = self.build([("old_zone", "Old_Nm", None)])
        self.assertEqual(problems, [])
        self.assertIn("\ntemplates:\n\n  Old_Nm:\n    content: null\n", self.patch(files))
        self.assertIn("FALSE", self.sql(files))  # no recipe asked for: the UPDATE matches nothing

    def test_recipe_matched_by_result_and_drop(self):
        files, problems = self.build([("old_zone", "Old_Nm", "Shiny Ring")])
        self.assertEqual(problems, [])
        text = self.sql(files)
        self.assertIn("SET `content_tag` = 'WOTG_NMS'", text)
        self.assertIn("`content_tag` = 'WOTG'", text)
        self.assertIn("(`Result` = 9000 AND 100 IN (`Ingredient1`", text)
        self.assertNotIn("500", text.split("UPDATE", 1)[1].split("--")[0])  # never the recipe ID

    def test_recipe_problems(self):
        self.write_recipes(recipe(500, 0, [100, 200], 9000, "Shiny Ring", "TOAU"),     # not WOTG
                           recipe(501, 1, [100], 9000, "Shiny Ring", "WOTG"),          # a desynthesis
                           recipe(502, 0, [101], 9000, "Shiny Ring", "WOTG"))          # without the drop
        _, problems = self.build([("old_zone", "Old_Nm", "Shiny Ring")])
        self.assertEqual(len(problems), 1)
        self.assertIn("no active WOTG recipe 'Shiny Ring'", problems[0])

    def test_apostrophe_in_recipe_name(self):
        self.write_recipes(recipe(500, 0, [100], 9000, "Smith's Ring", "WOTG"))
        files, problems = self.build([("old_zone", "Old_Nm", "Smith's Ring")])
        self.assertEqual(problems, [])
        self.assertEqual(self.sql(files).count("'"), 4)  # only the two tags: the comment drops the apostrophe

    def test_template_problems(self):
        _, problems = self.build([("old_zone", "Gone_Nm", None), ("old_zone", "Plain_Nm", None),
                                  ("old_zone", "Wotg_Mob", None), ("no_zone", "Old_Nm", None),
                                  ("old_zone_s", "Old_Nm", None), ("old_zone", "Old_Nm", None),
                                  ("old_zone", "Old_Nm", None)])
        text = "\n".join(problems)
        self.assertEqual(len(problems), 6, text)
        for part in ("Gone_Nm: no such template", "Plain_Nm: content is not set", "Wotg_Mob: not a notorious",
                     "no_zone/Old_Nm: data/zones/no_zone/mobs.yaml does not exist", "[S] zone", "listed twice"):
            self.assertIn(part, text)

    def test_sql_strings(self):
        self.assertEqual(gen._sql_values("1,'Smith\\'s',2,'It''s',''"), [1, "Smith's", 2, "It's", ""])

    def test_read_list(self):
        path = os.path.join(self.root, "list.txt")
        with open(path, "w", encoding="utf-8") as f:
            f.write("# comment\n\nold_zone\tOld_Nm\nold_zone\tOld_Nm\tShiny Ring\r\n")
        self.assertEqual(gen.read_list(path), [("old_zone", "Old_Nm", None), ("old_zone", "Old_Nm", "Shiny Ring")])
        with open(path, "w", encoding="utf-8") as f:
            f.write("old_zone Old_Nm\n")
        with self.assertRaises(ValueError):
            gen.read_list(path)


class Real(unittest.TestCase):
    def test_list_fits_the_data_and_files_are_current(self):
        rows = gen.read_list()
        self.assertEqual(len(rows), 111)
        self.assertEqual(sum(1 for r in rows if r[2]), 28)
        files, problems = gen.build(rows)
        self.assertEqual(problems, [])
        for path, text in files.items():
            with open(path, encoding="utf-8", newline="") as f:
                self.assertEqual(f.read(), text, f"{path} is out of date: run gen_wotg_nms_data.py")
        self.assertEqual(gen.stale_files(files), [])
        self.assertEqual(sum(text.count("\n    content: null") for path, text in files.items() if path.endswith(".yaml")), 111)
        self.assertEqual(files[gen.SQL_OUT].count("`Result` ="), 28)



if __name__ == "__main__":
    unittest.main()
