-- The triggers of sql/triggers.sql, synth_recipes.sql and
-- synergy_recipes.sql in SQLite's terms. make_sqlite.py runs this file.
-- SQLite cannot change NEW before an insert, so delivery_box_insert moves
-- the new row to its slot after it.

CREATE TRIGGER auction_house_buy
    BEFORE UPDATE ON auction_house
    FOR EACH ROW
    WHEN OLD.seller != 0 AND NEW.sale != 0
BEGIN
    INSERT INTO delivery_box VALUES (NEW.seller, NEW.seller_name, 1, 0, 0xFFFF, NEW.itemid, NEW.sale, NULL, 0, 'AH-Jeuno', 0, 0);
END;

CREATE TRIGGER auction_house_list
    BEFORE INSERT ON auction_house
    FOR EACH ROW
BEGIN
    INSERT OR IGNORE INTO auction_house_items (itemid) VALUES (NEW.itemid);
END;

CREATE TRIGGER delivery_box_insert
    AFTER INSERT ON delivery_box
    FOR EACH ROW
    WHEN NEW.box = 1
BEGIN
    UPDATE delivery_box
    SET slot = (
        SELECT CASE WHEN MAX(slot) IS NULL OR MAX(slot) < 8 THEN 8 ELSE MAX(slot) + 1 END
        FROM delivery_box
        WHERE box = NEW.box AND charid = NEW.charid AND rowid != NEW.rowid
    )
    WHERE rowid = NEW.rowid;
END;

CREATE TRIGGER account_delete
    BEFORE DELETE ON accounts
    FOR EACH ROW
BEGIN
    DELETE FROM accounts_banned WHERE accid = OLD.id;
    DELETE FROM chars WHERE accid = OLD.id;
END;

CREATE TRIGGER session_delete
    BEFORE DELETE ON accounts_sessions
    FOR EACH ROW
BEGIN
    UPDATE char_stats SET zoning = 0 WHERE charid = OLD.charid;
END;

CREATE TRIGGER char_delete
    BEFORE DELETE ON chars
    FOR EACH ROW
BEGIN
    DELETE FROM char_blacklist               WHERE charid_owner = OLD.charid;
    DELETE FROM char_chocobos                WHERE charid = OLD.charid;
    DELETE FROM char_effects                 WHERE charid = OLD.charid;
    DELETE FROM char_equip                   WHERE charid = OLD.charid;
    DELETE FROM char_equip_saved             WHERE charid = OLD.charid;
    DELETE FROM char_exp                     WHERE charid = OLD.charid;
    DELETE FROM char_fishing_contest_history WHERE charid = OLD.charid;
    DELETE FROM char_history                 WHERE charid = OLD.charid;
    DELETE FROM char_inventory               WHERE charid = OLD.charid;
    DELETE FROM char_jobs                    WHERE charid = OLD.charid;
    DELETE FROM char_job_points              WHERE charid = OLD.charid;
    DELETE FROM char_look                    WHERE charid = OLD.charid;
    DELETE FROM char_merit                   WHERE charid = OLD.charid;
    DELETE FROM char_monstrosity             WHERE charid = OLD.charid;
    DELETE FROM char_pet                     WHERE charid = OLD.charid;
    DELETE FROM char_points                  WHERE charid = OLD.charid;
    DELETE FROM char_profile                 WHERE charid = OLD.charid;
    DELETE FROM char_recast                  WHERE charid = OLD.charid;
    DELETE FROM char_skills                  WHERE charid = OLD.charid;
    DELETE FROM char_spells                  WHERE charid = OLD.charid;
    DELETE FROM char_stats                   WHERE charid = OLD.charid;
    DELETE FROM char_storage                 WHERE charid = OLD.charid;
    DELETE FROM char_style                   WHERE charid = OLD.charid;
    DELETE FROM char_unlocks                 WHERE charid = OLD.charid;
    DELETE FROM char_vars                    WHERE charid = OLD.charid;
    DELETE FROM auction_house                WHERE seller = OLD.charid;
    DELETE FROM delivery_box                 WHERE charid = OLD.charid;
    UPDATE account_ip_record SET charid = 0 WHERE charid = OLD.charid;
    UPDATE delivery_box      SET sent = 0   WHERE box = 2 AND received = 0 AND sent = 1 AND senderid = OLD.charid;
END;

CREATE TRIGGER char_insert
    BEFORE INSERT ON chars
    FOR EACH ROW
BEGIN
    INSERT INTO char_equip     (charid) VALUES (NEW.charid);
    INSERT INTO char_exp       (charid) VALUES (NEW.charid);
    INSERT INTO char_history   (charid) VALUES (NEW.charid);
    INSERT INTO char_inventory (charid) VALUES (NEW.charid);
    INSERT INTO char_jobs      (charid) VALUES (NEW.charid);
    INSERT INTO char_pet       (charid) VALUES (NEW.charid);
    INSERT INTO char_points    (charid) VALUES (NEW.charid);
    INSERT INTO char_profile   (charid) VALUES (NEW.charid);
    INSERT INTO char_storage   (charid) VALUES (NEW.charid);
    INSERT INTO char_unlocks   (charid) VALUES (NEW.charid);
END;

CREATE TRIGGER ensure_synth_ingredients_are_ordered
    BEFORE INSERT ON synth_recipes
    FOR EACH ROW
    WHEN NEW.Ingredient2 > 0 AND NEW.Ingredient1 > NEW.Ingredient2
BEGIN
    SELECT RAISE(ABORT, '[table:synth_recipes] - Ingredient1 is larger than Ingredient2');
END;

CREATE TRIGGER ensure_synergy_ingredients_are_ordered
    BEFORE INSERT ON synergy_recipes
    FOR EACH ROW
    WHEN NEW.ingredient2 > 0 AND NEW.ingredient1 > NEW.ingredient2
BEGIN
    SELECT RAISE(ABORT, '[table:synergy_recipes] - ingredient1 is larger than ingredient2');
END;
