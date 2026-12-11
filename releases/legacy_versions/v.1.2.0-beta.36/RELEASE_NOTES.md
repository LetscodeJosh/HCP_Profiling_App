# Release Notes — `v.1.2.0-beta.36` (Build 70, `staging-dental` Dental Staging)

**Release Date:** December 11, 2026  
**Branch:** `staging-dental`  
**Git Tag:** `dental-v1.2.0-beta.36`  
**Server Target:** Staging (`https://staging.pmii-marketing.com`)  
**Variant:** Dental HCP (`AppVariant.dental`)

---

## What's New (Non-Technical Summary)

**One-Line Summary:** Fixed Existing HCP profile updates getting stuck in `Draft` status when adding or changing dental specializations so every submitted update reliably finishes as `Processed`.

- **Reliable `Processed` Status on Existing HCP Updates:** Updating existing doctors with dental specialties (such as General Dentistry or Orthodontics) now automatically recovers from ERPNext's `sub_specialty` summary error and finishes cleanly as `Processed`.
- **Clean Specialty Masterlist Upgrade:** Automatically replaces placeholder *"No Specialty"* entries on updated doctors once real dental specializations are saved, while leaving other programs' `HCP Account` records untouched.
- **Complete Summary of Changes Retained:** Keeps the human-readable Summary of Changes, Dental Privacy Consent details, and Geotag verification card intact after transitioning to `Processed`.

---

## Technical Verification
- `flutter analyze --no-pub --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing (including `test/existing_hcp_sub_specialty_recovery_test.dart`)
- `.github/scripts/audit_tech_debt.py`: Grade A+ (5/5 invariants)
- Local `.apk`/`.aab` binaries deferred (`binariesDeferred: true`)
