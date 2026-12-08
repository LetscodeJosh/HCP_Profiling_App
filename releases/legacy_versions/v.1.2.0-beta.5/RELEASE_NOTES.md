# HCP Nexus Dental App Release Notes — `v.1.2.0-beta.5` (Build 19)

- **Branch**: `staging-dental` (`AppVariant.dental`, `Environment.staging` -> `https://staging.pmii-marketing.com`)
- **Tag**: `dental-v1.2.0-beta.5`
- **Release Date**: December 9, 2026
- **Build Artifact**: Binaries deferred (`binariesDeferred: true`)

## What's New (Non-Technical Summary)

**Safely rolled back the Dental data filtering update while keeping the streamlined Dental consent form, Step 2 PRC Number, optional Middle Name, and HCP Account PRC display intact.**

- **Clean rollback of Dental data filter**: Temporarily removed `feature/shared-dental-data-filter` (`v.1.2.0-beta.4`) pending bug resolution, with zero Git history rewrite.
- **All `v.1.2.0-beta.3` updates preserved**: Streamlined Step 1 Dental Consent, Step 2 PRC Number beside First/Middle/Last Name, optional Middle Name (no `*`), and PRC Number display in HCP Account all remain active.
- **TestFlight-ready build bump**: Incremented to Build `19` (`1.2.0+19`) so TestFlight accepts the rollback cleanly without version conflicts.

## Verification Gates
- `dart analyze`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing
- `.github/scripts/audit_tech_debt.py`: 5/5 Grade A+
