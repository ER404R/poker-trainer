# Android updates with Obtainium

After the first successful push to `main`, choose **Add app** in Obtainium
and paste `https://github.com/ER404R/poker-trainer`. Select the normal
GitHub release source, not prereleases. The only APK is
`poker-trainer-arm64.apk` (optional filter: `^poker-trainer-arm64\.apk$`).
The phone must support `arm64-v8a` and Android 7.0 / API 24 or newer. Allow
Obtainium to install apps when Android prompts. The trainer itself stays offline.

An existing **debug** install uses a different key: export a backup before
uninstalling it, save any omitted private packs separately, then install
the release and restore. Later releases use the same package and certificate.

## Release path

`.github/workflows/android-release.yml` runs host checks for PRs and for
`main`. Only `main` pushes or manual runs on `main` sign and publish. A
successful build produces a normal GitHub Release with the APK and
`SHA256SUMS`. The version name and tag are `X.Y.Z-build.N` (base from
`pubspec.yaml`, `N = run_number * 100 + run_attempt`). `N` is also the Android
version code. Keep the workflow identity stable to avoid resetting the counter.
If a newer commit has landed, publish that commit instead of an older rerun.

The private signing identity belongs to **Poker Trainer only**. Make an
encrypted offline backup of **both** `.release-private/release.jks` and
`.release-private/credentials.json`. GitHub secrets are not a recoverable
backup. Losing this key prevents normal updates. Never commit these files,
print the passwords or put them in command arguments. The public certificate
fingerprint is pinned in `android/release-cert.sha256`.

On the signing machine (Python 3.10+, JDK with `keytool`, authenticated
GitHub CLI), `python3 tool/signing.py init` checks the existing identity.
It creates one only for an uninitialized project without a pin. Restore the
two files from backup on a new machine. `python3 tool/signing.py upload`
sets `KEY_JKS`, `ANDROID_KEY_ALIAS`, `ANDROID_STORE_PASSWORD` and
`ANDROID_KEY_PASSWORD` on `ER404R/poker-trainer` without publishing code.
It refuses to overwrite existing secrets unless explicitly given `--force`.

Local test, from the project root (Flutter 3.47.8, Android SDK 36 with
build-tools 36.0.0, `ANDROID_HOME` set):

```sh
flutter pub get --enforce-lockfile
bash tool/check.sh
bash tool/release_android.sh 10
(cd build/release && sha256sum -c SHA256SUMS)
```

This checks the signed APK's package, version, architecture, certificate
and lack of internet permission. The local version code is deliberately
below the first CI release. No local command above publishes a release.
Do not grant untrusted collaborators push rights or run unreviewed code
on `main` with release secrets available.
