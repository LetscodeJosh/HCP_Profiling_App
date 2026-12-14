# Release Notes — `v.1.2.0-beta.40` (Build 76 — Dental Staging)

**Branch:** `staging-dental` (`AppVariant.dental`, `Environment.staging` -> `https://staging.pmii-marketing.com`)  
**Git Tag:** `dental-v1.2.0-beta.40`  
**Release Date:** December 14, 2026  

## What's New
**Summary:** Made submitting dental profiles, approving or rejecting submissions, and moving between app pages much faster (targeting 5 seconds or less) while keeping every security, Dental filter, and approval check intact.

- **Instant Page Switching:** Navigating between Dashboard, Submissions, Doctors, HCP Accounts, Institutions, and the Profiling Form now opens immediately from cached data with a subtle top refresh bar instead of long full-screen loading spinners.
- **Faster Profile Submission:** Photos upload in parallel, reference data loads together instead of one by one, and duplicate background saves were eliminated.
- **Faster Approval & Rejection:** Approving or rejecting a submission now shows clear progress text, finishes in far fewer server trips, and updates the list right away without locking the screen.
- **Lighter Submission History:** The Submissions list no longer downloads heavy signature files upfront — full signatures load smoothly when opening an individual record.
- **Reliable & Secure Under Slow Networks:** Enforced strict network timeouts and CSRF security checks so no screen hangs indefinitely.
