# Changelog

All notable changes to the **HCP Profiling App** will be documented in this file.
The project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [v.1.2.0-beta.43] - 2026-12-15 (prod-dental, Build 80)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 80`, `prod-dental`) — Institution Naming Guard, Smart Duplicate Detection, Readable Dropdowns & Single Save Button
- **What's New (Summary)**: Enforced clean, complete Dental Clinic names with automatic spacing and capitalization, blocked ALL-CAPS and location-only submissions, strengthened duplicate detection, replaced raw `INST-XXXXXXX` codes in dropdowns with real clinic names, and removed the redundant top-right Save button.
- **Promoted `staging-dental` (`v.1.2.0-beta.42` / `dental-v1.2.0-beta.42` / `fix/propose_institution_naming_and_duplicates`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`), Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, HCP Account workplace hydration, Propose New Institution duplicate guard + Dental Step 1 auto-lock, Step 1 Consent Photo upload/preview, Existing HCP `Processed` + `KeyError(sub_specialty)` recovery, strict `Clinic` + `Dental Clinic` Institution filtering, offline local draft recovery, duplicate draft resubmission block pop-up, clean incomplete-draft warning notifications, DSM rejection HTTP 417 fix, fast loading optimizations (`<= 5s`), and full-parity Windows Laptop Desktop App (`HCP Nexus Dental`) 100% intact.
  - Enforced `"Dental Clinic"` naming validation + 1-tap fix, auto-space & Title Case input formatting (blocking ALL-CAPS like `JOSH DENTAL CLINIC`), location-only blocking (e.g., `Parañaque`, `Binangonan, Rizal`, `NCR`, `Parañaque Dental Clinic`), enhanced suffix/location-stripped duplicate detection (`Maravilla Dental` vs `Maravilla Dental Clinic`), Frappe v15 `search_link` human-readable label extraction (zero `INST-XXXXXXX` dropdown leaks), and removal of the redundant top-right Save button (`HcpWizardScreen`).
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.43` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.41] - 2026-12-14 (prod-dental, Build 77)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 77`, `prod-dental`) — Fast & Secure Loading (<= 5s) Across Submissions, Approvals & Screen Navigation
- **What's New (Summary)**: Made profile submission, manager approval/rejection, and switching between app pages dramatically faster (targeting under 5 seconds, with near-instant cached screen navigation) while preserving every Production Dental workflow, consent checkbox, and security check.
- **Promoted `staging-dental` (`v.1.2.0-beta.40` / `dental-v1.2.0-beta.40` / `fix/app_loading`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`), Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, HCP Account workplace hydration, Propose New Institution duplicate guard + Dental Step 1 auto-lock, Step 1 Consent Photo upload/preview, Existing HCP `Processed` + `KeyError(sub_specialty)` recovery, strict `Clinic` + `Dental Clinic` Institution filtering, offline local draft recovery, duplicate draft resubmission block pop-up, clean incomplete-draft warning notifications, DSM rejection HTTP 417 fix, and full-parity Windows Laptop Desktop App (`HCP Nexus Dental`) 100% intact.
  - Added slim `HCP Profile Submission` list projection (preserving all 5 `opt_*` fields and `rejection_reason` while loading heavy base64 `consent_signature` on-demand via `fetchSubmissionDetail()`, skipping `Comment`/`getdoc` queries when zero rejected records lack remarks), single-flight request coalescing + mutation-invalidated short-TTL caching across all masterlist & lookup fetchers, parallel photo uploads & lookup warmups (including `fetchHcpPracticeOptions`), non-redundant Existing HCP sync, faster CSRF/timeout-protected approvals & rejections (`<= 12s`) with immediate modal dismissal + background refresh, instant stale-while-revalidate navigation across all 7 app screens, and `test/app_loading_performance_test.dart` (6 tests).
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.41` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.39] - 2026-12-14 (prod-dental, Build 74)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 74`, `prod-dental`) — Fix DSM Rejection HTTP 417 Error & Rejected-to-Pending-Approval MedRep Resubmission Loop
- **What's New (Summary)**: Fixed the HTTP 417 error when a DSM rejects a pending HCP Profile Submission so it cleanly transitions to `Rejected` (`docstatus = 0`) with remarks and returns to the MedRep for complete editing and resubmission back to `Pending Approval`.
- **Promoted `staging-dental` (`v.1.2.0-beta.38` / `dental-v1.2.0-beta.38` / `fix/reject_hcpsubmission`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`), Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, HCP Account workplace hydration, Propose New Institution duplicate guard + Dental Step 1 auto-lock, Step 1 Consent Photo upload/preview, Existing HCP `Processed` + `KeyError(sub_specialty)` recovery, strict `Clinic` + `Dental Clinic` Institution filtering, offline local draft recovery, duplicate draft resubmission block pop-up, clean incomplete-draft warning notifications, and full-parity Windows Laptop Desktop App (`HCP Nexus Dental`) 100% intact.
  - Rebuilt `ApiService.rejectSubmission()` with CSRF-protected dispatch, pre-arming `application_status = 'Applied'` and `rejection_reason` before `apply_workflow('Reject')` (eliminating ERPNext HTTP 417 `HCP None not found` and post-reject 404), schema-clean Stage 2 fallbacks, and live server verification; updated `submitProfileOfflineAware()` + `updateSubmission()` so MedRep edits on `Rejected` submissions transition `Rejected -> Pending Approval` first before persisting edits and clearing `rejection_reason`, plus `test/reject_hcp_submission_test.dart`.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.39` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.37] - 2026-12-11 (prod-dental, Build 71)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 71`, `prod-dental`) — Fix Existing HCP Updates Stranded in `Draft` by ERPNext `KeyError: 'sub_specialty'`
- **What's New (Summary)**: Fixed Existing HCP profile updates staying stuck in `Draft` status when adding or changing dental specializations without a sub-specialty, ensuring every Existing HCP update cleanly transitions to `Processed` while preserving all masterlist records and the human-readable Summary of Changes.
- **Promoted `staging-dental` (`v.1.2.0-beta.36` / `dental-v1.2.0-beta.36` / `fix/existing-hcp-sub-specialty-keyerror`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`), Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, HCP Account workplace hydration, Propose New Institution duplicate guard + Dental Step 1 auto-lock, Step 1 Consent Photo upload/preview, Existing HCP `Processed` state guarantee, strict `Clinic` + `Dental Clinic` Institution filtering, offline local draft recovery, duplicate draft resubmission block pop-up, clean incomplete-draft warning notifications, and full-parity Windows Laptop Desktop App (`HCP Nexus Dental`) 100% intact.
  - Added Stage 1B safe specialization-alignment recovery inside `ApiService.ensureSubmissionWorkflowState()` triggered strictly when ERPNext responds with `KeyError: 'sub_specialty'` on `Submit for Processing` (e.g., `HCP-PROF-2026-00057` / `HCP-PROF-2026-00068`), guaranteed snapshot/restore of all linked `HCP Account`s and additive `HCP` specialties (stripping placeholder `SPEC-00115` / `No Specialty`), post-`Processed` `change_summary_html` & `changes_json` preservation, and `test/existing_hcp_sub_specialty_recovery_test.dart`.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.37` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.35] - 2026-12-11 (prod-dental, Build 68)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 68`, `prod-dental`) — Full-Parity Windows Laptop Desktop App (`HCP Nexus Dental`) & Automated CI Portable Build
- **What's New (Summary)**: Launched full Windows Laptop Desktop App support for Production HCP Nexus Dental with 100% frontend, backend, Dental filtering, offline draft/sync, and UI/UX parity, packaged automatically as a portable ZIP (`HCP_Nexus_Dental_Windows_Laptop.zip`) attached to GitHub Releases.
- **Promoted `staging-dental` (`v.1.2.0-beta.34` / `dental-v1.2.0-beta.34` / `feature/shared-windows-desktop-app`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`), Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, HCP Account workplace hydration, Propose New Institution duplicate guard + Dental Step 1 auto-lock, Step 1 Consent Photo upload/preview, Existing HCP `Processed` state guarantee, strict `Clinic` + `Dental Clinic` Institution filtering, offline local draft recovery, duplicate draft resubmission block pop-up, and clean incomplete-draft warning notifications 100% intact.
  - Branded Windows runner as **`HCP Nexus Dental`** (`windows/runner/main.cpp` `1366x820`, `windows/runner/Runner.rc`, `windows/CMakeLists.txt` `HCP_Nexus.exe`, multi-resolution `app_icon.ico`), added desktop Consent/Doctor photo file picker, Windows `NotificationService`/`BiometricService`/cache directory safeguards, automated `build-windows-desktop` GitHub Actions job producing `HCP_Nexus_Dental_Windows_Laptop.zip`, and `test/windows_desktop_parity_test.dart`.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.35` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.33] - 2026-12-11 (prod-dental, Build 65)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 65`, `prod-dental`) — Duplicate Draft Resubmission Block Pop-up & Clean Incomplete-Draft Warning Notifications
- **What's New (Summary)**: Blocked duplicate resubmission of recovered local drafts already submitted in ERPNext with an instant warning pop-up, and added clean live incomplete-draft warning notifications listing every blank required field with 1-tap fix navigation.
- **Promoted `staging-dental` (`v.1.2.0-beta.32` / `dental-v1.2.0-beta.32` / `feature/local_draft_recovery` + `feature/local_draft_recovery_warningnotification`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`), Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, HCP Account workplace hydration, Propose New Institution duplicate guard + Dental Step 1 auto-lock, Step 1 Consent Photo upload/preview, Existing HCP `Processed` state guarantee, strict `Clinic` + `Dental Clinic` Institution filtering, and offline local draft recovery 100% intact.
  - Added `DuplicateDraftSubmissionMatch`, `ApiService.matchSubmittedDuplicateForDraft()`, `ApiService.findDuplicateSubmittedRecordForDraft()`, automatic on-open & pre-submit duplicate blocking with `Already Submitted in ERPNext` pop-up (`Remove Local Draft` + persistent banner + locked Review button), and `Already Submitted` badges in `SubmissionHistoryScreen`.
  - Added live collapsible incomplete-draft warning banner (`"This form is incomplete and you will not be able to submit. Complete it first."`) with tappable per-field chips across Steps 1–3, upgraded Review missing-field card, and clean floating `Fix Now` warning notifications on open, save, or incomplete submit tap.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.33` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.31] - 2026-12-11 (prod-dental, Build 62)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 62`, `prod-dental`) — Recover Offline Local Drafts After TestFlight Updates, iOS Media UUID Paths & Review Tab Submit Guidance
- **What's New (Summary)**: Recovered local drafts hidden in offline mode after TestFlight updates, added automatic iOS sandbox UUID recovery for saved draft Consent Photos, prevented stale program fallbacks on local drafts, and added Review tab missing-field guidance with a `SafeArea` bottom bar.
- **Promoted `staging-dental` (`v.1.2.0-beta.30` / `dental-v1.2.0-beta.30` / `fix/local_draft_recovery`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes, Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, HCP Account workplace hydration, Propose New Institution duplicate guard + Dental Step 1 auto-lock, Step 1 Consent Photo upload/preview, Existing HCP `Processed` state guarantee, and strict `Clinic` + `Dental Clinic` Institution filtering 100% intact.
  - Exempted owner-scoped `isSavedLocalDraft` entries from MedRep/DSM Program filtering in `SubmissionHistoryScreen`, added `DbHelper.resolveMediaFile()` iOS container UUID fallback, added `ApiService.matchesLocalDraftOwner()` offline username-vs-email matching, prevented empty-program `'Abbott Diabetes Care'` fallback on draft save, healed reopened stale-program and empty-`hcpName` drafts, and added the Review tab missing-requirements callout + `SafeArea` bottom bar.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.31` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.29] - 2026-12-10 (prod-dental, Build 59)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 59`, `prod-dental`) — Strict Dental Institution Filter (`Clinic` + `Dental Clinic`) & Exact Count Accuracy
- **What's New (Summary)**: Updated Production Dental's Institution Directory & fetch pipeline to strictly display only `Institution Type == Clinic` AND `Service Capability == Dental Clinic` with guaranteed accurate institution counts.
- **Promoted `staging-dental` (`v.1.2.0-beta.28` / `dental-v1.2.0-beta.28` / `feature/dental-institution-filter`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes, Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, HCP Account workplace hydration, Propose New Institution duplicate guard + Dental Step 1 auto-lock, Step 1 Consent Photo upload/preview, and Existing HCP `Processed` state guarantee 100% intact.
  - Updated `InstitutionFilter`, `ApiService.fetchInstitutions()`, and `InstitutionDirectoryScreen` to enforce strict dual filtering (`Institution Type == Clinic` AND `Service Capability == Dental Clinic`), `frappe.client.get_count`-guided pagination, mid-page truncation recovery, complete `service_capability` field selection across all fallback tiers (`reportview.get`, `search_link`), live classification protection against stale `PIMS_META` comments, v2 Dental cache isolation, and exact UI counts.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.29` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.27] - 2026-12-10 (prod-dental, Build 56)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 56`, `prod-dental`) — Guarantee All Existing HCP Submissions Transition to `Processed` (Never Stuck in `Draft`)
- **What's New (Summary)**: Fixed Existing HCP profile submissions in Production occasionally remaining stuck in `Draft` status so every submitted Existing HCP update reliably transitions to `Processed`.
- **Promoted `staging-dental` (`v.1.2.0-beta.26` / `dental-v1.2.0-beta.26` / `fix/submission_processed_state`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes, Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, HCP Account workplace hydration, Propose New Institution duplicate guard + Dental Step 1 auto-lock, and Step 1 Consent Photo upload/preview 100% intact.
  - Added deterministic `ApiService.resolveSubmissionWorkflowPlan()` ensuring all `Existing HCP` submissions transition via `Submit for Processing` -> `Processed` (`application_status = Applied`), while leaving `New HCP` -> `Submit for Approval` -> `Pending Approval` unchanged.
  - Added `ApiService.buildSubmissionWorkflowStateFields()` omitting the non-existent `status` column on ERPNext `HCP Profile Submission` and `ApiService.ensureSubmissionWorkflowState()` with authoritative fresh `GET` before each `apply_workflow` retry (3 retries eliminating `409 TimestampMismatchError` after Survey saves and transient timeouts), live confirmation, schema-clean fallback, and in-place `Processed` recovery in online and offline sync queues with zero duplicate inserts.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.27` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.25] - 2026-12-10 (prod-dental, Build 53)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 53`, `prod-dental`) — Fix Step 1 Consent Photo Upload, Local Draft Preservation & Direct In-App Viewing
- **What's New (Summary)**: Fixed Step 1 consent photos disappearing on Production `HCP Profile Submission` (both direct submit and Save Locally as Draft -> Submit) so photos reliably save to ERPNext and can be viewed full-screen directly inside the app.
- **Promoted `staging-dental` (`v.1.2.0-beta.24` / `dental-v1.2.0-beta.24` / `fix/consent_photo`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes, Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, HCP Account workplace hydration, and Propose New Institution duplicate guard + Dental Step 1 auto-lock 100% intact.
  - Fixed Frappe v15 `/api/method/upload_file` HTTP 417 (`ValidationError: Attached To Name must be a string or an integer`) via `ApiService.buildUploadFileFields()`, post-insert `File` document linking, `stateFields` safeguard, and non-silent upload failure handling.
  - Eliminated Local Draft -> Submit media hydration race in `HcpWizardScreen`, preserved remote consent photo preview on reopen, added tappable Consent Photo preview in Review tab, and upgraded `SubmissionHistoryScreen` with `mediaAuthHeaders`, `formatFileUrl()`, local/base64/remote rendering, and full-screen zoomable preview.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.25` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.23] - 2026-12-10 (prod-dental, Build 50)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 50`, `prod-dental`) — Server-Wide Case-Insensitive Institution Duplicate Guard & Dental Step 1 Auto-Lock
- **What's New (Summary)**: Fixed Propose New Institution in Production so existing ERPNext facilities are always detected and prevented from duplicate submission regardless of capitalization or type, and auto-locked Step 1 to `Clinic` / `Dental Clinic` (keeping Ownership editable).
- **Promoted `staging-dental` (`v.1.2.0-beta.22` / `dental-v1.2.0-beta.22` / `fix/propose_institution_duplicate`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes, Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, PSGC Location alignment, and HCP Account workplace hydration 100% intact.
  - Added live server-wide unfiltered case-insensitive duplicate search (`searchAllInstitutionsForDuplicateCheck`) and pre-submission duplicate verification (`findServerDuplicateInstitution` + `DuplicateInstitutionException`) across all `institution_type` values and non-rejected workflow states (`Approved`, `Pending Approval`, `Draft`).
  - Auto-locked `ProposeInstitutionDialog` Step 1 in Dental App to `Institution Type = Clinic` and `Service Capability = Dental Clinic` while keeping `Ownership` editable, and resolved pre-existing dropdown/scrollbar/action-bar layout overflows.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.23` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.21] - 2026-12-10 (prod-dental, Build 47)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 47`, `prod-dental`) — Display Actual HCP Submission Workplace in HCP Account Dashboard & Remove `Manila Doctors Hospital` Fallback
- **What's New (Summary)**: Fixed the HCP Account dashboard Institution column in Production so it always displays each doctor's real submitted workplace instead of falling back to `Manila Doctors Hospital`.
- **Promoted `staging-dental` (`v.1.2.0-beta.20` / `dental-v1.2.0-beta.20` / `fix/hcp_account`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes, Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, `Employee.branch` mapping, and PSGC Location alignment 100% intact.
  - Removed all 4 hardcoded `'Manila Doctors Hospital'` fallbacks in `DoctorAccountScreen` and removed `'INST-00001'` injection in `ApiService.syncHcpAccount()`.
  - Added batched `HCP Account Workplace` (`workplace_info`) and `HCP Profile Submission Workplaces` (`table_workplaces`) hydration in `fetchHcpAccounts()`, fixed `institution_name` parsing in `Hcp.fromJson` / `HcpAccount.fromJson`, and additively resolved non-Dental `INST-*` IDs cleanly.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.21` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.19] - 2026-12-10 (prod-dental, Build 44)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 44`, `prod-dental`) — Align Propose New Institution Step 3 Location Details 1:1 with ERPNext PSGC Tree
- **What's New (Summary)**: Fixed Propose New Institution Step 3 location pickers in Production so Region IV-A (CALABARZON), NCR, Negros Island Region (NIR), and NO REGION display exact ERPNext PSGC provinces, cities/municipalities, and barangays.
- **Promoted `staging-dental` (`v.1.2.0-beta.18` / `dental-v1.2.0-beta.18` / `fix/location_details`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes, Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, Step 3 Survey Questionnaire, and `Employee.branch` Account/Program mapping 100% intact.
  - Synced bundled PSGC locations (`assets/data/psgc_locations.json`) 1:1 with the ERPNext `PSGC Location` tree (`19` Regions, `100` Provinces, `1,656` Cities/Municipalities, plus `NO BARANGAY`).
  - Fixed `Region IV-A (CALABARZON)` (`0400000000`) cascading, removed standalone `'Metro Manila'` from `NCR` (`1300000000`) leaving strictly the 17 official ERPNext `Metro Manila-*` districts, fixed `Negros Island Region (NIR)` (`1800000000`) provinces & cities with type-separated PSGC maps, and added the cascading **Barangay** picker with automatic `NO REGION` -> `NO PROVINCE` -> `NO CITY` -> `NO BARANGAY` cascading wired into `barangay_name`.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.19` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.17] - 2026-12-10 (prod-dental, Build 41)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 41`, `prod-dental`) — Map Account/Program Directly from ERPNext `Employee.branch` (`iNova-Dental`) & Remove `COREnergy` Fallback
- **What's New (Summary)**: Fixed first-time login after updating the app in Production so MedReps automatically see their real ERPNext `Employee.branch` (`iNova-Dental`) instead of falling back to `COREnergy`.
- **Promoted `staging-dental` (`v.1.2.0-beta.16` / `dental-v1.2.0-beta.16` / `fix/account_or_program`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice` (`HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes, Step 1 signature touch-scroll lock, Review Tab human-readable Summary of Changes, Local-First Save as Draft, and Step 3 Survey Questionnaire 100% intact.
  - Removed the hardcoded `'COREnergy'` fallback on `ApiService.selectedProgram` and cleared `selectedProgram` cleanly on `logout()` and fresh sign-in.
  - Mapped `Account/Program` directly from ERPNext `Employee.branch` (`iNova-Dental`), fetching live `Branch` records during login, hardening `Employee` lookups with URL-encoded filters, 15s timeouts, and `frappe.client.get_value` / self-scoped fallbacks, and overriding any stale `'COREnergy'` persisted in the SQLite offline vault by earlier app versions.
  - Updated `HcpWizardScreen` Step 3 and `LocationResolver.canonicalizeProgram()` so `iNova-Dental` displays cleanly in dropdowns and auto-activates matching INova/INV survey templates.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.17` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.14] - 2026-12-09 (prod-dental, Build 36)
### Dental Production Bug Fix (`versionName: 1.2.0`, `versionCode: 36`, `prod-dental`) — User-Friendly Summary of Changes in Review Tab
- **What's New (Summary)**: Replaced the raw `Changes JSON` code block in the HCP Profile Submission Review tab with a clear, human-readable **Summary of Changes** matching the profiling wizard's Review screen.
- **Merged `fix/review_tab` (`738a922`) into `prod-dental`**:
  - Removed the raw `Changes JSON` monospace block from `SubmissionHistoryScreen`'s Review tab (`case 4`), while preserving silent `geotag` stripping before display.
  - Upgraded the structured **Summary of Changes** renderer to display resolved `HCP Type` names, clean `[Empty]` labels for blank values, and full child-table changes (`Added`, `Removed`, `Updated`, and `Preferred` changes for Specializations, Workplaces, and Contacts) inside clean bordered cards.
  - Added **Survey & Detailing Assessment** and **Submission & Audit Summary** cards to the Review tab for both New Doctor and Existing Doctor submissions, matching `HcpWizardScreen`'s Review tab 1:1, and fixed responsive header wrapping to prevent horizontal overflow on narrow mobile screens.
  - Preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), Step 1 signature touch-scroll lock, Dental Privacy Consent + 5 `opt_*` promotional checkboxes, dynamic `HCP Practice`, Local-First Save as Draft, and Step 3 Survey Questionnaire 100% intact.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.14` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.13] - 2026-12-09 (prod-dental, Build 35)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 35`, `prod-dental`) — Step 3 Survey Questionnaire (ERPNext HCP Survey Integration)
- **What's New (Summary)**: Promoted Step 3 Survey Questionnaire (`staging-dental` `v.1.2.0-beta.12`) to `prod-dental`, connecting 1:1 to ERPNext `HCP Survey Template`, `HCP Survey Question`, `HCP Survey Answer`, and `HCP Survey Response` linked with `HCP Profile Submission`—while preserving `Environment.production` (`https://hris.pmii-marketing.com`), the Step 1 signature touch-scroll fix, Betadine URT Dental Privacy Consent, all 5 `opt_*` promotional consent checkboxes, dynamic `HCP Practice`, and Local-First Save as Draft 100% intact.
- **Promoted `staging-dental` (`v.1.2.0-beta.12` / `dental-v1.2.0-beta.12`) Preserving All Production Invariants**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental` and `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`).
  - Connected Step 3 to `HCP Survey Template` + `HCP Survey Question` (`Single choice`, `Multiple choice` JSON arrays, `Text or number/s`, `required` flags, `sequence`/`idx` ordering).
  - Implemented bi-directional `HCP Survey Response` + `HCP Survey Answer` creation and `survey_response` back-linking onto `HCP Profile Submission` before workflow submission, plus detail hydration and Local Draft persistence.
  - Preserved dynamic ERPNext `HCP Practice` (`fetchHcpPracticeOptions` / `HcpPracticeResolver`), all 5 `opt_*` promotional consent checkboxes, and the Step 1 signature touch-scroll fix (`_SignatureDragGestureRecognizer` + scroll lock).
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.13` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.11] - 2026-12-09 (prod-dental, Build 32)
### Dental Production Bug Fix (`versionName: 1.2.0`, `versionCode: 32`, `prod-dental`) — Fix Signature Field Touch-Scroll Dragging
- **What's New (Summary)**: Fixed screen scrolling while signing with a finger on Step 1 so doctors can sign smoothly without dragging the page.
- **Merged `fix/signature-touch-scroll` (`12dc5d5`) into `prod-dental`**:
  - Replaced `GestureDetector` (`PanGestureRecognizer`) in `SignatureCanvas` with `RawGestureDetector` (`_SignatureDragGestureRecognizer`) claiming the Flutter Gesture Arena immediately on `PointerDownEvent`, preventing ancestor `SingleChildScrollView` from hijacking vertical or angled finger strokes and removing the 18px touch-slop delay.
  - Added active-signing `NeverScrollableScrollPhysics` lock (`_isSigningNotifier` + `_step1ScrollController`) on both Dental and General Step 1 consent scroll views, unlocking immediately on pointer up, cancel, or disposal with zero scroll jump.
  - Added primary-pointer tracking (secondary palm rejection), canvas bounds clamping, and fluid quadratic Bézier stroke rendering in `SignaturePainter`.
  - Preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), Betadine URT Dental Privacy Consent, all 5 `opt_*` promotional consent checkboxes, dynamic `HCP Practice`, and Local-First Save as Draft 100% intact.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.11` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.10] - 2026-12-09 (prod-dental, Build 31)
### Dental Production Promotion (`versionName: 1.2.0`, `versionCode: 31`, `prod-dental`) — Local-First Save as Draft (Accessible Anywhere in Form)
- **What's New (Summary)**: Promoted the local-first **Save as Draft** feature from `staging-dental` (`v.1.2.0-beta.9`) to `prod-dental` so Dental MedReps can save in-progress HCP Profile Submissions strictly locally from any step (Step 1 through Review) and resume anytime until submission—while preserving `Environment.production` (`https://hris.pmii-marketing.com`), dynamic ERPNext `HCP Practice`, and all 5 `opt_*` promotional consent checkboxes 100% intact.
- **Promoted `staging-dental` (`v.1.2.0-beta.9` / `dental-v1.2.0-beta.9`) Preserving All Production Fixes**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental` and `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`).
  - Preserved dynamic ERPNext `HCP Practice` metadata resolution (`HcpPracticeResolver`) and 1:1 mapping of all 5 `opt_*` promotional consent checkboxes (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`), including saving and restoring all 5 `opt_*` checkbox states inside local Drafts.
  - **Local-Only Draft Storage (`local_submission_drafts` in SQLite v3)**: Completely isolated from `offline_queue`, keeping all unsent form data strictly on-device until submitted for approval or processing.
  - **Always-Accessible `Save` Button Across All Steps**: Pinned top-right AppBar **`Save`** button and persistent bottom-bar **`Save`** button accessible across **Step 1, Step 2, Step 3, and Review**, updating the same local Draft in-place and auto-clearing it upon submission.
  - **Dashboard Resume & Discard**: Local Drafts appear directly in `SubmissionHistoryScreen` with a teal **`Draft (Local)`** badge for 1-tap resuming or confirmed discarding.
- **Tagged Release**: Published annotated Git tag `prod-dental-v1.2.0-beta.10` on `prod-dental` (`binariesDeferred: true`, zero Production ERPNext writes).

---

## [v.1.2.0-beta.7] - 2026-12-09 (prod-dental, Build 24)
### Dental Production Update (`versionName: 1.2.0`, `versionCode: 24`, `prod-dental`) — 5 ERPNext Promotional Consent Checkbox Fields Mapped 1:1
- **What's New (Summary)**: Connected all 5 **Optional Promotional Communications** checkboxes in the Consent Form directly to their dedicated ERPNext `HCP Profile Submission` fields (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`) for full two-way sync.
- **1:1 ERPNext Field Mapping (`DentalPrivacyConsentContent`, `DentalConsentData`, `HcpProfileSubmission`)**:
  - `opt_in_person` ↔ In-person communication through authorised representatives
  - `opt_email` ↔ Email
  - `opt_telephone` ↔ Telephone/mobile
  - `opt_sms` ↔ SMS or other electronic messaging
  - `opt_no_thanks` ↔ I do not wish to receive promotional communications (enforces mutual exclusivity by clearing the 4 opt-in checkboxes when checked)
- **End-to-End Sync & Backward Compatibility (`ApiService`, `HcpWizardScreen`, `SubmissionHistoryScreen`)**:
  - Whitelisted all 5 Check fields (`0`/`1`) in `createSubmission()` and `updateSubmission()`, requested them in `fetchSubmissions()` with automatic `legacySubmissionFields` fallback for older servers, hydrated resubmissions in `HcpWizardScreen`, and reflected live ERPNext checkbox states in `SubmissionHistoryScreen`.
- **Production Config & Tag**: Preserved `AppVariant.dental` + `Environment.production` (`https://hris.pmii-marketing.com`), bumped to Build `24` (`1.2.0+24`), and pushed tag `prod-dental-v1.2.0-beta.7` (`binariesDeferred: true`).

---

## [v.1.2.0-beta.6] - 2026-12-09 (prod-dental, Build 23)
### Dental Production Release Fix (`versionName: 1.2.0`, `versionCode: 23`, `prod-dental`) — Dynamic ERPNext `HCP Practice` Options (Zero Hardcoding)
- **What's New (Summary)**: Fixed **HCP Profile Submission** failures by connecting **HCP Practice** (`hcp_practice`) dynamically to live ERPNext DocType options (`Dispensing`, `Prescribing`, `Both`, `Pending`, `Not Applicable`, and any future Form Builder additions) instead of a hardcoded 3-option list.
- **Dynamic ERPNext `HCP Practice` Loading (`HcpPracticeResolver` & `ApiService.fetchHcpPracticeOptions`)**:
  - Fetches live `Select` field options directly from ERPNext via `frappe.desk.form.load.getdoctype` (accessible to all roles including MedReps, with Customize Form / Property Setter overrides merged automatically) and `/api/resource/DocType/<dt>` fallback, cached to `hcp_practices_cache.json` for offline resilience.
  - Removed hardcoded 3-value payload rejections in `createSubmission()`, `createDoctor()`, and `updateDoctor()` so `Pending`, `Not Applicable`, and any future ERPNext practice option submit cleanly without failing or being silently overwritten.
  - Preserved exact ERPNext `Select` casing in `Hcp.fromJson` instead of Title-Casing it.
- **Dynamic UI Dropdowns Across All Screens**:
  - Connected `HcpWizardScreen`, `DoctorMasterlistScreen` (Add Doctor dialog + filter bar), `DoctorAccountScreen`, and `SubmissionHistoryScreen` directly to live ERPNext `HCP Practice` options with safe missing-value guards so existing dentists with `Not Applicable` or `Pending` never crash dropdowns.
- **Repository Policy (`AGENTS.md`)**:
  - Removed mandatory automatic `.apk` builds from `AGENTS.md` in favor of explicit on-demand binary generation (`binariesDeferred: true` by default).
- **Production Config & Tag**: Preserved `AppVariant.dental` + `Environment.production` (`https://hris.pmii-marketing.com`), bumped to Build `23` (`1.2.0+23`), and pushed immutable tag `prod-dental-v1.2.0-beta.6` (`binariesDeferred: true`).

---

## [v.1.2.0] - 2026-12-09
### Dental Production GA Release (`versionName: 1.2.0`, `versionCode: 22`, `prod-dental`) — Promoted from `staging-dental` (`v.1.2.0-beta.6`)
- **What's New (Summary)**: Official Production GA promotion of the **HCP Nexus Dental App** (`v.1.2.0`, Build `22`) targeting Live Production (`https://hris.pmii-marketing.com`), delivering Betadine URT Dental Privacy Consent, streamlined Step 1–2 PRC Number workflows, and all three modular Dental filters (`Dental Clinic` institutions, `Dental Medicine` specializations, and dynamic `Dental Medicine` HCP Masterlist filtering).
- **Production Configuration & Safeguards (`AppConfig`)**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental` and `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`).
  - Stripped pre-release `-beta` suffix for GA release (`v.1.2.0`) and incremented build number monotonically to Build `22` (`1.2.0+22`).
- **Included Features Promoted from `staging-dental` (`beta.2`–`beta.6`)**:
  - **Betadine URT Dental Privacy Consent**: Verbatim local consent workflow in Step 1 (streamlined without redundant header badge or duplicate signatory card).
  - **PRC Number Integration**: Optional `PRC Number` field beside First/Middle/Last Name in Step 2 (with optional Middle Name), synced across Submission History & HCP Accounts (displaying `PRC: <number>` when available).
  - **Modular Dental Data Filtering**: Server-side `Institution Type == Dental Clinic`, `Specialty Group == Dental Medicine`, and dynamic 2-step `Dental Medicine` HCP child-table filtering + Masterlist Specialty drill-down dropdown + Dental MedRep visibility for newly imported unprofiled dentists.
- **Tagged Release**: Published immutable GA annotated Git tag `dental-v1.2.0` on `prod-dental` (`binariesDeferred: true` — no `.apk` built per request).

---

## [v.1.2.0-beta.6] - 2026-12-09
### Dental Staging Beta Release (`versionName: 1.2.0`, `versionCode: 21`, `staging-dental`) — Merged All 3 Modular Dental Filtering Features from `dev` (`v.1.3.0-alpha`)
- **What's New (Summary)**: Upgraded the **HCP Nexus Dental App** with all three clean, modular filtering updates—Dental Clinic institutions, Dental Medicine specializations, and dynamic Dental Medicine HCP Masterlist filtering—while keeping all streamlined Step 1 consent, Step 2 PRC Number, and HCP Account updates from `v.1.2.0-beta.3` 100% intact.
- **Merged `dev` (`v.1.3.0-alpha` / `v1.3.0-alpha.1`) Preserving Dental Staging Defaults**:
  - Strictly preserved `AppConfig.defaultVariant = AppVariant.dental` and `AppConfig.defaultEnvironment = Environment.staging` (`https://staging.pmii-marketing.com`).
  - **Institutions (`feature/dental-institution-filter`)**: Filters strictly by `Institution Type == Dental Clinic` (`dental_institutions_cache.json`) and adds an Institution Type dropdown in `InstitutionDirectoryScreen`.
  - **Specializations (`feature/dental-specialization-filter`)**: Filters strictly by `Specialty Group == Dental Medicine` (`dental_specializations_cache.json`).
  - **HCP Masterlist (`feature/dental-hcp-filter`)**: Dynamically resolves `Dental Medicine` specialization IDs and queries `HCP` via `HCP Specialties` child-table filter + newly imported unprofiled Dental HCP union (`SPEC-00115` + `NO REGION`), preserves parent `is_group = 1` Dental Medicine specialties, adds Specialty drill-down filtering, and ensures Dental MedReps can see newly imported dentists even before their first `HCP Account` is created.
- **Tagged Release**: Published annotated Git tag `dental-v1.2.0-beta.6` on `staging-dental` (`binariesDeferred: true`, no `.aab`/`.apk` generated per request).

---

## [v.1.2.0-beta.5] - 2026-12-09
### Dental Staging Beta Clean Rollback (`versionName: 1.2.0`, `versionCode: 19`, `staging-dental`) — Safely Reverted `feature/shared-dental-data-filter` (`7398c9c`)
- **What's New (Summary)**: Safely rolled back the Dental data filtering update (`v.1.2.0-beta.4`) on `staging-dental` back to the verified `v.1.2.0-beta.3` baseline while keeping the streamlined Dental Privacy Consent form, Step 2 PRC Number beside doctor names, optional Middle Name, and PRC Number display in HCP Account 100% intact.
- **Safe Forward Revert (Zero History Rewrite)**:
  - Reverted merge commit `7398c9c`, removing `lib/services/dental_data_filter.dart`, `test/dental_data_filter_test.dart`, and Dental filter hooks in `lib/services/api_service.dart`.
  - Preserved `AppConfig.defaultVariant = AppVariant.dental` and `AppConfig.defaultEnvironment = Environment.staging` (`https://staging.pmii-marketing.com`).
  - Incremented build number monotonically to Build `19` (`1.2.0+19`) for conflict-free TestFlight / Play Store upload and published annotated tag `dental-v1.2.0-beta.5` (`binariesDeferred: true`).

---

## [v.1.2.0-beta.4] - 2026-12-08
### Dental Staging Beta Release (`versionName: 1.2.0`, `versionCode: 17`, `staging-dental`) — Dental-Only Data Filtering Active (`HCP`, `Dental Clinic` Institutions & `SPEC-00115` / Dental Specializations)
- **What's New (Summary)**: The **HCP Nexus Dental App** now shows only Dental-related data across Doctors, Institutions, and Specializations — including newly imported Dental HCPs (`SPEC-00115` / `No Specialty` and `NO REGION`), `Dental Clinic` institutions, and Dental / `SPEC-00115` specializations.
- **Merged `dev` (`v.1.2.0-alpha` / `v1.2.0-alpha.1`) into `staging-dental` Preserving Dental Staging Defaults**:
  - Preserved `AppConfig.defaultVariant = AppVariant.dental` and `AppConfig.defaultEnvironment = Environment.staging` (`https://staging.pmii-marketing.com`).
  - Activated `DentalDataFilter` automatically across `fetchDoctors()`, `fetchInstitutions()`, and `fetchSpecializations()` with isolated Dental caches (`dental_doctors_cache.json`, `dental_institutions_cache.json`, `dental_specializations_cache.json`).
- **Tagged Release**: Published annotated Git tag `dental-v1.2.0-beta.4` on `staging-dental` (`binariesDeferred: true`).

---

## [v.1.2.0-alpha] - 2026-12-08
### Shared `dev` Feature Release (`versionName: 1.2.0`, `versionCode: 16`) — HCP Nexus Dental App Scoped Data Filtering (`HCP`, `Institutions`, `Specialization`)
- **What's New (Summary)**: Added Dental-only data filtering for the **HCP Nexus Dental App** so Dental users see only Dental HCPs (including newly imported `SPEC-00115` / `No Specialty` and `NO REGION` doctors), `Dental Clinic` institutions, and Dental / `SPEC-00115` specializations, while leaving the General HCP App 100% untouched.
- **App Variant Infrastructure on Shared `dev` (`AppConfig`)**:
  - Added `AppVariant` (`general` vs `dental`) and `AppConfig.isDentalApp` (with `--dart-define=APP_VARIANT`), keeping `defaultVariant = AppVariant.general` and `defaultEnvironment = Environment.development` (`https://dev.pmii-marketing.com`) on `dev`.
- **Dedicated Dental Scoping Engine (`DentalDataFilter`)**:
  - **Specializations**: Retains `SPEC-00115` (`No Specialty`) plus all `Dental Medicine` specializations and their child sub-specialties (with offline fallback); excludes non-dental specialties in Dental mode.
  - **Institutions**: Retains strictly `Institution Type == Dental Clinic` (plus mobile-proposed `serviceCapability == Dental Clinic`), with fast server-side `or_filters` queries and strict empty-set handling so non-dental hospitals never leak.
  - **HCPs (Doctors)**: Queries ERPNext natively via `HCP Specialties` (`hcp_specialty` IN `SPEC-00115` / `No Specialty` + Dental Medicine IDs) unioned with `HCP Workplaces` (`province_name` IN `2000000000`, `NO REGION`), deduplicates parent rows, and supports offline/in-memory Dental clinic & specialty matching.
  - **Isolated Dental Disk Caches (`ApiService`)**: Uses `dental_doctors_cache.json`, `dental_institutions_cache.json`, and `dental_specializations_cache.json` in Dental mode to prevent cross-variant cache pollution.
- **Tagged Release**: Published annotated Git tag `v1.2.0-alpha.1` on `dev` (`binariesDeferred: true`).

---

## [v.1.2.0-beta.3] - 2026-12-08
### Dental Staging Beta Release (`versionName: 1.2.0`, `versionCode: 15`, `staging-dental`) — Merged `dev` PRC Number Sync, Streamlined Step 1 Consent & Optional Middle Name
- **What's New (Summary)**: Merged full **PRC Number** support from `dev` into the Dental staging build, streamlined Step 1 Consent by removing the extra header badge and duplicate signatory block, placed **PRC Number** right beside the doctor's name in Step 2 (with Middle Name no longer marked mandatory), and surfaced **PRC Number** directly in HCP Account listings in place of the internal HCP ID whenever available.
- **Merged `dev` (`v.1.1.4-alpha`) into `staging-dental` Preserving Dental Staging Defaults**:
  - Preserved `AppConfig.defaultVariant = AppVariant.dental` and `AppConfig.defaultEnvironment = Environment.staging` (`https://staging.pmii-marketing.com`).
  - Integrated end-to-end `prc_number` modeling, ERPNext API whitelisting (`HCP Profile Submission` & `HCP Account`), monthly rollover carryover, and schema-resilient fallback.
- **Step 1 Dental Consent Streamlining (`HcpWizardScreen`)**:
  - Removed the `HCP NEXUS DENTAL APP • LOCAL CONSENT FORM` pill header above the verbatim Betadine URT Dental Privacy Notice & Consent document.
  - Removed the redundant `Dentist / Consent Details` input card from Step 1 while keeping the verbatim Privacy Notice, `Yes`/`No` consent selection, Optional Promotional Communications, and Signature/Photo capture intact (populating consent audit details directly from Step 2 Basic Info).
- **Step 2 Basic Info & Optional Middle Name (`HcpWizardScreen`, `SubmissionHistoryScreen`)**:
  - Positioned `PRC Number` (`Key('wizard_step2_prc_number')`) directly beside `First Name`, `Middle Name`, and `Last Name` on both mobile and desktop layouts.
  - Removed the mandatory red `*` indicator from `Middle Name` in Step 2 Basic Info and Submission History.
- **HCP Account PRC Number Display (`DoctorAccountScreen`)**:
  - Displayed `PRC: <number>` in place of the raw `HCP-ACC-...` / `HCP-...` ID across HCP Account cards, desktop table rows, and the HCP Account Details sheet whenever PRC Number is available, falling back cleanly to the HCP ID when absent, and enabled PRC Number search in the `PRC / ID` filter box.
- **Tagged Release**: Published annotated Git tag `dental-v1.2.0-beta.3` on `staging-dental` (`binariesDeferred: true`).

---

## [v.1.2.0-beta.2] - 2026-12-08
### Dental Staging Beta Release (`versionName: 1.2.0`, `versionCode: 13`, `staging-dental`) — Betadine URT Dental Consent Beta & Mandatory Release Tagging Policy
- **Bumped `staging-dental` to `v.1.2.0-beta.2` (Build 13) & Tagged `dental-v1.2.0-beta.2`**:
  - Synchronized `VERSION`, `pubspec.yaml` (`1.2.0+13`), `lib/constants/app_version.dart`, `CHANGELOG.md`, `releases/legacy_versions/v.1.2.0-beta.2/metadata.json`, and `RELEASE_NOTES.md` on `staging-dental` (`AppVariant.dental`, `Environment.staging` -> `https://staging.pmii-marketing.com`).
  - Includes the complete local **Betadine URT Dental HCP Profiling and Engagement Program** Step 1 Privacy Notice & Consent Form (Sections 1–5, DPO block, `Yes`/`No` consent gating, mutually exclusive Optional Promotional Communications checkboxes, signatory fields, and Submission History Step 1 review).
- **Updated `AGENTS.md` Mandatory Release Tagging Policy**:
  - Codified mandatory annotated Git tagging on every version bump and release promotion (`dental-v*` / `general-v*`) so every published release remains an immutable, instantly reusable checkpoint for re-deployment, hotfixes, or safe rollback.

---

## [v.1.2.1-alpha] - 2026-12-08
### Dental App Dev Release (`versionName: 1.2.1`, `versionCode: 12`, `dev-dental`) — Local Dental Privacy Notice & Consent Form (Step 1)
- **HCP Nexus Dental Exclusive Step 1 Consent Form (`DentalPrivacyConsentContent`, `DentalConsentData`, `HcpWizardScreen`, `SubmissionHistoryScreen`)**:
  - Embedded the official local **Healthcare Professional Privacy Notice and Consent — Betadine URT Dental HCP Profiling and Engagement Program** (iNova Pharma Philippines Inc. & Pharmline Medforce, Inc., Sections 1–5 + DPO contact block) exclusively for the Dental App variant (`AppConfig.isDentalApp`).
  - Added interactive **Yes / No** consent selection, mutually exclusive **Optional Promotional Communications** channel checkboxes (`In-person communication through authorised representatives`, `Email`, `Telephone/mobile`, `SMS or other electronic messaging`, or `I do not wish to receive promotional communications`), and signatory inputs (`HCP Name`, `PRC Number`, `Specialty`, `Clinic/Practice`, `Date`) alongside Signature & Photo capture and silent geotagging.
  - Persisted structured `dental_consent` metadata non-destructively inside `changes_json` and `change_summary_html` with full resubmission hydration and Submission History Step 1 rendering.
- **App Variant & `dev-dental` Branch Support (`AppConfig`, `ci_cd.yml`)**:
  - Added `AppVariant` (`general` vs `dental`) + `--dart-define=APP_VARIANT` override in `AppConfig` defaulting to `AppVariant.dental` on `dev-dental` (`Environment.development` -> `https://dev.pmii-marketing.com`), leaving General HCP (`AppVariant.general`) 100% untouched.
  - Added `dev-dental` branch triggers & server-target guard in `.github/workflows/ci_cd.yml`.

---

## [v.1.1.4-alpha] - 2026-12-08
### Shared `dev` Feature Update (`versionName: 1.1.4`, `versionCode: 14`) — PRC Number Support Across Profiling, Accounts & Sync
- **What's New (Summary)**: Field teams can now record, review, and sync a doctor's **PRC Number** directly from Step 2 of HCP Profiling, with automatic visibility in Submission History and HCP Account Details.
- **Models & Defensive Schema Serialization (`Hcp`, `HcpProfileSubmission`, `HcpAccount`)**:
  - Added optional `prcNumber` (`prc_number`) field across `Hcp`, `HcpProfileSubmission`, and `HcpAccount` (`fromJson`, `toJson`, `copyWith`, and `HcpAccount.copyForNewMonth` monthly cycle rollover).
  - Empty or blank values are cleanly omitted from ERPNext payloads; non-empty values are trimmed and sanitized safely via `DataSanitizer`.
- **HCP Profiling Wizard & Detail Screens (`HcpWizardScreen`, `SubmissionHistoryScreen`, `DoctorAccountScreen`)**:
  - Added optional **PRC Number** text input (`Key('wizard_step2_prc_number')`) in Step 2 Basic Info (both mobile and desktop layouts), pre-populated automatically from existing program `HCP Account` / `HCP` records or resubmissions.
  - Wired PRC Number change tracking into Step 4 Summary of Changes, New Doctor review summary, `change_summary_html`, and `changes_json`.
  - Displayed PRC Number in `SubmissionHistoryScreen` (Step 2 Basic Info & New Doctor summary card) and `DoctorAccountScreen` (`DOCTOR INFO` details sheet).
- **ERPNext API & Sync Pipeline (`ApiService`)**:
  - Whitelisted `'prc_number'` in `allowedDoctypeFields` for both `createSubmission()` and `updateSubmission()`, added schema-safe fallback in `fetchSubmissions()`, and passed `prcNumber` through `syncHcpAccount()` (all 3 callers), `processExistingDoctorSubmission()`, and `approveSubmission()`.
- **Governance & CI/CD Alignment (`AGENTS.md`, `.github/workflows/ci_cd.yml`)**:
  - Synced `dev-dental` branch rules, tag environment inheritance, and Mandatory Reusable Release Tagging policy onto shared `dev`.
  - Tagged `v1.1.4-alpha.1` on `dev` (`Environment.development` -> `https://dev.pmii-marketing.com`). Binary `.apk`/`.aab` build deferred (`binariesDeferred: true`).

---

## [v.1.1.3-alpha] - 2026-12-08
### Dental Track Multi-App Git Flow Pre-Release (`versionName: 1.1.3`, `versionCode: 10`) — Release Metadata & Staging Pipeline Simulation
- **Multi-App Git Flow Simulation (`feature/dental-v1.1.3-alpha-meta` -> `dev` -> `release/dental/1.1.3-alpha` -> `staging-dental`)**:
  - Updated `releases/legacy_versions/v.1.1.3-alpha/metadata.json`, `RELEASE_NOTES.md`, `VERSION`, `pubspec.yaml` (`1.1.3+10`), and `lib/constants/app_version.dart` in lockstep for the Dental HCP pre-release track.
  - Tagged pre-release `dental-v1.1.3-alpha.1` on `staging-dental` while leaving `staging-general`, `prod-general`, and `prod-dental` completely untouched.
  - Note: Local `.apk` / `.aab` build intentionally deferred (`binariesDeferred: true`) while ERPNext Workflow DocType configuration is finalized by Senior Dev.

---

## [v.1.1.2-alpha] - 2026-12-07
### Staging Patch & TestFlight Build (`versionName: 1.1.2`, `versionCode: 9`) — Server-Proof Geotag Audit Timeline, Instant Offline GPS & Dedicated SQLite DB
- **Server-Proof Geotag Audit Persistence (`ApiService`, `GeotagService`, `HcpProfileSubmission`)**:
  - Persisted silent Step 1 geotag records via ERPNext's native `Comment` timeline (`[HCP_GEOTAG_VERIFIED]`) right after `createSubmission()` / `updateSubmission()` so ERPNext's backend Python controller overwriting `changes_json` and `change_summary_html` never erases geotag coordinates or pin map display.
  - Filtered `[HCP_GEOTAG_VERIFIED]` comments strictly out of `fetchSubmissions()` and `fetchSubmissionComments()` so geotagging stays 100% hidden inside the mobile app for MedReps and DSMs and never appears as rejection remarks.
  - Updated staging Client Script (`HCP Profile Submission-Client`) non-destructively to read `[HCP_GEOTAG_VERIFIED]` from `docinfo.comments` / `Comment` and mount the interactive OpenStreetMap pin map directly at the top of the `HCP Profile Submission` form.
- **Instant Offline/Indoor GPS Capture (`GeotagService`, `HcpWizardScreen`)**:
  - Added `<50ms` non-prompting `captureLastKnownGeotag()` on Step 1 consent alongside live GPS refinement (`LocationAccuracy.medium` + 3s timeout offline) and preserved top-level `geotag` across offline SQLite serialization and reconnect reverse-geocoding enrichment.
- **Dedicated SQLite Database Naming (`DbHelper`)**:
  - Renamed local SQLite database strictly to `pims_hcpnexus_offline.db`.
  - Note: `.apk` and `.aab` binary generation deferred for this build per request.

---

## [v.1.1.1-alpha] - 2026-12-06
### Staging Bug Fix, Field Geotagging, UI Polish & Offline Login Release (`versionName: 1.1.1`, `versionCode: 8`)
- **Offline Sync Status Fix for Existing HCPs (`ApiService`, `DataSanitizer`)**:
  - Fixed Existing HCP offline sync displaying as `Draft` instead of `Processed` upon internet reconnection while keeping New HCP (`Pending Approval`) and the offline queue untouched.
  - Preserved exact `application_status` (`Applied` / `Not Applied`) casing in `DataSanitizer`, strengthened `ensureCsrfToken()` (`/app` + `/` fallback) and `apply_workflow` CSRF/409 retry handling, added post-transition verification & scalar `set_value` recovery, and explicitly enforced `Existing HCP` -> `Processed` / `Applied` during `_executeSyncOfflineQueue()`.
- **Automatic Silent Geotagging — ERPNext `HCP Profile Submission` DocType Only (`GeotagService`, `HcpWizardScreen`, `SubmissionHistoryScreen`, `HcpProfileSubmission`, `ApiService`)**:
  - Automatically and silently captures instant last-known GPS (`<50ms`) + live GPS coordinates (`latitude`, `longitude`, accuracy, timestamp) and specific street/barangay/city/province location the moment the MedRep checks the Step 1 privacy consent confirmation box — completely hidden from MedReps and DSMs across every screen and tab in the mobile app.
  - Persists geotag metadata permanently via ERPNext's native `Comment` timeline (`[HCP_GEOTAG_VERIFIED]`, surviving server-side `changes_json`/`change_summary_html` regeneration) and renders an interactive OpenStreetMap pin map exclusively inside ERPNext `HCP Profile Submission` (`HCP Profile Submission-Client`) while filtering geotag audit comments out of mobile app views/rejections and enriching offline GPS pins on reconnect.
- **Step 2 Button & Dashboard Header Polish (`HcpWizardScreen`, `HcpDashboardScreen`)**:
  - Removed redundant `+` text prefixes from Step 2 action buttons (`Add Specialization`, `Add Institution`, `Propose New Institution`, `Add Contact/Email`) and unified all Step 2 button themes (including `Propose New Institution`) to consistent `#0B192C` fill with white text/icons.
  - Removed top-left `"HCP Nexus"` text on `HcpDashboardScreen` and centered **`"HCP Dashboard"`** in the AppBar to match every other screen header.
- **Secure SQLite Offline Login Credential Vault (`OfflineAuthCrypto`, `DbHelper`, `ApiService`, `LoginScreen`, `AppLogger`)**:
  - Added encrypted/hashed local SQLite credential verification (`offline_auth_vault` in `pims_hcpnexus_offline.db` v2 using salted RFC 8018 PBKDF2-HMAC-SHA256 — zero plaintext passwords stored at rest or logged).
  - First-time sign-in authenticates online against ERPNext `User` DocType and securely enrolls the user + role/territory snapshot on-device so subsequent logins succeed seamlessly even with no internet connection, with 5-attempt lockout protection and automatic live ERPNext session upgrade upon reconnect.
  - Enforced strict RBAC: ordinary users (MedRep and DSM) cannot view or access stored credential records; only authorized Managers, SFE, and Administrators can inspect redacted metadata or revoke device access.

---

## [v.1.1.0-alpha] - 2026-12-05
### Staging Feature Release (`versionName: 1.1.0`, `versionCode: 7`) — Full Offline Profiling & Zero-Leftover Auto-Sync + Restored `HCP Dashboard`
- **Full Offline Profiling & Zero-Leftover Offline Sync (`DbHelper`, `ApiService`, `LocationResolver`, `HcpWizardScreen`, `ProposeInstitutionDialog`, `SubmissionHistoryScreen`)**:
  - Primed all profiling lookup caches (`HCP`, `HCP Account`, `Institution`, `Specialization`, `PSGC`, `HCP Type`, `Survey Templates`, `Programs`, `Territories`, `Sales Persons`) upon online sign-in so MedReps and DSMs can complete Steps 1–4 offline without hangs or missing lookups.
  - Added persistent SQLite offline queue (`DbHelper`) with priority-ordered FIFO sync (Step 2 Institutions first -> live ERPNext `INST-xxxxx` ID remapping in submissions & `LocationResolver` -> persisted consent/doctor photo uploads -> doctor profile submission/resubmission), concurrency mutex (zero duplicates), expired-session pause protection (zero data loss on shared iPads), and guaranteed zero-leftover cleanup (removes SQLite queue rows, temporary media files, temporary ID maps, and `OFFLINE-*` placeholders after sync).
  - Added `Pending Sync` status badges, filter option, auto-reload on sync completion, and an interactive Offline Sync Status Banner with 1-tap `Sync Now` in **HCP Profile Submissions**.
- **Restored `HCP Dashboard` (`HcpDashboardScreen`, `AppDrawer`, `LoginScreen`, `ApiService`)**:
  - Restored **`HCP Dashboard`** menu entry in **`AppDrawer`** (with Material ink wrapper fix) and wired post-login navigation straight to **`HcpDashboardScreen`**.
  - Built an animated, theme-matched **`Welcome, <User Name>`** hero header with role/program/district chips, active HCP Account count, and live Online / Offline / Pending Sync status pill with 1-tap `Sync Now`.
  - Displayed accurate, mutually-exclusive, role- and district-scoped submission status metrics (`Total`, `Pending Approval`, `Processed`, `Approved`, `Rejected`, `Pending Offline Sync` / `Draft`) plus scoped Step 2 **Institution Submissions** summary (excluding baseline masterlist).
  - Added a chronological, filterable **App Activities** feed combining doctor submissions, Step 2 institution submissions, and offline sync events.
  - Added a non-spammy, once-per-session **Pending Approval Pop-up** notifying users when pending approvals require review (or when a MedRep has own pending submissions), with 1-tap navigation straight to the filtered approval queue.

---

## [v.1.0.5-alpha] - 2026-12-04
### Staging Enhancement Build (`versionName: 1.0.5`, `versionCode: 6`) — Institution Submission `All` & `Approved` Tabs Scoped Strictly to Step 2 Submissions with Visible Submitter/District Tags
- **Institution Submission `All` & `Approved` Tab Scoping (`InstitutionApprovalsScreen`, `ApiService`, `Institution`)**:
  - Added `ApiService.getSubmittedInstitutionsForCurrentUser()` so the **`All`** tab and **`Approved`** tab (plus `Pending Approval`, `Pending DSM Approval`, and `Rejected`) display strictly Step 2 / user-submitted institution proposals scoped per role (MedRep's own submissions, DSM's managed district subtree, Admin/SFE global submission queue) — never the ~1,328+ baseline or admin-imported masterlist records, which remain exclusively in **Institution Directory**.
  - Added visible `Submitted by:` and Territory/District badge metadata on every Institution Submission card so MedReps and DSMs can immediately verify ownership and district scope across **`All`** and **`Approved`** tabs.
  - Hardened approval metadata retention (`approveInstitution` / `dsmApproveInstitution` preserving `was_user_submitted: 1`, submitter, territory, and program), DSM space-separated district matching (`BA1 PHSS`, `BA1 - SOUTH GMA/...`), and MedRep foreign-submitter isolation.
  - Note: `.apk` and `.aab` binary generation deferred for this alpha build per request.

---

## [v.1.0.4] - 2026-12-04
### Final Pre-Production Staging Release (`versionName: 1.0.4`, `versionCode: 5`) — DSM District Routing Fix, Specialization Tree Fix, Email Field Fix, Clean Complete View & Scoped Institution Approved Card
- **DSM / District Submission Routing & Isolation Fix (`ApiService`, `HcpWizardScreen`, `DoctorAccountScreen`)**:
  - Fixed `ApiService.resolveUserTerritory()` so DSM/DM group territories (such as `BA1` for `rbviray@profinsights.biz` and `BA2` for `mscarisma@profinsights.biz`) resolve accurately without skipping `isGroup == true` or falling back to another district's leaf territory (`BA2-*`).
  - Isolated approver vs. submitter identity inside `resolveUserTerritory()` so approving Admins/SFE/DSMs never overwrite a submitting user's territory with their own `employeeId`/`loggedInFullName`.
  - Scoped `syncHcpAccount()` lookup & duplicate recovery, `getAccountForDoctorAndProgram()`, `applyMonthlyAutoRollover()`, `_deduplicateHcpAccounts()`, and `DoctorAccountScreen._getDoctorDeduplicationKey()` by `territory`, ensuring `BA1` and `BA2` submissions and accounts never transfer or overwrite across districts.
- **Specialization & Sub-Specialty Tree Filtering (`LocationResolver`, `HcpWizardScreen`)**:
  - Filtered Step 2 Main Specialty picker strictly to top-level main specialties (no sub-specialties leaking past `"Midwifery"`), eliminated duplicate `"Midwifery"` entries in Sub-Specialty picker, removed unrelated sub-specialty fallback dumps, and fixed Edit Specialization ID/title lookup.
- **Contact Info Email Text Field (`HcpWizardScreen`, `SubmissionContact`)**:
  - Replaced the `'Type / Email'` dropdown in Step 2 Edit Contact Info with a validated `Email Address` text field, fixed `_prepopulateDoctorData` so it preserves real phone/email values without dummy `'123435'` or `'Mobile'` leaks, tightened `SubmissionContact.fromJson`, and prevented horizontal overflow on long doctor emails.
- **Doctor Complete View Institution Status Hygiene (`DoctorAccountScreen`, `DoctorMasterlistScreen`, `LocationResolver`, `ApiService`, `HcpWizardScreen`, `InstitutionApprovalsScreen`)**:
  - Removed `"this institution is now approved"` / `"this institution is approved"` status text for already-approved institutions; orange `"this institution is not yet approved"` displays strictly for Draft/Pending institutions and red `"[REJECTED INSTITUTION: ...]"` remains intact for Rejected facilities.
- **Step 1 Exit Consolidation (`HcpWizardScreen`)**:
  - Removed redundant top-right AppBar `"Exit"` and bottom-left `"Decline & Exit"` buttons, retaining only the bottom-center `"Doctor Declines — Exit Profiling"` control while keeping `"Next"` aligned cleanly bottom-right.
- **Institution Submission `Approved` Card Scoping (`InstitutionApprovalsScreen`, `ApiService`, `Institution`)**:
  - Kept the full 1,328+ institution list exclusively in the **`All`** card and scoped the **`Approved`** card strictly to approved user-submitted institutions belonging to the current user/account/program (preserving `was_user_submitted` metadata across SFE/DSM approval).

---

## [v.1.0.3] - 2026-12-02
### Staging UAT Track (`versionName: 1.0.3`, `versionCode: 4`) — MedRep & DSM Territory Isolation, Accurate Error Messages, Interactive Profiling Exit & Live Institution Approval Sync
- **Strict MedRep & DSM Territory / District Isolation (`ApiService`, `DoctorAccountScreen`, `HcpDashboardScreen`, `SubmissionHistoryScreen`)**:
  - Upgraded `fetchTerritoryInfos()` and `fetchSalesPersons()` with `limit_page_length=2000`, progressive field-stripping, `frappe.client.get_list` & `frappe.desk.reportview.get` fallbacks, non-pinned offline fallbacks, and user/environment cache cleanup.
  - Added recursive BFS traversal across `Territory` and `Sales Person` trees (`getManagedTerritoryCodes()`, `getAssignedTerritoryCodesForCurrentUser()`, `canCurrentUserAccessAccount()`, `canCurrentUserAccessSubmission()`) so MedReps see strictly their own assigned territory doctors and DSMs/Coordinators/NSMs/GMs see strictly their managed district subtree (fail-closed, case-insensitive, zero first-name collisions), while preserving Admin/SFE unrestricted access and the universal `HCP` Masterlist.
- **Single-Cause Accurate Error Formatting (`ApiService.formatUserFriendlyError`)**:
  - Parsed embedded Frappe v15 JSON (`exc_type`, `exception`, `_server_messages`) so `401` session expiry, `403` role/DocType permission denial, `WorkflowPermissionError`, `400` CSRF token expiry, `409` timestamp mismatch, `413` upload size, `417`/`422` field validation, `429` rate limits, and `500`/`502-504` server errors each display one accurate, unambiguous message with zero two-phrase `"or"` guesses.
  - Preserved exact HTTP status codes and Frappe error payloads across `createInstitutionRequest`, `createDoctor`, `updateDoctor`, `updateSubmission`, and `rejectSubmission`; routed `ProposeInstitutionDialog` and `RemapInstitutionDialog` errors through clean formatting.
- **Interactive Doctor Profiling Exit Flow (`HcpWizardScreen`)**:
  - Upgraded the declined-profiling workflow with an always-accessible AppBar **Exit** pill, a Step 1 bottom-bar **Decline & Exit** button, an interactive Step 1 **Doctor Declined Profiling?** card/CTA, and a UI-matched confirmation dialog that safely closes without wiping navigation state or submitting data.
- **Live-Synced Institution Approval Status in Doctor Detail (`HCP` & `HCP Account`)**:
  - Fixed the substring bug where `'this institution is not yet approved'` matched `.contains('approved')` and rendered green.
  - Added structured live resolution (`LocationResolver.resolveInstitutionApprovalDisplay`) and active `Consumer<ApiService>` + `fetchInstitutions()` sync in both `DoctorMasterlistScreen` (`HCP`) and `DoctorAccountScreen` (`HCP Account`) so approved facilities render green **`this institution is approved`**, pending/draft facilities render orange **`this institution is not yet approved`**, and rejected facilities render red **`[REJECTED INSTITUTION: ...]`**, always reflecting live Institution Approval state over stale cached notes.
  - Added synchronous cache reconciliation in `approveInstitution()` and `dsmApproveInstitution()` and `docstatus` field preservation in `fetchInstitutions()` fallback tiers.

---

## [v.1.0.2-alpha] - 2026-11-27
### Staging UAT Track (`versionName: 1.0.2`, `versionCode: 3`) — MedRep Live Institution Fix, SFE Dual-Role Dropdown, Review Tab & Human-Readable Errors
- **MedRep Full Institution Count & `INST-00001` (`417 LinkValidationError`) Resolution**:
  - Upgraded `ApiService.fetchInstitutions()` with 8 progressive REST/RPC GET tiers plus CSRF-authenticated `frappe.desk.reportview.get` and `frappe.desk.search.search_link` fallbacks, fixed `200 []` / 200-row page-cap stops, added automatic cross-environment cache purge (`_purgeAllEnvironmentCaches()`), and added live server `_lookupLiveInstitutionId(forceServer: true)` + `417` retry recovery in `createSubmission()`, `updateSubmission()`, and `syncHcpAccount()`.
  - Fixed `InstitutionApprovalsScreen` to show accurate full live institution counts for MedRep accounts, kept `Change / Remap` accessible at 2/2 resubmissions, and stripped UTF-8 BOM from `assets/institutions.json`.
- **Human-Readable Error Messaging (`ApiService.formatUserFriendlyError`)**:
  - Replaced raw Frappe JSON/Python tracebacks across submission, approval, institution remap, and doctor forms with concise plain-English messages and a clean `(Exception Error: <code>)` reference.
- **SFE Dual-Role Admin & Hamburger Menu + Review Tab**:
  - Preserved dual `isAdmin` + `isSfe` access (`_hasSfeRole`) so SFE Admins retain full Admin access, display their assigned `employeeBranch`, and keep the `Switch Program` dropdown in `AppDrawer`.
  - Relabeled the `Changes` tab and navigation notices to `Review` in `HcpWizardScreen` and `SubmissionHistoryScreen`, and fixed resubmission workflow transitions (`Existing HCP -> Submit for Processing`, `New HCP -> Submit for Approval`).
- **Standalone Territory Reconfiguration Web App (`server.py` + Portal HTML 6-Copy Parity)**:
  - Aligned `server.py` to Staging (`https://staging.pmii-marketing.com`), added automatic Frappe CSRF token handling, fixed `/` territory docnames & multi-column `order_by` in `secure_frappe_gateway.py`, wired direct standalone ERPNext writebacks (bulk add, record edit/rename, restore, doctor transfer, institution approval sync), and added Staging `localStorage` cache hygiene.

---

## [v.1.0.1-alpha] - 2026-11-25
### Staging UAT Track (`1.0.1-alpha+2`) — Step 2/3 Submission Fixes, No Stock Photo Fallback & Clean UI
- **Step 2 ERPNext Desk Visibility (`show_hcp_form: 1`) & `rejection_reason` Query Fix**:
  - Added `'show_hcp_form': 1` to `HcpProfileSubmission.toJson()` and whitelisted it in `ApiService.createSubmission()` & `updateSubmission()` so Step 2 (`DOCTOR'S INFORMATION`) always expands automatically in ERPNext Desk.
  - Removed restricted `"rejection_reason"` from REST list `fields` in `ApiService.fetchSubmissions()`, eliminating `Field not permitted in query: rejection_reason` errors while keeping defensive Frappe `Comment` rejection-remark enrichment.
- **Step 3 Program Questionnaire Auto-Population & Auto-Redirect**:
  - Upgraded `ApiService.fetchSurveyTemplates()` with `fields=["*"]` multi-tier lookup (`frappe.client.get_list` fallback + local `survey_templates_cache.json`), defensive `HcpSurveyTemplate` parsing (`Select`, `Multi-select`, `Data`), case-insensitive/acronym program matching, and automatic redirect from Step 2 → `Changes` whenever no questionnaire is configured for the active program.
- **UI & Media Refinements**:
  - Removed the fallback stock doctor image (`pngimg.com`) on Doctor's Information Sheet so portrait attachments only display when a real photo exists.
  - Centered the 5 workflow tabs (`Step 1`, `Step 2`, `Step 3`, `Others`, `Changes`) in the HCP Profile Submission detail popup.
  - Aligned **Institution Submission** status tabs with the 5 colored Web App card-tabs (`All`, `Pending Approval`, `Pending DSM Approval`, `Approved`, `Rejected`), moved the search field directly below them, and placed inline `Audit Log` & `Edit` actions on the right to remove unnecessary blank card footers.

---

## [v.1.0.0] - 2026-11-24
### Initial TestFlight iOS UAT Baseline (`1.0.0+1`) — Full 1,328 Institution Sync, Compact Static Pagination & Clean Submission/Audit Log UI
- **Accurate ERPNext Institution Count (`1,328` Records)**:
  - Updated `ApiService.fetchInstitutions()` to paginate cleanly across all ERPNext `Institution` records in `500`-record batches with wildcard, core-field, and `frappe.client.get_list` tiers, eliminating partial/default page caps or fallback truncation, and synchronized `HcpDashboardScreen` KPI institution count.
- **Static Compact Responsive Pagination (`PaginatedFooterBar`)**:
  - Added a low-height, always-accessible static docked pagination bar matching the web portal format (`Showing X–Y of Z`, `◀ Prev [ 1 / N ] Next ▶`, `Rows: [ 20 | 40 | 80 | 100 ]`), adapting cleanly from a single horizontal row on iPad/tablets to a compact 2-line wrap on mobile.
- **Header, Drawer & Institution Submission Redesign + Audit Log**:
  - Removed the `Propose Institution` button and AppBar subtitles on **Institution Directory** and **Institution Submission**, removed drawer subtitles (`Master Reference`, `Track & Resubmit`) and the `Active` badge on `HCP Profile Submissions`.
  - Removed the 5 top KPI cards, `"Awaiting SFE Review"`, and `"For SFE Approval: Awaiting SFE Specialist review."` notices; centered all 5 status tabs (`All`, `Pending Approval`, `Pending DSM Approval`, `Approved`, `Rejected`) with colored outline hover states and balanced top-left search box spacing; restricted direct Institution Edit/Remap/Resubmit actions strictly to `SFE` and `Admin` roles.
  - Upgraded `InstitutionAuditTrailDialog` into a structured **Facility Overview** + chronological **Activity Timeline** **Institution Audit Log**.

---

## [v.1.0.1] - 2026-11-24
### Play Store Staging Release Alignment, Official `HCP Nexus` HD Branding & Indexed Pagination (`1.0.1+2`)
- **Play Store Console Versioning (`com.pims.hcpnexus`, `staging`)**:
  - Updated Play Store release versioning to `versionName = 1.0.1` and `versionCode = 2` (`v.1.0.1+2`) targeting `Environment.staging` (`https://staging.pmii-marketing.com`), with `minSdk = 24` and `targetSdk = 36` (`compileSdk = 36`).
- **Official High-Definition `HCP Nexus` Icon & Unified Header Branding**:
  - Remastered the official `HN+` icon to 1024x1024 alpha-free HD resolution across Android mipmaps, iOS AppIcon set, Flutter drawer/login assets, Windows portal `.ico`, and embedded Territory Reconfiguration Web App header/login/favicon logos.
  - Updated application labels and top-level headers to **HCP Nexus** across Android, iOS, Flutter screens, and the Territory Reconfiguration Portal while preserving all active UAT workflows and Web App authentication invariants.
- **Indexed Search & Web-App-Style Pagination (`20 / 40 / 80 / 100`)**:
  - Added theme-aligned `PaginatedFooterBar` (`Prev`, page badge, `Next`, range preview, and `Rows per page: 20 | 40 | 80 | 100` segmented pills) across **HCP Masterlist**, **HCP Account**, and **Institution Directory**, backed by pre-lowercased search indices and memoized filtering/sorting to speed up load responsiveness and eliminate frame/OOM pressure on large lists.

---

## [v.1.1.0] - 2026-11-24
### UAT-Staging Build Reconfiguration (`com.pims.hcpnexus`, `1.1.0+2`)
- **Staging UAT Backend Connectivity**:
  - Compiled release artifacts against `Environment.staging` (`https://staging.pmii-marketing.com`) while retaining `v.1.0.0` untouched on `dev` (`dev.pmii-marketing.com`).
- **Android SDK & Versioning**:
  - Preserved `namespace` and `applicationId` as `com.pims.hcpnexus`.
  - Updated `minSdk = 24`, `targetSdk = 36` (`compileSdk = 36`), `versionCode = 2`, and `versionName = 1.1.0` (`1.1.0+2`).
  - Packaged unsigned Play Store bundle (`pims-hcpnexus-rel-1.1.0_unsigned.aab`, debug signatures stripped for upload keystore signing) and companion release APK (`HCP_Profiling_V.1.1.0.apk`).

---

## [v.1.0.0] - 2026-11-23
### Play Store Production Release & Android Configuration
- **Google Play Store Reconfiguration (`com.pims.hcpnexus`)**:
  - Updated Android `namespace` and `applicationId` to `com.pims.hcpnexus` with matching Kotlin `MainActivity` package.
  - Set Android SDK configuration to `minSdk = 23`, `targetSdk = 36` (`compileSdk = 36`) in compliance with Google Play API 36 requirements.
  - Reset initial Play Store release versioning to `versionCode = 1` and `versionName = 1.0.0` (`1.0.0+1`).
  - Configured release upload keystore signing (`pims_hcp_upload`) and packaged error-free signed `.aab` (`pims-hcpnexus-rel-1.0.0.aab`) alongside release `.apk` artifacts.

---

## [v.0.8.1] - 2026-11-12

### 🏥 Bi-Directional SFE Institution Approval Synchronization & Lockscreen Rejection Notifications
- **Descending Comment Hydration (`order_by=creation desc`)**:
  - Resolved Frappe comment pagination truncation flaw where ascending comment order clipped recent proposal reviews; updated comment query in `ApiService.fetchInstitutions()` and `app.py` to `order_by=creation desc&limit_page_length=2500` with chronological sorting.
- **Bi-Directional Cache Reconciliation (`_reconcileInstitutionStateAcrossCaches`)**:
  - Implemented automatic back-propagation from `HcpAccount`, `Doctor`, and `HcpProfileSubmission` linked rejection tags (`[REJECTED INSTITUTION: ...]`) to `_cachedInstitutions` ensuring instantaneous reflection of SFE rejections even before comment network round-trips.
- **Dynamic Rejection & Status Resolution (`Institution.isRejected`, `LocationResolver.isRejectedInstitution`)**:
  - Expanded `Institution.isRejected` to accurately detect all rejected states and rejection reasons while cleanly respecting pending resubmissions and approved facilities.
  - Enhanced `LocationResolver.isRejectedInstitution` and `getRejectedInstitutionReason` to recognize embedded rejection tags and reasons.
- **Prominent Mobile UI Rejection Badges & Callout Banners**:
  - Added visible rejection reason callouts in `InstitutionDirectoryScreen` aligned rows and guaranteed full MedRep visibility of rejected facility proposals in `InstitutionApprovalsScreen`.
- **Heads-Up & Lockscreen Rejection Alerts (`NotificationService`)**:
  - Broadened owner matching in `NotificationService.checkAndNotifyPendingRejections` to reliably deliver lockscreen and heads-up alerts when an SFE Specialist rejects a proposed facility.

---

## [v.0.8.0] - 2026-11-04

### 📋 DPA of 2012 Compliant Consent Naming via Employee `Company *` & `Branch` Lookup
- **Employee `Company *` + `Branch` Consent Entity Formatting (`LocationResolver.resolveConsentCompanyDetails`)**:
  - Updated `ApiService.fetchEmployeeDesignation()` to fetch and cache the mandatory `company` (`Company *`) field alongside `branch` and `department` from the ERPNext `Employee` DocType.
  - Updated the Step 1 Privacy Notice and Consent Form (`HcpWizardScreen._getConsentCompanyDetails()` and `SubmissionHistoryScreen`) to format the organization & program identity as **`<Company *> <Branch Acronym>`** (approved by the Compliance Department in accordance with the Data Privacy Act of 2012) instead of `<Company Acronym> <Full Program Name>`:
    - e.g., **`Professional Insights Marketing Services RTMD`** (instead of `PMII RiteMed`).
    - e.g., **`Professional Marketing Insights Inc. TPPI - Pedia`** (for `Employee` records under `Company: Professional Marketing Insights Inc.` and `Branch: TPPI - Pedia`).
    - e.g., **`Professional Marketing Insights Inc. ADC-Detailing`**, **`Professional Marketing Insights Inc. BCH`**, **`Pharmline Medforce Inc. FONTERRA ANMUM`**, **`Pharmline Medforce Inc. GSK HCP`**, and **`Pharmline Medforce Inc. COREnergy`**.

### 🏥 SFE Institution Approval & Masterlist Governance Workbench in Territory Reconfiguration Web App
- **Dedicated SFE Web Institution Approval Workbench (`#tab-institutions`)**:
  - Embedded the complete SFE Institution Approval, Normalization, Duplicate Remapping, and Rejection Workbench directly inside the **Territory Reconfiguration Web App** (`docs/territory_reconfiguration_portal.html`, `installers/Territory_Reconfiguration_App/`, and `installers/Streamlit_Deployment/app.py`) with 1,328 pre-hydrated baseline `Institution` records (`INST-00001` through `INST-09341`).
  - Simplified header to **`Institution Approval`**, unified navigation into the **5 KPI Windows** (`Institution Directory`, `Pending DSM Approval`, `Approved Masterlist`, `Rejected Proposals`, `MedRep Certified`) with theme-matched hover and active borderlines, aligned directory status badges to **`Draft`** matching the ERPNext `Institution` DocType, and unified row actions under the **`Actions ⌄`** dropdown popover.
  - Built 4 governance modals: **Normalize & Standardize Modal** (Proper Case formatter, `Government`/`Private` ownership, `Hospital`/`Clinic` type, dynamic service capabilities, and cascading 1,772-row official PSGC Region -> Province -> City/Municipality dropdowns), **Reject Institution Modal**, **Remap Duplicate Modal**, and **Audit Trail Modal**.
- **Seamless Real-Time Bidirectional Sync Between HCP Mobile App & Web Portal**:
  - Upgraded `ApiService.fetchInstitutions()`, `proposeNewInstitution()`, and `resubmitRejectedInstitution()` in `lib/services/api_service.dart` with schema-resilient queries, `<!--PIMS_META:{...}-->` Frappe `Comment` envelope hydration, and 15-second background auto-sync timers across Mobile and Web.

---

## [v.0.7.2] - 2026-10-27

### ?? Repository Separation & Unused Feature Pruning
- **Removed Unused Self-Service QR Prototype**:
  - Removed `lib/screens/self_service_qr_screen.dart` and its orphaned prototype caller `lib/screens/doctor_profile_screen.dart` (which are not part of the active HCP Profiling App roadmap).
- **Removed Separate MCP COREnergy App Files & Code**:
  - Removed all files belonging to the separate MCP COREnergy App project (`lib/main_corenergy.dart`, `lib/models/corenergy_engage.dart`, `lib/models/engagement.dart`, `lib/screens/corenergy_engage_detail_screen.dart`, `lib/screens/detail_screen.dart`, `lib/screens/list_screen.dart`, and `lib/services/db_helper.dart`).
  - Pruned all `COREnergyEngage` and `Successful COREnergy Engagement` methods (`fetchEngagements`, `fetchCOREnergyEngages`, `fetchCOREnergyEngageByName`, `createCOREnergyEngage`, `updateCOREnergyEngage`, `createEngagement`, `updateEngagement`, `syncOfflineData`) from `lib/services/api_service.dart`, `lib/screens/login_screen.dart`, and `lib/app_config.dart`, keeping the codebase 100% dedicated to the HCP Profiling App.

---

## [v.0.7.1] - 2026-10-27

### ??? Enterprise Security Hardening (6 Key Enhancements ? SEC-01 through SEC-08)
- **SEC-01 ? Protected Local Cache Directory & iOS File Sharing Lockdown**:
  - Disabled `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` (`<false/>`) in `ios/Runner/Info.plist` so cached doctor PII and local SQLite databases cannot be extracted via Finder/iTunes or the iOS Files app.
  - Migrated local JSON caches in `ApiService` from `getApplicationDocumentsDirectory()` to the protected `getApplicationSupportDirectory()` with automatic seamless fallback migration for existing field devices.
- **SEC-02 ? Server-Side Session Revocation & Cross-User Cache Isolation**:
  - Updated `ApiService.logout()` to dispatch `/api/method/logout` to ERPNext v15, stop any active local `TerritoryWebServer` instance, clear in-memory caches (`_cachedDoctors`, `_cachedHcpAccounts`, `_cachedSubmissions`, `_cachedInstitutions`), reset `_sfeModeOverride`, and flush `AppLogger` telemetry.
  - Added `_ensureUserCacheIsolation()` during login to automatically purge user-scoped cache files whenever a different user logs into a shared mobile device, while preserving full offline resilience when the same user reconnects.
- **SEC-03 ? Elimination of Hardcoded Service Account Fallback Credentials**:
  - Removed the hardcoded `'pims@admin'` fallback password from `installers/Streamlit_Deployment/app.py` and `installers/Territory_Reconfiguration_App/server.py`, reading service account credentials strictly from environment variables or `st.secrets` and binding the authenticated user's session opener directly.
- **SEC-04 ? Local On-Device QR Code Renderer & Territory Web Server Hardening**:
  - Created a zero-dependency ISO/IEC 18004 QR Code encoder and `CustomPainter` (`LocalQrCodeWidget` in `lib/screens/components/local_qr_code_widget.dart`) to render QR codes 100% offline on-device in `TerritoryPortalLauncherScreen` and `SelfServiceQrScreen`, eliminating third-party transmission of session tokens and doctor/MedRep PII to `api.qrserver.com`.
  - Replaced wildcard CORS (`Access-Control-Allow-Origin: *`) in `TerritoryWebServer` with strict origin validation, issued an `HttpOnly; SameSite=Strict` session cookie (`pims_portal_token`), and blocked cross-site/foreign-origin requests on `127.0.0.1`.
- **SEC-05 & SEC-06 ? Strict Role-Based Access Control (RBAC) Guardrails**:
  - Guarded `ApiService.toggleSfeMode()` so only `UserPosition.admin` and `UserPosition.sfe` can toggle SFE mode, removed the unused `setUserPosition()` mutator, and removed the broad `@profinsights.biz` email substring escalation in `_applyPositionFromRoleProfile()`.
- **SEC-07 ? Zero Raw `print()` Telemetry & Comprehensive Log Redaction**:
  - Expanded `AppLogger` redaction patterns to scrub JSON-serialized credentials (`"pwd"`, `"password"`, `"sid"`, `"csrf_token"`, `"api_secret"`) and `Authorization: Bearer/token` headers, and routed all remaining diagnostic `print()` calls across `lib/` through `AppLogger`.

### ? Ultra-Smooth Instant Directory Search Optimization
- **O(1) Hash Map Doctor Lookup in `DoctorAccountScreen`**:
  - Replaced repeated $O(N)$ linear scans (`_doctors.firstWhere(...)`) during search filtering and sorting with an $O(1)$ `_doctorsById` hash map lookup, and expanded the search filter to match Doctor Name, Doctor ID, Specialty, Workplace, and Territory instantaneously.
- **Pre-Tokenized Fast Filtering in `DoctorMasterlistScreen`**:
  - Pre-computed program doctor token sets outside the per-keystroke filter loop and short-circuited search queries prior to fuzzy token matching, delivering lag-free keystroke responsiveness across 6,135+ doctors.

---

## [v.0.7.0] - 2026-10-19

### 🔄 Live ERPNext HCP DocType Synchronization & Cache Resilience
- **Authoritative Network Synchronization**:
  - Resolved an issue in `fetchDoctors()`, `fetchHcpAccounts()`, and `fetchSubmissions()` where empty dataset responses (`{"data": []}`) were conflated with network failures due to `if (dataList.isNotEmpty)`.
  - Every network tier now treats an `HTTP 200 OK` response from ERPNext as authoritative, immediately updating in-memory cache and overwriting local disk cache (`doctors_cache.json`, `hcp_accounts_cache.json`, `submissions_cache.json`) with the live record set.
  - Offline cache fallback is strictly gated to execute only when live network requests genuinely fail (timeout, DNS failure, 5xx server errors, or true offline mode).
- **Universal Masterlist Limitless Auto-Pagination & Scalability**:
  - Replaced legacy 5,000-record query limitations with `limit_page_length=0` and intelligent automatic offset pagination across `fetchDoctors()`, `fetchHcpAccounts()`, `fetchSubmissions()`, and `fetchInstitutions()`.
  - Seamlessly ingests the full ERPNext universal doctor directory (6,135+ doctors) without truncating or omitting any records.
  - Expanded Doctor Directory header count box width in `doctor_account_screen.dart` ensuring high doctor counts (`6135 of 6135`) render crisply with zero visual clipping or wrapping.
  - Successfully resolved and purged targeted profile submission records in ERPNext v15.

### 🏥 MedRep Institution Certification & ERPNext DocType XLSX Export Reflection
- **Conditional Visibility for Certification Checkbox**:
  - The certification checkbox (*"This certifies that this institution which is not in the directory is accurate and active for coverage"*) now **only displays below the search field** when the encoded institution name is verified to be **strictly unique** with **zero duplicates or similarities** in the directory (`_detectedMatches.isEmpty`).
  - If matching suggestions, similar names, or duplicates are detected, or while the representative is actively typing, the certification checkbox remains completely hidden to prevent premature or duplicate submissions.
  - Added an instant search loading indicator in the search bar and automatic debounce state protection (`_isSearching`) to eliminate UI flashing.
- **DocType Note Recording & Seamless ERPNext XLSX Export**:
  - Recorded MedRep certification note directly on the ERPNext DocType (`certification_note`, `is_certified: 1`, and `remarks`):
    `"Certified by MedRep: Institution is accurate and active for coverage"`.
  - Added Frappe Comment audit logging via `/api/resource/Comment` on the `Institution` doc upon submission.
  - Updated `approvalStatusNote` and `LocationResolver.getInstitutionApprovalStatusNote`:
    Unapproved certified facilities dynamically display:
    `"this institution is not yet approved (Certified accurate and active for coverage)"`.
    Approved facilities transition to:
    `"this institution is now approved"`.
  - When administrators export `.xlsx` files from ERPNext Desk for `Institution`, `HCP Account` (`workplace_approval_note`), or `HCP Profile Submission`, this check note is clearly visible in the export.

### 🔒 Enterprise Form Security, Dynamic Multi-Program Consent & Progression Guardrails
- **Doctor Search Redundancy Elimination**:
  - Removed the redundant "+ Add as New Doctor" button from inside the doctor search modal (`_showHcpSelectorModal()`).
  - Search HCP strictly queries and selects existing doctors from the universal HCP masterlist; new doctor registrations are exclusively initiated through the dedicated "+ Add New Doctor" card in Step 2.
- **Dynamic Multi-Program Corporate Consent System**:
  - Step 1 consent agreement clause and privacy notices dynamically adapt based on the active logged-in program (e.g. `PMII Abbott Diabetic Care (ADC)`, `PMII Bayer`, `PMI Fonterra`, `PMII Galderma`, etc.), replacing static generic references with authentic corporate identity clauses.
- **Guarded & Interactive Cancel Doctor Action**:
  - Upgraded the inline text link into a prominent, outlined interactive button with icon (`Icons.close_rounded`) and confirmation alert dialog (`_confirmResetDoctor`).
  - Button visibility is cleanly guarded: it only appears when all mandatory fields of Step 2 (First Name, Last Name, Specialization, Workplace, Workplace Type, Practice) are completely fulfilled, avoiding screen clutter.
- **Step Progression & Tab Security Guardrails**:
  - Sequential unlocking enforced: Step 2 requires Step 1 completion (consent + signature/photo); Step 3 and Changes tabs require Step 2 completion.
  - Tapping locked tabs displays feedback SnackBars detailing the missing prerequisite.
- **Human-Centric Changes Summary Card**:
  - Eliminated the developer-style raw JSON monospace terminal card.
  - Implemented an executive, structured summary card grouping Basic Information changes, Specializations, Workplaces, Contact Channels, Survey Detailing, and Submission Audit Metadata.
- **Context-Specific Action Labels & Styling**:
  - Renamed generic "Add Row" buttons to descriptive action labels: `+ Add Specialization`, `+ Add Institution`, and `+ Add Contact/Email`.
  - Mandatory disclaimer `* indicates information that are mandatory` styled in crisp red (`#DC2626`).
  - First, Middle, and Last Name labels use `Text.rich` displaying neutral slate text with a red asterisk `*` without red input borders.
  - Removed `(Optional)` tag and helper text from Birth Date.

### 🧠 Gemini 4 Argon-Grade Smart HCP Recognizer & Progressive Phrase Shrinking
- **Institution / Workplace Progressive Phrase Shrinking**:
  - Dynamic multi-token shrinking algorithm in `LocationResolver.fuzzySearchInstitutions` and `searchDirectoryWithDuplicateDetection` starts with broad potential matches and dynamically narrows to strictly co-related facilities and direct branches as the user completes the full phrase.
  - Prunes unrelated facilities sharing only generic words (e.g. "hospital", "clinic", "center"), preventing false-positive Levenshtein drift.
  - Added live Smart Detector Phrase Bar with dynamic shrinking match count pill.
- **Step 2 Real-Time Doctor Name Recognizer**:
  - Real-time recognizer across First, Middle, and Last Name fields scanning universal `HCP` doctype masterlist (`_allDoctors`) with 180ms debounce.
  - Interactive field recognizer badge (`Icons.auto_awesome_rounded`) displays live match count pills.
  - Interactive "Person available in HCP" window pop-up below name fields with 1-click auto-fill, auto-populating full names, photo avatars, birth dates, specialty affiliations, workplaces, and contact channels.
  - Selecting an existing doctor merges automatically without managerial approval; continuing as new preserves full approval workflow.

### 🗺️ Territory Reconfiguration Web Portal & Enterprise Resilience
- **Dedicated Web App Versioning (`v.0.1.0`)**:
  - Separated the Territory Reconfiguration Web Portal version tracking from the mobile HCP app, branding the web portal as **`v.0.1.0`**.
- **Table Grid View Refinements**:
  - Cleaned up Assigned MedRep column by removing redundant territory code prefixes (`AD0101 - `).
  - Replaced development state labels with operational status badges: **`Active`** (emerald), **`Inactive`** (slate), or **`Vacant`** (amber).
  - Added **`Area / District`** column displaying coverage tag (`GMA/NLZ`, `GMA/SLZ`, etc.) and parent district with Column Visibility toggle (`colToggle_area`) and Filter By support.
- **Zero-Deletion Standard & Active / Inactive Operational Toggles**:
  - Completely pruned `Delete` action across Territory Tree and web app (strict zero-deletion policy).
  - Streamlined tree node action buttons strictly to: **`(Edit, Transfer Doctor, Rename, Active/Inactive)`**.
  - Added **`Tag Inactive / Vacant`** action with confirmation modal: decommissions resigned reps, preserves territory codes in ERPNext as Vacant for future cycles, and ensures zero doctor data loss.
- **Tree Node Alignment & Area Tag Precision**:
  - Standardized territory leaf node display: `${territoryCode} (${areaDistrictTag}) - ${medRepName}` (e.g. `AD0106 (GMA/NLZ) - JONEL APSAY`).
  - Added extensible `TERRITORY_AREA_MAPPINGS` dictionary and automatic district tag resolution (`resolveTerritoryArea`).
- **Program Dropdown Filtering in Territory Tree**:
  - Territory Tree root hierarchy strictly isolates branches by active selected program (`Abbott Diabetes Care`, `Bayer`, `RiteMed`, `Vivaro`).
- **Doctor Count Modal & Transfer Modal Upgrades**:
  - Clean, professional messaging for zero doctors and search queries; displays MedRep area code and district in header.
  - 3-way status button toggle: **`Active (Working)`**, **`Inactive (Resigned)`**, and **`Vacant`**.
  - Vibrant blue transfer action buttons with spacious multiline `<textarea>` for comprehensive transfer notes.
- **Authentication Security Intrusion Mitigation & Network Resilience**:
  - Implemented `SecurityIntrusionGuard` (client and server-side) with regex-based SQL injection, script injection, and command injection pattern detection.
  - Automated intrusion blocking, 15-minute progressive freeze, and 5-attempt rate-limiting safeguards.
  - Enforced an explicit, secure Login screen upon all redeployments and fresh browser sessions to eliminate unauthorized account exposure.
  - Extended network timeout to 15-25s with 2-stage gentle retry for field users on slow/unstable mobile networks.

---

## [v.0.6.5] - 2026-10-11

### 🏥 Multi-Doctor Institution Rejection Cascade, Smart Attestation & Zero-Loss Remapping
- **Human-Readable Facility Export (Zero Institution Codes)**:
  - Full human-readable facility names (e.g., `Pims Institution`, `Yamete Hospital`, `Unsaman General Hospital`) now automatically populate and export in ERPNext Excel/CSV exports across `HCP Profile Submission`, `HCP Account`, and `HCP` doctypes.
  - Rejection note tags permanently retain human-readable institution names and specific audit reasons (e.g., `[REJECTED INSTITUTION: Pims Institution - reject]`) tagged directly to the responsible MedRep owner for comprehensive SFE audit analysis.
- **Dynamic List View Column Preservation**:
  - All original list view columns (`Consent`, `Valid From`, `Valid To`, `Type`, `Practice`, `Account/Program`, `Territory`, `Territory Manager`) remain 100% active (`in_list_view: 1`) alongside the dedicated `Rejected Institution` column.
  - Prominent red indicator badges in List View and top alert banners in Form View without slicing or dropping any columns.
- **Multi-Doctor Rejection Propagation**:
  - When SFE rejects a newly proposed institution with cause, rejection tags (`[REJECTED INSTITUTION: <name> - <reason>]`) and status indicators automatically propagate across all doctors assigned to that MedRep who are affiliated with that facility.
  - Live ERPNext v15 bidirectional synchronization across `HCP Profile Submission`, `HCP Account`, and `HCP` doctypes, plus memory cache and disk snapshots.
- **Batch Remapping & Facility Synchronization**:
  - Remapping a rejected facility to an approved masterlist institution immediately updates and resolves all connected doctor records in batch under that MedRep.
  - Clears rejection remarks and indicators across all linked records in ERPNext and mobile app.
- **Inviolable Consent Signature Preservation**:
  - Captured doctor digital signatures (`consent_signature`) and consent agreements are strictly preserved byte-for-byte during facility remapping, editing, and resubmissions. MedReps never lose signed consents when modifying rejected institutions.
- **Mandatory Attestation & Smart Similarity Detector Gate**:
  - Real-time similarity detector remains continuously active while typing workplace names.
  - Mandatory certification checkbox gated before Location Details (Region, Province, City, Barangay, Street) can be entered: *"This certifies that this institution which is not in the directory is valid and accurate"*.
  - Submission and field entry remain locked until explicit certification is acknowledged.
- **1-Click Remapping UI**:
  - Added direct `Remap` action buttons in Doctor Profiling Wizard and Doctor Profile Workplace Table next to rejected institution badges.

---

## [v.0.6.5] - 2026-10-08

### 🧠 Intelligent AI Institution Detector & Acronym Recognition
- **Dynamic Acronym Extraction**:
  - Implemented multi-tier algorithmic acronym generator (`computeInstitutionAcronyms`) extracting literal initials, non-connector initials, core facility initials, and parenthetical acronyms (e.g., `"Ust"` $\rightarrow$ `"University of Santo Tomas Hospital"`, `"SLMC"` $\rightarrow$ `"St. Luke's Medical Center"`, `"PGH"` $\rightarrow$ `"Philippine General Hospital"`, `"MMC"` $\rightarrow$ `"Makati Medical Center"` / `"Metropolitan Medical Center"`).
  - Embedded comprehensive Philippine healthcare acronym knowledge dictionary (`_philippineMedicalAcronyms`).
- **99%+ Precision & Elimination of Interior Substring False Positives**:
  - Protected short queries ($\le 4$ characters) from matching interior characters of unrelated corporate names (e.g., query `"Ust"` previously matched `"Unitech Plastic Industry Corp."`, `"Trener Industries"`, and `"Toprite Plastic Industries"` because of the letters `"ust"` inside `"industry"`). Interior substring matching is strictly prohibited for short queries.
- **Complete Display of All Matching Facilities**:
  - Removed artificial display caps (`limit: 6` $\rightarrow$ `limit: 50`) and enlarged the directory dropdown with smooth scrollbar support (`maxHeight: 240`) to display all candidate institutions.
- **Location Details Locking & No Lock Icon**:
  - Location fields (Region, Province, City) remain non-fillable while matching suggestions are active or when workplace name is not yet fulfilled.
  - Strictly no lock icon implemented; clean non-lock status indicators and muted inputs are preserved.
- **Proposal Submission Block on Active Suggestions**:
  - Disabled "Submit for Approval" button whenever matching suggestions exist in the dropdown (`_detectedMatches.isNotEmpty && _selectedExistingInstitution == null`), directing the medrep to select from existing facilities or specify a distinct facility name to eliminate duplicate proposals.
- **Menu Drawer Version Clean Display**:
  - Retained HCP App version at `v.0.6.5` and removed the `+No.` build number suffix in the app navigation menu drawer.
- **ERPNext Rejection Reflection & 1:1 Audit Parity**:
  - Full bidirectional reflection of rejection messages and notes across `HCP Profile Submission`, `HCP Account`, and `HCP` doctypes on ERPNext (`[REJECTED INSTITUTION: <reason>]`).
  - Added custom fields `rejection_reason` and `workplace_approval_note` across `HCP Account` and `HCP` DocTypes on live ERPNext.
  - Deployed dynamic Client Scripts (`HCP Profile Submission-Client`, `HCP Account-Client`, `HCP-Client`, `Institution-Client`) and custom List View indicators (`HCP-List`, `HCP Account-List`, `HCP Profile Submission-List`, `Institution-List`) displaying prominent red status tags and badges.
  - Active Rejected Institutions in HCP Profiling (ERPN version): Rejected institutions remain active, visible, and fully trackable with zero deletion, facilitating continuous audit and 1-click SFE remapping.

---

## [V.0.6.9] - 2026-10-08

### 🌲 Territory Reconfiguration Live Tree & Masterlist Synchronization Overhaul
- **Elimination of Premature LocalStorage Override**:
  - Identified and removed the 400ms `setTimeout(() => switchProgram(), 400)` race condition in `refreshLiveData()` that prematurely reloaded stale `programTerritories` and overwrote live data before ERPNext or Streamlit responses arrived.
  - Converted `refreshLiveData()` to a true async pipeline with interactive spinning button UI (`Syncing ERPNext...`), awaiting live fetch across all DocTypes.
- **Bi-Directional Streamlit & Desktop Synchronization**:
  - Wired `action: "tree_refresh"` to parent Streamlit container, fetching 4 live datasets in parallel via `ThreadPoolExecutor` (`live_territories`, `live_sales_persons`, `live_employees`, `live_users`).
  - Increased query limits to `limit_page_length=2000` to guarantee ingestion of all 180+ territory nodes across all organizational branches.
  - Auto-expanded root `'All Territories'` and active program branch (`territoryBranch`) in `treeExpandedNodes` so newly synced nodes render immediately upon sync completion.
  - Added support for `custom_account_or_program` attribute matching in `getProgramTerritoryNames` to seamlessly include program-tagged territories.

### 👥 Sales Person Tree Creation & Child Table Schema Alignment (HTTP 417 Resolution)
- **ERPNext v15 Child Table Link Alignment**:
  - Registered missing `Monthly Distribution` master record **`Evenly Distributed`** for Fiscal Year 2026 (100% allocation across 12 months) on `dev.pmii-marketing.com`.
  - Registered missing healthcare `Item Group` categories (`Pharmaceuticals`, `Consumables`, `Diagnostic Equipment`, `Medical Devices`, `Oral Hypoglycemics`, `Insulin Delivery`, `Nutritional Supplements`, `Products`).
  - Removed unsupported `user_id` attribute from the `Sales Person` DocType payload to comply with Frappe schema constraints.
- **Multi-Stage Gateway & Client Resilience**:
  - Implemented 3-stage fallback recovery in `app.py` and `territory_reconfiguration_portal.html`:
    - **Stage 1**: Omit target child rows if linked distributions fail.
    - **Stage 2**: Reassign parent to `'Sales Team'` if parent node validation fails.
    - **Stage 3**: Unlink employee if employee link validation fails.
  - Immediate cascade refresh of `availableSalesPersons` upon creation to update dropdowns and hierarchy trees instantly.

---

## [V.0.6.8] - 2026-10-08

### 🏥 SFE / Admin Rejected Institution Remapping Multi-DocType Propagation
- **ERPNext Workflow State Alignment (`Remapped`)**:
  - Registered `Workflow State` **`Remapped`** and `Workflow Action Master` **`Remap`** in ERPNext v15.
  - Updated `Institution WF` with allowed transitions from `Rejected` and `Pending Approval` to `Remapped` via action `Remap`, eliminating HTTP 417 `WorkflowPermissionError: Workflow State transition not allowed from Rejected to Remapped`.
- **Dynamic Cross-DocType Child Table Synchronization**:
  - Overhauled `remapRejectedInstitution` in `ApiService` to dynamically query ERPNext backend for all linked submissions, doctors, and program accounts rather than relying solely on in-memory collections.
  - Aligned exact child table schemas for all three DocTypes:
    - `HCP Profile Submission`: child table `table_workplaces` (`HCP Profile Submission Workplaces`) with `hcp_workplace`, `workplace_name`, `city_municipality`, `province_name`.
    - `HCP`: child table `hcp_workplace` (`HCP Workplaces`) with `hcp_workplace`, `city_municipality`, `province_name`.
    - `HCP Account`: child table `workplace_info` (`HCP Account Workplace`) with `hcp_workplace`, `city_municipality`, `province_name`.
  - Automatically clears rejected flags, writes remediation tracking remarks (`[Remapped to ...]`), persists updated local cache files, updates in-memory stores, and immediately unblocks MedRep profiling submissions.
- **Client-Side Remapped Facility Status Awareness**:
  - Added `isRemapped` getter to `Institution` model.
  - Updated `LocationResolver.isRejectedInstitution` to exclude remapped facilities so that remapped institutions are immediately accepted as valid and cleared from rejected filter lists.

### 🔤 Proper Title Case Normalization for HCP Names & Doctor Middle Names
- **Root Cause Elimination in `DataSanitizer`**:
  - Identified that `DataSanitizer.sanitizePayload` was checking `key.contains('id')` to convert IDs to uppercase; because `'middle_name'` contains `'id'` (`m-id-dle`), all middle names were inadvertently uppercased to ALL CAPS (`PAMBUENA`, `DE LEON`).
  - Refined payload sanitizer logic so that `name` and `middle` keys strictly route to `cleanTrimProper`, and ID uppercasing is strictly constrained to standalone `id`, prefix `id_`, suffix `_id`, or `_id_`.
- **HCP Profiling Wizard & Model Serialization**:
  - Added `cleanTrimProper` normalization in `Hcp.toJson()`, `HcpProfileSubmission.toJson()`, and `_syncFullName()` in `HcpWizardScreen`.
  - Added `TextCapitalization.words` to doctor name input fields in `HcpWizardScreen`.
  - Backfilled and normalized existing ERPNext records with uppercase middle names across `HCP` and `HCP Profile Submission`.

## [V.0.6.7] - 2026-10-07

### 🌐 Streamlit Cloud Custom Component Handshake & Cloud Proxy Optimization
- **Immediate Head-Level Streamlit Handshake**:
  - Embedded an ultra-fast handshake script directly inside the `<head>` of the Territory Reconfiguration Portal HTML that dispatches `streamlit:componentReady` and `streamlit:setFrameHeight` within 50ms of script evaluation.
  - Implemented a 200ms interval heartbeat until the parent Streamlit window sends its initial `streamlit:render` message, completely beating the internal 4.5-second timeout in Streamlit Community Cloud and eliminating the *"Your app is having trouble loading the app.pims_portal component"* error.
- **Production Server CORS & Proxy Alignment**:
  - Configured `.streamlit/config.toml` with `enableCORS = false` and `enableXsrfProtection = false` to enable seamless cross-origin communication between the parent Streamlit frame and the sandboxed custom component iframe on `*.streamlit.app`.
  - Added `enableStaticServing = true` and `enableWebsocketCompression = false` to ensure persistent static asset serving and prevent WebSocket drops over cloud proxies.
  - Disabled `runOnSave` to eliminate unprompted server restarts and file lock contentions in cloud containers.

## [V.0.6.6] - 2026-10-07

### 👤 Territory Reconfiguration: ERPNext Registered User ID Standard & Robust Dropdown Controller
- **ERPNext Registered User Email Account Standard**:
  - Enforced that User ID strictly displays and stores the registered ERPNext User email account (e.g. `lesantos@pims-marketing.com`), completely eliminating misleading employee ID numbers (`EMP-xxxxx` / `HR-EMP-xxxxx`).
  - Purged random placeholder employee ID generation across territory initialization, addition, transfer, and restoration workflows.
- **Table Grid View & Modal Unassigned State Precision**:
  - In Table Grid View, unassigned territory codes without a designated user now explicitly display `"Unassigned"` with subtle badge styling (`#F4F4F5`, grey border), eliminating fake `EMP-10023` tags.
  - In Edit and Add Territory modals, User ID and Territory Manager fields cleanly display `"Unassigned"` placeholder text when unassigned.
  - Added dedicated `(Unassigned) - Leave User ID unassigned` option at the top of the User ID searchable dropdown.
- **Robust Dropdown Interaction & Remote Search Architecture**:
  - Implemented `toggleErpDropdown(fieldId, event)` with outside click dismissal, eliminating unhandled ReferenceErrors.
  - Upgraded `openErpDropdown(fieldId, forceShowAll)` to present the full unfiltered directory of available users and sales persons on initial click or focus.
  - Enhanced `dispatchRemoteErpSearch` to query ERPNext `User` DocType dynamically with debounced search, persisting live matches to local storage cache.

## [V.0.6.5] - 2026-10-07

### 🌳 Territory Reconfiguration: Optional Territory Manager & Dynamic Auto-Assignment
- **Non-Mandatory Territory Manager on Child Folders & Nodes**:
  - Removed mandatory requirement (`*`) for Territory Manager in the Add Child modal (`#treeAddModalOverlay`) and Edit modal (`#treeEditModalOverlay`), allowing creation of unassigned group folders and territory nodes.
  - Set default input placeholder to `"Unassigned"`.
  - Added 1-Click `(Unassigned)` option to the top of the Territory Manager searchable dropdown.
- **Dynamic Auto-Detection on Territory Code Input**:
  - Integrated reactive `onTreeAddNameInput(val)` listener on the Territory Name field.
  - Automatically searches existing territory hierarchy (`territoryTreeData`), program territory masterlist (`programTerritories`), and sales representatives (`availableSalesPersons`).
  - Instantly populates the Territory Manager and associated User ID if an assigned manager is detected for the entered territory code, and gracefully reverts to `"Unassigned"` placeholder if no manager is assigned.

## [V.0.6.4] - 2026-10-07

### 🔄 Territory Reconfiguration: Resigned Representative Doctor Handover & Search-Filtered Workbench
- **Resigned Representative Doctor Handover Directive**:
  - Implemented comprehensive "Tag Resigned & Handover" workflow across both Table Grid View actions and Territory Tree View editor modal (`#treeEditModalOverlay`).
  - Added dedicated Handover Prompt Modal (`#resignedHandoverPromptModalOverlay`) confirming previous representative identity, covered doctor headcount, and newly assigned representative.
  - Enabled 1-Click "Quick Resign & Auto-Merge Doctors" which automatically reassigns the territory code, merges 100% of previous doctors to the new MedRep, logs audit trails, and updates ERPNext via live PUT dispatch.
  - Provided "Custom Transfer Workbench" pathway allowing fine-grained selection and doctor-by-doctor reassignment.
- **2-Pane Doctor Transfer Workbench Search & Filtering**:
  - Added real-time search filter inputs to both Target Territory and Source Territory doctor lists with instant debounced filtering.
  - Integrated directive banners showing previous representative name, territory code, and total doctors to be transferred.
  - Added "Merge All Doctors (X)" batch transfer button and "Clear All" reassignment actions.
- **Bi-Directional Streamlit & Local Storage Persistence**:
  - Enhanced `saveDoctorTransfer()` and `executeQuickResignAndMerge()` to serialize updated territory and account collections to `localStorage` and emit reactive `streamlit:setComponentValue` messages.

## [V.0.6.3] - 2026-10-06

### 🏥 Institution Field & Workplace Search: Lag Elimination & Smart Non-Blocking Intelligence
- **Zero-Lag Typing & UI Debouncing Engine**:
  - Implemented asynchronous 200ms debouncing across `ProposeInstitutionDialog`, `HcpWizardScreen` workplace picker, and `SfeInstitutionDashboardScreen`.
  - Added O(1) fast-path candidate pre-filtering to `searchDirectoryWithDuplicateDetection` that skips 95%+ of irrelevant records before regex execution, eliminating UI thread freezing and delivering smooth 60fps typing.
- **Smart Phrase & Keyword Similarity Precision**:
  - Replaced whole-phrase Soundex collisions that previously produced unrelated recommendations (e.g. matching "St. Jude Clinic" against "St. Luke's Medical Center").
  - Added apostrophe normalization (`st lukes` matching `st. luke's`) and word stemming to accurately detect genuine facility phrases and distinctive keywords.
  - Raised suggestion confidence threshold to 65.0+ so only truly relevant facilities are suggested.
- **Complete Elimination of MedRep Lock-Up**:
  - Unlocked Step 3 Location fields (Region, Province, City, Address) immediately upon classification and workplace name entry (>= 3 chars), removing the previous `!_hasDuplicateMatches` barrier.
  - Transformed the aggressive red "Submission Locked" banner into an informative, non-blocking green suggestion banner ("💡 Similar Facilities in Masterlist").
  - Empowered MedReps to freely submit new institution proposals even when similar facilities exist in other locations, while maintaining exact identical duplicate safeguards.

## [V.0.6.2] - 2026-10-06

### 🗺️ Territory Reconfiguration Web App: Permanent View Mode Invariance & Anti-Revert Hardening
- **Deterministic CSS-Level Invariant View Mode Enforcement**:
  - Implemented `body[data-editor-view="grid"]` and `body[data-editor-view="tree"]` high-priority CSS rules with `!important` overriding all sub-view display states (`#gridTableView`, `#territoryTreeView`, `#btnAddTerritoryRecord`, `#btnBatchCodeRename`, `#tablePaginationWrapper`).
  - Completely eliminates any script-level, DOM layout, or event-driven forced revert to Territory Tree View when switching to Table Grid View.
- **Triple-Redundancy View Persistence & Session Isolation**:
  - Bound `window.activeEditorViewMode` to a reactive property on `window.isTreeViewActive` with bi-directional synchronization.
  - Mirrored persistence across `sessionStorage`, `localStorage`, and the root DOM `data-editor-view` attribute to survive sandboxed iframe storage restrictions on Streamlit Community Cloud.
- **Event Debounce & Click Cooldown Protection**:
  - Hardened `toggleEditorView(event)` with `preventDefault()`, `stopPropagation()`, `stopImmediatePropagation()`, and a 350ms timestamp cooldown guard to prevent touch/click event bubbling from rapidly toggling the view back and forth.
- **Removal of Legacy Forced Resets in Auth & Background Sync Pipelines**:
  - Purged all unconditional view mode resets from `applyAuthenticatedUser()`, `switchProgram()`, `syncTreeWithERPNext()`, and `streamlit:render` message handler.
  - Auth checks and background masterlist re-synchronization now strictly honor the active view mode without touching or resetting it.
- **Cache-Busting HTTP Headers & GitHub Repo Synchronization**:
  - Added `<meta http-equiv="Cache-Control">`, `<meta http-equiv="Pragma">`, and `<meta http-equiv="Expires">` tags in `<head>` to prevent browsers from serving stale cached iframe builds.
  - Synchronized and pushed directly to `https://github.com/LetscodeJosh/PIMS-Territory-Reconfig-Portal.git` on branch `main`.

---

## [V.0.6.1] - 2026-10-06

### 🗺️ Territory Reconfiguration Web App: Table Grid View Switching & View State Invariance
- **Table Grid View Forced-Reset Elimination**:
  - Resolved bug where switching from Territory Tree View to Table Grid View was being overridden and forced back to Territory Tree View upon subsequent state changes, Streamlit component renders, or session checks.
  - Implemented bidirectional view synchronization via `setEditorViewMode(mode)` and synchronized button label heuristics: clicking a button displaying `"View as Table Grid"` strictly engages Grid View (`isTreeViewActive = false`), eliminating DOM vs in-memory inverted boolean race conditions.
  - Added `initPortalViewMode()` on `DOMContentLoaded` to immediately align DOM elements (`gridTableView`, `territoryTreeView`, `btnToggleView`, `btnAddTerritoryRecord`, `btnBatchCodeRename`, `tablePaginationWrapper`) with the user's persisted view preference in `localStorage.pims_territory_active_view`.
- **Gated Pagination Visibility Guard**:
  - Hardened `renderTree()` to only hide `#tablePaginationWrapper` when Territory Tree is truly active (`if (pagEl && isTreeViewActive) pagEl.style.display = 'none';`).
  - Table Grid pagination bar now remains docked and visible across all bulk operations, doctor transfers, and background synchronization events.
- **Sidebar Tab View State Restoration**:
  - Updated `openTab('tab-editor')` to invoke `updateEditorViewModeUI()` when navigating back from Realignment or Summary tabs, ensuring the user's active view mode is seamlessly maintained.
- **Single Source of Truth & Zero-Drift Parity**:
  - Re-synchronized all portal copies across `docs/`, `assets/web/`, `installers/Territory_Reconfiguration_App/`, `installers/Streamlit_Deployment/`, and `releases/legacy_versions/V.0.6.1/` with 100% byte-for-byte SHA-256 hash parity.

---

## [V.0.6.0] - 2026-10-06

### 🏥 Institution Rejection, Multi-DocType Reflection & SFE Remapping Workflow
- **Multi-DocType Rejection Propagation**:
  - When an institution is rejected by SFE due to duplication or invalid status, the rejection cause note is immediately reflected across:
    - **`HCP Profile Submission`**: Injected into `status_note` (`[REJECTED INSTITUTION: <cause>]`) and child table `workplaces[].workflow_state = "Rejected"`.
    - **`HCP Account`**: Persisted in `remarks` (`[REJECTED INSTITUTION: <cause>]`).
    - **`HCP` (Doctor Masterlist)**: Injected into `notes` and marked in `workplaces[].status = "Rejected"`.
- **Pre-Submission Wizard Guard**:
  - In `HcpWizardScreen`, pre-submission validation detects any rejected institutions in the proposed workplaces and immediately blocks submission with a descriptive error: `"Cannot submit: <Facility> (Reason: <cause>) was rejected by SFE and cannot be used for profiling. Please remove or have SFE remap this institution."`
- **Lockscreen / Homescreen Heads-up Notification Engine**:
  - Integrated `flutter_local_notifications` with `NotificationVisibility.public`, `Importance.max`, and `Priority.high`.
  - Notifications pop up on the lockscreen and homescreen even when the MedRep is logged out of the app, utilizing cached `last_active_medrep_user` in `SharedPreferences`.
  - Also alerts the MedRep upon SFE resolution/remapping.
- **SFE Institution Remapping Hub ("Change / Remap for MedRep")**:
  - SFE Specialists have a dedicated action in `SfeInstitutionDashboardScreen` and `InstitutionApprovalsScreen` to remap rejected facilities to active, approved masterlist facilities.
  - Automatically updates `HCP`, `HCP Account`, and `HCP Profile Submission`, clearing the rejection block and unblocking MedRep profiling.
- **Label Standardization**:
  - Renamed all UI occurrences of **"Doctor Listing"** $\rightarrow$ **"HCP"**.
  - Renamed all UI occurrences of **"Doctor Account"** $\rightarrow$ **"HCP Account"**.
- **Real-World Simulation Suite**:
  - Provided 1-tap in-app simulation icon in the SFE Dashboard.
  - Authored automated end-to-end simulation script `scratch/simulate_institution_rejection_workflow.py`.
  - Documented simulation runbook in `docs/INSTITUTION_REJECTION_AND_REMAP_SIMULATION_GUIDE.md`.

---

## [V.0.5.5] - 2026-10-05

### 🚀 User Account Live Full Name & Database Bidirectional Synchronization
- **User Account Full Name Dropdown Display**: Updated the User Account search dropdown menu in Territory Add, Edit, and Management modals to display the true, registered **Full Name** from ERPNext live `User` doctype (e.g. `lesantos@pims-marketing.com` shows subtitle `Leonniel Santos`, `leritargieian@gmail.com` shows subtitle `Argie Adaptar Lerit`, `jptan@profinsights.biz` shows subtitle `Joshua Tan`, etc.) matching the live ERPNext user directory 1:1.
- **Live ERPNext User Masterlist Integration**: Added `fetch_live_users` to `app.py` pulling all users (`limit_page_length=3000`) concurrently with territories, sales persons, and employees via multi-threaded ThreadPoolExecutor. Passed live user masterlist into web app portal component with session persistence.
- **Table Grid & Territory Tree Unified Database Reflection**:
  - Implemented `syncProgramTerritoriesWithTree()` in the web app, ensuring that every simulation (Add Child/New Territory, Edit Parent/Manager/User, Rename, and Delete) performed in Table Grid View or Territory Tree View immediately updates the local model, persists to cache, and dispatches directly to the ERPNext backend.
  - Hardened backend `execute_tree_action` with automatic fallback retry on `tree_add` and `tree_edit` if manager links trigger validation constraints, guaranteeing that all territory mutations reflect live in the ERPNext database (`dev.pmii-marketing.com`).
  - Both views now render in synchronized lockstep upon every user action and ERPNext backend feedback event.

---

## [V.0.5.4] - 2026-10-02

### 🛡️ Enterprise Security Overhaul & Hardening
- **Hardware-Backed Keystore/Keychain Credential Storage**: Migrated `BiometricService` from plaintext `SharedPreferences` to `FlutterSecureStorage` (AES-GCM encrypted via Android Keystore & iOS Keychain). Automatically scrubs legacy plaintext credential keys on startup.
- **Offline Authentication Gating**: Hardened `ApiService.login()` against airplane-mode / offline bypass. Offline mode now strictly requires non-empty credentials matching the device's enrolled owner, preventing unauthorized access on lost or stolen devices.
- **Embedded Web Server Session Token Authorization**: Secured `TerritoryWebServer` (`lib/services/territory_web_server.dart`) by enforcing ephemeral session tokens on all `/api/` endpoints (`/api/status`, `/api/live-data`, `/api/sync`) for LAN connections. Added `X-Content-Type-Options: nosniff` and `X-Frame-Options: SAMEORIGIN`.
- **Android Network Security Configuration**: Enforced HTTPS across all remote network connections in `res/xml/network_security_config.xml` with `android:usesCleartextTraffic="false"` and `android:allowBackup="false"`, while permitting loopback HTTP solely for embedded local web views.
- **Production Keystore Signing Configuration**: Refactored `android/app/build.gradle` to load production release signing keys from environment variables (`KEYSTORE_PATH`, `KEYSTORE_PASSWORD`, etc.) or secure secrets, eliminating hardcoded debug keystores.
- **Strict SSL/TLS Certificate Validation**: Enforced trusted CA certificate validation on ERPNext web proxies (`app.py` and `server.py`).
- **Streamlit CORS Hardening & Credential Scrubbing**: Set `enableCORS = true` in Streamlit `config.toml` and scrubbed plain-text passwords immediately upon authentication in `app.py`.
- **Automated CI/CD Pipeline**: Integrated GitHub Actions workflow (`.github/workflows/ci_cd.yml`) with Bandit SAST, `flutter analyze`, 64 unit & workflow tests, tech debt audits, and multi-platform packaging.

### Added & Enhanced
- **Responsive Viewport & Sticky Table Pagination**: Fixed layout responsiveness where the bottom pagination controls were clipped off-screen on laptop displays and required users to zoom out. Replaced rigid `calc(100% - 96px)` with dynamic nested flexbox (`flex: 1 1 0; min-height: 0;`) and docked pagination controls using `position: sticky; bottom: 12px;` so pagination is visible and accessible at all zoom levels (100%, 125%, 150%).
- **Notification Auto-Dismiss**: The lower-right logged-in user notification (`#activeUserSessionToast`) now displays upon login and automatically dismisses completely after 4.5 seconds with zero lingering UI elements or cards.
- **Zoom In/Out Notification Loop Prevention**: Resolved issue where zooming in or out caused notifications to repeatedly pop up due to re-emitted `streamlit:render` events; added `loginNotificationShown` gating to restrict notifications strictly to initial authentication.
- **Dynamic Streamlit Frame Sizing**: Replaced hardcoded `1080px` frame height in `initStreamlitComponent()` with dynamic `window.innerHeight` synchronization (`sendStreamlitFrameHeight`).
- **High-Performance Fast Backend Authentication**: Resolved slow login delays by implementing `ThreadedTCPServer` in desktop `server.py`, strict 6-second timeout watchdogs, fast-path administrator login, and `Connection: close` socket starvation protection.
- **ERPNext 1:1 Territory Tree Workbench**: Full hierarchy operations (Add Child to folders, Edit, Rename, Delete, MedRep reassignment) with doctor coverage tracking and audit trail synchronization.

---

## [V.0.1.0] - 2026-08-27

### 🚀 Major Highlights & Workflows
- **App Rebranding**: Renamed application from "PIMS HCP" to **"HCP Profiling"** across Login, Navigation Drawer, and App metadata.
- **Redesigned Step 2 (Doctor's Information)**:
  - Uncluttered default view displaying only the top DOCTOR'S INFORMATION card and search input.
  - Interactive **Profile Action** auto-detection for existing vs new HCP.
  - Form fields dynamically pop up when selecting an existing doctor or clicking `[ Add New Doctor ]`.
  - Left-aligned all `+ Add Row` buttons across Specializations, Workplaces, and Contacts.
- **Removed "Others" Tab & Auto-Populated Hidden Form Fields**:
  - Automatically derives `account_or_program`, `territory`, `sales_person`, and `submission_date` behind the scenes.
  - Hidden from direct view to streamline user workflow while ensuring all mandatory ERPNext fields are populated.
- **Accurate Real-Time Submission Timestamping**:
  - Automatically captures the exact system submission timestamp (formatted for 12-hour AM/PM display) in ERPNext doctype `HCP Profile Submission`.
- **In-Place Doctor Update & Overwrite (Tamper Prevention)**:
  - Updating an existing doctor profile immediately updates the doctor record in ERPNext master list and syncs the corresponding HCP Account without requiring manual managerial approval or creating duplicate submission entries.
- **Accurate Counting & Filter Alignment**:
  - Doctor account screen denominator counting resolved accurately across all account roles (medrep, managerial, admin).
- **Human-Readable PSGC Geo-Resolution**:
  - Added comprehensive PSGC dictionary for Philippine cities and provinces to render clean names (e.g. "Manila City", "Metro Manila-Manila") rather than raw technical codes.

### 📦 Release Binaries
- `releases/V.0.1.0/HCP_Profiling_V.0.1.0.ipa`
- `releases/V.0.1.0/PIMS_HCP_V.0.1.0.ipa`
- `HCP_Profiling.ipa` (root symlink/build)
