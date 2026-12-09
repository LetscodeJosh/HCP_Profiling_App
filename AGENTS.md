# Critical Project Rules & Workflow Constraints

## 📋 Core App Workflow & Architecture Standard

### 1. The Two-Tier Masterlist Architecture
* **`HCP` DocType**: Universal masterlist of all doctors present across every program.
* **`HCP Account` DocType**: Masterlist **per program** (e.g., Abbott Diabetes Care, Bayer, COREnergy) where doctor affiliations repeat across different programs with program-specific preferred items (workplace, specialization, contacts).

### 2. Application Workflow Rules (Strictly Aligned with ERPNext HCP Profile Submission WF)
1. **Existing Doctor (`Existing HCP`)**:
   * **Action**: `Submit for Processing` $\rightarrow$ State: **`Processed`** (Rows 1 & 2: `doc.profile_action=="Existing HCP"`).
   * **Requires NO Managerial Approval**.
   * Merges automatically upon submission directly into the `HCP` record and syncs `HCP Account` with the **preferred** features active.
2. **New Doctor (`+ Add New Doctor` / `New HCP`)**:
   * **Action**: `Submit for Approval` $\rightarrow$ State: **`Pending Approval`** (Rows 3, 4, 5: `doc.profile_action=="New HCP"`).
   * **Requires Managerial Approval** (`Sales Manager` or `System Manager`).
   * Manager clicks **`Approve`** $\rightarrow$ State: **`Approved`** (Rows 6 & 7: `doc.profile_action=="New HCP"`).
   * Committed to the masterlist only after approval.

### 3. ERPNext Workflow Rule
* Do **NOT** modify or change the set `condition` expressions (`doc.profile_action=="Existing HCP"` / `doc.profile_action=="New HCP"`) in `HCP Profile Submission WF` on the ERPNext server. The app matches this server-side workflow 1:1.

## 🧹 Mandatory Repository Cleanliness & Organization Standard
1. **Zero Clutter in Repository Root**:
   * The repository root must strictly contain ONLY core project configuration files: `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml`, `README.md`, `CHANGELOG.md`, `VERSION`, `AGENTS.md`, `.gitignore`, `.metadata`.
2. **Dedicated Directories**:
   * **Documentation**: All guides, architecture specs, and markdown documents belong in `docs/`.
   * **Binaries & Releases**: All APKs, IPAs, and release builds belong in `releases/`.
   * **Scratch & Test Scripts**: All temporary scripts, Python test tools, and data inspections belong in `scratch/`.
   * **Never place PDFs, IPAs, APKs, extra markdown guides, or scripts in the root directory**.
3. **Autonomous Proactive Maintenance**:
   * Clean up and preserve repository root hygiene automatically in all tasks without waiting for user prompts.

## 🔢 Mandatory Semantic Versioning & Release Tracking Standard
1. **Semantic Versioning Structure (`MAJOR.MINOR.PATCH`)**:
   * **`MAJOR` (`X.0.0`)**: Incremented for breaking changes or fundamental system upgrades.
   * **`MINOR` (`0.Y.0`)**: Incremented for new features, modules, and workflows (e.g., Add New Institution & Approval Workflow).
   * **`PATCH` (`0.0.Z`)**: Incremented (+1) for every bug fix, UI correction, or data adjustment.
2. **Synchronized Version Files**:
   * Whenever a version change occurs (whether Major, Minor, or Patch), update in lockstep:
     * `VERSION` (e.g. `V.0.2.0`)
     * `pubspec.yaml` (`version: 0.2.0+2`)
     * `lib/constants/app_version.dart` (`version`, `buildNumber`, `releaseDate`, `fullVersion`)
     * `CHANGELOG.md` (documented entries under version header)
     * `releases/legacy_versions/V.X.Y.Z/` (artifacts, `metadata.json`, `RELEASE_NOTES.md`)
3. **Continuous Version Tracking**:
   * Always explicitly note and confirm the current active version in every response so the team and user have real-time visibility.
   * All version releases (e.g., `V.0.1.0` through `V.0.5.2` and beyond) are preserved inside `releases/legacy_versions/`.
4. **On-Demand Binary Generation Policy (No Automatic `.apk` / `.aab` Builds)**:
   * Do **NOT** automatically run `flutter build apk` or `flutter build appbundle` on code changes or version bumps unless the user explicitly requests building binaries.
   * On every version bump, synchronize version files (`VERSION`, `pubspec.yaml`, `lib/constants/app_version.dart`, `CHANGELOG.md`), update `metadata.json` (setting `"binariesDeferred": true` whenever binaries are not built) and `RELEASE_NOTES.md` inside `releases/legacy_versions/<version>/`, and push an annotated Git release tag.
   * When binaries ARE explicitly requested, package outputs cleanly into `releases/` and `releases/legacy_versions/<version>/` and provide clickable links.
5. **Mandatory Non-Technical Short-Phrase Release Summary on Every Version Increment**:
   * Every time a bug fix or UI/UX enhancement increments the version, ALWAYS include a concise, plain-English, non-technical **What's New** summary (short bullet phrases + a 1-line summary phrase accurately aligned with the exact changes made) in both the response and `RELEASE_NOTES.md`, ready to share with UAT and business stakeholders.

## 🛡️ Mandatory 24/7 Production Resilience & Operational Continuity Guarantee

### 1. Operational Invariance (Untouched Code & Long-Term Deployment)
* The HCP Profiling Mobile App and Territory Reconfiguration Web App are mission-critical enterprise systems requiring continuous 24/7 field operation.
* Even if the repository, codebase, or APIs remain untouched for months or years, the apps **must NEVER crash, freeze, or stop executing their complete workflows**.

### 2. Five Pillars of Production Resilience
1. **Cache-Aside & Stale-While-Revalidate Engine**:
   * All ERPNext queries (`HCP`, `HCP Account`, `Medical Institution`, `HCP Profile Submission`, `Territory`, `Specialization`) automatically persist to local disk cache (`frappe_<docType>_list.json`).
   * When ERPNext v15 is temporarily offline, rebooting for backup, or unreachable due to network drops, cached records are served immediately. The UI never throws unhandled exceptions or blank screens.
2. **Autonomous Session & Token Renewal**:
   * Frappe session cookies (`sid`) and CSRF tokens naturally expire. `ApiService` automatically intercepts HTTP `401 Unauthorized` / `403 Forbidden`, auto-renews credentials, and replays the original request without user interruption.
3. **Strict 15-Second Timeouts & Transient Error Retry**:
   * All network operations enforce a strict 15-second timeout with 2-stage exponential backoff. No HTTP call can hang indefinitely in low-connectivity hospital basements or remote clinics.
4. **Offline-First Submission Queue (Zero Data Loss Guarantee)**:
   * Every profile submission and institution proposal writes to local SQLite (`DbHelper`) *before* attempting network dispatch.
   * Background auto-sync timers poll `/api/method/ping` and automatically flush queued submissions to ERPNext as soon as connectivity resumes.
5. **Defensive Schema Sanitization (`DataSanitizer`)**:
   * All JSON payload parsing applies defensive null-coalescing, string trimming, and safe type coercion. Any future ERPNext DocType schema changes (added custom fields, modified nullability, or changed types) will never crash the mobile or web applications.

### 3. Territory Reconfiguration Web Portal Resilience
1. **Client-Side Single-Page Architecture**:
   * Completely self-contained HTML/CSS/Vanilla JavaScript with browser `localStorage` state backup.
   * Territory trees, doctor assignments, and cycle snapshots survive backend disruptions.
2. **Dual Authentication Engine**:
   * Authenticates against live ERPNext (`dev.pmii-marketing.com`) when online.
   * Automatically falls back to authorized local token authentication if ERPNext is unreachable, ensuring SFE Leads are never locked out of critical cycle planning.
3. **Comprehensive Specification & Disaster Recovery**:
   * Full operational specifications and runbooks are permanently documented in `docs/24_7_PRODUCTION_RESILIENCE_AND_FAILOVER_SPECIFICATION.md`.

## 🏛️ Mandatory Zero-Technical-Debt & Perpetual Viability Standard

### 1. The Zero-Warning & Clean Compilation Invariant
* **Zero Compiler Warnings & Zero Errors**: `flutter analyze` must strictly maintain **0 errors and 0 warnings** at all times.
* **Proactive Dead Code Elimination**: Any unreferenced methods, dead state classes, unused local variables, or obsolete imports must be pruned immediately without lingering in the codebase.
* **Asynchronous Context Safety**: Every asynchronous callback interacting with `BuildContext` must guard against unmounted widgets (`if (!mounted) return;`) to eliminate UI thread leaks and disposal crashes.

### 2. Structured Telemetry & Zero Raw `print()` Policy (`AppLogger`)
* **Structured Diagnostic Logging**: Raw `print()` statements in production services and widgets are forbidden. All diagnostic events route through `AppLogger` (`AppLogger.d()`, `AppLogger.i()`, `AppLogger.w()`, `AppLogger.e()`).
* **Automated Sensitive Data Redaction**: Passwords, API tokens, session cookies, and credentials are automatically scrubbed and redacted from log buffers.
* **In-Memory Diagnostic Ring Buffer**: A 500-entry rotating ring buffer records live system health in memory and supports 1-click diagnostic export (`AppLogger.exportLogsAsText()`) for remote field troubleshooting.

### 3. Single Source of Truth & Zero-Drift Asset Mirroring
* **Byte-for-Byte Parity Guarantee**: All four copies of `territory_reconfiguration_portal.html` (`docs/`, `assets/web/`, `installers/Territory_Reconfiguration_App/`, and `releases/legacy_versions/`) must share identical SHA-256 hashes.
* **Automated Packaging Synchronization**: Whenever web portal features or mobile app versions change, `scratch/package_installer_suite.py` and `scratch/audit_tech_debt.py` must run to verify 100% parity across executables, zips, and documentation.

### 4. Self-Healing Schema Evolution
* **Total Schema Decoupling**: Flutter models and web portal parsers never assume rigid ERPNext JSON structures.
* All incoming payloads run through defensive null-coalescing, type casting (`int`/`String`/`double`), and fallback structures via `DataSanitizer`.
* New, modified, or omitted DocType fields on ERPNext v15 will never trigger unhandled exceptions, infinite loops, or blank screens.

### 5. Automated Architectural Audit Tooling
* Run `python scratch/audit_tech_debt.py` to evaluate technical debt across:
  1. Asset Hash Parity
  2. Version Synchronization
  3. Repository Cleanliness
  4. Release Package Integrity
* The system must always achieve **Grade A+ (Zero Technical Debt)** before any release or field deployment.

## 🔐 Mandatory Web App Authentication Invariance & Zero-Regression Login Guarantee
1. **Inviolable Authentication Pipeline**:
   * The complete login and session management architecture (`handlePortalLogin`, `applyAuthenticatedUser`, `checkAuthSession`, `streamlit:render` auth message handler, `sfe_session` token cache, and `verify_erpnext_credentials`) is a sacred production invariant.
   * **NEVER alter, break, or inadvertently rename the authentication lifecycle methods** (`applyAuthenticatedUser`, `showLoginView`, `showLoginError`) when modifying or adding UI features.
2. **Dual-Environment Authentication Viability**:
   * **Streamlit Cloud Environment**: Must always support seamless single-click login, URL token caching (`?sfe_session=...`), and persistent reload recovery without throwing unhandled JavaScript exceptions or triggering infinite reloads.
   * **Local Desktop Environment (`server.py`)**: Must always support direct `/api/login` authentication and persistent session cookies.
3. **Mandatory Automated Auth Regression Check**:
   * Any change touching `territory_reconfiguration_portal.html` or `app.py` must explicitly verify that `applyAuthenticatedUser`, `checkAuthSession`, `handlePortalLogin`, and `streamlit:render` remain completely intact, syntactically correct, and free of undefined references before pushing or publishing builds.

## 🚫 Strict Prohibition on Live ERPNext Password Reset Dispatches
1. **Never Dispatch Password Resets to Live User Credentials**:
   * Automated agents and scripts must **NEVER** programmatically trigger, dispatch, or test password reset API calls (`frappe.core.doctype.user.user.reset_password` or similar endpoints) targeting real employee, user, or administrative credentials on live ERPNext instances.
   * Under no circumstances may automated test scripts, background routines, or scratch tools send password reset emails to active team members or administrators.
2. **Strict Test Isolation & Mocking**:
   * Any validation of password reset functionality must strictly use simulated/mock responses or safe sandbox dummy handles (e.g., `test-mock@example.invalid`).
   * No scratch scripts initiating credential modification or live reset dispatches may be retained or committed to the repository.

## 🚀 Mandatory CI/CD Pipeline Success & Build Integrity Invariant
1. **Perpetual Success Status**:
   * CI/CD pipelines in the repository must ALWAYS maintain a successful status (`SUCCESS`) on every workflow run. No failing or broken runs are permitted, ensuring total project integrity, reliability, and deployment readiness.
2. **Defensive Pipeline Configuration**:
   * All GitHub Actions steps (linting, tests, tech debt audit, Android release APK compilation, and artifact archiving) must be verified and resilient against environment variance.

## 🛑 Inviolable Active Code Protection Standard
1. **Zero-Tampering of Active & Working Functions**:
   * When performing bug fixes or UI refinements, automated agents and developers must NEVER tamper with, alter, or remove active and accessible functions/code that may cause an app to become unreliable or crash during deeply thorough UAT sessions.
   * If something in the working codebase is currently active and functional, it must remain preserved and backward-compatible.
2. **Long-Term Maintainability & Future-Developer Handoff Standard**:
   * Keep the project repository clean, modular, self-documented, production-grade, and reliable so future developers who continue this project can safely understand, build, test, and operate every module without hidden surprises.
3. **Strict Scoped-Change Mandate (Never Tamper With Untargeted Code)**:
   * When implementing any bug fix or enhancement, **ONLY** modify what was explicitly requested. NEVER alter, refactor, or tamper with unrelated working flows, endpoints, schemas, or UI components that could destabilize the system, cause crashes, or render the app unusable during peak hours.
4. **Peak-Hour Reliability Gate**:
   * Every change must pass static analysis (`flutter analyze --no-fatal-infos` with 0 errors and 0 warnings), automated tests (`flutter test --no-pub`), and the technical-debt audit (`.github/scripts/audit_tech_debt.py` Grade A+) before deployment or release.

## 🔀 Mandatory Multi-App Git Flow, Beta Tagging & Rollback Workflow (`dev` -> `release/*` -> `staging-*` -> `prod-*`)
1. **Strict Branch Hierarchy & Naming Standard**:
   * **`dev` (Shared Development) & `dev-dental` (Dental Development)**: `dev` is the shared development branch for General HCP and shared infrastructure (`AppConfig.defaultEnvironment = Environment.development` -> `https://dev.pmii-marketing.com`). `dev-dental` is the dedicated Dental development sandbox (`AppConfig.defaultVariant = AppVariant.dental`, `Environment.development`) so Dental-only work (e.g., Betadine URT Dental Privacy Consent, Dental filtering) can be tested safely before promoting to `staging-dental` -> `prod-dental` without impacting General HCP. All feature branches start from the latest `dev` (`git checkout dev && git pull --ff-only origin dev`) and merge back once verified.
   * **Feature Branches (`feature/*`)**:
     * `feature/general-*` — General HCP-specific features/fixes
     * `feature/dental-*` — Dental HCP-specific features/fixes
     * `feature/shared-*` — Shared architecture, API, sync, or UI improvements
     * Always stage explicit files (`git add <files>`) rather than blind `git add .` so untracked local artifacts are never committed.
   * **Release Candidate Branches (`release/*`)**:
     * `release/general/<X.Y.Z>` — Cut from approved `dev` for General HCP beta testing (e.g., `release/general/1.2.0`).
     * `release/dental/<X.Y.Z>` — Cut from approved `dev` for Dental HCP beta testing (e.g., `release/dental/1.0.0`).
   * **Staging / UAT Branches (`staging-general`, `staging-dental`, and legacy `staging`)**:
     * Receive tested release candidates from `release/<app>/<version>` (or `dev` / `dev-dental`). Must strictly target `AppConfig.defaultEnvironment = Environment.staging` (`https://staging.pmii-marketing.com`) for UAT & TestFlight builds.
   * **Production Branches (`prod-general`, `prod-dental`, and legacy `prod`)**:
     * Promoted **ONLY** after explicit UAT / Developer 2 sign-off on `staging-*`. Must strictly target `AppConfig.defaultEnvironment = Environment.production` (`https://hris.pmii-marketing.com`), strip `-alpha`/`-beta` suffixes on final GA release, build final signed release binaries, and mirror required non-destructive ERPNext Client Scripts (`HCP Profile Submission-Client`) on production ERPNext.
2. **Two Separate Products, One Shared Codebase (Zero Impact on General HCP)**:
   * **General HCP (`AppVariant.general`, `com.pims.hcpnexus`, version track `1.1.2` -> `1.2.0`)**: Universal / all-program product; zero Dental filtering runs so all active General HCP UAT workflows remain 100% untouched.
   * **Dental HCP (`AppVariant.dental`, `com.pims.hcpnexus.dental`, version track `1.2.0+`)**: Dedicated program-scoped product (e.g., INova Dental) filtering `HCP`, `Institution`, and `Specialization` (`specialty_group == "Dental Medicine"` + Dental tags) cleanly via Flutter product flavors/variants without duplicating codebase logic.
3. **Mandatory Release Tagging (Reusable Immutable Checkpoints) & Back-Merge Standard**:
   * **ALWAYS tag EVERY version bump or release promotion** (alpha, beta, staging, or production) with an **annotated Git tag** and push it to GitHub immediately (`git tag -a <tag> -m "<summary>" && git push origin <tag>`).
   * **Standard Tag Naming**:
     * Dental track: `dental-v<X.Y.Z>-alpha.<N>`, `dental-v<X.Y.Z>-beta.<N>` (e.g., `dental-v1.2.0-beta.2`), and final GA `dental-v<X.Y.Z>`.
     * General track: `general-v<X.Y.Z>-alpha.<N>`, `general-v<X.Y.Z>-beta.<N>`, and final GA `general-v<X.Y.Z>` (or legacy `v<X.Y.Z>`).
   * **Why (Always Reusable Anytime)**: Every pushed tag creates an immutable checkpoint in Git & GitHub Releases so the team can **at any time** re-download, inspect, rebuild, cherry-pick, branch a hotfix (`git checkout -b hotfix/<tag> <tag>`), or roll back cleanly to any previous release without guessing commit hashes.
   * Never delete, move, or force-overwrite published release tags. If testers report bugs during beta testing, fix them on the active release/staging branch, increment the sequential beta tag (`-beta.2`, `-beta.3`, etc.) and store build number (`versionCode` / `CFBundleVersion`), and push the new tag.
   * Once promoted to `prod-<app>`, tag the immutable production commit and **back-merge release bugfixes into `dev` / `dev-dental`** (preserving `Environment.development` defaults) so beta bugfixes are never lost in future releases.
4. **Safe Instant Rollback Protocol (Returning to a Previous Stable Release)**:
   * **NEVER force-push or rewrite shared `staging-*` or `prod-*` branch history.**
   * If a newly released build exhibits a regression and must revert to a previous known-good release tag (`<stable-tag>`):
     1. Identify the last stable tag (`git tag -l`).
     2. Either cut an emergency recovery branch directly from that tag (`git checkout -b hotfix/rollback-<stable-tag> <stable-tag>`) OR apply a clean forward revert on `prod-<app>` (`git revert --no-commit <bad-range> && git commit`) preserving the server environment target.
     3. Increment the store build number (`versionCode` / `CFBundleVersion`) and publish the clean rollback build so Play Store / App Store Connect / TestFlight accepts it immediately without version conflicts.
5. **Per-Branch Server Target & Zero-Disruption Continuity Invariant**:
   * Never let a `dev` -> `staging-*` merge overwrite `Environment.staging`, and never let a `staging-*` -> `prod-*` merge overwrite `Environment.production`. Builds may also specify `--dart-define=APP_ENV=dev|staging|prod` via `AppConfig`.
   * Never tamper with or disable active working functionality during any branch merge, flavor setup, or promotion. Every promotion must pass `flutter analyze --no-fatal-infos` (0 errors, 0 warnings) and `flutter test --no-pub` (100% passing).

## 🔒 Strict Production Environment Guard (`https://hris.pmii-marketing.com`) — Explicit Request Only
1. **Production Is Strictly Read-Only by Default**:
   * `https://hris.pmii-marketing.com` is the live **Production** ERPNext/HRIS environment serving thousands of active users and ongoing business operations.
   * Automated agents must **NEVER** execute any write, edit, schema change, DocType/Client Script/Server Script update, data import/deletion, or background mutation on Production unless the user **explicitly requests that exact change in their prompt**.
   * Even if an agent session remains open/active, it must **never** perform unprompted or speculative actions on Production.
2. **Mandatory Pre-Change Impact Audit on Production**:
   * Before executing any user-approved Production change, always run a read-only (`GET`) dependency and impact audit first (`linked_with`, record counts, active scripts/workflows) to guarantee **zero disruption and zero downtime** to existing HRIS and business functionality.
   * Never tamper with unrelated live DocTypes, legacy `Address-*` tables, HRIS/Payroll/Employee modules, or working production workflows.
3. **Environment Isolation (Dev & Staging First)**:
   * All development, experimentation, validation, and testing must take place in **Dev (`https://dev.pmii-marketing.com`)** and **Staging (`https://staging.pmii-marketing.com`)** first, and only move to Production after explicit user approval.



