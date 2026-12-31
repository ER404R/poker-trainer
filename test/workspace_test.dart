import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/catalog.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/history.dart';
import 'package:poker_trainer/study/library.dart';
import 'package:poker_trainer/study/preview.dart';
import 'package:poker_trainer/study/providers.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';
import 'package:poker_trainer/study/workspace.dart';

const Timeout kTimeout = Timeout(Duration(seconds: 60));

/// Installs [pack] and activates it. Returns the in-memory database and the
/// installed profile list; database work runs in the real event loop.
Future<({DemoRepository db, List<Profile> profiles})> installPack(
  WidgetTester tester,
  Pack pack,
) async {
  final db = DemoRepository.memory();
  addTearDown(db.close);
  final profiles = (await tester.runAsync(() async {
    final catalog = Catalog(db.database);
    await catalog.install(pack);
    await catalog.activate(pack.key);
    return catalog.list();
  }))!;
  return (db: db, profiles: profiles);
}

/// Unverified variant of the synthetic pack: installs as unverified.
Pack unverifiedPack() {
  final Json raw = jsonDecode(syntheticPack()) as Json;
  raw['status'] = 'unverified';
  raw['packId'] = 'pending';
  return validatePack(jsonEncode(raw));
}

/// Pumps [Workspace] for [profile] on [tab] over the in-memory database.
Future<void> pumpWorkspace(
  WidgetTester tester, {
  required DemoRepository db,
  required Pack pack,
  required Profile profile,
  required List<Profile> profiles,
  required String tab,
  void Function(String)? select,
  void Function(Pack, Run)? play,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(db),
        packProvider(pack.key).overrideWith((_) async => pack),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Workspace(
            profile: profile,
            profiles: profiles,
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

void narrow(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 800);
  addTearDown(tester.view.reset);
}

/// Expands the collapsed 'More options' tile so its controls are built.
/// The tile can sit below the fold, so scroll it into view first.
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
    final (db: db, profiles: profiles) = await installPack(tester, pack);
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: profiles.single,
      profiles: profiles,
      tab: 'train',
      play: (_, run) => started = run,
    );
    await tester.tap(find.byKey(const ValueKey('focus_Opening ranges')));
    await tester.pumpAndSettle();
    // The description lists exactly the choices the selected spots offer.
    expect(find.text('5 spots · Fold, raise or call.'), findsOneWidget);
    final launch = find.byKey(const ValueKey('launch'));
    await tester.ensureVisible(launch);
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
    final (db: db, profiles: profiles) = await installPack(tester, pack);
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
      profile: profiles.single,
      profiles: profiles,
      tab: 'train',
      play: (_, run) => started = run,
    );
    // Restored canonical filters are visible in the dropdowns once the
    // advanced controls are expanded.
    await expandMoreOptions(tester);
    expect(find.text('Cold 4-bet'), findsOneWidget);
    // SB has no Facing 3-bet spot: the focus must drop the stale position.
    await tester.tap(find.byKey(const ValueKey('focus_Facing a 3-bet')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('focus_Facing a 3-bet')),
          )
          .selected,
      isTrue,
    );
    final launch = find.byKey(const ValueKey('launch'));
    await tester.ensureVisible(launch);
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(started?.filters['scenario'], 'Facing 3-bet');
    expect(started?.filters['actor'], isNull);
    expect(started?.filters['node'], isNull);
  }, timeout: kTimeout);

  testWidgets('Train all resets position, scenario and spot', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final (db: db, profiles: profiles) = await installPack(tester, pack);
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
      profile: profiles.single,
      profiles: profiles,
      tab: 'train',
      play: (_, run) => started = run,
    );
    await expandMoreOptions(tester);
    expect(find.text('Facing 3-bet'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('focus_Train all')));
    await tester.pumpAndSettle();
    expect(find.text('All scenarios'), findsOneWidget);
    final launch = find.byKey(const ValueKey('launch'));
    await tester.ensureVisible(launch);
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(started?.filters['actor'], isNull);
    expect(started?.filters['scenario'], isNull);
    expect(started?.filters['node'], isNull);
  }, timeout: kTimeout);

  testWidgets('focus descriptions follow the offered actions', (tester) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final (db: db, profiles: profiles) = await installPack(tester, pack);
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: profiles.single,
      profiles: profiles,
      tab: 'train',
    );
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
    final (db: db, profiles: profiles) = await installPack(tester, pack);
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
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: profiles.single,
      profiles: profiles,
      tab: 'train',
    );
    // The advanced controls are built lazily and stay hidden until tapped.
    expect(find.byKey(const ValueKey('Hero')), findsNothing);
    expect(find.byKey(const ValueKey('Spot')), findsNothing);
    expect(find.byKey(const ValueKey('Exercise')), findsNothing);
    expect(find.text('Cold 4-bet'), findsNothing);
    await expandMoreOptions(tester);
    // Restored preferences are visible after expansion.
    expect(find.byKey(const ValueKey('Hero')), findsOneWidget);
    expect(find.byKey(const ValueKey('Spot')), findsOneWidget);
    expect(find.byKey(const ValueKey('Exercise')), findsOneWidget);
    expect(find.text('Cold 4-bet'), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('Hero keeps a compatible focus and resets the spot', (
    tester,
  ) async {
    narrow(tester);
    final pack = validatePack(syntheticPack());
    final (db: db, profiles: profiles) = await installPack(tester, pack);
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: profiles.single,
      profiles: profiles,
      tab: 'train',
      play: (_, run) => started = run,
    );
    await expandMoreOptions(tester);
    await tester.tap(find.byKey(const ValueKey('focus_3-bet vs open')));
    await tester.pumpAndSettle();
    // Pick a spot first, then a position: the focus must survive.
    await tester.ensureVisible(find.byKey(const ValueKey('Spot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('Spot')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BTN · vs CO open to 3 BB').last);
    await tester.pumpAndSettle();
    final hero = find.byKey(const ValueKey('Hero'));
    await tester.ensureVisible(hero);
    await tester.pumpAndSettle();
    await tester.tap(hero);
    await tester.pumpAndSettle();
    // Only positions with a Facing open spot are offered, plus All.
    expect(find.text('BTN'), findsOneWidget);
    expect(find.text('BB'), findsOneWidget);
    expect(find.text('UTG'), findsNothing);
    await tester.tap(find.text('BTN'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('focus_3-bet vs open')))
          .selected,
      isTrue,
    );
    final launch = find.byKey(const ValueKey('launch'));
    await tester.ensureVisible(launch);
    await tester.pumpAndSettle();
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(started?.filters['actor'], 'BTN');
    expect(started?.filters['scenario'], 'Facing open');
    expect(started?.filters['node'], isNull);
  }, timeout: kTimeout);

  /// Unverified preview setup: focus Facing a 3-bet, hero CO, and select the
  /// single matching spot — CO facing BTN's 3-bet to 9 BB. T9s is reachable.
  Future<void> selectThreeBetMatchup(WidgetTester tester) async {
    await expandMoreOptions(tester);
    await tester.tap(find.byKey(const ValueKey('focus_Facing a 3-bet')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('Hero')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('Hero')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CO'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('Spot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('Spot')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CO · vs BTN 3-bet to 9 BB').last);
    await tester.pumpAndSettle();
  }

  testWidgets('preview launches the exact hand for a real matchup', (
    tester,
  ) async {
    narrow(tester);
    final pack = unverifiedPack();
    final (db: db, profiles: profiles) = await installPack(tester, pack);
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: profiles.single,
      profiles: profiles,
      tab: 'train',
      play: (_, run) => started = run,
    );
    await selectThreeBetMatchup(tester);
    // Exact hand entry appears once a specific spot is selected.
    final field = find.byKey(const ValueKey('previewHand'));
    expect(field, findsOneWidget);
    await tester.enterText(field, 'T9s');
    await tester.pumpAndSettle();
    expect(find.text('Preview hand'), findsOneWidget);
    await tester.tap(find.text('Preview hand'));
    await tester.pumpAndSettle();
    // One hand only, the exact class, the same unscored preview route.
    expect(find.byType(PreflopPreview), findsOneWidget);
    expect(find.text('Hand 1 / 1'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(PreflopPreview),
        matching: find.text('T9s'),
      ),
      findsOneWidget,
    );
    expect(started, isNull);
  }, timeout: kTimeout);

  testWidgets('preview hand validation and filter-change clearing', (
    tester,
  ) async {
    narrow(tester);
    final pack = unverifiedPack();
    final (db: db, profiles: profiles) = await installPack(tester, pack);
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: profiles.single,
      profiles: profiles,
      tab: 'train',
    );
    await selectThreeBetMatchup(tester);
    final field = find.byKey(const ValueKey('previewHand'));
    final launch = find.byKey(const ValueKey('launch'));
    // Unknown class: inline error, launch disabled.
    await tester.enterText(field, 'ZZ9');
    await tester.pumpAndSettle();
    expect(find.text('Unknown hand class.'), findsOneWidget);
    expect(tester.widget<FilledButton>(launch).onPressed, isNull);
    // Known class, unreachable in this spot: only 22 is cut from the tree.
    await tester.enterText(field, '22');
    await tester.pumpAndSettle();
    expect(find.text('22 is not reachable in this spot.'), findsOneWidget);
    expect(tester.widget<FilledButton>(launch).onPressed, isNull);
    // Empty deals random hands as before.
    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(find.text('Preview 10 hands'), findsOneWidget);
    expect(tester.widget<FilledButton>(launch).onPressed, isNotNull);
    // Any filter change clears the exact hand.
    await tester.enterText(field, 'T9s');
    await tester.pumpAndSettle();
    expect(find.text('Preview hand'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('Spot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('Spot')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All matching spots').last);
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    await tester.tap(find.byKey(const ValueKey('Spot')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CO · vs BTN 3-bet to 9 BB').last);
    await tester.pumpAndSettle();
    expect(field, findsOneWidget);
    expect(find.text('Preview 10 hands'), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('unverified Preflop previews without storing anything', (
    tester,
  ) async {
    narrow(tester);
    final pack = unverifiedPack();
    final (db: db, profiles: profiles) = await installPack(tester, pack);
    Run? started;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: profiles.single,
      profiles: profiles,
      tab: 'train',
      play: (_, run) => started = run,
    );
    expect(find.text('Unverified · preview only'), findsOneWidget);
    expect(find.text('Preview 10 hands'), findsOneWidget);
    expect(find.textContaining('Start'), findsNothing);
    // Previews count for the streak: the personal best tile is visible.
    expect(find.byKey(const ValueKey('streak-best')), findsOneWidget);
    expect(find.text('Best streak: 0'), findsOneWidget);
    // Preview keeps focus/hero/spot/scenario only: no exercise, count or
    // timer prefs.
    expect(find.byKey(const ValueKey('Exercise')), findsNothing);
    expect(find.byKey(const ValueKey('Questions')), findsNothing);
    expect(find.byKey(const ValueKey('focus_Train all')), findsOneWidget);
    await tester.tap(find.text('Preview 10 hands'));
    await tester.pumpAndSettle();
    expect(find.byType(PreflopPreview), findsOneWidget);
    expect(started, isNull);
    // Nothing is written: no run, no saved scores, no settings.
    final store = StudyStore(db.database);
    final runs = await tester.runAsync(() => store.history(pack.key));
    expect(runs, isEmpty);
    final prefs = await tester.runAsync(
      () => store.setting('train:${pack.key}'),
    );
    expect(prefs, isEmpty);
  }, timeout: kTimeout);

  testWidgets('best streak tile shows the stored best for scored profiles', (
    tester,
  ) async {
    narrow(tester);
    final pack = unverifiedPack();
    final (db: db, profiles: _) = await installPack(tester, pack);
    // Flip the stored row to a verified, non-demo profile: the workspace body
    // (not the preview gate) is the scored surface.
    await tester.runAsync(() async {
      await db.database.customStatement(
        'UPDATE packs SET demo=0, verified=1, record=? WHERE key=?',
        ['manual check', pack.key],
      );
      await StudyStore(db.database)
          .saveSetting('streak:${pack.key}', {'best': 3, 'updatedAtMs': 0});
    });
    final scored = (await tester.runAsync(() => Catalog(db.database).list()))!;
    expect(scored.single.demo, isFalse);
    expect(scored.single.verified, isTrue);
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: scored.single,
      profiles: scored,
      tab: 'train',
    );
    expect(find.byKey(const ValueKey('streak-best')), findsOneWidget);
    expect(find.text('Best streak: 3'), findsOneWidget);
    expect(
      find.text(
        'Longest run of correct answers in a row on this pack. '
        'Saved on this device only.',
      ),
      findsOneWidget,
    );
  }, timeout: kTimeout);

  testWidgets('demo profile hides the best streak tile', (tester) async {
    narrow(tester);
    // The synthetic pack installs as demo status: no personal statistics.
    final pack = validatePack(syntheticPack());
    final (db: db, profiles: profiles) = await installPack(tester, pack);
    expect(profiles.single.demo, isTrue);
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: profiles.single,
      profiles: profiles,
      tab: 'train',
    );
    expect(
      find.text('Synthetic demo · not for study or personal statistics'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('streak-best')), findsNothing);
  }, timeout: kTimeout);

  testWidgets('unverified Home/Review gate directs to Ranges & Preflop', (
    tester,
  ) async {
    narrow(tester);
    final pack = unverifiedPack();
    final (db: db, profiles: profiles) = await installPack(tester, pack);
    String? selected;
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: profiles.single,
      profiles: profiles,
      tab: 'review',
      select: (name) => selected = name,
    );
    expect(find.textContaining('Unverified · preview only'), findsOneWidget);
    expect(find.textContaining('Ranges and Preflop'), findsOneWidget);
    expect(find.byType(StudyHistory), findsNothing);
    expect(find.text('Preview 10 hands'), findsNothing);
    await tester.tap(find.text('Preflop preview'));
    expect(selected, 'train');
    await tester.tap(find.text('Browse ranges'));
    expect(selected, 'ranges');
  }, timeout: kTimeout);

  testWidgets('unverified Ranges opens the read-only library', (tester) async {
    narrow(tester);
    final pack = unverifiedPack();
    final (db: db, profiles: profiles) = await installPack(tester, pack);
    await pumpWorkspace(
      tester,
      db: db,
      pack: pack,
      profile: profiles.single,
      profiles: profiles,
      tab: 'ranges',
    );
    expect(find.byType(StudyLibrary), findsOneWidget);
    // Preview browse: no comparison and no reconstruction.
    expect(find.byKey(const ValueKey('compareProfile')), findsNothing);
    expect(find.byKey(const ValueKey('modeToggle')), findsNothing);
    expect(find.byKey(const ValueKey('node_co-rfi')), findsOneWidget);
  }, timeout: kTimeout);
}
