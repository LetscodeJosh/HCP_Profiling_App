# HCP Profiling App — Release Notes (`v.1.0.3`)

- **Version:** `v.1.0.3` (`versionName: 1.0.3`, `buildNumber: 4`)
- **Release Date:** December 2, 2026
- **Branch / Track:** `staging` (UAT-ready)

## What's New (Short Summary)
> **`v.1.0.3`:** Strict MedRep & DSM territory/district doctor privacy, clearer plain-English error messages, interactive Decline & Exit button for doctor profiling, and live color-coded workplace approval badges.

- **Doctor privacy per territory & district** — MedReps see only their assigned doctors; DSMs see only doctors within their district.
- **Clearer error messages** — shows the exact issue in plain English.
- **Easy profiling exit** — new **Exit / Decline & Exit** buttons with confirmation.
- **Live workplace approval badges** — green (approved), orange (pending), red (rejected).

## Detailed Changes
1. **Strict MedRep & DSM Territory / District Isolation (`HCP Account`, Dashboard & Submissions)**:
   - Restricted **MedReps** to see only doctors and submissions belonging to their exact assigned territory, and restricted **DSMs / Coordinators / NSMs / GMs** to see only their managed district subtree (supporting multi-level hierarchies across Bayer and ADC) while keeping **Admin / SFE** unrestricted and the universal **`HCP` Masterlist** untouched.
   - Upgraded live ERPNext `Territory` and `Sales Person` sync (`limit_page_length=2000`, progressive field-stripping, `get_list` & `reportview.get` fallbacks, and user/environment cache isolation) so SFE Territory Reconfiguration updates take effect immediately.
2. **Accurate Single-Cause Error Messages**:
   - Separated `401` session expiration, `403` role/DocType permission denial, `WorkflowPermissionError`, `400` CSRF expiry, `409` timestamp mismatch, `413` large upload, `417`/`422` validation, `429` rate limit, and `500`/`502-504` server errors into exact plain-English messages without ambiguous `"or"` phrasing.
   - Preserved HTTP status codes and server error bodies across mutation APIs and formatted errors cleanly inside `ProposeInstitutionDialog` and `RemapInstitutionDialog`.
3. **Interactive Doctor Profiling Exit Button**:
   - Added an AppBar **Exit** pill (all steps), Step 1 bottom-bar **Decline & Exit** button, upgraded Step 1 **Doctor Declined Profiling?** interactive card, and a UI-matched confirmation dialog that cleanly returns to the previous screen without saving or tampering with existing flows.
4. **Live-Synced Institution Approval Status in Doctor Detail (`HCP` & `HCP Account`)**:
   - Fixed the green-color bug on `'this institution is not yet approved'` caused by `.contains('approved')`.
   - Synchronized both `HCP` and `HCP Account` Doctor Detail modals actively with live `Institution` approval states (`Approved` → green `'this institution is approved'`; `Pending Approval` / `Draft` → orange `'this institution is not yet approved'`; `Rejected` → red `'[REJECTED INSTITUTION: ...]'`), overriding stale cached notes.
