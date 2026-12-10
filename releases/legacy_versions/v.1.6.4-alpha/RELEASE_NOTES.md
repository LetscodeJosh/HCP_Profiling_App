# Release Notes — HCP Nexus `v.1.6.4-alpha` (Build `45`)

- **Branch**: `dev`
- **Git Tag**: `v1.6.4-alpha.1`
- **App Variant / Environment**: General (`com.pims.hcpnexus`) — Development (`https://dev.pmii-marketing.com`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — no `.apk` / `.aab` built automatically)

## What's New (Stakeholder Summary)
**Fixed the HCP Account dashboard Institution column so it always shows each doctor's real submitted workplace instead of defaulting to `Manila Doctors Hospital`.**
- Removed the hardcoded `Manila Doctors Hospital` fallback across the HCP Account list, detail view, and account sync logic.
- Connected the HCP Account dashboard directly to each account's real workplace table and latest HCP Profile Submission workplace.
- Resolved institution names accurately even when an institution is outside the Dental Clinic filter or stored under ERPNext's `institution_name` field.
- Displays a clean `Not specified` label only when a doctor genuinely has no recorded workplace yet.
