-- StayOps Migration 017
-- Payment Refunds Tenant/Property Integrity
-- Target: MariaDB 11.4 / MySQL-compatible, InnoDB
-- Module: Folios, Services & Payments
--
-- IMPORTANT:
-- This file records the migration steps applied and verified in the development
-- database. Do not re-run it against a database where these changes are already
-- applied. Review the preflight checks before applying to any database containing
-- refund records.

USE stayops;

-- 1. Add tenant and property scope.
ALTER TABLE payment_refunds
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER id,
    ADD COLUMN property_id BIGINT UNSIGNED NULL AFTER tenant_id;

-- 2. Backfill scope from the original payment transaction.
UPDATE payment_refunds pr
JOIN payment_transactions pt ON pt.id = pr.payment_transaction_id
SET pr.tenant_id = pt.tenant_id,
    pr.property_id = pt.property_id
WHERE pr.tenant_id IS NULL OR pr.property_id IS NULL;

-- 3. Preflight checks: all counts must be zero before proceeding.
SELECT COUNT(*) AS null_scope_count
FROM payment_refunds
WHERE tenant_id IS NULL OR property_id IS NULL;

SELECT COUNT(*) AS original_scope_mismatch_count
FROM payment_refunds pr
JOIN payment_transactions pt ON pt.id = pr.payment_transaction_id
WHERE pr.tenant_id <> pt.tenant_id
   OR pr.property_id <> pt.property_id;

SELECT COUNT(*) AS refund_scope_mismatch_count
FROM payment_refunds pr
JOIN payment_transactions pt ON pt.id = pr.refund_transaction_id
WHERE pr.refund_transaction_id IS NOT NULL
  AND (pr.tenant_id <> pt.tenant_id OR pr.property_id <> pt.property_id);

SELECT COUNT(*) AS orphan_requested_by_count
FROM payment_refunds pr
LEFT JOIN users u ON u.id = pr.requested_by
WHERE pr.requested_by IS NOT NULL AND u.id IS NULL;

SELECT COUNT(*) AS orphan_approved_by_count
FROM payment_refunds pr
LEFT JOIN users u ON u.id = pr.approved_by
WHERE pr.approved_by IS NOT NULL AND u.id IS NULL;

-- 4. Make scope mandatory.
ALTER TABLE payment_refunds
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY property_id BIGINT UNSIGNED NOT NULL;

-- 5. Replace single-column transaction FKs with scoped composite FKs.
ALTER TABLE payment_refunds
    DROP FOREIGN KEY payment_refunds_ibfk_1,
    DROP FOREIGN KEY payment_refunds_ibfk_2,
    ADD INDEX idx_refunds_original_transaction_scope
        (payment_transaction_id, property_id, tenant_id),
    ADD INDEX idx_refunds_refund_transaction_scope
        (refund_transaction_id, property_id, tenant_id),
    ADD CONSTRAINT fk_payment_refunds_original_transaction_scope
        FOREIGN KEY (payment_transaction_id, property_id, tenant_id)
        REFERENCES payment_transactions (id, property_id, tenant_id),
    ADD CONSTRAINT fk_payment_refunds_refund_transaction_scope
        FOREIGN KEY (refund_transaction_id, property_id, tenant_id)
        REFERENCES payment_transactions (id, property_id, tenant_id);

-- 6. Add requester and approver references to global users.
ALTER TABLE payment_refunds
    ADD INDEX idx_payment_refunds_requested_by (requested_by),
    ADD INDEX idx_payment_refunds_approved_by (approved_by),
    ADD CONSTRAINT fk_payment_refunds_requested_by
        FOREIGN KEY (requested_by) REFERENCES users (id),
    ADD CONSTRAINT fk_payment_refunds_approved_by
        FOREIGN KEY (approved_by) REFERENCES users (id);

-- 7. Final verification.
SELECT
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME,
    ORDINAL_POSITION
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME = 'payment_refunds'
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY CONSTRAINT_NAME, ORDINAL_POSITION;
