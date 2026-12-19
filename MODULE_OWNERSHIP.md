# StayOps Module Ownership

## Developer 1 — Platform & Foundation
Frontend: `platform-admin`, `subscriptions`, `tenant-property`
Backend: `PlatformAdmin`, `Subscriptions`, `Tenants`, `Properties`
Primary shared backend maintainer: `backend/app/Core`, `Config`, `Database`, `Middleware`, `Shared`

## Developer 2 — Booking & Guest Experience
Frontend: `booking-inventory`, `website-cms`, `guest-portal`, `front-desk`
Backend: `Booking`, `Inventory`, `Website`, `Guests`, `FrontDesk`
Primary shared frontend maintainer: `frontend/src/app`, `frontend/src/shared`

## Developer 3 — Hotel Operations & Business
Frontend: `housekeeping-maintenance`, `folios-payments`, `staff-workforce`, `notifications`, `reporting`, `integrations`
Backend: `Housekeeping`, `Maintenance`, `Folios`, `Payments`, `Staff`, `Notifications`, `Reporting`, `Integrations`
Coordinates shared integration tests and operational test coverage.

## Shared-file rules
- Module owners work in their assigned module folders.
- Shared files are changed through coordination and pull requests.
- Database migrations are module-organized but centrally reviewed and ordered.
- No developer independently changes an existing shared table or migration.
- Every developer uses a separate feature branch and submits pull requests to `develop`.
