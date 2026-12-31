# Generating private preflop packs

The app does not solve hands. This optional **desktop** workflow produces
real numerical model output, not demo tables. It does **not** establish that
the ranges are correct for a casino or suitable for grading. No solver code,
model files or generated strategies are shipped in the APK.

## Run a batch

From the project root on Linux, use the project's Flutter/Dart SDK, recent
Git with `clone --revision`, and a Rust toolchain with Cargo (1.98 or newer).
The first run downloads the [pinned GTOpen source and models](https://github.com/Linusteller/GTOpen/tree/eb3496c8b2cbf376e142d60da10cbaea31c05b74)
and builds its CPU solver with the upstream lockfile under `build/`. Later
runs reuse the checkout. No account, paid API, GPU or hand-history upload.

```sh
flutter pub get
# Arguments: seats, depth BB, iterations, rake basis points, cap milli-BB, revision
# Smoke tests ONLY: 500 = 5%, 3000 = 3 BB. Not an assumed casino schedule.
for depth in 100 200; do
  bash tool/gtopen/generate.sh 6 "$depth" 100 500 3000 1 || break
done
dart run tool/audit_preflop.dart private/gtopen-*.json
flutter test tool/gtopen/roundtrip_test.dart \
  --dart-define=PACK="$PWD/private/gtopen-6-100-nfnd-500-3000-r1.json"
```

Choose **4, 5 or 6 seats**, **100 or 200 BB**, and a confirmed rake and cap.
Use `0 0` for no rake. Only no-flop-no-drop with no extra drop is supported;
don't substitute that for another collection rule. The game has equal
stacks, 0.5/1 blinds, no ante, no limps, flats allowed, and a restricted
3 BB → 9 BB → 27 BB → all-in tree. A new rake or depth makes a new profile.
Increase revision for a longer run of the same game, e.g. change `100` iterations
to `500` and revision `1` to `2`. Do not overwrite an installed revision.
The first number is **seats**, not parallelism; set `RAYON_NUM_THREADS`
to adjust the CPU thread limit (default 8).

Each run solves the game once, then exports all openings, decisions facing
one open after folds, and the original opener facing a 3-bet after intervening
folds. At six seats that's up to **5 + 15 + 15 = 35 decisions**, each with
169 classes. It omits unavailable strategies and paths below 0.1% estimated
branch probability. It keeps all actions for included decisions, including
calls, and the actor's class reach relative to the starting distribution.
Zero reach is explicitly unreachable. It does not invent per-action EVs.

The script runs the app's validator before saving to ignored `private/`.
For inspection, use **More → Solution manager** to import the JSON. The
packs are unverified, not demo or verified, and omitted from backups.
Keep the originals private and outside Git. GitHub releases do not deliver
private packs. Use the same file on each device.

## What to check

1. Compare the printed source RFI percentages with the audit report
   (combo-weighted over 1,326 holdings). Check seats, rake, pot history,
   raise-to targets, hand labels, action order, reach, counts and missing
   branches. `audit_preflop.dart` prints a digest, coverage, verification
   gaps and up to ten sample rows per decision. An exit code of zero only
   certifies **structural validity**. The optional round-trip test installs
   the pack into a disposable database, checks that verification is blocked,
   and compares every reach- and combo-weighted action frequency against
   the solver's aggregates with absolute tolerance 0.000001. This checks
   the conversion, not the underlying poker model.
2. Read `source.settings.modelGapsBb`: per-seat best-response gains in BB
   against the other seats' average strategies in this model. **100
   iterations is a smoke test**, not a convergence target. Increase iterations
   and compare gaps, aggregate frequencies and individual boundary hands
   across runs. Even small gaps cannot validate the postflop assumptions.
3. [GTOpen's limitations](https://github.com/Linusteller/GTOpen/blob/eb3496c8b2cbf376e142d60da10cbaea31c05b74/README.md#accuracy-and-limits):
   169 classes with blocker correction, learned heads-up and three-player
   flop values, showdown approximation for four or more, a known bias toward
   too few flat calls, and no multiplayer equilibrium guarantee. Do not treat
   this as solved full-game poker.
4. Before considering a **separate validated revision**, obtain an authorized
   like-for-like reference. Start with six seats, 100 BB and a 3 BB open.
   Check **every** opening aggregate and at least ten representative rows per
   tested node, including mixed actions, raises and EVs when present. Record
   differences, tolerances, solver build, settings, rights and evidence.
   Repeat independently at 200 BB. A mismatched tree or rake is a different
   game, not a validation. The exporter deliberately omits `validationRecord`.

## Independent reference option

For an authorized HRC Pro run, use [cash-game ChipEV settings](https://www.holdemresources.net/docs/cashgame/)
and [advanced tree configuration](https://www.holdemresources.net/docs/tree-config/).
Use the actual blind amounts and convert the BB rake cap to currency. Match
the sizes, flats, stack, collection rule and postflop model as closely as
possible, recording material differences. Check the current rake notice:
for raked ChipEV, use a corrected HRC 4.x build dated 10 December 2026 or
later and re-solve affected older calculations. Use **Hand → Export
Strategies** for [strategy and EV JSON](https://www.holdemresources.net/blog/2023-hrc-v3-release/),
not a settings-only save. HRC output is not the trainer's JSON format.
An authorized sample is needed before implementing that adapter or
assuming any meaning for its units, rounding or action order.
