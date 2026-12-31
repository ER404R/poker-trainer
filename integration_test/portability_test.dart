import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:poker_trainer/backup/archive.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Portable JSON preserves an exact prompt, choice and note', (
    tester,
  ) async {
    // On Linux, pass an absolute path to the artifact pulled from Android
    // to exercise cross-device restore. Normal CI uses a local round trip.
    const path = String.fromEnvironment('ANDROID_BACKUP');
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final store = StudyStore(db.database);
    final pack = validatePack(syntheticPack());
    final prompts = selectPrompts(pack, seed: 34, mode: Mode.drill, count: 3);
    if (path.isEmpty) {
      await db.catalog.install(pack);
      await db.catalog.activate(pack.key);
      final r = await store.start(pack.key, Mode.drill, 34, prompts);
      final saved = await store.submit(r, const Attempt(choice: 0));
      await store.annotate(saved, 0, 'Transfer fixture ♠', true);
      final bytes = await exportBackup(db.database);
      if (Platform.isAndroid) {
        final file = File('${Directory.systemTemp.path}/portable-demo.json');
        await file.writeAsBytes(bytes, flush: true);
        // ignore: avoid_print
        print('Android transfer artifact ${file.path}: ${bytes.length} bytes');
      }
      await store.discard(saved);
      await restoreBackup(db.database, await previewBackup(bytes));
    } else {
      final bytes = await File(path).readAsBytes();
      await restoreBackup(db.database, await previewBackup(bytes));
      // ignore: avoid_print
      print('Restored Android artifact: ${bytes.length} bytes');
    }
    expect((await db.catalog.list()).single.active, isTrue);
    final r = (await store.history(pack.key)).single;
    expect(r.current.toJson(), prompts.first.toJson());
    expect(r.answers.single.choice, 0);
    expect(r.answers.single.note, 'Transfer fixture ♠');
    expect(r.answers.single.bookmarked, isTrue);
    expect(r.feedback, isTrue);
  });
}
