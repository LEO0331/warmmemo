#!/usr/bin/env bash
set -euo pipefail

echo "==> Installing Flutter dependencies"
flutter pub get --enforce-lockfile

echo "==> Running static analysis"
flutter analyze --no-pub
dart run tools/check_dart_architecture.dart

echo "==> Running fast deterministic tooling checks"
node --test tools/check_dart_format.test.mjs tools/check_flutter_coverage.test.mjs tools/model_business_invariants.test.mjs tools/audit-dependencies.test.mjs tools/quality-gate.test.mjs tools/release-policy.test.mjs

if [[ "${1:-}" == "--fast" ]]; then
  echo "Fast checks complete; full CI, emulator and mutation checks still required."
  exit 0
fi

echo "==> Running test suite"
flutter test --no-pub

if [[ "${VERIFY_BUILD:-0}" == "1" ]]; then
  echo "==> Building production web bundle"
  flutter build web --release --no-pub --base-href "/warmmemo/"
fi

echo "Verification complete. Record the command and result in progress.md."
