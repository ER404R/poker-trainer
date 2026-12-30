// Milestone 3 widget tests for the embedded Ranges-tab study library
// (spec §4, §5 Reconstruct, §6A.A.4, §6B). Everything runs against the real
// in-memory repository database, so persistence uses the production
// catalog and study store. Database reads/writes and catalog isolates need
// the real event loop: every DB-dependent interaction runs inside
// [WidgetTester.runAsync] so the fake-async zone never waits on real work.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/catalog.dart';
import 'package:poker_trainer/packs/classes.dart' show handNames;
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/library.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

const Timeout kTimeout = Timeout(Duration(seconds: 60));

void main() {
  late DemoRepository repo;
  late Catalog catalog;
  late StudyStore store;
  late Pack pack;
  late Pack depth200;
  late List<Profile> profiles;

  setUp(() async {
    repo = DemoRepository.memory();
    catalog = repo.catalog;
    store = StudyStore(repo.database);
    pack = validatePack(syntheticPack());
    depth200 = validatePack(syntheticPack(depth: 200));
    await catalog.install(pack);
    await catalog.install(depth200);
    profiles = await catalog.list();
  });
  tearDown(() => repo.close());

  Future<void> pump(
    WidgetTester tester, {
    void Function(List<Prompt>)? practise,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: ColorScheme.dark()),
        home: StudyLibrary(
          pack: pack,
          profiles: profiles,
          catalog: catalog,
          store: store,
          practise: practise ?? (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Pumps in the real-async zone until [finder] matches. Isolate messages
  /// (catalog loads) are delivered only on the real event loop, so each
  /// iteration yields to it with a real delay before pumping the UI.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    await tester.runAsync(() async {
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await tester.pumpAndSettle();
        if (finder.evaluate().isNotEmpty) return;
      }
    });
  }

  /// Selects a comparison profile: the dropdown triggers a real catalog
  /// isolate load, so the interaction runs in the real-async zone. [item] is
  /// the exact menu label '<status> · <key>'.
  Future<void> selectCompare(WidgetTester tester, String item) async {
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('compareProfile')));
      await tester.pump();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    });
    await waitFor(tester, find.byKey(const ValueKey('compareActive')));
  }

  /// Opens co-rfi in reconstruct mode, applies the AKs baseline and submits.
  Future<void> reconstructCoRfi(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.text('Reconstruct'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('node_co-rfi')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cell_AKs')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('splitApply')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('submitButton')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      // The post-pop drawing refresh is a real database read; give it a few
      // real-async pumps, then scroll the virtualized list to the section.
      for (var i = 0; i < 10; i++) {
        await tester.pumpAndSettle();
      }
      await tester.scrollUntilVisible(
        find.text('Previous drawings'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    });
  }

  testWidgets('lists every spot and renders at 360x800 without overflow', (
    tester,
  ) async {
    await pump(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('CO • RFI'), findsOneWidget);
    expect(find.text('BTN • Facing open'), findsOneWidget);
    expect(find.text('co-rfi'), findsOneWidget);
    expect(find.text('synthetic-6-100@2 • Demo'), findsOneWidget);
    expect(find.textContaining('100 BB stack'), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('reconstruct submit persists a drawing and lists it', (
    tester,
  ) async {
    await pump(tester);
    await reconstructCoRfi(tester);
    await tester.runAsync(() async {
      expect(await store.drawings(pack.key), hasLength(1));
    });
    expect(find.text('Previous drawings'), findsOneWidget);
    expect(find.textContaining('Saved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, timeout: kTimeout);

  testWidgets('previous drawing reopens the exact read-only result', (
    tester,
  ) async {
    await pump(tester);
    await reconstructCoRfi(tester);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('drawing_0')));
      await tester.pumpAndSettle();
    });
    // Exact result: locked, no editing controls, no re-submit.
    expect(find.byKey(const ValueKey('scoreLine')), findsOneWidget);
    expect(find.byKey(const ValueKey('submitButton')), findsNothing);
    expect(find.text('Grid'), findsNothing);
  }, timeout: kTimeout);

  testWidgets('practise pops the matrix route first and receives gap prompts', (
    tester,
  ) async {
    final List<List<Prompt>> practised = [];
    await pump(tester, practise: practised.add);
    await tester.runAsync(() async {
      await tester.tap(find.text('Reconstruct'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('node_co-rfi')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cell_AKs')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('splitApply')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('submitButton')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('practiseButton')),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('practiseButton')));
      await tester.pumpAndSettle();
    });
    // The matrix route is gone before the practice prompts arrive.
    expect(find.text('CO • RFI • synthetic-6-100'), findsNothing);
    expect(practised, hasLength(1));
    expect(practised.single, isNotEmpty);
    expect(practised.single.length, lessThanOrEqualTo(3));
    for (final Prompt prompt in practised.single) {
      expect(prompt.node, 'co-rfi');
      expect(prompt.mode, Mode.repair);
      expect(prompt.reason, 'top gaps');
      expect(handNames.contains(prompt.hand), isTrue);
    }
  }, timeout: kTimeout);

  testWidgets('across-profile comparison shows both labels in the diff grid', (
    tester,
  ) async {
    await pump(tester);
    await selectCompare(tester, 'Demo · synthetic-6-200@2');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('node_co-rfi')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Diff'));
      await tester.pumpAndSettle();
    });
    expect(find.byKey(const ValueKey('diffLabels')), findsOneWidget);
    final String labels = tester
        .widget<Text>(find.byKey(const ValueKey('diffLabels')))
        .data!;
    expect(labels, contains('synthetic-6-100@2 co-rfi'));
    expect(labels, contains('synthetic-6-200@2 co-rfi'));
    expect(tester.takeException(), isNull);
  }, timeout: kTimeout);

  testWidgets('within-profile comparison pairs RFI positions', (tester) async {
    await pump(tester);
    // Compare with the same pack: position contrasts inside it.
    await selectCompare(tester, 'Demo · synthetic-6-100@2');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('node_co-rfi')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Diff'));
      await tester.pumpAndSettle();
    });
    final String labels = tester
        .widget<Text>(find.byKey(const ValueKey('diffLabels')))
        .data!;
    // First strict match for co-rfi is the UTG open (node order).
    expect(labels, contains('utg-rfi'));
  }, timeout: kTimeout);

  testWidgets('unverified profiles stay out of the comparison list', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final Json raw = jsonDecode(syntheticPack()) as Json;
      raw['status'] = 'unverified';
      raw['packId'] = 'pending';
      await catalog.install(validatePack(jsonEncode(raw)));
      profiles = await catalog.list();
    });
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('compareProfile')));
    await tester.pumpAndSettle();
    expect(find.text('Unverified · pending@1'), findsNothing);
    expect(find.text('Demo · synthetic-6-100@2'), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('spots without a strict match are labelled on the tile', (
    tester,
  ) async {
    await pump(tester);
    // Within the same pack, vs-shove (fold/call only) has no strict partner:
    // no other node models exactly those actions from another seat.
    await selectCompare(tester, 'Demo · synthetic-6-100@2');
    // co-rfi has position matches, so its tile keeps the plain id.
    expect(find.text('co-rfi'), findsOneWidget);
    // The tile list is virtualized: vs-shove is the last node, below the fold.
    await tester.runAsync(() async {
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('node_vs-shove')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    });
    expect(find.text('vs-shove • no comparable spot'), findsOneWidget);
  }, timeout: kTimeout);
}
