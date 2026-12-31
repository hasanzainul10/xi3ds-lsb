-- Keep any existing clear records across repeated imports and upgrades.
INSERT IGNORE INTO `bcnm_records` (`bcnmId`, `zoneId`, `name`, `fastestName`, `fastestPartySize`, `fastestTime`) VALUES
    (2811, 65, 'mamook_incursion', 'nobody', 0, 1800),
    (2812, 62, 'halvung_invasion', 'nobody', 0, 1800),
    (2813, 54, 'lamia_reprisal', 'nobody', 0, 1800);
