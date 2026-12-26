# StayOps Team Development Guidelines

## 1. Git branches
- `main`: stable, release-ready code.
- `develop`: integration branch maintained by Afsal.
- `afsal-ahamed`, `pradeep-khan`, `yogeshwaran`: individual development branches, each created from `develop`.
- Developers commit and push to their own branch. No direct pushes to `develop` or `main`.
- Submit a Pull Request from the personal branch into `develop`. Afsal reviews and merges.
- Commit and push meaningful completed work daily. Integrate reviewed work at least weekly; do not wait until the entire module or project is complete.
- Before starting work, sync the personal branch with the latest approved `develop` changes using the agreed GitHub Desktop workflow.

## 2. Module boundaries
- Module-specific frontend and backend code belongs inside that module's folders.
- Module-specific CSS, JavaScript, images, routes, services, tests and migrations stay with the module.
- Do not edit another module's internal files without coordination with its owner.
- Do not duplicate shared functionality inside modules.

## 3. Shared code
- Put code in `frontend/src/shared` or `backend/app/Shared` only when it is genuinely reusable by multiple modules.
- Shared files have a primary maintainer. Coordinate before changing them.
- Keep central entry points small: `backend/routes/api.php`, frontend app bootstrap/router and module registry should load or register module contributions, not contain every module's implementation.
- Prefer explicit contracts/interfaces and documented public methods for module-to-module use. Avoid reaching into another module's internal repositories or models.

## 4. API and routes
- Each backend module registers its own routes in its module route file.
- `backend/routes/api.php` is the central route loader and is changed only through coordination/review.
- API base path: `/api/v1`.
- Document request/response shapes, authentication, tenant/property context, errors and ownership in `docs/api` before cross-module integration.

## 5. Database
- Each module owns its migration files in its own `database/migrations/<module>/` directory.
- Migration filenames/identifiers must be globally unique and ordered by the migration runner; do not rely only on per-folder numbering.
- Do not modify another module's tables or shared tables without agreement and central review.
- Use InnoDB, utf8mb4, UTC timestamps and DECIMAL for monetary values.
- Treat the current SQL schema as a planning baseline, not production-validated schema.

## 6. CSS and JavaScript
- Keep module-specific styles and scripts inside that module's frontend folder.
- Prefix CSS classes with a module-specific namespace, e.g. `.booking-*`, `.housekeeping-*`.
- Avoid global JavaScript variables; use module namespaces or ES modules where the chosen loading setup supports them.
- Shared CSS/JS belongs in `frontend/src/shared` and requires coordination.
- Load only the assets needed by the page/module.

## 7. Pull Request checklist
- PR targets `develop`, not `main`.
- State module, feature, files changed and any shared-file changes.
- Include migration/API contract changes where relevant.
- Test the module and note test results.
- Check tenant/property isolation and authorization for data access.
- Resolve conflicts and obtain module-owner review before merge.

## 8. Security
- Never commit `.env`, secrets, API keys, credentials, real guest data or production backups.
- Keep private uploads outside the public web root.
- Validate and authorize every tenant/property-scoped operation server-side.
