# Release Notes — HCP Nexus Dental `v.1.2.0-beta.20` (Build `46`)

- **Branch**: `staging-dental`
- **Git Tag**: `dental-v1.2.0-beta.20`
- **App Variant / Environment**: Dental (`com.pims.hcpnexus.dental`) — Staging (`https://staging.pmii-marketing.com`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — no `.apk` / `.aab` built automatically)

## What's New (Stakeholder Summary)
**Fixed the HCP Account dashboard Institution column on Dental Staging so it always displays each doctor's real submitted workplace instead of defaulting to `Manila Doctors Hospital`.**
- Removed the hardcoded `Manila Doctors Hospital` fallback across the HCP Account list, detail view, and account sync logic.
- Connected the HCP Account dashboard directly to each account's real workplace table and latest HCP Profile Submission workplace.
- Resolved institution names accurately even when an institution is outside the Dental Clinic filter or stored under ERPNext's `institution_name` field.
- Displays a clean `Not specified` label only when a doctor genuinely has no recorded workplace yet.
