# HCP Nexus Dental App Release Notes — `v.1.2.0-beta.4` (Build 17)

- **Branch**: `staging-dental` (`AppVariant.dental`, `Environment.staging` -> `https://staging.pmii-marketing.com`)
- **Tag**: `dental-v1.2.0-beta.4`
- **Release Date**: December 8, 2026
- **Build Artifact**: Binaries deferred (`binariesDeferred: true`)

## What's New (Non-Technical Summary)

**The HCP Nexus Dental App now shows only Dental-related Doctors, Dental Clinics, and Dental Specializations so dental field reps work with a clean, focused list.**

- **Dental HCPs Only**: Automatically filters doctors to Dental HCPs — including newly imported dentists currently tagged as `No Specialty` (`SPEC-00115`) and `NO REGION` — and keeps them visible after profiling.
- **Dental Clinic Institutions Only**: Restricts institution directories and profiling pickers strictly to `Dental Clinic` facilities.
- **Dental & `SPEC-00115` Specializations Only**: Displays only Dental Medicine specializations and `SPEC-00115` (`No Specialty`), hiding unrelated medical specialties.
- **Separate Dental Offline Cache**: Keeps Dental data cleanly isolated offline with zero impact on the General HCP App.

## Verification Gates
- `flutter analyze --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing (including `test/dental_data_filter_test.dart`, `test/dental_privacy_consent_test.dart`, and `test/prc_number_test.dart`)
- `.github/scripts/audit_tech_debt.py`: 5/5 Grade A+
