#!/usr/bin/env bash
# Generates the FFI and JNI bindings.
#
#   packages/engine/lib/src/bindings/aaudio.dart   ffigen (S1)
#   packages/engine/lib/src/bindings/mediandk.dart  ffigen (S2)
#   packages/platform_android/lib/src/bindings/      jnigen (S5)
#
# ffigen 23 removed YAML configuration, so each generator is a Dart script
# under the owning package's tool/ directory (docs/dev-environment.md §6).
# Generated output is never edited by hand.
set -euo pipefail
cd "$(dirname "$0")/.."

resolve_dart() {
  if command -v dart >/dev/null 2>&1; then command -v dart
  elif [[ -x "$HOME/development/flutter/bin/dart" ]]; then printf '%s' "$HOME/development/flutter/bin/dart"
  else echo "dart not found; see docs/dev-environment.md §3" >&2; return 1; fi
}
DART="$(resolve_dart)"

echo "==> ffigen: AAudio (packages/engine)"
( cd packages/engine && "$DART" run tool/ffigen_aaudio.dart )

echo "==> ffigen: NDK media (packages/engine)"
( cd packages/engine && "$DART" run tool/ffigen_mediandk.dart )

# S5: ( cd packages/platform_android && "$DART" run tool/jnigen_android.dart )
