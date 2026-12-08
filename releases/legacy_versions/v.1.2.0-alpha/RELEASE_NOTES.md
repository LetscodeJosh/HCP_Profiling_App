# HCP Nexus Release Notes — `v.1.2.0-alpha` (Build 16)

- **Branch**: `dev` (`AppVariant.general`, `Environment.development` -> `https://dev.pmii-marketing.com`)
- **Tag**: `v1.2.0-alpha.1`
- **Release Date**: December 8, 2026
- **Build Artifact**: Binaries deferred (`binariesDeferred: true`)

## What's New (Non-Technical Summary)

**Added Dental-only data filtering for the HCP Nexus Dental App covering Dental HCPs, Dental Clinic institutions, and Dental / `SPEC-00115` specializations, with zero impact on the General HCP App.**

- **Dental HCPs Only**: Automatically loads Dental doctors — including newly imported dentists marked `No Specialty` (`SPEC-00115`) and `NO REGION` — while hiding unrelated non-dental doctors.
- **Dental Clinic Institutions Only**: Restricts institution lists and pickers to `Dental Clinic` facilities.
- **Dental & `SPEC-00115` Specializations Only**: Limits specialty choices to Dental Medicine specialties plus `SPEC-00115` (`No Specialty`) so newly imported dentists can be cleanly profiled.
- **Zero General HCP Impact**: Filtering activates strictly in the Dental App variant (`AppVariant.dental`).

## Verification Gates
- `flutter analyze --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing (including `test/dental_data_filter_test.dart`)
- `.github/scripts/audit_tech_debt.py`: 5/5 Grade A+
