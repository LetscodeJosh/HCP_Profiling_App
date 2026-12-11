# Release Notes — `v.1.2.0-beta.34` (Build 67, `staging-dental` Dental Staging)

**Release Date:** December 11, 2026  
**Branch:** `staging-dental`  
**Git Tag:** `dental-v1.2.0-beta.34`  
**Server Target:** Staging (`https://staging.pmii-marketing.com`)  
**Variant:** Dental HCP (`AppVariant.dental`)

---

## What's New (Non-Technical Summary)

**One-Line Summary:** HCP Nexus Dental now runs natively on Windows laptops with the exact same features, Dental filters, offline drafts, survey questionnaire, and layout as the mobile app, packaged automatically as a ready-to-run portable ZIP.

- **Full-Parity Windows Laptop App:** Dental MedReps and managers can run `HCP_Nexus.exe` on any Windows 10/11 laptop with the exact same profiling workflow, consent form, survey questionnaire, offline draft recovery, duplicate block pop-up, incomplete-form warnings, and ERPNext sync.
- **Laptop-Ready Photo Picker & Offline Storage:** Consent and Doctor photo uploads open the Windows file chooser cleanly, and offline caches/drafts set up automatically on fresh laptops.
- **Branded Dental Desktop Window:** Opens in a clean `1366x820` desktop window titled `HCP Nexus Dental` with the official HCP Nexus icon.
- **Automated Portable ZIP Build:** GitHub Actions builds `HCP_Nexus_Dental_Windows_Laptop.zip` automatically and attaches it to this release — unzip and double-click `HCP_Nexus.exe`.

---

## Technical Verification
- `flutter analyze --no-pub --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing (including `test/windows_desktop_parity_test.dart`)
- `.github/scripts/audit_tech_debt.py`: Grade A+ (5/5 invariants)
- Local `.apk`/`.aab` binaries deferred (`binariesDeferred: true`)
