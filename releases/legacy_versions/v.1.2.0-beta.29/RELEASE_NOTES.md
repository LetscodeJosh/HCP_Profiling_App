# Release Notes — HCP Nexus Dental Production (`v.1.2.0-beta.29`, Build 59)

- **Branch**: `prod-dental` (`AppVariant.dental`, `Environment.production` -> `https://hris.pmii-marketing.com`)
- **Tag**: `prod-dental-v1.2.0-beta.29`
- **Version**: `v.1.2.0-beta.29` (`1.2.0+59`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred on-demand (`binariesDeferred: true`)

---

## What's New (Stakeholder Summary)

**One-Line Summary**: The Dental app's Institution Directory now strictly lists only **Clinic** + **Dental Clinic** facilities and always shows the exact, accurate total count.

- **Strict Dental Clinic filtering**: Only institutions classified as **Institution Type = Clinic** AND **Service Capability = Dental Clinic** appear in the Institution list, cleanly excluding hospitals, general clinics, and unclassified facilities.
- **Guaranteed accurate counts**: Multi-page loading checks ERPNext's live total count, recovers cleanly if a page fails mid-load, deduplicates IDs, and keeps both the Directory header badge and pagination footer counts 100% accurate.
- **No stale overrides**: Older facility comment logs can no longer overwrite updated ERPNext classification fields and hide valid dental clinics.
- **All Production Dental features preserved**: Dynamic `HCP Practice` options, all 5 promotional communication checkboxes, Dental Privacy Consent, Step 1 Consent Photo uploads & previews, Step 2 PRC Number, Local Save as Draft, Step 3 Survey Questionnaire, PSGC locations, HCP Account workplaces, Institution duplicate protection, and Existing HCP `Processed` state remain 100% intact with zero Production server changes.

---

## Technical Details
- Promoted `staging-dental` (`d41a811`, `v.1.2.0-beta.28`, tag `dental-v1.2.0-beta.28`) containing `feature/dental-institution-filter` (`116361b`).
- Strictly preserved `AppConfig.defaultVariant = AppVariant.dental`, `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), `HcpPracticeResolver`, and all 5 `opt_*` promotional fields (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`).
- Zero Production ERPNext writes performed (`binariesDeferred: true`).
