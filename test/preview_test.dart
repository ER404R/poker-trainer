// Widget tests for the experimental preflop preview route
// (lib/study/preview.dart): the ten-hand cap, the hidden-before-choice
// reveal, a facing 3-bet spot, next/done navigation, the persistent
// 'Unverified · preview only' banner, the verdict banner + streak note and
// scroll safety at 360 × 800 with scaled text. The route is a pushed
// Scaffold; only the personal best streak is written.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/preview.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

Pack demoPack() => validatePack(syntheticPack());

Prompt prompt(String node, {String hand = 'K7s'}) => Prompt(
  node: node,
  hand: hand,
  first: 'K♠',
  second: '7♠',
  ticket: 0,
  mode: Mode.drill,
  reason: 'preview',
);

void main() {
  /// Push the preview route over a host page so route pops are observable.
  /// Returns the isolated database and store so tests can read the streak.
  Future<({DemoRepository db, StudyStore store})> pumpPreview(
    WidgetTester tester, {
    required List<Prompt> prompts,
    Size size = const Size(360, 800),
    double scale = 1.0,
  }) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final store = StudyStore(db.database);
    final pack = demoPack();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                key: const ValueKey<String>('open'),
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => PreflopPreview(
                      pack: pack,
                      prompts: prompts,
                      store: store,
                      packKey: pack.key,
                    ),
                  ),
                ),
                child: const Text('Open preview'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await tester.pumpAndSettle();
    return (db: db, store: store);
  }

  Future<void> choose(WidgetTester tester, String key) async {
    final Finder target = find.byKey(ValueKey<String>(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('cap, board and hidden reference before the choice', (
    tester,
  ) async {
    // Twelve hands supplied: the preview offers about ten.
    final (db: db, store: store) = await pumpPreview(
      tester,
      prompts: List<Prompt>.generate(12, (_) => prompt('co-rfi')),
    );
    final pack = demoPack();

    // Experimental banner throughout and the unscored/streak note.
    expect(find.text('Unverified · preview only'), findsOneWidget);
    expect(find.textContaining('best streak counts'), findsOneWidget);

    // Session progress, hero position, cards, pot, to call, history and the
    // pack depth/rake line.
    expect(find.text('Hand 1 / 10'), findsOneWidget);
    expect(find.textContaining('6-max · 100 BB'), findsOneWidget);
    expect(find.textContaining('No rake'), findsOneWidget);
    expect(find.text('Hero · CO'), findsOneWidget);
    expect(find.text('K♠'), findsOneWidget);
    expect(find.text('7♠'), findsOneWidget);
    expect(find.text('K7s'), findsWidgets);
    expect(find.text('Pot 1.5 BB'), findsOneWidget);
    expect(find.textContaining('To call 1 BB'), findsOneWidget);
    expect(find.text('UTG fold'), findsOneWidget);
    expect(find.text('HJ fold'), findsOneWidget);
    expect(find.text('CO — you'), findsOneWidget);
    for (final String seat in <String>['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB']) {
      expect(find.text(seat), findsOneWidget);
    }
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Dealer'), findsOneWidget);

    // All legal options, neutral, hidden reference before the pick.
    expect(find.byKey(const ValueKey<String>('action-0')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('action-1')), findsOneWidget);
    expect(find.text('Fold'), findsWidgets);
    expect(find.text('Raise to 3 BB'), findsWidgets);
    expect(find.textContaining('Reference —'), findsNothing);
    expect(find.text('Fold 70%'), findsNothing);
    expect(find.text('Your choice'), findsNothing);
    expect(find.byKey(const ValueKey<String>('advance')), findsNothing);

    // Pick one legal action: the verdict banner, the streak note and the
    // reference appear, the choice is highlighted, and the banner stays.
    await choose(tester, 'action-1');
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')),
      findsOneWidget,
    );
    expect(find.text('Correct'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('preview-streak-note')),
      findsOneWidget,
    );
    expect(
      find.text(
        'Unscored preview — unverified chart, counts toward best '
        'streak only',
      ),
      findsOneWidget,
    );
    expect(find.text('You chose Raise to 3 BB'), findsOneWidget);
    expect(find.text('Fold 70%'), findsOneWidget);
    expect(find.text('Raise to 3 BB 30%'), findsOneWidget);
    expect(find.text('Your choice'), findsOneWidget);
    expect(find.text('Unverified · preview only'), findsOneWidget);
    // The correct pick grew the in-memory streak and the stored best.
    expect(find.text('Streak 1 · local best 1'), findsOneWidget);
    expect(await tester.runAsync(() => store.streakBest(pack.key)), 1);
    // No score, no EV conclusion and no old verdict wording anywhere.
    expect(find.textContaining('In the reference'), findsNothing);
    expect(find.textContaining('Not in the reference'), findsNothing);
    expect(find.text('Error'), findsNothing);
    expect(find.text('Near tie'), findsNothing);
    expect(find.textContaining('EV loss'), findsNothing);

    // The reveal replaces the buttons; a second choice is not possible.
    expect(find.byKey(const ValueKey('action-0')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey<String>('advance')), findsOneWidget);
  });

  testWidgets('facing 3-bet spot shows the real board and the wrong verdict', (
    tester,
  ) async {
    final (db: db, store: store) = await pumpPreview(
      tester,
      prompts: <Prompt>[prompt('vs-three')],
    );
    final pack = demoPack();

    expect(find.textContaining('Facing 3-bet'), findsOneWidget);
    expect(find.text('Hero · CO'), findsOneWidget);
    expect(find.text('Pot 13.5 BB'), findsOneWidget);
    expect(find.textContaining('To call 6 BB'), findsOneWidget);
    expect(find.textContaining('Last raise 6 BB'), findsOneWidget);
    expect(find.text('CO raise to 3 BB'), findsOneWidget);
    expect(find.text('BTN raise to 9 BB'), findsOneWidget);
    expect(find.text('CO — you'), findsOneWidget);
    expect(find.text('Fold'), findsWidgets);
    expect(find.text('Call to 9 BB'), findsWidgets);
    expect(find.text('Raise to 24 BB'), findsWidgets);
    expect(find.text('All-in 100 BB'), findsWidgets);

    // Flat call against the 100% raise: the banner says Wrong, the choice
    // stays highlighted and the best streak is untouched by the mistake.
    await choose(tester, 'action-1');
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')),
      findsOneWidget,
    );
    expect(find.text('Wrong'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('preview-streak-note')),
      findsOneWidget,
    );
    expect(find.text('You chose Call to 9 BB'), findsOneWidget);
    expect(find.text('Fold 0%'), findsOneWidget);
    expect(find.text('Call to 9 BB 0%'), findsOneWidget);
    expect(find.text('Raise to 24 BB 100%'), findsOneWidget);
    expect(find.text('All-in 100 BB 0%'), findsOneWidget);
    expect(find.text('Your choice'), findsOneWidget);
    expect(find.text('Streak 0 · local best 0'), findsOneWidget);
    expect(await tester.runAsync(() => store.streakBest(pack.key)), 0);
    expect(find.textContaining('In the reference'), findsNothing);
    expect(find.textContaining('EV loss'), findsNothing);
  });

  testWidgets('next advances hands and done pops the route', (tester) async {
    final (db: db, store: store) = await pumpPreview(
      tester,
      prompts: <Prompt>[prompt('co-rfi'), prompt('co-rfi'), prompt('co-rfi')],
    );
    final pack = demoPack();

    await choose(tester, 'action-0');
    await choose(tester, 'advance');
    expect(find.text('Hand 2 / 3'), findsOneWidget);
    // The reveal resets for the new hand.
    expect(find.textContaining('Reference —'), findsNothing);
    expect(find.text('Your choice'), findsNothing);

    await choose(tester, 'action-0');
    await choose(tester, 'advance');
    expect(find.text('Hand 3 / 3'), findsOneWidget);

    await choose(tester, 'action-0');
    // Three supported folds: the streak and the stored best both grow.
    expect(find.text('Streak 3 · local best 3'), findsOneWidget);
    expect(await tester.runAsync(() => store.streakBest(pack.key)), 3);
    // Last hand: Done replaces Next.
    expect(find.byKey(const ValueKey<String>('done')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('advance')), findsNothing);
    await choose(tester, 'done');

    // The route popped: the host page is visible again.
    expect(find.text('Open preview'), findsOneWidget);
    expect(find.text('Unverified · preview only'), findsNothing);
  });

  testWidgets('scaled text at 360×800 stays scrollable and tappable', (
    tester,
  ) async {
    await pumpPreview(
      tester,
      prompts: <Prompt>[prompt('vs-three')],
      scale: 1.4,
    );
    expect(find.text('Unverified · preview only'), findsOneWidget);
    await choose(tester, 'action-2');
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')),
      findsOneWidget,
    );
    expect(find.text('Correct'), findsOneWidget);
    expect(find.text('Your choice'), findsOneWidget);
    await choose(tester, 'done');
    expect(find.text('Open preview'), findsOneWidget);
  });

  testWidgets('an empty prompt list offers only Done', (tester) async {
    await pumpPreview(tester, prompts: <Prompt>[]);
    expect(find.text('No hands in this preview.'), findsOneWidget);
    expect(find.text('Unverified · preview only'), findsOneWidget);
    await choose(tester, 'done');
    expect(find.text('Open preview'), findsOneWidget);
  });

  testWidgets('missing spots and unreachable hands offer no actions', (
    tester,
  ) async {
    await pumpPreview(
      tester,
      prompts: [
        prompt('missing'),
        prompt('vs-three', hand: '22'),
      ],
    );
    expect(find.text('Spot missing unavailable.'), findsOneWidget);
    expect(find.byKey(const ValueKey('action-0')), findsNothing);
    await choose(tester, 'advance');
    expect(find.text('22 unavailable at this spot.'), findsOneWidget);
    expect(find.byKey(const ValueKey('action-0')), findsNothing);
    // No pick, no reveal: neither verdict banner nor streak note appears.
    expect(find.byKey(const ValueKey('verdict-banner')), findsNothing);
    expect(find.byKey(const ValueKey('preview-streak-note')), findsNothing);
    await choose(tester, 'done');
    expect(find.text('Open preview'), findsOneWidget);
  });
}
