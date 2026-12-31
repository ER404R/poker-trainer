#!/usr/bin/env bash
# Build the identical single-asset release locally or in GitHub Actions.
set -euo pipefail
cd "$(dirname "$0")/.."
code=${1:-}
if [[ $# != 1 || ! $code =~ ^[1-9][0-9]{0,9}$ ]] || (( code > 2100000000 )); then
  echo 'Usage: bash tool/release_android.sh <positive Android version code>' >&2
  exit 2
fi
base=$(sed -nE 's/^version: *([0-9]+\.[0-9]+\.[0-9]+)\+[0-9]+ *$/\1/p' pubspec.yaml)
[[ $base =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Expected version: X.Y.Z+N' >&2; exit 1; }
version="$base-build.$code"
tools="${ANDROID_HOME:?Set ANDROID_HOME}/build-tools/36.0.0"
export PATH="$ANDROID_HOME/cmake/3.22.1/bin:$PATH"
out=build/release
name=poker-trainer-arm64.apk
mkdir -p "$out"
rm -f "$out/$name" "$out/SHA256SUMS" "$out/version.txt"

(
  umask 077
  if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    : "${KEY_JKS:?Missing KEY_JKS}" "${ANDROID_KEY_ALIAS:?}" \
      "${ANDROID_STORE_PASSWORD:?}" "${ANDROID_KEY_PASSWORD:?}"
    ANDROID_KEYSTORE_PATH=$(mktemp "$RUNNER_TEMP/poker-trainer.XXXXXXXX.jks")
    trap 'rm -f -- "$ANDROID_KEYSTORE_PATH"' EXIT
    printf '%s' "$KEY_JKS" | base64 --decode > "$ANDROID_KEYSTORE_PATH"
    unset KEY_JKS
  else
    ANDROID_KEYSTORE_PATH="$PWD/.release-private/release.jks"
    [[ -s $ANDROID_KEYSTORE_PATH ]] || { echo 'Missing local signing key. See docs/DISTRIBUTION.md.' >&2; exit 1; }
    for field in ANDROID_STORE_PASSWORD ANDROID_KEY_PASSWORD ANDROID_KEY_ALIAS; do
      value=$(python3 -c 'import json,sys; print(json.load(open(".release-private/credentials.json"))[sys.argv[1]])' "$field")
      export "$field=${value:?Missing signing credential}"
    done
  fi
  export ANDROID_KEYSTORE_PATH
  # Let Flutter regenerate the release plugin list without integration_test.
  flutter build apk --release --target lib/main.dart \
    --target-platform android-arm64 --build-name "$version" --build-number "$code"
)

apk=build/app/outputs/flutter-apk/app-release.apk
signers=$("$tools/apksigner" verify --print-certs "$apk")
fingerprint=$(sed -n 's/^Signer #1 certificate SHA-256 digest: //p' <<< "$signers")
if [[ -z $fingerprint || $fingerprint != "$(cat android/release-cert.sha256)" ]]; then
  echo "Unexpected signing certificate: $fingerprint. Restore the original key." >&2
  exit 1
fi
badging=$("$tools/aapt2" dump badging "$apk")
grep -F "package: name='dev.offlinestudy.poker_trainer' versionCode='$code' versionName='$version'" <<< "$badging"
grep -Fx "native-code: 'arm64-v8a'" <<< "$badging"
if grep -E 'application-debuggable|android.permission.INTERNET' <<< "$badging"; then
  echo 'Expected an offline, non-debuggable release.' >&2
  exit 1
fi
entries=$(unzip -Z1 "$apk")
if grep -Ei '(^|/)(\.release-private|private)/|(\.keystore|\.jks|\.p12|key.properties|credentials.json|PokerTrainer-V1-r2.md)$' <<< "$entries"; then
  echo 'Private files in release.' >&2
  exit 1
fi
cp "$apk" "$out/$name"
cd "$out"
sha256sum "$name" > SHA256SUMS
printf '%s\n' "$version" > version.txt
echo "Verified $version, certificate SHA-256: $fingerprint"
