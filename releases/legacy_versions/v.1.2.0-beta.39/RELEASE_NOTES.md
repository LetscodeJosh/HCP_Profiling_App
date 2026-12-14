# Release Notes — `v.1.2.0-beta.39` (Build 74, `prod-dental` Dental Production)

**Release Date:** December 14, 2026  
**Branch:** `prod-dental`  
**Git Tag:** `prod-dental-v1.2.0-beta.39`  
**Server Target:** Production (`https://hris.pmii-marketing.com`)  
**Variant:** Dental HCP (`AppVariant.dental`)

---

## What's New (Non-Technical Summary)

**One-Line Summary:** Fixed the HTTP 417 error when a DSM rejects a pending HCP Profile Submission so rejected submissions cleanly switch to `Rejected` and return to the MedRep for editing and resubmission until verified.

- **No More HTTP 417 Bounce-Back on Rejection:** When a DSM rejects a pending submission with remarks, the status now reliably updates to `Rejected` instead of throwing Exception Error 417 and bouncing back.
- **Complete MedRep Edit & Resubmit Loop:** MedReps clearly see the `Rejected` status and DSM remarks, can edit and complete the missing details, and resubmit back to `Pending Approval` without losing any edits — repeatable across multiple rounds until the DSM verifies and approves.
- **Reliable Workflow Permissions & CSRF Handling:** Added automatic CSRF renewal and schema-clean workflow fallbacks for consistent rejection handling across DSMs and Managers.

---

## Technical Verification
- `flutter analyze --no-pub --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing (including `test/reject_hcp_submission_test.dart`)
- `.github/scripts/audit_tech_debt.py`: Grade A+ (5/5 invariants)
- Local `.apk`/`.aab` binaries deferred (`binariesDeferred: true`)
- Production ERPNext (`https://hris.pmii-marketing.com`): strictly read-only (zero writes executed)
