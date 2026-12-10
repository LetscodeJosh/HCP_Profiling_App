# Release Notes — HCP Nexus Dental `v.1.2.0-beta.23` (Build `50`)

- **Branch**: `prod-dental`
- **Git Tag**: `prod-dental-v1.2.0-beta.23`
- **App Variant / Environment**: Dental (`com.pims.hcpnexus.dental`) — Production (`https://hris.pmii-marketing.com`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — no `.apk` / `.aab` built automatically)

## What's New (Stakeholder Summary)
**Fixed Propose New Institution in Production so existing facilities are always detected and prevented from duplicate submission—regardless of capitalization or institution type—and auto-locked Step 1 to Clinic / Dental Clinic.**
- Checked live ERPNext institutions across all types and statuses (Approved, Pending Approval, Draft) using case-insensitive matching so lowercase or mixed-case variations cannot create duplicates.
- Surfaced existing matches right in the suggestions dropdown so MedReps can select them directly instead of submitting a duplicate.
- Automatically set and locked `Institution Type` to **Clinic** and `Service Capability` to **Dental Clinic** in the Dental App, keeping only **Ownership** editable.
- Fixed dropdown and button layout overflows in Propose New Institution while keeping all existing Production workflows untouched.
