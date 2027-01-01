// The endless drill (primary mobile experience): continuous hand cycling,
// instant feedback, single-record taps, countdown with background pause,
// streak rule over more than ten hands, mix-shape verdicts and no-overflow
// at small, scaled and landscape sizes.
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/design.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/endless.dart';
import 'package:poker_trainer/study/question.dart' show HeroCards;

const Timeout kTimeout = Timeout(Duration(seconds: 60));

/// The shipped-shape fixture pack: 19 nodes, six seats, mixed and pure hands.
Pack fixturePack() => validatePack(syntheticPack());

/// Minimal pack for the mix shapes: AA is a true 50/50 tie (no dominant),
/// KK is a removed raise (p = 0), QQ keeps a 20% raise share that must
/// still read correct.
Pack tinyPack() => validatePack('''
{
  "schemaVersion": 1,
  "packId": "endless-tiny",
  "revision": 1,
  "status": "demo",
  "source": {
    "name": "synthetic",
    "attribution": "test",
    "exportDate": "2026-01-01",
    "solverBuild": "test",
    "postflopModel": "test",
    "evConvention": "test",
    "qualityNotes": "test",
    "permittedUse": "test",
    "redistributable": true
  },
  "seats": ["UTG", "HJ", "CO", "BTN", "SB", "BB"],
  "stackMbb": 100000,
  "blindsMbb": [500, 1000],
  "anteMbb": 0,
  "openToMbb": 3000,
  "rake": {"percent": 0, "capMbb": 0, "rule": "none", "dropMbb": 0},
  "tree": "Test tree",
  "nodes": [
    {
      "id": "co-rfi",
      "actor": "CO",
      "history": [["UTG", "fold", 0], ["HJ", "fold", 0]],
      "actions": [{"id": "fold"}, {"id": "raise", "toMbb": 3000}],
      "hands": {
        "AA": {"p": [0.5, 0.5], "evBb": [0, 0], "reach": 1},
        "KK": {"p": [1, 0], "evBb": [0, -0.1], "reach": 1},
        "QQ": {"p": [0.8, 0.2], "reach": 1}
      }
    }
  ]
}
''');

/// One-hand pool: the exclusion of the previous hand empties the pool, so
/// the drill must fall back and keep playing instead of stranding the user.
Pack oneHandPack() => validatePack('''
{
  "schemaVersion": 1,
  "packId": "endless-one",
  "revision": 1,
  "status": "demo",
  "source": {
    "name": "synthetic",
    "attribution": "test",
    "exportDate": "2026-01-01",
    "solverBuild": "test",
    "postflopModel": "test",
    "evConvention": "test",
    "qualityNotes": "test",
    "permittedUse": "test",
    "redistributable": true
  },
  "seats": ["UTG", "HJ", "CO", "BTN", "SB", "BB"],
  "stackMbb": 100000,
  "blindsMbb": [500, 1000],
  "anteMbb": 0,
  "openToMbb": 3000,
  "rake": {"percent": 0, "capMbb": 0, "rule": "none", "dropMbb": 0},
  "tree": "Test tree",
  "nodes": [
    {
      "id": "co-rfi",
      "actor": "CO",
      "history": [["UTG", "fold", 0], ["HJ", "fold", 0]],
      "actions": [{"id": "fold"}, {"id": "raise", "toMbb": 3000}],
      "hands": {
        "AA": {"p": [0.51, 0.49], "evBb": [0, 0], "reach": 1}
      }
    }
  ]
}
''');

final RegExp _streakPattern = RegExp(r'Streak (\d+) · Best (\d+)');

void main() {
  late DemoRepository db;

  setUp(() {
    db = DemoRepository.memory();
    addTearDown(db.close);
  });

  Future<void> pumpDrill(
    WidgetTester tester, {
    required Pack pack,
    int seconds = 0,
    String? node,
    Size size = const Size(360, 800),
    double scale = 1.0,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: trainerTheme(),
          home: EndlessDrill(pack: pack, seconds: seconds, node: node),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Parse the compact top streak line.
  ({int current, int best}) readStreak(WidgetTester tester) {
    final chip = find.byKey(const ValueKey<String>('streak'));
    expect(chip, findsOneWidget);
    final text = tester.widget<Text>(
      find.descendant(of: chip, matching: find.byType(Text)),
    );
    final match = _streakPattern.firstMatch(text.data ?? '');
    expect(match, isNotNull);
    return (
      current: int.parse(match!.group(1)!),
      best: int.parse(match.group(2)!),
    );
  }

  /// Tap an action and return whether the verdict reads correct.
  Future<bool> answer(WidgetTester tester, int action) async {
    await tester.tap(find.byKey(ValueKey<String>('action-$action')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')),
      findsOneWidget,
    );
    final correct = find.text('Correct').evaluate().isNotEmpty;
    expect(find.text('Wrong').evaluate().isNotEmpty, isNot(correct));
    return correct;
  }

  testWidgets('layout, keys, instant feedback and advance at 360×800', (
    tester,
  ) async {
    await pumpDrill(tester, pack: fixturePack());

    // Compact streak top, graphic table, hero cards, pot and call, and
    // neutral action buttons with zero-based keys.
    expect(readStreak(tester), (current: 0, best: 0));
    expect(find.byKey(const ValueKey<String>('endless-table')), findsOneWidget);
    expect(find.byType(HeroCards), findsOneWidget);
    expect(find.textContaining('Pot '), findsWidgets);
    expect(find.byKey(const ValueKey<String>('action-0')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('action-1')), findsOneWidget);

    // No spoilers before answering: no verdict, no bars, no Next.
    expect(find.byKey(const ValueKey<String>('verdict-banner')), findsNothing);
    expect(find.text('Most played'), findsNothing);
    expect(find.byKey(const ValueKey<String>('advance')), findsNothing);

    final correct = await answer(tester, 1);
    expect(find.text(correct ? 'Correct' : 'Wrong'), findsOneWidget);
    expect(find.byKey(const ValueKey('show-ranges')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('advance')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('verdict-banner')), findsNothing);
    expect(find.byKey(const ValueKey<String>('action-0')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('advance')), findsNothing);
  });

  testWidgets('a fast double tap records exactly one decision', (tester) async {
    // The first action is correct on every hand in this fixture.
    await pumpDrill(tester, pack: tinyPack());
    final before = readStreak(tester);
    final button = find.byKey(const ValueKey<String>('action-0'));
    await tester.tap(button);
    await tester.tap(button); // no frame in between: the guard must hold
    await tester.pumpAndSettle();
    expect(find.text('Correct'), findsOneWidget);
    expect(readStreak(tester).current, before.current + 1);
  });

  testWidgets('twelve hands keep the streak rule and never double count', (
    tester,
  ) async {
    // This small pool forces several redraws and includes a guaranteed
    // mistake (raising KK) regardless of the order the hands arrive in.
    await pumpDrill(tester, pack: tinyPack());
    int current = 0, best = 0;
    for (int i = 0; i < 12; i++) {
      final correct = find.text('KK').evaluate().isEmpty;
      expect(await answer(tester, 1), correct);
      current = correct ? current + 1 : 0;
      best = max(best, current);
      expect(readStreak(tester), (
        current: current,
        best: best,
      ), reason: 'hand $i');
      await tester.tap(find.byKey(const ValueKey<String>('advance')));
      await tester.pumpAndSettle();
    }
    expect(best, greaterThan(0), reason: 'the fixture pack mixes hands');
  });

  testWidgets('countdown ticks, pauses in background and reveals on timeout '
      'without recording', (tester) async {
    await pumpDrill(tester, pack: fixturePack(), seconds: 5);
    expect(find.text('5 s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('2 s'), findsOneWidget);

    // Background: the clock stops completely.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('2 s'), findsOneWidget);

    // Resume: the remaining time continues and the timeout reveals.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')),
      findsOneWidget,
    );
    expect(find.text('Time'), findsOneWidget);
    expect(find.text('Wrong'), findsNothing); // no red for a timeout
    expect(find.text('Streak unchanged'), findsOneWidget);
    // Nothing recorded: the streak never moved and the timer is gone.
    expect(readStreak(tester), (current: 0, best: 0));
    expect(find.byKey(const ValueKey<String>('timer')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('show-ranges')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('hero-hand')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('range-close')));
    await tester.pumpAndSettle();
    expect(find.text('Time'), findsOneWidget);
    expect(readStreak(tester), (current: 0, best: 0));

    // Next re-arms the countdown for the new hand.
    await tester.tap(find.byKey(const ValueKey<String>('advance')));
    await tester.pumpAndSettle();
    expect(find.text('5 s'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('verdict-banner')), findsNothing);
  });

  testWidgets('the drill opens as its own route and back pops it', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: trainerTheme(),
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () =>
                      EndlessDrill.push(context, pack: fixturePack()),
                  child: const Text('Open drill'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open drill'));
    await tester.pumpAndSettle();
    expect(find.byType(EndlessDrill), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('action-0')), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Open drill'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('action-0')), findsNothing);
  });

  testWidgets('mix shapes: small share stays correct, tie has no dominant, '
      'removed is red', (tester) async {
    await pumpDrill(tester, pack: tinyPack(), node: 'co-rfi');
    final seen = <String>{};
    for (int i = 0; i < 60 && seen.length < 3; i++) {
      final String hand = <String>[
        for (final String name in <String>['AA', 'KK', 'QQ'])
          if (find.text(name).evaluate().isNotEmpty) name,
      ].single;
      await answer(tester, 1);
      seen.add(hand);
      switch (hand) {
        case 'AA':
          expect(find.text('Correct'), findsOneWidget);
          expect(find.text('Equal mix'), findsOneWidget);
          expect(find.text('Most played'), findsNothing);
          expect(find.text('50%'), findsNWidgets(2));
        case 'KK':
          expect(find.text('Wrong'), findsOneWidget);
          expect(find.byIcon(Icons.cancel), findsOneWidget);
          expect(find.text('You chose Raise to 3 BB'), findsOneWidget);
          expect(find.text('Chart: Fold'), findsOneWidget);
          expect(find.text('0%'), findsNothing);
        case 'QQ':
          expect(find.text('Correct'), findsOneWidget);
          expect(find.text('Less frequent'), findsOneWidget);
          expect(find.text('20%'), findsOneWidget);
          expect(find.text('Most played'), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey<String>('advance')));
      await tester.pumpAndSettle();
    }
    expect(seen, <String>{'AA', 'KK', 'QQ'});
  });

  testWidgets('the hero keeps its earlier opening raise on a 3-bet spot', (
    tester,
  ) async {
    await pumpDrill(tester, pack: fixturePack(), node: 'vs-three');
    // The spot label names the 3-bet and the hero seat keeps its own
    // opening raise visible beside 'You'.
    expect(find.textContaining('vs BTN 3-bet to 9 BB'), findsOneWidget);
    final caption = find.byKey(const ValueKey('spot-caption'));
    expect(
      tester.getTopLeft(caption).dy,
      greaterThan(tester.getBottomLeft(find.byType(HeroCards)).dy),
    );
    expect(tester.widget<Text>(caption).style!.fontWeight, FontWeight.w800);
    expect(
      tester.widget<Text>(find.text('3-bet 9 BB')).style!.color,
      isNot(tester.widget<Text>(find.text('You · Opened 3 BB')).style!.color),
    );
    expect(find.text('You · Opened 3 BB'), findsOneWidget);
    expect(find.text('3-bet 9 BB'), findsOneWidget);
    expect(find.text('Call 6 BB'), findsOneWidget);
    expect(find.textContaining('To call 6 BB'), findsOneWidget);
  });

  testWidgets('a 51/49 hand shows both shares without a dominant play', (
    tester,
  ) async {
    await pumpDrill(tester, pack: oneHandPack());
    for (final action in [0, 1]) {
      expect(await answer(tester, action), isTrue);
      expect(find.text('Nearly even mix'), findsOneWidget);
      expect(find.text('51%'), findsOneWidget);
      expect(find.text('49%'), findsOneWidget);
      expect(find.text('Most played'), findsNothing);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a one-hand pool keeps advancing after the repeat exclusion', (
    tester,
  ) async {
    await pumpDrill(tester, pack: oneHandPack(), node: 'co-rfi');
    expect(find.text('AA'), findsOneWidget);
    await answer(tester, 0);
    await tester.tap(find.byKey(const ValueKey<String>('advance')));
    await tester.pumpAndSettle();
    // The exclusion emptied the pool; the fallback deals the hand again and
    // the drill stays playable.
    expect(find.text('AA'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('action-0')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('verdict-banner')), findsNothing);
  });

  for (final (size, scale) in <(Size, double)>[
    (const Size(360, 800), 1.4),
    (const Size(412, 915), 1.0),
    (const Size(740, 620), 1.0),
    (const Size(800, 360), 1.0),
  ]) {
    testWidgets('no overflow at $size with scale $scale', (tester) async {
      await pumpDrill(tester, pack: fixturePack(), size: size, scale: scale);
      expect(find.byKey(const ValueKey<String>('action-0')), findsOneWidget);
      await answer(tester, 1);
      final banner = find.byKey(const ValueKey<String>('verdict-banner'));
      await tester.ensureVisible(banner);
      await tester.pumpAndSettle();
      final advance = find.byKey(const ValueKey<String>('advance'));
      await tester.ensureVisible(advance);
      await tester.pumpAndSettle();
      await tester.tap(advance);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('action-0')), findsOneWidget);
    });
  }
}
