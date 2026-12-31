-- XI: Forever Offline: Pankration experience rings (2026-12-12, Hurami's choice: four rings of Pankration's own in place
-- of the experience bands Zandjarl sold, with reasonable rates, two held at a time, a little dearer, recharged for half
-- the price). Our own items 23887-23890, sold and recharged by Zandjarl (lua/pankration_exp_rings.lua, which also has
-- their item scripts and the bonuses). Each is a usable ring like the Empress Band: level 1, every job, flags
-- NoAuction, CanEquip, NoSale, NoDelivery, Ex, Rare (63552); item_usable as the bands' (5 seconds to use, the
-- enchantment animation), with our charges and the wait between uses in seconds. The game files (name, description,
-- icon, charges, wait) are made by FFXISOLO\pankration_exp_rings.py.

REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23887,0,'brawlers_ring','brawlers_ring','Brawler''s Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23887,'brawlers_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_usable` (`itemid`,`name`,`validTargets`,`activation`,`animation`,`animationTime`,`maxCharges`,`useDelay`,`reuseDelay`,`aoe`) VALUES (23887,'brawlers_ring',1,1,76,0,10,5,900,0);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23888,0,'gladiators_ring','gladiators_ring','Gladiator''s Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23888,'gladiators_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_usable` (`itemid`,`name`,`validTargets`,`activation`,`animation`,`animationTime`,`maxCharges`,`useDelay`,`reuseDelay`,`aoe`) VALUES (23888,'gladiators_ring',1,1,76,0,5,5,3600,0);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23889,0,'champions_ring','champions_ring','Champion''s Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23889,'champions_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_usable` (`itemid`,`name`,`validTargets`,`activation`,`animation`,`animationTime`,`maxCharges`,`useDelay`,`reuseDelay`,`aoe`) VALUES (23889,'champions_ring',1,1,76,0,3,5,28800,0);
REPLACE INTO `item_basic` (`itemid`,`subid`,`name`,`sortname`,`name_jp`,`type`,`stackSize`,`flags`,`aH`,`BaseSell`) VALUES (23890,0,'pankrators_ring','pankrators_ring','Pankrator''s Ring',6,1,63552,0,0);
REPLACE INTO `item_equipment` (`itemId`,`name`,`level`,`ilevel`,`jobs`,`MId`,`shieldSize`,`scriptType`,`slot`,`rslot`,`rslotlook`,`su_level`) VALUES (23890,'pankrators_ring',1,0,4194303,0,0,0,24576,0,0,0);
REPLACE INTO `item_usable` (`itemid`,`name`,`validTargets`,`activation`,`animation`,`animationTime`,`maxCharges`,`useDelay`,`reuseDelay`,`aoe`) VALUES (23890,'pankrators_ring',1,1,76,0,2,5,57600,0);
