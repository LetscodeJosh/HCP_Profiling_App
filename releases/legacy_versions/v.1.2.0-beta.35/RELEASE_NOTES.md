# Release Notes — `v.1.2.0-beta.35` (Build 68, `prod-dental` Dental Production)

**Release Date:** December 11, 2026  
**Branch:** `prod-dental`  
**Git Tag:** `prod-dental-v1.2.0-beta.35`  
**Server Target:** Production (`https://hris.pmii-marketing.com`)  
**Variant:** Dental HCP (`AppVariant.dental`)

---

## What's New (Non-Technical Summary)

**One-Line Summary:** HCP Nexus Dental is now available as a native Windows Laptop Desktop App with 100% identical features, ERPNext sync, offline drafts, and screen layout as the mobile app — ready to download, unzip, and launch from GitHub Releases.

- **Full-Parity Windows Laptop Desktop App:** Run `HCP_Nexus.exe` on any Windows 10/11 laptop with the exact same profiling steps, Betadine URT Dental Privacy Consent (all 5 communication opt-in/opt-out checkboxes), Step 2 PRC Number & dynamic HCP Practice, Step 3 INova Dental Survey Questionnaire, Review tab Summary of Changes, local offline drafts, duplicate resubmission pop-up protection, and incomplete-form warnings.
- **Laptop-Friendly Photo Upload & Offline Storage:** Consent Photo and Doctor Photo uploads open the native Windows file picker directly without errors, and offline drafts/caches auto-initialize cleanly on new laptops.
- **Branded Desktop Window:** Opens cleanly at `1366x820` titled `HCP Nexus Dental` with the official HCP Nexus icon.
- **Ready-to-Run Portable Package:** Automatically built by GitHub Actions as `HCP_Nexus_Dental_Windows_Laptop.zip` and attached to GitHub Release `prod-dental-v1.2.0-beta.35` — unzip and double-click `HCP_Nexus.exe`.

---

## Technical Verification
- `flutter analyze --no-pub --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing (including `test/windows_desktop_parity_test.dart`)
- `.github/scripts/audit_tech_debt.py`: Grade A+ (5/5 invariants)
- Local `.apk`/`.aab` binaries deferred (`binariesDeferred: true`)
- Production ERPNext (`https://hris.pmii-marketing.com`): strictly read-only (zero writes executed)
