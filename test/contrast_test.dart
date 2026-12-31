// Milestone 4 unit tests for the contrast drill (spec §6A.B "Predict first",
// §6A.C explanation rules, §6F worked examples): pure pair selection and
// grading plus the pushed Material 3 route against the real in-memory
// repository database.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/catalog.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/contrast.dart';
import 'package:poker_trainer/study/engine.dart' show neighbour;
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

Pack fixture({int depth = 100}) => validatePack(syntheticPack(depth: depth));

Spot node(Pack pack, String id) => pack.nodes.singleWhere((s) => s.id == id);

/// Minimal valid pack for contrast cases (spec §7 shape), like match_test.
String customJson({
  String packId = 'custom',
  int stackMbb = 100000,
  String status = 'unverified',
  String? family = 'custom-v1',
  required List<Map<String, dynamic>> nodes,
}) => jsonEncode(<String, dynamic>{
  'schemaVersion': 1,
  'packId': packId,
  'revision': 1,
  'status': status,
  'seats': <String>['CO', 'BTN', 'SB', 'BB'],
  'stackMbb': stackMbb,
  'blindsMbb': <int>[500, 1000],
  'openToMbb': 3000,
  'rake': <String, dynamic>{
    'percent': 0,
    'capMbb': 0,
    'rule': 'none',
    'dropMbb': 0,
  },
  'tree': 'Synthetic test tree',
  'source': <String, dynamic>{'name': 'synthetic', 'family': ?family},
  'nodes': nodes,
});

Map<String, dynamic> rfiNode({
  String id = 'co-rfi',
  String actor = 'CO',
  List<List<dynamic>> history = const <List<dynamic>>[],
  List<Map<String, dynamic>> actions = const <Map<String, dynamic>>[
    <String, dynamic>{'id': 'fold'},
    <String, dynamic>{'id': 'raise', 'toMbb': 3000},
  ],
  required Map<String, dynamic> hands,
}) => <String, dynamic>{
  'id': id,
  'history': history,
  'actor': actor,
  'actions': actions,
  'hands': hands,
};

/// Mirrors the drill's private validity gate: a saved record is only usable
/// when every field the read-only view and the pair rebuild need is present
/// and well-typed. Half-written or malformed settings must never render.
bool validRecord(Json record) {
  bool str(Object? v) => v is String && v.isNotEmpty;
  final Object? answer = record['answer'];
  final Object? grade = record['grade'];
  return str(record['kind']) &&
      str(record['nodeA']) &&
      str(record['nodeB']) &&
      str(record['handA']) &&
      str(record['handB']) &&
      str(record['labelA']) &&
      str(record['labelB']) &&
      str(record['sideA']) &&
      str(record['sideB']) &&
      str(record['packB']) &&
      str(record['status']) &&
      record['timeMs'] is int &&
      answer is Map &&
      answer['actionA'] is int &&
      answer['actionB'] is int &&
      answer['prediction'] is int &&
      grade is Map &&
      grade['actionsCorrect'] is bool &&
      grade['predictionCorrect'] is bool &&
      grade['deltas'] is List;
}

/// A two-pack depth pair: the same node at 100 BB and 200 BB. Verified by
/// default so [comparable] accepts it; the comparison-rules test overrides.
Pack depthPairPack({
  String packId = 'dep',
  int stackMbb = 100000,
  String status = 'verified',
  required List<double> aa,
  List<double>? evAa,
}) => validatePack(
  customJson(
    packId: packId,
    stackMbb: stackMbb,
    status: status,
    nodes: <Map<String, dynamic>>[
      rfiNode(
        hands: <String, dynamic>{
          'AA': <String, dynamic>{'p': aa, 'evBb': ?evAa},
        },
      ),
    ],
  ),
);

void main() {
  group('pair selection', () {
    test('the hand pair is the engine neighbour within the node', () {
      final pack = fixture();
      final spot = node(pack, 'co-rfi');
      final pair = handPair(spot, 'AA');
      expect(pair, isNotNull);
      expect(pair!.kind, ContrastKind.hand);
      expect(pair.handB, neighbour(spot, 'AA'));
      expect(pair.spotA.id, 'co-rfi');
      expect(pair.spotB.id, 'co-rfi');
      expect(pair.sideA, 'AA');
      expect(pair.sideB, pair.handB);
    });

    test('a spot without an eligible neighbour hides the pair', () {
      final pack = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[1, 0],
                },
              },
            ),
          ],
        ),
      );
      expect(handPair(pack.nodes.single, 'AA'), isNull);
    });

    test('depth pairs come from strict matches with both labels', () {
      final a = fixture();
      final b = fixture(depth: 200);
      final pairs = matchedPairList(a, b, kind: ContrastKind.depth);
      expect(pairs, isNotEmpty);
      for (final pair in pairs) {
        expect(pair.kind, ContrastKind.depth);
        expect(pair.spotA.id, pair.spotB.id);
        expect(pair.labelA, contains(a.key));
        expect(pair.labelB, contains(b.key));
        expect(pair.sideA, '100 BB');
        expect(pair.sideB, '200 BB');
      }
      // The worked-example node is present.
      expect(pairs.any((p) => p.spotA.id == 'co-rfi'), isTrue);
    });

    test('position pairs within one pack exclude unmatched spots', () {
      final pack = fixture();
      final pairs = matchedPairList(pack, pack, kind: ContrastKind.position);
      expect(pairs, isNotEmpty);
      // bb-co faces an open plus folds: never its own position partner.
      expect(pairs.any((p) => p.spotA.id == 'bb-co'), isFalse);
      for (final pair in pairs) {
        expect(pair.kind, ContrastKind.position);
        expect(pair.handA, pair.handB);
        expect(pair.sideA, pair.spotA.id);
        expect(pair.sideB, pair.spotB.id);
      }
    });

    test('hands missing on the other side are hidden', () {
      final a = validatePack(
        customJson(
          status: 'verified',
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.6, 0.4],
                },
                'KK': <String, dynamic>{
                  'p': <double>[0.6, 0.4],
                },
              },
            ),
          ],
        ),
      );
      final b = validatePack(
        customJson(
          packId: 'other',
          stackMbb: 200000,
          status: 'verified',
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.35, 0.65],
                },
              },
            ),
          ],
        ),
      );
      final pairs = matchedPairList(a, b, kind: ContrastKind.depth);
      expect(pairs.map((p) => p.handA).toList(), <String>['AA']);
    });

    test('pack labels cannot grant or deny catalog verification; never mix demo and real', () {
      final demo = fixture();
      final verified = depthPairPack(
        packId: 'ver',
        status: 'verified',
        aa: <double>[1, 0],
      );
      final unverified = depthPairPack(
        packId: 'unv',
        status: 'unverified',
        aa: <double>[1, 0],
      );
      expect(comparable(demo, demo), isTrue);
      expect(comparable(verified, verified), isTrue);
      expect(comparable(demo, verified), isFalse);
      expect(comparable(verified, unverified), isTrue);
      expect(comparable(demo, unverified), isFalse);
      // Non-comparable profiles produce no pairs at all.
      expect(matchedPairList(demo, verified), isEmpty);
    });

    test('ties are graded at whole percentage points', () {
      expect(isTie(40.4, 40.2), isTrue); // both round to 40
      expect(isTie(40, 41), isFalse);
      expect(roundedPercent(65.1), 65);
    });
  });

  group('grading', () {
    test('the §6F worked example: 40% and 65% raise rates, +25 points', () {
      final a = depthPairPack(packId: 'ra', aa: <double>[0.6, 0.4]);
      final b = depthPairPack(
        packId: 'rb',
        stackMbb: 200000,
        aa: <double>[0.35, 0.65],
      );
      final pair = matchedPairList(a, b, kind: ContrastKind.depth).single;
      expect(pair.deltaPp, <double>[-25, 25]);
      expect(pair.prediction, ContrastPrediction.raises);

      // Both dominant actions: fold at 100 BB, raise at 200 BB.
      final answer = ContrastAnswer(actionA: 0, actionB: 1, prediction: 1);
      final grade = gradeContrast(pair, answer);
      expect(grade.actionsCorrect, isTrue);
      expect(grade.predictionCorrect, isTrue);
      expect(grade.correct, isTrue);
      expect(grade.raisedA, 40);
      expect(grade.raisedB, 65);
      expect(grade.tie, isFalse);

      // The wrong side and a wrong tie are incorrect.
      expect(
        gradeContrast(
          pair,
          ContrastAnswer(actionA: 0, actionB: 1, prediction: 0),
        ).predictionCorrect,
        isFalse,
      );
      expect(
        gradeContrast(
          pair,
          ContrastAnswer(actionA: 0, actionB: 1, prediction: -1),
        ).predictionCorrect,
        isFalse,
      );
      expect(
        gradeContrast(
          pair,
          ContrastAnswer(actionA: 1, actionB: 0, prediction: 1),
        ).actionsCorrect,
        isFalse,
      );
    });

    test('ties within the stated precision accept the tie answer', () {
      final a = depthPairPack(packId: 'ta', aa: <double>[0.596, 0.404]);
      final b = depthPairPack(
        packId: 'tb',
        stackMbb: 200000,
        aa: <double>[0.598, 0.402],
      );
      final pair = matchedPairList(a, b, kind: ContrastKind.depth).single;
      final grade = gradeContrast(
        pair,
        const ContrastAnswer(actionA: 1, actionB: 1, prediction: -1),
      );
      expect(grade.tie, isTrue);
      expect(grade.predictionCorrect, isTrue);
      expect(
        gradeContrast(
          pair,
          const ContrastAnswer(actionA: 1, actionB: 1, prediction: 0),
        ).predictionCorrect,
        isFalse,
      );
    });

    test(
      'without a raise the question is whether the dominant action changes',
      () {
        // A facing-open node: fold/call only, no raise modelled. A limp call in
        // an unopened pot is invalid, so the open comes first.
        const history = <List<dynamic>>[
          <dynamic>['CO', 'raise', 3000],
        ];
        final actions = <Map<String, dynamic>>[
          <String, dynamic>{'id': 'fold'},
          <String, dynamic>{'id': 'call'},
        ];
        final a = validatePack(
          customJson(
            status: 'verified',
            nodes: <Map<String, dynamic>>[
              rfiNode(
                id: 'btn-open',
                actor: 'BTN',
                history: history,
                actions: actions,
                hands: <String, dynamic>{
                  'AA': <String, dynamic>{
                    'p': <double>[0.7, 0.3],
                  },
                },
              ),
            ],
          ),
        );
        final b = validatePack(
          customJson(
            packId: 'chb',
            stackMbb: 200000,
            status: 'verified',
            nodes: <Map<String, dynamic>>[
              rfiNode(
                id: 'btn-open',
                actor: 'BTN',
                history: history,
                actions: actions,
                hands: <String, dynamic>{
                  'AA': <String, dynamic>{
                    'p': <double>[0.3, 0.7],
                  },
                },
              ),
            ],
          ),
        );
        final pair = matchedPairList(a, b, kind: ContrastKind.depth).single;
        expect(pair.prediction, ContrastPrediction.changes);
        expect(
          gradeContrast(
            pair,
            const ContrastAnswer(actionA: 0, actionB: 1, prediction: 1),
          ).predictionCorrect,
          isTrue,
        );
        expect(
          gradeContrast(
            pair,
            const ContrastAnswer(actionA: 0, actionB: 1, prediction: 0),
          ).predictionCorrect,
          isFalse,
        );
      },
    );

    test(
      'EV is never inferred: missing EV stays null, present EV is a delta',
      () {
        final a = depthPairPack(
          packId: 'ev-a',
          aa: <double>[0.6, 0.4],
          evAa: <double>[-0.1, 0.2],
        );
        final b = depthPairPack(
          packId: 'ev-b',
          stackMbb: 200000,
          aa: <double>[0.35, 0.65],
        );
        final withoutEv = matchedPairList(
          a,
          b,
          kind: ContrastKind.depth,
        ).single;
        expect(
          gradeContrast(
            withoutEv,
            const ContrastAnswer(actionA: 0, actionB: 1, prediction: 1),
          ).evDeltaBb,
          isNull,
        );
        final c = depthPairPack(
          packId: 'ev-c',
          stackMbb: 200000,
          aa: <double>[0.35, 0.65],
          evAa: <double>[-0.3, 0.5],
        );
        final withEv = matchedPairList(a, c, kind: ContrastKind.depth).single;
        final List<double> ev = gradeContrast(
          withEv,
          const ContrastAnswer(actionA: 0, actionB: 1, prediction: 1),
        ).evDeltaBb!;
        expect(ev[0], closeTo(-0.2, 1e-12));
        expect(ev[1], closeTo(0.3, 1e-12));
      },
    );
  });

  group('persistence', () {
    test('keys follow the contrast:<pack.key>:<time> and index shape', () {
      expect(
        contrastSettingKey('synthetic-6-100@1', 42),
        'contrast:synthetic-6-100@1:42',
      );
      expect(
        contrastIndexKey('synthetic-6-100@1'),
        'contrast:synthetic-6-100@1:index',
      );
      expect(nextIndex(<String>['a', 'b'], 'c'), <String>['c', 'a', 'b']);
      expect(nextIndex(<String>['a', 'b'], 'a'), <String>['a', 'b']);
    });

    test('the record carries both revision refs, evidence and status', () {
      final a = depthPairPack(packId: 'rec-a', aa: <double>[0.6, 0.4]);
      final b = depthPairPack(
        packId: 'rec-b',
        stackMbb: 200000,
        aa: <double>[0.35, 0.65],
      );
      final pair = matchedPairList(a, b, kind: ContrastKind.depth).single;
      final record = contrastRecord(
        pair: pair,
        pack: a,
        other: b,
        answer: const ContrastAnswer(actionA: 0, actionB: 1, prediction: 1),
        grade: gradeContrast(
          pair,
          const ContrastAnswer(actionA: 0, actionB: 1, prediction: 1),
        ),
        timeMs: 7,
        index: 0,
      );
      expect(record['packA'], 'rec-a@1');
      expect(record['packB'], 'rec-b@1');
      expect(record['revisionA'], 1);
      expect(record['revisionB'], 1);
      expect(record['status'], 'answered');
      expect(record['evidence'], hasLength(4));
      expect(record['nodeA'], 'co-rfi');
      expect(record['nodeB'], 'co-rfi');
      expect(record['handA'], 'AA');
      expect((record['grade'] as Json)['correct'], isTrue);
    });

    // Mirrors _ContrastDrillState._validRecord: every field the read-only
    // view and pair rebuild need must be present and well-typed after a
    // real encode/decode round trip.
    test(
      'saved record survives encode/decode and passes the validity gate',
      () {
        final pack = fixture();
        final pair = handPair(
          pack.nodes.firstWhere((s) => s.id == 'co-rfi'),
          'AA',
        )!;
        final record = contrastRecord(
          pair: pair,
          pack: pack,
          answer: const ContrastAnswer(actionA: 0, actionB: 1, prediction: -1),
          grade: gradeContrast(
            pair,
            const ContrastAnswer(actionA: 0, actionB: 1, prediction: -1),
          ),
          timeMs: 123,
          index: 0,
        );
        final decoded = jsonDecode(jsonEncode(record)) as Json;
        expect(validRecord(decoded), isTrue, reason: '$decoded');
      },
    );
  });

  group('route', () {
    late DemoRepository repo;
    late Catalog catalog;
    late StudyStore store;
    late Pack pack;
    late List<Profile> profiles;

    setUp(() async {
      repo = DemoRepository.memory();
      catalog = repo.catalog;
      store = StudyStore(repo.database);
      pack = fixture();
      await catalog.install(pack);
      await catalog.install(fixture(depth: 200));
      profiles = await catalog.list();
    });
    tearDown(() => repo.close());

    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.dark()),
          home: ContrastDrill(
            pack: pack,
            profiles: profiles,
            catalog: catalog,
            store: store,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openHandPair(
      WidgetTester tester,
      String spotLabel,
      String hand,
    ) async {
      await tester.tap(find.byKey(const ValueKey('spotSelect')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(spotLabel).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('handSelect')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(hand).last);
      await tester.pumpAndSettle();
    }

    /// Waits for real async work (the isolate behind [Catalog.load], the
    /// store futures behind [_refreshPrevious]) to finish: fake-async pumps
    /// alone never settle it. Keeps widget tests fast and deterministic.
    Future<void> waitFor(WidgetTester tester, bool Function() cond) async {
      for (var i = 0; i < 300; i++) {
        if (cond()) return;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      fail('condition never met');
    }

    testWidgets('renders at 360x800 and leaks nothing before submission', (
      tester,
    ) async {
      await pump(tester);
      expect(tester.takeException(), isNull);
      await openHandPair(tester, 'CO · RFI', 'AA');
      expect(find.byKey(const ValueKey('sideAHeader')), findsOneWidget);
      expect(find.byKey(const ValueKey('contrastSubmit')), findsOneWidget);
      // No frequencies, references or EV before the prediction is submitted.
      expect(find.textContaining('Reference —'), findsNothing);
      expect(find.byKey(const ValueKey('evRow')), findsNothing);
      expect(find.byKey(const ValueKey('deltaRow_0')), findsNothing);
    });

    testWidgets('submit grades, reveals deltas with both labels and saves', (
      tester,
    ) async {
      await pump(tester);
      await openHandPair(tester, 'CO · RFI', 'AA');
      await tester.tap(find.byKey(const ValueKey('actionA')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fold').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('actionB')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Raise to 3 BB').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Same rounded %'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('contrastSubmit')));
      // The save runs on the real event loop; wait for the reveal to render.
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('deltaRow_0')).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      // The reveal shows exact references and signed deltas for both sides.
      expect(find.byKey(const ValueKey('deltaRow_0')), findsOneWidget);
      expect(find.textContaining('Reference —'), findsWidgets);
      final String delta = tester
          .widget<Text>(find.byKey(const ValueKey('deltaRow_0')))
          .data!;
      expect(delta, contains('pp'));
      expect(delta, contains('→'));

      // Saved separately from ordinary session stats, under the time key.
      final index = await store.setting(contrastIndexKey(pack.key));
      final keys = (index['keys'] as List).cast<String>();
      expect(keys, hasLength(1));
      expect(
        keys.single,
        matches(RegExp('^contrast:${RegExp.escape(pack.key)}:\\d+\$')),
      );
      final record = await store.setting(keys.single);
      expect(record['status'], 'answered');
      expect(record['packA'], pack.key);
      expect(record['evidence'], hasLength(4));
      expect(record['grade']['actionsCorrect'], isNotNull);
      // Ordinary session stats stay empty: no run was created.
      expect(await store.history(pack.key), isEmpty);
    });

    testWidgets('previous contrasts reopen read-only from the index', (
      tester,
    ) async {
      await pump(tester);
      await openHandPair(tester, 'CO · RFI', 'AA');
      await tester.tap(find.byKey(const ValueKey('actionA')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fold').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('actionB')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Raise to 3 BB').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Same rounded %'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('contrastSubmit')));
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('deltaRow_0')).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      // The reveal is tall at 360 × 800: bring the button into view first.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('newContrast')),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const ValueKey('newContrast')));
      await tester.pumpAndSettle();
      // Diagnostic: the setup must render first; then the revisiting list,
      // whose index read runs on the real event loop.
      await waitFor(
        tester,
        () =>
            find.text('Compare with (position / depth)').evaluate().isNotEmpty,
      );
      await waitFor(
        tester,
        () => find.text('Previous contrasts').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('previous_0')));
      await tester.pumpAndSettle();
      expect(find.text('Saved contrast'), findsOneWidget);
      expect(find.byKey(const ValueKey('contrastSubmit')), findsNothing);
      expect(find.byKey(const ValueKey('recordClose')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('depth contrasts pair through a selected comparable profile', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('compareProfile')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('synthetic-6-200@2'));
      // Loading can complete between frames; wait for the user-visible result.
      await waitFor(
        tester,
        () => tester
            .widget<SegmentedButton<ContrastKind>>(
              find.byKey(const ValueKey('kindSelect')),
            )
            .segments
            .firstWhere((s) => s.value == ContrastKind.depth)
            .enabled,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Depth'));
      await tester.pumpAndSettle();
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('pair_0')).evaluate().isNotEmpty,
      );
      expect(find.byKey(const ValueKey('pair_0')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pair_0')));
      await tester.pumpAndSettle();
      // Depth sides are labelled by stack depth inside the prediction
      // segments, not by hand names.
      expect(find.textContaining('100 BB raises more'), findsOneWidget);
      expect(find.textContaining('200 BB raises more'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('sideAHeader'))).data,
        contains('synthetic-6-100@2'),
      );
      await tester.tap(find.text('200 BB raises more'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('unverified profiles stay out of the comparison list', (
      tester,
    ) async {
      final Json raw = jsonDecode(syntheticPack()) as Json;
      raw['status'] = 'unverified';
      raw['packId'] = 'pending';
      // Real async: the install runs isolates that fake-async never settles.
      await tester.runAsync(() async {
        await catalog.install(validatePack(jsonEncode(raw)));
        profiles = await catalog.list();
      });
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('compareProfile')));
      await tester.pumpAndSettle();
      expect(find.textContaining('pending@1'), findsNothing);
      expect(find.textContaining('synthetic-6-100@2'), findsWidgets);
    });
  });
}
