-- StayOps Migration 016
-- Subscription tenant integrity and feature-override approver integrity
-- Target database: MariaDB 11.4 / MySQL-compatible
--
-- IMPORTANT:
-- This migration has already been applied manually to the local stayops
-- database and its foreign keys were verified. Do not run it again on that
-- database without first checking whether these keys already exist.

USE stayops;

-- 1. Add the candidate key required for tenant-aware subscription references.
ALTER TABLE subscriptions
    ADD UNIQUE KEY uq_subscriptions_id_tenant (id, tenant_id);

-- 2. Replace the single-column subscription invoice relationship with a
--    composite relationship that also enforces matching tenant_id.
ALTER TABLE subscription_invoices
    DROP FOREIGN KEY subscription_invoices_ibfk_2,
    ADD INDEX idx_subscription_invoices_subscription_tenant
        (subscription_id, tenant_id),
    ADD CONSTRAINT fk_subscription_invoices_subscription_tenant
        FOREIGN KEY (subscription_id, tenant_id)
        REFERENCES subscriptions (id, tenant_id)
        ON UPDATE RESTRICT
        ON DELETE RESTRICT;

-- 3. Add the missing approver relationship for tenant feature overrides.
--    approved_by references a global user account, not tenant_users.
ALTER TABLE tenant_feature_overrides
    ADD INDEX idx_tenant_feature_overrides_approved_by (approved_by),
    ADD CONSTRAINT fk_tenant_feature_overrides_approver
        FOREIGN KEY (approved_by)
        REFERENCES users (id)
        ON UPDATE RESTRICT
        ON DELETE RESTRICT;

-- Verification queries (expected: 2 rows for the invoice composite FK,
-- and 1 row for the feature-override approver FK).
SELECT
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = DATABASE()
  AND (
      (TABLE_NAME = 'subscription_invoices'
       AND CONSTRAINT_NAME = 'fk_subscription_invoices_subscription_tenant')
      OR
      (TABLE_NAME = 'tenant_feature_overrides'
       AND CONSTRAINT_NAME = 'fk_tenant_feature_overrides_approver')
  )
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;
