# HCP Nexus Dental App Release Notes — `v.1.2.0-beta.3` (Build 15)

- **Branch**: `staging-dental` (`AppVariant.dental`, `Environment.staging` -> `https://staging.pmii-marketing.com`)
- **Tag**: `dental-v1.2.0-beta.3`
- **Release Date**: December 8, 2026
- **Build Artifact**: Binaries deferred (`binariesDeferred: true`)

## What's New (Non-Technical Summary)

**Cleaner Dental consent flow, PRC Number right beside the doctor's name, optional Middle Name, and PRC Numbers shown directly on HCP Accounts.**

- **Cleaner Step 1 Consent Form**: Removed the extra app-label header banner and duplicate Dentist/Consent Details fields so doctors can review and sign faster without re-entering details.
- **PRC Number beside doctor's name**: Moved the PRC Number input directly next to First, Middle, and Last Name in Step 2 Basic Info, synced automatically with ERPNext.
- **Optional Middle Name**: Removed the required red asterisk (`*`) on Middle Name so doctors without a middle name can be profiled smoothly.
- **PRC Number shown on HCP Accounts**: Displays the doctor's PRC Number instead of the internal HCP ID across HCP Account listings and details whenever a PRC Number is on file (and safely falls back to the HCP ID when not yet recorded).

## Verification Gates
- `flutter analyze --no-fatal-infos`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing (including `test/dental_privacy_consent_test.dart` and `test/prc_number_test.dart`)
- `.github/scripts/audit_tech_debt.py`: 5/5 Grade A+
