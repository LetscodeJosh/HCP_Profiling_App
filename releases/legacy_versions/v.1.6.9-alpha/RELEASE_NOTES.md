# Release Notes — HCP Nexus (`v.1.6.9-alpha`, Build 60)

- **Branch**: `dev` (Shared Development — `AppVariant.general`, `Environment.development` -> `https://dev.pmii-marketing.com`)
- **Tag**: `v1.6.9-alpha.1`
- **Version**: `v.1.6.9-alpha` (`1.6.9+60`)
- **Release Date**: December 11, 2026
- **Binaries**: Deferred on-demand (`binariesDeferred: true`)

---

## What's New (Stakeholder Summary)

**One-Line Summary**: Saved local drafts and their Consent Photos now remain visible and submittable across TestFlight updates and offline mode, with clear Review tab guidance if any required field is missing.

- **Hidden local drafts recovered**: MedReps using offline mode after a TestFlight update will immediately see all previously saved local drafts in **HCP Profile Submissions**, even if an earlier build saved a stale program tag or offline login used a username instead of a full email.
- **iOS TestFlight Consent Photo recovery**: Saved draft and offline-queue Consent Photos now automatically recover even when iOS changes the app folder path during a TestFlight update.
- **No more stale program defaults**: Saving or reopening a draft automatically aligns with the user's real `Employee.branch` instead of falling back to `Abbott Diabetes Care` or `COREnergy`.
- **Clear Review tab Submit buttons**: Added an explicit callout on the Review tab explaining any missing required Step 1/Step 2 fields (with 1-tap navigation to fix them) and added `SafeArea` padding so `Submit for Approval` / `Submit for Processing` is never clipped on iPhones or iPads.

---

## Technical Details
- Merged `fix/local_draft_recovery` (`60c7eca`):
  - `lib/services/db_helper.dart`: Added `DbHelper.resolveMediaFile()` fallback to `<ApplicationSupport>/offline_media/<filename>` in `readMediaBytes()` and `deleteMediaFile()`.
  - `lib/services/api_service.dart`: Added `matchesLocalDraftOwner()` and canonical email preservation on offline legacy biometric login.
  - `lib/screens/submission_history_screen.dart`: Exempted `isSavedLocalDraft` from MedRep/DSM Program filters and added `.catchError` resilience on `fetchSubmissions()`.
  - `lib/screens/hcp_wizard_screen.dart`: Prevented empty-program fallback to `Abbott Diabetes Care`, healed reopened stale-program and empty-`hcpName` drafts, added missing-requirements banner on Review, and wrapped `_buildBottomBar()` in `SafeArea(top: false)`.
  - `test/local_draft_recovery_test.dart`: 5 automated unit & widget tests.
