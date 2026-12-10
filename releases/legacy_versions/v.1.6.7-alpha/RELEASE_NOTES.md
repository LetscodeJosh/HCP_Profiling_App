# Release Notes — HCP Nexus (`v.1.6.7-alpha`, Build 54)

- **Branch**: `dev` (Shared Development — `AppVariant.general`, `Environment.development` -> `https://dev.pmii-marketing.com`)
- **Tag**: `v1.6.7-alpha.1`
- **Version**: `v.1.6.7-alpha` (`1.6.7+54`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred on-demand (`binariesDeferred: true`)

---

## What's New (Stakeholder Summary)

**One-Line Summary**: Every Existing HCP profile submission now reliably finishes in **Processed** status instead of occasionally staying stuck in **Draft**.

- **Reliable Processed status for Existing HCPs**: Submitting updates for an existing doctor now refreshes the latest server record and automatically retries the workflow transition so timing conflicts (such as after saving survey answers) no longer leave completed updates stuck in `Draft`.
- **Clean ERPNext fallback recovery**: Removed an invalid `status` field from fallback updates so recovery writes succeed cleanly on ERPNext v15.
- **No duplicate submissions on retry**: Both online and offline-queued Existing HCP submissions recover their `Processed` status in place on the same document without creating duplicate entries.
- **New HCP workflow untouched**: New Doctor proposals continue routing to **Pending Approval** for managerial review as before.

---

## Technical Details
- Merged `fix/submission_processed_state` (`37a0587`):
  - `lib/services/api_service.dart`: Added `resolveSubmissionWorkflowPlan`, `buildSubmissionWorkflowStateFields`, and `ensureSubmissionWorkflowState` with fresh-doc `GET` + retry loops + schema-clean fallback + in-place `Processed` recovery in `createSubmission`, `applyWorkflowAction`, `updateSubmission`, `submitProfileOfflineAware`, and `syncOfflineQueue`.
  - `test/submission_processed_state_test.dart`: Added 6 automated unit tests verifying plan resolution, schema cleanliness, 409 recovery, timeout fallback, non-masking, and duplicate-free in-place recovery.
