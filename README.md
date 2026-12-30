# Poker Trainer — offline study

Implementation of [the V1 specification](PokerTrainer-V1-r2.md). The included
data is for software demonstration, **not a study-ready strategy**. It uses no solver,
account, backend, analytics or remote content. Sessions are local to the device.

## Try it

1. Install `build/app/outputs/flutter-apk/app-debug.apk` after building below.
   Put the device in airplane mode. From Home choose **Start demo · 10 hands**.
2. The ten-hand demo spot is synthetic 6-max NLHE cash, 100 BB symmetric stacks,
   0.5/1 BB blinds, no ante. UTG and HJ fold; CO can fold or raise **to**
   3 BB. BTN, SB and BB remain. This is a restricted tree, with a demo-only
   0% rake, 0 BB cap, no collection or drop.
3. Answer, compare the frequencies, then inspect the hand in the matrix.
   Return and advance. On desktop use 1 to fold, 2 to raise and 3 to
   advance after feedback.
4. Close and reopen partway through; **Continue demo** should restore the
   current cards or feedback. Finish all ten decisions. Force-stop and reopen,
   then check the saved choices in **Review**.
5. From Home choose **Reconstruct range**. Start at all folds. Choose a
   raise percentage (0, 30, 50 or 100) and tap or drag to paint, or use
   **List** and tap the percentages. Undo a change, then **Submit**.
   Check missed and extra raise combinations separately and inspect the
   hand-by-hand differences. **Retry** resets the drawing.

## Profile training

On the built-in Home screen tap **Try all exercises · demo** to install
two synthetic, restricted trees without a file transfer. Switch profiles in
**More → Solution manager**. Use **Train** to filter by seat, scenario and
specific decision. The timer defaults to off. The test prompt list is frozen:
even after restart the app returns to the assessment before exposing solutions.
In a drill use number keys for actions and Enter to advance. **Review** shows
individual answers, status counts, EV coverage, notes, bookmarks and retries.
**Ranges** opens the multi-action matrix, comparison and drawing history.

The generator covers all six action types, including SB completion, BB
option, multi-size raises, squeezes, cold 4-bets and shoves. A missing
reach weight means uniform practice within that spot. Boundary drills use
mixed hands and adjacent changes in dominant action. Frequency estimates
score a full vector, while RNG execution uses 100 largest-remainder tickets.
An unsupported near tie is not an error. EV contradictions are flagged,
not graded. An unverified import can be inspected but cannot start training.
Drift schema v3 adds immutable session prompts, atomic attempts, saved
filters and complete drawings, keyed to one installed revision.

## Import a profile

1. Use [the partial sample](fixtures/partial.json) or run `dart run tool/fixture.dart`
   to write two larger synthetic files to `build/fixtures/`. Each contains
   17 six-handed spots at one depth (100 or 200 BB). Their action patterns
   exercise the software, not poker strategy. No sample is eligible for
   verification. To copy a sample to a disposable Android emulator:
   `adb -s emulator-5576 push build/fixtures/synthetic-6-100.json /sdcard/Download/`.
2. Open **More → Solution manager**. Use the system picker, review the
   preview and warnings, then confirm. JSON is UTF-8, max 8 MiB. The reader
   bounds the stream even if a document provider omits its length. Parsing,
   replay, hash and validation happen off the UI isolate. See
   [schema v1](schema/pack-v1.schema.json) for the file shape. Monetary targets
   are integers in 0.001 BB, including posted blinds. EVs are in BB. Arrays
   use the exact node action order. Missing rows do **not** mean fold.
3. Activate an installed revision. To roll back, activate an older revision;
   the newer data remains available. A matching content hash is a duplicate.
   Never edit an installed revision in place: increment `revision`. Coverage
   is specific to the table size, depth, opening, rake, scenario and tree.
4. An imported file cannot verify itself. Before local verification check
   the export rights, source and build, rake notices, betting tree, units,
   precision and reach semantics. For **every** tested node compare at least
   ten representative hands including mixed rows, raises and available EVs.
   Also compare every opening position's aggregate raise frequency. Record
   evidence, discrepancies and rounding tolerances. If checks are incomplete
   keep the revision unverified. A verified subset is still partial coverage.

## Build and check

Use the stable Flutter SDK with the Android toolchain and/or Linux desktop
toolchain. See `flutter doctor -v`. From the project root:

```sh
flutter pub get
flutter devices
flutter run -d "$DEVICE_ID"
dart format --output=none --set-exit-if-changed lib test integration_test tool
flutter analyze
flutter test
flutter test integration_test/demo_test.dart -d "$DEVICE_ID"
flutter test integration_test/catalog_test.dart -d "$DEVICE_ID"
flutter build apk --debug
flutter build linux
```

For the same checks in one pass, `bash tool/check.sh` runs host checks and
generates the sample files; `bash tool/check.sh linux emulator-5576` adds
integration tests and regular builds. Replace the emulator ID with your
own **disposable** test device.

For Linux, if desktop support is disabled, enable it first with
`flutter config --enable-linux-desktop`. The executable is
`build/linux/x64/release/bundle/poker_trainer` on x86-64. Keep the
rest of its bundle alongside it.

Set `DEVICE_ID` to a device shown by `flutter devices` (e.g.
`export DEVICE_ID=emulator-5576` for the test emulator, or `linux` for desktop).
The debug APK is for sideloading, not distribution. Build dependencies may
need internet; using the app does not. Flutter's debug manifest includes the
development tooling network permission. No broad storage permissions are used.

## Implementation notes

- `lib/demo/model.dart` builds the synthetic grid in memory; no generator
  command, data download or asset file is needed. The K7s example follows §7
  (70% fold / 30% raise, EV 0 / 0). The 55 row folds and deliberately omits EVs.
  Other cells follow an artificial diagonal pattern: `(row + column) % 4`
  selects raise, fold, 50/50 or fold, starting at AA = (0, 0). Demo EVs
  are arbitrary: 0 BB for supported actions and −0.10 BB otherwise.
  Missing EV is not a zero. The provisional near-tie tolerance is 0.01 BB.
- The ten practice prompts include K7s, 55, one randomly selected pure raise,
  and seven more distinct classes. They are seeded and saved with exact suits. Each
  prompt can have one response. Submitting persists the response, which
  puts the prompt in feedback mode. Advancing moves to the next prompt.
  Reopening a session never requires re-dealing the hand.
- Riverpod coordinates the UI and repository. Drift schema v1 stores demo
  sessions, reference snapshots and attempts separately from personal data.
  Version 2 adds the catalog without replacing that history.
  The integration test uses its own temporary database,
  closing and reopening it both during feedback and after completion. Use a
  disposable emulator for Android integration tests: installing a test build
  with a different signature can uninstall the existing app and its data.

## Verification environment

- Before scaffolding: `flutter doctor -v`, then `flutter create --platforms=android,linux --project-name poker_trainer --org dev.offlinestudy --empty .`.
  Tested with the installed stable Flutter 3.47.8 / Dart 3.13.7 on x86-64
  CachyOS. An SDK update was advertised; the system SDK was not changed.
  Linux support was enabled using a temporary `XDG_CONFIG_HOME` and CMake
  3.22.1 was added to the test shell's `PATH`.
- Android SDK 36.0.0, JDK 25.0.4. Android 16 (API 36) x86-64 emulator,
  airplane mode enabled via `adb -s emulator-5576 shell cmd connectivity airplane-mode enable`.
  Tested at 360 × 800 and 412 × 915 logical pixels. No physical Android
  phone or older OS was available for testing.
- Also installed the regular debug APK with `adb -s emulator-5576 install -r build/app/outputs/flutter-apk/app-debug.apk`.
  After `adb -s emulator-5576 shell am force-stop dev.offlinestudy.poker_trainer`
  and relaunching with `adb -s emulator-5576 shell am start -W -n dev.offlinestudy.poker_trainer/.MainActivity`,
  **Continue demo** restored the answered hand and feedback. After ten
  answers and a second process restart, **Review** showed the completed
  session in the app's default database.
- `flutter analyze` reported no issues. `flutter test` passed 56 tests,
  including hand and combination counts, deterministic deals, EV and
  frequency scoring, the 6-extra/4-missing example, duplicate submission,
  restart recovery, grid gestures and scaled text. Widget tests included
  a 740 × 620 desktop layout and 360 × 800 with 1.4× text.
- Formatting passed. `flutter test integration_test/demo_test.dart` passed
  on both `-d emulator-5576` and `-d linux`, including keyboard actions on
  Linux. Both `flutter build apk --debug` and `flutter build linux` succeeded.
  The Android build emitted a non-blocking Gradle/JDK native-access warning.
- The final APK reported version 0.1.0+1, minimum API 24 and target API 36.
  In a manual 360 × 800 emulator run, the same 9♦ 5♦ feedback returned
  after a force-stop, the matrix highlighted 95s, and the saved session
  showed 10/10 answered after another restart. Dragging over AA–AJs
  at 100% and painting K7s at 30% returned 10 extra and 477 missed
  combinations, score 63.3. Local screenshots are in `build/qa/` (not
  source-controlled).

### Milestone 2 checks

`bash tool/check.sh` passed formatting, analysis and 153 tests. On the offline
Android 16 emulator `flutter test integration_test/catalog_test.dart -d emulator-5576`
passed import, profile activation, rollback and reopen. A separate `adb install -r`
upgrade from v1 to v2 preserved Q♦7♦ and feedback. Picking the 100 BB fixture
from Downloads opened the preview and installed it as demo only. Screenshots:
`build/qa/` (local only).

## Scope and data gaps

- There are **zero verified profiles**. Missing: every table size 4–9 at both
  100 and 200 BB with a 3 BB open, every rake profile and every scenario.
  The first study release requires an authorized, validated 6-max / 100 BB /
  3 BB pack covering UTG, HJ, CO, BTN and SB openings. Casino rake is unknown.
  The synthetic CO grid does not count towards that requirement.
- No personal statistics or scheduling are computed from demo sessions.
  Range drawings are practice-only and not yet archived. Further exercises,
  lessons, maths, backups and other V1 functionality are later milestones.
- Only the internal format is supported. A vendor adapter needs a real
  authorized export. Keep private exports out of version control (`private/`
  is ignored). No purchases, scraping or solver access are required.
