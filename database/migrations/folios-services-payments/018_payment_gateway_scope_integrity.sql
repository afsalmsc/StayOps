-- StayOps Migration 018
-- Payment Gateway Scope Integrity
-- Target: MariaDB 11.4+
-- Module: Folios, Services & Payments
--
-- IMPORTANT:
-- This migration has already been applied manually and verified on the
-- development database. This file records those changes for the repository.
-- Do NOT execute it again on that already-migrated database.
--
-- The affected tables were empty when the new NOT NULL scope columns
-- were introduced, so no existing records required backfilling.

USE stayops;

-- ============================================================
-- 1. PROPERTY PAYMENT GATEWAYS
-- ============================================================

ALTER TABLE property_payment_gateways
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER property_id;

UPDATE property_payment_gateways ppg
JOIN properties p ON p.id = ppg.property_id
SET ppg.tenant_id = p.tenant_id
WHERE ppg.tenant_id IS NULL;

-- Expected null_tenant_count: 0 before MODIFY.
SELECT COUNT(*) AS null_tenant_count
FROM property_payment_gateways
WHERE tenant_id IS NULL;

ALTER TABLE property_payment_gateways
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL;

ALTER TABLE property_payment_gateways
    ADD UNIQUE KEY uq_ppg_id_provider_property_tenant
        (id, provider_id, property_id, tenant_id);

ALTER TABLE property_payment_gateways
    DROP FOREIGN KEY property_payment_gateways_ibfk_1,
    ADD INDEX idx_ppg_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_ppg_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- provider_id retains its FK to the global payment_gateway_providers table.

-- ============================================================
-- 2. PAYMENT GATEWAY CREDENTIALS
-- ============================================================

ALTER TABLE payment_gateway_credentials
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER id,
    ADD COLUMN property_id BIGINT UNSIGNED NULL AFTER tenant_id;

UPDATE payment_gateway_credentials pgc
JOIN property_payment_gateways ppg ON ppg.id = pgc.gateway_id
SET
    pgc.tenant_id = ppg.tenant_id,
    pgc.property_id = ppg.property_id
WHERE pgc.tenant_id IS NULL
   OR pgc.property_id IS NULL;

-- Expected null counts: 0 before MODIFY.
SELECT
    COUNT(*) AS total_records,
    SUM(tenant_id IS NULL) AS null_tenant_count,
    SUM(property_id IS NULL) AS null_property_count
FROM payment_gateway_credentials;

ALTER TABLE payment_gateway_credentials
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY property_id BIGINT UNSIGNED NOT NULL;

ALTER TABLE payment_gateway_credentials
    DROP FOREIGN KEY payment_gateway_credentials_ibfk_1;

ALTER TABLE payment_gateway_credentials
    ADD INDEX idx_pgc_gateway_scope
        (gateway_id, property_id, tenant_id);

ALTER TABLE payment_gateway_credentials
    ADD CONSTRAINT fk_pgc_gateway_scope
        FOREIGN KEY (gateway_id, property_id, tenant_id)
        REFERENCES property_payment_gateways (id, property_id, tenant_id);

-- ============================================================
-- 3. PAYMENT WEBHOOK EVENTS
-- ============================================================

-- This table was empty when these NOT NULL columns were introduced.
ALTER TABLE payment_webhook_events
    ADD COLUMN tenant_id BIGINT UNSIGNED NOT NULL AFTER id,
    ADD COLUMN property_id BIGINT UNSIGNED NOT NULL AFTER tenant_id,
    ADD COLUMN gateway_id BIGINT UNSIGNED NOT NULL AFTER provider_id;

ALTER TABLE payment_webhook_events
    ADD INDEX idx_pwe_gateway_scope
        (gateway_id, provider_id, property_id, tenant_id);

ALTER TABLE payment_webhook_events
    ADD CONSTRAINT fk_pwe_gateway_scope
        FOREIGN KEY (gateway_id, provider_id, property_id, tenant_id)
        REFERENCES property_payment_gateways
            (id, provider_id, property_id, tenant_id);

-- The existing provider_id FK to payment_gateway_providers(id) remains.
-- The composite FK ensures provider, gateway, property and tenant agree.

-- ============================================================
-- 4. VERIFICATION QUERIES
-- ============================================================

-- Expected: 2 mappings.
SELECT
    CONSTRAINT_NAME, COLUMN_NAME, REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME, ORDINAL_POSITION
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME = 'property_payment_gateways'
  AND CONSTRAINT_NAME = 'fk_ppg_property_tenant'
ORDER BY ORDINAL_POSITION;

-- Expected: 3 mappings.
SELECT
    CONSTRAINT_NAME, COLUMN_NAME, REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME, ORDINAL_POSITION
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME = 'payment_gateway_credentials'
  AND CONSTRAINT_NAME = 'fk_pgc_gateway_scope'
ORDER BY ORDINAL_POSITION;

-- Expected: 4 mappings.
SELECT
    CONSTRAINT_NAME, COLUMN_NAME, REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME, ORDINAL_POSITION
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME = 'payment_webhook_events'
  AND CONSTRAINT_NAME = 'fk_pwe_gateway_scope'
ORDER BY ORDINAL_POSITION;

-- End of Migration 018.
