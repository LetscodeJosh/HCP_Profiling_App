# HCP Nexus App (Dental Production Beta) — Release Notes (`v.1.2.0-beta.1` / Build 11)

- **Version:** `v.1.2.0-beta.1` (`versionName: 1.2.0`, `versionCode: 11`)
- **Release Date:** December 8, 2026
- **Branch:** `prod-dental` (promoted from `staging-dental`)
- **Release Tag:** `dental-v1.2.0-beta.1`
- **Target API Server:** Production (`https://hris.pmii-marketing.com`)
- **Local Android APK / AAB:** Deferred per request (`binariesDeferred: true`)

---

## What's New (Stakeholder & UAT Summary)

**One-Line Summary:** Promoted the Dental track from staging to `prod-dental` as `v.1.2.0-beta.1` (Build 11) connected directly to the Production server (`https://hris.pmii-marketing.com`), without generating local APK/AAB files.

- **Promoted to Production Dental Branch** — Merged all verified Dental staging changes into `prod-dental` cleanly with General HCP untouched.
- **Production API Active Everywhere** — Pointed all app API calls to `https://hris.pmii-marketing.com` with automatic cleanup of older staging caches on startup.
- **Version Bumped to `v.1.2.0-beta.1` (Build 11)** — Updated all release metadata, version tracking files, and GitHub release tag (`dental-v1.2.0-beta.1`) with local `.apk`/`.aab` build deferred as requested.

---

## Verification Summary
- Static Analysis (`flutter analyze --no-fatal-infos`): **0 errors, 0 warnings**
- Automated Tests (`flutter test --no-pub`): **Passing** (including `AppConfig` environment resolution)
- Technical Debt Audit (`.github/scripts/audit_tech_debt.py`): **5/5 Grade A+ (Zero Technical Debt)**
