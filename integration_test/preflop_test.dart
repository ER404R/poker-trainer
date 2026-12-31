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
import 'package:poker_trainer/packs/labels.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/matrix.dart';
import 'package:poker_trainer/study/preview.dart';
import 'package:poker_trainer/study/store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Ranges and focused Preflop previews never promote an import', (
    tester,
  ) async {
    // Optional absolute path on the test device. CI uses an artificial file
    // claiming verification, which the catalog must not trust.
    const path = String.fromEnvironment('PREFLOP_FILE');
    final pack = validatePack(
      path.isEmpty
          ? jsonEncode(
              (jsonDecode(syntheticPack()) as Map)..['status'] = 'verified',
            )
          : await File(path).readAsString(),
    );
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await db.catalog.install(pack);
    await db.catalog.activate(pack.key);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: const PokerTrainer(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    Future<void> select(String key, String value) async {
      await tap(find.byKey(ValueKey(key)));
      await tap(find.text(value).last);
    }

    // The small synthetic fixture has only CO vs BTN. Exercise BTN vs BB
    // with an optional generated profile or converted chart on the device.
    final hero = path.isEmpty ? 'CO' : 'BTN';
    final opponent = path.isEmpty ? 'BTN' : 'BB';
    final matches = pack.nodes.where(
      (s) =>
          s.state.scenario == 'Facing 3-bet' &&
          s.actor == hero &&
          s.history.lastWhere((a) => a.$2 == 'raise') ==
              (opponent, 'raise', 9000),
    );
    expect(
      matches,
      hasLength(1),
      reason: '${pack.key}: expected one $hero vs $opponent 9 BB 3-bet chart',
    );
    final target = matches.single;
    expect(
      target.hands['T9s']?.reachable,
      isTrue,
      reason: '${pack.key}: ${target.id} needs a reachable T9s entry',
    );
    final row = target.hands['T9s']!;
    await tap(find.text('Ranges'));
    await select('filterActor', hero);
    await select('filterScenario', 'Facing 3-bet');
    await tap(find.byKey(ValueKey('node_${target.id}')));
    final matrix = tester.widget<StudyMatrix>(find.byType(StudyMatrix));
    expect(matrix.spot.id, target.id);
    expect(matrix.previewOnly, isTrue);
    expect(find.text('Reconstruct'), findsNothing);
    await tap(find.byKey(const ValueKey('cell_T9s')));
    for (final (i, p) in row.p.indexed) {
      expect(
        find.textContaining(
          '${choiceLabel(target, i, pack.stackMbb)} ${percentage(p)}',
        ),
        findsOneWidget,
      );
    }
    await tap(find.text('Close'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text('Preflop'));
    await tap(find.text('Facing a 3-bet').first);
    await tap(find.byKey(const ValueKey('moreOptions')));
    await tap(find.byKey(const ValueKey('launch')));
    final preview = tester.widget<PreflopPreview>(find.byType(PreflopPreview));
    final available = pack.nodes
        .where((s) => s.state.scenario == 'Facing 3-bet')
        .expand((s) => s.hands.values)
        .where((h) => h.reachable)
        .length;
    expect(preview.prompts, hasLength(available.clamp(1, kPreviewHandLimit)));
    for (final prompt in preview.prompts) {
      final spot = pack.nodes.singleWhere((s) => s.id == prompt.node);
      expect(spot.state.scenario, 'Facing 3-bet');
      expect(spot.hands[prompt.hand]!.reachable, isTrue);
    }
    await tap(find.byKey(const ValueKey('action-0')));
    // The reveal shows the shared verdict banner, the unscored-preview note
    // and the outcome/split rows below.
    expect(find.byKey(const ValueKey('verdict-banner')), findsOneWidget);
    expect(find.byKey(const ValueKey('preview-streak-note')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await select('Hero', hero);
    await select('Spot', preflopSpotLabel(target));
    final hand = find.byKey(const ValueKey('previewHand'));
    await tester.ensureVisible(hand);
    await tester.enterText(hand, 'T9s');
    await tester.pumpAndSettle();
    await tap(find.text('Preview hand'));
    final single = tester.widget<PreflopPreview>(find.byType(PreflopPreview));
    expect(single.prompts.single.node, target.id);
    expect(single.prompts.single.hand, 'T9s');
    // A fresh hand reveals nothing until an action is picked.
    expect(find.byKey(const ValueKey('verdict-banner')), findsNothing);
    await tap(find.byKey(const ValueKey('action-1')));
    expect(find.byKey(const ValueKey('verdict-banner')), findsOneWidget);
    for (final (i, p) in row.p.indexed) {
      expect(
        find.text('${choiceLabel(target, i, pack.stackMbb)} ${percentage(p)}'),
        findsOneWidget,
      );
    }
    await tap(find.text('Done'));
    final store = StudyStore(db.database);
    expect(await store.history(pack.key), isEmpty);
    expect(await store.drawings(pack.key), isEmpty);
    expect(await store.setting('train:${pack.key}'), isEmpty);
    expect((await db.catalog.list()).single.status, 'Unverified');
  });
}
