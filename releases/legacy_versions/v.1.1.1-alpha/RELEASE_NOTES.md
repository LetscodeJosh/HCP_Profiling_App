# HCP Nexus App — Release Notes (`v.1.1.1-alpha` / Build 8)

- **Version:** `v.1.1.1-alpha` (`versionName: 1.1.1`, `versionCode: 8`)
- **Release Date:** December 6, 2026
- **Branch / Environment:** `staging`
- **Android APK:** `HCP_Profiling_V.1.1.1-alpha.apk`

---

## What's New (Stakeholder & UAT Summary)

**One-Line Summary:** Fixed Existing Doctor offline sync status, added silent consent geotagging with an interactive location pin map visible strictly inside the ERPNext `HCP Profile Submission` DocType (hidden from MedReps and DSMs in the mobile app), enabled secure offline sign-in after first online login, and polished Step 2 buttons and the Dashboard header.

- **Accurate Existing Doctor Sync Status** — Synced offline Existing Doctor updates now show **Processed** (matching online mode) instead of getting stuck as **Draft**.
- **Silent Field Geotagging (ERPNext DocType Only)** — Silently captures GPS coordinates and specific address on Step 1 doctor consent confirmation and records the location pin map exclusively inside the ERPNext `HCP Profile Submission` DocType — completely hidden inside the mobile app for MedReps and DSMs.
- **Secure Offline Sign-In** — After signing in once with internet, users can log in even while offline using protected local storage that stays hidden from MedReps and DSMs (Manager-only access).
- **Cleaner Step 2 Buttons & Centered Dashboard Title** — Removed duplicate `+` icons, matched all Step 2 button colors (including **Propose New Institution**), and centered **HCP Dashboard** at the top of the home screen.

---

## Verification Summary
- Static Analysis (`flutter analyze --no-fatal-infos`): **0 errors, 0 warnings**
- Automated Tests (`flutter test --no-pub`): **137/137 passed**
- Architectural Tech-Debt Audit (`.github/scripts/audit_tech_debt.py`): **5/5 PASS — GRADE A+**
