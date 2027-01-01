import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/design.dart';
import 'package:poker_trainer/packs/labels.dart' show preflopSpotLabel;
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/endless.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';
import 'package:poker_trainer/study/workspace.dart';

const Timeout kTimeout = Timeout(Duration(seconds: 60));

/// Non-demo variant of the synthetic pack: real personal statistics are
/// shown for it (the demo fixture keeps its synthetic-data note).
Pack scoredPack() {
  final Json raw = jsonDecode(syntheticPack()) as Json;
  raw['status'] = 'verified';
  raw['packId'] = 'scored';
  return validatePack(jsonEncode(raw));
}

/// Pumps the single-setup [Workspace] for [pack] over the in-memory
/// database.
Future<void> pumpWorkspace(
  WidgetTester tester, {
  required DemoRepository db,
  required Pack pack,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [repositoryProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: trainerTheme(),
        home: Scaffold(body: Workspace(pack: pack)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The selected state of a setup choice button is its fill and mint border
/// (trainerTheme's secondaryContainer / primary); the button carries no
/// check icon that could truncate a seat label.
void expectSelected(WidgetTester tester, String key) {
  final box =
      tester.widget<Container>(find.byKey(ValueKey(key))).decoration!
          as BoxDecoration;
  expect(box.color, const Color(0xff20473f));
  expect((box.border! as Border).top.color, const Color(0xff63e6be));
}

void narrow(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 800);
  addTearDown(tester.view.reset);
}

/// Expands the collapsed Advanced tile so its controls are built. The tile
/// can sit below the fold, so scroll it into view first.
Future<void> expandAdvanced(WidgetTester tester) async {
  final tile = find.byKey(const ValueKey('advanced'));
  await tester.ensureVisible(tile);
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

/// Taps a [Workspace] dropdown by key and picks the option whose menu item
/// carries [optionText]. The open menu renders in the overlay last in tree
/// order, so the final match is the menu item, not the closed button label.
Future<void> pick(WidgetTester tester, String key, String optionText) async {
  final dropdown = find.byKey(ValueKey(key));
  await tester.ensureVisible(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(find.text(optionText).last);
  await tester.pumpAndSettle();
}

/// Taps the launch button, verifies the endless drill route carries exactly
/// the visible filters, then pops it back to the untouched setup.
Future<EndlessDrill> launchAndPop(WidgetTester tester) async {
  final launch = find.byKey(const ValueKey('launch'));
  await tester.ensureVisible(launch);
  await tester.pumpAndSettle();
  await tester.tap(launch);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  final drill = tester.widget<EndlessDrill>(find.byType(EndlessDrill));
  tester.state<NavigatorState>(find.byType(Navigator)).pop();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return drill;
}

void main() {
  for (final (size, scale) in const [
    (Size(360, 800), 1.4),
    (Size(710, 580), 1.0),
  ]) {
    testWidgets('Setup layout, single launch and return at $size × $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final db = DemoRepository.memory();
      addTearDown(db.close);
      await pumpWorkspace(tester, db: db, pack: validatePack(syntheticPack()));
      // Focus grid and position grid are the promoted, primary controls.
      expect(find.text('Focus'), findsOneWidget);
      expect(find.text('Your position'), findsOneWidget);
      const seatKeys = ['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB', 'all'];
      for (final seat in seatKeys) {
        expect(find.byKey(ValueKey('position_$seat')), findsOneWidget);
      }
      // Seats sit in two compact rows of four flexible columns; launch stays
      // within the viewport.
      final rects = [
        for (final seat in seatKeys.take(6))
          tester.getRect(find.byKey(ValueKey('position_$seat'))),
      ];
      expect(rects.map((r) => r.top).toSet().length, 2);
      if (size.width < 500) {
        expect(rects.every((r) => r.width > 0 && r.width < 100), isTrue);
      }
      final launch = find.byKey(const ValueKey('launch'));
      expect(tester.getRect(launch).bottom, lessThan(size.height));
      expect(
        tester.widget<FilledButton>(launch).onPressed,
        isNotNull,
        reason: 'no saved-run gate: the drill starts on the first tap',
      );
      if (scale > 1.0) {
        // Large text: seat labels wrap instead of truncating, and the
        // wrapped control grows past the 48dp strip.
        for (final (key, label) in [
          ('position_BTN', 'BTN'),
          ('focus_Opening ranges', 'Opening ranges'),
        ]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.text(label),
            ),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: key);
        }
        expect(
          tester
              .getSize(find.byKey(const ValueKey('focus_Opening ranges')))
              .height,
          greaterThan(kMinInteractiveDimension),
        );
      }
      // The one drill launches with the visible defaults and the setup
      // state survives the round trip.
      final drill = await launchAndPop(tester);
      expect(drill.actor, isNull);
      expect(drill.scenario, isNull);
      expect(drill.node, isNull);
      expect(drill.seconds, 0);
      expectSelected(tester, 'position_all');
      expect(find.text('Start a drill'), findsOneWidget);
    }, timeout: kTimeout);
  }

  testWidgets('focus pins the scenario and clears a stale position', (
    tester,
  ) async {
    narrow(tester);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: validatePack(syntheticPack()));
    await tester.tap(find.byKey(const ValueKey('position_SB')));
    await tester.pumpAndSettle();
    expectSelected(tester, 'position_SB');
    // SB has no Facing 3-bet spot: the focus must drop the stale position.
    await tester.tap(find.byKey(const ValueKey('focus_Facing a 3-bet')));
    await tester.pumpAndSettle();
    expectSelected(tester, 'focus_Facing a 3-bet');
    expectSelected(tester, 'position_all');
    final drill = await launchAndPop(tester);
    expect(drill.scenario, 'Facing 3-bet');
    expect(drill.actor, isNull);
    expect(drill.node, isNull);
    expect(drill.seconds, 0);
  }, timeout: kTimeout);

  testWidgets('focus descriptions follow the offered actions', (tester) async {
    narrow(tester);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: validatePack(syntheticPack()));
    await tester.tap(find.byKey(const ValueKey('focus_Opening ranges')));
    await tester.pumpAndSettle();
    expect(find.text('5 spots · Fold, raise or call.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('focus_3-bet vs open')));
    await tester.pumpAndSettle();
    expect(find.text('3 spots · Fold, call or 3-bet.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('focus_Facing a 3-bet')));
    await tester.pumpAndSettle();
    expect(find.text('1 spot · Fold, call, 4-bet or all-in.'), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('Train all resets position, scenario and spot', (tester) async {
    narrow(tester);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final pack = validatePack(syntheticPack());
    await pumpWorkspace(tester, db: db, pack: pack);
    await tester.tap(find.byKey(const ValueKey('position_CO')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('focus_Facing a 3-bet')));
    await tester.pumpAndSettle();
    await expandAdvanced(tester);
    final spotLabel = preflopSpotLabel(
      pack.nodes.singleWhere((s) => s.id == 'vs-three'),
    );
    await pick(tester, 'Spot', spotLabel);
    expect(find.text('Facing a 3-bet · $spotLabel'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('focus_Train all')));
    await tester.pumpAndSettle();
    expectSelected(tester, 'position_all');
    expect(find.byKey(const ValueKey('setupSummary')), findsNothing);
    final drill = await launchAndPop(tester);
    expect(drill.actor, isNull);
    expect(drill.scenario, isNull);
    expect(drill.node, isNull);
  }, timeout: kTimeout);

  testWidgets('Advanced holds the spot and timer only, and they launch', (
    tester,
  ) async {
    narrow(tester);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final pack = validatePack(syntheticPack());
    await pumpWorkspace(tester, db: db, pack: pack);
    // Collapsed on first paint: no exercise, count, practice or questions
    // anywhere — only the two optional filters behind Advanced.
    expect(find.byKey(const ValueKey('Spot')), findsNothing);
    expect(find.byKey(const ValueKey('Timer')), findsNothing);
    expect(find.text('Exercise'), findsNothing);
    expect(find.text('Questions'), findsNothing);
    expect(find.text('Practice (unscored)'), findsNothing);
    expect(find.text('Exclude pure hands'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('position_BTN')));
    await tester.pumpAndSettle();
    await expandAdvanced(tester);
    expect(find.byKey(const ValueKey('Spot')), findsOneWidget);
    expect(find.byKey(const ValueKey('Timer')), findsOneWidget);
    await pick(
      tester,
      'Spot',
      preflopSpotLabel(pack.nodes.singleWhere((s) => s.id == 'btn-co')),
    );
    await pick(tester, 'Timer', '10 seconds');
    // The active filters are surfaced above the launch button. A selected
    // spot already names its hero position, so it replaces it in the summary.
    expect(
      find.text(
        '${preflopSpotLabel(pack.nodes.singleWhere((s) => s.id == 'btn-co'))} · Timer 10s',
      ),
      findsOneWidget,
    );
    final drill = await launchAndPop(tester);
    expect(drill.actor, 'BTN');
    expect(drill.node, 'btn-co');
    expect(drill.seconds, 10);
    // Back on the setup: the filters are still visible.
    expectSelected(tester, 'position_BTN');
    expect(find.byKey(const ValueKey('setupSummary')), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('an exact spot shows its seat and focus until cleared', (
    tester,
  ) async {
    narrow(tester);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final pack = validatePack(syntheticPack());
    await pumpWorkspace(tester, db: db, pack: pack);
    await expandAdvanced(tester);
    final spot = pack.nodes.singleWhere((s) => s.id == 'co-rfi');
    await pick(tester, 'Spot', preflopSpotLabel(spot));
    expectSelected(tester, 'position_CO');
    expectSelected(tester, 'focus_Opening ranges');
    final drill = await launchAndPop(tester);
    expect(drill.actor, 'CO');
    expect(drill.scenario, 'RFI');
    expect(drill.node, spot.id);
    await pick(tester, 'Spot', 'All matching spots');
    expectSelected(tester, 'position_all');
    expectSelected(tester, 'focus_Train all');
  }, timeout: kTimeout);

  testWidgets('state survives the drill route', (tester) async {
    narrow(tester);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: validatePack(syntheticPack()));
    await tester.tap(find.byKey(const ValueKey('focus_3-bet vs open')));
    await tester.pumpAndSettle();
    // The position row now offers only the seats this scenario reaches.
    expect(find.byKey(const ValueKey('position_CO')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('position_BTN')));
    await tester.pumpAndSettle();
    await launchAndPop(tester);
    expectSelected(tester, 'focus_3-bet vs open');
    expectSelected(tester, 'position_BTN');
    expect(find.text('3-bet vs open · BTN'), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('launch persists nothing', (tester) async {
    // No saved settings, no run bookkeeping: the only saved state anywhere
    // is the streak (study/streak.dart), written by the drill itself.
    narrow(tester);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final store = StudyStore(db.database);
    addTearDown(store.dispose);
    final pack = validatePack(syntheticPack());
    await pumpWorkspace(tester, db: db, pack: pack);
    await tester.tap(find.byKey(const ValueKey('position_CO')));
    await tester.pumpAndSettle();
    await launchAndPop(tester);
    expect(await store.setting('train:${pack.key}'), isEmpty);
  }, timeout: kTimeout);

  testWidgets('streak pill shows current and best; demo hides it', (
    tester,
  ) async {
    narrow(tester);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final store = StudyStore(db.database);
    addTearDown(store.dispose);
    final pack = scoredPack();
    await tester.runAsync(
      () => store.saveSetting('streak:${pack.key}', {'current': 2, 'best': 5}),
    );
    await pumpWorkspace(tester, db: db, pack: pack);
    expect(find.byKey(const ValueKey('streaks')), findsOneWidget);
    expect(find.text('Streak 2 · Best 5'), findsOneWidget);
    // The demo fixture carries no personal statistics.
    await pumpWorkspace(tester, db: db, pack: validatePack(syntheticPack()));
    expect(find.byKey(const ValueKey('streaks')), findsNothing);
    expect(
      find.text('Synthetic demo · not for study or personal statistics'),
      findsOneWidget,
    );
  }, timeout: kTimeout);
}
