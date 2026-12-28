-- StayOps Migration 004: Attendance and shift integrity
-- Target: MariaDB 11.4 / InnoDB
-- Prerequisites: schema v1, Migration 001, Migration 002 and Migration 003.
-- Take a backup and test on a staging copy first.
-- DDL statements implicitly commit in MariaDB; this migration is not atomic.

USE stayops;

-- PREFLIGHT: attendance staff must have an assignment to the recorded property;
-- any selected shift must belong to that same property.
DROP PROCEDURE IF EXISTS assert_migration_004_preflight;

DELIMITER //
CREATE PROCEDURE assert_migration_004_preflight()
BEGIN
    DECLARE bad_rows BIGINT DEFAULT 0;

    SELECT COUNT(*) INTO bad_rows
    FROM attendance_records ar
    LEFT JOIN staff_property_assignments spa
        ON spa.staff_id = ar.staff_id
       AND spa.property_id = ar.property_id
    LEFT JOIN shifts sh
        ON sh.id = ar.shift_id
       AND sh.property_id = ar.property_id
    WHERE spa.id IS NULL
       OR (ar.shift_id IS NOT NULL AND sh.id IS NULL);

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Migration 004 stopped: attendance contains staff without a matching property assignment or a shift from another property.';
    END IF;
END//
DELIMITER ;

CALL assert_migration_004_preflight();
DROP PROCEDURE assert_migration_004_preflight;

-- 1. Candidate key for shift/property relationship.
ALTER TABLE shifts
    ADD UNIQUE KEY uq_shifts_id_property (id, property_id);

-- 2. Add supporting indexes for attendance composite relationships.
ALTER TABLE attendance_records
    ADD KEY idx_attendance_staff_property (staff_id, property_id),
    ADD KEY idx_attendance_shift_property (shift_id, property_id);

-- 3. Replace independent foreign keys with property-aware composite foreign keys.
-- This ensures attendance staff has an assignment to the recorded property,
-- and a selected shift belongs to that property.
ALTER TABLE attendance_records
    DROP FOREIGN KEY attendance_records_ibfk_1,
    DROP FOREIGN KEY attendance_records_ibfk_2,
    DROP FOREIGN KEY attendance_records_ibfk_3,
    ADD CONSTRAINT fk_attendance_staff_property
        FOREIGN KEY (staff_id, property_id)
        REFERENCES staff_property_assignments (staff_id, property_id),
    ADD CONSTRAINT fk_attendance_shift_property
        FOREIGN KEY (shift_id, property_id)
        REFERENCES shifts (id, property_id);

-- 4. Verification: this query must return zero rows.
SELECT
    ar.id,
    ar.staff_id,
    ar.property_id,
    ar.shift_id
FROM attendance_records ar
LEFT JOIN staff_property_assignments spa
    ON spa.staff_id = ar.staff_id
   AND spa.property_id = ar.property_id
LEFT JOIN shifts sh
    ON sh.id = ar.shift_id
   AND sh.property_id = ar.property_id
WHERE spa.id IS NULL
   OR (ar.shift_id IS NOT NULL AND sh.id IS NULL);

-- 5. Confirm the composite foreign keys.
SELECT
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME = 'attendance_records'
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY CONSTRAINT_NAME, ORDINAL_POSITION;

-- Application-level requirements:
-- A. Check staff employment status and assignment status before accepting attendance.
-- B. Check assigned_from/assigned_to against attendance_date; a foreign key cannot
--    enforce effective-date validity.
-- C. Validate shift is active/usable for the property and attendance date.
-- D. Enforce check-out after check-in and prevent duplicate/overlapping attendance
--    according to the property's attendance policy.
-- E. Keep corrections auditable; do not silently overwrite attendance history.
-- F. Handle overnight shifts using the shift's crosses_midnight configuration.
