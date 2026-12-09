# Release Notes — HCP Nexus Dental `v.1.2.0-beta.17` (Build `41`)

- **Branch**: `prod-dental`
- **Git Tag**: `prod-dental-v1.2.0-beta.17`
- **App Variant / Environment**: Dental (`com.pims.hcpnexus.dental`) — Production (`https://hris.pmii-marketing.com`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — no `.apk` / `.aab` built automatically)

## What's New (Stakeholder Summary)
**Fixed first-time login after updating the app so Production automatically displays the user's real ERPNext Employee Branch (`iNova-Dental`) instead of defaulting to `COREnergy`.**
- Removed the hardcoded `COREnergy` fallback on sign-in and logout.
- Mapped `Account/Program` directly from ERPNext `Employee.branch` (`iNova-Dental`) across Dashboard, Masterlist, HCP Account, Profiling Wizard, and Submission History.
- Overrode any stale `COREnergy` value saved locally by earlier app versions upon update.
- Ensured Step 3 Survey Questionnaire displays `iNova-Dental` cleanly and automatically matches INova survey templates, while keeping all existing Production features untouched.
