# Release Notes — HCP Nexus Dental (`v.1.2.0-beta.32`, Build 64)

- **Branch**: `staging-dental` (Dental Staging — `AppVariant.dental`, `Environment.staging` -> `https://staging.pmii-marketing.com`)
- **Tag**: `dental-v1.2.0-beta.32`
- **Version**: `v.1.2.0-beta.32` (`1.2.0+64`)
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
- Promoted `dev` (`v.1.7.0-alpha` / `v1.7.0-alpha.1` containing `feature/local_draft_recovery` and `feature/local_draft_recovery_warningnotification`) into `staging-dental` while preserving `AppVariant.dental` and `Environment.staging` (`https://staging.pmii-marketing.com`).
