# Poker Trainer — offline study

Implementation of the V1 specification. The included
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

For the first local game, use **6-max cash, 100 BB, no rake**. The phone
looks up one chart per position matchup, not a live solver. See
[private range charts](docs/PREFLOP.md) for generating a complete set or
entering individual charts with permission.

Open **Preflop → Try all positions · demo** to install two synthetic,
restricted trees without a file transfer. For a local file, choose
**More → Solution manager → Import pack**, confirm the import and choose
**Use** on the profile. Both tabs use the same active revision.

- **Ranges**: filter by position or situation, open a spot and tap a hand in
  the 13×13 matrix to read its action frequencies.
- **Preflop**: choose **Train all**, **Opening ranges** (first in),
  **3-betting** (facing an open), or **Facing a 3-bet** (the opener deciding
  whether to fold, call or 4-bet). These filters select situations, not the
  correct action. Only choices available in the active profile are offered.
  Narrow the selection further by seat or exact spot.
- **Unverified** imports: browse ranges read-only or choose **Preview 10
  hands**. Pick an action before seeing the imported frequencies. These are
  estimates, not grades. Previews never save attempts, affect statistics or
  mark a profile verified. No postflop decision data is needed or included.
  To play a specific hand, select **Facing a 3-bet → Hero: BTN → Spot:
  BTN · vs BB 3-bet to 9 BB**, enter `T9s`, then choose **Preview hand**.
  Leave the hand empty for random deals from that chart.

For verified and demo exercises the timer defaults to off. The test prompt list is frozen:
even after restart the app returns to the assessment before exposing solutions.
In a drill use number keys for actions and Enter to advance. **Review** shows
individual answers, status counts, EV coverage, notes, bookmarks and retries.
**Ranges** opens the multi-action matrix, comparison and drawing history.

The synthetic fixture covers all six action types, including SB completion, BB
option, multi-size raises, squeezes, cold 4-bets and shoves. A missing
reach weight means uniform practice within that spot. Boundary drills use
mixed hands and adjacent changes in dominant action. Frequency estimates
score a full vector, while RNG execution uses 100 largest-remainder tickets.
An unsupported near tie is not an error. EV contradictions are flagged,
not graded. An unverified import cannot start scored training.
Drift schema v3 adds immutable session prompts, atomic attempts, saved
filters and complete drawings, keyed to one installed revision.

## Study plan and recovery

- **Home** offers a skippable baseline of up to 20 distinct prompts. A
  completed baseline freezes the prompt buckets and spots for optional
  checkpoints after seven more active days. Only comparable buckets are
  compared. **Contrast drill** requires predictions before revealing either
  answer. Cross-depth comparisons require a common `source.family` as well
  as matching rake, action sizes, roles and tree. The included examples are
  artificial; a positive delta in frequency is not a gain in EV.
- For a locally verified revision, **Daily** draws up to ten due hands,
  ten weak or boundary hands and five exploration hands, then fills shortages
  without replacement. Full drawings due for review are separate. **Review**
  distinguishes same-day correction from later recall. A late start does
  not erase cards. Error → tomorrow; successful scheduled checks advance
  by 3, 7, 14 and then 30 days. Due dates use the recorded local day, not
  elapsed hours. Retention needs two later scheduled successes with the
  last at least seven days after the mistake.
- Scheduler v1 replays completed, revision-pinned attempts and drawings.
  The raw attempt, local day, timestamp, seed, prompt mode, selection reason,
  assistance and confidence are the event log. Switching profiles pauses
  the old queue; it never merges depth or rake histories. Demo sessions
  remain inspectable but never populate the personal queue. An optional
  repair is a separate set, not a way to clear a pending check.
- **More → Backup & restore** uses a private, unencrypted JSON file (32 MiB
  maximum). It includes history, drawings, notes, settings and permitted
  packs. Packs are omitted unless `source.redistributable` or
  `source.personalBackup` is explicitly true. Only set these if licensed.
  Install omitted revisions with identical content on the destination
  before restoring. New real packs require fresh local verification, not
  a flag in the file. Finish pending tests before moving devices.
  Review the counts, save a safety copy, and confirm replacement. The
  operation is transactional, **not a merge**; there is no automatic sync.

## Without solver data

Open **Lessons** for six worked examples and retrieval questions, or
**Maths & equity** from Home or More. Maths tracks each concept
independently of poker profiles. The glossary is under **More**.

The calculator accepts `As Kh` or `A♠ K♥`, an optional flop, turn or river,
and one opposing hand or a range such as `QQ JJ AKs:50`. The 50 is a
percentage for each legal AKs holding. Blocked holdings are removed before
normalization. A tie counts half. Up to 20,000 holding/runout pairs are
enumerated exactly; larger spaces use 20,000 seeded samples in a cancellable
isolate. The displayed uncertainty is a normal approximation, not an exact
confidence bound. The model assumes a showdown without rake or future
betting, not how much equity a player can realize.

## Import a profile

For non-demo data, see [generating private preflop packs](docs/PREFLOP.md).
The optional desktop solver produces **unverified estimates**; it is not
part of the app. Audit a file with `dart run tool/audit_preflop.dart path.json`.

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

For signed ARM64 releases, signing key backups and Obtainium setup, see
[Android distribution](docs/DISTRIBUTION.md). Obtainium needs at least
one published GitHub Release.

Use the stable Flutter SDK with the Android toolchain and/or Linux desktop
toolchain. See `flutter doctor -v`. From the project root:

```sh
flutter pub get
flutter devices
flutter run -d "$DEVICE_ID"
dart format --output=none --set-exit-if-changed lib test integration_test tool
flutter analyze
flutter test
flutter test integration_test/suite_test.dart -d "$DEVICE_ID"
flutter build apk --debug
flutter build linux
```

For the same checks in one pass, `bash tool/check.sh` runs host checks and
generates the sample files; `bash tool/check.sh linux emulator-5576` adds
integration tests and regular builds. Replace the emulator ID with your
own **disposable** test device.

For a cross-device test, `bash tool/transfer.sh emulator-5576` captures a
test-only Android backup via ADB and restores it in a temporary Linux
database. Run this before the ordinary APK build: the integration harness
uses a different entry point. For actual study history use the system
picker under **More → Backup & restore** instead.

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

### Milestone 1 checks

- `flutter analyze` reported no issues. `flutter test` passed 56 tests,
  including hand and combination counts, deterministic deals, EV and
  frequency scoring, the 6-extra/4-missing example, duplicate submission,
  restart recovery, grid gestures and scaled text. Widget tests included
  a 740 × 620 desktop layout and 360 × 800 with 1.4× text.
- Formatting passed. `flutter test integration_test/demo_test.dart` passed
  on both `-d emulator-5576` and `-d linux`, including keyboard actions on
  Linux. Both `flutter build apk --debug` and `flutter build linux` succeeded.
  The Android build emitted a non-blocking Gradle/JDK native-access warning.
- The initial APK reported version 0.1.0+1, minimum API 24 and target API 36.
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

### Milestones 3–5 checks

- The isolated milestone 3 and 4 snapshots passed analysis and all
  330 and 386 tests respectively.
- V1 `bash tool/check.sh`: 84 Dart files formatted without changes,
  no analyzer issues, 413 tests passed. Fixture generation produced
  17 spots at 100 BB and 17 at 200 BB (synthetic revision 2).
- `flutter test integration_test/suite_test.dart -d emulator-5576`:
  **8/8 passed** on Android 16 in airplane mode at 412 × 915. The earlier
  seven-case suite also passed at 360 × 800. All eight passed on Linux with
  `flutter test integration_test/suite_test.dart -d linux` and
  `--dart-define=ANDROID_BACKUP="$PWD/build/qa/v1-android-export.json"`.
  The desktop test restored the actual 153,286-byte Android export,
  including the exact cards, response, bookmark and note.
- The suite covers ten decisions and saved review, profile rollback,
  withholding contrast feedback until both actions and a prediction
  are submitted, baseline → reconstruction → targeted practice, exercise modes,
  restart during a blind test, pack-free maths, weighted equity,
  glossary and backup. Diagnostic and training tests use synthetic
  records; their results do not validate strategic content.
- After integration testing, `flutter build apk --debug` and `flutter build linux`
  rebuilt the ordinary app. The APK at `build/app/outputs/flutter-apk/app-debug.apk`
  installed and cold-launched successfully as **1.0.0+5** (minimum API 24,
  target API 36). In the offline APK, `As Kh` against `QQ JJ AKs:50` on
  `Qh Js 2c` showed 18.76% equity, eight legal opponent combinations and
  7,920 exact outcomes. The Linux release is in `build/linux/x64/release/bundle/`.
  Local verification logs are in `build/qa/v1/` (not source-controlled).

### Preflop pivot checks

- `bash tool/check.sh`: 95 Dart files formatted without changes, no analyzer
  issues, **471 tests passed** (includes the new preview, position-chart
  converter, label and compare-run suites).
- `flutter test integration_test/suite_test.dart -d emulator-5576`:
  **9/9 passed** on Android 16 in airplane mode at 360 × 800; the preflop
  case ran against the bundled demo pack. On Linux the same suite passed
  **9/9** with `--dart-define=PREFLOP_FILE` pointing at the generated
  rake-free pack, and a partial three-spot chart passed the standalone
  preflop case 1/1. The ordinary debug APK was rebuilt, installed and
  cold-launched after the suite.
- The pinned GTOpen run produced `private/gtopen-6-100-nfnd-0-0-r1.json`
  (6-max, 100 BB, no rake, 100 iterations): 35 charts, 5,915 hand entries,
  545,156 bytes. Import round-trip matched all 100 action aggregates
  (maximum absolute difference 3.45e-8, reach 1.10e-7). Model best-response
  gaps were 0.033–0.157 BB per seat; the pack stays `unverified`.
- A 500-iteration rerun (`…-r2.json`) tightened those gaps to
  0.0019–0.0053 BB per seat and changed no reachability among the 5,915
  shared rows, but individual hands still moved by up to ~34 pp and open
  ranges shifted (e.g. BTN 41.99% → 43.26%, SB 52.30% → 47.81%). The
  comparison log is `build/qa/preflop/zero-comparison.log`; stability is
  not verification.
- Logs are in `build/qa/preflop/` (not source-controlled). These checks
  exercise the software, not strategic correctness.

### Manual V1 smoke test

1. In airplane mode, try **Maths & equity** before installing any packs.
   Enter `As Kh` against `QQ JJ AKs:50` on `Qh Js 2c 4d 3h`. Confirm the
   result is labelled exact. Remove the board and check cancellation.
2. Use **Try all exercises · demo**. Switch from 100 BB to 200 BB and
   back, checking the depth label. In **Contrast drill**, choose CO RFI
   and AA. The app must withhold both references until you submit two
   actions and a prediction.
3. Resume a timed drill after backgrounding, then finish it. Check the
   saved responses and a note in **Review**. Reopen a drawing from
   **Ranges**. Confirm that these demo activities do not generate
   personal due counts.
4. On a disposable installation, export a backup. Check that the restore
   preview shows the expected counts and omitted dependencies before
   confirming. Check the same responses and note after reopening.

## Scope and data gaps

- There are **zero verified profiles**. Missing: every table size 4–9 at both
  100 and 200 BB with a 3 BB open, every rake profile and every scenario.
  The first study release requires an authorized, validated 6-max / 100 BB /
  3 BB pack covering UTG, HJ, CO, BTN and SB openings. Casino rake is unknown.
  The synthetic CO grid does not count towards that requirement.
- The original quick demo is deliberately isolated and its scratch drawings
  are temporary. Activate an exercise profile for saved reconstructions.
- The app imports only the internal format. Both the desktop GTOpen exporter
  and the chart converter write that format. A separate HRC adapter still needs an authorized
  export. Keep private exports out of version control (`private/` is ignored).
