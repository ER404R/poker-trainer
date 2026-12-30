import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';
import 'package:poker_trainer/ranges/ranges.dart';
import 'package:poker_trainer/training/training.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Complete ten decisions offline and revisit them', (
    tester,
  ) async {
    // Keep this test independent of any sessions on a personal device.
    final folder = await Directory.systemTemp.createTemp('poker_test');
    final path = '${folder.path}/demo.sqlite';
    var db = DemoRepository.withPath(path);
    addTearDown(() async {
      await db.close();
      await folder.delete(recursive: true);
    });
    Future<void> launch() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [repositoryProvider.overrideWithValue(db)],
          child: const PokerTrainer(),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> reopen() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await db.close();
      db = DemoRepository.withPath(path);
      await launch();
    }

    Future<void> tap(String key) async {
      final button = find.byKey(ValueKey(key));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await launch();
    await tap('start');
    for (var i = 0; i < 10; i++) {
      if (Platform.isLinux && i < 2) {
        await tester.sendKeyEvent(
          i.isOdd ? LogicalKeyboardKey.digit1 : LogicalKeyboardKey.digit2,
        );
        await tester.pumpAndSettle();
      } else {
        await tap(i.isOdd ? 'fold' : 'raise');
      }
      if (i == 0) {
        final original = (await db.history()).single.prompts.first;
        await reopen();
        await tap('start');
        final restored = tester.widget<Drill>(find.byType(Drill)).session;
        expect(restored.feedback, isTrue);
        expect(restored.prompts.first.first, original.first);
        expect(restored.prompts.first.second, original.second);
        await tap('matrix');
        final range = tester.widget<Ranges>(find.byType(Ranges));
        expect(range.initialHand?.name, original.hand.name);
        await tap('cell_K7s');
        expect(find.textContaining('30%'), findsWidgets);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      if (i == 9) expect(find.text('Finish'), findsOneWidget);
      if (Platform.isLinux && i == 1) {
        await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
        await tester.pumpAndSettle();
      } else {
        await tap('next');
      }
    }
    expect(find.byType(Review), findsOneWidget);
    final session = (await db.history()).single;
    expect(session.finished, isTrue);
    expect(session.answers, List.generate(10, (i) => i.isEven));
    await reopen();
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Review>(find.byType(Review)).sessions.single.answers,
      session.answers,
    );
    await tester.tap(find.text('Session #${session.id}'));
    await tester.pumpAndSettle();
    expect(find.textContaining('EV unavailable'), findsWidgets);
    await tap('review_matrix_${session.id}_0');
    expect(
      tester.widget<Ranges>(find.byType(Ranges)).initialHand?.name,
      session.prompts.first.hand.name,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tap('reconstruct');
    await tap('cell_AA');
    await tap('submitButton');
    expect(find.byKey(const ValueKey('scoreLine')), findsOneWidget);
    await tap('retryButton');
    expect(find.byKey(const ValueKey('submitButton')), findsOneWidget);
    expect((await db.history()).length, 1);
  });
}
