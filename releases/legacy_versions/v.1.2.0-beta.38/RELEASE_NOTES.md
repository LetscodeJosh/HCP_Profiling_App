# Release Notes — `v.1.2.0-beta.38` (Build 73, `staging-dental` Dental Staging)

**Release Date:** December 14, 2026  
**Branch:** `staging-dental`  
**Git Tag:** `dental-v1.2.0-beta.38`  
**Server Target:** Staging (`https://staging.pmii-marketing.com`)  
**Variant:** Dental HCP (`AppVariant.dental`)

---

## What's New (Non-Technical Summary)

**One-Line Summary:** Fixed the HTTP 417 error when a DSM rejects a pending HCP Profile Submission so rejected submissions cleanly switch to `Rejected` and return to the MedRep for editing and resubmission until verified.

- **No More HTTP 417 Bounce-Back on Rejection:** When a DSM rejects a submission with remarks, the status now reliably transitions to `Rejected` instead of throwing Exception Error 417 and bouncing back.
- **Complete MedRep Edit & Resubmit Loop:** MedReps see the `Rejected` status and DSM remarks, can edit and fill in the missing details, and resubmit back to `Pending Approval` without losing any edits — repeatable until the DSM verifies and approves.
- **Reliable Workflow Permissions & CSRF Handling:** Added automatic CSRF refresh and schema-clean workflow fallbacks for consistent rejection handling across DSMs and Managers.

---

## Technical Verification
- `flutter analyze --no-pub --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing (including `test/reject_hcp_submission_test.dart`)
- `.github/scripts/audit_tech_debt.py`: Grade A+ (5/5 invariants)
- Local `.apk`/`.aab` binaries deferred (`binariesDeferred: true`)
