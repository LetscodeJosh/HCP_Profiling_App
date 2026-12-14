# Release Notes — `v.1.7.3-alpha` (Build 72, `dev` Shared Development)

**Release Date:** December 14, 2026  
**Branch:** `dev`  
**Git Tag:** `v1.7.3-alpha.1`  
**Server Target:** Development (`https://dev.pmii-marketing.com`)  
**Variant:** General HCP (`AppVariant.general`)

---

## What's New (Non-Technical Summary)

**One-Line Summary:** Fixed the HTTP 417 error when a DSM rejects an HCP Profile Submission so rejected submissions reliably switch to `Rejected` and return to the MedRep for editing and resubmission until approved.

- **No More HTTP 417 Bounce-Back on Rejection:** When a DSM rejects a pending submission with remarks, the status now cleanly updates to `Rejected` instead of throwing Exception Error 417 and bouncing back.
- **Smooth MedRep Edit & Resubmit Loop:** MedReps see the `Rejected` status and DSM remarks clearly, can edit and complete the missing details, and resubmit back to `Pending Approval` without losing any edits — repeatable across multiple review rounds until the DSM verifies and approves.
- **Reliable Workflow Permissions & CSRF Handling:** Added automatic CSRF renewal and schema-clean workflow fallbacks so rejections work reliably for both DSMs and Managers.

---

## Technical Verification
- `flutter analyze --no-pub --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 242/242 passing (including 4 new regression tests in `test/reject_hcp_submission_test.dart`)
- `.github/scripts/audit_tech_debt.py`: Grade A+ (5/5 invariants)
- Verified end-to-end live on Dev (`https://dev.pmii-marketing.com`)
- Local `.apk`/`.aab` binaries deferred (`binariesDeferred: true`)
