# Release Notes — HCP Nexus (`v.1.7.0-alpha`, Build 63)

- **Branch**: `dev` (Shared Development — `AppVariant.general`, `Environment.development` -> `https://dev.pmii-marketing.com`)
- **Tag**: `v1.7.0-alpha.1`
- **Version**: `v.1.7.0-alpha` (`1.7.0+63`)
- **Release Date**: December 11, 2026
- **Binaries**: Deferred on-demand (`binariesDeferred: true`)

---

## What's New (Stakeholder Summary)

**One-Line Summary**: Prevents duplicate resubmissions of already-submitted drafts with an instant warning pop-up and guides MedReps with clean live notifications whenever required draft fields are blank.

- **No more duplicate submissions from recovered drafts**: If a saved local draft matches a profile already submitted in ERPNext (or queued to sync), the app blocks resubmission, shows a clear **Already Submitted in ERPNext** pop-up with the existing Submission ID and status, and lets the rep remove the redundant local copy in one tap.
- **Clear incomplete-draft warning notifications**: Opening, editing, or saving an incomplete draft displays a clean warning banner and floating notification (*"This form is incomplete and you will not be able to submit. Complete it first."*) listing every blank required field.
- **One-tap jump to blank required fields**: Each missing required field appears as a tappable chip that jumps straight to the exact step (Step 1, Step 2, or Step 3) and clears automatically as soon as the field is completed.

---

## Technical Details
- Merged `feature/local_draft_recovery` (`64f7ced`):
  - `lib/services/api_service.dart`: Added `DuplicateDraftSubmissionMatch`, `matchSubmittedDuplicateForDraft()`, and `findDuplicateSubmittedRecordForDraft()`.
  - `lib/screens/hcp_wizard_screen.dart`: Added automatic on-open duplicate check, hard pre-submit guard, `duplicate_draft_submission_dialog` pop-up with `Remove Local Draft`, persistent `wizard_duplicate_draft_banner`, and locked Review submit button.
  - `lib/screens/submission_history_screen.dart`: Added `Already Submitted` pill badge for local drafts matching submitted ERPNext records.
  - `test/local_draft_duplicate_guard_test.dart`: 6 unit & widget tests.
- Merged `feature/local_draft_recovery_warningnotification` (`b3f8683`):
  - `lib/screens/hcp_wizard_screen.dart`: Added live collapsible `wizard_incomplete_draft_notification` banner with tappable per-field chips across Steps 1–3, floating `incomplete_draft_floating_notification` with `Fix Now` jump action, upgraded Review warning banner, and incomplete-submit tap guard.
  - `test/local_draft_incomplete_warning_test.dart`: 2 widget tests.
