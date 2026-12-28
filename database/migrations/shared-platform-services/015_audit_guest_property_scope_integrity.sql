-- StayOps Migration 015
-- Audit, Cancellation, Discounts & Guest Property Scope Integrity
-- Target: MariaDB 11.4 / InnoDB
-- Apply only after migrations 001-014.
-- Run all preflight queries first; every problem_count must be 0.
-- This migration is intended to be applied once.

USE stayops;

-- 1. PREFLIGHT: verify property/tenant consistency
SELECT 'audit_logs' AS issue, COUNT(*) AS problem_count
FROM audit_logs a
JOIN properties p ON p.id = a.property_id
WHERE a.property_id IS NOT NULL
  AND (a.tenant_id IS NULL OR a.tenant_id <> p.tenant_id)
UNION ALL
SELECT 'cancellation_policies', COUNT(*)
FROM cancellation_policies cp
JOIN properties p ON p.id = cp.property_id
WHERE cp.tenant_id <> p.tenant_id
UNION ALL
SELECT 'discounts', COUNT(*)
FROM discounts d
JOIN properties p ON p.id = d.property_id
WHERE d.property_id IS NOT NULL
  AND d.tenant_id <> p.tenant_id
UNION ALL
SELECT 'guest_hotel_profiles', COUNT(*)
FROM guest_hotel_profiles ghp
JOIN properties p ON p.id = ghp.property_id
WHERE ghp.property_id IS NOT NULL
  AND ghp.tenant_id <> p.tenant_id
UNION ALL
SELECT 'guest_profile_access_logs', COUNT(*)
FROM guest_profile_access_logs gpal
JOIN properties p ON p.id = gpal.property_id
WHERE gpal.property_id IS NOT NULL
  AND gpal.tenant_id <> p.tenant_id;

-- 2. AUDIT LOGS
-- Global audit entries may have no tenant/property.
-- A property-scoped entry must have a matching tenant.
ALTER TABLE audit_logs
    DROP FOREIGN KEY audit_logs_ibfk_2,
    ADD KEY idx_audit_logs_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_audit_logs_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT chk_audit_logs_property_requires_tenant
        CHECK (property_id IS NULL OR tenant_id IS NOT NULL);

-- 3. CANCELLATION POLICIES
ALTER TABLE cancellation_policies
    DROP FOREIGN KEY cancellation_policies_ibfk_2,
    ADD KEY idx_cancellation_policies_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_cancellation_policies_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- 4. DISCOUNTS
-- Tenant-wide discounts may have property_id NULL.
ALTER TABLE discounts
    DROP FOREIGN KEY discounts_ibfk_2,
    ADD KEY idx_discounts_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_discounts_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- 5. GUEST HOTEL PROFILES
-- Tenant-wide guest profiles may have property_id NULL.
ALTER TABLE guest_hotel_profiles
    DROP FOREIGN KEY guest_hotel_profiles_ibfk_2,
    ADD KEY idx_guest_hotel_profiles_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_guest_hotel_profiles_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- 6. GUEST PROFILE ACCESS LOGS
-- Property context is optional, but if supplied must match tenant.
ALTER TABLE guest_profile_access_logs
    DROP FOREIGN KEY guest_profile_access_logs_ibfk_3,
    ADD KEY idx_guest_profile_access_logs_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_guest_profile_access_logs_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- 7. FINAL VERIFICATION
-- Expected: 5 composite foreign keys, each with 2 mappings.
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
      'fk_audit_logs_property_tenant',
      'fk_cancellation_policies_property_tenant',
      'fk_discounts_property_tenant',
      'fk_guest_hotel_profiles_property_tenant',
      'fk_guest_profile_access_logs_property_tenant'
  )
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;
