# Session Progress Log

## PR #87 analyzer API compatibility (2027-01-02)

- CI run 53257033189 passed locked dependency installation, the web build, isolated Firestore rules emulator and dependency security; the analysis lane found two undefined getters in the architecture inventory after the analyzer 14.8.0 upgrade from PR #86.
- Migrated class and enum declaration name extraction to the versioned analyzer `namePart.typeName.lexeme` API; function declarations retain their existing API. Added a regression for generic classes, referenced and unreferenced enums, public functions, and private/main exclusion. The existing boundary rules and import codemod remain unchanged.
- With standalone Dart 3.13.2 (Flutter 3.47.2's SDK version) and all 18 analyzer-closure package archives verified against the repository lockfile, targeted Dart analysis reported no issues, a focused declaration and conditional-export probe passed, and the architecture checker inspected all 78 production Dart libraries with zero violations. Both changed Dart files pass formatting for language version 3.11.
- Full Flutter analysis, tests, coverage, mutation and exact-commit required-quality remain pending hosted CI. Local standalone Dart is not a full Flutter SDK; no merge or deployment performed.

## PR #87 CI lockfile recovery (2027-01-02)

- PR #87 updates emulator tooling `ws` to 8.23.4. Its dependency-security and isolated Firestore emulator lanes passed in run 53256087024. Both Flutter lanes failed at `flutter pub get --enforce-lockfile`, before analysis, tests or web compilation.
- The preceding `share_plus` update (bba987a) changed `test_api` to 0.7.14 and introduced `listen` 1.0.1. Flutter 3.47.2's SDK `flutter_test` pins `test_api` to 0.7.12, as confirmed in its versioned SDK manifest. Restored the exact 0.7.12 lock entry and checksum from a9faf89, and removed the now-unused `listen` entry.
- Merged current main (`bebbba2`), preserving its analyzer and other dependency changes; the main CI run 53256391879 confirmed the same two lockfile drift entries. Resolved the lockfile against the latest main without discarding either branch's changes.
- Static lockfile comparison confirms only these two entries changed; the `share_plus` and `ws` updates are retained. No application, workflow, SDK pin, coverage threshold or deployment change.
- Local Flutter/Dart SDK is unavailable in this MCP workspace. Full exact-revision validation is pending GitHub Actions; wait for `required-quality` before merge. No deployment performed.

## Backend dependency follow-up (2026-12-05)

- Reviewed merged Dependabot PRs #34–#38 and both npm lockfiles. Functions retained cross-spawn 7.0.6; aligned to server's 7.1.2 (GHSA-w3gc-668g-rf8f, GHSA-ghv9-86vm-4v8m, GHSA-m6qr-m48x-3xhh). Also aligned @fastify/busboy 3.2.2 to 3.2.3 for the multipart parser hang fix already applied in #21.
- Only two lockfile entries changed; copied their verified version, resolved URL and integrity from main's server lockfile, preserving dependency ranges and metadata. The previously deferred optional glob/minimatch chain remains unchanged; no alert was dismissed.
- GitHub MCP does not expose the authenticated Dependabot alert endpoint or a local npm/Flutter runner. Static lockfile comparison passed; clean npm installs, backend regression tests, Flutter analysis and full tests are pending PR CI. No deployment performed.

## Security audit fixes (2026-11-17)

- Based `codex/security-audit-fixes` on `origin/main` at `2d6f61b`. Fixed scoped order backfill and malformed-record handling, checkout field integrity, trusted Stripe resend links, public memorial listing, legacy admin revocation, and per-account local drafts. Preserved the four checkout plans, manual reconciliation, and public memorial URLs. The old unscoped draft stays on the device and is no longer loaded.
- Flutter 3.47.2 dependency initialization, analysis, 183 tests, 92.4132% line coverage (3,301 / 3,572), and the production JavaScript build passed. Excluded the SDK-only lockfile refresh. The Firestore Emulator passed all four rules suites. The Chrome widget runner stalled before test execution and was stopped. `git diff --check` passed.
- After review, publish the updated Firestore rules separately in Firebase Console and verify the Pages deployment for the corresponding main commit. Use the updated manual Stripe reconciliation SOP for existing orders.

## WarmMemo security audit (2026-11-16)

- Fetched `origin/main` at `2d6f61b97cb04f1aa18c5b273ea2587574d322dc` and confirmed that the checked-out branch had identical tracked contents before recording this entry. Reviewed Firestore authorization, order and payment integrity, public sharing, browser draft isolation, dependency lockfiles, and CI configuration. The application files are untouched.
- Prioritize the admin order backfill and order validation, then payment-link provenance and payment-state rules. Include public memorial slug access, admin role revocation, and account-scoped draft storage in focused follow-ups. Confirm deployed Firestore rules before drawing production conclusions.
- Online production dependency audits reported six moderate package entries in `server` and six moderate plus one low in `functions`, with zero high or critical entries in either. Common credential patterns yielded no matches in a tracked-source scan. Local Node verification returned 12 passes and five loopback `EACCES` failures. The Flutter startup command stalled before dependency resolution, analysis, or tests. No production data or payment service was exercised.

## PDF shared-glyph correction (2026-11-12)

- Release QA on `aad238a0cffffbd97c1a26a144e802386015754d` reproduced a PDF writer defect: when the full font was selected, `·・龘` could render as one dot followed by two copies of 龘. The new test failed against the original font and passed with the correction.
- The pinned generator now copies outlines and metrics for shared Unicode mappings to separate glyph IDs. Two builds reproduced the full font hash. All 20,745 mappings are retained, the full font is 7,231,072 bytes, and both small subsets are byte-identical.
- Flutter analysis, all five targeted PDF tests, all 178 Flutter tests, and both JavaScript release builds passed. The Chrome smoke generated both files with external requests blocked and fully offline after font loading. Poppler showed both punctuation marks, 龘 and 𠱓, with the memorial QR still present.
- [PR #32](https://github.com/LEO0331/warmmemo/pull/32) passed [hosted CI](https://github.com/LEO0331/warmmemo/actions/runs/43164398922) before the branch incorporated main at `42c49767f355326274187457c266fe41ba81fbd4`. Resolved the progress log conflict by preserving both the PDF and coverage entries.
- Next step: review PR #32, then verify CI, the LCOV artifact, and Pages for the commit that includes the correction.

## CI Coverage and Release Closure (2026-11-12)

- Fetched main at `aad238a0cffffbd97c1a26a144e802386015754d`. PRs #27–#30 are merged. The PDF font and Final Countdown features are complete. Coverage was the sole planned item.
- Flutter 3.47.2 dependency resolution and analysis passed. All 177 Flutter tests passed with coverage. The baseline recorded 3,276 of 3,545 instrumented lines (92.4118%) across 42 of 76 production Dart files.
- Added the Node LCOV checker, CLI regression tests, and a 92% threshold. CI retains the existing security, SEO and analysis steps and uses the single full Flutter coverage run to upload `flutter-lcov`.
- All ten checker tests passed. The real local report passed at 92% and failed at 92.42%. [Hosted CI](https://github.com/LEO0331/warmmemo/actions/runs/43163281410) passed with 3,277 of 3,545 lines (92.44%) and published the [LCOV artifact](https://github.com/LEO0331/warmmemo/actions/runs/43163281410/artifacts/13918359206). Marked the coverage feature complete for review in Draft PR #31.
- All four Patrol cases passed through installed Chrome. Stock Patrol timed out before test discovery. Fresh public deep links passed at 1280 px and 390 px with synthetic inputs. Same-tab hash switching and a separately reproduced PDF glyph substitution are recorded in the [readiness audit](docs/production-readiness-audit-2026-11.md).
- [PR #31](https://github.com/LEO0331/warmmemo/pull/31) merged at `42c49767f355326274187457c266fe41ba81fbd4`. [Main CI](https://github.com/LEO0331/warmmemo/actions/runs/43164696341) passed at 92.44% (3,277/3,545) and published the [LCOV artifact](https://github.com/LEO0331/warmmemo/actions/runs/43164696341/artifacts/13918844345). The corresponding [Pages build and deployment](https://github.com/LEO0331/warmmemo/actions/runs/43164913849) passed.

## Release Readiness: Deployment Concurrency and Patrol CTA (2026-11-12)

- Baseline: `main` at `9135a8ccfc6f5c5f33afb18345b6f4f76a4333e5` (Dependabot PR #29 merged).
- Investigation: `main` CI `43134587303` passed all 177 Flutter tests, but Pages run `43134800090` for PDF merge `0707d0f` was cancelled after a PR CI completion triggered another, ineligible Pages workflow `43134946271`. Workflow-level `group: pages` plus `cancel-in-progress: true` allowed skipped PR workflows to cancel production.
- Proposed fix: only successful push-triggered `main` CI (or manual dispatch) is deploy eligible; route those to `pages-production` and give ineligible workflow runs run-ID-specific concurrency groups. Align deploy Flutter with CI's verified 3.47.2 pin.
- Existing Patrol CTA smoke expected `開始規劃`, but the current landing button reads `開始整理`. Added `LandingStartButton` key and use it in smoke tests to decouple locator from copy.
- Verification: GitHub source review and direct file-diff anchor checks only. No local Flutter, Patrol, GitHub Actions workflow run, Firebase Emulator or Stripe end-to-end tests were executed by GitHub MCP.
- Pending: PR CI, successful post-merge Pages deployment for the intended commit, and full Patrol smoke in a browser-equipped environment. CI coverage gate remains `planned` in `feature_list.json` and is separate from this change.


## Offline Traditional Chinese PDF Fonts (2026-11-12)

- Fetched `origin/main` at `f2c5dfcf8e9d402a44ba010a10660cc560058a5f`. Final Countdown is complete. The offline PDF font and CI coverage features were both still planned.
- Baseline on Flutter 3.47.2: `flutter pub get` passed, `flutter analyze --no-pub` found no issues, and all 173 Flutter tests passed.
- Replaced the two byte-identical source assets with reproducible SIL OFL 1.1 fonts from a checksum-pinned Google Fonts release. The two subsets total 61,996 bytes, and the full font covers 20,745 Unicode code points in 7,149,192 bytes. Regenerating the assets reproduced the hashes.
- Updated the two PDF exports and the compliance PDF's existing local fallback. Registered assets explicitly, added byte-generation seams, glyph validation, four focused tests and a browser smoke fixture. Updated the READMEs, flow and architecture docs.
- Post-change analysis reported no issues and all 177 tests passed. The production and fixture JavaScript release builds succeeded. The production startup made zero PDF font requests. Chrome passed both cold exports with external requests denied and both downloads fully offline after loading the assets, without a service worker. Rendered PDF pages showed legible mixed text, both uncommon glyphs, and the memorial QR. Outputs were 12,681 and 10,879 bytes.
- The browser fixture exercised the production exporters and sharing wrappers with synthetic drafts. Signed-in export buttons still have their service-token preflight, and the current PDF writer can omit supplementary characters from extracted text even when they render. [Offline PDF guide](docs/offline-chinese-pdf-font.md)
- Next step: review the offline PDF draft PR. Coverage is tracked separately from main.

## Current State (Last Updated: 2026-11-12)

**Current Objective:** `final-countdown-financial-footing` — optional current financial context for the Final Countdown planner.

**Status:** Implementation and feature verification complete. Ready for draft PR review.

**Baseline:** Fetched `origin/main` and created `codex/final-countdown-wealth-aware-planning` at `27f0a5318bd18846df667ad420988fdec7ea53a9`.

- Added `financial_footing_model.dart`, `financial_footing_card.dart`, and focused model and widget tests. Updated `final_countdown_tab.dart` to put the lifetime projections before the optional section and distinguish projections from present-day balances. The lifetime calculations, readiness weights, and `final_countdown_tab_v1` format are preserved.
- The snapshot uses only explicitly entered inputs and remains in memory. The optional target compares the estimated cash-buffer months with the user's own buffer assumption. There is no snapshot dependency in Firebase, analytics, public sharing or exports.
- Updated `feature_list.json`, both READMEs, `docs/flow.md`, `docs/progress.md`, and the [financial footing guide](docs/final-countdown-financial-footing.md).
- Windows equivalent of `init.sh` before implementation: `flutter pub get` succeeded, `flutter analyze --no-pub` reported no issues, and `flutter test --no-pub` passed 161 tests. The installed Flutter SDK refreshed five pinned transitive versions in the local lockfile during verification.
- Focused desktop tests passed: 10 model tests and 2 widget tests, including prior draft loading, preserved readiness, session isolation and keyboard/semantics at a 360 px viewport.
- Post-change `flutter analyze --no-pub` reported no issues and `flutter test --no-pub` passed 173 tests. The legacy-draft widget fixture exposed a Material ink ancestor assertion in the experience checkbox, fixed with a transparent Material wrapper.
- `flutter build web --no-pub --release --base-href /warmmemo/` built the JavaScript release bundle with default payment configuration. The Wasm dry run reported the existing `printing`/`ffi` and `image` incompatibilities.
- Focused `flutter test --platform chrome` stalled during browser setup. Headless Chrome reported an HTTP load failure for the Flutter test runner's local `/canvaskit/chromium/canvaskit.js` and its Wasm asset. Stopped that runner before it could execute test assertions.
- An isolated web build of `FinalCountdownTab` with bundled CanvasKit passed a Playwright smoke check using installed Chrome at 360 px. Verified collapsed-by-default behavior, all six labeled fields, NT$−40,000 estimated net worth, a three-month cash buffer against a four-month target, and an empty browser local-storage area after entry.
- The pinned Patrol CLI started its web server, then stalled downloading Playwright Chromium. Ran the existing cases with Playwright and installed Chrome against that server. Three of four passed. The landing CTA case still expects `開始規劃`, while the baseline renders `開始整理`. The unrelated smoke mismatch is recorded in `session-handoff.md`.
- `git diff --check` passed. The SDK-generated lockfile refresh and temporary smoke harness are excluded from the feature.

Recommended next step: Review the draft PR, with particular attention to the projection labels and the distinction between current liquidity and lifetime resources.

### PR #27 CI Flutter SDK Pin (2026-11-12)

- The Analyze step in GitHub Actions job `130883709292` selected Flutter 3.50.0 and exited on 29 Material import and localization deprecations. The Test step was skipped.
- Pinned `.github/workflows/ci.yml` to Flutter 3.47.2 and documented the pin in `docs/info.md`. The official Linux release manifest lists that version on the stable channel.
- On Flutter 3.47.2, dependency resolution and sitemap verification passed, `flutter analyze --no-pub` reported no issues, and `flutter test --no-pub` passed all 173 tests. The generated SDK-only lockfile refresh was excluded.

### Dependabot Applicability Review Completed (2026-11-02)

Objective: Review the repository's current Dependabot warnings and patch dependencies relevant to the project's usage without changing workflows.

- Read all five open alerts using the authenticated GitHub REST API. Alert #73 (`qs`, GHSA-6pq8-jhm2-2vcw) is patched in both backend lockfiles with the compatible 6.16.2 release. The vulnerable comma-array serialization is not used by application code, but the patch is worthwhile preventive maintenance.
- Online npm audits found an additional directly applicable high-severity issue: GHSA-27r3-jxmh-p828. Both backends use default `express.json()` decompression before authentication. Updated their `body-parser` 1.20.8 copies to 1.20.9 and Firebase Functions' nested 2.3.0 copy to 2.4.0.
- Deferred #74/#78 (`glob`) and #75/#79 (`minimatch`): no reachable application use or attacker-controlled pattern path was found. These packages enter through optional Firestore dependencies and unused `rimraf` dependencies in Google clients; the actual Admin app/auth imports do not load them. Published fixes require major-version jumps. No overrides, manifests, business logic, or deployment settings changed. Detailed triage is in `docs/progress.md`.
- Before pushing, rebased onto `origin/main` (`6ed9adb`), which already included Dependabot's three `body-parser` patches and the server `qs` patch. Preserved its nested Firebase Functions `qs` 6.17.1 resolution. The final dependency diff updates only the Functions root `qs` to 6.16.2; regression tests and the applicability review cover both backends. A fresh Functions install and all 17 Node.js 22 tests passed again after integration.
- Changed files relative to the updated main: `functions/package-lock.json`, `tools/node_security.test.cjs`, `docs/info.md`, `docs/progress.md`, and `progress.md`.

Verification evidence:

- Five new regression tests all failed against the old installed versions: three uncaught compressed-body decoder errors and two `qs` serialization exceptions. After clean `npm ci --ignore-scripts` installs for both backends, all **17/17 Node.js 22.23.3 tests passed**, including existing authentication and validation tests. `npm ls body-parser qs` confirms all parser copies and shared `qs` resolutions are patched.
- Both online npm audits now report **zero high/critical findings** and no `body-parser` or `qs` findings. Six moderate package findings remain per backend, all from the deferred `glob`/`minimatch` chain and its parents; audit exits nonzero for those known findings.
- Windows equivalents of `init.sh`: `flutter pub get` passed, `flutter analyze --no-pub` reported **no issues**, and `flutter test --no-pub` passed **161/161 tests**. The local newer SDK refreshed five SDK-pinned transitive Dart packages; discarded only that generated `pubspec.lock` diff to keep the requested npm maintenance focused.
- `git diff --check`: passed. Initial sandbox npm DNS access failed and Flutter startup could not acquire its SDK cache lock; retries with the required access passed. The npm installer is Node.js 24, so it emitted the expected Functions Node.js 22 engine warning; runtime verification used Node.js 22 explicitly.

Blockers: none for the scoped fixes. No alerts were dismissed and no live backend deployment was performed.

Recommended next step: merge the patched lockfiles to the default branch for GitHub to close #73, and deploy the patched backends wherever enabled. Reassess the four deferred alerts when a compatible upstream fix removes the dependency chain or application filesystem-globbing usage changes. Product feature state remains unchanged.

### Proxy Trust Dependency Patch Completed (2026-10-12)

Objective: Fix Dependabot alert #71 (GHSA-jqcg-44mw-7w3h) by updating `proxy-addr` to 2.0.8 in both backend lockfiles.

- Both backend lockfiles now resolve `proxy-addr` 2.0.8. Before pushing, rebased onto `origin/main` (`da3440e`), which already contained the Functions patch and separate `@fastify/busboy` fixes. This commit changes only the server's `proxy-addr` package entry. Existing dependency ranges accept the patch, so no manifest changes, overrides, or new dependencies were needed.
- Added regression coverage in `tools/node_security.test.cjs` for spoofed forwarding through short IPv4-mapped IPv6 and zero-prefix IPv6 trust subnets, plus correctly configured IPv4 and mapped IPv6 subnets. Both new tests failed on installed 2.0.7 and passed after installing 2.0.8.
- Updated `docs/progress.md` and this log. No application workflow or configuration changes; no refactor was needed.

Verification evidence:

- Clean `npm ci --ignore-scripts` installs passed for both backends. `npm ls proxy-addr` confirms 2.0.8 for server Express, Functions Express, and Firebase Functions' nested Express.
- `npx --yes --package=node@22 node --test tools/node_security.test.cjs`: **12/12 passed**, including local HTTP authentication and validation checks.
- `flutter analyze --no-pub`: **no issues**. Full Flutter tests were not run for this focused npm lockfile/test change.
- Initial online audits reported separate `@fastify/busboy` findings. After integrating the already-merged Dependabot fixes, clean installs/audits report **zero vulnerabilities** in both backends, and all 12 Node.js 22 tests pass again.
- `git diff --check`: passed. Initial sandbox-only npm access and local HTTP checks were blocked by network restrictions; rerunning with the necessary access succeeded.

Remaining risks / next step: no live backend deployment or payment operation was performed; GitHub alert closure requires the patched lockfile to reach the default branch. Product feature state remains unchanged.

### Dependabot Alert Remediation Completed (2026-10-02)

Objective: Review the eight open Dependabot alerts and fix worthwhile issues without changing payment or public-route behavior.

- Synced the clean checkout to `origin/main` (`153c9ff`) first; previously merged Firebase/other security upgrades were retained.
- Alerts **#62/#33** (`GHSA-x5fp-wj9c-mxmx`), **#61/#32** (`GHSA-4mjr-xmp4-gh2g`), and **#51/#22** (`GHSA-q8mj-m7cp-5q26`): raised the Express 4 minimum to 4.22.3 and resolved every `qs` copy to 6.16.0 in both backends. Current application code does not enable comma parsing/stringifying or round-trip query objects through `qs.stringify`, so direct exploitability is limited; the compatible patch remains worthwhile preventive maintenance.
- Alerts **#50/#21** (`GHSA-w5hq-g745-h8pq`): pinned Gaxios's transitive `uuid` to 11.1.1. Gaxios uses argument-free UUID v4; the vulnerable v3/v5/v6 buffer APIs are not exposed by the app. This narrow override fixes the vulnerable library without upgrading Firebase again or selecting an ESM-only UUID major.
- Runtime checks found incompatibilities from the earlier Firebase major upgrades: removed `functions.config()` and `admin.auth()`/`admin.apps` APIs. Used explicit first-generation Functions imports and modular Admin app/auth APIs. Bound `STRIPE_SECRET_KEY` through Secret Manager; Functions now targets Node.js 22 and the standalone server declares Node.js >=20, matching Admin's minimum.
- Added ten offline Node regression tests and a Node.js 22 CI step. Tests reproduce all four advisory cases and exercise real local HTTP startup, health/preflight, authentication and invoice validation.
- Simplifications: deduplicated patched `qs` entries and removed obsolete Firebase config access; no new project dependencies.

Changed files: `functions/package.json`, `functions/package-lock.json`, `functions/index.js`, `server/package.json`, `server/package-lock.json`, `server/src/index.js`, `tools/node_security.test.cjs`, `.github/workflows/ci.yml`, `.gitignore`, `docs/info.md`, `docs/progress.md`, and `progress.md`.

Verification evidence:

- Online `npm audit` / clean `npm ci --ignore-scripts` for both backends: **zero vulnerabilities**; installed dependency trees resolve `qs` 6.16.0 and Gaxios's `uuid` 11.1.1.
- `npx --yes --package=node@22 node --test tools/node_security.test.cjs`: **10/10 passed** on the declared Functions runtime, including authenticated validation with mocked Firebase tokens and no external payment requests.
- Windows equivalents of `init.sh`: `flutter pub get`, `flutter analyze` (**no issues**), `flutter test` (**161 passed**). The installed newer Flutter SDK refreshed five SDK-pinned transitive packages locally; that generated `pubspec.lock` change was discarded to keep this commit scoped to npm/backend security.
- `node --check functions/index.js`, `node --check server/src/index.js`, `node tools/verify_seo.mjs`, and `git diff --check`: passed.

Remaining risks / next step: no live Firebase deployment or Stripe invoice creation was performed. Before enabling the optional Cloud Function, set the Secret Manager `STRIPE_SECRET_KEY` as documented in `docs/info.md`; the old `stripe.secret` runtime config is no longer supported by Firebase v7. Revisit the UUID override when Gaxios ships a compatible patched dependency requirement. Product feature state remains unchanged.

### Architecture Diagram Added (2026-09-03)

- Added a Mermaid architecture diagram to `README.md`, covering delivery, Flutter Web layers, Firebase services and rules, plus free-tier and optional Stripe payment paths.
- Verified the README change with `git diff --check`.

### Free-tier Payment Hardening Completed (2026-09-02)

- Stripe Payment Links now require `https://buy.stripe.com` and receive the stable Firestore order ID through `client_reference_id` for Dashboard-to-order reconciliation.
- New orders move from `awaiting_checkout` to `checkout_created` only after the referenced Stripe URL is assembled and persisted.
- The incomplete LINE Pay button and client checkout flow were removed from the user interface; the Firebase `linePayRequest` export was removed because it reserved payment without completing LINE Pay confirmation.
- The dormant Stripe Cloud Function now allowlists the three supported amounts, accepts only Stripe/TWD, derives email and UID from the verified Firebase token, and uses server-owned plan descriptions.
- Free-tier operation remains manual: an administrator verifies the Stripe test/live payment against the order reference before marking an order `paid`.

Verification evidence:

- `flutter analyze` — no issues.
- Payment-targeted suite — all 74 tests passed.
- Full `flutter test` — all 161 tests passed.
- `flutter build web --release --base-href /warmmemo/` with the existing Stripe test Payment Link — passed; only the existing WebAssembly dry-run incompatibility warnings from `printing`/`ffi` and `image` were emitted.
- `node --check functions/index.js`, `node tools/verify_seo.mjs`, and `git diff --check` — passed.
- Live Stripe sandbox verification — the NT$120,000 test Payment Link accepted Stripe's public `4242` card with a fake test email and redirected to the deployed WarmMemo homepage without browser errors; no real charge was created.

### SEO/AEO Discoverability Completed (2026-09-02)

- Added crawlable product and FAQ pages with matching Organization, WebApplication, Article, and FAQ structured data.
- Expanded the digital-obituary and package-comparison guides with people-first explanatory content, internal navigation, canonical metadata, and social previews.
- Added `llms.txt` and `ai.txt` summaries for answer-engine discovery while keeping private/public memorial hash routes out of the sitemap.
- Removed placeholder public contact and social-account metadata that could weaken trust signals.
- Added `tools/verify_seo.mjs` and a CI step that validates sitemap targets, canonical URLs, language/title/description/H1 metadata, JSON-LD syntax, robots.txt, and answer-engine files.

Verification evidence:

- `node tools/verify_seo.mjs` — passed for all 6 sitemap URLs.
- `flutter analyze` — no issues.
- `flutter test` — all 160 tests passed.
- `flutter build web --release --base-href /warmmemo/` — passed; expected WebAssembly dry-run warnings remain from `printing`/`ffi` and `image`, while the JavaScript release build completed.
- Built artifact comparison confirmed `about.html`, `faq.html`, `llms.txt`, `ai.txt`, `robots.txt`, `sitemap.xml`, `obituary-guide.html`, and `package-comparison.html` were copied byte-for-byte into `build/web`.
- Live pre-change check confirmed the deployed `robots.txt`, sitemap, obituary guide, and package comparison returned HTTP 200. Search-result checks did not surface WarmMemo, so Search Console/Bing submission remains an external follow-up after deployment.

Files changed:

- `.github/workflows/ci.yml`
- `feature_list.json`
- `progress.md`
- `tools/verify_seo.mjs`
- `web/index.html`
- `web/about.html`
- `web/faq.html`
- `web/obituary-guide.html`
- `web/package-comparison.html`
- `web/privacy-policy.html`
- `web/sitemap.xml`
- `web/llms.txt`
- `web/ai.txt`

### What Is Complete

- The project has a lightweight agent harness: root instructions, feature state, progress logging, handoff guidance, and a fail-fast verification entrypoint.
- The English and Traditional Chinese READMEs are available as `README.md` and `README-zh.md`.

### Verification Evidence

- `node C:\Users\150592\.agents\skills\harness-creator\scripts\validate-harness.mjs --target D:\Practice\warmmemo` — passed, 100/100 across instructions, state, verification, scope, and lifecycle.
- Browser QA against `https://leo0331.github.io/warmmemo/` — guest landing, sign-in and registration validation, invalid credentials, malformed public links, and refresh behavior exercised. Same-tab navigation from the landing page to `#/m/qa-nonexistent-slug-20260901` reproduced an uncaught `Null check operator used on a null value` twice and returned to the landing page instead of the public-memorial unavailable state.
- Fix verified locally: `AuthGate` now rebuilds on browser hash/history changes through conditional web route-change listeners. `flutter analyze` completed with no issues and `flutter test` passed all 159 tests using `D:\Practice\flutter`. The release compiler emitted `build/web/main.dart.js`; the browser client blocked loopback testing with `ERR_BLOCKED_BY_CLIENT`, so the final browser regression must run from a normal local browser or deployed preview.
- Content polish pass: landing, account access, and public memorial/obituary pages now use clearer action language, less alarming sensitive-language phrasing, and actionable unavailable-link guidance. `flutter analyze` completed with no issues and `flutter test` passed all 159 tests.
- Remaining content polish pass: packages/checkout, skills, final-countdown planning, and admin operation screens now explain status, next steps, and estimates in plain language. Updated skills widget expectations match the new action labels. `flutter analyze`, the affected skills suite, and the full 159-test suite passed.

### Files Changed in This Session

- `AGENTS.md`
- `docs/harness/README.md`
- `feature_list.json`
- `progress.md`
- `session-handoff.md`
- `init.sh`
- Browser QA evidence recorded; the subsequent routing fix is limited to `AuthGate` and its web-only route-change helper.
- `lib/features/auth/auth_gate.dart`
- `lib/core/utils/browser_route_changes_stub.dart`
- `lib/core/utils/browser_route_changes_web.dart`
- `docs/flow.md`
- `lib/features/landing/landing_page.dart`
- `lib/features/auth/auth_page.dart`
- `lib/features/memorial/public_memorial_page.dart`
- `lib/features/obituary/public_obituary_page.dart`
- `lib/features/packages/packages_tab.dart`
- `lib/features/packages/checkout_page.dart`
- `lib/features/skills/skill_generator_tab.dart`
- `lib/features/final_countdown/final_countdown_tab.dart`
- `lib/features/admin/admin_dashboard.dart`
- `lib/features/admin/order_detail_page.dart`
- `test/skill_generator_tab_test.dart`

### Blockers

- None.

### Recommended Next Step

1. For product work, set `activeFeatureId` to one planned item and replace this entry with that feature's evidence.
2. Run a browser check from a normal local browser or deployed preview that changes from the landing page to a `#/m/<slug>` link in the same tab.
3. Run `./init.sh` (or its equivalent Flutter commands on Windows) before broad implementation work.

## 2026-12-14 — PR A business integrity

Implemented typed checkout catalog and workflow transitions, persisted checkout attempt IDs, transactional order patches, wallet replay IDs and paired Firestore ledger rules. Optional invoice route fails closed. Added regression tests and rollout instructions in docs/business-integrity.md. CI and emulator verification pending; production client/rules must be coordinated. No production rules or functions deployed.

## 2026-12-14 — PR B static architecture

PR A merged at 6146deac; CI 49194417112 passed. PR B extracts the pure order workflow, isolates legacy payment calls, removes the unused optimistic wrapper/Stripe SDK, adds scoped strict Dart analysis, AST dependency/codemod checks, formatting non-regression and typed backend request checks. New CI execution is pending; no SDK/emulator or production access in this session. Existing rules rollout remains separate. See docs/static-architecture.md.

## 2026-12-14 — PR C business verification

PR B merged at d048eaab; CI 49197096366 passed. Added shared independent business contracts, exact wire golden, deterministic financial/wallet properties, finite model exploration, six targeted mutations, mandatory demo Firestore Emulator verification and unknown-state rule alignment. CI/emulator execution pending; no production rules or data changed. See docs/business-verification.md.

## 2026-12-14 — PR D runtime reliability

PR C merged at 02efd713; CI 49200560381 passed. PR D adds serialized order mutations, session invalidation, bounded admin cursors, explicit consent and atomic publication, CSV safety, fault tests and local counters. CI pending; index and privacy rule rollout require owner review. No production changes.

## 2026-12-14 — PR E CI governance

PR D #46 and corrective #47 merged before completion; #47 emulator passed 12/12, Flutter analysis passed, but formatter failed on invalid historical base. Main CI 49203607841 also failed formatting. PR E repairs historical formatter handling, preserves all existing gates, adds required-quality aggregation, release compilation, dependency non-regression and scheduled audit, and exact-SHA-approved Pages deployment with provenance smoke. Main is unprotected and no ruleset exists. New CI pending; owner must configure required check and coordinate rules/index rollout before approving a release. No production setting changed.

## PR E — coverage regression correction

CI 49208624253 passed Flutter tests, emulator, dependency audit and release compilation but failed the unchanged 92% line threshold: 3550/3957 (89.7144%). LCOV artifact 16715796586 identified 98 uncovered compliance-export lines. Added offline export artifact/content tests using a share-boundary callback, cache/proposal and superseded-read regressions, and corrected localized publication disclosure to match explicit consent. No coverage exclusion, threshold reduction, or production deployment. New CI required to confirm the improvement.

CI 49211472713: the two compliance artifact tests failed at filename assertions (native XFile.fromData returns an empty name). Verified cross_file 0.3.5+2 ignores the name parameter on IO and share_plus 8.0.3 uses XFile.name when materializing in-memory data; web preserves the name parameter. All six export files now use a private XFile subclass that explicitly preserves the intended filename without assigning a synthetic path. The original filename, MIME, content, offline, and failure-propagation assertions remain unchanged. The other three quality lanes passed. Full coverage and mutations remain pending on the corrected revision; no gate weakened.
