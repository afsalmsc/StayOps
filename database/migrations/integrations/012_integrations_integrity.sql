-- StayOps Migration 012: Integrations Integrity
-- Target: MariaDB 11.4 / InnoDB
-- Prerequisites: schema v1 and completed migrations 001-011.
-- Save in: database/migrations/integrations/012_integrations_integrity.sql
--
-- IMPORTANT:
-- 1. Take a full database backup before execution.
-- 2. Run against the stayops database after migrations 001-011.
-- 3. Run preflight checks A-D first. Each must return zero rows.
-- 4. Execute the ALTER statements in order.
-- 5. Run the final verification query and confirm all expected mappings.

USE stayops;

-- ============================================================
-- PREFLIGHT: EACH QUERY MUST RETURN ZERO ROWS
-- ============================================================

-- A. Every property integration must reference an existing tenant and
--    a property belonging to that same tenant.
SELECT
    pi.id, pi.tenant_id, pi.property_id,
    p.tenant_id AS property_tenant_id
FROM property_integrations pi
LEFT JOIN tenants t ON t.id = pi.tenant_id
LEFT JOIN properties p ON p.id = pi.property_id
WHERE t.id IS NULL
   OR p.id IS NULL
   OR p.tenant_id <> pi.tenant_id;

-- B. Every integration credential must reference an existing integration.
SELECT ic.id, ic.property_integration_id
FROM integration_credentials ic
LEFT JOIN property_integrations pi
       ON pi.id = ic.property_integration_id
WHERE pi.id IS NULL;

-- C. Every webhook event must reference an existing integration.
SELECT iwe.id, iwe.property_integration_id
FROM integration_webhook_events iwe
LEFT JOIN property_integrations pi
       ON pi.id = iwe.property_integration_id
WHERE pi.id IS NULL;

-- D. Existing child records must be backfillable from their parent.
SELECT
    'integration_credentials' AS table_name,
    COUNT(*) AS invalid_rows
FROM integration_credentials ic
LEFT JOIN property_integrations pi
       ON pi.id = ic.property_integration_id
WHERE pi.id IS NULL
UNION ALL
SELECT
    'integration_webhook_events',
    COUNT(*)
FROM integration_webhook_events iwe
LEFT JOIN property_integrations pi
       ON pi.id = iwe.property_integration_id
WHERE pi.id IS NULL;

-- ============================================================
-- 1. PROPERTY INTEGRATIONS
-- ============================================================

-- Keep tenant_id and provider_id foreign keys. Replace the independent
-- property FK with a tenant-aware property FK.
ALTER TABLE property_integrations
    DROP FOREIGN KEY property_integrations_ibfk_2,
    ADD UNIQUE KEY uq_property_integrations_id_tenant_property
        (id, tenant_id, property_id),
    ADD INDEX idx_property_integrations_property_tenant
        (property_id, tenant_id),
    ADD CONSTRAINT fk_property_integrations_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- ============================================================
-- 2. INTEGRATION CREDENTIALS
-- ============================================================

-- Copy tenant/property scope from the owning property integration.
ALTER TABLE integration_credentials
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER property_integration_id,
    ADD COLUMN property_id BIGINT UNSIGNED NULL AFTER tenant_id;

UPDATE integration_credentials ic
JOIN property_integrations pi
  ON pi.id = ic.property_integration_id
SET ic.tenant_id = pi.tenant_id,
    ic.property_id = pi.property_id
WHERE ic.tenant_id IS NULL
   OR ic.property_id IS NULL;

-- This query must return zero rows before continuing.
SELECT ic.id, ic.property_integration_id, ic.tenant_id, ic.property_id
FROM integration_credentials ic
WHERE ic.tenant_id IS NULL
   OR ic.property_id IS NULL;

ALTER TABLE integration_credentials
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY property_id BIGINT UNSIGNED NOT NULL,
    ADD INDEX idx_integration_credentials_parent_scope
        (property_integration_id, tenant_id, property_id),
    ADD CONSTRAINT fk_integration_credentials_parent_scope
        FOREIGN KEY (property_integration_id, tenant_id, property_id)
        REFERENCES property_integrations (id, tenant_id, property_id);

-- ============================================================
-- 3. INTEGRATION WEBHOOK EVENTS
-- ============================================================

-- Copy tenant/property scope from the owning property integration.
ALTER TABLE integration_webhook_events
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER property_integration_id,
    ADD COLUMN property_id BIGINT UNSIGNED NULL AFTER tenant_id;

UPDATE integration_webhook_events iwe
JOIN property_integrations pi
  ON pi.id = iwe.property_integration_id
SET iwe.tenant_id = pi.tenant_id,
    iwe.property_id = pi.property_id
WHERE iwe.tenant_id IS NULL
   OR iwe.property_id IS NULL;

-- This query must return zero rows before continuing.
SELECT iwe.id, iwe.property_integration_id, iwe.tenant_id, iwe.property_id
FROM integration_webhook_events iwe
WHERE iwe.tenant_id IS NULL
   OR iwe.property_id IS NULL;

ALTER TABLE integration_webhook_events
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY property_id BIGINT UNSIGNED NOT NULL,
    ADD INDEX idx_integration_webhook_events_parent_scope
        (property_integration_id, tenant_id, property_id),
    ADD CONSTRAINT fk_integration_webhook_events_parent_scope
        FOREIGN KEY (property_integration_id, tenant_id, property_id)
        REFERENCES property_integrations (id, tenant_id, property_id);

-- ============================================================
-- 4. FINAL VERIFICATION
-- ============================================================
-- Expected:
-- property_integrations property/tenant: 2 mappings
-- integration_credentials parent scope: 3 mappings
-- integration_webhook_events parent scope: 3 mappings
-- Total: 3 composite foreign keys, 8 column mappings.

SELECT
    TABLE_NAME,
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = 'stayops'
  AND CONSTRAINT_NAME IN (
      'fk_property_integrations_property_tenant',
      'fk_integration_credentials_parent_scope',
      'fk_integration_webhook_events_parent_scope'
  )
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;

-- APPLICATION-LEVEL REQUIREMENTS:
-- A. Check provider is active and platform-enabled before allowing a tenant
--    to configure or activate that integration.
-- B. Verify the authenticated user has tenant/property permissions for every
--    integration configuration, credential and webhook operation.
-- C. Encrypt credential values using authenticated encryption; never store
--    plaintext secrets or expose decrypted values to frontend clients.
-- D. Rotate credentials safely and audit creation, access, replacement and
--    revocation without logging secret contents.
-- E. Verify webhook signatures against the correct integration secret before
--    processing payloads. Reject invalid signatures and replayed events.
-- F. Use the existing unique (property_integration_id, external_event_id)
--    key for webhook idempotency; process events transactionally.
-- G. Validate provider payloads against provider-specific schemas and apply
--    bounded retries/dead-letter handling for transient processing failures.
-- H. Composite FKs enforce integration/property/tenant consistency; they do
--    not enforce provider status, user permissions, secret confidentiality,
--    webhook authenticity or event-processing correctness.
