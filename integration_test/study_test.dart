import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/providers.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/streak.dart';

// Keep the first action correct for every draw, regardless of RNG seed.
String _fixture() {
  final data = jsonDecode(syntheticPack()) as Map;
  data['status'] = 'unverified';
  final spot = (data['nodes'] as List).first as Map;
  data['nodes'] = [spot];
  for (final row in (spot['hands'] as Map).values) {
    row['p'] = [1.0, 0.0];
    row.remove('evBb');
  }
  return jsonEncode(data);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Pass ten hands, restart and keep only the streak', (
    tester,
  ) async {
    final dir = await Directory.systemTemp.createTemp('streak');
    final path = '${dir.path}/study.db';
    var db = DemoRepository.withPath(path);
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    final fixture = _fixture();
    final key = validatePack(fixture).key;
    await StudyStore(db.database)
        .saveSetting('streak:$key', {'best': 5, 'updatedAtMs': 123});

    Future<void> start() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(db),
            bundledChartJsonProvider.overrideWithValue(Future.value(fixture)),
          ],
          child: const PokerTrainer(),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    Future<void> expectStreak(int current, int best) async {
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold).first),
        listen: false,
      );
      expect(await scope.read(streakProvider(key).future), (
        current: current,
        best: best,
      ));
    }

    await start();
    await expectStreak(0, 5);
    await tap(find.byKey(const ValueKey('home-primary')));
    await tap(find.byKey(const ValueKey('launch')));
    final verdict = find.byKey(const ValueKey('verdict-banner'));
    for (var n = 1; n <= 11; n++) {
      expect(verdict, findsNothing);
      await tap(find.byKey(const ValueKey('action-0')));
      expect(verdict, findsOneWidget);
      await tap(find.byKey(const ValueKey('advance')));
    }
    await expectStreak(11, 11);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await db.close();
    db = DemoRepository.withPath(path);
    await start();
    await expectStreak(11, 11);
    await tap(find.byKey(const ValueKey('home-primary')));
    await tap(find.byKey(const ValueKey('launch')));
    await tap(find.byKey(const ValueKey('action-1')));
    expect(verdict, findsOneWidget);
    await expectStreak(0, 11);
    final store = StudyStore(db.database);
    expect(await store.setting('streak:$key'), {'current': 0, 'best': 11});
    expect(
      await db.database.customSelect('SELECT key FROM preferences').get(),
      hasLength(1),
    );
    for (final table in ['study_runs', 'study_answers', 'drawings']) {
      expect(
        await db.database.customSelect('SELECT * FROM $table').get(),
        isEmpty,
      );
    }
  });
}
