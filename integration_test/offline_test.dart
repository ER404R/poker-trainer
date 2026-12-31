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
  testWidgets('Bundled charts auto-install: maths, equity, glossary, backup', (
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
    // First launch auto-installs the bundled rake-free pack: wait for the
    // catalog to fill so the backup round-trip below is deterministic.
    for (var i = 0; i < 200 && (await db.catalog.list()).isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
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
    // The bundled profile survived the round-trip (it is redistributable).
    final profiles = await db.catalog.list();
    expect(profiles, isNotEmpty);
    expect(profiles.map((p) => p.key), contains('gtopen-6-100-nfnd-0-0@2'));
  });
}
