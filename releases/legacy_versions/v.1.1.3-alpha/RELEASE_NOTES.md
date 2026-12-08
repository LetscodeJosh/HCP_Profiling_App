# HCP Nexus App (Dental Track) — Release Notes (`v.1.1.3-alpha` / Build 10)

- **Version:** `v.1.1.3-alpha` (`versionName: 1.1.3`, `versionCode: 10`)
- **Release Date:** December 8, 2026
- **App Track:** Dental HCP (`prod-dental`, promoted from `staging-dental` / `release/dental/1.1.3-alpha`)
- **Target API Server:** Production (`https://hris.pmii-marketing.com`)
- **Local APK / AAB Build:** Deferred pending ERPNext Workflow setup (`binariesDeferred: true`)

---

## What's New (Stakeholder & UAT Summary)

**One-Line Summary:** Promoted the `v.1.1.3-alpha` Dental track to `prod-dental` targeting the Production API (`https://hris.pmii-marketing.com`) while keeping General HCP and Staging branches isolated.

- **Production API Connection Enabled** — Configured `v.1.1.3-alpha` on `prod-dental` to connect directly to the live Production server (`https://hris.pmii-marketing.com`) with automatic clearing of old staging caches on launch.
- **Synchronized Production Metadata** — Updated `v.1.1.3-alpha` release metadata and notes to reflect the `prod-dental` branch and Production API endpoint.
- **Full Environment Isolation Preserved** — `dev`, `staging-dental`, `staging-general`, and `prod-general` keep their dedicated server targets untouched.

---

## Verification Summary
- Static Analysis (`flutter analyze --no-fatal-infos`): **0 errors, 0 warnings**
- Automated Tests (`flutter test --no-pub`): **139/139 passed** (plus live `AppConfig.serverUrl == https://hris.pmii-marketing.com` check)
- Technical Debt Audit (`.github/scripts/audit_tech_debt.py`): **5/5 Grade A+ (Zero Technical Debt)**
