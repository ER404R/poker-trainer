// The library is independent of storage and walks one guided flow:
// position first, then the situation; facing spots add the opponent.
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

  testWidgets('position chips open the opening range directly', (tester) async {
    await pump(tester);
    expect(tester.takeException(), isNull);
    // Brief §8: the header is 'Ranges' plus one plain chart-identity line.
    expect(find.text('Ranges'), findsOneWidget);
    expect(find.text(chartIdentity(pack)), findsOneWidget);
    // Only positions this pack actually contains.
    for (final String seat in ['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB']) {
      expect(find.byKey(ValueKey<String>('pos_$seat')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('pos_CO')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('scen_RFI')));
    await tester.pumpAndSettle();
    // The opening range opens immediately, titled with the friendly label.
    expect(find.text(preflopSpotLabel(spotById('co-rfi'))), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('facing situations ask for the opponent position', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('pos_BTN')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('scen_Facing open')));
    await tester.pumpAndSettle();
    // The opponent chip appears before the range resolves.
    expect(find.byKey(const ValueKey('opp_CO')), findsOneWidget);
    expect(find.text(preflopSpotLabel(spotById('btn-co'))), findsNothing);
    await tester.tap(find.byKey(const ValueKey('opp_CO')));
    await tester.pumpAndSettle();
    expect(find.text(preflopSpotLabel(spotById('btn-co'))), findsOneWidget);
  }, timeout: kTimeout);

  testWidgets('a partial pack still marks the missing row', (tester) async {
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
    await tester.tap(find.byKey(const ValueKey('pos_CO')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('scen_RFI')));
    await tester.runAsync(() async {
      await tester.pumpAndSettle();
    });
    // The missing row is marked honestly inside the explorer instead.
    final SemanticsHandle semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.byKey(const ValueKey('cell_AA'))).label,
      contains('AA unavailable'),
    );
    semantics.dispose();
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

  testWidgets('narrow windows and scaled text keep the chips reachable', (
    tester,
  ) async {
    for (final (Size size, double scale) in [
      (const Size(320, 640), 1.0),
      (const Size(360, 800), 1.3),
      (const Size(360, 800), 1.4),
    ]) {
      await pump(tester, size: size, textScale: scale);
      expect(tester.takeException(), isNull, reason: 'at $size scale $scale');
      expect(
        find.byKey(const ValueKey('pos_UTG')),
        findsOneWidget,
        reason: 'position chips stay reachable at $size',
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  }, timeout: kTimeout);
}
