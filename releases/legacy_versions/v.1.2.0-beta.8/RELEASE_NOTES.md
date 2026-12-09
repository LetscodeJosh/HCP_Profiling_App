# Release Notes — `v.1.2.0-beta.8` (Build 28)

**Product:** HCP Nexus Dental App (`AppVariant.dental`)
**Branch:** `staging-dental` (`Environment.staging` → `https://staging.pmii-marketing.com`)
**Tag:** `dental-v1.2.0-beta.8`
**Date:** December 9, 2026
**Binaries:** Deferred (`binariesDeferred: true` — on-demand binary build policy)

## What's New (Stakeholder Summary)
Safely rolled back the Draft submission and signature pad update (`feature/shared-submission-draft`) from `staging-dental` back to the verified `v.1.2.0-beta.6` baseline while keeping all Dental filters, Privacy Consent, and PRC Number updates 100% intact.

- **Clean Unmerge:** Reverted `feature/shared-submission-draft` cleanly via forward revert without rewriting Git history.
- **Preserved Feature Branch:** Kept `feature/shared-submission-draft` intact separately for future review or re-integration.
- **Stable Dental Baseline Restored:** All three modular Dental filters (Dental Clinic Institutions, Dental Medicine Specializations, Dynamic Dental HCPs), Dental Privacy Consent, and Step 2 PRC Number remain active on Staging.
