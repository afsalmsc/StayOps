-- StayOps Migration 008
-- Folios, Services & Payments Integrity
-- Target: MariaDB 11.4 / MySQL-compatible
-- Save in: database/migrations/folios-services-payments/008_folios_services_payments_integrity.sql
--
-- IMPORTANT:
-- 1. Take a database backup before execution.
-- 2. Run against the stayops database after migrations 001-007.
-- 3. This migration is prepared from the approved schema v1 and completed
--    migrations 001-007. It has NOT yet been executed against your local DB.
-- 4. If MariaDB reports a duplicate key/constraint or data-integrity error,
--    stop and share the exact error. Do not skip or manually alter statements.
--
-- Scope:
--   folios, folio_entries, service_categories, service_items,
--   service_orders, service_order_items, payment_attempts,
--   payment_transactions, payment_allocations.
--
-- Preflight checks (run these first and confirm every query returns zero rows).
-- These are separate SELECTs intentionally; review results before ALTERs.

-- A. Folios must match their property, reservation and optional stay.
SELECT f.id, f.tenant_id, f.property_id, f.reservation_id, f.stay_id
FROM folios f
LEFT JOIN properties p ON p.id = f.property_id
LEFT JOIN reservations r ON r.id = f.reservation_id
LEFT JOIN stays s ON s.id = f.stay_id
WHERE p.id IS NULL
   OR r.id IS NULL
   OR p.tenant_id <> f.tenant_id
   OR r.tenant_id <> f.tenant_id
   OR r.property_id <> f.property_id
   OR (f.stay_id IS NOT NULL AND (
       s.id IS NULL OR s.tenant_id <> f.tenant_id OR s.property_id <> f.property_id
       OR s.reservation_id <> f.reservation_id
   ));

-- B. Folio entries must reference a valid folio; reversal must belong to same folio.
SELECT fe.id, fe.folio_id, fe.reversal_of_entry_id
FROM folio_entries fe
LEFT JOIN folios f ON f.id = fe.folio_id
LEFT JOIN folio_entries rev ON rev.id = fe.reversal_of_entry_id
WHERE f.id IS NULL
   OR (fe.reversal_of_entry_id IS NOT NULL AND (
       rev.id IS NULL OR rev.folio_id <> fe.folio_id
   ));

-- C. Service categories must belong to their property.
SELECT sc.id, sc.property_id, p.tenant_id AS property_tenant_id
FROM service_categories sc
LEFT JOIN properties p ON p.id = sc.property_id
WHERE p.id IS NULL;

-- D. Service items must use a category from the same property.
SELECT si.id, si.property_id, si.category_id, sc.property_id AS category_property_id
FROM service_items si
LEFT JOIN service_categories sc ON sc.id = si.category_id
WHERE sc.id IS NULL OR sc.property_id <> si.property_id;

-- E. Service orders must match reservation and optional stay scope.
SELECT so.id, so.tenant_id, so.property_id, so.reservation_id, so.stay_id
FROM service_orders so
LEFT JOIN properties p ON p.id = so.property_id
LEFT JOIN reservations r ON r.id = so.reservation_id
LEFT JOIN stays s ON s.id = so.stay_id
WHERE p.id IS NULL OR r.id IS NULL
   OR p.tenant_id <> so.tenant_id
   OR r.tenant_id <> so.tenant_id OR r.property_id <> so.property_id
   OR (so.stay_id IS NOT NULL AND (
       s.id IS NULL OR s.tenant_id <> so.tenant_id OR s.property_id <> so.property_id
       OR s.reservation_id <> so.reservation_id
   ));

-- F. Service order items must use a service item from the same property.
SELECT soi.id, soi.service_order_id, soi.service_item_id,
       so.property_id AS order_property_id, si.property_id AS item_property_id
FROM service_order_items soi
LEFT JOIN service_orders so ON so.id = soi.service_order_id
LEFT JOIN service_items si ON si.id = soi.service_item_id
WHERE so.id IS NULL OR si.id IS NULL OR so.property_id <> si.property_id;

-- G. Payment attempts must match property, optional reservation and gateway property.
SELECT pa.id, pa.tenant_id, pa.property_id, pa.reservation_id, pa.gateway_id
FROM payment_attempts pa
LEFT JOIN properties p ON p.id = pa.property_id
LEFT JOIN reservations r ON r.id = pa.reservation_id
LEFT JOIN property_payment_gateways g ON g.id = pa.gateway_id
WHERE p.id IS NULL OR p.tenant_id <> pa.tenant_id
   OR (pa.reservation_id IS NOT NULL AND (
       r.id IS NULL OR r.tenant_id <> pa.tenant_id OR r.property_id <> pa.property_id
   ))
   OR (pa.gateway_id IS NOT NULL AND (g.id IS NULL OR g.property_id <> pa.property_id));

-- H. Payment transactions must match property, optional reservation and optional attempt.
SELECT pt.id, pt.tenant_id, pt.property_id, pt.reservation_id, pt.payment_attempt_id
FROM payment_transactions pt
LEFT JOIN properties p ON p.id = pt.property_id
LEFT JOIN reservations r ON r.id = pt.reservation_id
LEFT JOIN payment_attempts pa ON pa.id = pt.payment_attempt_id
WHERE p.id IS NULL OR p.tenant_id <> pt.tenant_id
   OR (pt.reservation_id IS NOT NULL AND (
       r.id IS NULL OR r.tenant_id <> pt.tenant_id OR r.property_id <> pt.property_id
   ))
   OR (pt.payment_attempt_id IS NOT NULL AND (
       pa.id IS NULL OR pa.tenant_id <> pt.tenant_id OR pa.property_id <> pt.property_id
   ));

-- I. Payment allocations must not cross transaction/reservation/folio scope.
SELECT a.id, a.payment_transaction_id, a.reservation_id, a.folio_id,
       pt.tenant_id AS transaction_tenant_id, pt.property_id AS transaction_property_id,
       f.tenant_id AS folio_tenant_id, f.property_id AS folio_property_id
FROM payment_allocations a
LEFT JOIN payment_transactions pt ON pt.id = a.payment_transaction_id
LEFT JOIN reservations r ON r.id = a.reservation_id
LEFT JOIN folios f ON f.id = a.folio_id
WHERE pt.id IS NULL
   OR (a.reservation_id IS NOT NULL AND (
       r.id IS NULL OR r.tenant_id <> pt.tenant_id OR r.property_id <> pt.property_id
   ))
   OR (a.folio_id IS NOT NULL AND (
       f.id IS NULL OR f.tenant_id <> pt.tenant_id OR f.property_id <> pt.property_id
   ));

-- Apply the ALTER statements below only after all preflight queries return zero rows.

-- 1. FOLIOS: candidate keys and scoped parent relationships.
ALTER TABLE folios
    ADD UNIQUE KEY uq_folios_id_property_tenant (id, property_id, tenant_id),
    ADD UNIQUE KEY uq_folios_id_reservation_scope (id, reservation_id, property_id, tenant_id);

ALTER TABLE folios
    ADD CONSTRAINT fk_folios_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_folios_reservation_scope
        FOREIGN KEY (reservation_id, property_id, tenant_id)
        REFERENCES reservations (id, property_id, tenant_id),
    ADD CONSTRAINT fk_folios_stay_scope
        FOREIGN KEY (stay_id, property_id, tenant_id)
        REFERENCES stays (id, property_id, tenant_id);

-- 2. FOLIO ENTRIES: carry scope and enforce folio/reversal ownership.
ALTER TABLE folio_entries
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER folio_id,
    ADD COLUMN property_id BIGINT UNSIGNED NULL AFTER tenant_id;

UPDATE folio_entries fe
INNER JOIN folios f ON f.id = fe.folio_id
SET fe.tenant_id = f.tenant_id,
    fe.property_id = f.property_id;

ALTER TABLE folio_entries
    MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY COLUMN property_id BIGINT UNSIGNED NOT NULL,
    ADD UNIQUE KEY uq_folio_entries_id_folio (id, folio_id),
    ADD INDEX idx_folio_entries_folio_scope (folio_id, property_id, tenant_id),
    ADD INDEX idx_folio_entries_reversal_scope
        (reversal_of_entry_id, folio_id);

ALTER TABLE folio_entries
    ADD CONSTRAINT fk_folio_entries_folio_scope
        FOREIGN KEY (folio_id, property_id, tenant_id)
        REFERENCES folios (id, property_id, tenant_id),
    ADD CONSTRAINT fk_folio_entries_reversal_scope
        FOREIGN KEY (reversal_of_entry_id, folio_id)
        REFERENCES folio_entries (id, folio_id);

-- 3. SERVICE CATEGORIES: add tenant scope from property.
ALTER TABLE service_categories
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER property_id;

UPDATE service_categories sc
INNER JOIN properties p ON p.id = sc.property_id
SET sc.tenant_id = p.tenant_id;

ALTER TABLE service_categories
    MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
    ADD UNIQUE KEY uq_service_categories_id_property_tenant
        (id, property_id, tenant_id);

ALTER TABLE service_categories
    ADD CONSTRAINT fk_service_categories_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- 4. SERVICE ITEMS: tenant scope and category/property integrity.
ALTER TABLE service_items
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER property_id;

UPDATE service_items si
INNER JOIN properties p ON p.id = si.property_id
SET si.tenant_id = p.tenant_id;

ALTER TABLE service_items
    MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
    ADD UNIQUE KEY uq_service_items_id_property_tenant
        (id, property_id, tenant_id),
    ADD INDEX idx_service_items_category_scope
        (category_id, property_id, tenant_id);

ALTER TABLE service_items
    ADD CONSTRAINT fk_service_items_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_service_items_category_scope
        FOREIGN KEY (category_id, property_id, tenant_id)
        REFERENCES service_categories (id, property_id, tenant_id);

-- 5. SERVICE ORDERS: tenant/property/reservation/stay scope.
ALTER TABLE service_orders
    ADD UNIQUE KEY uq_service_orders_id_property_tenant
        (id, property_id, tenant_id),
    ADD UNIQUE KEY uq_service_orders_id_reservation_scope
        (id, reservation_id, property_id, tenant_id);

ALTER TABLE service_orders
    ADD CONSTRAINT fk_service_orders_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_service_orders_reservation_scope
        FOREIGN KEY (reservation_id, property_id, tenant_id)
        REFERENCES reservations (id, property_id, tenant_id),
    ADD CONSTRAINT fk_service_orders_stay_scope
        FOREIGN KEY (stay_id, property_id, tenant_id)
        REFERENCES stays (id, property_id, tenant_id);

-- 6. SERVICE ORDER ITEMS: carry order scope and enforce same-property service item.
ALTER TABLE service_order_items
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER service_order_id,
    ADD COLUMN property_id BIGINT UNSIGNED NULL AFTER tenant_id;

UPDATE service_order_items soi
INNER JOIN service_orders so ON so.id = soi.service_order_id
SET soi.tenant_id = so.tenant_id,
    soi.property_id = so.property_id;

ALTER TABLE service_order_items
    MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY COLUMN property_id BIGINT UNSIGNED NOT NULL,
    ADD INDEX idx_service_order_items_order_scope
        (service_order_id, property_id, tenant_id),
    ADD INDEX idx_service_order_items_item_scope
        (service_item_id, property_id, tenant_id);

ALTER TABLE service_order_items
    ADD CONSTRAINT fk_service_order_items_order_scope
        FOREIGN KEY (service_order_id, property_id, tenant_id)
        REFERENCES service_orders (id, property_id, tenant_id),
    ADD CONSTRAINT fk_service_order_items_service_item_scope
        FOREIGN KEY (service_item_id, property_id, tenant_id)
        REFERENCES service_items (id, property_id, tenant_id);

-- 7. PAYMENT ATTEMPTS: property, reservation and gateway ownership.
ALTER TABLE payment_attempts
    ADD UNIQUE KEY uq_payment_attempts_id_property_tenant
        (id, property_id, tenant_id);

ALTER TABLE payment_attempts
    ADD CONSTRAINT fk_payment_attempts_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_payment_attempts_reservation_scope
        FOREIGN KEY (reservation_id, property_id, tenant_id)
        REFERENCES reservations (id, property_id, tenant_id);

-- Gateway is property-scoped in schema v1; enforce property match.
ALTER TABLE property_payment_gateways
    ADD UNIQUE KEY uq_property_payment_gateways_id_property
        (id, property_id);

ALTER TABLE payment_attempts
    ADD INDEX idx_payment_attempts_gateway_property (gateway_id, property_id),
    ADD CONSTRAINT fk_payment_attempts_gateway_property
        FOREIGN KEY (gateway_id, property_id)
        REFERENCES property_payment_gateways (id, property_id);

-- 8. PAYMENT TRANSACTIONS: enforce tenant/property/reservation/attempt scope.
ALTER TABLE payment_transactions
    ADD UNIQUE KEY uq_payment_transactions_id_property_tenant
        (id, property_id, tenant_id);

ALTER TABLE payment_transactions
    ADD CONSTRAINT fk_payment_transactions_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_payment_transactions_reservation_scope
        FOREIGN KEY (reservation_id, property_id, tenant_id)
        REFERENCES reservations (id, property_id, tenant_id),
    ADD CONSTRAINT fk_payment_transactions_attempt_scope
        FOREIGN KEY (payment_attempt_id, property_id, tenant_id)
        REFERENCES payment_attempts (id, property_id, tenant_id);

-- 9. PAYMENT ALLOCATIONS: carry transaction scope and enforce linked records.
ALTER TABLE payment_allocations
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER payment_transaction_id,
    ADD COLUMN property_id BIGINT UNSIGNED NULL AFTER tenant_id;

UPDATE payment_allocations a
INNER JOIN payment_transactions pt ON pt.id = a.payment_transaction_id
SET a.tenant_id = pt.tenant_id,
    a.property_id = pt.property_id;

ALTER TABLE payment_allocations
    MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY COLUMN property_id BIGINT UNSIGNED NOT NULL,
    ADD INDEX idx_payment_allocations_transaction_scope
        (payment_transaction_id, property_id, tenant_id),
    ADD INDEX idx_payment_allocations_reservation_scope
        (reservation_id, property_id, tenant_id),
    ADD INDEX idx_payment_allocations_folio_scope
        (folio_id, property_id, tenant_id);

ALTER TABLE payment_allocations
    ADD CONSTRAINT fk_payment_allocations_transaction_scope
        FOREIGN KEY (payment_transaction_id, property_id, tenant_id)
        REFERENCES payment_transactions (id, property_id, tenant_id),
    ADD CONSTRAINT fk_payment_allocations_reservation_scope
        FOREIGN KEY (reservation_id, property_id, tenant_id)
        REFERENCES reservations (id, property_id, tenant_id),
    ADD CONSTRAINT fk_payment_allocations_folio_scope
        FOREIGN KEY (folio_id, property_id, tenant_id)
        REFERENCES folios (id, property_id, tenant_id);

-- After successful execution, verify every new FK using information_schema.
-- Do not mark this migration complete until all expected column mappings exist.
