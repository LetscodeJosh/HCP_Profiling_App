# HCP Profiling App — Release Notes (`v.1.6.6-alpha`)

- **Branch**: `dev` (Shared Development — `AppVariant.general`, `Environment.development` -> `https://dev.pmii-marketing.com`)
- **Version**: `v.1.6.6-alpha` (`1.6.6+51`, Build `51`)
- **Git Tag**: `v1.6.6-alpha.1`
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — on-demand build policy)

## What's New (Plain-English Summary)
> **Step 1 consent photos now save reliably to ERPNext HCP Profile Submission (both on direct submit and after Save Locally as Draft) and can be viewed full-screen directly inside the app.**

- **Consent photos no longer disappear on submission**: Fixed a server upload rejection so photos taken or chosen in Step 1 are permanently saved and attached to each `HCP Profile Submission` record.
- **Draft-to-Submit photo preservation**: Saving a profiling form locally as a Draft and submitting it later now reliably carries over and uploads the attached consent photo.
- **Direct full-screen photo viewing in the app**: MedReps and Managers can now tap the consent photo in Review or Submission History to open and zoom in on the full image directly inside the app (even while queued offline).
- **No silent photo loss**: If a weak connection prevents the photo from uploading while online, the app alerts the user instead of submitting the form without its consent photo.
