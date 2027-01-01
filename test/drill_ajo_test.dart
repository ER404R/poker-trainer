import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/design.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/providers.dart';
import 'package:poker_trainer/study/endless.dart';
import 'package:poker_trainer/study/matrix.dart';
import 'package:poker_trainer/study/question.dart';
import 'package:poker_trainer/study/range_explorer.dart';

void main() {
  const node = 'SB-vs-BTN-3000';
  late Pack pack;

  setUpAll(() async {
    final container = ProviderContainer(
      overrides: [
        bundledChartJsonProvider.overrideWithValue(
          File(kBundledChartAsset).readAsString(),
        ),
      ],
    );
    addTearDown(container.dispose);
    pack = await container.read(chartProvider.future);
  });

  testWidgets('J9o on the opening chart changes from CO fold to BTN raise', (
    tester,
  ) async {
    final co = pack.nodes.singleWhere((s) => s.id == 'CO-rfi');
    await tester.pumpWidget(
      MaterialApp(
        theme: trainerTheme(),
        home: RangeExplorer(pack: pack, spot: co, hand: 'J9o'),
      ),
    );
    void expectHand(String position, String action) {
      final matrix = tester.widget<StudyMatrix>(find.byType(StudyMatrix));
      expect(matrix.spot.actor, position);
      expect(find.byKey(const ValueKey('hero_highlight_J9o')), findsOneWidget);
      expect(find.text(action), findsOneWidget);
    }

    expectHand('CO', 'Fold 100%');
    await tester.tap(find.byKey(const ValueKey('next-position')));
    await tester.pumpAndSettle();
    expectHand('BTN', 'Raise to 3 BB 100%');
    await tester.tap(find.byKey(const ValueKey('previous-position')));
    await tester.pumpAndSettle();
    expectHand('CO', 'Fold 100%');
  });

  testWidgets('J9o facing a BB 3-bet: BTN folds but CO never opened', (
    tester,
  ) async {
    final btn = pack.nodes.singleWhere(
      (s) => s.id == 'BTN-vs-BTN-3000-vs-BB-9000',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: trainerTheme(),
        home: RangeExplorer(pack: pack, spot: btn, hand: 'J9o'),
      ),
    );
    expect(find.text('Fold 100%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('previous-position')));
    await tester.pumpAndSettle();
    expect(find.text('CO does not open J9o.'), findsOneWidget);
    expect(find.text('Fold 100%'), findsNothing);
    expect(find.byKey(const ValueKey('hero_highlight_J9o')), findsOneWidget);
  });

  testWidgets('SB AJo vs BTN 3 BB: fold is wrong, call and raise are valid', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    // Restrict the deal, not the strategy: use the actual bundled AJo row.
    final spot = pack.nodes.singleWhere((s) => s.id == node);
    final allHands = Map.of(spot.hands);
    addTearDown(() => spot.hands.addAll(allHands));
    spot.hands.removeWhere((name, _) => name != 'AJo');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: trainerTheme(),
          home: EndlessDrill(pack: pack, node: node),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final (choice, verdict) in [
      ('Fold', 'Wrong'),
      ('Call 2.5 BB', 'Correct'),
      ('Raise to 9 BB', 'Correct'),
    ]) {
      final deal = tester.widget<HeroCards>(find.byType(HeroCards)).prompt;
      expect(deal.hand, 'AJo');
      expect(deal.first.substring(1), isNot(deal.second.substring(1)));
      expect(find.text('SB · vs BTN open to 3 BB'), findsOneWidget);
      final ranges = find.byKey(const ValueKey('show-ranges'));
      expect(ranges, findsNothing);
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
      expect(find.text(verdict), findsOneWidget);
      expect(find.text('You chose $choice'), findsOneWidget);
      if (choice == 'Fold') expect(find.text('Valid actions'), findsOneWidget);
      expect(find.text('24%'), findsOneWidget);
      expect(find.text('76%'), findsOneWidget);
      final streak = tester.widget<Text>(find.textContaining('Streak ')).data;
      await tester.tap(ranges);
      await tester.pumpAndSettle();
      StudyMatrix chart() =>
          tester.widget<StudyMatrix>(find.byType(StudyMatrix));
      expect(chart().spot.id, node);
      expect(chart().hand, 'AJo');
      expect(chart().spot.hands['AJo']!.p.first, 0);
      await tester.tap(find.byKey(const ValueKey('next-position')));
      await tester.pumpAndSettle();
      expect(chart().spot.id, 'BB-vs-BTN-3000');
      expect(chart().hand, 'AJo');
      await tester.tap(find.byKey(const ValueKey('range-close')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<HeroCards>(find.byType(HeroCards)).prompt,
        same(deal),
      );
      expect(find.text(verdict), findsOneWidget);
      expect(find.text(streak!), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }
  });
}
