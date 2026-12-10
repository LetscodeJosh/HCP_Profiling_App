# Release Notes — HCP Nexus Dental `v.1.2.0-beta.18` (Build `43`)

- **Branch**: `staging-dental`
- **Git Tag**: `dental-v1.2.0-beta.18`
- **App Variant / Environment**: Dental (`com.pims.hcpnexus.dental`) — Staging (`https://staging.pmii-marketing.com`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — no `.apk` / `.aab` built automatically)

## What's New (Stakeholder Summary)
**Fixed Propose New Institution Step 3 location pickers on Dental Staging so Region IV-A (CALABARZON), NCR, Negros Island Region (NIR), and NO REGION display exact ERPNext PSGC provinces, cities/municipalities, and barangays.**
- Fixed `Region IV-A (CALABARZON)` so all 5 provinces (Batangas, Cavite, Laguna, Quezon, Rizal) and their cities/municipalities load accurately.
- Removed the duplicate standalone `Metro Manila` entry under `NCR`, showing only the 17 official ERPNext `Metro Manila-*` city/district options.
- Fixed `Negros Island Region (NIR)` so `Negros Occidental`, `Negros Oriental`, and `Siquijor` along with all their cities/municipalities display properly.
- Added the `Barangay` selector and complete `NO REGION` → `NO PROVINCE` → `NO CITY` → `NO BARANGAY` automatic cascading aligned 1:1 with the ERPNext PSGC Location tree.
