# HCP Profiling App — Release Notes (`v.1.0.5-alpha`)

- **Version:** `v.1.0.5-alpha` (`versionName: 1.0.5`, `buildNumber: 6`)
- **Release Date:** December 4, 2026
- **Branch / Track:** `staging` (Alpha Enhancement Build — `.apk`/`.aab` generation deferred)

## What's New (Short Summary)
> **`v.1.0.5-alpha` (Build 6):** Scoped both Institution Submission **All** and **Approved** tabs strictly to Step 2 submitted institutions per MedRep/district (never the 1,328+ masterlist), with visible submitter and district badges on every card.

- **Submission-only All tab** — lists only institutions submitted during Step 2 profiling across all statuses (`Pending Approval`, `Pending DSM Approval`, `Approved`, and `Rejected`), removing the redundant 1,328+ masterlist.
- **Submission-only Approved tab** — displays only approved institutions that were submitted by that MedRep / district throughout profiling (blocking both system- and admin-imported masterlist entries).
- **Visible MedRep & District tags** — every Institution Submission card now clearly displays `Submitted by:` and the territory/district code (e.g., `BA1-01`, `BA1 PHSS`) for quick visual verification.
- **Institution Directory untouched** — the full 1,328+ institution masterlist remains cleanly inside **Institution Directory**.

## Detailed Changes
1. **Institution Submission `All` & `Approved` Tab Scoping (`InstitutionApprovalsScreen`, `ApiService`, `Institution`)**: Extracted `ApiService.getSubmittedInstitutionsForCurrentUser()` and delegated `getApprovedSubmittedInstitutionsForCurrentUser()` to it; excluded system and admin-email baseline masterlist imports without proposal markers; prevented cross-MedRep foreign submission leakage.
2. **Visible Card Metadata (`InstitutionApprovalsScreen`)**: Added compact `Submitted by:` and territory/district badges directly on `_buildInstitutionCard` across `All`, `Pending`, `Approved`, and `Rejected` tabs.
3. **Approval & District Hardening (`ApiService`)**: Preserved `was_user_submitted: 1`, submitter, territory, and program metadata during `approveInstitution()` and `dsmApproveInstitution()`, and matched space-separated district roots (`BA1 PHSS`, `BA1 - SOUTH GMA/...`) inside `getManagedTerritoryCodes()`.
4. **Automated Tests**: Verified MedRep, DSM, and Admin/SFE `All` + `Approved` scoping, admin-imported masterlist exclusion, and card rendering via unit and widget tests in `test/hcp_nexus_enhancements_test.dart`.
