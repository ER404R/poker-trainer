import 'dart:convert';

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
import 'package:poker_trainer/study/library.dart';
import 'package:poker_trainer/study/store.dart';

void main() {
  testWidgets('large streaks fit on Home and Preflop at larger text sizes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final data = jsonDecode(syntheticPack()) as Map;
    data['status'] = 'unverified';
    final raw = jsonEncode(data);
    final key = validatePack(raw).key;
    await StudyStore(db.database)
        .saveSetting('streak:$key', {'current': 1000, 'best': 12345});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(db),
          bundledChartJsonProvider.overrideWithValue(Future.value(raw)),
        ],
        child: const PokerTrainer(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Streak 1000 · Best 12345'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-primary')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('streaks')), findsOneWidget);
    expect(find.text('Streak 1000 · Best 12345'), findsOneWidget);
  });

  for (final (size, scale) in const [
    (Size(360, 800), 1.0),
    (Size(360, 800), 1.4),
    (Size(412, 915), 1.0),
    (Size(740, 620), 1.0),
  ]) {
    testWidgets('Home and the four tabs fit at $size × $scale', (tester) async {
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
      // One primary CTA and one plain chart-identity line. No status chip,
      // no pack-id jargon, no import/manage anywhere.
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
      // The streak belongs to the drill surfaces only: never on the Home
      // landing for a demo pack, and no saved-run resume anywhere.
      expect(find.byKey(const ValueKey('home-streaks')), findsNothing);
      expect(find.textContaining('Resume'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chart-info')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chart-sheet-title')), findsOneWidget);
      await tester.tapAt(const Offset(15, 15));
      await tester.pumpAndSettle();

      // The primary CTA opens the Preflop setup: one endless drill, no
      // exercise, count, study plan or contrast. Demo status shows the
      // demo note and hides personal statistics.
      await tester.tap(find.byKey(const ValueKey('home-primary')));
      await tester.pumpAndSettle();
      expect(find.text('Preflop'), findsWidgets);
      expect(
        find.text('Synthetic demo · not for study or personal statistics'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('launch')), findsOneWidget);
      expect(find.byKey(const ValueKey('focus_Train all')), findsOneWidget);
      expect(find.byKey(const ValueKey('position_all')), findsOneWidget);
      // Advanced sits below the fold in the lazy list: scroll to it.
      final pageScroll = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('advanced')),
        150,
        scrollable: pageScroll,
      );
      expect(find.byKey(const ValueKey('advanced')), findsOneWidget);
      expect(find.text('Study plan'), findsNothing);
      expect(find.text('Contrast drill'), findsNothing);
      expect(find.text('Session options'), findsNothing);
      expect(find.byKey(const ValueKey('streaks')), findsNothing);
      expect(find.text('Postflop'), findsOneWidget);
      expect(find.text('Review'), findsNothing);
      expect(find.text('Preflop'), findsWidgets);
      // The Ranges tab mounts the study library directly.
      await tester.tap(find.text('Ranges'));
      await tester.pumpAndSettle();
      expect(find.byType(StudyLibrary), findsOneWidget);

      // No study tools anywhere on the landing: no Maths, Lessons or
      // Glossary, no More tab, and no Review, Settings or Backup.
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(find.text('Study tools'), findsNothing);
      expect(find.text('Maths & equity'), findsNothing);
      expect(find.text('Lessons'), findsNothing);
      expect(find.text('Glossary'), findsNothing);
      expect(find.text('More'), findsNothing);
      expect(find.text('Settings'), findsNothing);
      expect(find.text('Backup & restore'), findsNothing);
      expect(find.text('How feedback works'), findsNothing);
      expect(find.textContaining('drop actions below 20%'), findsNothing);
      if (size.width > 700) {
        expect(find.byType(NavigationRail), findsOneWidget);
      }
    });
  }
}
