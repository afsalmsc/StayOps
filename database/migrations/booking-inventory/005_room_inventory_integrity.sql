-- StayOps Migration 005: Room and inventory integrity
-- Target: MariaDB 11.4 / InnoDB
-- Prerequisites: schema v1 and Migrations 001-004.
-- Take a database backup before execution. MariaDB DDL implicitly commits;
-- execute and verify each statement group carefully.
--
-- Scope:
--   * room_categories must belong to their declared property and tenant.
--   * rooms must belong to the same property/tenant as their category.
--   * inventory_adjustments must reference a category in the same property.
--   * room_blocks must reference a property in the declared tenant, and any
--     room/category references must belong to that same property.
--
-- This migration intentionally retains existing single-column foreign keys.
-- The new composite foreign keys add scope integrity; the old constraints
-- are redundant but do not weaken the composite constraints.

USE stayops;

-- PREFLIGHT: detect existing cross-property / cross-tenant relationships.
DROP PROCEDURE IF EXISTS assert_migration_005_preflight;

DELIMITER //
CREATE PROCEDURE assert_migration_005_preflight()
BEGIN
    DECLARE bad_rows BIGINT DEFAULT 0;

    SELECT COUNT(*) INTO bad_rows
    FROM room_categories rc
    LEFT JOIN properties p
      ON p.id = rc.property_id
     AND p.tenant_id = rc.tenant_id
    WHERE p.id IS NULL;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 005 stopped: room_categories contains a property/tenant mismatch.';
    END IF;

    SELECT COUNT(*) INTO bad_rows
    FROM rooms r
    LEFT JOIN properties p
      ON p.id = r.property_id
     AND p.tenant_id = r.tenant_id
    LEFT JOIN room_categories rc
      ON rc.id = r.room_category_id
     AND rc.property_id = r.property_id
     AND rc.tenant_id = r.tenant_id
    WHERE p.id IS NULL OR rc.id IS NULL;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 005 stopped: rooms contains a property/tenant/category mismatch.';
    END IF;

    SELECT COUNT(*) INTO bad_rows
    FROM inventory_adjustments ia
    LEFT JOIN room_categories rc
      ON rc.id = ia.room_category_id
     AND rc.property_id = ia.property_id
    WHERE rc.id IS NULL;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 005 stopped: inventory_adjustments references a category from another property.';
    END IF;

    SELECT COUNT(*) INTO bad_rows
    FROM room_blocks rb
    LEFT JOIN properties p
      ON p.id = rb.property_id
     AND p.tenant_id = rb.tenant_id
    LEFT JOIN rooms r
      ON r.id = rb.room_id
     AND r.property_id = rb.property_id
     AND r.tenant_id = rb.tenant_id
    LEFT JOIN room_categories rc
      ON rc.id = rb.room_category_id
     AND rc.property_id = rb.property_id
     AND rc.tenant_id = rb.tenant_id
    WHERE p.id IS NULL
       OR (rb.room_id IS NOT NULL AND r.id IS NULL)
       OR (rb.room_category_id IS NOT NULL AND rc.id IS NULL);

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 005 stopped: room_blocks contains a property/tenant/room/category mismatch.';
    END IF;
END//
DELIMITER ;

CALL assert_migration_005_preflight();
DROP PROCEDURE assert_migration_005_preflight;

-- 1. Add candidate keys required by the composite foreign keys.
ALTER TABLE room_categories
    ADD UNIQUE KEY uq_room_categories_id_property_tenant (id, property_id, tenant_id),
    ADD UNIQUE KEY uq_room_categories_id_property (id, property_id);

ALTER TABLE rooms
    ADD UNIQUE KEY uq_rooms_id_property_tenant (id, property_id, tenant_id),
    ADD UNIQUE KEY uq_rooms_id_property (id, property_id);

-- 2. Add supporting indexes to child tables.
ALTER TABLE rooms
    ADD KEY idx_rooms_category_property_tenant (room_category_id, property_id, tenant_id);

ALTER TABLE inventory_adjustments
    ADD KEY idx_inventory_adjustments_category_property (room_category_id, property_id);

ALTER TABLE room_blocks
    ADD KEY idx_room_blocks_room_property_tenant (room_id, property_id, tenant_id),
    ADD KEY idx_room_blocks_category_property_tenant (room_category_id, property_id, tenant_id);

-- 3. Enforce tenant/property ownership for room categories and rooms.
ALTER TABLE room_categories
    ADD CONSTRAINT fk_room_categories_property_tenant
      FOREIGN KEY (property_id, tenant_id)
      REFERENCES properties (id, tenant_id);

ALTER TABLE rooms
    ADD CONSTRAINT fk_rooms_property_tenant
      FOREIGN KEY (property_id, tenant_id)
      REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_rooms_category_property_tenant
      FOREIGN KEY (room_category_id, property_id, tenant_id)
      REFERENCES room_categories (id, property_id, tenant_id);

-- 4. Enforce same-property category references for inventory adjustments.
ALTER TABLE inventory_adjustments
    ADD CONSTRAINT fk_inventory_adjustments_category_property
      FOREIGN KEY (room_category_id, property_id)
      REFERENCES room_categories (id, property_id);

-- 5. Enforce room-block tenant/property and optional room/category scope.
ALTER TABLE room_blocks
    ADD CONSTRAINT fk_room_blocks_property_tenant
      FOREIGN KEY (property_id, tenant_id)
      REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_room_blocks_room_property_tenant
      FOREIGN KEY (room_id, property_id, tenant_id)
      REFERENCES rooms (id, property_id, tenant_id),
    ADD CONSTRAINT fk_room_blocks_category_property_tenant
      FOREIGN KEY (room_category_id, property_id, tenant_id)
      REFERENCES room_categories (id, property_id, tenant_id);

-- 6. Data-integrity verification: each query below must return zero rows.
SELECT rc.id, rc.property_id, rc.tenant_id
FROM room_categories rc
LEFT JOIN properties p
  ON p.id = rc.property_id AND p.tenant_id = rc.tenant_id
WHERE p.id IS NULL;

SELECT r.id, r.property_id, r.tenant_id, r.room_category_id
FROM rooms r
LEFT JOIN room_categories rc
  ON rc.id = r.room_category_id
 AND rc.property_id = r.property_id
 AND rc.tenant_id = r.tenant_id
WHERE rc.id IS NULL;

SELECT ia.id, ia.property_id, ia.room_category_id
FROM inventory_adjustments ia
LEFT JOIN room_categories rc
  ON rc.id = ia.room_category_id AND rc.property_id = ia.property_id
WHERE rc.id IS NULL;

SELECT rb.id, rb.property_id, rb.tenant_id, rb.room_id, rb.room_category_id
FROM room_blocks rb
LEFT JOIN properties p
  ON p.id = rb.property_id AND p.tenant_id = rb.tenant_id
LEFT JOIN rooms r
  ON r.id = rb.room_id
 AND r.property_id = rb.property_id
 AND r.tenant_id = rb.tenant_id
LEFT JOIN room_categories rc
  ON rc.id = rb.room_category_id
 AND rc.property_id = rb.property_id
 AND rc.tenant_id = rb.tenant_id
WHERE p.id IS NULL
   OR (rb.room_id IS NOT NULL AND r.id IS NULL)
   OR (rb.room_category_id IS NOT NULL AND rc.id IS NULL);

-- 7. Confirm the composite foreign keys. If DATABASE() is unavailable in the
-- current phpMyAdmin context, replace DATABASE() with 'stayops'.
SELECT
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME IN ('room_categories', 'rooms', 'inventory_adjustments', 'room_blocks')
  AND REFERENCED_TABLE_NAME IS NOT NULL
  AND CONSTRAINT_NAME IN (
      'fk_room_categories_property_tenant',
      'fk_rooms_property_tenant',
      'fk_rooms_category_property_tenant',
      'fk_inventory_adjustments_category_property',
      'fk_room_blocks_property_tenant',
      'fk_room_blocks_room_property_tenant',
      'fk_room_blocks_category_property_tenant'
  )
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;

-- APPLICATION-LEVEL REQUIREMENTS:
-- A. Validate that room categories and rooms are active and not soft-deleted
--    before allowing new bookings or inventory allocation.
-- B. Prevent overlapping ACTIVE room_blocks for the same physical room using
--    transactional locking; a foreign key cannot enforce time-range overlap.
-- C. For category-level blocks, validate quantity against sellable inventory.
-- D. Validate start_at < end_at and require a valid target (room or category)
--    according to the product's room-block rules.
-- E. Inventory adjustments must be transactional, audited, and idempotent;
--    prevent sellable inventory from becoming negative.
-- F. Room operational_status is operational state, not booking availability.
--    Availability must also account for stays, reservations, blocks, and
--    inventory adjustments.
