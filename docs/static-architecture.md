# Static analysis and architecture (PR B)

## Dependency direction

Feature widgets and controllers call domain policies and data services/repositories; models cannot import services or repositories. Data code cannot import feature widgets or core UI. Core data primitives and named pure modules (order workflow, order catalog, Purchase DTO, hosted payment link resolver, financial model, weekly funnel and input validation) cannot import platform or external packages. The existing Draft DTO intentionally retains Firestore Timestamp serialization. Core layout and auth gate are composition roots; feature-to-feature routing is permitted. Direct Cloud Firestore imports in feature modules are forbidden, including conditional imports and exports. The admin order diagnostic now lives in PurchaseService. FirebaseException is imported from firebase_core where needed.

OrderWorkflow is in lib/domain; the strict analyzer settings for lib/domain and lib/core/data enable strict casts, inference, raw types and future/dynamic-call lints. The rest of the application retains its existing analyzer configuration: legacy Firestore and JSON boundaries need incremental migration, not blanket ignores. The AST tool uses the pinned analyzer 14.8.0 as a direct dev dependency. Class and enum names are read through the AST `namePart.typeName` API; public function names retain their existing token API. Flutter's SDK analyzer remains the semantic authority. The AST policy checks directive edges, not a fully resolved call graph; parser recovery for the inventory is intentional, and Flutter analysis still rejects invalid source.

## Commands

- flutter pub get
- flutter analyze
- dart run tools/check_dart_architecture.dart
- dart format <changed Dart files>
- node tools/check_dart_format.mjs <base commit SHA>
- npm ci --prefix tooling/static --ignore-scripts
- npm run check --prefix tooling/static
- node tools/check_node_static.mjs
- node --test tools/payment_payload.test.cjs tools/check_dart_format.test.mjs
- flutter test --coverage (existing 92% requirement)

The formatter checks actual Dart formatter output using language version 3.11 and an exact base revision. Newly unformatted paths fail; existing unformatted paths remain reported and may be corrected incrementally. It does not compare intra-file formatting debt. The AST tool prints a conservative public class/enum/function inventory with no lexical references in other production libraries. This is review-only, not resolved reachability; test-only use, constructors, dynamic/reflection and same-named tokens require manual judgment. Removed the unused OptimisticMutation wrapper (only its construction test referenced it) and the dormant Functions Stripe SDK. Do not remove valid tests simply to reduce coverage scope.

## AST codemod

After moving a library, preview import and export URI edits:

    dart run tools/check_dart_architecture.dart --rewrite-imports lib/old.dart lib/new.dart

Add --apply to edit the working tree. The target must exist. The tool resolves relative/package URIs, including conditional alternatives, and rewrites only AST URI literal spans. It does not rewrite comments, strings or part files, and does not move files itself. Review the diff, format changed Dart files and run analysis/tests. No regex replacement of identifiers across the repository.

## Payments and optional backend boundaries

PaymentService now contains only the hosted Stripe URL contract and shared compatibility result types. No HTTP client or Firebase auth dependency is constructed by it. LegacyPaymentService is isolated in lib/data/legacy; production library imports into that directory fail the AST check. Its existing tests remain; the active app never invokes it. Older amount aliases are retained for historical compatibility. PurchaseService.createOrder remains a legacy fixture/import helper; the active checkout must use createOrRecoverCheckout. No Firestore wire values or business transitions changed.

The optional invoice endpoint remains disabled and validates unknown JSON against a strict allowlist before returning 503. The optional LINE Pay endpoint validates amount, currency, order ID and description; it is disabled unless WARMEMO_ENABLE_EXPERIMENTAL_LINEPAY=true outside NODE_ENV=production. The insecure local auth bypass cannot be enabled in production mode. These are deliberate compatibility changes to dormant endpoints only; no production payment processing is added. TypeScript 5.9.3 is isolated in tooling/static to type-check only the pure JSDoc validators; Node syntax checks cover tracked JavaScript under server, functions and tools. Whole-backend ESLint/checked Express types remain future work. CI uses the existing 92% line coverage gate. No emulator/rules rollout or production deployment is performed here.
