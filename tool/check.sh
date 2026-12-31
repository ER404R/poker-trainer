#!/usr/bin/env bash
# Only specify disposable devices: installing a test build may replace app data.
set -euo pipefail
dart format --output=none --set-exit-if-changed lib test integration_test tool
flutter analyze
dart run tool/fixture.dart
flutter test --reporter expanded
for target in "$@"; do
  flutter test integration_test/suite_test.dart -d "$target" --reporter expanded
  if [[ $target == linux ]]; then
    flutter build linux
  else
    # Restore the normal entry point after building the integration harness.
    flutter build apk --debug
  fi
done
