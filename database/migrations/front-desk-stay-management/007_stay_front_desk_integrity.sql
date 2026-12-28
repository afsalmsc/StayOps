-- StayOps Migration 007
-- Stay & Front Desk Integrity
-- Target: MariaDB 11.4 / MySQL-compatible
-- Save in: database/migrations/front-desk-stay-management/007_stay_front_desk_integrity.sql
--
-- Applied and verified against the local stayops database.
-- Original schema v1 remains unchanged.
-- Preflight checks found no orphaned or cross-tenant/property relationships.
-- stay_rooms and checkin_checkout_records were empty during migration.
-- Existing single-column foreign keys were retained.

-- 1. STAYS
ALTER TABLE stays
    ADD UNIQUE KEY uq_stays_id_property_tenant (id, property_id, tenant_id),
    ADD UNIQUE KEY uq_stays_id_tenant (id, tenant_id),
    ADD UNIQUE KEY uq_stays_id_property (id, property_id);

ALTER TABLE stays
    ADD CONSTRAINT fk_stays_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_stays_reservation_scope
        FOREIGN KEY (reservation_id, property_id, tenant_id)
        REFERENCES reservations (id, property_id, tenant_id);

-- 2. STAY_ROOMS
ALTER TABLE stay_rooms
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER stay_id,
    ADD COLUMN property_id BIGINT UNSIGNED NULL AFTER tenant_id;

UPDATE stay_rooms sr
INNER JOIN stays s ON s.id = sr.stay_id
SET sr.tenant_id = s.tenant_id,
    sr.property_id = s.property_id;

ALTER TABLE stay_rooms
    MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY COLUMN property_id BIGINT UNSIGNED NOT NULL;

ALTER TABLE stay_rooms
    ADD UNIQUE KEY uq_stay_rooms_id_property_tenant (id, property_id, tenant_id),
    ADD INDEX idx_stay_rooms_stay_scope (stay_id, property_id, tenant_id),
    ADD INDEX idx_stay_rooms_reservation_room_scope (reservation_room_id, property_id, tenant_id),
    ADD INDEX idx_stay_rooms_room_scope (room_id, property_id, tenant_id);

ALTER TABLE stay_rooms
    ADD CONSTRAINT fk_stay_rooms_stay_scope
        FOREIGN KEY (stay_id, property_id, tenant_id)
        REFERENCES stays (id, property_id, tenant_id),
    ADD CONSTRAINT fk_stay_rooms_reservation_room_scope
        FOREIGN KEY (reservation_room_id, property_id, tenant_id)
        REFERENCES reservation_rooms (id, property_id, tenant_id),
    ADD CONSTRAINT fk_stay_rooms_room_scope
        FOREIGN KEY (room_id, property_id, tenant_id)
        REFERENCES rooms (id, property_id, tenant_id);

-- 3. CHECKIN_CHECKOUT_RECORDS
ALTER TABLE checkin_checkout_records
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER stay_id,
    ADD COLUMN property_id BIGINT UNSIGNED NULL AFTER tenant_id;

UPDATE checkin_checkout_records c
INNER JOIN stays s ON s.id = c.stay_id
SET c.tenant_id = s.tenant_id,
    c.property_id = s.property_id;

ALTER TABLE checkin_checkout_records
    MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
    MODIFY COLUMN property_id BIGINT UNSIGNED NOT NULL;

ALTER TABLE checkin_checkout_records
    ADD INDEX idx_checkin_records_stay_scope (stay_id, property_id, tenant_id);

ALTER TABLE checkin_checkout_records
    ADD CONSTRAINT fk_checkin_records_stay_scope
        FOREIGN KEY (stay_id, property_id, tenant_id)
        REFERENCES stays (id, property_id, tenant_id);

-- Verified constraint mappings:
-- stays: 2 composite foreign keys (5 column mappings).
-- stay_rooms: 3 composite foreign keys (9 column mappings).
-- checkin_checkout_records: 1 composite foreign key (3 column mappings).
