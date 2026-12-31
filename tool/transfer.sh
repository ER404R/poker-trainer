#!/usr/bin/env bash
# Only for disposable development emulators: integration_test can replace
# an installed development APK and its private database.
set -euo pipefail
device=${1:?Usage: bash tool/transfer.sh emulator-5576}
[[ $device == emulator-* ]] || exit 2
mkdir -p build/qa
artifact="$PWD/build/qa/portable-demo.json"
rm -f "$artifact"
flutter test integration_test/portability_test.dart -d "$device" -r expanded 2>&1 |
  while IFS= read -r line; do
    echo "$line"
    if [[ $line == *'Android transfer artifact'* ]]; then
      adb -s "$device" exec-out run-as dev.offlinestudy.poker_trainer \
        cat code_cache/portable-demo.json </dev/null >"$artifact"
    fi
  done
test -s "$artifact"
wc -c "$artifact"
flutter test integration_test/portability_test.dart -d linux \
  --dart-define=ANDROID_BACKUP="$artifact" -r expanded
