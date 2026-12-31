-- XI: Forever Offline, gear swaps for squads (2026-12-14): the named gear sets of a player and job.
-- Safe to import on every update: CREATE TABLE IF NOT EXISTS only, never DROP (these tables hold players' sets).
-- The map server makes the same tables at start when they are missing (modules/custom/cpp/squad_gearsets.h).

CREATE TABLE IF NOT EXISTS `squad_gear_set` (
  `charid` int(10) unsigned NOT NULL,
  `job`    tinyint(3) unsigned NOT NULL,
  `set_no` tinyint(3) unsigned NOT NULL,
  `name`   varchar(24) NOT NULL DEFAULT '',
  PRIMARY KEY (`charid`, `job`, `set_no`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- prio is always 0 for now; it is there so that several pieces per slot can come later without another table
CREATE TABLE IF NOT EXISTS `squad_gear_set_item` (
  `charid` int(10) unsigned NOT NULL,
  `job`    tinyint(3) unsigned NOT NULL,
  `set_no` tinyint(3) unsigned NOT NULL,
  `slot`   tinyint(3) unsigned NOT NULL,
  `prio`   tinyint(3) unsigned NOT NULL DEFAULT 0,
  `itemid` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`charid`, `job`, `set_no`, `slot`, `prio`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
