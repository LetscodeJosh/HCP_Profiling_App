# Release Notes — HCP Nexus Dental `v.1.2.0-beta.11` (Build `32`)

- **Branch**: `prod-dental`
- **Git Tag**: `prod-dental-v1.2.0-beta.11`
- **App Variant / Environment**: Dental (`com.pims.hcpnexus.dental`) — Production (`https://hris.pmii-marketing.com`)
- **Release Date**: December 9, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — no `.apk` / `.aab` built automatically)

## What's New (Stakeholder Summary)
**Fixed screen scrolling while signing with a finger so doctors can sign smoothly without dragging the page.**
- Locked Step 1 page scrolling while actively signing inside the signature box.
- Removed stroke cutoff and touch-slop delay for smooth, continuous finger signatures.
- Ignored accidental secondary palm touches while signing and restored normal page scrolling immediately upon lifting your finger.
- Kept all existing Dental Privacy Consent, 5 promotional opt-in checkboxes, dynamic HCP Practice options, and Local-First Save as Draft features untouched.
