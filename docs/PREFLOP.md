# Private position ranges

The phone uses one static chart per decision. In a six-seat game there are
five first-in charts (everyone folding to BB ends the hand), 15 charts
responding to a single open, and 15 for the original opener responding to
a single 3-bet. Each chart has up to 169 hand classes. No other player has
called. Squeezes, multiway continuations and postflop decisions are out of
scope for this set.

For example, when BTN opens to 3 BB, SB folds and BB raises to 9 BB,
look up `T9s` in **BTN vs BB 3-bet**, not in **BB vs BTN open**. The first
chart gives BTN's fold/call/4-bet split; the second gives BB's fold/call/3-bet
split. One cannot be inferred from the other. The 4-bet here is to 27 BB.
Do not substitute a chart with different stakes, sizes, stack depth or rake.

## Bundled charts

`assets/bundled/gtopen-6-100-nfnd-0-0-r2.json` ships inside the app: a
500-iteration local GTOpen run (6-max, 100 BB, no rake) — the one chart set
the app trains on. It loads on launch. Its `status` stays `unverified` in
the data, but the app ignores status: continuous play is available from the
first launch. The source block carries the GTOpen attribution
(Apache-2.0) and marks the data redistributable and personal-backup
eligible, unlike the private runs in `private/`. Replacing it means
swapping the asset and bumping the pack revision.

## Enter your own or licensed charts

For a **6-max, 100 BB, no-rake** chart with the exact assumptions above,
enter the percentages in `private/charts.json`. The following is an
**invented format example, not strategy**:

```json
{
  "packId": "my-charts",
  "revision": 1,
  "source": {
    "name": "synthetic",
    "attribution": "Format example only",
    "permittedUse": "Private testing only"
  },
  "ranges": [
    {"opener": "BTN", "hands": {"T9s": [50, 50]}},
    {"opener": "BTN", "defender": "BB", "hands": {"T9s": [20, 30, 50]}},
    {"opener": "BTN", "threeBettor": "BB", "hands": {"T9s": [10, 70, 20]}}
  ]
}
```

In order, the vectors mean **fold/open**, **fold/call/3-bet**, and
**fold/call/4-bet**. Enter each hand once with all its percentages summing
to 100. Missing classes stay unavailable, never automatic folds. Include
only charts you have permission to reproduce for your own use. Keep the
source, attribution and permitted use accurate; use separate files and
pack IDs for different sources. An image or a list of hands to raise alone
is not a complete response chart.

```sh
dart run tool/position_ranges.dart private/charts.json private/my-charts-r1.json
dart run tool/audit_preflop.dart private/my-charts-r1.json
```

The output is for local checks, not an in-app import. Alternatively,
generate all the charts together using the desktop workflow below.

## Generate charts locally

The app does not solve hands. This optional **desktop** workflow produces
real numerical model output, not demo tables. It does **not** establish that
the ranges are correct for a casino. Only the bundled chart ships in
the APK, not the solver or its models.

From the project root on Linux, use the project's Flutter/Dart SDK, recent
Git with `clone --revision`, and a Rust toolchain with Cargo (1.98 or newer).
The first run downloads the [pinned GTOpen source and models](https://github.com/Linusteller/GTOpen/tree/eb3496c8b2cbf376e142d60da10cbaea31c05b74)
and builds its CPU solver with the upstream lockfile under `build/`. Later
runs reuse the checkout. No account, paid API, GPU or hand-history upload.

```sh
flutter pub get
# Arguments: seats, depth BB, iterations, rake basis points, cap milli-BB, revision
# First profile: 6-max, 100 BB, no rake. Revision 1 is a smoke test.
bash tool/gtopen/generate.sh 6 100 100 0 0 1
# Same game with more iterations, saved separately as revision 2.
bash tool/gtopen/generate.sh 6 100 500 0 0 2
dart run tool/audit_preflop.dart private/gtopen-6-100-nfnd-0-0-r2.json
flutter test tool/gtopen/roundtrip_test.dart \
  --dart-define=PACK="$PWD/private/gtopen-6-100-nfnd-0-0-r2.json"
```

Choose **4, 5 or 6 seats**, **100 or 200 BB**, and a confirmed rake and cap.
Use `0 0` for no rake. The first profile is intentionally **rake-free**,
not a match for a raked casino game. A later raked profile should be a new
solve, not a fixed adjustment to the old frequencies. Only no-flop-no-drop
with no extra drop is supported; don't substitute that for another rule.
The game has equal stacks, 0.5/1 blinds, no ante, no limps, flats allowed, and a restricted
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

## Use on the phone

Choose a situation and position in **Preflop**. **Advanced** narrows play
to an exact spot or adds a timer. Choose an action, see the result and
move straight to the next hand. There is no session length or finish screen.
Only current and best streaks persist. A wrong action resets the current
streak. Running out of time reveals the answer without changing the streak.
Older session records are left untouched, not resumed or displayed.

After a correct answer, mistake or timeout, tap **Ranges** to see the dealt
hand highlighted in that exact chart. Use the arrows to compare positions
without changing the opponent or bet sizes. Back returns to the same result;
**Next** deals a new hand. For example, compare J9o first in: the CO folds
and the BTN opens. If no other position faces that same action, there are
no arrows. A greyed-out hand that could not reach a spot is not a fold.

**Nearly even mix** means the two displayed shares are within 45–55% and
not tied. Both actions still count. Suited and offsuit hands keep their
own strategies: no pair of matching ranks in the bundled chart has a
two-way 45–55% mix for both variants at the same spot.

**Ranges** and **Preflop** use the same simplified strategy. Before play,
drop actions below 20% and rescale the remaining weights proportionally.
91/9 becomes 100/0; 80/20 stays 80/20; 55/40/5 becomes about 58/42/0.
Every retained action counts as correct, including either side of a tie.
If a hand no longer opens, it cannot face a subsequent 3-bet as the opener.
Unavailable data stays unavailable. This is a training simplification, not a
new solve: the original asset and numerical checks below remain unchanged.

For the bundled r2 chart, 1,610 of 5,915 hand/spot combinations become
unreachable. Of the 4,305 that remain, 3,708 have one action, 574 have
two and 23 have three. These are counts of hand classes at each spot,
not the distribution of hands dealt in play.

## What gets bigger?

Iterations refine the numbers for a fixed decision tree. They do not append
training history, boards or solver state to the pack. File size may shift
slightly with numeric precision, metadata or branches crossing the export
cutoff. More bet sizes, positions, action sequences or separate games **do**
add rows. Postflop estimates matter to the price of calling preflop, but the
model and its calculations stay on the desktop.

For two revisions of the same solve, compare local stability:

```sh
dart run tool/gtopen/compare.dart \
  private/gtopen-6-100-nfnd-0-0-r1.json \
  private/gtopen-6-100-nfnd-0-0-r2.json
```

The report compares model gaps and opening frequencies. **Moved** measures
how much action probability shifted (half the sum of absolute changes per
hand, averaged by combinations × minimum reach across runs). **Peak** is the
largest individual change among classes with positive reach in both runs;
even a rare hand can move a lot. Different games, spot sets and action orders
are rejected, not silently compared. Stable output can still be biased.

## What to check

1. Compare the printed source RFI percentages with the audit report
   (combo-weighted over 1,326 holdings). Check seats, rake, pot history,
   raise-to targets, hand labels, action order, reach, counts and missing
   branches. `audit_preflop.dart` prints a digest, coverage, verification
   gaps and up to ten sample rows per decision. An exit code of zero only
   certifies **structural validity**. The optional round-trip test validates
   the pack in a disposable database and checks the pack keeps its
   `unverified` status in data (the app ignores status); it then checks
   the complete opening and opponent pairs, checks opener reach
   against each hand's earlier open frequency, and compares every
   reach- and combo-weighted action frequency against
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

## Verification record

Local checks for the first preflop version (logs in `build/qa/preflop/`,
not source-controlled):

- `bash tool/check.sh`: formatting, analysis and 472 host tests passed,
  including the bundled-asset test.
- `integration_test/suite_test.dart`: 9/9 on the Android 16 emulator
  (airplane mode, 360 × 800) and 9/9 on Linux with the rake-free pack via
  `--dart-define=PREFLOP_FILE`; the partial-chart case passed 1/1.
- Signed release `1.0.0-build.12` (arm64, pinned certificate) installed
  and cold-launched on the emulator.
- 500-iteration run `…-r2.json`: model gaps 0.0019–0.0053 BB per seat,
  import round-trip max difference 4.6e-8, zero reachability changes vs
  r1 across 5,915 shared rows; individual hands moved up to ~34 pp.
  Stability is not verification; both packs stay `unverified`.
- Independent cross-check against a free pure-strategy chart set
  (`private/online/CROSSCHECK-SUMMARY.md`): no completely-off scenarios;
  aggregate shares agree within ~1–3 pp; r2 matches better than r1.
