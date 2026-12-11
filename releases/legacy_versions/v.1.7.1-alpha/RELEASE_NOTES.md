# Release Notes — `v.1.7.1-alpha` (Build 66, `dev` Shared Development)

**Release Date:** December 11, 2026  
**Branch:** `dev`  
**Git Tag:** `v1.7.1-alpha.1`  
**Server Target:** Development (`https://dev.pmii-marketing.com`)  
**Variant:** General HCP (`AppVariant.general`)

---

## What's New (Non-Technical Summary)

**One-Line Summary:** The HCP Nexus app now runs natively on Windows laptops with the exact same features, offline capabilities, and screen layout as the mobile app, with automated portable builds ready to unzip and launch.

- **Full-Parity Windows Laptop App:** MedReps and managers can now run `HCP_Nexus.exe` on Windows 10/11 laptops with the exact same profiling steps, survey questionnaire, offline drafts, duplicate protection, incomplete-form warnings, and ERPNext sync.
- **Laptop-Ready Photo Upload & Storage:** Uploading consent or doctor photos opens the native Windows file picker seamlessly, and offline files/drafts initialize automatically on brand-new laptops.
- **Branded Desktop Experience:** Opens cleanly at a laptop-friendly `1366x820` window with the official HCP Nexus icon and title bar.
- **One-Click Portable Distribution:** Every release automatically builds a portable Windows ZIP package in GitHub Actions and attaches it to GitHub Releases — just unzip and double-click `HCP_Nexus.exe`.

---

## Technical Verification
- `flutter analyze --no-pub --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 234/234 passing (including 4 new desktop parity tests in `test/windows_desktop_parity_test.dart`)
- `.github/scripts/audit_tech_debt.py`: Grade A+ (5/5 invariants)
- Local `.apk`/`.aab` binaries deferred (`binariesDeferred: true`)
