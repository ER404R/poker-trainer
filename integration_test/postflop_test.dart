import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Real postflop assets support hand and range drills', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: const PokerTrainer(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Postflop').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('matchup')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CO vs SB').last);
    await tester.pumpAndSettle();
    Future<void> tap(Key key) async {
      await tester.ensureVisible(find.byKey(key));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }

    await tap(const ValueKey('start'));
    await tap(const ValueKey('action-0'));
    expect(find.byKey(const ValueKey('verdict-banner')), findsOneWidget);
    await tap(const ValueKey('advance'));
    await tap(const ValueKey('back'));
    expect(find.text('Postflop trainer'), findsOneWidget);
    await tap(const ValueKey('mode'));
    await tester.tap(find.text('Range').last);
    await tester.pumpAndSettle();
    await tap(const ValueKey('start'));
    await tap(const ValueKey('adv-band-0'));
    if (find.byKey(const ValueKey('size-question')).evaluate().isNotEmpty) {
      await tap(const ValueKey('adv-size-0'));
    }
    await tap(const ValueKey('check-range'));
    expect(find.byKey(const ValueKey('verdict-banner')), findsOneWidget);
    await tap(const ValueKey('advance'));
    await tap(const ValueKey('back'));
    await tester.pumpAndSettle();
    expect(find.text('Postflop trainer'), findsOneWidget);
    final rows = await db.database
        .customSelect('SELECT key FROM preferences ORDER BY key')
        .get();
    expect(rows.map((row) => row.read<String>('key')), ['streak:postflop:v1']);
  });
}
