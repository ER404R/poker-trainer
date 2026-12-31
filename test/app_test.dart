import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';
import 'package:poker_trainer/packs/providers.dart';
import 'package:poker_trainer/study/history.dart';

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
          overrides: [
            repositoryProvider.overrideWithValue(db),
            // rootBundle hangs inside host widget tests: feed the bundled
            // chart through the test seam instead.
            bundledChartJsonProvider.overrideWithValue(
              Future<String>.value(syntheticPack()),
            ),
          ],
          child: const PokerTrainer(),
        ),
      );
      await tester.pumpAndSettle();
      // The landing is Home with the one honest chart line: no import, no
      // solution manager, no profile management anywhere in the shell.
      expect(find.text('Poker Trainer'), findsOneWidget);
      expect(find.byKey(const ValueKey('chart-info')), findsOneWidget);
      expect(find.text('Unverified'), findsOneWidget);
      if (scale > 1) {
        await tester.scrollUntilVisible(find.textContaining('unverified'), 150);
      }
      expect(find.textContaining('unverified'), findsOneWidget);
      expect(find.text('Import pack'), findsNothing);
      expect(find.byKey(const ValueKey('manage')), findsNothing);
      // The streak tile belongs to scored workspace surfaces only: it never
      // leaks into the Home landing.
      expect(find.byKey(const ValueKey('streak-best')), findsNothing);
      // Preflop opens the Workspace on the one bundled chart (demo status:
      // the synthetic demo note, no personal statistics).
      await tester.tap(find.text('Preflop'));
      await tester.pumpAndSettle();
      // The workspace heading plus the nav label both read 'Preflop'.
      expect(find.text('Preflop'), findsWidgets);
      expect(
        find.text('Synthetic demo · not for study or personal statistics'),
        findsOneWidget,
      );
      // Review opens the same Workspace on the Review tab.
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.byType(StudyHistory), findsOneWidget);
      // More carries the honest tiles only: no Solution manager.
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Solution manager'), findsNothing);
      final stats = find.text('Statistics & review');
      if (scale > 1) await tester.scrollUntilVisible(stats, 150);
      expect(stats, findsOneWidget);
      final backupTile = find.text('Backup & restore');
      if (scale > 1) await tester.scrollUntilVisible(backupTile, 150);
      expect(backupTile, findsOneWidget);
      if (size.width > 700) {
        expect(find.byType(NavigationRail), findsOneWidget);
      }
    });
  }
}
