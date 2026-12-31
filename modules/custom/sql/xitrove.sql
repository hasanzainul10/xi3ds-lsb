-- -------------------------------------------------------------------------------------------------------------------
-- XITrove (XI: Forever Offline): account-wide item storage. Server side: modules/custom/cpp/xitrove.cpp.
--
-- Safe to import on every update: CREATE TABLE IF NOT EXISTS only, never DROP (these tables hold players' items).
-- Every table is InnoDB: a transfer changes char_inventory, char_vars and these tables in ONE SQL transaction.
--
-- Column names: cleanup_characters.py deletes rows of deleted characters from every table with a column named
-- `charid` or `char_id`. Only warehouse_char (the restore fence, which is meaningless for a deleted character) uses
-- `charid`. Stored items (from_charid) and the request/audit log (actor_charid) must survive that cleanup.
-- -------------------------------------------------------------------------------------------------------------------

-- One row per account that has used XITrove. The row is also the lock that serialises the account's transfers.
CREATE TABLE IF NOT EXISTS `warehouse_account` (
  `accid`         int(10) unsigned     NOT NULL,
  `owner_login`   varchar(16)          NOT NULL,                      -- accounts.login when the row was made
  `owner_created` datetime             NOT NULL,                      -- accounts.timecreate when the row was made
  `capacity`      smallint(5) unsigned NOT NULL DEFAULT 0,            -- 0 = the server default (main.XITROVE_CAPACITY)
  `rank_reached`  tinyint(3) unsigned  NOT NULL DEFAULT 0,            -- the highest nation rank the account reached (sizes by rank)
  `rev`           bigint(20) unsigned  NOT NULL DEFAULT 0,            -- +1 on every transfer
  `lock_state`    varchar(16)          NOT NULL DEFAULT '',           -- '' = usable; otherwise transfers are refused
  `lock_detail`   varchar(255)         NOT NULL DEFAULT '',
  `locked_at`     datetime                      DEFAULT NULL,
  `created_at`    datetime             NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`accid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- One row = one stored stack = one slot. The item instance is exactly what char_inventory keeps (bazaar price excluded).
CREATE TABLE IF NOT EXISTS `warehouse_item` (
  `id`          int(10) unsigned     NOT NULL AUTO_INCREMENT,
  `accid`       int(10) unsigned     NOT NULL,
  `owner`       varchar(24)          NOT NULL DEFAULT '',             -- '' = the account's trove; '<charid>:<created>' = a hardcore character's own
  `itemid`      smallint(5) unsigned NOT NULL,
  `quantity`    int(10) unsigned     NOT NULL,
  `signature`   varchar(20)          NOT NULL DEFAULT '',
  `extra`       blob(24)                      DEFAULT NULL,           -- same 24 bytes as char_inventory.extra
  `from_charid` int(10) unsigned     NOT NULL DEFAULT 0,              -- who deposited it (not `charid`, see above)
  `stored_at`   datetime             NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `accid_id` (`accid`, `id`),
  KEY `accid_owner_id` (`accid`, `owner`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- (2026-12-04) hardcore characters' own troves: a table from before gets the column (the map server also adds it at start)
ALTER TABLE `warehouse_item` ADD COLUMN IF NOT EXISTS `owner` varchar(24) NOT NULL DEFAULT '' AFTER `accid`;
ALTER TABLE `warehouse_item` ADD INDEX IF NOT EXISTS `accid_owner_id` (`accid`, `owner`, `id`);

-- Restore fence: the generation of each character that has transferred. The same number is kept in the character's
-- own char_vars row '[WH]gen' (which travels with every character backup, carry file and passport). Both change in
-- the transfer's transaction, so a character restored to an older snapshot no longer matches.
-- M3: `gen` is a random token (1..2,000,000,000), not a counter. Each transfer draws a new one, never the value it
-- replaces. Two troves (two PCs, a copied world) therefore do not reach the same value by making the same number of
-- transfers. Its size says nothing about time: the order of transfers is warehouse_log.id.
-- char_created = chars.timecreated of the character the row belongs to. Character ids are handed out as MAX + 1, so a
-- deleted character's id can return with a new character: a row whose char_created differs is an earlier character's
-- and is ignored, like a deleted one (restores, carry files and passports all keep timecreated).
CREATE TABLE IF NOT EXISTS `warehouse_char` (
  `accid`        int(10) unsigned NOT NULL,
  `charid`       int(10) unsigned NOT NULL,
  `char_created` datetime         NOT NULL,
  `gen`          int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`accid`, `charid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- Every completed transfer: the exactly-once record of a request id, the commit witness (written in the transfer's own
-- transaction) and the audit trail (the full item instance). Never purged automatically.
-- A cancelled request id is a row too (op 'void', no item): the unique key then keeps that id from ever being carried
-- out. Because a cancellation must hold for good, rows of this table must not be deleted while the trove is in use.
CREATE TABLE IF NOT EXISTS `warehouse_log` (
  `id`           bigint(20) unsigned  NOT NULL AUTO_INCREMENT,
  `accid`        int(10) unsigned     NOT NULL,
  `actor_charid` int(10) unsigned     NOT NULL,                       -- not `charid`, see above
  `reqid`        varchar(32)          NOT NULL,
  `op`           varchar(8)           NOT NULL,                       -- 'put', 'take', 'merge' or 'void' (a cancelled id)
  `params`       varchar(160)         NOT NULL,                       -- the request, compared when an id comes again
  `result`       varchar(160)         NOT NULL,                       -- the answer, replayed when an id comes again
  `item_row`     int(10) unsigned     NOT NULL,                       -- warehouse_item.id
  `inv_slot`     tinyint(3) unsigned  NOT NULL,
  `itemid`       smallint(5) unsigned NOT NULL,
  `quantity`     int(10) unsigned     NOT NULL,
  `signature`    varchar(20)          NOT NULL DEFAULT '',
  `extra`        blob(24)                      DEFAULT NULL,
  `gen`          int(10) unsigned     NOT NULL,                       -- the actor's generation token after the transfer (0: void)
  `rev`          bigint(20) unsigned  NOT NULL,                       -- the account's revision after the transfer
  `created_at`   datetime             NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `request` (`accid`, `reqid`),
  KEY `actor` (`actor_charid`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- M3: the audit trail of what an operator did to a trove with the launcher's offline tool (launcher_trove.py: inspect,
-- verified unlock, whole-world restore). Written only by that tool, never by the map server; rows are only added.
-- It lives in the database so that it travels with every backup and restore of the world it describes.
CREATE TABLE IF NOT EXISTS `warehouse_admin` (
  `id`           bigint(20) unsigned NOT NULL AUTO_INCREMENT,
  `at`           datetime            NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `accid`        int(10) unsigned    NOT NULL DEFAULT 0,              -- 0 = the whole world (a restore)
  `action`       varchar(32)         NOT NULL,                        -- 'unlock', 'restore', ...
  `detail`       text                NOT NULL,
  `state_before` text                         DEFAULT NULL,
  `state_after`  text                         DEFAULT NULL,
  `operator`     varchar(64)         NOT NULL DEFAULT '',
  PRIMARY KEY (`id`),
  KEY `accid_id` (`accid`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- Merge Stacks: what a merge did to each stored stack it changed (the server joins the plain partial stacks of an
-- account so that they take fewer slots; warehouse_log has one row per merge, op 'merge'). One row per changed stack,
-- written in the merge's own transaction, before its warehouse_log row; found by (accid, reqid). Rows are only added.
-- qty_after 0 = that stack was removed (its quantity went into the stacks of the same item that stayed).
-- from_charid_before / stored_at_before: who had stored the stack and when - a removed stack has no other record.
-- (`from_charid_before` is not named `charid`, see the note at the top: these rows must survive a character's deletion.)
CREATE TABLE IF NOT EXISTS `warehouse_merge` (
  `accid`              int(10) unsigned     NOT NULL,
  `reqid`              varchar(32)          NOT NULL,                 -- warehouse_log.reqid of the merge
  `item_row`           int(10) unsigned     NOT NULL,                 -- warehouse_item.id
  `itemid`             smallint(5) unsigned NOT NULL,
  `qty_before`         int(10) unsigned     NOT NULL,
  `qty_after`          int(10) unsigned     NOT NULL,
  `from_charid_before` int(10) unsigned     NOT NULL DEFAULT 0,
  `stored_at_before`   datetime             NOT NULL,
  PRIMARY KEY (`accid`, `reqid`, `item_row`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- Squad bags (2026-12-03): one row = one stack in the bag of ONE squad mate. The same item columns as warehouse_item,
-- plus whose mate it is. The trove's own rows stay in warehouse_item; a stack is in exactly one of the two tables.
-- Every change is written to warehouse_log in the same transaction (op 'bput', 'btake', 'bmove', 'use', 'badd').
-- `owner_charid` is not named `charid` (see the note at the top): what a mate carries must not vanish in a clean-up.
CREATE TABLE IF NOT EXISTS `warehouse_squad_item` (
  `id`           int(10) unsigned     NOT NULL AUTO_INCREMENT,
  `accid`        int(10) unsigned     NOT NULL,
  `owner_charid` int(10) unsigned     NOT NULL,                      -- the character the mate belongs to
  `mate_id`      int(10) unsigned     NOT NULL,                      -- squad_mate.id
  `itemid`       smallint(5) unsigned NOT NULL,
  `quantity`     int(10) unsigned     NOT NULL,
  `signature`    varchar(20)          NOT NULL DEFAULT '',
  `extra`        blob(24)                      DEFAULT NULL,
  `from_charid`  int(10) unsigned     NOT NULL DEFAULT 0,
  `stored_at`    datetime             NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `bag` (`accid`, `mate_id`, `id`),
  KEY `mate` (`mate_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- Craft storage (2026-12-18): the crafting materials and crystals of an account, as one number per item instead of
-- stacks, with no limit. Only plain items are kept here (not signed, no data of their own), so nothing but the quantity
-- is worth a column. Shown as the Craft tab of the Trove window. Every change is written to warehouse_log in the same
-- transaction (op 'bput', 'btake', 'bmove', 'badd', with "bag=craft" in params). The server also makes this table itself
-- when a world from before it is used.
CREATE TABLE IF NOT EXISTS `warehouse_craft` (
  `accid`     int(10) unsigned     NOT NULL,
  `owner`     varchar(24)          NOT NULL DEFAULT '',              -- as warehouse_item.owner
  `itemid`    smallint(5) unsigned NOT NULL,
  `quantity`  int(10) unsigned     NOT NULL,
  `stored_at` datetime             NOT NULL DEFAULT CURRENT_TIMESTAMP, -- when this material was first stored
  PRIMARY KEY (`accid`, `owner`, `itemid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
