-- StayOps Migration 002: User roles, permissions and invitations
-- Target: MariaDB 11.4 / InnoDB
-- Prerequisite: schema v1 plus Migration 001 completed successfully.
-- Take a backup and test on a staging copy first. DDL statements implicitly commit.
-- This migration adds relational safeguards; conditional PLATFORM-scope authorization
-- still requires application-level validation as documented below.

USE stayops;

-- PREFLIGHT: stop if existing records violate the relationships being hardened.
DROP PROCEDURE IF EXISTS assert_migration_002_preflight;
DELIMITER //
CREATE PROCEDURE assert_migration_002_preflight()
BEGIN
    DECLARE bad_rows BIGINT DEFAULT 0;

    -- A tenant/property role must carry a tenant; a platform role must not.
    SELECT COUNT(*) INTO bad_rows
    FROM roles
    WHERE (scope_type = 'PLATFORM' AND tenant_id IS NOT NULL)
       OR (scope_type IN ('TENANT','PROPERTY') AND tenant_id IS NULL);
    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Migration 002 stopped: roles contain invalid tenant/scope combinations.';
    END IF;

    -- Scope columns on assignments must agree with the referenced role.
    SELECT COUNT(*) INTO bad_rows
    FROM user_role_assignments ura
    JOIN roles r ON r.id = ura.role_id
    WHERE ura.scope_type <> r.scope_type
       OR NOT (ura.tenant_id <=> r.tenant_id)
       OR (ura.scope_type = 'PLATFORM' AND ura.property_id IS NOT NULL)
       OR (ura.scope_type = 'TENANT' AND ura.property_id IS NOT NULL)
       OR (ura.scope_type = 'PROPERTY' AND (ura.tenant_id IS NULL OR ura.property_id IS NULL));
    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Migration 002 stopped: user role assignments do not match their role scope.';
    END IF;

    -- Tenant-scoped assignments must refer to an existing membership.
    SELECT COUNT(*) INTO bad_rows
    FROM user_role_assignments ura
    LEFT JOIN tenant_users tu
      ON tu.user_id = ura.user_id AND tu.tenant_id = ura.tenant_id
    WHERE ura.tenant_id IS NOT NULL AND tu.id IS NULL;
    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Migration 002 stopped: tenant role assignments lack matching tenant membership.';
    END IF;

    -- Property-scoped role assignments must point to a property in that tenant.
    SELECT COUNT(*) INTO bad_rows
    FROM user_role_assignments ura
    LEFT JOIN properties p
      ON p.id = ura.property_id AND p.tenant_id = ura.tenant_id
    WHERE ura.property_id IS NOT NULL AND p.id IS NULL;
    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Migration 002 stopped: role assignments contain cross-tenant properties.';
    END IF;

    -- Invitation property, when supplied, must belong to its tenant.
    SELECT COUNT(*) INTO bad_rows
    FROM user_invitations ui
    LEFT JOIN properties p
      ON p.id = ui.property_id AND p.tenant_id = ui.tenant_id
    WHERE ui.property_id IS NOT NULL AND p.id IS NULL;
    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Migration 002 stopped: invitations contain cross-tenant properties.';
    END IF;

    -- A tenant/scope/key must be unique, including global (NULL tenant) roles.
    SELECT COUNT(*) INTO bad_rows
    FROM (
      SELECT COALESCE(tenant_id, 0) AS tenant_scope_key, scope_type, role_key
      FROM roles
      GROUP BY COALESCE(tenant_id, 0), scope_type, role_key
      HAVING COUNT(*) > 1
    ) duplicates_found;
    IF bad_rows > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Migration 002 stopped: duplicate role keys exist within the same tenant and scope.';
    END IF;
END//
DELIMITER ;
CALL assert_migration_002_preflight();
DROP PROCEDURE assert_migration_002_preflight;

-- 1. Candidate keys for composite relationships.
ALTER TABLE tenant_users
  ADD UNIQUE KEY uq_tenant_users_user_tenant (user_id, tenant_id);

ALTER TABLE roles
  ADD UNIQUE KEY uq_roles_id_tenant_scope (id, tenant_id, scope_type),
  ADD COLUMN tenant_scope_key BIGINT UNSIGNED
    AS (COALESCE(tenant_id, 0)) PERSISTENT,
  ADD UNIQUE KEY uq_roles_tenant_scope_key (tenant_scope_key, scope_type, role_key);

-- 2. Enforce role scope and tenant membership on assignments.
ALTER TABLE user_role_assignments
  ADD KEY idx_ura_user_tenant (user_id, tenant_id),
  ADD KEY idx_ura_property_tenant (property_id, tenant_id),
  ADD KEY idx_ura_role_tenant_scope (role_id, tenant_id, scope_type),
  ADD CONSTRAINT fk_ura_user_tenant
    FOREIGN KEY (user_id, tenant_id)
    REFERENCES tenant_users (user_id, tenant_id),
  ADD CONSTRAINT fk_ura_property_tenant
    FOREIGN KEY (property_id, tenant_id)
    REFERENCES properties (id, tenant_id),
  ADD CONSTRAINT fk_ura_role_tenant_scope
    FOREIGN KEY (role_id, tenant_id, scope_type)
    REFERENCES roles (id, tenant_id, scope_type);

-- 3. Enforce invitation property/tenant consistency.
ALTER TABLE user_invitations
  ADD KEY idx_user_invitations_property_tenant (property_id, tenant_id),
  ADD CONSTRAINT fk_user_invitations_property_tenant
    FOREIGN KEY (property_id, tenant_id)
    REFERENCES properties (id, tenant_id);

-- 4. Verification: each query should return zero rows.
SELECT ura.id, ura.user_id, ura.role_id, ura.scope_type, ura.tenant_id, ura.property_id
FROM user_role_assignments ura
LEFT JOIN roles r
  ON r.id = ura.role_id
 AND r.tenant_id <=> ura.tenant_id
 AND r.scope_type = ura.scope_type
WHERE r.id IS NULL;

SELECT ui.id, ui.tenant_id, ui.property_id, p.tenant_id AS property_tenant_id
FROM user_invitations ui
JOIN properties p ON p.id = ui.property_id
WHERE ui.tenant_id <> p.tenant_id;

-- Confirm constraints:
SHOW CREATE TABLE roles;
SHOW CREATE TABLE user_role_assignments;
SHOW CREATE TABLE user_invitations;

-- APPLICATION-LEVEL REQUIREMENTS (not expressible as conditional FKs here):
-- A. PLATFORM role assignment requires an active platform_user_assignments row.
-- B. TENANT role assignment requires an active tenant_users membership.
-- C. PROPERTY role assignment requires active tenant membership AND active
--    property_user_assignments access to that property.
-- D. Recheck role scope, membership status, property status, starts_at, expires_at
--    and revoked_at on every authorization decision; never trust client-supplied IDs.
-- E. An invitation's invited_by must be authorized for the invitation's tenant/property.
-- F. Accepting an invitation must validate its token, status and expiry, then create
--    or reactivate the correct tenant membership and property assignment transactionally.
-- G. Role permission changes and role assignments must be audited.
