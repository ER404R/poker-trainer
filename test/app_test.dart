import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';
import 'package:poker_trainer/ranges/ranges.dart';
import 'package:poker_trainer/training/training.dart';

void main() {
  for (final (size, scale) in const [
    (Size(360, 800), 1.0),
    (Size(360, 800), 1.4),
    (Size(412, 915), 1.0),
    (Size(740, 620), 1.0),
  ]) {
    testWidgets('Demo, matrix, navigation and review at $size × $scale', (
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
      final scope = find.textContaining('No verified solutions');
      if (scale > 1) await tester.scrollUntilVisible(scope, 150);
      expect(scope, findsOneWidget);
      expect(find.textContaining('Remembered later'), findsNothing);
      await tester.tap(find.text('Preflop'));
      await tester.pumpAndSettle();
      expect(find.text('Try all positions · demo'), findsOneWidget);
      expect(find.text('Open a local profile'), findsOneWidget);
      expect(find.text('Postflop'), findsNothing);
      expect(find.text('Maths & equity'), findsNothing);
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      final start = find.byKey(const ValueKey('start'));
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(find.byType(Drill), findsOneWidget);
      expect(find.byKey(const ValueKey('next')), findsNothing);
      expect(find.textContaining('Nearest contrast'), findsNothing);
      if (size.width > 700) {
        expect(find.byType(NavigationRail), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      } else {
        await tester.tap(find.byKey(const ValueKey('fold')));
        await tester.tap(find.byKey(const ValueKey('fold')));
      }
      await tester.pumpAndSettle();
      expect((await db.history()).single.answers, [false]);
      expect(find.textContaining('Nearest contrast'), findsOneWidget);
      final matrix = find.byKey(const ValueKey('matrix'));
      await tester.ensureVisible(matrix);
      await tester.pumpAndSettle();
      await tester.tap(matrix);
      await tester.pumpAndSettle();
      expect(find.byType(Ranges), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('next')));
      await tester.pumpAndSettle();
      expect((await db.history()).single.index, 1);
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.byType(Review), findsOneWidget);
      await tester.tap(find.text('Session #1'));
      await tester.pumpAndSettle();
      expect(find.text('9 questions remaining'), findsOneWidget);
      expect(find.textContaining('You folded'), findsOneWidget);
      expect(find.byKey(const ValueKey('review_matrix_1_1')), findsNothing);
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(find.text('Continue demo'), findsOneWidget);
      final reconstruct = find.byKey(const ValueKey('reconstruct'));
      if (scale > 1) {
        await tester.scrollUntilVisible(reconstruct, 150);
      } else {
        await tester.ensureVisible(reconstruct);
      }
      await tester.pumpAndSettle();
      await tester.tap(reconstruct);
      await tester.pumpAndSettle();
      expect(tester.widget<Ranges>(find.byType(Ranges)).reconstruct, isTrue);
      await tester.tap(find.byKey(const ValueKey('cell_AKs')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('submitButton')));
      await tester.pumpAndSettle();
      expect(find.textContaining('extra 4 combos'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ranges'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reconstruct'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cell_AA')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ranges'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
    });
  }
}
