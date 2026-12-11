# Release Notes — `v.1.2.0-beta.37` (Build 71, `prod-dental` Dental Production)

**Release Date:** December 11, 2026  
**Branch:** `prod-dental`  
**Git Tag:** `prod-dental-v1.2.0-beta.37`  
**Server Target:** Production (`https://hris.pmii-marketing.com`)  
**Variant:** Dental HCP (`AppVariant.dental`)

---

## What's New (Non-Technical Summary)

**One-Line Summary:** Fixed Existing HCP profile updates getting stuck in `Draft` status when adding or updating dental specializations so every submitted Existing HCP update reliably finishes as `Processed`.

- **Reliable `Processed` Status on Existing HCP Updates:** Updating existing doctors with dental specialties (such as General Dentistry or Orthodontics) now automatically recovers from ERPNext's `sub_specialty` summary crash and finishes cleanly as `Processed`.
- **Clean Specialty Masterlist Upgrade:** Automatically replaces placeholder *"No Specialty"* entries on updated doctor records once real dental specializations are saved, without touching other programs' `HCP Account` records.
- **Complete Summary of Changes Preserved:** Retains the human-readable Summary of Changes, Dental Privacy Consent details, and Geotag verification card after transitioning to `Processed`.

---

## Technical Verification
- `flutter analyze --no-pub --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing (including `test/existing_hcp_sub_specialty_recovery_test.dart`)
- `.github/scripts/audit_tech_debt.py`: Grade A+ (5/5 invariants)
- Local `.apk`/`.aab` binaries deferred (`binariesDeferred: true`)
- Production ERPNext (`https://hris.pmii-marketing.com`): strictly read-only (zero writes executed)
