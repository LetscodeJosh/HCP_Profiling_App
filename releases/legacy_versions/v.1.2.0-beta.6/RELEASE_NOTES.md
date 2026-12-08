# Release Notes — `v.1.2.0-beta.6` (Build 23, `prod-dental`)

**One-Line Summary**: Fixed HCP Profile Submission failures by connecting HCP Practice dynamically to live ERPNext options (including Pending and Not Applicable) instead of hardcoded values.

## What's New
- **Dynamic HCP Practice Options from ERPNext**: The app now loads HCP Practice options directly from ERPNext (`Dispensing`, `Prescribing`, `Both`, `Pending`, `Not Applicable`, and any new options added in ERPNext Form Builder) with automatic offline caching.
- **Fixed HCP Profile Submission Failures**: Removed hardcoded 3-option submission restrictions so dentists tagged with `Not Applicable` or `Pending` open, edit, and submit cleanly without errors.
- **Consistent Dropdowns Everywhere**: Updated HCP Profiling Wizard, HCP Masterlist, HCP Accounts, and Submission History filters to use live ERPNext practice options.
- **No Automatic APK Builds**: Updated repository policy (`AGENTS.md`) so `.apk`/`.aab` files are only built when explicitly requested.

## Release Details
- **Branch**: `prod-dental` (`AppVariant.dental`, `Environment.production` -> `https://hris.pmii-marketing.com`)
- **Version**: `v.1.2.0-beta.6` (`1.2.0+23`)
- **Git Tag**: `prod-dental-v1.2.0-beta.6`
- **APK/AAB Build**: Deferred (`binariesDeferred: true` — no `.apk` built)
