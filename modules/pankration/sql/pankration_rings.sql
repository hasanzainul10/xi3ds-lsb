-- XI: Forever Offline: Pankration skill rings (2026-12-12, the build plan's phase 4, Hurami's choice: "expensive rings
-- that speed up skill-ups, one each for the 8 crafts, fishing, magic and weapons"). Our own items 23876-23886, sold by
-- Zandjarl (lua/pankration_rings.lua). Each gives +50% skill-up chance in its area while worn:
--   crafts: WOODWORKING_SKILLUP_RATE..COOKING_SKILLUP_RATE (mods 1223-1230, src/map/utils/synthutils.cpp)
--   fishing: FISHING_SKILLUP_RATE (1231, src/map/utils/fishingutils.cpp)
--   magic: MAGIC_SKILLUP_RATE (65), combat (weapons, archery, guard, evasion, shield, parry): COMBAT_SKILLUP_RATE (64)
-- Ring, level 1, every job, like the guild craft rings. Flags as theirs: NoAuction, CanEquip, NoSale, NoDelivery, Ex,
-- Rare (63552). The game files (name, description, icon) are made by FFXISOLO\pankration_rings.py.

REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23876,0,'woodworking_pit_ring','woodworking_pit_ring','Woodworking Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23876,'woodworking_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23876,1223,50);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23877,0,'smithing_pit_ring','smithing_pit_ring','Smithing Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23877,'smithing_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23877,1224,50);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23878,0,'goldsmithing_pit_ring','goldsmithing_pit_ring','Goldsmithing Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23878,'goldsmithing_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23878,1225,50);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23879,0,'clothcraft_pit_ring','clothcraft_pit_ring','Clothcraft Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23879,'clothcraft_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23879,1226,50);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23880,0,'leathercraft_pit_ring','leathercraft_pit_ring','Leathercraft Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23880,'leathercraft_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23880,1227,50);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23881,0,'bonecraft_pit_ring','bonecraft_pit_ring','Bonecraft Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23881,'bonecraft_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23881,1228,50);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23882,0,'alchemy_pit_ring','alchemy_pit_ring','Alchemy Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23882,'alchemy_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23882,1229,50);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23883,0,'cooking_pit_ring','cooking_pit_ring','Cooking Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23883,'cooking_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23883,1230,50);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23884,0,'fishing_pit_ring','fishing_pit_ring','Fishing Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23884,'fishing_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23884,1231,50);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23885,0,'magic_pit_ring','magic_pit_ring','Magic Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23885,'magic_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23885,65,50);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23886,0,'combat_pit_ring','combat_pit_ring','Combat Pit Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23886,'combat_pit_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_mods` (`itemId`,`modId`,`value`) VALUES (23886,64,50);
