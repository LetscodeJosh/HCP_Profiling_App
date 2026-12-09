# Release Notes — `v.1.4.1-alpha` (Build 27)

**Branch:** `dev` (`Environment.development` → `https://dev.pmii-marketing.com`)
**Tag:** `v1.4.1-alpha.1`
**Date:** December 9, 2026
**Binaries:** Deferred (`binariesDeferred: true` — on-demand binary build policy)

## What's New (Stakeholder Summary)
Safely rolled back the Draft submission and signature pad update (`feature/shared-submission-draft`) from `dev` while keeping all existing HCP profiling workflows and the three modular Dental filters (`v.1.3.0-alpha`) 100% intact.

- **Clean Unmerge:** Reverted `feature/shared-submission-draft` cleanly via forward revert without rewriting Git history.
- **Preserved Feature Branch:** Kept `feature/shared-submission-draft` intact separately for future review or re-integration.
- **Stable Baseline Restored:** All three modular Dental filters (Institution, Specialization, HCP) and General HCP workflows remain fully active and verified.
