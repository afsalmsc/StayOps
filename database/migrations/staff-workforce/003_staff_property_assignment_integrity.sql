-- StayOps Migration 003: Staff and property assignment integrity
-- Target: MariaDB 11.4 / InnoDB
-- Prerequisites: schema v1, Migration 001 and Migration 002.
-- Take a backup and test on a staging copy first.
-- DDL statements implicitly commit in MariaDB; this migration is not atomic.

USE stayops;

-- PREFLIGHT: stop if staff/property assignments do not currently match tenants.
DROP PROCEDURE IF EXISTS assert_migration_003_preflight;

DELIMITER //
CREATE PROCEDURE assert_migration_003_preflight()
BEGIN
    DECLARE bad_rows BIGINT DEFAULT 0;

    SELECT COUNT(*) INTO bad_rows
    FROM staff_property_assignments spa
    LEFT JOIN staff s ON s.id = spa.staff_id
    LEFT JOIN properties p ON p.id = spa.property_id
    WHERE s.id IS NULL
       OR p.id IS NULL
       OR s.tenant_id <> p.tenant_id;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Migration 003 stopped: staff_property_assignments contains missing or cross-tenant relationships.';
    END IF;
END//
DELIMITER ;

CALL assert_migration_003_preflight();
DROP PROCEDURE assert_migration_003_preflight;

-- 1. Candidate key for tenant-aware staff relationships.
ALTER TABLE staff
    ADD UNIQUE KEY uq_staff_id_tenant (id, tenant_id);

-- 2. Add tenant_id to assignments and backfill from the staff record.
ALTER TABLE staff_property_assignments
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER staff_id;

UPDATE staff_property_assignments spa
JOIN staff s ON s.id = spa.staff_id
SET spa.tenant_id = s.tenant_id;

-- 3. Ensure every assignment's staff and property belong to the same tenant.
DROP PROCEDURE IF EXISTS assert_migration_003_assignment_integrity;

DELIMITER //
CREATE PROCEDURE assert_migration_003_assignment_integrity()
BEGIN
    DECLARE bad_rows BIGINT DEFAULT 0;

    SELECT COUNT(*) INTO bad_rows
    FROM staff_property_assignments spa
    LEFT JOIN staff s ON s.id = spa.staff_id
    LEFT JOIN properties p ON p.id = spa.property_id
    WHERE spa.tenant_id IS NULL
       OR s.id IS NULL
       OR p.id IS NULL
       OR s.tenant_id <> spa.tenant_id
       OR p.tenant_id <> spa.tenant_id;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Migration 003 stopped: staff/property tenant mismatch found. Resolve the affected rows before continuing.';
    END IF;
END//
DELIMITER ;

CALL assert_migration_003_assignment_integrity();
DROP PROCEDURE assert_migration_003_assignment_integrity;

-- 4. Make tenant_id mandatory and add supporting indexes.
ALTER TABLE staff_property_assignments
    MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
    ADD KEY idx_spa_staff_tenant (staff_id, tenant_id),
    ADD KEY idx_spa_property_tenant (property_id, tenant_id);

-- 5. Replace independent foreign keys with tenant-aware composite foreign keys.
-- These names are the default MariaDB names from the supplied schema v1.
ALTER TABLE staff_property_assignments
    DROP FOREIGN KEY staff_property_assignments_ibfk_1,
    DROP FOREIGN KEY staff_property_assignments_ibfk_2,
    ADD CONSTRAINT fk_spa_staff_tenant
        FOREIGN KEY (staff_id, tenant_id)
        REFERENCES staff (id, tenant_id),
    ADD CONSTRAINT fk_spa_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- 6. Verification: this query must return zero rows.
SELECT
    spa.id,
    spa.staff_id,
    spa.property_id,
    spa.tenant_id,
    s.tenant_id AS staff_tenant_id,
    p.tenant_id AS property_tenant_id
FROM staff_property_assignments spa
JOIN staff s ON s.id = spa.staff_id
JOIN properties p ON p.id = spa.property_id
WHERE spa.tenant_id <> s.tenant_id
   OR spa.tenant_id <> p.tenant_id;

-- 7. Confirm the two composite foreign keys.
SELECT
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME = 'staff_property_assignments'
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY CONSTRAINT_NAME, ORDINAL_POSITION;

-- Application-level requirements:
-- A. Check staff employment status and assignment status/date range at authorization time.
-- B. A staff member may be assigned to multiple properties only within their tenant.
-- C. Enforce assignment date rules (assigned_to is NULL or >= assigned_from).
-- D. Reassignment, suspension and removal must be audited; preserve assignment history.
-- E. Do not treat this assignment table as proof of login access; user membership and
--    RBAC/property permissions must also be checked.
