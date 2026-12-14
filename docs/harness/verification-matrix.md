# WarmMemo Verification Matrix

Use the lightest verification that still proves the change.

## Minimum by change type

| Change type | Required verification |
| --- | --- |
| Docs only | proofread changed docs |
| Small Dart logic change | `flutter analyze` |
| Service / repository / model | `flutter analyze` + targeted `flutter test` |
| Auth / routing / payment / admin flow | `flutter analyze` + `flutter test` |
| Release-facing or broad changes | `flutter analyze` + full `flutter test` |
| UI flow regression risk | add Patrol or widget verification if practical |

## Common commands

- Analyze: `flutter analyze`
- Architecture: `dart run tools/check_dart_architecture.dart`
- Format: `dart format <changed Dart files>`; CI rejects newly unformatted files against the base.
- Backend boundaries: `npm ci --prefix tooling/static --ignore-scripts && npm run check --prefix tooling/static`, `node --test tools/payment_payload.test.cjs`. See [static architecture](../static-architecture.md).
- Full tests: `flutter test`
- Single test file: `flutter test test/<file>.dart`
- Patrol smoke: `patrol test -t patrol_test/app_smoke_test.dart -d chrome`

## Evidence standard

Do not claim completion until you have:

1. run the relevant command
2. read the result
3. reported the concrete outcome

## Replace prose with enforcement

If the same issue repeats, prefer:
- a unit test
- a widget test
- a service invariant
- a typed data contract

Do not keep stacking warning text into `AGENTS.md`.

## Business verification

Order, wallet or Firestore rules changes require the shared contract and isolated emulator checks in [business verification](../business-verification.md). CI also runs bounded model exploration and targeted domain mutation verification. Report actual results; no production data or payment calls.

## Runtime and privacy

For repository mutations, pagination and public publication changes, see [runtime reliability](../runtime-reliability.md). Verify deterministic fault contracts and real emulator rules. Never log content or identifiers in new operational events.

## Release governance

Fast feedback: `bash init.sh --fast`; full local Flutter loop: `bash init.sh`. CI requires `required-quality` on the exact candidate, including the emulator, full coverage/mutation suite, dependency audit and release build. A fast loop is not release evidence. See [CI governance](../ci-governance.md) for approval and smoke checks.
