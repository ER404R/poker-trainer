import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/catalog.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/providers.dart';
import 'package:poker_trainer/study/types.dart';
import 'package:poker_trainer/study/workspace.dart';

void main() {
  for (final (size, scale) in [
    (const Size(360, 800), 1.4),
    (const Size(710, 580), 1.0),
  ]) {
    testWidgets('Setup saves filters and starts an exact revision at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final db = DemoRepository.memory();
      addTearDown(db.close);
      final pack = validatePack(syntheticPack());
      final profiles = (await tester.runAsync(() async {
        final catalog = Catalog(db.database);
        await catalog.install(pack);
        await catalog.activate(pack.key);
        return catalog.list();
      }))!;
      Run? started;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(db),
            packProvider(pack.key).overrideWith((_) async => pack),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Workspace(
                profile: profiles.single,
                profiles: profiles,
                tab: 'train',
                select: (_) {},
                play: (_, run) => started = run,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final dropdown = find.byKey(const ValueKey('Exercise'));
      await tester.ensureVisible(dropdown);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test').last);
      await tester.pumpAndSettle();
      final launch = find.byKey(const ValueKey('launch'));
      await tester.ensureVisible(launch);
      await tester.pumpAndSettle();
      await tester.tap(launch);
      await tester.pumpAndSettle();
      expect(started?.mode, Mode.test);
      expect(started?.profile, pack.key);
      expect(started?.prompts.length, 10);
      expect(started?.prompts.map((p) => p.key).toSet().length, 10);
      expect(started?.remaining, 0);
    });
  }
}
