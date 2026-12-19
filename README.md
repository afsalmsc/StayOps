# PRIFENT StayOps

Starter repository structure for the StayOps modular hotel-management SaaS.

## Team workflow
- `main`: stable/release-ready code.
- `develop`: shared integration branch.
- `feature/<module-name>`: individual module work.
- Keep module implementation inside its assigned frontend/backend module folders.
- Coordinate changes to shared folders, API contracts, and database migrations.
- Never commit secrets, production credentials, private guest data, or database backups.

## Important
This archive provides the agreed starter folder structure only. It does not contain application implementation or a validated production database schema.
