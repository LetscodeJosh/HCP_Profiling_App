# Release Notes — HCP Nexus (`v.1.6.8-alpha`, Build 57)

- **Branch**: `dev` (Shared Development — `AppVariant.general`, `Environment.development` -> `https://dev.pmii-marketing.com`)
- **Tag**: `v1.6.8-alpha.1`
- **Version**: `v.1.6.8-alpha` (`1.6.8+57`)
- **Release Date**: December 10, 2026
- **Binaries**: Deferred on-demand (`binariesDeferred: true`)

---

## What's New (Stakeholder Summary)

**One-Line Summary**: The Dental Institution list now filters strictly to **Clinic** + **Dental Clinic** facilities and always displays the exact, accurate total count.

- **Strict Dental Clinic filtering**: Only institutions classified as **Institution Type = Clinic** AND **Service Capability = Dental Clinic** appear in the Dental Institution list, excluding hospitals, general clinics, and unclassified facilities.
- **Guaranteed accurate counts**: Multi-page loading now checks ERPNext's live total count, recovers cleanly if a page fails mid-load, deduplicates IDs, and refreshes the Directory header and footer counts immediately.
- **No stale overrides**: Older facility comment logs can no longer overwrite updated ERPNext classification fields and hide valid dental clinics.
- **Clear filter indicators**: The Institution Directory now displays both **Type** and **Capability** filters (locked to `Clinic` + `Dental Clinic` in the Dental app; fully open in the General HCP app).

---

## Technical Details
- Merged `feature/dental-institution-filter` (`116361b`):
  - `lib/services/institution_filter.dart`: Strict `Clinic` + `Dental Clinic` matching, `deduplicateById`, and canonical ERPNext server filter definitions.
  - `lib/services/api_service.dart`: Dual server filter queries, `frappe.client.get_count`-guided pagination, mid-page truncation guard, `service_capability` in all fallback tiers including `reportview.get`, `PIMS_META` live-field protection, v2 Dental cache isolation, and `institutionsRevision`.
  - `lib/screens/institution_directory_screen.dart`: Dual `Type` + `Capability` filters, live revision-aware indexing, exact count badge key, and classification rows in the details modal.
  - `test/institution_filter_test.dart`: 9 automated unit & widget tests.
