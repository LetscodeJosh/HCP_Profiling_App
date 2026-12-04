# HCP Profiling App — Release Notes (`v.1.0.4`)

- **Version:** `v.1.0.4` (`versionName: 1.0.4`, `buildNumber: 5`)
- **Release Date:** December 4, 2026
- **Branch / Track:** `staging` (Final Pre-Production Staging Release)

## What's New (Short Summary)
> **`v.1.0.4`:** Fixed DSM district submission routing (`BA1`/`BA2` isolation), fixed Specialty & Sub-Specialty lists, changed Contact Email from dropdown to text field, hid approved institution text in Complete View, simplified Step 1 Exit to one button, and scoped the Institution Approved card to your own submitted approvals.

- **Accurate district submission routing** — DSM submissions (`BA1`, `BA2`, etc.) stay strictly inside their own district’s `HCP Account` and `HCP Profile Submission` dashboard and never transfer to another district.
- **Clean Specialty & Sub-Specialty lists** — Main Specialty shows only main specialties (no sub-specialties past Midwifery), no duplicate Midwifery entries, and Sub-Specialty shows only matching children.
- **Doctor Email text field** — Contact Info now uses a direct Email Address text field instead of a dropdown.
- **Cleaner Complete View** — hides `"this institution is now approved"` on already-approved workplaces and shows `"this institution is not yet approved"` only for draft/pending proposals.
- **Single Step 1 Exit button** — removed top-right `Exit` and bottom-left `Decline & Exit`, keeping only the bottom-center `"Doctor Declines — Exit Profiling"` button.
- **Focused Institution Approved card** — full 1,328+ directory stays in the **`All`** card; **`Approved`** card shows only approved institutions submitted by your account/program.

## Detailed Changes
1. **DSM District Routing & Sync Isolation (`T6`)**: Fixed `resolveUserTerritory()` for DSM group territories (`isGroup == true`) and approver/submitter identity isolation; scoped `syncHcpAccount()`, `getAccountForDoctorAndProgram()`, monthly rollover, and deduplication by `territory` so `BA1` and `BA2` never cross-transfer or collapse each other.
2. **Specialization & Sub-Specialty Tree Filtering (`T1`)**: Added `LocationResolver.filterMainSpecialties`, `filterSubSpecialties`, and `findSpecializationByIdOrTitle` and wired them into Step 2 Add/Edit Specialization dialogs.
3. **Contact Info Email Input (`T2`)**: Replaced the Edit Contact `Type / Email` dropdown with a validated `Email Address` text field, fixed existing-doctor contact prepopulation, and removed legacy `contact_type` fallback in `SubmissionContact.fromJson`.
4. **Complete View Institution Status Hygiene (`T3`)**: Hid approved workplace status text across `HCP Account` & `HCP` Complete Views while preserving orange `"this institution is not yet approved"` (Draft/Pending) and red `"[REJECTED INSTITUTION: ...]"` (Rejected).
5. **Step 1 Exit Consolidation (`T4`)**: Removed top-right AppBar `Exit` and bottom-left `Decline & Exit`, retaining only the bottom-center `"Doctor Declines — Exit Profiling"` control and confirmation dialog.
6. **Institution Submission `Approved` Card Scoping (`T5`)**: Preserved full 1,328+ list strictly in `All` card and scoped `Approved` card exclusively to approved user-submitted proposals matching the current user/account/program.
