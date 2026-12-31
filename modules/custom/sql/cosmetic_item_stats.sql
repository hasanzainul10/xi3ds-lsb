-- XI: Forever Offline (2026-12-17, Josh: "the latent effect on Poroggo Coat +1 does not work"; Hurami: "fix it so it
-- works and make sure all the other items like that do as well"). The cosmetic pieces the game hands out (golden
-- caskets, hardcore milestones: casket_loot_custom.lua `cosmetics`) came with no stats in the item data, although the
-- game's own item text promises some. Read from the client's item files (December 2026) and compared with item_mods /
-- item_latents: every piece whose text has a number the server did not have gets it here.
-- Runs at every database update; nothing changes once done.

-- 1. DEF (mod 1) for the 110 pieces whose text says DEF and that had none
INSERT INTO `item_mods` (`itemId`, `modId`, `value`) VALUES
    (23737, 1, 1),
    (23753, 1, 1),
    (23790, 1, 1),
    (23802, 1, 1),
    (23806, 1, 1),
    (23810, 1, 1),
    (23812, 1, 1),
    (23813, 1, 1),
    (23814, 1, 1),
    (23815, 1, 1),
    (23816, 1, 1),
    (23817, 1, 1),
    (23818, 1, 1),
    (23819, 1, 1),
    (23820, 1, 1),
    (23821, 1, 1),
    (23822, 1, 1),
    (23823, 1, 1),
    (23824, 1, 1),
    (23825, 1, 1),
    (23826, 1, 1),
    (23827, 1, 1),
    (23828, 1, 1),
    (23829, 1, 1),
    (23830, 1, 1),
    (23831, 1, 1),
    (23832, 1, 1),
    (23833, 1, 1),
    (23834, 1, 1),
    (23835, 1, 1),
    (23836, 1, 1),
    (23862, 1, 1),
    (23863, 1, 1),
    (23864, 1, 1),
    (23865, 1, 1),
    (23866, 1, 1),
    (24273, 1, 1),
    (25604, 1, 1),
    (25608, 1, 1),
    (25632, 1, 1),
    (25638, 1, 1),
    (25639, 1, 1),
    (25645, 1, 1),
    (25648, 1, 1),
    (25649, 1, 1),
    (25650, 1, 1),
    (25657, 1, 1),
    (25670, 1, 1),
    (25672, 1, 1),
    (25711, 1, 1),
    (25713, 1, 1),
    (25715, 1, 1),
    (25734, 1, 1),
    (25735, 1, 1),
    (25736, 1, 1),
    (25737, 1, 1),
    (25738, 1, 1),
    (25739, 1, 1),
    (25740, 1, 1),
    (25741, 1, 1),
    (25742, 1, 1),
    (25743, 1, 1),
    (25744, 1, 1),
    (25756, 1, 1),
    (25851, 1, 1),
    (25864, 1, 1),
    (26516, 1, 1),
    (26518, 1, 1),
    (26519, 1, 1),
    (26522, 1, 1),
    (26545, 1, 1),
    (26546, 1, 1),
    (26693, 1, 1),
    (26694, 1, 2),
    (26703, 1, 1),
    (26705, 1, 1),
    (26707, 1, 1),
    (26717, 1, 1),
    (26728, 1, 2),
    (26729, 1, 1),
    (26730, 1, 1),
    (26738, 1, 1),
    (26788, 1, 1),
    (26789, 1, 1),
    (26798, 1, 1),
    (26889, 1, 1),
    (26946, 1, 1),
    (26954, 1, 1),
    (26956, 1, 1),
    (26957, 1, 2),
    (26964, 1, 1),
    (27110, 1, 1),
    (27281, 1, 1),
    (27325, 1, 1),
    (27455, 1, 1),
    (27714, 1, 1),
    (27715, 1, 1),
    (27716, 1, 1),
    (27717, 1, 1),
    (27757, 1, 1),
    (27854, 1, 1),
    (27866, 1, 1),
    (27867, 1, 1),
    (27872, 1, 1),
    (27873, 1, 1),
    (27899, 1, 1),
    (27902, 1, 1),
    (27923, 1, 1),
    (28063, 1, 1),
    (28185, 1, 1)
ON DUPLICATE KEY UPDATE `value` = VALUES(`value`);

-- 2. Stats in plain words
INSERT INTO `item_mods` (`itemId`, `modId`, `value`) VALUES
    (26889, 14, 1),     -- Heart Apron: CHR+1
    (25608, 127, 1),    -- Tlahtlamah Glasses: Fishing skill +1
    (23806, 511, 15),   -- Vaquero Hat: Mount duration +15 (CHOCOBO_RIDING_TIME, minutes)
    (21923, 135, 2),    -- Debahocho: Cooking skill +2
    (21924, 135, 3)     -- Debahocho +1: Cooking skill +3
ON DUPLICATE KEY UPDATE `value` = VALUES(`value`);

-- 3. Poroggo Coat +1: Rainy weather: "Regen"+1 "Refresh"+1 Movement speed +12%
--    (latent 52 = the weather's element, 6 = water: rain and squalls, as the other water-weather pieces)
DELETE FROM `item_latents` WHERE `itemId` = 26957 AND `latentId` = 52;
INSERT INTO `item_latents` (`itemId`, `modId`, `value`, `latentId`, `latentParam`) VALUES
    (26957, 370, 1, 52, 6),   -- REGEN: 1
    (26957, 369, 1, 52, 6),   -- REFRESH: 1
    (26957, 76, 12, 52, 6);   -- MOVE_SPEED_GEAR_BONUS: 12

-- Not here (the text needs more than a number): Pyracmon Cap and the Horror Heads (full or new moon + day of the week
-- + time of day, three conditions at once), Kachina Gloves (rods break less), Councilor's Garb (in Adoulin only),
-- Jubilee Shirt (Monster Rearing).
