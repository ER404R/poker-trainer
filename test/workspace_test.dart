import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/design.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/history.dart';
import 'package:poker_trainer/study/library.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';
import 'package:poker_trainer/study/workspace.dart';

const Timeout kTimeout = Timeout(Duration(seconds: 60));

/// Unverified variant of the synthetic pack. The app ignores pack status
/// entirely (brief §1): this pack trains exactly like any other.
Pack unverifiedPack() {
  final Json raw = jsonDecode(syntheticPack()) as Json;
  raw['status'] = 'unverified';
  raw['packId'] = 'pending';
  return validatePack(jsonEncode(raw));
}

/// Pumps [Workspace] for [pack] on [tab] over the in-memory database.
Future<void> pumpWorkspace(
  WidgetTester tester, {
  required DemoRepository db,
  required Pack pack,
  required String tab,
  void Function(String)? select,
  void Function(Pack, Run)? play,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [repositoryProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: trainerTheme(),
        home: Scaffold(
          body: Workspace(
            pack: pack,
            tab: tab,
            select: select ?? (_) {},
            play: play ?? (_, _) {},
          ),
        ),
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

/// Expands the collapsed 'Spot, exercise, session' tile so its controls are
/// built. The tile can sit below the fold, so scroll it into view first.
Future<void> expandMoreOptions(WidgetTester tester) async {
  final tile = find.byKey(const ValueKey('moreOptions'));
  await tester.ensureVisible(tile);
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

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
      Run? started;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [repositoryProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: trainerTheme(),
            home: Scaffold(
              body: Workspace(
                pack: pack,
                tab: 'train',
                select: (_) {},
                play: (_, run) => started = run,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expandMoreOptions(tester);
      final dropdown = find.byKey(const ValueKey('Exercise'));
      await tester.ensureVisible(dropdown);
      await tester.pumpAndSettle();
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

  testWidgets('Opening ranges focus pins the RFI scenario', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      tab: 'train',
      play: (_, run) => started = run,
    );
    await tester.tap(find.byKey(const ValueKey('focus_Opening ranges')));
    await tester.pumpAndSettle();
    // The description lists exactly the choices the selected spots offer.
    expect(find.text('5 spots · Fold, raise or call.'), findsOneWidget);
    final launch = find.byKey(const ValueKey('launch'));
    await tester.ensureVisible(launch);
    await tester.pumpAndSettle();
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(started?.mode, Mode.drill);
    expect(started?.filters['scenario'], 'RFI');
    expect(started?.filters['actor'], isNull);
    expect(started?.filters['node'], isNull);
    expect(started?.filters['count'], 10);
    expect(started?.filters['seconds'], 0);
  }, timeout: kTimeout);

  testWidgets('focus clears a stale position and spot', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.runAsync(
      () => StudyStore(db.database).saveSetting('train:${pack.key}', {
        'mode': 'drill',
        'count': 10,
        'seconds': 0,
        'actor': 'SB',
        'scenario': 'Cold 4-bet',
        'node': 'cold-four',
        'excludeObvious': false,
      }),
    );
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      tab: 'train',
      play: (_, run) => started = run,
    );
    // Restored preferences are applied once the tile is expanded: the
    // scenario survives in state (the focus chips carry it), the position
    // chip row shows the restored seat.
    expectSelected(tester, 'position_SB');
    // SB has no Facing 3-bet spot: the focus must drop the stale position.
    await tester.tap(find.byKey(const ValueKey('focus_Facing a 3-bet')));
    await tester.pumpAndSettle();
    expectSelected(tester, 'focus_Facing a 3-bet');
    final launch = find.byKey(const ValueKey('launch'));
    await tester.ensureVisible(launch);
    await tester.pumpAndSettle();
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(started?.filters['scenario'], 'Facing 3-bet');
    expect(started?.filters['actor'], isNull);
    expect(started?.filters['node'], isNull);
  }, timeout: kTimeout);

  testWidgets('Train all resets position, scenario and spot', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.runAsync(
      () => StudyStore(db.database).saveSetting('train:${pack.key}', {
        'mode': 'drill',
        'count': 10,
        'seconds': 0,
        'actor': 'CO',
        'scenario': 'Facing 3-bet',
        'node': 'vs-three',
        'excludeObvious': false,
      }),
    );
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      tab: 'train',
      play: (_, run) => started = run,
    );
    // The restored position is visible in the chip row; Train all drops it.
    expectSelected(tester, 'position_CO');
    await tester.tap(find.byKey(const ValueKey('focus_Train all')));
    await tester.pumpAndSettle();
    expectSelected(tester, 'position_all');
    final launch = find.byKey(const ValueKey('launch'));
    await tester.ensureVisible(launch);
    await tester.pumpAndSettle();
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(started?.filters['actor'], isNull);
    expect(started?.filters['scenario'], isNull);
    expect(started?.filters['node'], isNull);
  }, timeout: kTimeout);

  testWidgets('focus descriptions follow the offered actions', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    await tester.tap(find.byKey(const ValueKey('focus_3-bet vs open')));
    await tester.pumpAndSettle();
    expect(find.text('3 spots · Fold, call or 3-bet.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('focus_Facing a 3-bet')));
    await tester.pumpAndSettle();
    expect(find.text('1 spot · Fold, call, 4-bet or all-in.'), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('More options collapsed on first paint', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.runAsync(
      () => StudyStore(db.database).saveSetting('train:${pack.key}', {
        'mode': 'drill',
        'count': 10,
        'seconds': 0,
        'actor': 'SB',
        'scenario': 'Cold 4-bet',
        'node': 'cold-four',
        'excludeObvious': false,
      }),
    );
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    // The advanced controls are built lazily and stay hidden until tapped.
    expect(find.byKey(const ValueKey('Spot')), findsNothing);
    expect(find.byKey(const ValueKey('Exercise')), findsNothing);
    expect(find.byKey(const ValueKey('practice')), findsNothing);
    await expandMoreOptions(tester);
    // Restored preferences are visible after expansion.
    expect(find.byKey(const ValueKey('Spot')), findsOneWidget);
    expect(find.byKey(const ValueKey('Exercise')), findsOneWidget);
    expect(find.byKey(const ValueKey('Questions')), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('position chip row promotes the position filter', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      tab: 'train',
      play: (_, run) => started = run,
    );
    // Brief §3: 'All' plus one chip per seat, 48dp tap strips, promoted out
    // of the collapsed tile.
    expect(find.byKey(const ValueKey('position_all')), findsOneWidget);
    expect(find.byKey(const ValueKey('position_CO')), findsOneWidget);
    expectSelected(tester, 'position_all');
    await tester.tap(find.byKey(const ValueKey('position_CO')));
    await tester.pumpAndSettle();
    expectSelected(tester, 'position_CO');
    final launch = find.byKey(const ValueKey('launch'));
    await tester.ensureVisible(launch);
    await tester.pumpAndSettle();
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(started?.filters['actor'], 'CO');
  }, timeout: kTimeout);

  testWidgets('practice toggle relaunches the loop unscored', (tester) async {
    // Owner decision 2: Practice (unscored) is a setup option in the same
    // loop — no separate preview route anywhere.
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      tab: 'train',
      play: (_, run) => started = run,
    );
    expect(find.textContaining('Preview'), findsNothing);
    await expandMoreOptions(tester);
    expect(find.text('Practice (unscored)'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('practice')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('practice')));
    await tester.pumpAndSettle();
    // The launch button carries the practice verb and the count.
    final launch = find.byKey(const ValueKey('launch'));
    expect(find.text('Practice · 10 hands'), findsOneWidget);
    await tester.ensureVisible(launch);
    await tester.pumpAndSettle();
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(started, isNotNull);
    expect(started!.mode, Mode.drill);
    expect(started!.filters['practice'], true);
    // Practice is ephemeral (store.dart): nothing reaches Review — the
    // persistent history stays empty.
    final runs = await tester.runAsync(
      () => StudyStore(db.database).history(pack.key),
    );
    expect(runs, isEmpty);
  }, timeout: kTimeout);

  testWidgets('the more-open state persists across launches', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final store = StudyStore(db.database);
    await tester.runAsync(
      () => store.saveSetting('train:${pack.key}', {'moreOpen': true}),
    );
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    // A previously opened tile starts open.
    expect(find.byKey(const ValueKey('Exercise')), findsOneWidget);
    // Tap the tile header (the expanded tile's centre sits in its children).
    final title = find.text('Session options');
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('Exercise')), findsNothing);
    final Json prefs =
        await tester.runAsync(() => store.setting('train:${pack.key}')) ??
        const {};
    expect(prefs['moreOpen'], false);
  }, timeout: kTimeout);

  testWidgets('a launch preserves the panel open state', (tester) async {
    // The launch save merges into the stored settings, so the panel state
    // survives the launch that reads it (it is no longer overwritten).
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final store = StudyStore(db.database);
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      tab: 'train',
      play: (_, run) => started = run,
    );
    await expandMoreOptions(tester);
    expect(find.byKey(const ValueKey('Exercise')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('launch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('launch')));
    await tester.pumpAndSettle();
    expect(started, isNotNull);
    final Json prefs = await store.setting('train:${pack.key}');
    expect(prefs['moreOpen'], true);
    expect(prefs['mode'], 'drill');
  }, timeout: kTimeout);

  testWidgets('every seat wraps into view, SB and BB included', (tester) async {
    // Brief §3: no hidden horizontal scrolling — all six seats plus 'All'
    // are laid out as a wrapping row of 48dp chips.
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      tab: 'train',
      play: (_, run) => started = run,
    );
    const seatKeys = ['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB', 'all'];
    for (final seat in seatKeys) {
      expect(find.byKey(ValueKey('position_$seat')), findsOneWidget);
    }
    // Seats sit in two compact rows of four flexible columns — never one
    // full-width row per seat — and the launch stays above the fold.
    final rects = [
      for (final seat in seatKeys.take(6))
        tester.getRect(find.byKey(ValueKey('position_$seat'))),
    ];
    expect(rects.map((r) => r.top).toSet().length, 2);
    expect(rects.every((r) => r.width > 0 && r.width < 100), isTrue);
    // 'All' takes the remaining row space: two columns' width with six seats.
    final col = (360 - 32 - 20 - 24) / 4;
    expect(
      tester.getRect(find.byKey(const ValueKey('position_all'))).width,
      closeTo(2 * col + 8, 1),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('launch'))).bottom,
      lessThan(600),
    );
    await tester.tap(find.byKey(const ValueKey('position_SB')));
    await tester.pumpAndSettle();
    expectSelected(tester, 'position_SB');
    await tester.ensureVisible(find.byKey(const ValueKey('launch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('launch')));
    await tester.pumpAndSettle();
    expect(started?.filters['actor'], 'SB');
  }, timeout: kTimeout);

  testWidgets('the focus group shows all four presets in a grid', (
    tester,
  ) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    expect(find.text('Focus'), findsOneWidget);
    expect(find.text('Your position'), findsOneWidget);
    for (final label in [
      'Train all',
      'Opening ranges',
      '3-bet vs open',
      'Facing a 3-bet',
    ]) {
      expect(find.byKey(ValueKey('focus_$label')), findsOneWidget);
    }
  }, timeout: kTimeout);

  testWidgets('the summary shows only active options', (tester) async {
    // The line before the CTA repeats deviations from default only —
    // exercise, spot, timer and the pure-hand filter — never the count,
    // focus or position the controls above already show.
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final store = StudyStore(db.database);
    await tester.runAsync(
      () => store.saveSetting('train:${pack.key}', {
        'mode': 'test',
        'seconds': 10,
        'excludeObvious': true,
      }),
    );
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    expect(find.text('Test · Timer 10s · No pure hands'), findsOneWidget);
    expect(find.textContaining('All positions'), findsNothing);
  }, timeout: kTimeout);

  testWidgets('practice launch keeps the saved scored settings', (
    tester,
  ) async {
    // Practice is ephemeral: launching it must not overwrite the stored
    // training settings, so the next launch restores the last scored
    // configuration.
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final store = StudyStore(db.database);
    await tester.runAsync(
      () => store.saveSetting('train:${pack.key}', {
        'mode': 'test',
        'count': 25,
        'seconds': 5,
      }),
    );
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      tab: 'train',
      play: (_, run) => started = run,
    );
    await expandMoreOptions(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('practice')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('practice')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('launch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('launch')));
    await tester.pumpAndSettle();
    expect(started, isNotNull);
    expect(started!.filters['practice'], true);
    final Json prefs = await store.setting('train:${pack.key}');
    expect(prefs['mode'], 'test');
    expect(prefs['count'], 25);
    expect(prefs['seconds'], 5);
    expect(prefs.containsKey('practice'), isFalse);
  }, timeout: kTimeout);

  testWidgets('practice explains what survives', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    await expandMoreOptions(tester);
    expect(find.text('Practice (unscored)'), findsOneWidget);
    expect(
      find.text('Only your best streak is saved. No session in Review.'),
      findsOneWidget,
    );
    // No active options on defaults: nothing echoes the controls above.
    expect(find.byKey(const ValueKey('setupSummary')), findsNothing);
  }, timeout: kTimeout);

  testWidgets('the study plan tile hosts the coach on scored packs', (
    tester,
  ) async {
    // Baseline/daily/repair/checkpoint launch from the collapsed tile on the
    // production Preflop tab; the primary setup stays compact.
    narrow(tester);
    final pack = unverifiedPack();
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    final tile = find.byKey(const ValueKey('study-plan'));
    expect(tile, findsOneWidget);
    expect(find.byKey(const ValueKey('daily')), findsNothing);
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    // The baseline offer gates the daily launch until dismissed.
    await tester.ensureVisible(find.text('Skip for now'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('daily')), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('demo pack hides the study plan tile', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    expect(find.byKey(const ValueKey('study-plan')), findsNothing);
  }, timeout: kTimeout);

  testWidgets('large text wraps instead of truncating', (tester) async {
    // At 1.4 text the selected checkmark must not cut seats ('BTN', 'UTG')
    // and long focus labels wrap to two lines — nothing ellipsizes.
    narrow(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    await tester.tap(find.byKey(const ValueKey('position_BTN')));
    await tester.pumpAndSettle();
    expectSelected(tester, 'position_BTN');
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
    // Responsive height: the wrapped focus label grows past the 48dp strip.
    expect(
      tester.getSize(find.byKey(const ValueKey('focus_Opening ranges'))).height,
      greaterThan(kMinInteractiveDimension),
    );
  }, timeout: kTimeout);

  testWidgets('stale settings snap to defaults without a spinner', (
    tester,
  ) async {
    // Invalid saved values must not crash a dropdown or hang the restore
    // spinner: they snap back to safe defaults and the launch stays live.
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.runAsync(
      () => StudyStore(db.database).saveSetting('train:${pack.key}', {
        'mode': 'bogus',
        'count': 7,
        'seconds': 13,
        'actor': 'ZZ',
        'scenario': 'Nope',
        'node': 'nope',
        'excludeObvious': 'yes',
        'practice': 'yes',
        'moreOpen': 'yes',
      }),
    );
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      tab: 'train',
      play: (_, run) => started = run,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
    final launch = find.byKey(const ValueKey('launch'));
    await tester.ensureVisible(launch);
    await tester.pumpAndSettle();
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(started, isNotNull);
    expect(started?.mode, Mode.drill);
    expect(started?.filters['count'], 10);
    expect(started?.filters['seconds'], 0);
    expect(started?.filters['actor'], isNull);
    expect(started?.filters['scenario'], isNull);
    expect(started?.filters['node'], isNull);
    expect(started?.filters['practice'], false);
  }, timeout: kTimeout);

  testWidgets('the best chip shares the headline row with a 48dp tap', (
    tester,
  ) async {
    narrow(tester);
    final pack = unverifiedPack();
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.runAsync(
      () =>
          StudyStore(db.database)
              .saveSetting('streak:${pack.key}', {'best': 3, 'updatedAtMs': 0}),
    );
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    final chip = find.byKey(const ValueKey('streak-best'));
    expect(find.text('Best 3'), findsOneWidget);
    // Same row as the headline: centres aligned vertically.
    expect(
      (tester.getCenter(find.text('Preflop')).dy - tester.getCenter(chip).dy)
          .abs(),
      lessThan(2),
    );
    // The tap strip is at least 48dp tall.
    expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
  }, timeout: kTimeout);

  testWidgets('unverified packs train scored from the first launch', (
    tester,
  ) async {
    // Owner decision 1: no unverified semantics in the app — the gate, the
    // chip and the preview route are gone; status stays in data only.
    narrow(tester);
    final pack = unverifiedPack();
    final db = DemoRepository.memory();
    addTearDown(db.close);
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      tab: 'train',
      play: (_, run) => started = run,
    );
    expect(find.textContaining('Unverified'), findsNothing);
    expect(find.textContaining('Preview'), findsNothing);
    final launch = find.byKey(const ValueKey('launch'));
    await tester.ensureVisible(launch);
    await tester.pumpAndSettle();
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(started, isNotNull);
    // The run is stored like any other: everything trains scored.
    final runs = await tester.runAsync(
      () => StudyStore(db.database).history(pack.key),
    );
    expect(runs, hasLength(1));
  }, timeout: kTimeout);

  testWidgets('best streak chip shows the stored best', (tester) async {
    // Non-demo charts carry the personal best as a compact flame chip near
    // Start (brief §3); tapping it explains the term.
    narrow(tester);
    final pack = unverifiedPack();
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.runAsync(
      () =>
          StudyStore(db.database)
              .saveSetting('streak:${pack.key}', {'best': 3, 'updatedAtMs': 0}),
    );
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    expect(find.byKey(const ValueKey('streak-best')), findsOneWidget);
    expect(find.text('Best 3'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('streak-best')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('help-title')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
  }, timeout: kTimeout);

  testWidgets('demo pack hides the best streak chip', (tester) async {
    narrow(tester);
    // The synthetic pack carries demo status: no personal statistics.
    final pack = validatePack(syntheticPack());
    final db = DemoRepository.memory();
    addTearDown(db.close);
    expect(pack.demo, isTrue);
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'train');
    expect(
      find.text('Synthetic demo · not for study or personal statistics'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('streak-best')), findsNothing);
  }, timeout: kTimeout);

  testWidgets('unverified Review opens the real history', (tester) async {
    // The old Home/Review gate is gone: Review shows the history surface
    // for every pack, status ignored.
    narrow(tester);
    final pack = unverifiedPack();
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'review');
    expect(find.byType(StudyHistory), findsOneWidget);
    expect(find.textContaining('Unverified'), findsNothing);
    expect(find.textContaining('Ranges and Preflop'), findsNothing);
  }, timeout: kTimeout);

  testWidgets('unverified Ranges opens the full library', (tester) async {
    // No read-only preview library: browse and reconstruct for every pack.
    narrow(tester);
    final pack = unverifiedPack();
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await pumpWorkspace(tester, db: db, pack: pack, tab: 'ranges');
    expect(find.byType(StudyLibrary), findsOneWidget);
    expect(find.byKey(const ValueKey('modeToggle')), findsOneWidget);
    expect(find.byKey(const ValueKey('node_co-rfi')), findsOneWidget);
  }, timeout: kTimeout);
}
