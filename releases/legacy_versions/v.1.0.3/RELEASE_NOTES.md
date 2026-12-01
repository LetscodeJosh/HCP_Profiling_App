# HCP Profiling App — Release Notes (`v.1.0.3`)

- **Version:** `v.1.0.3` (`versionName: 1.0.3`, `buildNumber: 4`)
- **Release Date:** December 1, 2026
- **Branch / Track:** `staging` (UAT-ready)

## What's New & Fixed
1. **Accurate Single-Cause Error Messages**:
   - Separated `401` session expiration, `403` role/DocType permission denial, `WorkflowPermissionError`, `400` CSRF expiry, `409` timestamp mismatch, `413` large upload, `417`/`422` validation, `429` rate limit, and `500`/`502-504` server errors into exact plain-English messages without ambiguous `"or"` phrasing.
   - Preserved HTTP status codes and server error bodies across mutation APIs and formatted errors cleanly inside `ProposeInstitutionDialog` and `RemapInstitutionDialog`.
2. **Interactive Doctor Profiling Exit Button**:
   - Added an AppBar **Exit** pill (all steps), Step 1 bottom-bar **Decline & Exit** button, upgraded Step 1 **Doctor Declined Profiling?** interactive card, and a UI-matched confirmation dialog that cleanly returns to the previous screen without saving or tampering with existing flows.
3. **Live-Synced Institution Approval Status in Doctor Detail (`HCP` & `HCP Account`)**:
   - Fixed the green-color bug on `'this institution is not yet approved'` caused by `.contains('approved')`.
   - Synchronized both `HCP` and `HCP Account` Doctor Detail modals actively with live `Institution` approval states (`Approved` → green `'this institution is approved'`; `Pending Approval` / `Draft` → orange `'this institution is not yet approved'`; `Rejected` → red `'[REJECTED INSTITUTION: ...]'`), overriding stale cached notes.
