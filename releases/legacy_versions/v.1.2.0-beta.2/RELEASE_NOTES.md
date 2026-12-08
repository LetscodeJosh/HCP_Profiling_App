# HCP Nexus Dental App — Release Notes (`v.1.2.0-beta.2` / Build 13)

- **Version:** `v.1.2.0-beta.2` (`versionName: 1.2.0`, `versionCode: 13`)
- **Release Date:** December 8, 2026
- **App Variant:** HCP Nexus Dental App (`AppVariant.dental`)
- **Branch / Environment:** `staging-dental` (`https://staging.pmii-marketing.com`)
- **Reusable Release Tag:** `dental-v1.2.0-beta.2`
- **Local APK / AAB:** Deferred (`binariesDeferred: true`)

---

## What's New (Stakeholder & UAT Summary)

**One-Line Summary:** Released **`v.1.2.0-beta.2` (Build 13)** on `staging-dental` with the Betadine URT Dental Consent Form active and added an immutable GitHub tag (`dental-v1.2.0-beta.2`) under the new always-tag release rule.

- **Dental Staging Beta 2 Ready for Testing** — Bumped `staging-dental` cleanly to `v.1.2.0-beta.2` (Build 13) with the full local Betadine URT Dental Privacy Notice and Consent Form active in Step 1.
- **Reusable Release Tag Created (`dental-v1.2.0-beta.2`)** — Published a permanent GitHub release tag so this exact version can be re-downloaded, reused, or rolled back to at any time.
- **Always-Tag Release Rule Added to `AGENTS.md`** — Standardized tagging on every release so every future General and Dental version stays safely retrievable.

---

## Verification Summary
- Static Analysis (`flutter analyze --no-fatal-infos`): **0 errors, 0 warnings**
- Automated Tests (`flutter test --no-pub`): **Passing** (Dental Privacy Consent & AppConfig suites verified)
- Technical Debt Audit (`.github/scripts/audit_tech_debt.py`): **5/5 Grade A+ (Zero Technical Debt)**
