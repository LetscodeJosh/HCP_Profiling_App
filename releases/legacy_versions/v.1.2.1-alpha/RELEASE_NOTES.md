# HCP Nexus Release Notes — `v.1.2.1-alpha` (Build 18)

- **Branch**: `dev` (`Environment.development` -> `https://dev.pmii-marketing.com`)
- **Tag**: `v1.2.1-alpha.1`
- **Release Date**: December 9, 2026
- **Build Artifact**: Binaries deferred (`binariesDeferred: true`)

## What's New (Non-Technical Summary)

**Safely rolled back the Dental data filtering update on `dev` while keeping all PRC Number and core profiling features working smoothly.**

- **Clean rollback**: Unmerged `feature/shared-dental-data-filter` (`2e03c6f`) without rewriting Git history.
- **PRC Number preserved**: All Step 2 PRC Number capture, review, history, and ERPNext sync features remain 100% active.
- **Ready for re-work**: The previous filter commit remains archived under tag `v1.2.0-alpha.1` for reference when fixing the reported issue.

## Verification Gates
- `dart analyze`: 0 errors, 0 warnings
- `flutter test --no-pub`: 100% passing
- `.github/scripts/audit_tech_debt.py`: 5/5 Grade A+
