-- StayOps Migration 013: Hotel Website & CMS Integrity
-- Target: MariaDB 11.4 / InnoDB
-- Prerequisites: schema v1 and completed migrations 001-012.
-- Save in: database/migrations/hotel-website-cms/013_hotel_website_cms_integrity.sql
--
-- IMPORTANT:
-- 1. Take a full database backup before execution.
-- 2. Run against the stayops database after migrations 001-012.
-- 3. Run preflight checks A-F first. Each must return zero rows.
-- 4. Execute the ALTER statements in order.
-- 5. Run the final verification query and confirm all expected mappings.

USE stayops;

-- ============================================================
-- PREFLIGHT: EACH QUERY MUST RETURN ZERO ROWS
-- ============================================================

-- A. Website site tenant/property scope.
SELECT ws.id, ws.tenant_id, ws.property_id, p.tenant_id AS property_tenant_id
FROM website_sites ws
LEFT JOIN tenants t ON t.id = ws.tenant_id
LEFT JOIN properties p ON p.id = ws.property_id
WHERE t.id IS NULL OR p.id IS NULL OR p.tenant_id <> ws.tenant_id;

-- B. Website pages must reference an existing site; parent pages must
--    belong to the same site.
SELECT wp.id, wp.website_site_id, wp.parent_page_id,
       parent.website_site_id AS parent_site_id
FROM website_pages wp
LEFT JOIN website_sites ws ON ws.id = wp.website_site_id
LEFT JOIN website_pages parent ON parent.id = wp.parent_page_id
WHERE ws.id IS NULL
   OR (wp.parent_page_id IS NOT NULL AND
       (parent.id IS NULL OR parent.website_site_id <> wp.website_site_id));

-- C. Page versions and SEO metadata must reference an existing page.
SELECT 'website_page_versions' AS table_name, v.id AS record_id,
       v.website_page_id
FROM website_page_versions v
LEFT JOIN website_pages wp ON wp.id = v.website_page_id
WHERE wp.id IS NULL
UNION ALL
SELECT 'website_seo_metadata', seo.id, seo.website_page_id
FROM website_seo_metadata seo
LEFT JOIN website_pages wp ON wp.id = seo.website_page_id
WHERE wp.id IS NULL;

-- D. Domains and publications must reference an existing site.
SELECT 'website_domains' AS table_name, d.id AS record_id, d.website_site_id
FROM website_domains d
LEFT JOIN website_sites ws ON ws.id = d.website_site_id
WHERE ws.id IS NULL
UNION ALL
SELECT 'website_publications', pub.id, pub.website_site_id
FROM website_publications pub
LEFT JOIN website_sites ws ON ws.id = pub.website_site_id
WHERE ws.id IS NULL;

-- E. Optional media property must belong to the media asset tenant.
SELECT ma.id, ma.tenant_id, ma.property_id,
       p.tenant_id AS property_tenant_id
FROM media_assets ma
LEFT JOIN tenants t ON t.id = ma.tenant_id
LEFT JOIN properties p ON p.id = ma.property_id
WHERE t.id IS NULL
   OR (ma.property_id IS NOT NULL AND
       (p.id IS NULL OR p.tenant_id <> ma.tenant_id));

-- F. Non-NULL page-version author must be a member of the website site's tenant.
SELECT v.id, v.created_by, ws.tenant_id
FROM website_page_versions v
JOIN website_pages wp ON wp.id = v.website_page_id
JOIN website_sites ws ON ws.id = wp.website_site_id
LEFT JOIN tenant_users tu
       ON tu.user_id = v.created_by
      AND tu.tenant_id = ws.tenant_id
WHERE v.created_by IS NOT NULL
  AND tu.id IS NULL;

-- ============================================================
-- 1. WEBSITE SITES
-- ============================================================

-- Add a tenant-aware candidate key and replace the independent property FK.
ALTER TABLE website_sites
    ADD UNIQUE KEY uq_website_sites_id_tenant_property
        (id, tenant_id, property_id),
    ADD INDEX idx_website_sites_property_tenant (property_id, tenant_id),
    DROP FOREIGN KEY website_sites_ibfk_2,
    ADD CONSTRAINT fk_website_sites_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- ============================================================
-- 2. WEBSITE PAGES
-- ============================================================

-- Add tenant_id inherited from website_sites. This allows every child
-- content record to carry and enforce the same tenant/site scope.
ALTER TABLE website_pages
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER website_site_id;

UPDATE website_pages wp
JOIN website_sites ws ON ws.id = wp.website_site_id
SET wp.tenant_id = ws.tenant_id
WHERE wp.tenant_id IS NULL;

-- This query must return zero rows before continuing.
SELECT id, website_site_id, tenant_id
FROM website_pages
WHERE tenant_id IS NULL;

ALTER TABLE website_pages
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    ADD UNIQUE KEY uq_website_pages_id_site_tenant
        (id, website_site_id, tenant_id),
    ADD INDEX idx_website_pages_site_tenant
        (website_site_id, tenant_id),
    ADD INDEX idx_website_pages_parent_site
        (parent_page_id, website_site_id),
    ADD CONSTRAINT fk_website_pages_site_scope
        FOREIGN KEY (website_site_id, tenant_id)
        REFERENCES website_sites (id, tenant_id),
    ADD CONSTRAINT fk_website_pages_parent_site
        FOREIGN KEY (parent_page_id, website_site_id)
        REFERENCES website_pages (id, website_site_id);

-- ============================================================
-- 3. WEBSITE PAGE VERSIONS
-- ============================================================

ALTER TABLE website_page_versions
    ADD COLUMN website_site_id BIGINT UNSIGNED NULL AFTER website_page_id,
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER website_site_id;

UPDATE website_page_versions v
JOIN website_pages wp ON wp.id = v.website_page_id
SET v.website_site_id = wp.website_site_id,
    v.tenant_id = wp.tenant_id
WHERE v.website_site_id IS NULL OR v.tenant_id IS NULL;

-- This query must return zero rows before continuing.
SELECT id, website_page_id, website_site_id, tenant_id
FROM website_page_versions
WHERE website_site_id IS NULL OR tenant_id IS NULL;

ALTER TABLE website_page_versions
    MODIFY website_site_id BIGINT UNSIGNED NOT NULL,
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    ADD INDEX idx_website_page_versions_page_scope
        (website_page_id, website_site_id, tenant_id),
    ADD INDEX idx_website_page_versions_author_tenant
        (created_by, tenant_id),
    ADD CONSTRAINT fk_website_page_versions_page_scope
        FOREIGN KEY (website_page_id, website_site_id, tenant_id)
        REFERENCES website_pages (id, website_site_id, tenant_id),
    ADD CONSTRAINT fk_website_page_versions_author_tenant
        FOREIGN KEY (created_by, tenant_id)
        REFERENCES tenant_users (user_id, tenant_id);

-- ============================================================
-- 4. WEBSITE SEO METADATA
-- ============================================================

ALTER TABLE website_seo_metadata
    ADD COLUMN website_site_id BIGINT UNSIGNED NULL AFTER website_page_id,
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER website_site_id;

UPDATE website_seo_metadata seo
JOIN website_pages wp ON wp.id = seo.website_page_id
SET seo.website_site_id = wp.website_site_id,
    seo.tenant_id = wp.tenant_id
WHERE seo.website_site_id IS NULL OR seo.tenant_id IS NULL;

-- This query must return zero rows before continuing.
SELECT id, website_page_id, website_site_id, tenant_id
FROM website_seo_metadata
WHERE website_site_id IS NULL OR tenant_id IS NULL;

ALTER TABLE website_seo_metadata
    MODIFY website_site_id BIGINT UNSIGNED NOT NULL,
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    ADD INDEX idx_website_seo_page_scope
        (website_page_id, website_site_id, tenant_id),
    ADD CONSTRAINT fk_website_seo_page_scope
        FOREIGN KEY (website_page_id, website_site_id, tenant_id)
        REFERENCES website_pages (id, website_site_id, tenant_id);

-- ============================================================
-- 5. WEBSITE DOMAINS
-- ============================================================

ALTER TABLE website_domains
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER website_site_id;

UPDATE website_domains d
JOIN website_sites ws ON ws.id = d.website_site_id
SET d.tenant_id = ws.tenant_id
WHERE d.tenant_id IS NULL;

-- This query must return zero rows before continuing.
SELECT id, website_site_id, tenant_id
FROM website_domains
WHERE tenant_id IS NULL;

ALTER TABLE website_domains
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    ADD INDEX idx_website_domains_site_tenant
        (website_site_id, tenant_id),
    ADD CONSTRAINT fk_website_domains_site_scope
        FOREIGN KEY (website_site_id, tenant_id)
        REFERENCES website_sites (id, tenant_id);

-- ============================================================
-- 6. WEBSITE PUBLICATIONS
-- ============================================================

ALTER TABLE website_publications
    ADD COLUMN tenant_id BIGINT UNSIGNED NULL AFTER website_site_id;

UPDATE website_publications pub
JOIN website_sites ws ON ws.id = pub.website_site_id
SET pub.tenant_id = ws.tenant_id
WHERE pub.tenant_id IS NULL;

-- This query must return zero rows before continuing.
SELECT id, website_site_id, tenant_id
FROM website_publications
WHERE tenant_id IS NULL;

ALTER TABLE website_publications
    MODIFY tenant_id BIGINT UNSIGNED NOT NULL,
    ADD INDEX idx_website_publications_site_tenant
        (website_site_id, tenant_id),
    ADD INDEX idx_website_publications_publisher_tenant
        (published_by, tenant_id),
    ADD CONSTRAINT fk_website_publications_site_scope
        FOREIGN KEY (website_site_id, tenant_id)
        REFERENCES website_sites (id, tenant_id),
    ADD CONSTRAINT fk_website_publications_publisher_tenant
        FOREIGN KEY (published_by, tenant_id)
        REFERENCES tenant_users (user_id, tenant_id);

-- ============================================================
-- 7. MEDIA ASSETS
-- ============================================================

-- Keep tenant_id FK. Replace the independent optional property FK.
ALTER TABLE media_assets
    DROP FOREIGN KEY media_assets_ibfk_2,
    ADD INDEX idx_media_assets_property_tenant (property_id, tenant_id),
    ADD CONSTRAINT fk_media_assets_property_tenant
        FOREIGN KEY (property_id, tenant_id)
        REFERENCES properties (id, tenant_id);

-- ============================================================
-- 8. FINAL VERIFICATION
-- ============================================================
-- Expected composite foreign keys and column mappings:
-- website_sites property/tenant: 2
-- website_pages site scope + parent scope: 2 + 2
-- website_page_versions page scope + author tenant: 3 + 2
-- website_seo_metadata page scope: 3
-- website_domains site scope: 2
-- website_publications site scope + publisher tenant: 2 + 2
-- media_assets property/tenant: 2
-- Total: 10 composite foreign keys, 22 column mappings.

SELECT
    TABLE_NAME,
    CONSTRAINT_NAME,
    COLUMN_NAME,
    REFERENCED_TABLE_NAME,
    REFERENCED_COLUMN_NAME
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA = 'stayops'
  AND CONSTRAINT_NAME IN (
      'fk_website_sites_property_tenant',
      'fk_website_pages_site_scope',
      'fk_website_pages_parent_site',
      'fk_website_page_versions_page_scope',
      'fk_website_page_versions_author_tenant',
      'fk_website_seo_page_scope',
      'fk_website_domains_site_scope',
      'fk_website_publications_site_scope',
      'fk_website_publications_publisher_tenant',
      'fk_media_assets_property_tenant'
  )
  AND REFERENCED_TABLE_NAME IS NOT NULL
ORDER BY TABLE_NAME, CONSTRAINT_NAME, ORDINAL_POSITION;

-- APPLICATION-LEVEL REQUIREMENTS:
-- A. Validate page keys/slugs and enforce unique route handling per website.
-- B. Prevent cycles in parent_page_id hierarchy in service logic.
-- C. Only authorized tenant/property users may create, edit, publish or
--    restore website content. Membership FKs do not check active status.
-- D. Publish immutable snapshots transactionally; a failed publication must
--    not partially update the live website.
-- E. Verify custom domains and SSL ownership before activating a domain.
-- F. Enforce media visibility and private storage authorization on every read.
-- G. Validate structured page content and theme configuration against schemas;
--    never execute arbitrary tenant-provided HTML or JavaScript.
-- H. Composite FKs enforce tenant/site consistency, not publication workflow,
--    SEO correctness, domain ownership, user permissions or content safety.
