# Release Notes — `v.1.7.2-alpha` (Build 69, `dev` Shared Development)

**Release Date:** December 11, 2026  
**Branch:** `dev`  
**Git Tag:** `v1.7.2-alpha.1`  
**Server Target:** Development (`https://dev.pmii-marketing.com`)  
**Variant:** General HCP (`AppVariant.general`)

---

## What's New (Non-Technical Summary)

**One-Line Summary:** Fixed Existing HCP profile updates getting stuck in `Draft` status when adding or changing doctor specializations so every submitted update reliably finishes as `Processed`.

- **Reliable `Processed` Status on Existing HCP Updates:** Existing doctor updates adding specialties without a sub-specialty (such as General Dentistry or Orthodontics) now automatically recover from ERPNext's `sub_specialty` summary error and complete cleanly as `Processed`.
- **Clean Specialty Masterlist Upgrade:** Automatically replaces placeholder *"No Specialty"* entries on updated doctor records once real specializations are added, without affecting other programs' `HCP Account` records.
- **Complete Summary of Changes Retained:** Preserves the human-readable Summary of Changes, Dental Privacy Consent details, and Geotag verification card after the submission is marked `Processed`.

---

## Technical Verification
- `flutter analyze --no-pub --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 238/238 passing (including 4 new recovery tests in `test/existing_hcp_sub_specialty_recovery_test.dart`)
- `.github/scripts/audit_tech_debt.py`: Grade A+ (5/5 invariants)
- Verified end-to-end live on Dev (`https://dev.pmii-marketing.com`)
- Local `.apk`/`.aab` binaries deferred (`binariesDeferred: true`)
