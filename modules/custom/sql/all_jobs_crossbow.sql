-- XI: Forever Offline (2026-12-09, Hurami): every job can wear the level-1 crossbow and bolts, so anyone can shoot to
-- pull. Light Crossbow (17216) was WAR/DRK/RNG, Bronze Bolt (17339) WAR/DRK/RNG, Rusty Bolt (17335) RNG only. The plain
-- Crossbow Bolt (17336): every job in the game's own data, but Phoenix's era list (phoenix/sql/pxi_item_equipment.sql)
-- puts it back to WAR DRK RNG, so a level 10 Red Mage could not wear it (JazzyJ, 2026-12-14); set here too, after Phoenix.
-- Higher crossbows and bolts keep their jobs.
-- 4194303 = all 22 jobs (the Crossbow Bolt's own value). Runs at every database update; nothing changes once done.
UPDATE `item_equipment` SET `jobs` = 4194303 WHERE `itemId` IN (17216, 17335, 17336, 17339);
