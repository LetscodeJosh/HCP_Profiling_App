# Release Notes — HCP Nexus Dental Production (`v.1.2.0-beta.31`, Build 62)

- **Branch**: `prod-dental` (`AppVariant.dental`, `Environment.production` -> `https://hris.pmii-marketing.com`)
- **Tag**: `prod-dental-v1.2.0-beta.31`
- **Version**: `v.1.2.0-beta.31` (`1.2.0+62`)
- **Release Date**: December 11, 2026
- **Binaries**: Deferred on-demand (`binariesDeferred: true`)

---

## What's New (Stakeholder Summary)

**One-Line Summary**: Saved local drafts and their Consent Photos now remain visible and submittable across TestFlight updates and offline mode on iPads/iPhones, with clear Review tab guidance if any required field is missing.

- **Hidden local drafts recovered**: MedReps using offline mode after a TestFlight update immediately see all previously saved local drafts in **HCP Profile Submissions**, even if an earlier build saved a stale program tag or offline login used a username instead of a full email.
- **iOS TestFlight Consent Photo recovery**: Saved draft and offline-queue Consent Photos automatically recover even when iOS changes the app folder path during a TestFlight update.
- **No more stale program defaults**: Saving or reopening a draft automatically aligns with `Employee.branch` (`iNova-Dental`) instead of falling back to `Abbott Diabetes Care` or `COREnergy`.
- **Clear Review tab Submit buttons**: Added an explicit callout on the Review tab explaining any missing required Step 1/Step 2 fields (with 1-tap navigation to fix them) and added `SafeArea` padding so `Submit for Approval` / `Submit for Processing` is never clipped on iPhones or iPads.

---

## Technical Details
- Promoted `staging-dental` (`bace612`, `v.1.2.0-beta.30`, tag `dental-v1.2.0-beta.30`) containing `fix/local_draft_recovery` (`60c7eca`).
- Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), `HcpPracticeResolver`, all 5 `opt_*` promotional fields (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`), strict `Clinic` + `Dental Clinic` Institution filtering, and Existing HCP `Processed` transition.
- Zero Production ERPNext writes performed (`binariesDeferred: true`).
