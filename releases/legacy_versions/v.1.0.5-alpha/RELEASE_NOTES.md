# HCP Profiling App — Release Notes (`v.1.0.5-alpha`)

- **Version:** `v.1.0.5-alpha` (`versionName: 1.0.5`, `buildNumber: 6`)
- **Release Date:** December 4, 2026
- **Branch / Track:** `staging` (Alpha Enhancement Build — `.apk`/`.aab` generation deferred)

## What's New (Short Summary)
> **`v.1.0.5-alpha`:** Updated the Institution Submission **All** card to show only Step 2 submitted institutions (not the full masterlist), eliminating duplication with Institution Directory.

- **Submission-only All card** — Institution Submission’s **All** card now displays only institutions submitted during Step 2 profiling (Pending, Pending DSM, Approved, and Rejected) instead of the entire 1,328+ masterlist.
- **No duplication with Institution Directory** — the complete 1,328+ institution masterlist remains cleanly in **Institution Directory** while **Institution Submission** focuses purely on tracking submitted proposals.
- **Consistent per-role counts** — **All**, **Pending Approval**, **Pending DSM Approval**, **Approved**, and **Rejected** tabs stay aligned strictly to each MedRep’s own submissions or each DSM’s assigned district.

## Detailed Changes
1. **Institution Submission `All` Card & 5-Tab Scoping (`InstitutionApprovalsScreen`, `ApiService`)**: Extracted `ApiService.getSubmittedInstitutionsForCurrentUser()` and wired `InstitutionApprovalsScreen` so `All` and all status tabs exclude baseline ERPNext masterlist imports and match strictly user/district-scoped Step 2 proposals (`getApprovedSubmittedInstitutionsForCurrentUser` now delegates cleanly to it).
2. **DSM District Isolation Hardening (`ApiService`)**: Added managed subordinate email matching (`TerritoryInfo.customUserId`) and eliminated unconditional same-program fallback when managed district territories are loaded.
3. **Step 2 Proposal Metadata Preservation (`ApiService`)**: Retained `wasUserSubmitted`, `isCustom`, `submittedBy`, `submittedByEmail`, `program`, and `territory` across `createInstitutionRequest`, `resubmitInstitutionRequest`, `normalizeInstitution`, and `fetchInstitutions` `search_link` fallback.
4. **Automated Tests**: Added unit and widget test coverage in `test/hcp_nexus_enhancements_test.dart` verifying MedRep, DSM, and Admin/SFE submission scoping and `InstitutionApprovalsScreen` `All` card rendering.
