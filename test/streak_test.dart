import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/streak.dart';

void main() {
  testWidgets('pending streak writes survive leaving the drill', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [repositoryProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    final store = StudyStore(db.database);
    await store.saveSetting('streak:chart', {'best': 2, 'updatedAtMs': 100});
    final counter = streakProvider('chart');
    expect(await container.read(counter.future), (current: 0, best: 2));
    late WidgetRef drill;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (_, ref, _) {
            drill = ref;
            return const SizedBox();
          },
        ),
      ),
    );
    // Neither a fast pair of decisions nor popping the route should lose
    // an increment, and no widget must be needed to finish the write.
    final writes = Future.wait([
      for (var i = 0; i < 3; i++) recordDecision(drill, 'chart', correct: true),
    ]);
    await tester.pumpWidget(const SizedBox());
    expect(await writes, [
      (current: 1, best: 2),
      (current: 2, best: 2),
      (current: 3, best: 3),
    ]);
    expect(await container.read(counter.future), (current: 3, best: 3));
    expect(await store.setting('streak:chart'), {'current': 3, 'best': 3});
  });
}
