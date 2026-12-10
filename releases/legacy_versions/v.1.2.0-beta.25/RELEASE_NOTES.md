# HCP Nexus Dental App — Production Release Notes (`v.1.2.0-beta.25`)

- **Branch**: `prod-dental` (`AppVariant.dental`, `Environment.production` -> `https://hris.pmii-marketing.com`)
- **Version**: `v.1.2.0-beta.25` (`1.2.0+53`, Build `53`)
- **Git Tag**: `prod-dental-v1.2.0-beta.25`
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — on-demand build policy)

## What's New (Plain-English Summary)
> **Step 1 consent photos now save reliably to ERPNext HCP Profile Submission (both on direct submit and after Save Locally as Draft) and can be viewed full-screen directly inside the app.**

- **Consent photos no longer disappear on submission**: Fixed a server upload rejection so photos taken or uploaded in Step 1 permanently save and attach to every `HCP Profile Submission` record on ERPNext.
- **Draft-to-Submit photo preservation**: Saving a profiling form locally as a Draft and submitting it later now reliably preserves and uploads the captured consent photo.
- **Direct full-screen photo viewing in the app**: MedReps and Managers can tap the consent photo in Review or Submission History to open and zoom in on the full image directly inside the app (even while queued offline).
- **No silent photo loss**: If a connection issue prevents the photo from uploading while online, the app alerts the user instead of submitting without the consent photo.
