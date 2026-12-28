-- StayOps Migration 011: Reports & Analytics Integrity
-- Target: MariaDB 11.4 / InnoDB
-- Prerequisites: schema v1 and completed migrations 001-010.
-- Save in: database/migrations/reports-analytics/011_reports_analytics_integrity.sql
--
-- IMPORTANT:
-- 1. Take a full database backup before execution.
-- 2. Run against the stayops database after migrations 001-010.
-- 3. Run preflight checks A-G first. Each must return zero rows.
-- 4. Execute the ALTER statements in order.
-- 5. Run the final verification query and confirm every expected mapping.
--
-- Integrity goals:
-- * Property-scoped schedules must reference a property in the same tenant.
-- * Tenant-owned reports/jobs/schedules must reference users who are members
--   of that tenant at the time of record creation (membership FK).
-- * Custom-report references must remain within the same tenant.
-- * Dashboard user ownership must remain within the same tenant.
-- * Report exports inherit tenant scope from their generation job.
-- * Global report definitions and NULL schedule properties remain supported.

USE stayops;

-- ============================================================
-- PREFLIGHT: EACH QUERY MUST RETURN ZERO ROWS
-- ============================================================

-- A. Custom reports: tenant and creator membership must exist.
SELECT cr.id, cr.tenant_id, cr.created_by
FROM custom_reports cr
LEFT JOIN tenants t ON t.id = cr.tenant_id
LEFT JOIN tenant_users tu
       ON tu.user_id = cr.created_by
      AND tu.tenant_id = cr.tenant_id
WHERE t.id IS NULL OR tu.id IS NULL;

-- B. Report schedules: tenant, optional property scope, optional custom report
--    scope, and creator membership must be consistent.
SELECT
    rs.id, rs.tenant_id, rs.property_id, rs.custom_report_id, rs.created_by,
    p.tenant_id AS property_tenant_id,
    cr.tenant_id AS custom_report_tenant_id
FROM report_schedules rs
LEFT JOIN tenants t ON t.id = rs.tenant_id
LEFT JOIN properties p ON p.id = rs.property_id
LEFT JOIN custom_reports cr ON cr.id = rs.custom_report_id
LEFT JOIN tenant_users tu
       ON tu.user_id = rs.created_by
      AND tu.tenant_id = rs.tenant_id
WHERE t.id IS NULL
   OR (rs.property_id IS NOT NULL AND
       (p.id IS NULL OR p.tenant_id <> rs.tenant_id))
   OR (rs.custom_report_id IS NOT NULL AND
       (cr.id IS NULL OR cr.tenant_id <> rs.tenant_id))
   OR tu.id IS NULL;

-- C. Report generation jobs: tenant, optional custom report and requester
--    membership must be consistent.
SELECT
    rj.id, rj.tenant_id, rj.custom_report_id, rj.requested_by,
    cr.tenant_id AS custom_report_tenant_id
FROM report_generation_jobs rj
LEFT JOIN tenants t ON t.id = rj.tenant_id
LEFT JOIN custom_reports cr ON cr.id = rj.custom_report_id
LEFT JOIN tenant_users tu
       ON tu.user_id = rj.requested_by
      AND tu.tenant_id = rj.tenant_id
WHERE t.id IS NULL
   OR (rj.custom_report_id IS NOT NULL AND
       (cr.id IS NULL OR cr.tenant_id <> rj.tenant_id))
   OR tu.id IS NULL;

-- D. Dashboard configurations: tenant must exist; a non-NULL user must be
--    a member of that same tenant.
SELECT dc.id, dc.tenant_id, dc.user_id
FROM dashboard_configurations dc
LEFT JOIN tenants t ON t.id = dc.tenant_id
LEFT JOIN tenant_users tu
       ON tu.user_id = dc.user_id
      AND tu.tenant_id = dc.tenant_id
WHERE t.id IS NULL
   OR (dc.user_id IS NOT NULL AND tu.id IS NULL);

-- E. Every report export must point to an existing generation job.
SELECT re.id, re.job_id
FROM report_exports re
LEFT JOIN report_generation_jobs rj ON rj.id = re.job_id
WHERE rj.id IS NULL;

-- F. Existing report-generation job scope is valid for future export backfill.
SELECT re.id, re.job_id, rj.tenant_id
FROM report_exports re
JOIN report_generation_jobs rj ON rj.id = re.job_id
WHERE rj.tenant_id IS NULL;

-- G. Check for any unexpected NULLs in mandatory tenant scope columns.
SELECT 'custom_reports' AS table_name, COUNT(*) AS invalid_rows
FROM custom_reports WHERE tenant_id IS NULL
UNION ALL
SELECT 'report_schedules', COUNT(*)
FROM report_schedules WHERE tenant_id IS NULL
UNION ALL
SELECT 'report_generation_jobs', COUNT(*)
FROM report_generation_jobs WHERE tenant_id IS NULL
UNION ALL
SELECT 'dashboard_configurations', COUNT(*)
FROM dashboard_configurations WHERE tenant_id IS NULL;

-- ============================================================
-- 1. CUSTOM REPORTS
-- ============================================================

-- Candidate key supports tenant-aware references from schedules and jobs.
ALTER TABLE custom_reports
    ADD UNIQUE KEY uq_custom_reports_id_tenant (id, tenant_id),
    ADD INDEX idx_custom_reports_creator_tenant (created_by, tenant_id),
    ADD CONSTRAINT fk_custom_reports_creator_tenant
        FOREIGN KEY (created_by, tenant_id)
        REFERENCES tenant_users (user_id, tenant_id);

-- ============================================================
-- 2. REPORT SCHEDULES
-- ============================================================

-- Candidate key supports report_exports only indirectly; keep schedule IDs
-- as global primary keys. Replace independent property/custom-report FKs
-- with tenant-aware constraints. Keep the tenant and report-definition FKs.
ALTER TABLE report_schedules
    DROP FOREIGN KEY report_schedules_ibfk_2,
    DROP FOREIGN KEY report_schedules_ibfk_4,
    ADD INDEX idx_report_schedules_property_tenant (property_id, tenant_id),
    ADD INDEX idx_report_schedules_custom_report_tenant
        (custom_report_id, tenant_id),
    ADD INDEX idx_report_schedules_creator_tenant (created_by, tenant_id),
    ADD CONSTRAINT fk_report_schedules_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id),
    ADD CONSTRAINT fk_report_schedules_custom_report_tenant
        FOREIGN KEY (custom_report_id, tenant_id)
        REFERENCES custom_reports (id, tenant_id),
    ADD CONSTRAINT fk_report_schedules_creator_tenant
        FOREIGN KEY (created_by, tenant_id)
        REFERENCES tenant_users (user_id, tenant_id);

-- ============================================================
-- 3. REPORT GENERATION JOBS
-- ============================================================

-- Candidate key allows exports to carry and enforce the same tenant scope.
ALTER TABLE report_generation_jobs
    ADD UNIQUE KEY uq_report_generation_jobs_id_tenant (id, tenant_id),
    ADD INDEX idx_report_generation_jobs_custom_report_tenant
        (custom_report_id, tenant_id),
    ADD INDEX idx_report_generation_jobs_requester_tenant
        (requested_by, tenant_id),
    ADD CONSTRAINT fk_report_generation_jobs_custom_report_tenant
        FOREIGN KEY (custom_report_id, tenant_id)
        REFERENCES custom_reports (id, tenant_id),
    ADD CONSTRAINT fk_report_generation_jobs_requester_tenant
        FOREIGN KEY (requested_by, tenant_id)
        REFERENCES tenant_users (user_id, tenant_id);

-- ============================================================
-- 4. DASHBOARD CONFIGURATIONS
-- ============================================================

ALTER TABLE dashboard_configurations
    ADD INDEX idx_dashboard_configurations_user_tenant (user_id, tenant_id),
    ADD CONSTRAINT fk_dashboard_configurations_user_tenant
        FOREIGN KEY (user_id, tenant_id)
        REFERENCES tenant_users (user_id, tenant_id);

-- ============================================================
-- 5. REPORT EXPORTS
-- ============================================================

-- Inherit tenant scope from the owning generation job.
ALTER TABLE report_exports
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER job_id;

UPDATE report_exports re
JOIN report_generation_jobs rj ON rj.id = re.job_id
SET re.tenant_id = rj.tenant_id
WHERE re.tenant_id IS NULL;

-- This SELECT must return zero rows before continuing.
SELECT id, job_id, tenant_id
FROM report_exports
WHERE tenant_id IS NULL;

ALTER TABLE report_exports
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    ADD INDEX idx_report_exports_job_tenant (job_id, tenant_id),
    ADD CONSTRAINT fk_report_exports_job_tenant
        FOREIGN KEY (job_id, tenant_id)
        REFERENCES report_generation_jobs (id, tenant_id);

-- ============================================================
-- 6. FINAL VERIFICATION
-- ============================================================
-- Expected composite foreign keys and mappings:
-- custom_reports creator: 2
-- report_schedules property/custom report/creator: 2 + 2 + 2
-- report_generation_jobs custom report/requester: 2 + 2
-- dashboard_configurations user: 2
-- report_exports job: 2
-- Total: 8 composite foreign keys, 16 column mappings.

SELECT
    TABLE_NAME,
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = 'stayops'
  AND CONSTRAINT_NAME IN (
      'fk_custom_reports_creator_tenant',
      'fk_report_schedules_property_tenant',
      'fk_report_schedules_custom_report_tenant',
      'fk_report_schedules_creator_tenant',
      'fk_report_generation_jobs_custom_report_tenant',
      'fk_report_generation_jobs_requester_tenant',
      'fk_dashboard_configurations_user_tenant',
      'fk_report_exports_job_tenant'
  )
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;

-- APPLICATION-LEVEL REQUIREMENTS:
-- A. Restrict report definitions/data sources/fields using an allow-list.
--    Never execute arbitrary SQL from custom report configuration.
-- B. Re-check permissions and tenant/property scope when creating, scheduling,
--    executing, downloading or sharing a report.
-- C. Enforce visibility rules (PRIVATE, TENANT, SELECTED_USERS) in queries;
--    the schema FK does not implement selected-user sharing.
-- D. Validate report filters, sort/group fields, date ranges and export format.
-- E. Run large report jobs asynchronously with bounded retries and idempotency.
-- F. Store exports outside the public web root; use authorized, expiring
--    download links and enforce expires_at at download time.
-- G. Apply row-level tenant/property filters to every report data source.
-- H. Dashboard configuration is user-optional; when user_id is non-NULL,
--    the composite FK ensures that user belongs to the same tenant.
-- I. Membership FKs enforce that the user belongs to the tenant, but do not
--    enforce active status, property-level access or report permissions.
