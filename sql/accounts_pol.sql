-- XI: Forever Offline, PS2 door.
-- PlayOnline accounts that reach this world through the PlayOnline lobby (src/world/lobby_api.h), and the account
-- of this world each one is. The lobby names a PlayOnline account by its numeric POL ID. The account is made the
-- first time the PlayOnline account makes a character; nobody can sign in to it through xi_connect.

DROP TABLE IF EXISTS `accounts_pol`;
CREATE TABLE IF NOT EXISTS `accounts_pol` (
  `pol_id` bigint(20) unsigned NOT NULL,
  `accid` int(10) unsigned NOT NULL,
  `created` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`pol_id`),
  UNIQUE KEY `accid` (`accid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
