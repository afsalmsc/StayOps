-- StayOps Migration 006: Booking and reservation integrity
-- Target: MariaDB 11.4 / InnoDB
-- Prerequisites: schema v1 and Migrations 001-005.
-- BACK UP stayops before execution. MariaDB DDL implicitly commits.
-- Execute statement-by-statement. If any statement fails, STOP; do not rerun
-- the complete migration without inspecting the current schema first.

USE stayops;

-- PREFLIGHT: verify existing reservation, room, rate-plan, guest and hold links.
DROP PROCEDURE IF EXISTS assert_migration_006_preflight;

DELIMITER //
CREATE PROCEDURE assert_migration_006_preflight()
BEGIN
    DECLARE bad_rows BIGINT DEFAULT 0;

    SELECT COUNT(*) INTO bad_rows
    FROM reservations r
    LEFT JOIN properties p
      ON p.id = r.property_id AND p.tenant_id = r.tenant_id
    WHERE p.id IS NULL
       OR r.departure_date <= r.arrival_date;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 006 stopped: reservation property/tenant mismatch or invalid date range.';
    END IF;

    SELECT COUNT(*) INTO bad_rows
    FROM reservations r
    JOIN guest_hotel_profiles ghp
      ON ghp.id = r.lead_guest_profile_id
    WHERE r.lead_guest_profile_id IS NOT NULL
      AND ghp.tenant_id <> r.tenant_id;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 006 stopped: reservation lead guest belongs to another tenant.';
    END IF;

    SELECT COUNT(*) INTO bad_rows
    FROM reservation_rooms rr
    LEFT JOIN reservations r ON r.id = rr.reservation_id
    LEFT JOIN room_categories rc
      ON rc.id = rr.room_category_id
     AND rc.property_id = r.property_id
     AND rc.tenant_id = r.tenant_id
    LEFT JOIN rate_plans rp
      ON rp.id = rr.rate_plan_id
     AND rp.property_id = r.property_id
     AND rp.tenant_id = r.tenant_id
    WHERE r.id IS NULL
       OR rc.id IS NULL
       OR rp.id IS NULL
       OR rr.departure_date <= rr.arrival_date;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 006 stopped: reservation room category/rate plan/property mismatch or invalid dates.';
    END IF;

    SELECT COUNT(*) INTO bad_rows
    FROM room_allocations ra
    LEFT JOIN reservation_rooms rr ON rr.id = ra.reservation_room_id
    LEFT JOIN rooms rm
      ON rm.id = ra.room_id
     AND rm.property_id = (
         SELECT r.property_id
         FROM reservations r
         WHERE r.id = rr.reservation_id
     )
    WHERE rr.id IS NULL
       OR rm.id IS NULL
       OR ra.allocated_to <= ra.allocated_from;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 006 stopped: room allocation has a cross-property room or invalid time range.';
    END IF;

    SELECT COUNT(*) INTO bad_rows
    FROM booking_holds bh
    LEFT JOIN properties p
      ON p.id = bh.property_id AND p.tenant_id = bh.tenant_id
    WHERE p.id IS NULL;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 006 stopped: booking hold property/tenant mismatch.';
    END IF;

    SELECT COUNT(*) INTO bad_rows
    FROM booking_hold_rooms bhr
    LEFT JOIN booking_holds bh ON bh.id = bhr.booking_hold_id
    LEFT JOIN room_categories rc
      ON rc.id = bhr.room_category_id
     AND rc.property_id = bh.property_id
     AND rc.tenant_id = bh.tenant_id
    WHERE bh.id IS NULL
       OR rc.id IS NULL
       OR bhr.departure_date <= bhr.arrival_date;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 006 stopped: booking hold room category/property mismatch or invalid dates.';
    END IF;

    SELECT COUNT(*) INTO bad_rows
    FROM reservation_cancellations c
    JOIN reservation_rooms rr ON rr.id = c.reservation_room_id
    WHERE c.reservation_room_id IS NOT NULL
      AND rr.reservation_id <> c.reservation_id;

    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000'
          SET MESSAGE_TEXT = 'Migration 006 stopped: cancellation references a reservation room from another reservation.';
    END IF;
END//
DELIMITER ;

CALL assert_migration_006_preflight();
DROP PROCEDURE assert_migration_006_preflight;

-- 1. Candidate keys on parent tables.
ALTER TABLE reservations
    ADD UNIQUE KEY uq_reservations_id_property_tenant (id, property_id, tenant_id),
    ADD UNIQUE KEY uq_reservations_id_tenant (id, tenant_id);

ALTER TABLE guest_hotel_profiles
    ADD UNIQUE KEY uq_guest_hotel_profiles_id_tenant (id, tenant_id);

ALTER TABLE rate_plans
    ADD UNIQUE KEY uq_rate_plans_id_property_tenant (id, property_id, tenant_id);

ALTER TABLE reservation_rooms
    ADD UNIQUE KEY uq_reservation_rooms_id_reservation (id, reservation_id);

ALTER TABLE booking_holds
    ADD UNIQUE KEY uq_booking_holds_id_property_tenant (id, property_id, tenant_id);

-- 2. Add scope columns to reservation_rooms and backfill from its reservation.
ALTER TABLE reservation_rooms
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL,
    ADD COLUMN property_id BIGINT UNSIGNED NULL;

UPDATE reservation_rooms rr
JOIN reservations r ON r.id = rr.reservation_id
SET rr.tenant_id = r.tenant_id,
    rr.property_id = r.property_id;

-- Stop if any row could not be backfilled.
SELECT id, reservation_id
FROM reservation_rooms
WHERE tenant_id IS NULL OR property_id IS NULL;

ALTER TABLE reservation_rooms
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY property_id BIGINT UNSIGNED NOT NULL,
    ADD KEY idx_reservation_rooms_reservation_scope (reservation_id, property_id, tenant_id),
    ADD KEY idx_reservation_rooms_category_scope (room_category_id, property_id, tenant_id),
    ADD KEY idx_reservation_rooms_rate_plan_scope (rate_plan_id, property_id, tenant_id);

-- 3. Enforce reservation tenant/property and lead-guest tenant.
ALTER TABLE reservations
    ADD CONSTRAINT fk_reservations_property_tenant
      FOREIGN KEY (property_id, tenant_id)
      REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_reservations_lead_guest_tenant
      FOREIGN KEY (lead_guest_profile_id, tenant_id)
      REFERENCES guest_hotel_profiles (id, tenant_id);

-- 4. Enforce reservation-room ownership, category and rate plan scope.
ALTER TABLE reservation_rooms
    ADD CONSTRAINT fk_reservation_rooms_reservation_scope
      FOREIGN KEY (reservation_id, property_id, tenant_id)
      REFERENCES reservations (id, property_id, tenant_id),
    ADD CONSTRAINT fk_reservation_rooms_category_scope
      FOREIGN KEY (room_category_id, property_id, tenant_id)
      REFERENCES room_categories (id, property_id, tenant_id),
    ADD CONSTRAINT fk_reservation_rooms_rate_plan_scope
      FOREIGN KEY (rate_plan_id, property_id, tenant_id)
      REFERENCES rate_plans (id, property_id, tenant_id);

-- 5. Enforce reservation-room guest belongs to the same tenant as its reservation.
ALTER TABLE reservation_room_guests
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL;

UPDATE reservation_room_guests rrg
JOIN reservation_rooms rr ON rr.id = rrg.reservation_room_id
SET rrg.tenant_id = rr.tenant_id;

SELECT id, reservation_room_id
FROM reservation_room_guests
WHERE tenant_id IS NULL;

ALTER TABLE reservation_room_guests
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    ADD KEY idx_reservation_room_guests_room_tenant (reservation_room_id, tenant_id),
    ADD KEY idx_reservation_room_guests_profile_tenant (guest_hotel_profile_id, tenant_id);

ALTER TABLE reservation_room_guests
    ADD CONSTRAINT fk_reservation_room_guests_room_tenant
      FOREIGN KEY (reservation_room_id, tenant_id)
      REFERENCES reservation_rooms (id, tenant_id),
    ADD CONSTRAINT fk_reservation_room_guests_profile_tenant
      FOREIGN KEY (guest_hotel_profile_id, tenant_id)
      REFERENCES guest_hotel_profiles (id, tenant_id);

-- 6. Enforce room allocations remain within the reservation's property.
-- Migration 005 already created the required rooms(id, property_id, tenant_id)
-- candidate key, so it is reused here.

ALTER TABLE room_allocations
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL,
    ADD COLUMN property_id BIGINT UNSIGNED NULL;

UPDATE room_allocations ra
JOIN reservation_rooms rr ON rr.id = ra.reservation_room_id
SET ra.tenant_id = rr.tenant_id,
    ra.property_id = rr.property_id;

SELECT id, reservation_room_id, room_id
FROM room_allocations
WHERE tenant_id IS NULL OR property_id IS NULL;

ALTER TABLE room_allocations
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY property_id BIGINT UNSIGNED NOT NULL,
    ADD KEY idx_room_allocations_reservation_scope (reservation_room_id, property_id, tenant_id),
    ADD KEY idx_room_allocations_room_scope (room_id, property_id, tenant_id);

ALTER TABLE room_allocations
    ADD CONSTRAINT fk_room_allocations_reservation_room_scope
      FOREIGN KEY (reservation_room_id, property_id, tenant_id)
      REFERENCES reservation_rooms (id, property_id, tenant_id),
    ADD CONSTRAINT fk_room_allocations_room_scope
      FOREIGN KEY (room_id, property_id, tenant_id)
      REFERENCES rooms (id, property_id, tenant_id);

-- 7. Enforce booking hold and held room category scope.
ALTER TABLE booking_hold_rooms
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL,
    ADD COLUMN property_id BIGINT UNSIGNED NULL;

UPDATE booking_hold_rooms bhr
JOIN booking_holds bh ON bh.id = bhr.booking_hold_id
SET bhr.tenant_id = bh.tenant_id,
    bhr.property_id = bh.property_id;

SELECT id, booking_hold_id
FROM booking_hold_rooms
WHERE tenant_id IS NULL OR property_id IS NULL;

ALTER TABLE booking_hold_rooms
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY property_id BIGINT UNSIGNED NOT NULL,
    ADD KEY idx_booking_hold_rooms_hold_scope (booking_hold_id, property_id, tenant_id),
    ADD KEY idx_booking_hold_rooms_category_scope (room_category_id, property_id, tenant_id);

ALTER TABLE booking_holds
    ADD CONSTRAINT fk_booking_holds_property_tenant
      FOREIGN KEY (property_id, tenant_id)
      REFERENCES properties (id, tenant_id);

ALTER TABLE booking_hold_rooms
    ADD CONSTRAINT fk_booking_hold_rooms_hold_scope
      FOREIGN KEY (booking_hold_id, property_id, tenant_id)
      REFERENCES booking_holds (id, property_id, tenant_id),
    ADD CONSTRAINT fk_booking_hold_rooms_category_scope
      FOREIGN KEY (room_category_id, property_id, tenant_id)
      REFERENCES room_categories (id, property_id, tenant_id);

-- 8. Ensure a cancellation's optional reservation_room belongs to its reservation.
ALTER TABLE reservation_cancellations
    ADD KEY idx_reservation_cancellations_room_reservation (reservation_room_id, reservation_id);

ALTER TABLE reservation_cancellations
    ADD CONSTRAINT fk_reservation_cancellations_room_reservation
      FOREIGN KEY (reservation_room_id, reservation_id)
      REFERENCES reservation_rooms (id, reservation_id);

-- 9. Data-integrity verification. Each query below must return zero rows.
SELECT r.id, r.property_id, r.tenant_id
FROM reservations r
LEFT JOIN properties p ON p.id = r.property_id AND p.tenant_id = r.tenant_id
WHERE p.id IS NULL;

SELECT rr.id, rr.reservation_id, rr.property_id, rr.tenant_id
FROM reservation_rooms rr
LEFT JOIN reservations r
  ON r.id = rr.reservation_id
 AND r.property_id = rr.property_id
 AND r.tenant_id = rr.tenant_id
WHERE r.id IS NULL;

SELECT ra.id, ra.reservation_room_id, ra.room_id
FROM room_allocations ra
LEFT JOIN reservation_rooms rr
  ON rr.id = ra.reservation_room_id
 AND rr.property_id = ra.property_id
 AND rr.tenant_id = ra.tenant_id
LEFT JOIN rooms rm
  ON rm.id = ra.room_id
 AND rm.property_id = ra.property_id
 AND rm.tenant_id = ra.tenant_id
WHERE rr.id IS NULL OR rm.id IS NULL;

SELECT bhr.id, bhr.booking_hold_id, bhr.room_category_id
FROM booking_hold_rooms bhr
LEFT JOIN booking_holds bh
  ON bh.id = bhr.booking_hold_id
 AND bh.property_id = bhr.property_id
 AND bh.tenant_id = bhr.tenant_id
LEFT JOIN room_categories rc
  ON rc.id = bhr.room_category_id
 AND rc.property_id = bhr.property_id
 AND rc.tenant_id = bhr.tenant_id
WHERE bh.id IS NULL OR rc.id IS NULL;

SELECT c.id, c.reservation_id, c.reservation_room_id
FROM reservation_cancellations c
JOIN reservation_rooms rr ON rr.id = c.reservation_room_id
WHERE c.reservation_room_id IS NOT NULL
  AND rr.reservation_id <> c.reservation_id;

-- 10. Verify the new foreign keys. If needed, use TABLE_SCHEMA = 'stayops'
-- instead of DATABASE() when running this query from phpMyAdmin.
SELECT
    TABLE_NAME,
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = DATABASE()
  AND CONSTRAINT_NAME IN (
      'fk_reservations_property_tenant',
      'fk_reservations_lead_guest_tenant',
      'fk_reservation_rooms_reservation_scope',
      'fk_reservation_rooms_category_scope',
      'fk_reservation_rooms_rate_plan_scope',
      'fk_reservation_room_guests_room_tenant',
      'fk_reservation_room_guests_profile_tenant',
      'fk_room_allocations_reservation_room_scope',
      'fk_room_allocations_room_scope',
      'fk_booking_holds_property_tenant',
      'fk_booking_hold_rooms_hold_scope',
      'fk_booking_hold_rooms_category_scope',
      'fk_reservation_cancellations_room_reservation'
  )
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;

-- APPLICATION-LEVEL REQUIREMENTS:
-- A. Enforce arrival_date < departure_date and occupancy limits from room_categories.
-- B. Check rate plan and category are active and valid for the complete stay dates.
-- C. Availability must be calculated transactionally across reservations, active
--    holds, room allocations, room blocks and inventory adjustments.
-- D. Prevent overlapping ACTIVE allocations for the same room using transaction
--    locking; a foreign key cannot enforce date/time overlap.
-- E. Expire holds atomically; never rely only on a client-side expiry timer.
-- F. Use idempotency keys for booking creation/payment-related requests and lock
--    inventory rows while confirming a reservation.
-- G. A guest_hotel_profile may be tenant-wide (property_id NULL) or property-specific.
--    The lead-guest FK enforces tenant scope; application logic must additionally
--    allow property_id NULL or require it to equal the reservation property.
-- H. Validate cancellation scope, policy snapshot, penalty/refund calculations and
--    status transitions in a transaction; preserve cancellation/status history.
-- I. Reconcile reservation totals against reservation_pricing_lines and payment
--    records in application/service logic; CHECK constraints alone are insufficient.
