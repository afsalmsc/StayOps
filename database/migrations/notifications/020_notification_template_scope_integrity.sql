-- Migration 020: Notification template inheritance and scope integrity
-- Target: MariaDB 11.4 / InnoDB
-- Supports Global -> Tenant -> Property template fallback.
-- Apply once, after migrations 001-019 and the separately verified rate_plans hardening.
-- This migration does not choose fallback templates; the notification service does that.

USE stayops;

-- 1. Preflight: property-scoped records must always belong to a tenant.
SELECT 'notification_templates_invalid_property_scope' AS check_name, COUNT(*) AS issue_count
FROM notification_templates
WHERE property_id IS NOT NULL AND tenant_id IS NULL;

SELECT 'notification_queue_invalid_property_scope' AS check_name, COUNT(*) AS issue_count
FROM notification_queue
WHERE property_id IS NOT NULL AND tenant_id IS NULL;

-- 2. Add a stable, non-null identity for each template's ownership scope.
-- GLOBAL, TENANT:<tenant_id>, or PROPERTY:<property_id>.
ALTER TABLE notification_templates
    ADD COLUMN template_scope_key VARCHAR(100) NULL AFTER property_id;

UPDATE notification_templates
SET template_scope_key = CASE
    WHEN tenant_id IS NULL AND property_id IS NULL THEN 'GLOBAL'
    WHEN tenant_id IS NOT NULL AND property_id IS NULL THEN CONCAT('TENANT:', tenant_id)
    WHEN tenant_id IS NOT NULL AND property_id IS NOT NULL THEN CONCAT('PROPERTY:', property_id)
    ELSE NULL
END;

-- Stop if any template could not be assigned a valid scope key.
SELECT 'notification_templates_unresolved_scope' AS check_name, COUNT(*) AS issue_count
FROM notification_templates
WHERE template_scope_key IS NULL;

ALTER TABLE notification_templates
    MODIFY COLUMN template_scope_key VARCHAR(100) NOT NULL,
    ADD UNIQUE KEY uq_notification_templates_id_scope (id, template_scope_key),
    ADD CONSTRAINT chk_notification_templates_scope
        CHECK (
            (tenant_id IS NULL AND property_id IS NULL AND template_scope_key = 'GLOBAL')
            OR
            (tenant_id IS NOT NULL AND property_id IS NULL
                AND template_scope_key = CONCAT('TENANT:', tenant_id))
            OR
            (tenant_id IS NOT NULL AND property_id IS NOT NULL
                AND template_scope_key = CONCAT('PROPERTY:', property_id))
        ),
    ADD CONSTRAINT chk_notification_templates_property_requires_tenant
        CHECK (property_id IS NULL OR tenant_id IS NOT NULL);

-- 3. Record the exact template ownership scope selected for each queued notification.
ALTER TABLE notification_queue
    ADD COLUMN template_scope_key VARCHAR(100) NULL AFTER template_id,
    ADD CONSTRAINT chk_notification_queue_template_scope
        CHECK (
            (template_id IS NULL AND template_scope_key IS NULL)
            OR
            (template_id IS NOT NULL AND template_scope_key IS NOT NULL)
        ),
    ADD CONSTRAINT chk_notification_queue_property_requires_tenant
        CHECK (property_id IS NULL OR tenant_id IS NOT NULL);

-- Replace the simple template FK with a scope-aware FK. The scope key is non-null
-- whenever template_id is non-null, so NULL semantics cannot bypass this reference.
ALTER TABLE notification_queue
    DROP FOREIGN KEY notification_queue_ibfk_3,
    ADD INDEX idx_notification_queue_template_scope (template_id, template_scope_key),
    ADD CONSTRAINT fk_notification_queue_template_scope
        FOREIGN KEY (template_id, template_scope_key)
        REFERENCES notification_templates (id, template_scope_key)
        ON UPDATE RESTRICT
        ON DELETE RESTRICT;

-- 4. Verification: expected results are zero for all three checks.
SELECT 'notification_templates_invalid_scope_after_migration' AS check_name, COUNT(*) AS issue_count
FROM notification_templates
WHERE template_scope_key IS NULL
   OR (property_id IS NOT NULL AND tenant_id IS NULL);

SELECT 'notification_queue_template_scope_mismatch' AS check_name, COUNT(*) AS issue_count
FROM notification_queue q
LEFT JOIN notification_templates t
    ON t.id = q.template_id
   AND t.template_scope_key = q.template_scope_key
WHERE q.template_id IS NOT NULL
  AND t.id IS NULL;

-- Expected FK mapping:
-- notification_queue.template_id -> notification_templates.id
-- notification_queue.template_scope_key -> notification_templates.template_scope_key
