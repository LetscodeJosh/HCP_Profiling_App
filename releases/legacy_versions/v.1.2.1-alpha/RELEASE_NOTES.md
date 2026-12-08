# HCP Nexus Dental App — Release Notes (`v.1.2.1-alpha` / Build 12)

- **Version:** `v.1.2.1-alpha` (`versionName: 1.2.1`, `versionCode: 12`)
- **Release Date:** December 8, 2026
- **App Variant:** HCP Nexus Dental App (`AppVariant.dental`)
- **Branch / Environment:** `dev-dental` (`https://dev.pmii-marketing.com`)
- **Local APK / AAB:** Deferred for dev testing (`binariesDeferred: true`)

---

## What's New (Stakeholder & UAT Summary)

**One-Line Summary:** Added the official Betadine URT Dental Privacy Notice and Consent Form locally in Step 1 exclusively for the HCP Nexus Dental App on `dev-dental`.

- **Dedicated Dental Consent Form in Step 1** — Replaced the generic notice (for the Dental App only) with the full local iNova / Pharmline Medforce Betadine URT Dental Privacy Notice and Consent (Sections 1–5 and DPO contact details).
- **Interactive Consent & Promotional Preferences** — Added clear Yes/No consent checkboxes, optional promotional channel selections (In-person, Email, Telephone/mobile, SMS, or opt-out), and dentist details (HCP Name, PRC Number, Specialty, Clinic/Practice, Date) alongside Signature/Photo proof.
- **Zero Impact on General HCP App** — General HCP continues showing its existing consent form untouched; staged on `dev-dental` first for testing before promoting to `staging-dental` and `prod-dental`.

---

## Verification Summary
- Static Analysis (`flutter analyze --no-fatal-infos`): **0 errors, 0 warnings**
- Automated Tests (`flutter test --no-pub`): **143/143 passed** (including 4 new Dental Privacy Consent unit & widget tests)
- Technical Debt Audit (`.github/scripts/audit_tech_debt.py`): **5/5 Grade A+ (Zero Technical Debt)**
