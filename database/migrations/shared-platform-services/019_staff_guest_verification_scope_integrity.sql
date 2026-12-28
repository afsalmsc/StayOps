-- StayOps Migration 019
-- Staff department and guest verification tenant-scope integrity
-- Target: MariaDB 11.4+
-- IMPORTANT: This migration has already been applied manually to the development
-- database. Keep this file as the repository record; do not rerun on that database.

USE stayops;

-- ---------------------------------------------------------------------------
-- 1. Preflight checks (expected: 0 rows for both checks)
-- ---------------------------------------------------------------------------

-- Staff must not reference a department belonging to another tenant.
SELECT COUNT(*) AS staff_department_scope_issues
FROM staff s
JOIN departments d ON d.id = s.department_id
WHERE s.department_id IS NOT NULL
  AND s.tenant_id <> d.tenant_id;

-- Each guest verification must reference a profile and property in the same tenant.
SELECT COUNT(*) AS guest_verification_scope_issues
FROM guest_verification_records gvr
JOIN guest_hotel_profiles ghp
  ON ghp.id = gvr.guest_hotel_profile_id
WHERE ghp.tenant_id IS NULL
   OR NOT EXISTS (
       SELECT 1
       FROM properties p
       WHERE p.id = gvr.property_id
         AND p.tenant_id = ghp.tenant_id
   );

-- ---------------------------------------------------------------------------
-- 2. Staff -> Department tenant integrity
-- ---------------------------------------------------------------------------

ALTER TABLE departments
    ADD UNIQUE KEY uq_departments_id_tenant (id, tenant_id);

ALTER TABLE staff
    DROP FOREIGN KEY staff_ibfk_3,
    ADD INDEX idx_staff_department_tenant (department_id, tenant_id),
    ADD CONSTRAINT fk_staff_department_tenant
        FOREIGN KEY (department_id, tenant_id)
        REFERENCES departments (id, tenant_id)
        ON UPDATE RESTRICT
        ON DELETE RESTRICT;

-- ---------------------------------------------------------------------------
-- 3. Guest verification -> Guest profile and Property tenant integrity
-- ---------------------------------------------------------------------------

ALTER TABLE guest_verification_records
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER id;

UPDATE guest_verification_records gvr
JOIN guest_hotel_profiles ghp
    ON ghp.id = gvr.guest_hotel_profile_id
SET gvr.tenant_id = ghp.tenant_id
WHERE gvr.tenant_id IS NULL;

-- Confirm this returns 0 before continuing.
SELECT COUNT(*) AS null_tenant_count
FROM guest_verification_records
WHERE tenant_id IS NULL;

ALTER TABLE guest_verification_records
    MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
    DROP FOREIGN KEY guest_verification_records_ibfk_1,
    DROP FOREIGN KEY guest_verification_records_ibfk_2,
    ADD INDEX idx_gvr_profile_tenant (guest_hotel_profile_id, tenant_id),
    ADD INDEX idx_gvr_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_gvr_guest_profile_tenant
        FOREIGN KEY (guest_hotel_profile_id, tenant_id)
        REFERENCES guest_hotel_profiles (id, tenant_id)
        ON UPDATE RESTRICT
        ON DELETE RESTRICT,
    ADD CONSTRAINT fk_gvr_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id)
        ON UPDATE RESTRICT
        ON DELETE RESTRICT;

-- ---------------------------------------------------------------------------
-- 4. Verification
-- ---------------------------------------------------------------------------

SELECT
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME,
    ORDINAL_POSITION
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = DATABASE()
  AND (
      (TABLE_NAME = 'staff'
       AND CONSTRAINT_NAME = 'fk_staff_department_tenant')
      OR
      (TABLE_NAME = 'guest_verification_records'
       AND CONSTRAINT_NAME IN (
           'fk_gvr_guest_profile_tenant',
           'fk_gvr_property_tenant'
       ))
  )
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;
