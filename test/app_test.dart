import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';
import 'package:poker_trainer/packs/labels.dart' show chartIdentity;
import 'package:poker_trainer/packs/pack.dart' show validatePack;
import 'package:poker_trainer/packs/providers.dart';
import 'package:poker_trainer/study/history.dart';
import 'package:poker_trainer/study/store.dart';

void main() {
  testWidgets('Settings protects assessment length and preserves filters', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final store = StudyStore(db.database);
    addTearDown(store.dispose);
    final json = syntheticPack();
    final key = 'train:${validatePack(json).key}';
    await store.saveSetting(key, {
      'mode': 'diagnostic',
      'count': 0,
      'actor': 'CO',
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(db),
          bundledChartJsonProvider.overrideWithValue(Future.value(json)),
        ],
        child: const PokerTrainer(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      final label = find.text(text);
      await tester.ensureVisible(label);
      await tester.tap(label);
      await tester.pumpAndSettle();
    }

    await tap('More');
    await tap('Settings');
    expect(find.text('Unlimited'), findsNothing);
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '10')).selected,
      isTrue,
    );
    await tap('25');
    await tap('Save defaults');
    expect(await store.setting(key), {
      'mode': 'diagnostic',
      'count': 25,
      'actor': 'CO',
    });
    await tap('Settings');
    await tap('Reset filters and defaults');
    expect(find.text('Unlimited'), findsOneWidget);
    await tap('Save defaults');
    expect(await store.setting(key), isEmpty);
  });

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
      // Brief §1: Home is one primary CTA and one plain chart-identity line.
      // No status chip, no pack-id jargon, no import/manage anywhere.
      expect(find.text('Poker Trainer'), findsOneWidget);
      expect(find.text('Start a drill'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-primary')), findsOneWidget);
      expect(
        find.text(chartIdentity(validatePack(syntheticPack()))),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('chart-info')), findsOneWidget);
      expect(find.text('Unverified'), findsNothing);
      expect(find.textContaining('unverified'), findsNothing);
      expect(find.text('Import pack'), findsNothing);
      expect(find.byKey(const ValueKey('manage')), findsNothing);
      // The streak chip belongs to the Preflop workspace only: it never
      // leaks into the Home landing.
      expect(find.byKey(const ValueKey('streak-best')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chart-info')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chart-sheet-title')), findsOneWidget);
      await tester.tapAt(const Offset(15, 15));
      await tester.pumpAndSettle();

      // The primary CTA opens the Preflop setup (demo status: the synthetic
      // demo note, no personal statistics).
      await tester.tap(find.byKey(const ValueKey('home-primary')));
      await tester.pumpAndSettle();
      expect(find.text('Preflop'), findsWidgets);
      expect(
        find.text('Synthetic demo · not for study or personal statistics'),
        findsOneWidget,
      );
      // Review opens the Workspace on the Review tab.
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.byType(StudyHistory), findsOneWidget);
      // More carries the honest tiles only: no Solution manager.
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Solution manager'), findsNothing);
      // The More tab leads with the one-word 'Review' tile (plus the nav
      // label of the same name).
      expect(find.text('Review'), findsWidgets);
      final pageScroll = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      final backupTile = find.text('Backup & restore');
      await tester.scrollUntilVisible(backupTile, 150, scrollable: pageScroll);
      expect(backupTile, findsOneWidget);
      // Brief §9: the simplified 'How to read feedback' section with the
      // help sheet link — below the fold in the lazy list, so scroll to it.
      final feedback = find.text('How to read feedback');
      await tester.scrollUntilVisible(feedback, 150, scrollable: pageScroll);
      expect(feedback, findsOneWidget);
      final help = find.byKey(const ValueKey('more-help'));
      await tester.scrollUntilVisible(help, 150, scrollable: pageScroll);
      expect(help, findsOneWidget);
      if (size.width > 700) {
        expect(find.byType(NavigationRail), findsOneWidget);
      }
    });
  }
}
