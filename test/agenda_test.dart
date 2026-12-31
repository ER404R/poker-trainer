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
    // Test-only metadata exercises the verified path in a disposable DB.
    final data = jsonDecode(syntheticPack());
    data['status'] = 'unverified';
    data['source'] = {
      'name': 'test-only',
      'attribution': 'test harness',
      'permittedUse': 'tests only',
      'exportDate': '2026-10-10',
      'solverBuild': 'fixture',
      'settings': {'openToMbb': 3000, 'flatCallCapMbb': 3000},
      'postflopModel': 'fixture',
      'evConvention': 'fixture',
      'qualityNotes': 'fixture',
      'validationRecord': 'not real data',
    };
    final pack = validatePack(jsonEncode(data));
    final profiles = (await tester.runAsync(() async {
      await db.catalog.install(pack);
      await db.catalog.verify(pack.key, 'Unit test only');
      await db.catalog.activate(pack.key);
      return db.catalog.list();
    }))!;
    Run? started;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(db),
          storeProvider.overrideWithValue(store),
          packProvider(pack.key).overrideWith((_) async => pack),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Workspace(
              profile: profiles.single,
              profiles: profiles,
              tab: 'home',
              select: (_) {},
              play: (_, r) => started = r,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Skip for now'));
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
