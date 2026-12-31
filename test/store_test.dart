import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  late Directory dir;
  late DemoRepository repo;
  late StudyStore store;
  StudyStore? liveStore;
  late DateTime clock;
  final pack = validatePack(syntheticPack());
  final key = pack.key;
  final prompts = selectPrompts(pack, seed: 1, mode: Mode.drill, count: 2);
  Future<void> open() async {
    // Each store owns one ephemeral practice database: dispose the previous
    // one before the next store can create its own, and at teardown.
    await liveStore?.dispose();
    repo = DemoRepository.withPath('${dir.path}/test.db');
    store = StudyStore(repo.database, now: () => clock);
    liveStore = store;
  }

  setUp(() async {
    clock = DateTime(2026, 12, 31, 23, 59);
    dir = await Directory.systemTemp.createTemp('trainer');
    await open();
  });
  tearDown(() async {
    await store.dispose();
    await repo.close();
    await dir.delete(recursive: true);
  });

  test('simultaneous panel and setup changes preserve each other', () async {
    final train = 'train:$key';
    await store.saveSetting(train, {'seconds': 10});
    await Future.wait([
      store.mergeSetting(train, {'moreOpen': true}),
      store.mergeSetting(train, {'actor': 'CO', 'seconds': 30}),
    ]);
    expect(await store.setting(train), {
      'moreOpen': true,
      'actor': 'CO',
      'seconds': 30,
    });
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
      await open();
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
      await open();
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

  test('reject malformed answers before commit', () async {
    final drill = await store.start(key, Mode.drill, 1, prompts);
    await expectLater(
      store.submit(drill, const Attempt(choice: -1)),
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
    // A split must be finite, within 0..1 and sum to 1: shape only, since
    // the chart ships with the app and the store never re-reads it.
    await expectLater(
      store.submit(split, const Attempt(split: [-0.5, 1.5])),
      throwsArgumentError,
    );
    await expectLater(
      store.submit(split, const Attempt(split: [0.5, 0.7])),
      throwsArgumentError,
    );
    expect((await store.history(key)).single.answers, isEmpty);
  });

  test('practice runs are ephemeral: nothing reaches the persistent db, '
      'settings and best streak still persist', () async {
    // A negative id before any practice run finds nothing, not a crash.
    expect(await store.history(key, id: -99), isEmpty);
    // The shared start validation applies to practice too.
    await expectLater(
      store.start(
        key,
        Mode.test,
        1,
        prompts,
        unlimited: true,
        filters: {'practice': true},
      ),
      throwsArgumentError,
    );

    final r = await store.start(
      key,
      Mode.drill,
      1,
      prompts,
      seconds: 10,
      filters: {'practice': true},
    );
    expect(r.id, lessThan(0));
    expect(r.filters['practice'], isTrue);
    // Same answer validation and stale guards as a scored run.
    await expectLater(
      store.submit(r, const Attempt(choice: -1)),
      throwsArgumentError,
    );
    await expectLater(
      store.submit(r, const Attempt(split: [0.5])),
      throwsArgumentError,
    );
    final saved = await store.submit(r, const Attempt(choice: 1));
    expect(saved.feedback, isTrue);
    await expectLater(
      store.submit(saved, const Attempt(choice: 0)),
      throwsStateError,
    );
    // Clock and annotations flow through the negative id (player flow).
    await store.clock(saved, 4);
    await store.annotate(saved, 0, 'Try again', true);
    final restored = (await store.history(key, id: r.id)).single;
    expect(restored.remaining, 4);
    expect(restored.answers.single.note, 'Try again');
    expect(restored.answers.single.bookmarked, isTrue);
    final done = await store.finish(restored);
    expect(done.finished, isTrue);
    // Settings and the personal best are the persistent parts of practice.
    expect(await store.recordStreak(key, 5, correct: true), 5);
    await store.saveSetting('train:$key', {'practice': true});
    expect(await store.history(key), isEmpty);
    expect(await store.pendingAssessment(), isNull);
    expect(
      await repo.database.customSelect('SELECT * FROM study_runs').get(),
      isEmpty,
    );
    expect(
      await repo.database.customSelect('SELECT * FROM study_answers').get(),
      isEmpty,
    );
    await repo.close();
    await open();
    expect(await store.streakBest(key), 5);
    expect((await store.setting('train:$key'))['practice'], isTrue);
    expect(await store.history(key), isEmpty);
    // The ephemeral database belongs to one store instance: a reopened
    // store knows nothing about the finished practice run.
    expect(await store.history(key, id: r.id), isEmpty);
  });

  test('practice assessment stays invisible to pendingAssessment and history '
      'while the scored assessment guard still applies', () async {
    final scored = await store.start(key, Mode.test, 1, prompts, seconds: 10);
    await store.submit(scored, const Attempt(choice: 0, sure: true));
    expect(await store.pendingAssessment(), key);
    // A pending scored assessment blocks new scored runs...
    await expectLater(
      store.start(key, Mode.drill, 1, prompts),
      throwsStateError,
    );
    // ...but not practice, which never consults the persistent guard.
    final practice = await store.start(
      key,
      Mode.test,
      1,
      prompts,
      filters: {'practice': true},
    );
    expect(practice.id, lessThan(0));
    final second = await store.submit(
      practice,
      const Attempt(choice: 0, sure: true),
    );
    expect(second.feedback, isFalse);
    expect(second.index, 1);
    final done = await store.submit(second, const Attempt(status: 'timeout'));
    expect(done.finished, isTrue);
    expect(done.answers.length, 2);
    // The scored run is untouched and still pending; only its answer is
    // persistent.
    expect(await store.pendingAssessment(), key);
    expect((await store.history(key)).map((run) => run.id).toList(), [
      scored.id,
    ]);
    expect(
      await repo.database.customSelect('SELECT * FROM study_answers').get(),
      hasLength(1),
    );
    // Discard the reloaded scored run: the original handle is stale by design.
    await store.discard((await store.history(key)).single);
    expect(await store.pendingAssessment(), isNull);
    expect(await store.history(key), isEmpty);
  });

  test(
    'practice unlimited appends ephemerally; a new practice run reclaims the '
    'old one and discard clears rows',
    () async {
      final r = await store.start(
        key,
        Mode.drill,
        1,
        [prompts.first],
        unlimited: true,
        filters: {'practice': true},
      );
      final first = await store.submit(r, const Attempt(status: 'skipped'));
      await expectLater(store.next(first), throwsStateError);
      final next = await store.next(first, append: [prompts.last]);
      expect(next.id, r.id);
      expect(next.current.key, prompts.last.key);
      expect(next.unlimited, isTrue);
      // A second practice run replaces the first: the old id goes stale.
      final second = await store.start(
        key,
        Mode.drill,
        2,
        prompts,
        filters: {'practice': true},
      );
      expect(second.id, lessThan(r.id));
      expect(await store.history(key, id: r.id), isEmpty);
      await expectLater(
        store.submit(next, const Attempt(status: 'skipped')),
        throwsStateError,
      );
      await store.discard(second);
      expect(await store.history(key, id: second.id), isEmpty);
      expect(await store.history(key), isEmpty);
      expect(
        await repo.database.customSelect('SELECT * FROM study_runs').get(),
        isEmpty,
      );
    },
  );
}
