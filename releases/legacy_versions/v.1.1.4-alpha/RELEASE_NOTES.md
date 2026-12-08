# HCP Nexus Release Notes — `v.1.1.4-alpha` (Build 14)

- **Branch**: `dev` (`Environment.development` -> `https://dev.pmii-marketing.com`)
- **Tag**: `v1.1.4-alpha.1`
- **Release Date**: December 8, 2026
- **Build Artifact**: Binaries deferred (`binariesDeferred: true`)

## What's New (Non-Technical Summary)

**Field teams can now record, review, and keep a doctor's PRC Number updated directly in the HCP Profiling app, synced automatically to ERPNext.**

- **New PRC Number field in Step 2**: Enter or update a doctor's PRC license number right below Birth Date (optional, never blocks existing submissions).
- **Automatic pre-fill for existing doctors**: Pulls the doctor's existing PRC Number automatically when updating a profile or resubmitting.
- **Visible in review & history**: Shows PRC Number changes in Step 4 Summary of Changes, Submission History, and HCP Account Details.
- **Seamless ERPNext sync & rollover**: Saves PRC Number directly to both `HCP Profile Submission` and `HCP Account`, and carries it forward cleanly each month.

## Verification Gates
- `flutter analyze --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing (including `test/prc_number_test.dart`)
- `.github/scripts/audit_tech_debt.py`: 5/5 Grade A+
