# Release Notes — HCP Nexus Dental `v.1.2.0-beta.15` (Build `38`)

- **Branch**: `staging-dental`
- **Git Tag**: `dental-v1.2.0-beta.15`
- **App Variant / Environment**: Dental (`com.pims.hcpnexus.dental`) — Staging (`https://staging.pmii-marketing.com`)
- **Release Date**: December 9, 2026
- **Binaries**: Deferred (`binariesDeferred: true` — no `.apk` / `.aab` built automatically)

## What's New (Stakeholder Summary)
**Synced the smooth finger-signing fix and easy-to-read Review tab summary into `staging-dental` so Staging UAT matches Production.**
- Locked Step 1 screen scrolling during finger signing on the Dental Consent screen so signatures draw smoothly without dragging the page.
- Replaced raw JSON code in the Submission History Review tab with plain-English **Summary of Changes**, **Survey**, and **Audit Summary** cards.
- Preserved all Staging UAT defaults (`staging.pmii-marketing.com`), Dental filters, Local-First Save as Draft, and Step 3 Survey Questionnaire untouched.
