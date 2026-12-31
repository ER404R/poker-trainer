// Milestone 3 widget tests for the embedded Ranges-tab study library
// (spec §4, §5 Reconstruct, §6A.A.4): friendly spot labels, compact
// position/scenario filters, secondary reconstruction controls, honest
// partial-pack rows and the read-only unverified preview. Everything runs
// against the real in-memory repository database, so persistence uses the
// production study store. The app ships one chart set, so there is nothing
// to compare against. Database reads/writes need the real event loop: every
// DB-dependent interaction runs inside [WidgetTester.runAsync] so the
// fake-async zone never waits on real work.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/classes.dart' show handNames;
import 'package:poker_trainer/packs/labels.dart' show preflopSpotLabel;
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/library.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

const Timeout kTimeout = Timeout(Duration(seconds: 60));

void main() {
  late DemoRepository repo;
  late StudyStore store;
  late Pack pack;

  setUp(() {
    repo = DemoRepository.memory();
    store = StudyStore(repo.database);
    pack = validatePack(syntheticPack());
  });
  tearDown(() => repo.close());

  Spot spotById(String id) => pack.nodes.singleWhere((s) => s.id == id);

  Future<void> pump(
    WidgetTester tester, {
    Pack? active,
    bool previewOnly = false,
    Size size = const Size(360, 800),
    double textScale = 1.0,
    void Function(List<Prompt>)? practise,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: ColorScheme.dark()),
        home: StudyLibrary(
          pack: active ?? pack,
          store: store,
          previewOnly: previewOnly,
          practise: practise ?? (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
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

  testWidgets(
    'lists every spot with friendly labels at 360x800 without overflow',
    (tester) async {
      await pump(tester);
      expect(tester.takeException(), isNull);
      // Friendly labels replace the raw actor/scenario titles; the node id
      // stays as a small secondary subtitle, never the main label.
      expect(find.text(preflopSpotLabel(spotById('co-rfi'))), findsOneWidget);
      expect(find.text('co-rfi'), findsOneWidget);
      expect(find.text('CO • RFI'), findsNothing);
      // The tile list is virtualized: scroll to the BTN facing-open tile.
      await tester.runAsync(() async {
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('node_btn-co')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
      });
      await tester.pumpAndSettle();
      expect(find.text(preflopSpotLabel(spotById('btn-co'))), findsOneWidget);
      expect(find.text('synthetic-6-100@2 • Demo'), findsOneWidget);
      expect(find.textContaining('100 BB stack'), findsOneWidget);
    },
    timeout: kTimeout,
  );

  testWidgets('position and scenario filters offer only actual pack choices', (
    tester,
  ) async {
    await pump(tester);
    // The position menu holds an 'All' entry (also shown as the closed
    // hint) plus the actors this pack actually contains.
    await tester.tap(find.byKey(const ValueKey('filterActor')));
    await tester.pumpAndSettle();
    expect(find.text('All positions'), findsWidgets);
    for (final String actor in ['UTG', 'BTN', 'BB']) {
      expect(find.text(actor), findsOneWidget);
    }
    await tester.tap(find.text('BTN'));
    await tester.pumpAndSettle();
    final int btnSpots = pack.nodes.where((s) => s.actor == 'BTN').length;
    expect(
      find.text('Spots ($btnSpots of ${pack.nodes.length})'),
      findsOneWidget,
    );
    expect(find.text(preflopSpotLabel(spotById('co-rfi'))), findsNothing);
    expect(find.text(preflopSpotLabel(spotById('btn-co'))), findsOneWidget);

    // Combining both filters narrows to the exact intersection.
    await tester.tap(find.byKey(const ValueKey('filterScenario')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Facing open'));
    await tester.pumpAndSettle();
    expect(find.text('Spots (1 of ${pack.nodes.length})'), findsOneWidget);
    expect(find.text(preflopSpotLabel(spotById('btn-co'))), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, timeout: kTimeout);

  testWidgets('filters that match nothing say so honestly', (tester) async {
    await pump(tester);
    // 'Blind option' only exists for BB, so pairing it with BTN is empty.
    await tester.tap(find.byKey(const ValueKey('filterActor')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BTN'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filterScenario')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blind option'));
    await tester.pumpAndSettle();
    expect(find.text('No spots match these filters.'), findsOneWidget);
    expect(find.text('Spots (0 of ${pack.nodes.length})'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
    expect(
      find.text('${preflopSpotLabel(spotById('co-rfi'))} • synthetic-6-100'),
      findsNothing,
    );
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

  testWidgets('partial packs report missing rows on the tile', (tester) async {
    final Json raw = jsonDecode(syntheticPack()) as Json;
    raw['packId'] = 'partial';
    // The third node is co-rfi: drop one hand row so the pack is partial.
    final List<dynamic> nodes = raw['nodes'] as List<dynamic>;
    final Json coRfi = Json.from(nodes[2] as Map);
    final Json hands = Json.from(coRfi['hands'] as Map);
    hands.remove('AA'); // one row missing: stay honest about it
    coRfi['hands'] = hands;
    nodes[2] = coRfi;
    final Pack partial = validatePack(jsonEncode(raw));
    expect(partial.nodes[2].id, 'co-rfi');
    expect(partial.nodes[2].hands.length, kHandClassCount - 1);
    await pump(tester, active: partial);
    expect(
      find.text('co-rfi • ${kHandClassCount - 1}/$kHandClassCount rows'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }, timeout: kTimeout);

  testWidgets('preview only is read-only and fetches no drawings', (
    tester,
  ) async {
    // A saved drawing exists for the pack: a preview must not fetch it.
    await tester.runAsync(() async {
      await store.draw(pack.key, 'co-rfi', {
        for (final String name in handNames) name: [0.5, 0.5],
      });
    });
    await pump(tester, previewOnly: true);
    expect(find.textContaining('Unverified · preview only'), findsOneWidget);
    expect(find.text('Reconstruct'), findsNothing);
    expect(find.text('Previous drawings'), findsNothing);
    expect(tester.takeException(), isNull);

    // Opening a spot keeps browsing: the matrix is read-only and labelled.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('node_co-rfi')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cell_AKs')));
      await tester.pumpAndSettle();
    });
    expect(find.byKey(const ValueKey('previewOnlyLabel')), findsOneWidget);
    expect(find.text('Unverified · preview only'), findsOneWidget);
    expect(find.text('AKs • 4 combos'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('submitButton')), findsNothing);
    expect(find.text('Diff'), findsNothing);
    expect(find.byKey(const ValueKey('practiseButton')), findsNothing);
    expect(tester.takeException(), isNull);
  }, timeout: kTimeout);

  testWidgets('the status line comes from the pack itself', (tester) async {
    final Json raw = jsonDecode(syntheticPack()) as Json;
    raw['status'] = 'verified';
    raw['packId'] = 'claimed';
    final Pack claimed = validatePack(jsonEncode(raw));
    // The one chart's own status is the only source now.
    await pump(tester, active: claimed);
    expect(find.text('${claimed.key} • verified'), findsOneWidget);
    // Preview: the label overrides every claim.
    await pump(tester, active: claimed, previewOnly: true);
    expect(
      find.text('${claimed.key} • Unverified · preview only'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }, timeout: kTimeout);

  testWidgets('narrow windows and scaled text keep the browse header intact', (
    tester,
  ) async {
    for (final (size, scale) in [
      (const Size(320, 640), 1.0),
      (const Size(360, 800), 1.3),
      (const Size(360, 800), 1.4),
    ]) {
      await pump(tester, size: size, textScale: scale);
      expect(tester.takeException(), isNull, reason: 'at $size scale $scale');
      expect(
        find.byKey(const ValueKey('filterActor')),
        findsOneWidget,
        reason: 'filters stay reachable at $size',
      );
      // Both filters keep a >=48dp touch target at every size.
      expect(
        tester.getSize(find.byKey(const ValueKey('filterActor'))).height,
        greaterThanOrEqualTo(48),
        reason: 'position filter tap height at $size scale $scale',
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('filterScenario'))).height,
        greaterThanOrEqualTo(48),
        reason: 'scenario filter tap height at $size scale $scale',
      );
      expect(find.text(preflopSpotLabel(spotById('co-rfi'))), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  }, timeout: kTimeout);
}
