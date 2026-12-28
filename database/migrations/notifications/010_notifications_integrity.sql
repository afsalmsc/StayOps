-- StayOps Migration 010: Notifications Integrity
-- Target: MariaDB 11.4 / InnoDB
-- Prerequisites: schema v1 and completed migrations 001-009.
-- Save in: database/migrations/notifications/010_notifications_integrity.sql
--
-- IMPORTANT:
-- 1. Take a full database backup before execution.
-- 2. Run against the stayops database after migrations 001-009.
-- 3. Run preflight checks A-C first. Each must return zero rows.
-- 4. Execute the ALTER statements in order.
-- 5. Run the final verification query and confirm all expected mappings.
--
-- Scope:
-- * A property-scoped notification template/queue/in-app notification must
--   reference a property belonging to the same tenant.
-- * Tenant-scoped records must reference an existing tenant.
-- * Global templates and notifications with NULL tenant/property remain valid.
-- * Existing template-to-queue and notification-log-to-queue references remain.

USE stayops;

-- ============================================================
-- PREFLIGHT: EACH QUERY MUST RETURN ZERO ROWS
-- ============================================================

-- A. Notification templates: tenant must exist; optional property must
--    belong to the same tenant.
SELECT
    nt.id, nt.tenant_id, nt.property_id,
    p.tenant_id AS property_tenant_id
FROM notification_templates nt
LEFT JOIN tenants t
    ON t.id = nt.tenant_id
LEFT JOIN properties p
    ON p.id = nt.property_id
WHERE (nt.tenant_id IS NOT NULL AND t.id IS NULL)
   OR (nt.property_id IS NOT NULL AND
       (p.id IS NULL OR p.tenant_id <> nt.tenant_id));

-- B. Notification queue: tenant must exist; optional property must
--    belong to the same tenant.
SELECT
    nq.id, nq.tenant_id, nq.property_id,
    p.tenant_id AS property_tenant_id
FROM notification_queue nq
LEFT JOIN tenants t
    ON t.id = nq.tenant_id
LEFT JOIN properties p
    ON p.id = nq.property_id
WHERE (nq.tenant_id IS NOT NULL AND t.id IS NULL)
   OR (nq.property_id IS NOT NULL AND
       (p.id IS NULL OR p.tenant_id <> nq.tenant_id));

-- C. In-app notifications: tenant must exist; optional property must
--    belong to the same tenant.
SELECT
    ian.id, ian.tenant_id, ian.property_id,
    p.tenant_id AS property_tenant_id
FROM in_app_notifications ian
LEFT JOIN tenants t
    ON t.id = ian.tenant_id
LEFT JOIN properties p
    ON p.id = ian.property_id
WHERE (ian.tenant_id IS NOT NULL AND t.id IS NULL)
   OR (ian.property_id IS NOT NULL AND
       (p.id IS NULL OR p.tenant_id <> ian.tenant_id));

-- ============================================================
-- 1. NOTIFICATION TEMPLATES
-- ============================================================

-- Replace the independent property FK with a tenant-aware property FK.
-- Keep the tenant FK because tenant_id may be present when property_id is NULL.
ALTER TABLE notification_templates
    DROP FOREIGN KEY notification_templates_ibfk_2,
    ADD INDEX idx_notification_templates_property_tenant
        (property_id, tenant_id),
    ADD CONSTRAINT fk_notification_templates_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- ============================================================
-- 2. NOTIFICATION QUEUE
-- ============================================================

ALTER TABLE notification_queue
    DROP FOREIGN KEY notification_queue_ibfk_2,
    ADD INDEX idx_notification_queue_property_tenant
        (property_id, tenant_id),
    ADD CONSTRAINT fk_notification_queue_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- ============================================================
-- 3. IN-APP NOTIFICATIONS
-- ============================================================

ALTER TABLE in_app_notifications
    DROP FOREIGN KEY in_app_notifications_ibfk_3,
    ADD INDEX idx_in_app_notifications_property_tenant
        (property_id, tenant_id),
    ADD CONSTRAINT fk_in_app_notifications_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- ============================================================
-- 4. VERIFICATION
-- ============================================================
-- Expected: 2 column mappings for each of the 3 composite foreign keys.
-- Total expected: 6 mappings across 3 composite foreign keys.

SELECT
    TABLE_NAME,
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = 'stayops'
  AND CONSTRAINT_NAME IN (
      'fk_notification_templates_property_tenant',
      'fk_notification_queue_property_tenant',
      'fk_in_app_notifications_property_tenant'
  )
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;

-- APPLICATION-LEVEL REQUIREMENTS:
-- A. Resolve templates using an explicit precedence rule (global, tenant,
--    property) and ensure the selected template is authorized for the
--    active tenant/property. The template_id FK alone does not enforce this.
-- B. Validate channel, recipient, rendered content and template activity
--    before queueing a notification.
-- C. Enforce idempotency using idempotency_key and a stable event key;
--    do not enqueue duplicate messages on retries.
-- D. Process queued messages with bounded retries, backoff and dead-letter
--    handling. Do not mark a message SENT before provider confirmation.
-- E. Verify provider callbacks/webhooks and correlate them to the correct
--    queue record; never trust client-supplied delivery status.
-- F. Authorize in-app notification reads and updates against the authenticated
--    user and active tenant/property context.
-- G. The composite property FKs validate property ownership, not user
--    membership, template precedence, delivery state or permissions.
