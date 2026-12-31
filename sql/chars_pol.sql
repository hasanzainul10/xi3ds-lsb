-- XI: Forever Offline, PS2 door.
-- The PlayOnline content id each character made through the PlayOnline lobby is on (src/world/lobby_api.h).
-- A content id holds one character of this world. A deleted character's row is removed, which frees its content id.

DROP TABLE IF EXISTS `chars_pol`;
CREATE TABLE IF NOT EXISTS `chars_pol` (
  `charid` int(10) unsigned NOT NULL,
  `content_id` int(10) unsigned NOT NULL,
  PRIMARY KEY (`charid`),
  UNIQUE KEY `content_id` (`content_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
