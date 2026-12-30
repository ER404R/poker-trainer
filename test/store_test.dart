import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/catalog.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  late Directory dir;
  late DemoRepository repo;
  late StudyStore store;
  late DateTime clock;
  final pack = validatePack(syntheticPack());
  final key = pack.key;
  final prompts = selectPrompts(pack, seed: 1, mode: Mode.drill, count: 2);
  void open() {
    repo = DemoRepository.withPath('${dir.path}/test.db');
    store = StudyStore(repo.database, now: () => clock);
  }

  setUp(() async {
    clock = DateTime(2026, 12, 31, 23, 59);
    dir = await Directory.systemTemp.createTemp('trainer');
    open();
    await Catalog(repo.database).install(pack);
  });
  tearDown(() async {
    await repo.close();
    await dir.delete(recursive: true);
  });

  test(
    'frozen assessment survives interruption and prevents concurrent training',
    () async {
      final r = await store.start(key, Mode.test, 1, prompts, seconds: 10);
      final second = await store.submit(
        r,
        const Attempt(choice: 0, sure: true),
      );
      expect(second.feedback, isFalse);
      expect(second.index, 1);
      await store.clock(second, 4);
      await repo.close();
      open();
      expect(await store.pendingAssessment(), key);
      final restored = (await store.history(key)).single;
      expect(restored.current.toJson(), prompts.last.toJson());
      expect(restored.remaining, 4);
      expect(restored.answers.single.sure, isTrue);
      await expectLater(
        store.start(key, Mode.drill, 1, prompts),
        throwsStateError,
      );
      clock = clock.add(const Duration(minutes: 2));
      final done = await store.submit(
        restored,
        const Attempt(status: 'timeout'),
      );
      expect(done.finished, isTrue);
      expect(done.answers.map((a) => a.date), ['2026-12-31', '2027-01-01']);
      expect(done.answers.last.choice, isNull);
      expect(await store.pendingAssessment(), isNull);
    },
  );

  test(
    'atomic attempts, feedback, notes, drawings and cursor are durable',
    () async {
      final r = await store.start(key, Mode.drill, 1, prompts);
      const answer = Attempt(choice: 1);
      final saved = await store.submit(r, answer);
      await expectLater(store.submit(r, answer), throwsStateError);
      await expectLater(store.submit(saved, answer), throwsStateError);
      await store.annotate(saved, 0, 'Try again', true);
      await store.draw(key, 'co-rfi', {
        'AA': [0.1, 0.9],
      });
      await store.saveSetting('setup', {'timer': 10});
      await repo.close();
      open();
      final restored = (await store.history(key)).single;
      expect(restored.feedback, isTrue);
      expect(restored.answers.single.note, 'Try again');
      expect(restored.answers.single.bookmarked, isTrue);
      expect((await store.drawings(key)).single.answers['AA'], [0.1, 0.9]);
      expect((await store.setting('setup'))['timer'], 10);
      final advanced = await store.next(restored);
      await expectLater(store.next(restored), throwsStateError);
      expect((await store.finish(advanced)).answers.length, 1);
      expect(await repo.history(), isEmpty);
    },
  );

  test(
    'unlimited extends only at batch end; discard removes all responses',
    () async {
      final r = await store.start(key, Mode.drill, 1, [
        prompts.first,
      ], unlimited: true);
      final first = await store.submit(r, const Attempt(status: 'skipped'));
      await expectLater(store.next(first), throwsStateError);
      final next = await store.next(first, append: [prompts.last]);
      expect(next.current.key, prompts.last.key);
      await store.discard(next);
      expect(await store.history(key), isEmpty);
      expect(
        await repo.database.customSelect('SELECT * FROM study_answers').get(),
        isEmpty,
      );
    },
  );

  test(
    'reject answers outside the exact node action set before commit',
    () async {
      final drill = await store.start(key, Mode.drill, 1, prompts);
      await expectLater(
        store.submit(drill, const Attempt(choice: 42)),
        throwsArgumentError,
      );
      expect((await store.history(key)).single.answers, isEmpty);
      await store.discard(drill);
      final split = await store.start(
        key,
        Mode.frequency,
        1,
        selectPrompts(pack, seed: 1, mode: Mode.frequency, count: 1),
      );
      await expectLater(
        store.submit(split, const Attempt(split: [1.0])),
        throwsArgumentError,
      );
      expect((await store.history(key)).single.answers, isEmpty);
    },
  );

  test('no training for self-declared or unverified packs', () async {
    final raw = jsonDecode(syntheticPack()) as Json;
    raw['status'] = 'unverified';
    raw['packId'] = 'pending';
    final pending = validatePack(jsonEncode(raw));
    await Catalog(repo.database).install(pending);
    await expectLater(
      store.start(pending.key, Mode.test, 1, prompts),
      throwsStateError,
    );
    expect(await store.pendingAssessment(), isNull);
  });
}
