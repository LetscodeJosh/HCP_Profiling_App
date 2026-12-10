# Release Notes — HCP Nexus Dental Staging (`v.1.2.0-beta.26`, Build 55)

- **Branch**: `staging-dental` (`AppVariant.dental`, `Environment.staging` -> `https://staging.pmii-marketing.com`)
- **Tag**: `dental-v1.2.0-beta.26`
- **Version**: `v.1.2.0-beta.26` (`1.2.0+55`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred on-demand (`binariesDeferred: true`)

---

## What's New (Stakeholder Summary)

**One-Line Summary**: Every Existing Dental HCP profile submission now reliably finishes in **Processed** status instead of occasionally staying stuck in **Draft**.

- **Reliable Processed status for Existing HCPs**: Submitting updates for an existing dentist refreshes the latest server record and automatically retries the workflow transition so timing conflicts (such as right after saving survey answers) never leave completed profiles stuck in `Draft`.
- **Clean ERPNext fallback recovery**: Removed an invalid `status` field from fallback updates so recovery writes succeed cleanly on ERPNext v15.
- **No duplicate submissions on retry**: Both online and offline-queued Existing HCP submissions recover their `Processed` status in place on the same document without creating duplicate records.
- **All Dental Staging workflows preserved**: Dental Privacy Consent, Dental filters, Step 2 PRC Number, Local Save as Draft, Step 3 Survey Questionnaire, PSGC locations, HCP Account workplaces, Institution duplicate guard, and Consent Photo uploads remain 100% intact.

---

## Technical Details
- Promoted `dev` (`2de40b7`, `v.1.6.7-alpha`, tag `v1.6.7-alpha.1`) containing `fix/submission_processed_state` (`37a0587`).
- Preserved `AppConfig.defaultVariant = AppVariant.dental` and `AppConfig.defaultEnvironment = Environment.staging` (`https://staging.pmii-marketing.com`).
