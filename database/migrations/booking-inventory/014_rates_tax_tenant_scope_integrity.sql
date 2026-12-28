-- StayOps Migration 014
-- Rates, Tax & Tenant Scope Integrity
-- Target: MariaDB 11.4 / InnoDB
-- Apply only after migrations 001-013.
-- Run the preflight queries first. Every problem_count must be 0.
-- This migration is intended to be applied once.

USE stayops;

-- =========================================================
-- 1. PREFLIGHT: property-scoped rate and tax relationships
-- =========================================================

SELECT 'rate_adjustments_category' AS issue, COUNT(*) AS problem_count
FROM rate_adjustments ra
JOIN room_categories rc ON rc.id = ra.room_category_id
WHERE ra.room_category_id IS NOT NULL
  AND ra.property_id <> rc.property_id
UNION ALL
SELECT 'rate_adjustments_plan', COUNT(*)
FROM rate_adjustments ra
JOIN rate_plans rp ON rp.id = ra.rate_plan_id
WHERE ra.rate_plan_id IS NOT NULL
  AND ra.property_id <> rp.property_id
UNION ALL
SELECT 'room_rates_category', COUNT(*)
FROM room_rates rr
JOIN room_categories rc ON rc.id = rr.room_category_id
WHERE rr.property_id <> rc.property_id
UNION ALL
SELECT 'room_rates_plan', COUNT(*)
FROM room_rates rr
JOIN rate_plans rp ON rp.id = rr.rate_plan_id
WHERE rr.property_id <> rp.property_id
UNION ALL
SELECT 'tax_rules_category', COUNT(*)
FROM tax_rules tr
JOIN tax_categories tc ON tc.id = tr.tax_category_id
WHERE tr.property_id <> tc.property_id
UNION ALL
SELECT 'tenant_usage_property', COUNT(*)
FROM tenant_usage_counters tuc
JOIN properties p ON p.id = tuc.property_id
WHERE tuc.property_id IS NOT NULL
  AND tuc.tenant_id <> p.tenant_id
UNION ALL
SELECT 'deletion_history_property', COUNT(*)
FROM record_deletion_history rdh
JOIN properties p ON p.id = rdh.property_id
WHERE rdh.property_id IS NOT NULL
  AND (rdh.tenant_id IS NULL OR rdh.tenant_id <> p.tenant_id)
UNION ALL
SELECT 'support_grants_property', COUNT(*)
FROM support_access_grants sag
JOIN properties p ON p.id = sag.property_id
WHERE sag.property_id IS NOT NULL
  AND sag.tenant_id <> p.tenant_id;

-- Also confirm that every usage counter feature exists.
SELECT 'tenant_usage_feature_orphan' AS issue, COUNT(*) AS problem_count
FROM tenant_usage_counters tuc
LEFT JOIN product_features pf ON pf.id = tuc.feature_id
WHERE pf.id IS NULL;

-- =========================================================
-- 2. CANDIDATE KEYS FOR COMPOSITE REFERENCES
-- =========================================================

ALTER TABLE rate_plans
    ADD UNIQUE KEY uq_rate_plans_id_property (id, property_id);

ALTER TABLE tax_categories
    ADD UNIQUE KEY uq_tax_categories_id_property (id, property_id);

-- =========================================================
-- 3. RATE ADJUSTMENTS: category and plan must match property
-- =========================================================

ALTER TABLE rate_adjustments
    DROP FOREIGN KEY rate_adjustments_ibfk_2,
    DROP FOREIGN KEY rate_adjustments_ibfk_3,
    ADD KEY idx_rate_adjustments_category_property (room_category_id, property_id),
    ADD KEY idx_rate_adjustments_plan_property (rate_plan_id, property_id),
    ADD CONSTRAINT fk_rate_adjustments_category_property
        FOREIGN KEY (room_category_id, property_id)
        REFERENCES room_categories (id, property_id),
    ADD CONSTRAINT fk_rate_adjustments_plan_property
        FOREIGN KEY (rate_plan_id, property_id)
        REFERENCES rate_plans (id, property_id);

-- =========================================================
-- 4. ROOM RATES: category and plan must match property
-- =========================================================

ALTER TABLE room_rates
    DROP FOREIGN KEY room_rates_ibfk_2,
    DROP FOREIGN KEY room_rates_ibfk_3,
    ADD CONSTRAINT fk_room_rates_category_property
        FOREIGN KEY (room_category_id, property_id)
        REFERENCES room_categories (id, property_id),
    ADD CONSTRAINT fk_room_rates_plan_property
        FOREIGN KEY (rate_plan_id, property_id)
        REFERENCES rate_plans (id, property_id);

-- =========================================================
-- 5. TAX RULES: category must match property
-- =========================================================

ALTER TABLE tax_rules
    DROP FOREIGN KEY tax_rules_ibfk_2,
    ADD KEY idx_tax_rules_category_property (tax_category_id, property_id),
    ADD CONSTRAINT fk_tax_rules_category_property
        FOREIGN KEY (tax_category_id, property_id)
        REFERENCES tax_categories (id, property_id);

-- =========================================================
-- 6. TENANT USAGE COUNTERS: property and feature integrity
-- =========================================================

ALTER TABLE tenant_usage_counters
    DROP FOREIGN KEY tenant_usage_counters_ibfk_2,
    DROP FOREIGN KEY tenant_usage_counters_ibfk_3,
    ADD KEY idx_tenant_usage_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_tenant_usage_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_tenant_usage_feature
        FOREIGN KEY (feature_id)
        REFERENCES product_features (id);

-- =========================================================
-- 7. DELETION HISTORY: optional property must match tenant
-- =========================================================

ALTER TABLE record_deletion_history
    DROP FOREIGN KEY record_deletion_history_ibfk_2,
    ADD KEY idx_deletion_history_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_deletion_history_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT chk_deletion_history_property_requires_tenant
        CHECK (property_id IS NULL OR tenant_id IS NOT NULL);

-- =========================================================
-- 8. SUPPORT ACCESS GRANTS: optional property must match tenant
-- =========================================================

ALTER TABLE support_access_grants
    DROP FOREIGN KEY support_access_grants_ibfk_2,
    ADD KEY idx_support_grants_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_support_grants_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- =========================================================
-- 9. FINAL VERIFICATION
-- Expected composite foreign-key names:
--   fk_rate_adjustments_category_property
--   fk_rate_adjustments_plan_property
--   fk_room_rates_category_property
--   fk_room_rates_plan_property
--   fk_tax_rules_category_property
--   fk_tenant_usage_property_tenant
--   fk_tenant_usage_feature
--   fk_deletion_history_property_tenant
--   fk_support_grants_property_tenant
-- =========================================================

SELECT
    TABLE_NAME,
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME,
    ORDINAL_POSITION
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = 'stayops'
  AND CONSTRAINT_NAME IN (
      'fk_rate_adjustments_category_property',
      'fk_rate_adjustments_plan_property',
      'fk_room_rates_category_property',
      'fk_room_rates_plan_property',
      'fk_tax_rules_category_property',
      'fk_tenant_usage_property_tenant',
      'fk_tenant_usage_feature',
      'fk_deletion_history_property_tenant',
      'fk_support_grants_property_tenant'
  )
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;
