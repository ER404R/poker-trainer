import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/maths/calculator.dart';
import 'package:poker_trainer/maths/exercises.dart';
import 'package:poker_trainer/maths/page.dart';
import 'package:poker_trainer/study/store.dart';

void main() {
  test('§9 worked examples and exact outs', () {
    expect(requiredEquity(100, 50), closeTo(1 / 3, 1e-10));
    expect(requiredFolds(100, 50), closeTo(1 / 3, 1e-10));
    expect(minimumDefence(100, 50), closeTo(2 / 3, 1e-10));
    expect(hitProbability(9, flop: false), closeTo(9 / 46, 1e-10));
    expect(hitProbability(9, flop: true), closeTo(0.34968, 1e-4));
    for (final c in Concept.values) {
      for (int i = 0; i < 80; i++) {
        final q = exercise(c, i);
        expect(q.question, exercise(c, i).question);
        expect(q.accepts(double.parse(q.answer.replaceAll('%', ''))), isTrue);
        expect(q.accepts(q.value + 1), isFalse);
      }
    }
  });
  test('weighted class entry, paste and invalid cards', () {
    expect(parseCards('AsKd, 2♥ 7c'), ['A♠', 'K♦', '2♥', '7♣']);
    expect(parseRange('QQ AKs:25, AKo:50'), {
      'QQ': 1.0,
      'AKs': 0.25,
      'AKo': 0.5,
    });
    for (final bad in ['AA AA', 'AA:NaN', 'Ax', 'KAs', '98o:105']) {
      expect(() => parseRange(bad), throwsFormatException);
    }
    expect(() => parseCards('Xx'), throwsFormatException);
  });
  testWidgets(
    'a wrong maths answer keeps the streak at zero and logs nothing',
    (tester) async {
      final db = DemoRepository.memory();
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [repositoryProvider.overrideWithValue(db)],
          child: const MaterialApp(home: Maths()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pot odds'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '0');
      await tester.tap(find.text('Check answer'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Not quite'), findsOneWidget);
      final store = StudyStore(db.database);
      // The response itself is never persisted; the legacy log stays empty.
      expect(await store.setting(mathKey), isEmpty);
      // Only the streak counter is written, and a wrong answer keeps it at 0.
      final streak = await store.setting('streak:maths:odds');
      expect(streak['current'], 0);
      expect(streak['best'], 0);
    },
  );
  testWidgets('a correct maths answer raises the streak and logs nothing', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: const MaterialApp(home: Maths()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pot odds'));
    await tester.pumpAndSettle();
    // Derive the breakeven equity from the rendered question so the answer
    // is deterministic: call ÷ final pot.
    final question = tester
        .widget<Text>(find.textContaining('The pot is'))
        .data!;
    final match = RegExp(r'pot is (\d+) BB.*Calling costs (\d+) BB')
        .firstMatch(question)!;
    final pot = int.parse(match.group(1)!);
    final bet = int.parse(match.group(2)!);
    await tester.enterText(
      find.byType(TextField),
      (100 * bet / (pot + bet)).toStringAsFixed(2),
    );
    await tester.tap(find.text('Check answer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Correct'), findsOneWidget);
    final store = StudyStore(db.database);
    expect(await store.setting(mathKey), isEmpty);
    final streak = await store.setting('streak:maths:odds');
    expect(streak['current'], 1);
    expect(streak['best'], 1);
  });
  testWidgets('calculator rejects duplicate cards before simulation', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: EquityCalculator()));
    await tester.enterText(find.byType(TextField).last, 'As Qd');
    await tester.tap(find.text('Calculate equity'));
    await tester.pumpAndSettle();
    expect(find.textContaining('cannot repeat'), findsOneWidget);
  });
}
