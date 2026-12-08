# Release Notes — `v.1.2.0-beta.7` (Build 24, `prod-dental`)

**One-Line Summary**: Connected all 5 Optional Promotional Communications checkboxes in the Consent Form directly to their new ERPNext fields for live two-way sync.

## What's New
- **Direct ERPNext Sync for Promotional Consent Checkboxes**: Every checked or unchecked option under Optional Promotional Communications now saves directly to ERPNext (`opt_in_person`, `opt_email`, `opt_telephone`, `opt_sms`, `opt_no_thanks`).
- **Automatic Two-Way Visibility**: Resubmissions and Submission History automatically display the latest saved checkbox selections from ERPNext, including edits made directly in ERPNext Desk.
- **Built-In Opt-Out Protection**: Selecting "I do not wish to receive promotional communications" automatically clears all 4 promotional opt-in boxes so records stay clean and compliant.

## Release Details
- **Branch**: `prod-dental` (`AppVariant.dental`, `Environment.production` -> `https://hris.pmii-marketing.com`)
- **Version**: `v.1.2.0-beta.7` (`1.2.0+24`)
- **Git Tag**: `prod-dental-v1.2.0-beta.7`
- **APK/AAB Build**: Deferred (`binariesDeferred: true` per on-demand policy)
