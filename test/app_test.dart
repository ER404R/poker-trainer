import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';

void main() {
  for (final (size, scale) in const [
    (Size(360, 800), 1.0),
    (Size(360, 800), 1.4),
    (Size(412, 915), 1.0),
    (Size(740, 620), 1.0),
  ]) {
    testWidgets('Home landing and navigation at $size × $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final db = DemoRepository.memory();
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [repositoryProvider.overrideWithValue(db)],
          child: const PokerTrainer(),
        ),
      );
      await tester.pumpAndSettle();
      // rootBundle hangs inside host widget tests, so the bundled install
      // never completes here: the landing is the no-active-profile Home with
      // its import call to action.
      final scope = find.textContaining('No profiles installed yet');
      if (scale > 1) await tester.scrollUntilVisible(scope, 150);
      expect(scope, findsOneWidget);
      expect(find.textContaining('Remembered later'), findsNothing);
      expect(find.byKey(const ValueKey('manage')), findsOneWidget);
      // The demo surface is gone from Home.
      expect(find.text('Try all positions · demo'), findsNothing);
      expect(find.text('Start demo · 10 hands'), findsNothing);
      expect(find.text('View demo profile'), findsNothing);
      // The streak tile belongs to scored workspace surfaces only: it never
      // leaks into the no-profile legacy landing.
      expect(find.byKey(const ValueKey('streak-best')), findsNothing);
      // Every tab except More lands on Home without an active profile.
      await tester.tap(find.text('Preflop'));
      await tester.pumpAndSettle();
      expect(find.text('Poker Trainer'), findsOneWidget);
      expect(find.text('Open a local profile'), findsNothing);
      expect(find.text('Try all positions · demo'), findsNothing);
      expect(find.text('Start demo · 10 hands'), findsNothing);
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.text('Poker Trainer'), findsOneWidget);
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Solution manager'), findsOneWidget);
      expect(find.text('Demo profile'), findsNothing);
      if (size.width > 700) {
        expect(find.byType(NavigationRail), findsOneWidget);
      }
    });
  }
}
