import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:poker_trainer/backup/archive.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';
import 'package:poker_trainer/maths/exercises.dart';
import 'package:poker_trainer/study/store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Offline maths, equity, glossary and sessions-only backup', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final store = StudyStore(db.database);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: const PokerTrainer(),
      ),
    );
    await tester.pumpAndSettle();
    // The shell loads the one bundled chart itself; no install step and no
    // wait loop: the landing is Home with its honest chart line.
    Future<void> tap(String text) async {
      final item = find.text(text).first;
      if (item.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          item,
          150,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await tap('More');
    await tap('Maths & equity');
    await tap('Pot odds');
    await tester.enterText(find.byType(TextField), '0');
    await tap('Check answer');
    expect(find.textContaining('Not quite'), findsOneWidget);
    await tap('All maths drills');
    await tap('Equity calculator');
    await tap('Against a weighted range');
    await tester.enterText(find.byType(TextField).at(1), 'Qh Js 2c 4d 3h');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tap('Calculate equity');
    expect(find.textContaining('Exact ·'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap('Glossary');
    expect(find.text('NLHE'), findsOneWidget);
    final bytes = await exportBackup(db.database);
    await store.saveSetting(mathKey, {'records': []});
    await restoreBackup(db.database, await previewBackup(bytes));
    final data = await store.setting(mathKey);
    expect(validMaths(data), isTrue);
    expect(data['records'], hasLength(1));
    // Sessions and settings survive the round trip; the bundled chart ships
    // with the app and is never part of a backup.
  });
}
