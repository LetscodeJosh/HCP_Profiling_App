# HCP Nexus Dental App — Release Notes (`v.1.2.1-alpha` / Build 12)

- **Version:** `v.1.2.1-alpha` (`versionName: 1.2.1`, `versionCode: 12`)
- **Release Date:** December 8, 2026
- **App Variant:** HCP Nexus Dental App (`AppVariant.dental`)
- **Branch / Environment:** `staging-dental` (`https://staging.pmii-marketing.com`, promoted from `dev-dental`)
- **Pre-Release Tag:** `dental-v1.2.1-alpha.1`
- **Local APK / AAB:** Deferred (`binariesDeferred: true`)

---

## What's New (Stakeholder & UAT Summary)

**One-Line Summary:** Promoted the official Betadine URT Dental Privacy Notice and Consent Form (Step 1) to `staging-dental` (`v.1.2.1-alpha` / Build 12) for UAT & TestFlight review.

- **Dedicated Dental Consent Form Live in Staging** — Displays the full local iNova / Pharmline Medforce Betadine URT Dental Privacy Notice and Consent (Sections 1–5 and DPO contact details) in Step 1 exclusively for the HCP Nexus Dental App.
- **Interactive Consent, Promotional Preferences & Dentist Details** — Includes `Yes` / `No` consent gating, mutually exclusive Optional Promotional Communications checkboxes (`In-person`, `Email`, `Telephone/mobile`, `SMS`, or opt-out), and signatory inputs (`HCP Name`, `PRC Number`, `Specialty`, `Clinic/Practice`, `Date`) alongside Signature and Photo capture.
- **Zero Impact on General HCP & Production** — `staging-general`, `prod-general`, and `prod-dental` remain completely untouched.

---

## Verification Summary
- Static Analysis (`flutter analyze --no-fatal-infos`): **0 errors, 0 warnings**
- Automated Tests (`flutter test --no-pub`): **143/143 passed**
- Technical Debt Audit (`.github/scripts/audit_tech_debt.py`): **5/5 Grade A+ (Zero Technical Debt)**
