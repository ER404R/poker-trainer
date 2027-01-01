// The library is independent of storage, including during reconstruction.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/labels.dart'
    show chartIdentity, preflopSpotLabel;
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/library.dart';
import 'package:poker_trainer/study/types.dart';

const Timeout kTimeout = Timeout(Duration(seconds: 60));

void main() {
  late Pack pack;

  setUp(() {
    pack = validatePack(syntheticPack());
  });

  Spot spotById(String id) => pack.nodes.singleWhere((s) => s.id == id);

  /// A dropdown menu item: menu rows carry maxLines 1 with ellipsis, page
  /// content (position headers, tile titles) does not, so item taps stay
  /// unambiguous against the grouped list behind the open menu.
  Finder menuItem(String text) => find.byWidgetPredicate(
    (w) => w is Text && w.data == text && w.maxLines == 1,
  );

  Future<void> pump(
    WidgetTester tester, {
    Pack? active,
    Size size = const Size(360, 800),
    double textScale = 1.0,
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
        home: StudyLibrary(pack: active ?? pack),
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
    });
  }

  testWidgets(
    'lists every spot with friendly labels at 360x800 without overflow',
    (tester) async {
      await pump(tester);
      expect(tester.takeException(), isNull);
      // Brief §8: the header is 'Ranges' plus one plain chart-identity
      // line; grouped rows carry the position as a section header and the
      // situation as the row title — no raw ids, no row counts.
      expect(find.text('Ranges'), findsOneWidget);
      expect(find.text(chartIdentity(pack)), findsOneWidget);
      expect(find.text('Open first in'), findsWidgets);
      expect(find.text('CO'), findsOneWidget);
      expect(find.text('co-rfi'), findsNothing);
      expect(find.textContaining('100 BB stack'), findsNothing);
      // The tile list is virtualized: scroll to the BTN facing-open tile.
      await tester.runAsync(() async {
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('node_btn-co')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
      });
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('node_btn-co')),
          matching: find.text('vs CO open to 3 BB'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining(pack.key), findsNothing);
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
      expect(menuItem(actor), findsOneWidget);
    }
    await tester.tap(menuItem('BTN'));
    await tester.pumpAndSettle();
    final int btnSpots = pack.nodes.where((s) => s.actor == 'BTN').length;
    expect(
      find.text('Spots ($btnSpots of ${pack.nodes.length})'),
      findsOneWidget,
    );
    // Only BTN survives: its own RFI spot and the BTN facing-open situation.
    expect(find.text('Open first in'), findsOneWidget);
    expect(find.text('vs CO open to 3 BB'), findsOneWidget);
    expect(find.text('HJ'), findsNothing);
    expect(find.text(preflopSpotLabel(spotById('co-rfi'))), findsNothing);

    // Combining both filters narrows to the exact intersection.
    await tester.tap(find.byKey(const ValueKey('filterScenario')));
    await tester.pumpAndSettle();
    await tester.tap(menuItem('Facing open'));
    await tester.pumpAndSettle();
    expect(find.text('Spots (1 of ${pack.nodes.length})'), findsOneWidget);
    expect(find.text('vs CO open to 3 BB'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, timeout: kTimeout);

  testWidgets('filters that match nothing say so honestly', (tester) async {
    await pump(tester);
    // 'Blind option' only exists for BB, so pairing it with BTN is empty.
    await tester.tap(find.byKey(const ValueKey('filterActor')));
    await tester.pumpAndSettle();
    await tester.tap(menuItem('BTN'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filterScenario')));
    await tester.pumpAndSettle();
    await tester.tap(menuItem('Blind option'));
    await tester.pumpAndSettle();
    expect(find.text('No spots match these filters.'), findsOneWidget);
    expect(find.text('Spots (0 of ${pack.nodes.length})'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, timeout: kTimeout);

  testWidgets('reconstruction gives feedback without a log or new session', (
    tester,
  ) async {
    await pump(tester);
    await reconstructCoRfi(tester);
    expect(find.byKey(const ValueKey('scoreLine')), findsOneWidget);
    expect(find.byKey(const ValueKey('submitButton')), findsNothing);
    expect(find.byKey(const ValueKey('practiseButton')), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Ranges'), findsOneWidget);
    expect(find.text('Previous drawings'), findsNothing);
    expect(find.byKey(const ValueKey('node_co-rfi')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('node_co-rfi')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scoreLine')), findsNothing);
    expect(find.byKey(const ValueKey('submitButton')), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('partial packs stay label-only; the matrix marks the gap', (
    tester,
  ) async {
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
    // Brief §8: the tile carries the friendly situation label only — the
    // position is the section header, no raw ids, no row counts.
    expect(find.text('Open first in'), findsWidgets);
    expect(find.text('CO'), findsOneWidget);
    expect(find.text('co-rfi'), findsNothing);
    // The missing row is marked honestly inside the matrix instead.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('node_co-rfi')));
      await tester.pumpAndSettle();
    });
    final SemanticsHandle semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.byKey(const ValueKey('cell_AA'))).label,
      contains('AA unavailable'),
    );
    semantics.dispose();
    expect(tester.takeException(), isNull);
  }, timeout: kTimeout);

  testWidgets('tapping a spot follows the selected mode', (tester) async {
    await pump(tester);
    // Browse/Reconstruct segment: switching on shows the draw hint.
    await tester.tap(find.text('Reconstruct'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Drawings aren’t saved'), findsOneWidget);
    expect(find.byTooltip('Spot options'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('node_co-rfi')));
    await tester.pumpAndSettle();
    // The matrix opened in reconstruct mode: the diff segment stays hidden.
    expect(find.text('Grid'), findsOneWidget);
    expect(find.text('Diff'), findsNothing);
    expect(tester.takeException(), isNull);
  }, timeout: kTimeout);

  testWidgets('the identity line ignores pack status', (tester) async {
    final Json raw = jsonDecode(syntheticPack()) as Json;
    raw['status'] = 'verified';
    raw['packId'] = 'claimed';
    final Pack claimed = validatePack(jsonEncode(raw));
    // The app ships one chart set: the identity line is plain structure
    // (seats · stack · rake · source), never status or pack key.
    await pump(tester, active: claimed);
    expect(find.text(chartIdentity(claimed)), findsOneWidget);
    expect(find.text(chartIdentity(pack)), findsOneWidget);
    expect(find.textContaining('verified'), findsNothing);
    expect(find.textContaining(claimed.key), findsNothing);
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
      expect(find.text('Open first in'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  }, timeout: kTimeout);
}
