# HCP Nexus `v.1.1.0-alpha` (Build 7) — Release Notes

**Release Date:** December 5, 2026  
**Target Environment:** Staging (`staging` branch)  
**Android Package:** `HCP_Profiling_V.1.1.0-alpha.apk` (`versionName: 1.1.0`, `versionCode: 7`)

---

## What's New (Plain-English Summary)

**One-Line Summary:** Full offline doctor profiling with clean automatic sync, plus the restored HCP Dashboard with live submission statuses, app activities, and pending-approval alerts.

- **Profile Doctors Anywhere Offline:** Log in online once, then keep profiling doctors (including photos, signatures, surveys, and new institutions) even when internet drops.
- **Clean, Accurate Auto-Sync:** Saved offline profiles and institutions sync automatically in the right order once internet returns — with zero duplicates and zero leftover data.
- **Restored `HCP Dashboard`:** Back in the side menu with an animated **"Welcome, `<Your Name>`"** header matching the dark navy app theme.
- **Accurate Live Status & Activities:** View exact submission counts for your role/district alongside a live **App Activities** timeline of doctor profiles, institution requests, and sync updates.
- **Pending Approval Pop-up:** Automatically alerts you once per login when pending approvals need attention, with a one-tap shortcut to review them.

---

## Technical Highlights & Verification

1. **Offline Sync Engine (`DbHelper`, `ApiService`, `LocationResolver`, `HcpWizardScreen`, `ProposeInstitutionDialog`, `SubmissionHistoryScreen`)**:
   - Post-login background cache priming for all profiling lookups.
   - SQLite-backed offline queue (`pims_mcp_offline.db`) with priority FIFO ordering (`Institution` -> `Submission` with live `INST-xxxxx` ID remap -> persisted photo byte upload -> full cleanup of queue rows, media files, and ID maps).
   - Sync concurrency mutex, expired-session pause guard (shared-device MedRep safe), and automatic UI refresh upon sync completion.
2. **HCP Dashboard Restoration (`HcpDashboardScreen`, `AppDrawer`, `LoginScreen`)**:
   - Exact mutually-exclusive status classification (`Pending Approval`, `Processed`, `Approved`, `Rejected`, `Pending Sync`, `Draft`) strictly aligned with ERPNext workflow and district/program isolation.
   - Step 2 Institution Submission summary strictly excludes baseline masterlist records.
   - Once-per-session Pending Approval pop-up reset automatically on login and logout.
3. **Quality Gates Verified**:
   - `flutter analyze --no-fatal-infos`: 0 errors, 0 warnings.
   - `flutter test --no-pub`: 125/125 automated unit & widget tests passing.
   - `.github/scripts/audit_tech_debt.py`: 5/5 PASS (Grade A+).
