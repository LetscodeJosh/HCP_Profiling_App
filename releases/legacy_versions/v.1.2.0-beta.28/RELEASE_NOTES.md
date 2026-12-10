# Release Notes — HCP Nexus Dental Staging (`v.1.2.0-beta.28`, Build 58)

- **Branch**: `staging-dental` (`AppVariant.dental`, `Environment.staging` -> `https://staging.pmii-marketing.com`)
- **Tag**: `dental-v1.2.0-beta.28`
- **Version**: `v.1.2.0-beta.28` (`1.2.0+58`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred on-demand (`binariesDeferred: true`)

---

## What's New (Stakeholder Summary)

**One-Line Summary**: Dental Staging's Institution Directory now strictly lists only **Clinic** + **Dental Clinic** facilities and always displays the exact, accurate total count.

- **Strict Dental Clinic filtering**: Only institutions classified as **Institution Type = Clinic** AND **Service Capability = Dental Clinic** appear in the Institution list, cleanly excluding hospitals, general clinics, and unclassified facilities.
- **Guaranteed accurate counts**: Multi-page loading checks ERPNext's live count, recovers cleanly if a page fails mid-load, removes duplicate IDs, and keeps the Directory header and pagination footer counts 100% accurate.
- **No stale overrides**: Older facility comment snapshots can no longer overwrite updated ERPNext classification fields and hide valid dental clinics.
- **All Dental Staging workflows preserved**: Dental Privacy Consent, Step 1 Consent Photo uploads & previews, Step 2 PRC Number, Local Save as Draft, Step 3 Survey Questionnaire, PSGC locations, HCP Account workplaces, Institution duplicate guard, and Existing HCP `Processed` state remain 100% intact.

---

## Technical Details
- Promoted `dev` (`3c9cd09`, `v.1.6.8-alpha`, tag `v1.6.8-alpha.1`) containing `feature/dental-institution-filter` (`116361b`).
- Preserved `AppConfig.defaultVariant = AppVariant.dental` and `AppConfig.defaultEnvironment = Environment.staging` (`https://staging.pmii-marketing.com`).
