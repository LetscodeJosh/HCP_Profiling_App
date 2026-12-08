# Release Notes — `v.1.2.0-beta.6` (Build 21, `staging-dental`)

**One-Line Summary**: Activated all three modular Dental filters—Dental Clinic institutions, Dental Medicine specializations, and Dental Medicine dentists—across the HCP Nexus Dental App.

## What's New
- **Dental Clinic Institutions Only**: Institution listings automatically show Dental Clinics, with an Institution Type filter in the directory.
- **Dental Medicine Specializations Only**: Specialization lists now focus strictly on Dental Medicine groups and restore previously hidden parent dental specialties (such as General Dentistry and Orthodontics).
- **Dentist Masterlist Filtering**: HCP Masterlist now dynamically loads Dental Medicine dentists plus newly imported unprofiled dentists, adds a Specialty drill-down dropdown, and makes newly imported dentists visible to Dental field reps right away.
- **All Prior Beta Refinements Preserved**: Streamlined Step 1 consent, Step 2 PRC Number placement, optional Middle Name, and HCP Account PRC Number display remain untouched.

## Release Details
- **Branch**: `staging-dental` (`AppVariant.dental`, `Environment.staging` -> `https://staging.pmii-marketing.com`)
- **Version**: `v.1.2.0-beta.6` (`1.2.0+21`)
- **Git Tag**: `dental-v1.2.0-beta.6`
- **APK/AAB Build**: Deferred (`binariesDeferred: true` — no `.aab`/`.apk` built per request)
