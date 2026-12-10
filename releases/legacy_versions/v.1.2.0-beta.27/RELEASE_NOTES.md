# Release Notes — HCP Nexus Dental Production (`v.1.2.0-beta.27`, Build 56)

- **Branch**: `prod-dental` (`AppVariant.dental`, `Environment.production` -> `https://hris.pmii-marketing.com`)
- **Tag**: `prod-dental-v1.2.0-beta.27`
- **Version**: `v.1.2.0-beta.27` (`1.2.0+56`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred on-demand (`binariesDeferred: true`)

---

## What's New (Stakeholder Summary)

**One-Line Summary**: Every Existing Dental HCP profile submission now reliably finishes in **Processed** status in ERPNext instead of occasionally staying stuck in **Draft**.

- **Reliable Processed status for Existing HCPs**: Submitting updates for an existing dentist refreshes the latest server record and automatically retries the workflow transition so timing conflicts (such as right after saving survey answers) never leave completed profiles stuck in `Draft`.
- **Clean ERPNext fallback recovery**: Removed an invalid `status` field from fallback updates so recovery writes succeed cleanly on ERPNext v15.
- **No duplicate submissions on retry**: Both online and offline-queued Existing HCP submissions recover their `Processed` status in place on the same document without creating duplicate records.
- **All Production Dental features preserved**: Dynamic `HCP Practice` options, all 5 promotional communication checkboxes, Dental Privacy Consent, Step 1 Consent Photo uploads & previews, Step 2 PRC Number, Local Save as Draft, Step 3 Survey Questionnaire, PSGC locations, HCP Account workplaces, and Institution duplicate protection remain 100% intact with zero Production server changes.

---

## Technical Details
- Promoted `staging-dental` (`fb83a75`, `v.1.2.0-beta.26`, tag `dental-v1.2.0-beta.26`) containing `fix/submission_processed_state` (`37a0587`).
- Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), `HcpPracticeResolver`, and all 5 `opt_*` promotional fields (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`).
- Zero Production ERPNext writes performed (`binariesDeferred: true`).
