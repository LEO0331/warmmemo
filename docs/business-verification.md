# Business verification and bounded models (PR C)

The independent synthetic fixture test/fixtures/business_contract.json contains 77 workflow scenarios, the four catalog entries, transition tables and an exact serialized checkout golden. Both Dart OrderWorkflow and real Firestore admin writes must match the specified decisions. Every emulator transition includes a real business edit so the intentionally allowed schema-only/no-op path cannot accidentally satisfy a forbidden transition. Root and nested orders are checked. Unknown status self-transitions are rejected by the updated rules; existing schema-only backfill and reads remain possible.

The existing rules suite now runs in the same CI workflow as Flutter analysis and coverage, in its own required-success job. Deployment already waits for successful main CI. Branch protection is still an owner setting (PR E). The dedicated config binds localhost:18883 and always selects demo-warmmemo-rules. No production credentials are passed to the launcher, and it uses a temporary home directory rather than cached CLI login state. Tests use synthetic accounts and data, including concurrent transactions, lost/duplicate operation semantics, insufficient balance, independent debit/log rejection, catalog tampering, owner/admin checks, private drafts and unpublish. The public memorial field-level publication schema remains PR D scope.

Reproducible setup: Node 24.22.3, Java 21, npm ci --prefix tooling/emulator --ignore-scripts, then node tools/run_emulator_tests.mjs. The exact dependency closure was retained from a public locked Firebase tooling project (shawnkowalchuk/Dually, 8b80463fdd2453b323e85f38925b18d98e8763fc, firebase/package-lock.json) with only root package name changed, including the existing admin SDK dependency for isolated tooling. Registry URLs and integrity presence checked; this is not a fresh local registry resolution or security audit. The emulator CLI downloads a version-selected emulator jar, so the run is not fully hermetic. Do not use live Firebase accounts or deploy commands.

Dart generated properties use fixed seed 20261214: 500 financial cases compared with independent whole-integer formulas and 100 wallet operations compared with an independent ledger. These do not replace the existing PDF glyph/offline tests or real emulator tests. The Node bounded model explores all reachable states of an abstract order workflow and two-actor wallet with two tokens and two operation IDs, stale read revisions and retry. The independently enumerated graph has 25 order states/197 edges and 84 wallet states/464 edges. It proves only those finite modeled properties; no TLA+/SMT proof of the implementation is claimed.

The mutation script runs the unmodified PR C contract group first, then six deterministic source mutants for status, payment, delivery and finance. Each must be killed by a machine-reported test assertion; compilation errors, timeouts or survivors fail the gate. It restores each source in finally and refuses dirty target files. Run only in a disposable clean checkout; interrupted processes may require git restore. This targeted score is not repository-wide mutation coverage. No mutation threshold or existing 92% line coverage threshold is reduced. CI results are pending; review them before merging or deploying changed rules.

Commands:
- flutter test test/business_integrity_test.dart
- node --test tools/model_business_invariants.test.mjs
- node tools/check_domain_mutations.mjs
- npm ci --prefix tooling/emulator --ignore-scripts
- node tools/run_emulator_tests.mjs

PR A's coordinated rules/client deployment remains an explicit owner action. GitHub Pages cannot activate Firestore rules.
