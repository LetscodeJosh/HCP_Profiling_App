# HCP Nexus App — Release Notes (`v.1.1.2-alpha` / Build 9)

- **Version:** `v.1.1.2-alpha` (`versionName: 1.1.2`, `versionCode: 9`)
- **Release Date:** December 7, 2026
- **Branch / Environment:** `staging`
- **Android APK / AAB:** Deferred per request (`binariesDeferred: true`)

---

## What's New (Stakeholder & UAT Summary)

**One-Line Summary:** Made silent consent geotagging server-proof inside ERPNext `HCP Profile Submission` (surviving server overwrites), added instant offline/indoor GPS capture, kept geotagging 100% hidden in the mobile app, and dedicated the local offline database strictly to `pims_hcpnexus_offline.db`.

- **Server-Proof ERPNext Geotag Map** — Persists silent Step 1 location tags via ERPNext's native Comment timeline so the interactive OpenStreetMap pin map reliably appears at the top of `HCP Profile Submission` for both online and offline-synced submissions.
- **Instant Offline/Indoor GPS Fallback** — Immediately captures last-known GPS coordinates on Step 1 consent while refining with live GPS in the background and resolving full street/city/province upon reconnect.
- **Zero Mobile App Visibility** — Geotagging, coordinates, map UI, and audit comments stay completely invisible across all mobile screens and rejection views for MedReps and DSMs.
- **Dedicated Local SQLite Database** — Renamed local offline queue and secure login vault storage to `pims_hcpnexus_offline.db`.

---

## Verification Summary
- Static Analysis (`flutter analyze --no-fatal-infos`): **0 errors, 0 warnings**
- Automated Tests (`flutter test --no-pub`): **138/138 passed**
- Asset Parity, Version Sync, Root Hygiene, Auth Invariance: **PASS** (APK/AAB intentionally deferred per request)
