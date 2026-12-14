# WarmMemo — AI Reference Document

This file is intended for AI assistants resuming work on this project.
Read this alongside `docs/progress.md` before starting any task.
For project-local agent routing, see `AGENTS.md` at the project root.
For tool-specific fallback guidance, see `claude.md`.
For a human-readable button-by-button flow diagram, see `docs/flow.md`.

---

## Project Identity

- **Name**: WarmMemo
- **Type**: Flutter Web + Firebase application
- **Purpose**: 提供紀念頁、訃聞草稿、商務訂單流程（提案到交付）與 Admin 管理能力
- **Current expansion**: 人生倒數頁已擴充健康自評、三軸目標比較與記憶分佈統計
- **Primary use case**: 家屬與禮儀服務團隊協作，縮短從提案到交付的流程時間
- **Tech stack**: Flutter, Firebase Auth, Cloud Firestore, GitHub Actions (CI/CD)

---

## Problem Context

傳統流程常見問題：
- 家屬資訊分散、內容反覆確認
- 訂單狀態不透明，客服回覆成本高
- 供應商與材質決策缺乏一致資料

WarmMemo 目標：
- 將內容準備、提案、審核、指派、排程串成可追蹤流程
- 讓前台與後台在同一資料契約下運作

---

## Runtime Layers

| Layer | 主要位置 | 職責 |
|------|---------|------|
| UI | `lib/features/*` | 顯示頁面、按鈕事件、局部 loading/error、文案互動 |
| Data | `lib/data/services/*`, `lib/data/repositories/*` | 查詢/寫入封裝、快取與 request policy、optimistic 更新 |
| Backend | Firebase Auth + Firestore | 身份驗證、資料持久化、權限規則 |

---

## Key Entry and Routing

- Entry: `lib/main.dart`
- Runtime gate: `lib/features/auth/auth_gate.dart`
  - `#/m/:slug` -> `PublicMemorialPage`
  - `#/o?...` -> `PublicObituaryPage`
  - default -> auth state routing (`AppShell` / `LandingPage`)

---

## Business Workflow Contract (V2)

`proposal -> admin review -> vendor assignment -> material confirmation -> delivery schedule`

主要資料欄位（`Purchase` 擴充）：
- `proposal`
- `vendorAssignment`
- `materialSelection`
- `deliverySchedule`

Admin 主檔：
- `vendors`

權限原則：
- 用戶可建立符合現行方案目錄的待結帳訂單，補上 Stripe 託管結帳資訊，並單獨更新 `proposal`。已付款的訂單仍可送出提案，付款欄位由管理員維護。
- 管理員維護供應商、材質、排程與付款狀態。舊訂單的管理台回填只更正目前文件的 `schemaVersion` 和 `priceAmount`，無法解析的文件會略過並計數，可在 Firebase Console 檢查原始訂單。
- 公開紀念頁允許依 slug 讀取單筆。集合查詢僅限管理員。
- 降權時移除 `users/{uid}.role` 的 `admin` 值與舊 `admins/{uid}` 文件。若帳號另有 `admin` custom claim，透過受信任的 Firebase Admin SDK 清除該 claim 並撤銷 refresh tokens。已簽發的 ID token 仍可能有效至到期。

---

## Export / Font Strategy

UI 字型策略：
- Web 首屏不綁大型中文字型，使用系統 fallback，降低首載時間。

紀念頁與訃聞 PDF 在匯出時才讀取本機 Noto Sans TC。正文與標題優先使用各自的子集，任何字元超出子集涵蓋範圍時改用完整本機字型。匯出會回報缺少的 Unicode 字元或無法載入的字型資源。[字型來源、重建與驗證](offline-chinese-pdf-font.md)

管理員的合規 PDF 仍優先使用 Google Fonts，本機備援採用完整 Noto Sans TC。

---

## File Map (High Value)

- `lib/features/auth/auth_gate.dart`
- `lib/features/landing/landing_page.dart`
- `lib/features/memorial/memorial_page_tab.dart`
- `lib/features/obituary/digital_obituary_tab.dart`
- `lib/features/admin/admin_dashboard.dart`
- `lib/features/final_countdown/final_countdown_tab.dart`
- `lib/core/export/pdf_exporter.dart`
- `lib/core/export/compliance_exporter.dart`
- `lib/data/services/*`
- `lib/data/repositories/*`
- `firestore.rules`

---

## CI/CD

### Optional Node backends

- `server/` requires Node.js 20 or newer; `functions/` targets the Firebase Node.js 22 runtime.
- Both backends require Express 4.22.3 or newer within major 4. Their lockfiles resolve patched `qs` 6.16.2 and `body-parser` 1.20.9; Firebase Functions' nested Express 5 resolves `qs` 6.17.1 and `body-parser` 2.4.0. Gaxios alone overrides `uuid` to 11.1.1, which fixes buffer bounds checks while retaining CommonJS support. Recheck Gaxios compatibility before removing or changing this override.
- The optional first-generation `createInvoice` function remains disabled (503 after auth and validation); no Stripe SDK or secret binding remains. LINE Pay is experimental, disabled by default and unavailable in production mode. The active browser checkout uses Stripe Payment Links only. See [static architecture](static-architecture.md).
- Both backends use the modular `firebase-admin/app` and `firebase-admin/auth` APIs required by Admin 14.
- Run `npm ci --prefix server --ignore-scripts`, `npm ci --prefix functions --ignore-scripts`, then `node --test tools/node_security.test.cjs`. CI runs these checks on Node.js 22; they exercise the patched dependency behavior (including compressed-body trailing bytes), both backend entrypoints, and authentication/validation without external payment calls. See `docs/progress.md` for the 2026-11-02 applicability assessment of deferred optional Firestore `glob`/`minimatch` findings.

- CI workflow: `.github/workflows/ci.yml`
  - Shared business contracts, bounded model exploration, targeted mutations and a dedicated Firestore Rules Emulator job; see [business verification](business-verification.md).
  - Uses Flutter 3.47.2 for reproducible analysis and tests. Revisit the pin when the app migrates its Material imports and localization delegates for Flutter 3.50.
  - `flutter analyze`, AST architecture checks, baseline-aware formatting, and strict JSDoc checking for the two backend payload validators.
  - `flutter test --coverage`, a 92% line coverage gate, and a 14-day LCOV artifact. [Coverage policy](ci-coverage-policy.md)
- Deploy workflow: `.github/workflows/deploy.yml`
  - Builds and deploys only after successful `push` CI on `main` (or manual dispatch); PR CI completion must never publish.
  - Production-eligible runs share the `pages-production` concurrency group; ineligible runs use unique run-ID groups so a skipped PR-triggered deployment cannot cancel production.
  - Release builds use the same pinned Flutter 3.47.2 SDK as CI.
  - GitHub Pages artifact deployment + SPA fallback (`404.html`).
  - After a merge, verify the Pages workflow completed both `build` and `deploy` for the intended `main` commit SHA; passing CI alone does not prove deployment.
  - Firestore 規則須另行發布。在 Firebase Console 確認目標專案後，發布同一版本的 `firestore.rules`。Pages 成功部署只代表 Web 應用程式已更新。
  - 本機規則驗證使用 Firestore Emulator。將 `firebase` 與 `@firebase/rules-unit-testing` 安裝到暫存目錄，設定 `NODE_PATH` 指向其 `node_modules`，然後執行 `node --test tools/verify_firestore_rules.cjs`。測試使用 `demo-warmmemo-rules` 和 `127.0.0.1:18883`，也可用 `WARMMEMO_RULES_EMULATOR_PORT` 指定其他本機連接埠。

---

## Assistant Workflow

Before changing code:
1. Read `AGENTS.md`
2. Read `docs/progress.md`
3. If user asks about behavior flow, align with `docs/flow.md`
4. If the task is cross-cutting, read `docs/harness/task-routing.md`

After changing code:
1. Run `flutter analyze`
2. Run targeted tests (or full tests for release/demo)
3. Update docs when architecture/flow/progress materially changes

Recent documentation-relevant changes to keep in sync:
- Final Countdown stores the planner draft under `final_countdown_tab_v1:<uid>` in local SharedPreferences. The old unscoped key remains on the device because its owner cannot be determined. The app reads only the signed-in account's scoped key. Draft fields include:
  - `healthCurrent`, `healthTarget`
  - `targetEndBalance`, `targetLifeExpectancy`
  - `experienceItems` (with `category`, `completed`, `satisfaction`)
- Utility stubs with dedicated tests:
  - `lib/core/utils/download_text_stub.dart`
  - `lib/core/utils/import_json_stub.dart`
  - `test/core_utils_stub_test.dart`

Release controls: [CI governance](ci-governance.md) defines required-quality, exact-SHA release approval, pinned tooling, dependency audits and public static artifact verification. Firebase rules/index deployment remains separate and requires owner review.
