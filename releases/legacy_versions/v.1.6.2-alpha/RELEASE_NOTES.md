# Release Notes — HCP Nexus `v.1.6.2-alpha` (Build `39`)

- **Branch**: `dev`
- **Git Tag**: `v1.6.2-alpha.1`
- **App Variant / Environment**: General (`com.pims.hcpnexus`) — Development (`https://dev.pmii-marketing.com`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — no `.apk` / `.aab` built automatically)

## What's New (Stakeholder Summary)
**Fixed first-time login after app updates so the app automatically shows the user's real ERPNext Employee Branch (such as `iNova-Dental`) instead of defaulting to `COREnergy`.**
- Removed the hardcoded `COREnergy` fallback on sign-in and logout.
- Mapped `Account/Program` directly to the logged-in user's ERPNext `Employee.branch` field (e.g., `iNova-Dental`) across Dashboard, Masterlist, HCP Account, Profiling Wizard, and Submission History.
- Overrode any stale `COREnergy` value saved by earlier app versions during offline/vault sign-in after updating.
- Ensured Step 3 Survey Questionnaire displays `iNova-Dental` cleanly and auto-matches INova survey templates.
