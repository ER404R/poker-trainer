import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Offline launch: Home, chart sheet and the Preflop CTA', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: const PokerTrainer(),
      ),
    );
    await tester.pumpAndSettle();
    // No network anywhere: the shell loads the bundled chart itself and the
    // landing shows its honest chart line.
    expect(find.text('Poker Trainer'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-primary')), findsOneWidget);
    expect(find.byKey(const ValueKey('chart-info')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chart-info')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chart-sheet-title')), findsOneWidget);
    await tester.tapAt(const Offset(15, 15));
    await tester.pumpAndSettle();
    // The primary CTA opens the Preflop setup.
    await tester.tap(find.byKey(const ValueKey('home-primary')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('launch')), findsOneWidget);
  });
}
