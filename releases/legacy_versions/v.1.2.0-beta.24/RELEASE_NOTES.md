# HCP Nexus Dental App — Staging Release Notes (`v.1.2.0-beta.24`)

- **Branch**: `staging-dental` (`AppVariant.dental`, `Environment.staging` -> `https://staging.pmii-marketing.com`)
- **Version**: `v.1.2.0-beta.24` (`1.2.0+52`, Build `52`)
- **Git Tag**: `dental-v1.2.0-beta.24`
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — on-demand build policy)

## What's New (Plain-English Summary)
> **Step 1 consent photos now save reliably to ERPNext HCP Profile Submission (both on direct submit and after Save Locally as Draft) and can be viewed full-screen directly inside the Dental App.**

- **Consent photos no longer disappear on submission**: Fixed a server upload rejection so photos taken or uploaded in Step 1 permanently save and attach to every `HCP Profile Submission`.
- **Draft-to-Submit photo preservation**: Saving a profile locally as a Draft and submitting it later now reliably preserves and uploads the captured consent photo.
- **Direct full-screen photo viewing in the app**: MedReps and Managers can tap the consent photo in Review or Submission History to view and zoom in directly inside the app (even while queued offline).
- **No silent photo loss**: If a connection issue prevents the photo from uploading while online, the app alerts the user instead of submitting without the photo.
