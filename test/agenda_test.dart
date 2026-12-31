import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/providers.dart';
import 'package:poker_trainer/study/schedule.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';
import 'package:poker_trainer/study/workspace.dart';

void main() {
  testWidgets('Daily start freezes the exact recommendation and evidence', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final clock = DateTime(2026, 12, 31);
    final store = StudyStore(db.database, now: () => clock);
    // A non-demo fixture exercises the scored path in a disposable DB.
    final data = jsonDecode(syntheticPack());
    data['status'] = 'verified';
    final pack = validatePack(jsonEncode(data));
    Run? started;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(db),
          storeProvider.overrideWithValue(store),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Workspace(
              pack: pack,
              tab: 'train',
              select: (_) {},
              play: (_, r) => started = r,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The coach (baseline/daily/repair launch) lives behind the collapsed
    // 'Study plan' tile on the production Preflop tab.
    final studyPlan = find.byKey(const ValueKey('study-plan'));
    await tester.ensureVisible(studyPlan);
    await tester.tap(studyPlan);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Skip for now'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    final daily = find.byKey(const ValueKey('daily'));
    await tester.ensureVisible(daily);
    await tester.tap(daily);
    await tester.pumpAndSettle();
    expect(started?.mode, Mode.daily);
    final frozen = (await store.history(pack.key)).single;
    final replay = schedule(pack, [], dayOf(clock)).daily(frozen.seed);
    expect(frozen.prompts, hasLength(25));
    expect(jsonEncode(frozen.prompts), jsonEncode(replay));
    expect(frozen.prompts.every((p) => p.reason.isNotEmpty), isTrue);
  });
}
