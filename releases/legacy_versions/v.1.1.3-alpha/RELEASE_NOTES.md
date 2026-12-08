# HCP Nexus App (Dental Track) — Release Notes (`v.1.1.3-alpha` / Build 10)

- **Version:** `v.1.1.3-alpha` (`versionName: 1.1.3`, `versionCode: 10`)
- **Release Date:** December 8, 2026
- **App Track:** Dental HCP (`staging-dental`, release candidate `release/dental/1.1.3-alpha`)
- **Pre-Release Tag:** `dental-v1.1.3-alpha.1`
- **Local APK / AAB Build:** Deferred pending ERPNext Workflow setup (`binariesDeferred: true`)

---

## What's New (Stakeholder & UAT Summary)

**One-Line Summary:** Set up the `v.1.1.3-alpha` Dental pre-release track using the new multi-app release workflow without affecting General HCP or Production.

- **Dedicated Dental Release Pipeline** — Activated the end-to-end Dental release flow from shared development into the dedicated Dental staging branch and pre-release tag.
- **Synchronized Version Tracking** — Updated release metadata and version records cleanly to `v.1.1.3-alpha` (Build 10) ahead of ERPNext workflow completion.
- **Zero Impact on General HCP & Production** — General HCP staging and both Production branches remain completely untouched and protected.

---

## Verification Summary
- Static Analysis (`flutter analyze --no-fatal-infos`): **0 errors, 0 warnings**
- Automated Tests (`flutter test --no-pub`): **139/139 passed**
- Technical Debt Audit (`.github/scripts/audit_tech_debt.py`): **5/5 Grade A+ (Zero Technical Debt)**
