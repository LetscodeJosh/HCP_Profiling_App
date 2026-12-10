# Release Notes — HCP Nexus `v.1.6.3-alpha` (Build `42`)

- **Branch**: `dev`
- **Git Tag**: `v1.6.3-alpha.1`
- **App Variant / Environment**: General (`com.pims.hcpnexus`) — Development (`https://dev.pmii-marketing.com`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — no `.apk` / `.aab` built automatically)

## What's New (Stakeholder Summary)
**Fixed Propose New Institution Step 3 location pickers so Region IV-A (CALABARZON), NCR, Negros Island Region (NIR), and NO REGION display exact ERPNext PSGC provinces, cities/municipalities, and barangays.**
- Fixed `Region IV-A (CALABARZON)` so all 5 provinces (Batangas, Cavite, Laguna, Quezon, Rizal) and their cities/municipalities load accurately.
- Removed the duplicate standalone `Metro Manila` entry under `NCR`, showing only the 17 official ERPNext `Metro Manila-*` city/district options.
- Fixed `Negros Island Region (NIR)` so `Negros Occidental`, `Negros Oriental`, and `Siquijor` along with all their cities/municipalities display properly.
- Added the `Barangay` selector and complete `NO REGION` → `NO PROVINCE` → `NO CITY` → `NO BARANGAY` automatic cascading aligned 1:1 with the ERPNext PSGC Location tree.
