# Release Notes — HCP Nexus Dental Production (`v.1.2.0-beta.33`, Build 65)

- **Branch**: `prod-dental` (`AppVariant.dental`, `Environment.production` -> `https://hris.pmii-marketing.com`)
- **Tag**: `prod-dental-v1.2.0-beta.33`
- **Version**: `v.1.2.0-beta.33` (`1.2.0+65`)
- **Release Date**: December 11, 2026
- **Binaries**: Deferred on-demand (`binariesDeferred: true`)

---

## What's New (Stakeholder Summary)

**One-Line Summary**: Prevents duplicate resubmissions of already-submitted drafts with an instant warning pop-up and guides MedReps with clean live notifications whenever required draft fields are blank.

- **No more duplicate submissions from recovered drafts**: If a saved local draft matches a profile already submitted in ERPNext (or queued to sync), the app blocks resubmission, shows a clear **Already Submitted in ERPNext** pop-up with the existing Submission ID and status, and lets the rep remove the redundant local copy in one tap.
- **Clear incomplete-draft warning notifications**: Opening, editing, or saving an incomplete draft displays a clean warning banner and floating notification (*"This form is incomplete and you will not be able to submit. Complete it first."*) listing every blank required field.
- **One-tap jump to blank required fields**: Each missing required field appears as a tappable chip that jumps straight to the exact step (Step 1, Step 2, or Step 3) and clears automatically as soon as the field is completed.

---

## Technical Details
- Promoted `staging-dental` (`cc841d2`, `v.1.2.0-beta.32`, tag `dental-v1.2.0-beta.32`) containing `feature/local_draft_recovery` (`64f7ced`) and `feature/local_draft_recovery_warningnotification` (`b3f8683`).
- Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), `HcpPracticeResolver`, all 5 `opt_*` promotional fields (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`), strict `Clinic` + `Dental Clinic` Institution filtering, Existing HCP `Processed` transition, and offline local draft recovery.
- Zero Production ERPNext writes performed (`binariesDeferred: true`).
