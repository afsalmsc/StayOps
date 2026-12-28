-- StayOps Migration 009: Housekeeping & Maintenance Integrity
-- Target: MariaDB 11.4 / InnoDB
-- Prerequisites: schema v1 and completed migrations 001-008.
-- Save in: database/migrations/housekeeping-maintenance/009_housekeeping_maintenance_integrity.sql
--
-- IMPORTANT:
-- 1. Take a full database backup before execution.
-- 2. Run this against the stayops database after migrations 001-008.
-- 3. Run the preflight SELECT statements first. Every query must return zero rows.
-- 4. Then execute the ALTER TABLE statements in order.
-- 5. Finally run the verification query at the end.
--
-- Scope:
-- * Housekeeping tasks must reference a room in the same tenant/property.
-- * Assigned housekeeping/maintenance staff must be assigned to that property.
-- * Maintenance requests must reference a room in the same tenant/property.
-- * Maintenance tasks inherit their request's tenant/property scope.
-- * A maintenance task's assigned staff must belong to the same property.

USE stayops;

-- ============================================================
-- PREFLIGHT CHECKS: RUN THESE FIRST; EACH MUST RETURN ZERO ROWS
-- ============================================================

-- A. Housekeeping task property and room scope.
SELECT
    ht.id, ht.tenant_id, ht.property_id, ht.room_id,
    r.tenant_id AS room_tenant_id, r.property_id AS room_property_id
FROM housekeeping_tasks ht
LEFT JOIN rooms r
    ON r.id = ht.room_id
   AND r.property_id = ht.property_id
   AND r.tenant_id = ht.tenant_id
WHERE r.id IS NULL;

-- B. Assigned housekeeping staff must have an assignment to the task property.
SELECT
    ht.id, ht.assigned_staff_id, ht.property_id, ht.tenant_id
FROM housekeeping_tasks ht
LEFT JOIN staff_property_assignments spa
    ON spa.staff_id = ht.assigned_staff_id
   AND spa.property_id = ht.property_id
   AND spa.tenant_id = ht.tenant_id
WHERE ht.assigned_staff_id IS NOT NULL
  AND spa.id IS NULL;

-- C. Maintenance request property and optional room scope.
SELECT
    mr.id, mr.tenant_id, mr.property_id, mr.room_id,
    r.tenant_id AS room_tenant_id, r.property_id AS room_property_id
FROM maintenance_requests mr
LEFT JOIN properties p
    ON p.id = mr.property_id
   AND p.tenant_id = mr.tenant_id
LEFT JOIN rooms r
    ON r.id = mr.room_id
   AND r.property_id = mr.property_id
   AND r.tenant_id = mr.tenant_id
WHERE p.id IS NULL
   OR (mr.room_id IS NOT NULL AND r.id IS NULL);

-- D. Maintenance tasks must inherit the scope of their request.
SELECT
    mt.id, mt.maintenance_request_id,
    mr.property_id, mr.tenant_id
FROM maintenance_tasks mt
LEFT JOIN maintenance_requests mr
    ON mr.id = mt.maintenance_request_id
WHERE mr.id IS NULL;

-- E. Assigned maintenance staff must have an assignment to the request property.
SELECT
    mt.id, mt.maintenance_request_id, mt.assigned_staff_id,
    mr.property_id, mr.tenant_id
FROM maintenance_tasks mt
INNER JOIN maintenance_requests mr
    ON mr.id = mt.maintenance_request_id
LEFT JOIN staff_property_assignments spa
    ON spa.staff_id = mt.assigned_staff_id
   AND spa.property_id = mr.property_id
   AND spa.tenant_id = mr.tenant_id
WHERE mt.assigned_staff_id IS NOT NULL
  AND spa.id IS NULL;

-- ============================================================
-- 1. HOUSEKEEPING TASKS
-- ============================================================

-- Candidate key for tenant/property-scoped housekeeping task references.
ALTER TABLE housekeeping_tasks
    ADD UNIQUE KEY uq_housekeeping_tasks_id_property_tenant
        (id, property_id, tenant_id);

-- Replace the global staff reference with property-scoped staff assignment.
ALTER TABLE housekeeping_tasks
    DROP FOREIGN KEY housekeeping_tasks_ibfk_4,
    ADD INDEX idx_housekeeping_tasks_room_scope
        (room_id, property_id, tenant_id),
    ADD INDEX idx_housekeeping_tasks_staff_property
        (assigned_staff_id, property_id),
    ADD CONSTRAINT fk_housekeeping_tasks_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_housekeeping_tasks_room_scope
        FOREIGN KEY (room_id, property_id, tenant_id)
        REFERENCES rooms (id, property_id, tenant_id),
    ADD CONSTRAINT fk_housekeeping_tasks_staff_property
        FOREIGN KEY (assigned_staff_id, property_id)
        REFERENCES staff_property_assignments (staff_id, property_id);

-- ============================================================
-- 2. MAINTENANCE REQUESTS
-- ============================================================

ALTER TABLE maintenance_requests
    ADD UNIQUE KEY uq_maintenance_requests_id_property_tenant
        (id, property_id, tenant_id);

-- Replace the global room reference with tenant/property-scoped room reference.
ALTER TABLE maintenance_requests
    DROP FOREIGN KEY maintenance_requests_ibfk_3,
    ADD INDEX idx_maintenance_requests_room_scope
        (room_id, property_id, tenant_id),
    ADD CONSTRAINT fk_maintenance_requests_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_maintenance_requests_room_scope
        FOREIGN KEY (room_id, property_id, tenant_id)
        REFERENCES rooms (id, property_id, tenant_id);

-- ============================================================
-- 3. MAINTENANCE TASKS
-- ============================================================

-- Add request scope to maintenance tasks and backfill it.
ALTER TABLE maintenance_tasks
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER maintenance_request_id,
    ADD COLUMN property_id BIGINT UNSIGNED NULL AFTER tenant_id;

UPDATE maintenance_tasks mt
INNER JOIN maintenance_requests mr
    ON mr.id = mt.maintenance_request_id
SET
    mt.tenant_id = mr.tenant_id,
    mt.property_id = mr.property_id;

-- Fail safely if any row could not inherit its parent scope.
SELECT id, maintenance_request_id, tenant_id, property_id
FROM maintenance_tasks
WHERE tenant_id IS NULL OR property_id IS NULL;

-- Execute only after the preceding query returns zero rows.
ALTER TABLE maintenance_tasks
    MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY COLUMN property_id BIGINT UNSIGNED NOT NULL,
    ADD INDEX idx_maintenance_tasks_request_scope
        (maintenance_request_id, property_id, tenant_id),
    ADD INDEX idx_maintenance_tasks_staff_property
        (assigned_staff_id, property_id);

-- Replace the global staff reference and enforce request/staff scope.
ALTER TABLE maintenance_tasks
    DROP FOREIGN KEY maintenance_tasks_ibfk_2,
    ADD CONSTRAINT fk_maintenance_tasks_request_scope
        FOREIGN KEY (maintenance_request_id, property_id, tenant_id)
        REFERENCES maintenance_requests (id, property_id, tenant_id),
    ADD CONSTRAINT fk_maintenance_tasks_staff_property
        FOREIGN KEY (assigned_staff_id, property_id)
        REFERENCES staff_property_assignments (staff_id, property_id);

-- ============================================================
-- 4. VERIFICATION
-- ============================================================
-- Expected: 2 mappings for housekeeping property FK,
-- 3 for housekeeping room FK, 2 for housekeeping staff FK,
-- 2 for maintenance property FK, 3 for maintenance room FK,
-- 3 for maintenance task -> request FK, and 2 for each staff FK.
-- Total expected: 17 column mappings across 7 composite foreign keys.

SELECT
    TABLE_NAME,
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = 'stayops'
  AND CONSTRAINT_NAME IN (
      'fk_housekeeping_tasks_property_tenant',
      'fk_housekeeping_tasks_room_scope',
      'fk_housekeeping_tasks_staff_property',
      'fk_maintenance_requests_property_tenant',
      'fk_maintenance_requests_room_scope',
      'fk_maintenance_tasks_request_scope',
      'fk_maintenance_tasks_staff_property'
  )
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;

-- APPLICATION-LEVEL REQUIREMENTS:
-- A. Validate task status transitions; do not allow arbitrary status changes.
-- B. Confirm staff employment status and active property assignment before
--    assigning work; the FK ensures property membership, not active status.
-- C. Validate room operational status and task eligibility in the service layer.
-- D. Use transactions when assigning/reassigning tasks and changing room status.
-- E. Record task assignment, completion, inspection and maintenance status
--    changes in the audit log.
-- F. Prevent a housekeeping task from making a room READY until required
--    inspection steps are complete.
-- G. A maintenance request that blocks a room must create/manage the related
--    room block transactionally; avoid duplicate or overlapping active blocks.
-- H. Foreign keys do not enforce temporal overlap, workflow rules, or permissions.
