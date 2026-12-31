// Milestone 3 follow-up (spec §4, §5, §6A): StudyPlayer orchestration over a
// real fixture pack and a real in-memory database. Covers the Question
// callbacks, busy guards, the persisted per-hand clock with background pause,
// timeout skip (never a fold), pause/resume, close-to-save, finish early,
// discard with confirmation, assessment exit rules, unlimited cycling
// (never finishing on exhaustion, per-cycle markers, fixed batch size), the
// single-hand pool extras, the Mode.repair retry contract, summary inspect
// as the study matrix, the shared note dialog and unmount safety.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/catalog.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/history.dart';
import 'package:poker_trainer/study/matrix.dart';
import 'package:poker_trainer/study/player.dart';
import 'package:poker_trainer/study/question.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  late DemoRepository repo;
  late StudyStore store;
  late Pack pack;
  late String profile;
  late List<int> closed;

  setUp(() async {
    repo = DemoRepository.memory();
    store = StudyStore(repo.database);
    pack = validatePack(syntheticPack());
    profile = pack.key;
    closed = <int>[];
    // The store pins runs to an installed demo/verified profile.
    await createCatalog(repo.database).install(pack);
  });

  tearDown(() async {
    await repo.close();
  });

  Spot coRfi() => pack.nodes.firstWhere((s) => s.id == 'co-rfi');

  /// A pure fold row with EVs: raising it is an unsupported mistake outside
  /// the tolerance, used to build review-worthy attempts.
  String pureFoldHand() => coRfi().hands.entries
      .firstWhere(
        (e) =>
            e.value.reachable &&
            e.value.p.length == 2 &&
            e.value.p[0] == 1 &&
            e.value.p[1] == 0 &&
            e.value.evBb != null,
      )
      .key;

  Prompt promptOf(String hand, {Mode mode = Mode.drill, int ticket = 0}) =>
      Prompt(
        node: 'co-rfi',
        hand: hand,
        first: 'K♠',
        second: '7♠',
        ticket: ticket,
        mode: mode,
        reason: 'test',
      );

  Future<Run> startRun({
    Mode mode = Mode.drill,
    int seconds = 0,
    bool unlimited = false,
    List<Prompt>? prompts,
    Json filters = const {},
    int seed = 7,
  }) => store.start(
    profile,
    mode,
    seed,
    prompts ??
        selectPrompts(pack, seed: seed, mode: mode, count: 3, node: 'co-rfi'),
    seconds: seconds,
    unlimited: unlimited,
    filters: filters,
  );

  /// A minimal pack with tiny pools: node 'tiny' has three mixed 50/50 hands
  /// (forces pool exhaustion and cycling) and node 'solo' a single mixed hand
  /// (forces the one-hand extras path). Inserted directly: Catalog.install's
  /// Isolate.run never completes under the fake-async zone inside a test body.
  Future<Pack> installTiny() async {
    final tiny = validatePack(
      jsonEncode({
        'schemaVersion': 1,
        'packId': 'tiny-3',
        'revision': 1,
        'status': 'demo',
        'source': {'name': 'synthetic', 'redistributable': true},
        'seats': ['CO', 'BTN', 'SB', 'BB'],
        'stackMbb': 100000,
        'blindsMbb': [500, 1000],
        'openToMbb': 3000,
        'rake': {'percent': 0, 'capMbb': 0, 'rule': 'none', 'dropMbb': 0},
        'tree': 'tiny pools',
        'nodes': [
          {
            'id': 'tiny',
            'actor': 'CO',
            'history': <List<Object>>[],
            'actions': [
              {'id': 'fold'},
              {'id': 'raise', 'toMbb': 3000},
            ],
            'hands': {
              'AA': {
                'p': [0.5, 0.5],
                'evBb': [0, 0],
                'reach': 1,
              },
              'KK': {
                'p': [0.5, 0.5],
                'evBb': [0, 0],
                'reach': 1,
              },
              'QQ': {
                'p': [0.5, 0.5],
                'evBb': [0, 0],
                'reach': 1,
              },
            },
          },
          {
            'id': 'solo',
            'actor': 'BTN',
            'history': [
              ['CO', 'fold', 0],
            ],
            'actions': [
              {'id': 'fold'},
              {'id': 'raise', 'toMbb': 3000},
            ],
            'hands': {
              'AA': {
                'p': [0.5, 0.5],
                'evBb': [0, 0],
                'reach': 1,
              },
            },
          },
        ],
      }),
    );
    await repo.database.customStatement(
      'INSERT INTO packs (key, pack_id, revision, digest, demo, tree, '
      'seat_count, stack_mbb, installed_utc_ms, source_json, rake_json, '
      "coverage_json, raw, verified) VALUES (?, ?, ?, ?, 1, ?, ?, ?, 0, "
      "'{}', '{}', '{}', ?, 0)",
      [
        tiny.key,
        tiny.id,
        tiny.revision,
        tiny.digest,
        tiny.tree,
        tiny.seats.length,
        tiny.stackMbb,
        tiny.raw,
      ],
    );
    // store.submit grades against the stored node action count, so the node
    // documents must exist too (same shape as Catalog.install writes).
    for (var i = 0; i < tiny.nodes.length; i++) {
      final spot = tiny.nodes[i];
      await repo.database.customStatement(
        'INSERT INTO pack_nodes (pack_key, node_index, node_json) VALUES (?, ?, ?)',
        [
          tiny.key,
          i,
          jsonEncode({
            'id': spot.id,
            'actor': spot.actor,
            'scenario': spot.state.scenario,
            'history': [
              for (final h in spot.history) [h.$1, h.$2, h.$3],
            ],
            'actions': [
              for (final a in spot.actions) [a.$1, a.$2],
            ],
            'hands': {
              for (final e in spot.hands.entries)
                e.key: {
                  'p': e.value.p,
                  'evBb': e.value.evBb,
                  'reach': e.value.reach,
                  'reachable': e.value.reachable,
                },
            },
          }),
        ],
      );
    }
    return tiny;
  }

  Future<void> pumpTinyPlayer(WidgetTester tester, Pack tiny, Run run) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: StudyPlayer(
          pack: tiny,
          run: run,
          store: store,
          onClose: () => closed.add(1),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpPlayer(
    WidgetTester tester,
    Run run, {
    bool settle = true,
    Pack? withPack,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: StudyPlayer(
          pack: withPack ?? pack,
          run: run,
          store: store,
          onClose: () => closed.add(1),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> pressBack(WidgetTester tester) async {
    await tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final target = find.byKey(ValueKey<String>(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('renders the first prompt and submits through the store', (
    tester,
  ) async {
    final run = await startRun();
    await pumpPlayer(tester, run);

    expect(find.byType(Question), findsOneWidget);
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Drill')),
      findsOneWidget,
    );
    expect(find.text('Question 1 / 3'), findsOneWidget);

    await tapKey(tester, 'action-0');
    final saved = (await store.history(profile)).single;
    expect(saved.answers, hasLength(1));
    expect(saved.feedback, isTrue);
    expect(find.byKey(const ValueKey<String>('advance')), findsOneWidget);

    // Next advances the cursor and keeps the run in progress.
    await tapKey(tester, 'advance');
    final after = (await store.history(profile)).single;
    expect(after.index, 1);
    expect(after.finished, isFalse);
    expect(find.text('Question 2 / 3'), findsOneWidget);
    expect(closed, isEmpty);
  });

  testWidgets('streak grows on correct picks and resets on a wrong one', (
    tester,
  ) async {
    // The streak chip is hidden for demo packs (their workspace hides the
    // Best-streak tile), so the streak story runs on a verified profile:
    // simulate documented provenance solely inside this test database, as
    // catalog_test does. A distinct packId keeps it out of the demo fixture's
    // key, which setup already installed.
    final raw = jsonDecode(syntheticPack()) as Map<String, dynamic>;
    raw['packId'] = 'synthetic-verified';
    raw['status'] = 'unverified';
    raw['source'] = {
      'name': 'test-only',
      'attribution': 'test harness',
      'permittedUse': 'unit tests',
      'exportDate': '2026-10-10',
      'solverBuild': 'test',
      'settings': {'openToMbb': 3000, 'flatCallCapMbb': 3000},
      'postflopModel': 'test',
      'evConvention': 'test BB',
      'qualityNotes': 'test only',
      'validationRecord': 'simulated',
      'personalBackup': true,
    };
    final verified = validatePack(jsonEncode(raw));
    // Catalog install/verify run Isolates: outside the fake-async zone.
    await tester.runAsync(() async {
      await createCatalog(repo.database).install(verified);
      await repo.catalog.verify(verified.key, 'Cross-checked every RFI row.');
    });
    // K7s at co-rfi is 70/30 with tied EVs: the raise is correct. The first
    // pure-fold hand's raise is unsupported outside tolerance: wrong.
    final run = await store.start(verified.key, Mode.drill, 7, <Prompt>[
      promptOf('K7s'),
      promptOf('K7s'),
      promptOf(pureFoldHand()),
    ]);
    await pumpPlayer(tester, run, withPack: verified);
    expect(find.text('Streak 0 · local best 0'), findsOneWidget);

    await tapKey(tester, 'action-1'); // K7s raise: correct, +1.
    expect(find.text('Streak 1 · local best 1'), findsOneWidget);
    expect(await store.streakBest(verified.key), 1);
    await tapKey(tester, 'advance');

    await tapKey(tester, 'action-1'); // K7s raise again: correct, +1.
    expect(find.text('Streak 2 · local best 2'), findsOneWidget);
    expect(await store.streakBest(verified.key), 2);
    await tapKey(tester, 'advance');

    await tapKey(tester, 'action-1'); // pure-fold raise: wrong, reset to 0.
    expect(find.text('Streak 0 · local best 2'), findsOneWidget);
    // The personal best survives the miss.
    expect(await store.streakBest(verified.key), 2);
  });

  testWidgets('app bar icons keep the 48dp touch floor', (tester) async {
    final run = await startRun();
    await pumpPlayer(tester, run);
    for (final key in ['saveExit', 'skip', 'finish', 'discard']) {
      final Size size = tester.getSize(find.byKey(ValueKey<String>(key)));
      expect(size.width, greaterThanOrEqualTo(48), reason: key);
      expect(size.height, greaterThanOrEqualTo(48), reason: key);
    }
  });

  testWidgets('manual skip and save on a narrow phone preserves feedback', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpPlayer(tester, await startRun(seconds: 60));
    await tapKey(tester, 'skip');
    final saved = (await store.history(profile)).single;
    expect(saved.answers.single.status, 'skipped');
    expect(saved.answers.single.choice, isNull);
    expect(saved.feedback, isTrue);
    await tapKey(tester, 'saveExit');
    expect(closed, hasLength(1));
  });

  testWidgets('per-hand clock counts down, persists and times out as a skip', (
    tester,
  ) async {
    final run = await startRun(seconds: 2);
    await pumpPlayer(tester, run, settle: false);

    await tester.pump(const Duration(seconds: 1));
    expect((await store.history(profile)).single.remaining, 1);

    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    final saved = (await store.history(profile)).single;
    expect(saved.answers.single.status, 'timeout');
    expect(saved.answers.single.choice, isNull); // never an automatic fold.
    expect(saved.feedback, isTrue);
    expect(find.text('Timed out'), findsWidgets);
  });

  testWidgets('pause stops the clock and resume restarts it', (tester) async {
    final run = await startRun(seconds: 5);
    await pumpPlayer(tester, run, settle: false);

    await tapKey(tester, 'pause');
    expect(
      find.text('Session paused — press Resume to continue.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
    expect((await store.history(profile)).single.remaining, 5);

    await tapKey(tester, 'resume');
    await tester.pump(const Duration(seconds: 1));
    expect((await store.history(profile)).single.remaining, 4);
  });

  testWidgets('background pauses the clock and returning resumes it', (
    tester,
  ) async {
    final run = await startRun(seconds: 5);
    await pumpPlayer(tester, run, settle: false);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 3));
    expect((await store.history(profile)).single.remaining, 5);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect((await store.history(profile)).single.remaining, 4);
  });

  testWidgets('unmounting mid-submit never restarts the clock timer', (
    tester,
  ) async {
    final run = await startRun(seconds: 5, prompts: <Prompt>[promptOf('K7s')]);
    await pumpPlayer(tester, run, settle: false);
    await tester.tap(find.byKey(const ValueKey<String>('action-0')));
    // Replace the root while the submit is in flight: the state disposes
    // mid-guard. pumpAndSettle below hangs if a periodic timer outlives the
    // widget, and the test fails if a disposed state touches setState.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pumpAndSettle();
    expect(find.byType(Question), findsNothing);
  });

  testWidgets('finish early confirms, keeps answers and shows the summary', (
    tester,
  ) async {
    final run = await startRun();
    await pumpPlayer(tester, run);
    await tapKey(tester, 'action-0');

    await tapKey(tester, 'finish');
    expect(find.text('Finish now?'), findsOneWidget);
    await tapKey(tester, 'finishKeep');
    expect(find.text('Finish now?'), findsNothing);
    expect((await store.history(profile)).single.finished, isFalse);

    await tapKey(tester, 'finish');
    await tapKey(tester, 'finishConfirm');
    final saved = (await store.history(profile)).single;
    expect(saved.finished, isTrue);
    expect(saved.answers, hasLength(1)); // answered hand kept.
    expect(find.byType(Summary), findsOneWidget);
    expect(find.byType(Question), findsNothing);
  });

  testWidgets('discard confirms, deletes the run and closes', (tester) async {
    final run = await startRun();
    await pumpPlayer(tester, run);
    await tapKey(tester, 'action-0');

    await tapKey(tester, 'discard');
    await tapKey(tester, 'discardKeep');
    expect(await store.history(profile), hasLength(1));
    expect(closed, isEmpty);

    await tapKey(tester, 'discard');
    await tapKey(tester, 'discardConfirm');
    expect(await store.history(profile), isEmpty);
    expect(closed, hasLength(1));
  });

  testWidgets('back saves and closes a non-assessment run', (tester) async {
    final run = await startRun(seconds: 3);
    await pumpPlayer(tester, run, settle: false);
    await pressBack(tester);
    expect(closed, hasLength(1));
    final saved = (await store.history(profile)).single;
    expect(saved.finished, isFalse); // resumable, not lost.
  });

  testWidgets('assessment cannot leave via back until discard is confirmed', (
    tester,
  ) async {
    final run = await startRun(mode: Mode.test);
    await pumpPlayer(tester, run);
    expect(find.byKey(const ValueKey<String>('hint')), findsNothing);

    await pressBack(tester);
    expect(find.text('Discard session?'), findsOneWidget);
    await tapKey(tester, 'discardKeep');
    expect(closed, isEmpty);
    expect(find.byType(Question), findsOneWidget);

    await pressBack(tester);
    await tapKey(tester, 'discardConfirm');
    expect(closed, hasLength(1));
    expect(await store.history(profile), isEmpty);
  });

  testWidgets('assessment submit advances automatically to the summary', (
    tester,
  ) async {
    final run = await startRun(
      mode: Mode.test,
      prompts: <Prompt>[promptOf('K7s')],
    );
    await pumpPlayer(tester, run);
    await tapKey(tester, 'action-1');
    final saved = (await store.history(profile)).single;
    expect(saved.finished, isTrue);
    expect(find.byType(Summary), findsOneWidget);
  });

  testWidgets('unlimited continuation appends batches without repeats', (
    tester,
  ) async {
    final batch = selectPrompts(
      pack,
      seed: 11,
      mode: Mode.drill,
      count: 2,
      node: 'co-rfi',
      excludeObvious: true,
    );
    final run = await startRun(
      unlimited: true,
      prompts: batch,
      seed: 11,
      filters: const {'node': 'co-rfi', 'excludeObvious': true},
    );
    await pumpPlayer(tester, run);
    expect(find.text('Question 1 · unlimited'), findsOneWidget);

    for (var i = 0; i < 2; i++) {
      await tapKey(tester, 'action-0');
      await tapKey(tester, 'advance');
    }

    final after = (await store.history(profile)).single;
    expect(after.unlimited, isTrue);
    expect(after.finished, isFalse);
    // Exactly one fixed-size batch appended: 2 initial + 2, never doubling.
    expect(after.prompts.length, 4);
    expect(
      {for (final p in after.prompts) p.key}.length,
      after.prompts.length, // no repeats within the cycle.
    );
    expect(find.text('Question 3 · unlimited'), findsOneWidget);
  });

  testWidgets('unlimited cycles instead of finishing on pool exhaustion', (
    tester,
  ) async {
    final tiny = await installTiny();
    final batch = selectPrompts(
      tiny,
      seed: 5,
      mode: Mode.drill,
      count: 2,
      node: 'tiny',
    );
    final run = await store.start(
      tiny.key,
      Mode.drill,
      5,
      batch,
      unlimited: true,
      filters: const {'node': 'tiny'},
    );
    await pumpTinyPlayer(tester, tiny, run);
    expect(find.text('Question 1 · unlimited'), findsOneWidget);

    // Answer all three hands of the tiny pool: the third advance exhausts
    // the cycle and must start a new one, never finish the run.
    for (var i = 0; i < 3; i++) {
      await tapKey(tester, 'action-0');
      await tapKey(tester, 'advance');
    }

    final after = (await store.history(tiny.key)).single;
    expect(after.unlimited, isTrue);
    expect(after.finished, isFalse); // exhaustion never finishes the run.
    // 2 initial + 1 leftover + one fresh cycle batch of 2 (fixed size).
    expect(after.prompts.length, 5);
    final cyclePrompts = after.prompts.skip(3).toList();
    expect(cyclePrompts.first.reason, startsWith('cycle 1 '));
    expect(
      {for (final p in cyclePrompts) p.key}.length,
      cyclePrompts.length, // no repeats within the new cycle.
    );
    expect(find.text('Question 4 · unlimited'), findsOneWidget);
  });

  testWidgets('frequency targets the same hand first, even as the only hand', (
    tester,
  ) async {
    final tiny = await installTiny();
    final run = await store.start(tiny.key, Mode.drill, 5, <Prompt>[
      const Prompt(
        node: 'solo',
        hand: 'AA',
        first: 'A♠',
        second: 'A♦',
        ticket: 0,
        mode: Mode.drill,
        reason: 'test',
      ),
    ]);
    await pumpTinyPlayer(tester, tiny, run);
    await tapKey(tester, 'action-0');

    await tapKey(tester, 'frequency');
    await tapKey(tester, 'extraFinish');

    final runs = await store.history(tiny.key);
    expect(runs, hasLength(2));
    final extra = runs.first;
    expect(extra.mode, Mode.repair);
    // The single mixed hand of the pool is still the first prompt.
    expect(extra.prompts.single.hand, 'AA');
    expect(extra.prompts.single.mode, Mode.frequency);
    expect(find.text('Question 1 / 1'), findsOneWidget);
  });

  testWidgets('practise works when the current hand is the only one', (
    tester,
  ) async {
    final tiny = await installTiny();
    final run = await store.start(tiny.key, Mode.drill, 5, <Prompt>[
      const Prompt(
        node: 'solo',
        hand: 'AA',
        first: 'A♠',
        second: 'A♦',
        ticket: 0,
        mode: Mode.drill,
        reason: 'test',
      ),
    ]);
    await pumpTinyPlayer(tester, tiny, run);
    await tapKey(tester, 'action-0');

    await tapKey(tester, 'practise');
    await tapKey(tester, 'extraFinish');

    final runs = await store.history(tiny.key);
    expect(runs, hasLength(2));
    final extra = runs.first;
    expect(extra.mode, Mode.repair);
    // The current hand is the first (and only) prompt of the drill set.
    expect(extra.prompts.single.hand, 'AA');
    expect(extra.prompts.single.mode, Mode.drill);
    expect(find.text('Question 1 / 1'), findsOneWidget);
  });

  testWidgets('practise queues an extra set that starts when the run ends', (
    tester,
  ) async {
    final run = await startRun(prompts: <Prompt>[promptOf('K7s')]);
    await pumpPlayer(tester, run);
    await tapKey(tester, 'action-1');

    await tapKey(tester, 'practise');
    expect(find.text('Start the extra set?'), findsOneWidget);
    await tapKey(tester, 'extraCancel');
    expect(await store.history(profile), hasLength(1)); // nothing dropped.

    await tapKey(tester, 'practise');
    await tapKey(tester, 'extraQueue');
    expect(find.textContaining('Queued'), findsOneWidget);
    expect(await store.history(profile), hasLength(1));

    await tapKey(tester, 'finish');
    await tapKey(tester, 'finishConfirm');

    final runs = await store.history(profile);
    expect(runs, hasLength(2));
    final original = runs.last;
    expect(original.id, run.id);
    expect(original.finished, isTrue);
    final repair = runs.first;
    expect(repair.mode, Mode.repair);
    expect(repair.prompts, hasLength(5));
    expect(find.byType(Question), findsOneWidget);
    expect(find.text('Question 1 / 5'), findsOneWidget);
    expect(closed, isEmpty);
  });

  testWidgets('finish-and-start begins the repair set immediately', (
    tester,
  ) async {
    final run = await startRun(prompts: <Prompt>[promptOf('K7s')]);
    await pumpPlayer(tester, run);
    await tapKey(tester, 'action-1');

    await tapKey(tester, 'frequency');
    expect(find.text('Start the extra set?'), findsOneWidget);
    await tapKey(tester, 'extraFinish');

    final runs = await store.history(profile);
    expect(runs, hasLength(2));
    expect(runs.first.mode, Mode.repair);
    expect(runs.first.prompts.every((p) => p.mode == Mode.frequency), isTrue);
    // The frequency set targets the current hand first.
    expect(runs.first.prompts.first.hand, 'K7s');
    expect(runs.last.finished, isTrue);
    expect(find.text('Question 1 / 3'), findsOneWidget);
  });

  testWidgets('retry keeps rng and frequency prompts, drills the rest', (
    tester,
  ) async {
    final prompts = <Prompt>[
      promptOf(pureFoldHand()),
      promptOf('K7s', mode: Mode.rng, ticket: 70),
      promptOf('K7s', mode: Mode.frequency),
    ];
    final run = await startRun(prompts: prompts);
    await pumpPlayer(tester, run);

    // One mistake per prompt so the whole set is retry-worthy.
    await tapKey(tester, 'action-1'); // unsupported raise: mistake.
    await tapKey(tester, 'advance');
    await tapKey(tester, 'action-0'); // ticket 70 maps to raise: rng miss.
    await tapKey(tester, 'advance');
    // A complete split is required to submit: set the first slider to 100%,
    // scoring 70 against the 70/30 reference — below the review cut.
    tester.widget<Slider>(find.byType(Slider).first).onChanged!(1);
    await tester.pumpAndSettle();
    await tapKey(tester, 'submit');
    await tapKey(tester, 'advance');
    expect(find.byType(Summary), findsOneWidget);

    // The retry button sits below the fold in the summary list.
    final retry = find.textContaining('Retry');
    await tester.scrollUntilVisible(retry, 240);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    final runs = await store.history(profile);
    expect(runs, hasLength(2));
    final repair = runs.first;
    expect(repair.mode, Mode.repair);
    expect(
      [for (final p in repair.prompts) p.mode],
      <Mode>[Mode.drill, Mode.rng, Mode.frequency],
    );
    expect(find.byType(Question), findsOneWidget);
    expect(find.text('Question 1 / 3'), findsOneWidget);
  });

  testWidgets('bookmark and note actions annotate through the store', (
    tester,
  ) async {
    final run = await startRun(prompts: <Prompt>[promptOf('K7s')]);
    await pumpPlayer(tester, run);
    await tapKey(tester, 'action-1');

    await tapKey(tester, 'bookmark');
    var attempt = (await store.history(profile)).single.answers.single;
    expect(attempt.bookmarked, isTrue);

    await tapKey(tester, 'note');
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'my reasoning');
    await tapKey(tester, 'noteSave');
    attempt = (await store.history(profile)).single.answers.single;
    expect(attempt.note, 'my reasoning');
    // The shared dialog carries no bookmark slot: the flag passes through.
    expect(attempt.bookmarked, isTrue);
  });

  testWidgets('note cancel leaves the stored note unchanged', (tester) async {
    final run = await startRun(prompts: <Prompt>[promptOf('K7s')]);
    await pumpPlayer(tester, run);
    await tapKey(tester, 'action-0');

    await tapKey(tester, 'note');
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'draft');
    await tapKey(tester, 'noteCancel');
    expect(find.byType(TextField), findsNothing);
    final attempt = (await store.history(profile)).single.answers.single;
    expect(attempt.note, isEmpty);
  });

  testWidgets('matrix opens the study matrix route and returns', (
    tester,
  ) async {
    final run = await startRun(prompts: <Prompt>[promptOf('K7s')]);
    await pumpPlayer(tester, run);
    await tapKey(tester, 'action-1');

    await tapKey(tester, 'matrix');
    expect(find.byType(StudyMatrix), findsOneWidget);
    await pressBack(tester);
    expect(find.byType(StudyMatrix), findsNothing);
    expect(find.byType(Question), findsOneWidget);
  });

  testWidgets('summary inspect opens the matrix for the selected hand', (
    tester,
  ) async {
    final run = await startRun(prompts: <Prompt>[promptOf('K7s')]);
    await pumpPlayer(tester, run);
    await tapKey(tester, 'action-0');
    await tapKey(tester, 'finish');
    await tapKey(tester, 'finishConfirm');
    expect(find.byType(Summary), findsOneWidget);

    // Inspect shows the study matrix for the selected hand — never another
    // answer card.
    final inspect = find.text('Inspect');
    await tester.scrollUntilVisible(inspect, 240);
    await tester.tap(inspect);
    await tester.pumpAndSettle();
    final matrix = tester.widget<StudyMatrix>(find.byType(StudyMatrix));
    expect(matrix.hand, 'K7s');
    expect(find.byType(AnswerCard), findsNothing);
  });

  testWidgets('closing after finish calls onClose once and disposes', (
    tester,
  ) async {
    final run = await startRun();
    await pumpPlayer(tester, run);
    await tapKey(tester, 'finish');
    await tapKey(tester, 'finishConfirm');
    await tapKey(tester, 'close');
    expect(closed, hasLength(1));
    // The parent replaces the root; the player disposes without errors.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pumpAndSettle();
  });
}
