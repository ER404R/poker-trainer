import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/backup/archive.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  late DemoRepository repo;
  final pack = validatePack(syntheticPack());
  setUp(() async {
    repo = DemoRepository.memory();
    await repo.start(101);
    await repo.answer((await repo.history()).single.id, 0, true);
    await repo.catalog.install(pack);
    await repo.catalog.activate(pack.key);
    final store = StudyStore(repo.database);
    final prompts = selectPrompts(pack, seed: 1, mode: Mode.drill, count: 3);
    final run = await store.start(pack.key, Mode.drill, 1, prompts);
    final saved = await store.submit(
      run,
      const Attempt(choice: 0, sure: false),
    );
    await store.annotate(saved, 0, 'check again', true);
    await store.draw(pack.key, 'co-rfi', {
      'AA': [1, 0],
    });
    await store.saveSetting('sound', {'enabled': false});
  });
  tearDown(() => repo.close());
  test('portable JSON reconstructs all references and feedback without trust flags', () async {
    final data = await exportBackup(repo.database);
    final archive = await previewBackup(data);
    expect(archive.packs[pack.key]?.digest, pack.digest);
    await repo.close();
    repo = DemoRepository.memory();
    await restoreBackup(repo.database, archive);
    expect((await repo.catalog.list()).single.active, isTrue);
    expect((await repo.catalog.list()).single.verified, isFalse);
    expect((await repo.history()).single.feedback, isTrue);
    final store = StudyStore(repo.database);
    final run = (await store.history(pack.key)).single;
    expect(run.feedback, isTrue);
    expect(run.answers.single.note, 'check again');
    expect(run.answers.single.bookmarked, isTrue);
    expect((await store.drawings(pack.key)).single.answers['AA'], [1, 0]);
    expect((await store.setting('sound'))['enabled'], isFalse);
  });
  test(
    'restricted pack is omitted and requires matching installed content',
    () async {
      final data = jsonDecode(syntheticPack(depth: 200)) as Json;
      data['source']['redistributable'] = false;
      final restricted = validatePack(jsonEncode(data));
      await repo.catalog.install(restricted);
      final archive = await previewBackup(await exportBackup(repo.database));
      expect(archive.packs.containsKey(restricted.key), isFalse);
      expect(archive.omitted[restricted.key], restricted.digest);
      await repo.close();
      repo = DemoRepository.memory();
      await expectLater(
        restoreBackup(repo.database, archive),
        throwsStateError,
      );
      expect(await repo.catalog.list(), isEmpty);
      await repo.catalog.install(restricted);
      await restoreBackup(repo.database, archive);
      expect(await repo.catalog.list(), hasLength(2));
    },
  );
  test(
    'invalid response, card and future version rejected before changes',
    () async {
      final raw = utf8.decode(await exportBackup(repo.database));
      for (final mutate in <void Function(Json)>[
        (j) => j['version'] = 2,
        (j) => j['demo_sessions'][0]['started_utc_ms'] = 99999999999999999,
        (j) => j['study_runs'].add(j['study_runs'][0]),
        (j) => j['preferences'].add({
          'key': 'maths:v1',
          'value': '{"records":[{}]}',
        }),
        (j) => j['study_runs'][0]['cursor'] = 99,
        (j) => j['demo_prompts'][0]['first_card'] = 'XX',
        (j) => j['study_answers'][0]['response'] = '{}',
        (j) => j['study_runs'][0]['version'] = 4,
        (j) => j['study_answers'][0]['idx'] = 1,
        (j) => j['study_runs'][0]['filters'] = '{"seconds":-1}',
        (j) => j['drawings'][0]['date'] = '2026-02-31',
      ]) {
        final j = jsonDecode(raw) as Json;
        mutate(j);
        await expectLater(
          previewBackup(utf8.encode(jsonEncode(j))),
          throwsFormatException,
        );
      }
      expect(utf8.decode(await exportBackup(repo.database)), raw);
    },
  );
  test(
    'late SQL failure rolls back replaced tables, settings and activation',
    () async {
      final archive = await previewBackup(await exportBackup(repo.database));
      final store = StudyStore(repo.database);
      await store.saveSetting('keep', {'value': 1});
      await repo.catalog.activate(null);
      await repo.database.customStatement(
        "CREATE TRIGGER reject_test BEFORE INSERT ON preferences BEGIN SELECT RAISE(ABORT,'fixture'); END",
      );
      await expectLater(
        restoreBackup(repo.database, archive),
        throwsA(anything),
      );
      expect(await store.setting('keep'), {'value': 1});
      expect((await repo.catalog.list()).single.active, isFalse);
      expect((await repo.history()).single.feedback, isTrue);
    },
  );
}
