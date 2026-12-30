import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/model.dart';
import 'package:poker_trainer/demo/repository.dart';

void main() {
  group('DemoRepository', () {
    test(
      'start persists deterministic prompts with the full deal snapshot',
      () async {
        final repo = DemoRepository.memory();
        addTearDown(repo.close);
        await repo.start(42);

        final history = await repo.history();
        expect(history, hasLength(1));
        final session = history.single;
        expect(session.index, 0);
        expect(session.answers, isEmpty);
        expect(session.finished, isFalse);
        expect(session.feedback, isFalse);

        final expected = deals(42);
        expect(
          session.prompts.map((d) => d.hand.name),
          expected.map((d) => d.hand.name),
        );
        for (var i = 0; i < expected.length; i++) {
          final saved = session.prompts[i];
          final original = expected[i];
          // Frequencies, EVs and combos survive the round trip exactly.
          expect(saved.hand.name, original.hand.name);
          expect(saved.hand.combos, original.hand.combos);
          expect(saved.hand.raise, original.hand.raise);
          expect(saved.hand.foldEv, original.hand.foldEv);
          expect(saved.hand.raiseEv, original.hand.raiseEv);
          expect(saved.first, original.first);
          expect(saved.second, original.second);
        }
        expect(session.prompts.length, 10);
        expect(session.started.isUtc, isTrue);
      },
    );

    test('answer records attempts and exposes feedback state', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      await repo.start(7);
      var session = (await repo.history()).single;
      await repo.answer(session.id, 0, true);
      session = (await repo.history()).single;
      expect(session.index, 0);
      expect(session.answers, [true]);
      expect(session.feedback, isTrue);
      await repo.next(session.id, 0);
      session = (await repo.history()).single;
      expect(session.index, 1);
      expect(session.answers, [true]);
      expect(session.feedback, isFalse);
    });

    test('double submission is rejected', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      await repo.start(1);
      final session = (await repo.history()).single;
      await repo.answer(session.id, 0, true);
      await expectLater(
        repo.answer(session.id, 0, false),
        throwsA(isA<StateError>()),
      );
      final after = (await repo.history()).single;
      expect(after.answers, [true]);
    });

    test('stale submissions are rejected', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      await repo.start(2);
      final session = (await repo.history()).single;
      // Answering an index other than the current one is stale.
      await expectLater(
        repo.answer(session.id, 3, true),
        throwsA(isA<StateError>()),
      );
      await repo.answer(session.id, 0, true);
      // Advancing without answering the current prompt is stale.
      await expectLater(repo.next(session.id, 1), throwsA(isA<StateError>()));
      final after = (await repo.history()).single;
      expect(after.index, 0);
      expect(after.answers, [true]);
    });

    test('final next finishes the session at index 10', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      await repo.start(3);
      var session = (await repo.history()).single;
      for (var i = 0; i < 10; i++) {
        await repo.answer(session.id, i, i.isEven);
        await repo.next(session.id, i);
        session = (await repo.history()).single;
      }
      expect(session.index, 10);
      expect(session.finished, isTrue);
      expect(session.answers, hasLength(10));
      // Further submits after finishing are rejected.
      await expectLater(
        repo.answer(session.id, 9, true),
        throwsA(isA<StateError>()),
      );
      await expectLater(repo.next(session.id, 10), throwsA(isA<StateError>()));
    });

    test('state survives restart', () async {
      final dir = await Directory.systemTemp.createTemp('demo_repo');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/demo.sqlite';

      final first = DemoRepository.withPath(path);
      await first.start(11);
      var session = (await first.history()).single;
      await first.answer(session.id, 0, true);
      await first.next(session.id, 0);
      await first.answer(session.id, 1, false);
      await first.close();

      // Reopen: the awaiting-feedback state must recover exactly.
      final second = DemoRepository.withPath(path);
      final history = await second.history();
      expect(history, hasLength(1));
      session = history.single;
      expect(session.id, 1);
      expect(session.index, 1);
      expect(session.answers, [true, false]);
      expect(session.feedback, isTrue);
      expect(session.prompts, hasLength(10));
      // And the session is still writable.
      await second.next(session.id, 1);
      final after = (await second.history()).single;
      expect(after.index, 2);
      await second.close();

      // Leaving before a decision must not skip or redraw the current hand.
      final third = DemoRepository.withPath(path);
      addTearDown(third.close);
      final waiting = (await third.history()).single;
      expect(waiting.feedback, isFalse);
      expect(waiting.index, 2);
      expect(waiting.prompts[2].first, session.prompts[2].first);
      expect(waiting.prompts[2].second, session.prompts[2].second);
      await third.answer(waiting.id, waiting.index, false);
      expect((await third.history()).single.answers, [true, false, false]);
    });

    test('history is newest first and includes unfinished sessions', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      await repo.start(5);
      final first = (await repo.history()).single;
      // Finish the first session so a new one may start.
      for (var i = 0; i < 10; i++) {
        await repo.answer(first.id, i, i.isEven);
        await repo.next(first.id, i);
      }
      await repo.start(6);
      final history = await repo.history();
      expect(history.map((s) => s.id), [first.id + 1, first.id]);
      expect(history.last.finished, isTrue);
      expect(history.first.finished, isFalse); // unfinished newest session
    });

    test('history orders multiple finished sessions newest first', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      final ids = <int>[];
      for (final seed in [31, 32, 33]) {
        await repo.start(seed);
        final session = (await repo.history()).first;
        ids.add(session.id);
        for (var i = 0; i < 10; i++) {
          await repo.answer(session.id, i, i.isEven);
          await repo.next(session.id, i);
        }
      }
      final history = await repo.history();
      expect(history.map((s) => s.id), ids.reversed);
      expect(history.every((s) => s.finished), isTrue);
      expect(history.every((s) => s.answers.length == 10), isTrue);
    });

    test('start rejects while a session is active', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      await repo.start(8);
      final first = (await repo.history()).single;
      await repo.answer(first.id, 0, true);
      // A second start must not silently abandon the active session.
      await expectLater(repo.start(9), throwsA(isA<StateError>()));
      final after = (await repo.history()).single;
      expect(after.id, first.id);
      expect(after.index, 0);
      expect(after.answers, [true]);
      // Finishing the session releases the active slot.
      await repo.next(first.id, 0);
      for (var i = 1; i < 10; i++) {
        await repo.answer(first.id, i, i.isEven);
        await repo.next(first.id, i);
      }
      await repo.start(9);
      final history = await repo.history();
      expect(history, hasLength(2));
      expect(history.first.finished, isFalse);
      expect(history.last.finished, isTrue);
    });

    test('memory repositories are isolated', () async {
      final a = DemoRepository.memory();
      try {
        await a.start(20);
        expect(await a.history(), hasLength(1));
      } finally {
        await a.close();
      }
      final b = DemoRepository.memory();
      addTearDown(b.close);
      expect(await b.history(), isEmpty);
    });

    test('unknown session is rejected', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      await expectLater(repo.answer(999, 0, true), throwsA(isA<StateError>()));
      await expectLater(repo.next(999, 0), throwsA(isA<StateError>()));
    });
  });
}
