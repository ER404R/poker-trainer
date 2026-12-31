// Widget tests for the experimental preflop preview route
// (lib/study/preview.dart): the ten-hand cap, the hidden-before-choice
// reveal, a facing 3-bet spot, next/done navigation, the persistent
// 'Unverified · preview only' banner and scroll safety at 360 × 800 with
// scaled text. The route is a pushed Scaffold; nothing is written.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/preview.dart';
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
  Future<void> pumpPreview(
    WidgetTester tester, {
    required List<Prompt> prompts,
    Size size = const Size(360, 800),
    double scale = 1.0,
  }) async {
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
                    builder: (_) =>
                        PreflopPreview(pack: demoPack(), prompts: prompts),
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
    await pumpPreview(
      tester,
      prompts: List<Prompt>.generate(12, (_) => prompt('co-rfi')),
    );

    // Experimental banner throughout and the no-scores note.
    expect(find.text('Unverified · preview only'), findsOneWidget);
    expect(find.textContaining('nothing is saved'), findsOneWidget);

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

    // Pick one legal action: the reference appears, the choice is
    // highlighted, nothing is graded, and the banner stays visible.
    await choose(tester, 'action-1');
    expect(find.text('Reference — K7s'), findsOneWidget);
    expect(find.text('You chose Raise to 3 BB'), findsOneWidget);
    expect(find.text('Fold 70%'), findsOneWidget);
    expect(find.text('Raise to 3 BB 30%'), findsOneWidget);
    expect(find.text('Your choice'), findsOneWidget);
    expect(find.text('Unverified · preview only'), findsOneWidget);
    // No verdict, no score, no EV conclusion anywhere in the preview.
    expect(find.textContaining('In the reference'), findsNothing);
    expect(find.textContaining('Not in the reference'), findsNothing);
    expect(find.text('Error'), findsNothing);
    expect(find.text('Near tie'), findsNothing);
    expect(find.textContaining('EV loss'), findsNothing);

    // The reveal replaces the buttons; a second choice is not possible.
    expect(find.byKey(const ValueKey('action-0')), findsNothing);
    expect(find.text('Reference — K7s').hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('advance')), findsOneWidget);
  });

  testWidgets('facing 3-bet spot shows the real board and a quiet reveal', (
    tester,
  ) async {
    await pumpPreview(tester, prompts: <Prompt>[prompt('vs-three')]);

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

    // Flat call: the reference shows every percentage, the player's choice
    // is highlighted even against a 100% row, and no verdict follows.
    await choose(tester, 'action-1');
    expect(find.text('You chose Call to 9 BB'), findsOneWidget);
    expect(find.text('Fold 0%'), findsOneWidget);
    expect(find.text('Call to 9 BB 0%'), findsOneWidget);
    expect(find.text('Raise to 24 BB 100%'), findsOneWidget);
    expect(find.text('All-in 100 BB 0%'), findsOneWidget);
    expect(find.text('Your choice'), findsOneWidget);
    expect(find.textContaining('In the reference'), findsNothing);
    expect(find.text('Error'), findsNothing);
    expect(find.textContaining('EV loss'), findsNothing);
  });

  testWidgets('next advances hands and done pops the route', (tester) async {
    await pumpPreview(
      tester,
      prompts: <Prompt>[prompt('co-rfi'), prompt('co-rfi'), prompt('co-rfi')],
    );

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
    expect(find.text('Reference — K7s'), findsOneWidget);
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
    await choose(tester, 'done');
    expect(find.text('Open preview'), findsOneWidget);
  });
}
