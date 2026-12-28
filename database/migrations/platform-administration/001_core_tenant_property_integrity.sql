-- StayOps Migration 001: Core tenant/property integrity
-- Target: MariaDB 11.4 / InnoDB
-- Apply to a database created from StayOps schema v1.
-- IMPORTANT: Take a backup and run the preflight checks on a staging copy first.
-- DDL statements cause implicit commits in MariaDB; this migration is not atomic.

-- 1. Add composite candidate keys required by tenant-aware foreign keys.
ALTER TABLE properties
  ADD UNIQUE KEY uq_properties_id_tenant (id, tenant_id);

ALTER TABLE tenant_users
  ADD UNIQUE KEY uq_tenant_users_id_tenant (id, tenant_id);

-- 2. Add tenant_id to property assignments and backfill it from tenant_users.
ALTER TABLE property_user_assignments
  ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER tenant_user_id;

UPDATE property_user_assignments pua
JOIN tenant_users tu ON tu.id = pua.tenant_user_id
SET pua.tenant_id = tu.tenant_id;

-- 3. Stop here if any assignment is incomplete or crosses tenant boundaries.
DELIMITER //
CREATE PROCEDURE assert_property_assignment_tenant_integrity()
BEGIN
  DECLARE bad_rows BIGINT DEFAULT 0;

  SELECT COUNT(*) INTO bad_rows
  FROM property_user_assignments pua
  LEFT JOIN tenant_users tu ON tu.id = pua.tenant_user_id
  LEFT JOIN properties p ON p.id = pua.property_id
  WHERE pua.tenant_id IS NULL
     OR tu.id IS NULL
     OR p.id IS NULL
     OR tu.tenant_id <> pua.tenant_id
     OR p.tenant_id <> pua.tenant_id;

  IF bad_rows > 0 THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Migration stopped: property_user_assignments contains missing or cross-tenant relationships. Resolve these rows before continuing.';
  END IF;
END//
DELIMITER ;

CALL assert_property_assignment_tenant_integrity();
DROP PROCEDURE assert_property_assignment_tenant_integrity;

-- 4. Make tenant_id mandatory and index the composite relationships.
ALTER TABLE property_user_assignments
  MODIFY COLUMN tenant_id BIGINT UNSIGNED NOT NULL,
  ADD KEY idx_pua_tenant_user (tenant_user_id, tenant_id),
  ADD KEY idx_pua_property_tenant (property_id, tenant_id);

-- 5. Replace the two independent foreign keys with tenant-aware foreign keys.
-- The default MariaDB-generated names for the original schema are used here.
ALTER TABLE property_user_assignments
  DROP FOREIGN KEY property_user_assignments_ibfk_1,
  DROP FOREIGN KEY property_user_assignments_ibfk_2,
  ADD CONSTRAINT fk_pua_tenant_user
    FOREIGN KEY (tenant_user_id, tenant_id)
    REFERENCES tenant_users (id, tenant_id),
  ADD CONSTRAINT fk_pua_property_tenant
    FOREIGN KEY (property_id, tenant_id)
    REFERENCES properties (id, tenant_id);

-- 6. Verification queries: both should return zero rows.
SELECT pua.id, pua.tenant_user_id, pua.property_id, pua.tenant_id,
       tu.tenant_id AS tenant_user_tenant_id,
       p.tenant_id AS property_tenant_id
FROM property_user_assignments pua
JOIN tenant_users tu ON tu.id = pua.tenant_user_id
JOIN properties p ON p.id = pua.property_id
WHERE pua.tenant_id <> tu.tenant_id
   OR pua.tenant_id <> p.tenant_id;

-- Confirm the new foreign keys and indexes:
SHOW CREATE TABLE property_user_assignments;
