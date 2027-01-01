import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/matrix.dart';
import 'package:poker_trainer/study/range_explorer.dart';

Pack makePack({int depth = 100}) => validatePack(syntheticPack(depth: depth));

Spot spotById(Pack pack, String id) =>
    pack.nodes.singleWhere((node) => node.id == id);

Future<void> pumpExplorer(
  WidgetTester tester, {
  required Pack pack,
  required Spot spot,
  String? hand,
  Size size = const Size(360, 800),
  double textScale = 1.0,
  bool push = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(colorScheme: ColorScheme.dark(primary: kMatrixRaise)),
      home: push
          ? Builder(
              builder: (BuildContext context) => ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          RangeExplorer(pack: pack, spot: spot, hand: hand),
                    ),
                  );
                },
                child: const Text('Open range'),
              ),
            )
          : RangeExplorer(pack: pack, spot: spot, hand: hand),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('library browse keeps grid, list and position keys', (
    tester,
  ) async {
    final Pack pack = makePack();
    await pumpExplorer(tester, pack: pack, spot: spotById(pack, 'co-rfi'));

    expect(find.text('CO · Open first in'), findsOneWidget);
    expect(find.byKey(const ValueKey('viewToggle')), findsOneWidget);
    expect(find.byKey(const ValueKey('cell_AA')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('previous-position'))).height,
      greaterThanOrEqualTo(48),
    );

    await tester.tap(find.byKey(const ValueKey('next-position')));
    await tester.pumpAndSettle();
    expect(find.text('BTN · Open first in'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('previous-position')));
    await tester.pumpAndSettle();
    expect(find.text('CO · Open first in'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('viewToggle')),
        matching: find.text('List'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('row_AA')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('drill comparison keeps the hero hand and names it prominently', (
    tester,
  ) async {
    final Pack pack = makePack(depth: 200);
    await pumpExplorer(
      tester,
      pack: pack,
      spot: spotById(pack, 'sb-rfi'),
      hand: 'AKo',
    );

    expect(find.text('SB · Open 3 BB'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('hero-hand'))).data,
      'AKo',
    );
    expect(find.byKey(const ValueKey('hero_highlight_AKo')), findsOneWidget);
    expect(find.byKey(const ValueKey('hero-summary')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('next-position')));
    await tester.pumpAndSettle();
    expect(find.text('UTG · Open 3 BB'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('hero-hand'))).data,
      'AKo',
    );
    expect(find.byKey(const ValueKey('hero_highlight_AKo')), findsOneWidget);
    final frames = tester.widgetList<Container>(
      find.descendant(
        of: find.byKey(const ValueKey('hero_highlight_AKo')),
        matching: find.byType(Container),
      ),
    );
    expect(
      frames.any(
        (Container c) =>
            (c.decoration as BoxDecoration).border?.top.color == Colors.white,
      ),
      isTrue,
    );
    // AKo sits at row K, column A. Don't point to AKs on the other diagonal.
    final axes = tester.widgetList<Text>(
      find.byWidgetPredicate(
        (w) => w is Text && w.style?.decoration == TextDecoration.underline,
      ),
    );
    expect(axes.map((w) => w.data), ['A', 'K']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact legend and summary use exact choice labels', (
    tester,
  ) async {
    final Pack open = makePack();
    await pumpExplorer(
      tester,
      pack: open,
      spot: spotById(open, 'co-rfi'),
      hand: 'AA',
    );
    expect(find.byKey(const ValueKey('compact-legend')), findsOneWidget);
    expect(find.text('Raise to 3 BB 100%'), findsOneWidget);
    expect(find.text('Raise to 3 BB'), findsWidgets);

    await pumpExplorer(
      tester,
      pack: open,
      spot: spotById(open, 'btn-co'),
      hand: 'AQs',
    );
    expect(find.text('Call 3 BB 100%'), findsOneWidget);
    expect(find.text('Call 3 BB'), findsWidgets);
  });

  testWidgets('missing data is not described as a fold or an unopened hand', (
    tester,
  ) async {
    final Pack pack = makePack();
    for (final id in ['bb-co', 'btn-co']) {
      spotById(pack, id).hands.remove('22');
    }
    await pumpExplorer(
      tester,
      pack: pack,
      spot: spotById(pack, 'bb-co'),
      hand: '22',
    );

    expect(find.text('BB · vs CO open to 3 BB'), findsOneWidget);
    expect(find.textContaining('No strategy available'), findsOneWidget);
    expect(find.byKey(const ValueKey('hero_highlight_22')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('previous-position')));
    await tester.pumpAndSettle();
    expect(find.text('BTN · vs CO open to 3 BB'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('hero-hand'))).data,
      '22',
    );
    expect(find.textContaining('No strategy available'), findsOneWidget);
    expect(find.byKey(const ValueKey('hero_highlight_22')), findsOneWidget);
  });

  testWidgets('facing-open comparison never changes the opponent', (
    tester,
  ) async {
    final Pack pack = makePack();
    await pumpExplorer(
      tester,
      pack: pack,
      spot: spotById(pack, 'bb-co'),
      hand: 'AKo',
    );

    expect(find.text('BB · vs CO open to 3 BB'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('next-position')));
    await tester.pumpAndSettle();
    expect(find.text('BTN · vs CO open to 3 BB'), findsOneWidget);
  });

  testWidgets('the full spot title stays visible at 1.4x text', (tester) async {
    final Pack pack = makePack();
    await pumpExplorer(
      tester,
      pack: pack,
      spot: spotById(pack, 'bb-co'),
      hand: 'AKo',
      size: const Size(320, 480),
      textScale: 1.4,
    );
    expect(find.text('BB · vs CO open to 3 BB'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a single comparable position needs no arrows and closes', (
    tester,
  ) async {
    final Pack pack = makePack();
    await pumpExplorer(
      tester,
      pack: pack,
      spot: spotById(pack, 'vs-three'),
      hand: 'AKo',
      push: true,
    );
    await tester.tap(find.text('Open range'));
    await tester.pumpAndSettle();

    expect(find.text('CO · vs BTN 3-bet to 9 BB'), findsOneWidget);
    expect(find.byKey(const ValueKey('previous-position')), findsNothing);
    expect(find.byKey(const ValueKey('next-position')), findsNothing);
    expect(find.byKey(const ValueKey('viewToggle')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('range-close')));
    await tester.pumpAndSettle();
    expect(find.byType(RangeExplorer), findsNothing);
  });

  testWidgets('compact and browse layouts survive small landscape text', (
    tester,
  ) async {
    final Pack pack = makePack(depth: 200);
    for (final Size size in <Size>[
      const Size(320, 480),
      const Size(640, 360),
    ]) {
      await pumpExplorer(
        tester,
        pack: pack,
        spot: spotById(pack, 'co-rfi'),
        hand: 'AKo',
        size: size,
        textScale: 1.4,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('hero-hand')), findsOneWidget);
      expect(find.byKey(const ValueKey('cell_AA')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('next-position'))).height,
        greaterThanOrEqualTo(48),
      );

      await pumpExplorer(
        tester,
        pack: pack,
        spot: spotById(pack, 'co-rfi'),
        size: size,
        textScale: 1.4,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('viewToggle')), findsOneWidget);
      expect(find.byKey(const ValueKey('cell_AA')), findsOneWidget);
    }
  });
}
