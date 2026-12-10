# Release Notes — HCP Nexus `v.1.6.5-alpha` (Build `48`)

- **Branch**: `dev`
- **Git Tag**: `v1.6.5-alpha.1`
- **App Variant / Environment**: General (`com.pims.hcpnexus`) — Development (`https://dev.pmii-marketing.com`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — no `.apk` / `.aab` built automatically)

## What's New (Stakeholder Summary)
**Fixed Propose New Institution so existing facilities are always detected and prevented from being submitted again—regardless of capitalization or institution type—and auto-locked Dental proposals to Clinic / Dental Clinic.**
- Checked live ERPNext institutions across all types and statuses (Approved, Pending Approval, Draft) using case-insensitive matching so lowercase or mixed-case variations cannot create duplicates.
- Displayed detected existing institutions immediately in the suggestions dropdown so MedReps can select them with one tap instead of re-proposing.
- Automatically set and locked `Institution Type` to **Clinic** and `Service Capability` to **Dental Clinic** in the Dental App, leaving only **Ownership** editable (General HCP remains fully editable).
- Fixed visual overflow and scrollbar layout issues in the Propose New Institution suggestions dropdown.
