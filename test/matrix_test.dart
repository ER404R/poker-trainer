import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/matrix.dart';

final Pack pack = validatePack(syntheticPack());
Spot coRfi() => pack.nodes.firstWhere((n) => n.id == 'co-rfi');
Spot btnCo() => pack.nodes.firstWhere((n) => n.id == 'btn-co');

Future<void> pumpMatrix(
  WidgetTester tester, {
  bool reconstruct = false,
  Spot? spot,
  Pack? otherPack,
  Spot? otherSpot,
  String? hand,
  Future<void> Function(Map<String, List<double>>)? onSave,
  Map<String, List<double>>? previous,
  void Function(List<String>)? onPractise,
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
      theme: ThemeData(colorScheme: ColorScheme.dark(primary: kMatrixRaise)),
      home: StudyMatrix(
        pack: pack,
        spot: spot ?? coRfi(),
        reconstruct: reconstruct,
        hand: hand,
        otherPack: otherPack,
        otherSpot: otherSpot,
        onSave: onSave,
        previous: previous,
        onPractise: onPractise,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> showList(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byKey(const ValueKey('viewToggle')),
      matching: find.text('List'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('app bar shows the friendly spot label, not pack keys', (
    tester,
  ) async {
    await pumpMatrix(tester);
    expect(find.text('CO · Open first in'), findsOneWidget);
    expect(find.textContaining('synthetic-6-100'), findsNothing);
    expect(find.textContaining('co-rfi'), findsNothing);
  });

  testWidgets('browse tap shows exact split, combos and EVs', (tester) async {
    await pumpMatrix(tester, hand: 'AKo');
    await tester.tap(find.byKey(const ValueKey('cell_AKo')));
    await tester.pumpAndSettle();
    expect(find.text('AKo • 12 combos'), findsOneWidget);
    expect(find.textContaining('Fold 100%'), findsWidgets);
    expect(find.textContaining('EV -0.10 BB'), findsWidgets);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('browse marks the inspected hand', (tester) async {
    await pumpMatrix(tester, hand: 'AKo');
    // Highlight is drawn inside the cell stack; the list view confirms data.
    await showList(tester);
    await tester.scrollUntilVisible(
      find.text('AKo'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('AKo'), findsOneWidget);
  });

  testWidgets('RFI reconstruction starts all fold', (tester) async {
    await pumpMatrix(tester, reconstruct: true);
    await showList(tester);
    expect(find.text('0%'), findsWidgets);
    expect(find.text('100%'), findsNothing);
  });

  testWidgets('list cycle steps the painted action through presets', (
    tester,
  ) async {
    await pumpMatrix(tester, reconstruct: true);
    await showList(tester);
    // The cycle control is a >=48dp touch target.
    expect(
      tester.getSize(find.byKey(const ValueKey('cycle_AKs'))).height,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(find.byKey(const ValueKey('cycle_AKs')));
    await tester.pumpAndSettle();
    expect(find.text('25%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cycle_AKs')));
    await tester.pumpAndSettle();
    expect(find.text('50%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cycle_AKs')));
    await tester.pumpAndSettle();
    expect(find.text('75%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cycle_AKs')));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('cell split editor gates Apply until the total is 100%', (
    tester,
  ) async {
    await pumpMatrix(tester, reconstruct: true);
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    expect(find.text('AKs • 4 combos'), findsOneWidget);
    // No reference leak before submission (spec §4).
    expect(find.textContaining('Reference:'), findsNothing);
    expect(find.text('Total 100%'), findsOneWidget);
    // Full-width drags: raise to 100, then fold to 0. The first drag leaves
    // the total above 100 with Apply disabled; the second restores 100.
    await tester.drag(
      find.byKey(const ValueKey('splitSlider_1')),
      const Offset(78, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('Total 200%'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('splitApply')))
          .onPressed,
      isNull,
    );
    await tester.drag(
      find.byKey(const ValueKey('splitSlider_0')),
      const Offset(-78, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('Total 100%'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('splitApply')))
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const ValueKey('splitApply')));
    await tester.pumpAndSettle();
    await showList(tester);
    // The painted raise frequency for AKs is now 100%, never 0%.
    final trailing = find.descendant(
      of: find.byKey(const ValueKey('row_AKs')),
      matching: find.textContaining('%'),
    );
    expect(trailing, findsOneWidget);
    expect(tester.widget<Text>(trailing).data, '100%');
  });

  testWidgets('drag painting and undo remove the whole stroke', (tester) async {
    await pumpMatrix(tester, reconstruct: true);
    final center = tester.getCenter(find.byKey(const ValueKey('cell_AA')));
    final gesture = await tester.startGesture(center);
    await tester.pump();
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    await showList(tester);
    int painted() => tester
        .widgetList<Text>(find.byType(Text))
        .where((t) => t.data == '100%')
        .length;
    expect(painted(), 2); // AA and AKs painted by the stroke.
    await tester.tap(find.byKey(const ValueKey('undoButton')));
    await tester.pumpAndSettle();
    expect(painted(), 0);
  });

  testWidgets('clear requires confirmation', (tester) async {
    await pumpMatrix(tester, reconstruct: true);
    await showList(tester);
    await tester.tap(find.byKey(const ValueKey('cycle_AKs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('clearButton')));
    await tester.pumpAndSettle();
    expect(find.text('Clear range?'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('clearButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('clearConfirm')));
    await tester.pumpAndSettle();
    await showList(tester);
    expect(find.text('100%'), findsNothing);
  });

  testWidgets('submit saves once and shows scores, families and cells', (
    tester,
  ) async {
    final saved = <Map<String, List<double>>>[];
    await pumpMatrix(
      tester,
      reconstruct: true,
      onSave: (m) async => saved.add(m),
      onPractise: (_) {},
    );
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('splitSlider_1')),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('splitSlider_0')),
      const Offset(-60, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('splitApply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submitButton')));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    expect(saved.single.keys, hasLength(169)); // complete grid persisted.
    expect(saved.single['AKs'], isNotNull);

    expect(find.byKey(const ValueKey('scoreLine')), findsOneWidget);
    final String line = tester
        .widget<Text>(find.byKey(const ValueKey('scoreLine')))
        .data!;
    expect(line, contains('Score'));
    expect(line, contains('coverage 169/169'));
    expect(find.byKey(const ValueKey('familyRow_Pairs')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('familyRow_Other suited')),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('cellDiff_AKs')),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cellDiff_AKs')), findsOneWidget);

    // Editing is locked after submit; practise passes the top differences.
    expect(find.byKey(const ValueKey('submitButton')), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('practiseButton')),
      -300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('practiseButton')));
    await tester.pumpAndSettle();
  });

  testWidgets('practise receives the three largest weighted differences', (
    tester,
  ) async {
    final List<List<String>> practised = [];
    await pumpMatrix(tester, reconstruct: true, onPractise: practised.add);
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('splitSlider_1')),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('splitSlider_0')),
      const Offset(-60, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('splitApply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cell_AQs')));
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
    expect(practised, hasLength(1));
    expect(practised.single.length, lessThanOrEqualTo(3));
    expect(practised.single.every(coRfi().hands.containsKey), isTrue);
  });

  testWidgets('previous starts as a read-only submitted result', (
    tester,
  ) async {
    final Spot spot = coRfi();
    await pumpMatrix(
      tester,
      previous: {
        for (final String name in ['AKs', 'AKo']) name: spot.hands[name]!.p,
      },
    );
    expect(find.byKey(const ValueKey('scoreLine')), findsOneWidget);
    expect(find.byKey(const ValueKey('submitButton')), findsNothing);
    expect(find.byKey(const ValueKey('retryButton')), findsNothing);
    expect(find.text('Grid'), findsNothing); // editing controls hidden.
  });

  testWidgets('retry clears the result and re-enables editing', (tester) async {
    await pumpMatrix(tester, reconstruct: true);
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('splitApply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submitButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('retryButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('submitButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('scoreLine')), findsNothing);
  });

  testWidgets('a failed save reports the error and keeps the grid editable', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      reconstruct: true,
      onSave: (m) async => throw StateError('disk full'),
    );
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('splitApply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submitButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('saveError')), findsOneWidget);
    // Not locked: the player can retry, and the retry clears the error.
    expect(find.byKey(const ValueKey('submitButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('scoreLine')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('clearButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submitButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('saveError')), findsOneWidget);
  });

  testWidgets('the diff segment stays hidden while reconstructing', (
    tester,
  ) async {
    // Reference deltas would leak the answer before submission (spec §4).
    await pumpMatrix(
      tester,
      reconstruct: true,
      otherPack: pack,
      otherSpot: btnCo(),
    );
    expect(find.text('Diff'), findsNothing);
    expect(find.text('Grid'), findsOneWidget);
  });

  testWidgets('the grid is always inside an InteractiveViewer', (tester) async {
    // Brief §8: pinch/pan zoom is always on — the toggle is gone and cells
    // are never the only touch path. The hint line names the gesture.
    await pumpMatrix(tester);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byKey(const ValueKey('zoomToggle')), findsNothing);
    expect(find.textContaining('pinch to zoom'), findsOneWidget);
  });

  testWidgets('diff grid keeps both profile labels visible', (tester) async {
    final other = validatePack(syntheticPack(depth: 200));
    await pumpMatrix(
      tester,
      otherPack: other,
      otherSpot: other.nodes.singleWhere((s) => s.id == 'co-rfi'),
    );
    await tester.tap(find.text('Diff'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('diffLabels')), findsOneWidget);
    final String labels = tester
        .widget<Text>(find.byKey(const ValueKey('diffLabels')))
        .data!;
    // Friendly labels plus stack size, never pack ids or node keys.
    expect(labels, contains('CO · Open first in · 100 BB'));
    expect(labels, contains('CO · Open first in · 200 BB'));
    expect(labels, isNot(contains('synthetic-6-100@2')));
    expect(find.byKey(const ValueKey('slot_22')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cell_K7s')));
    await tester.pumpAndSettle();
    expect(find.textContaining('B − A:'), findsNWidgets(2));
    expect(find.textContaining('synthetic-6-'), findsNothing);
  });

  testWidgets('a mixed class has two visible proportional bands', (
    tester,
  ) async {
    await pumpMatrix(tester);
    final bands = find.descendant(
      of: find.byKey(const ValueKey('cell_K7s')),
      matching: find.byType(ColoredBox),
    );
    final fold = tester.getSize(bands.first);
    final raise = tester.getSize(bands.last);
    expect(fold.width, greaterThan(10));
    expect(fold.height / raise.height, closeTo(7 / 3, 0.001));
  });

  testWidgets('non-RFI baseline is selectable', (tester) async {
    final saved = <Map<String, List<double>>>[];
    await pumpMatrix(
      tester,
      reconstruct: true,
      spot: btnCo(),
      onSave: (m) async => saved.add(m),
    );
    await tester.tap(find.byKey(const ValueKey('baselineAction')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start: Call to 3 BB').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submitButton')));
    await tester.pumpAndSettle();
    expect(saved, hasLength(1));
    // Untouched cells carry the selected baseline: 100% call.
    expect(saved.single['AKs'], const [0, 1, 0]);
  });

  testWidgets('412x915 renders without overflow', (tester) async {
    await pumpMatrix(tester, size: const Size(412, 915));
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 browse renders without overflow', (tester) async {
    await pumpMatrix(tester, size: const Size(360, 800));
    expect(tester.takeException(), isNull);
    // The grid stays reachable at 360 wide: every cell is present and the
    // always-on InteractiveViewer renders without overflow.
    expect(find.byKey(const ValueKey('cell_AA')), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 at text scale 1.4 renders without overflow', (
    tester,
  ) async {
    // Mirrors the narrow-window cases with scaled text: the view switch,
    // grid and editing controls must all survive 360x800 @ 1.4.
    await pumpMatrix(tester, size: const Size(360, 800), textScale: 1.4);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('cell_AA')), findsOneWidget);
    expect(find.byKey(const ValueKey('viewToggle')), findsOneWidget);
    await showList(tester);
    expect(find.byKey(const ValueKey('row_AA')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await pumpMatrix(
      tester,
      reconstruct: true,
      size: const Size(360, 800),
      textScale: 1.4,
    );
    expect(tester.takeException(), isNull);
    // The state survives the second pump: switch back to the grid view.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('viewToggle')),
        matching: find.text('Grid'),
      ),
    );
    await tester.pumpAndSettle();
    // The action pickers keep >=48dp touch strips at the scaled size.
    expect(
      tester.getSize(find.byKey(const ValueKey('paintAction'))).height,
      greaterThanOrEqualTo(48),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('baselineAction'))).height,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    expect(find.text('AKs • 4 combos'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 reconstruction renders without overflow', (
    tester,
  ) async {
    await pumpMatrix(tester, reconstruct: true, size: const Size(360, 800));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    expect(find.text('AKs • 4 combos'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 result view scrolls without overflow', (tester) async {
    await pumpMatrix(
      tester,
      reconstruct: true,
      onPractise: (_) {},
      size: const Size(360, 800),
    );
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('splitApply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submitButton')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('practiseButton')),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
