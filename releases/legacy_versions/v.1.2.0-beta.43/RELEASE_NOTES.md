# Release Notes — v.1.2.0-beta.43 (Build 80)

**Branch:** `prod-dental` (`AppVariant.dental`, `Environment.production` -> `https://hris.pmii-marketing.com`)  
**Release Date:** December 15, 2026  
**Tag:** `prod-dental-v1.2.0-beta.43`  
**Binaries:** Deferred (`binariesDeferred: true`)

---

## What's New

Enforced clean, complete Dental Clinic names with automatic spacing and capitalization, blocked ALL-CAPS and location-only submissions, strengthened duplicate detection, replaced raw `INST-XXXXXXX` codes in dropdowns with real clinic names, and removed the redundant top-right Save button.

- **Complete Dental Clinic naming required**: New dental clinics must include "Dental Clinic" along with a real clinic or doctor name, with a 1-tap fix button when incomplete.
- **Auto-spacing & Title Case (no ALL CAPS)**: Automatically adds missing spaces and capitalizes word initials while blocking ALL-CAPS names like `JOSH DENTAL CLINIC` and offering an instant Title Case fix.
- **No location-only clinic names**: Blocks submissions that only enter a city, province, or region (such as `Parañaque` or `Binangonan, Rizal`) so SFE never has to guess the clinic name.
- **Smarter duplicate prevention**: Detects existing clinics even when suffixes or location prefixes differ (such as `Maravilla Dental` vs `Maravilla Dental Clinic`).
- **Readable institution dropdowns**: Displays full human-readable facility names instead of raw `INST-XXXXXXX` codes across all workplace pickers.
- **Cleaner profiling screen**: Removed the duplicate Save button in the top-right header while keeping the accessible bottom Save button on every step.
