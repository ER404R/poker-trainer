import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/model.dart';
import 'package:poker_trainer/ranges/ranges.dart';

Future<void> pumpRanges(
  WidgetTester tester, {
  bool reconstruct = false,
  Hand? initialHand,
  Size size = const Size(360, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(colorScheme: ColorScheme.dark(primary: kRangeMint)),
      home: Scaffold(
        body: Ranges(reconstruct: reconstruct, initialHand: initialHand),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

String fmtCombos(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

Future<void> showList(WidgetTester tester) async {
  await tester.tap(find.text('List'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('browse shows demo label and heading', (tester) async {
    await pumpRanges(tester);
    expect(find.text('DEMO · CO RFI'), findsOneWidget);
    expect(find.text('Ranges'), findsOneWidget);
  });

  testWidgets('browse tap inspects exact split, combos and EVs (AKo)', (
    tester,
  ) async {
    await pumpRanges(tester);
    await tester.tap(find.byKey(const ValueKey('cell_AKo')));
    await tester.pumpAndSettle();
    expect(find.text('AKo • 12 combos'), findsOneWidget);
    expect(find.text('Raise 0% / Fold 100%'), findsOneWidget);
    expect(find.text('Fold EV 0.00 BB'), findsOneWidget);
    expect(find.text('Raise EV -0.10 BB'), findsOneWidget);
  });

  testWidgets('list tap inspects hand too', (tester) async {
    await pumpRanges(tester);
    await showList(tester);
    await tester.scrollUntilVisible(
      find.text('K7s'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('K7s'));
    await tester.pumpAndSettle();
    expect(find.text('K7s • 4 combos'), findsOneWidget);
    expect(find.text('Raise 30% / Fold 70%'), findsOneWidget);
  });

  testWidgets('reconstruct always starts all fold even with initialHand', (
    tester,
  ) async {
    await pumpRanges(tester, reconstruct: true, initialHand: hands.first);
    await showList(tester);
    expect(find.text('0%'), findsWidgets);
    await tester.tap(find.text('AA'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('100%'), findsNothing);
  });

  testWidgets('paint tap and undo via grid', (tester) async {
    await pumpRanges(tester, reconstruct: true);
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    await showList(tester);
    expect(find.text('100%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('undoButton')));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsNothing);
    expect(find.text('0%'), findsWidgets);
  });

  testWidgets('K7s 30% is paintable and scores as exact match', (tester) async {
    await pumpRanges(tester, reconstruct: true);
    await tester.tap(find.text('30')); // brush segment
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cell_K7s')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submitButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scoreLine')), findsOneWidget);
    // K7s matches exactly, so it must not appear in the deviation list.
    expect(find.textContaining('K7s'), findsNothing);
    final expected = compareRange({'K7s': 0.3});
    final line = tester.widget<Text>(find.byKey(const ValueKey('scoreLine')));
    expect(
      line.data,
      'Score ${expected.score.toStringAsFixed(1)} • missed ${fmtCombos(expected.missing)} combos • extra ${fmtCombos(expected.extra)} combos',
    );
  });

  testWidgets('740x620 tap and drag map to the right cells', (tester) async {
    await pumpRanges(tester, reconstruct: true, size: const Size(740, 620));
    // Single tap paints only the tapped cell (AQs is visible in list).
    await tester.tap(find.byKey(const ValueKey('cell_AQs')));
    await tester.pumpAndSettle();
    // Drag from AA right by one cell paints the cell under the pointer.
    final aaCenter = tester.getCenter(find.byKey(const ValueKey('cell_AA')));
    final gesture = await tester.startGesture(aaCenter);
    await tester.pump();
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    await showList(tester);
    int paintedCount() => tester
        .widgetList<Text>(find.byType(Text))
        .where((t) => t.data == '100%')
        .length;
    expect(paintedCount(), 3); // AQs + AA and AKs
    // Undo removes the whole drag stroke (one snapshot per gesture).
    await tester.tap(find.byKey(const ValueKey('undoButton')));
    await tester.pumpAndSettle();
    expect(paintedCount(), 1); // only AQs remains
  });

  testWidgets('clear requires confirmation', (tester) async {
    await pumpRanges(tester, reconstruct: true);
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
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

  testWidgets('submit locks editing and retry clears', (tester) async {
    await pumpRanges(tester, reconstruct: true);
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submitButton')));
    await tester.pumpAndSettle();
    final scoreLine = find.byKey(const ValueKey('scoreLine'));
    final before = tester.widget<Text>(scoreLine).data;
    // Editing is locked after submit: the grid is replaced by the results view.
    expect(find.byKey(const ValueKey('cell_AKs')), findsNothing);
    expect(tester.widget<Text>(scoreLine).data, before);
    await tester.tap(find.byKey(const ValueKey('retryButton')));
    await tester.pumpAndSettle();
    expect(scoreLine, findsNothing);
    expect(find.byKey(const ValueKey('submitButton')), findsOneWidget);
    await showList(tester);
    expect(find.text('100%'), findsNothing);
  });

  testWidgets('browse toggle preserves painting', (tester) async {
    await pumpRanges(tester, reconstruct: true);
    await tester.tap(find.byKey(const ValueKey('cell_AKs')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reconstruct'));
    await tester.pumpAndSettle();
    await showList(tester);
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('list cycle steps through 0/30/50/100', (tester) async {
    await pumpRanges(tester, reconstruct: true);
    await showList(tester);
    await tester.tap(find.byKey(const ValueKey('cycle_AKs')));
    await tester.pumpAndSettle();
    expect(find.text('30%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cycle_AKs')));
    await tester.pumpAndSettle();
    expect(find.text('50%'), findsOneWidget);
  });

  testWidgets('submit all-raise scores against the fixture formula', (
    tester,
  ) async {
    await pumpRanges(tester, reconstruct: true);
    for (final hand in hands) {
      await tester.tap(find.byKey(ValueKey('cell_${hand.name}')));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submitButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scoreLine')), findsOneWidget);
    final expected = compareRange({for (final h in hands) h.name: 1.0});
    expect(expected.missing, 0);
    final line = tester.widget<Text>(find.byKey(const ValueKey('scoreLine')));
    expect(
      line.data,
      'Score ${expected.score.toStringAsFixed(1)} • missed ${fmtCombos(expected.missing)} combos • extra ${fmtCombos(expected.extra)} combos',
    );
  });
}
