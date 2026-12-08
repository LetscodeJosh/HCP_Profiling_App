# Release Notes — `v.1.2.0` GA (Build 22, `prod-dental`)

**One-Line Summary**: Official Production release of the HCP Nexus Dental App featuring Dental Privacy Consent, PRC Number tracking, and modular Dental-only filtering across Institutions, Specializations, and Dentists.

## What's New
- **Live Production Target**: Connected to Production (`https://hris.pmii-marketing.com`) with Dental App scoping active (`AppVariant.dental`).
- **Streamlined Dental Privacy Consent**: Clean Step 1 consent flow with verbatim Betadine URT Dental Privacy Notice and signature/photo capture.
- **PRC Number Support & Optional Middle Name**: Record PRC Number directly beside First, Middle, and Last Name in Step 2 (Middle Name no longer mandatory), and display PRC Number clearly in HCP Account cards whenever available.
- **Dental Clinic Institutions Only**: Institution lists focus strictly on Dental Clinics, with an Institution Type dropdown in the Institution Directory.
- **Dental Medicine Specializations Only**: Specializations focus strictly on Dental Medicine groups and restore parent dental specialties (such as General Dentistry and Orthodontics).
- **Dentist Masterlist Filtering**: Dynamically loads Dental Medicine dentists plus newly imported unprofiled dentists, adds a Specialty filter dropdown, and makes newly imported dentists immediately visible to Dental field reps.

## Release Details
- **Branch**: `prod-dental` (`AppVariant.dental`, `Environment.production` -> `https://hris.pmii-marketing.com`)
- **Version**: `v.1.2.0` (`1.2.0+22`)
- **Git Tag**: `dental-v1.2.0`
- **APK/AAB Build**: Deferred (`binariesDeferred: true` — no `.apk` built per request)
