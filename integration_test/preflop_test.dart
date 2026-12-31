import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';
import 'package:poker_trainer/packs/labels.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/providers.dart';
import 'package:poker_trainer/study/matrix.dart';
import 'package:poker_trainer/study/question.dart';
import 'package:poker_trainer/study/store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Ranges browse and the focused Preflop loop share one chart', (
    tester,
  ) async {
    // The shell loads the one bundled chart itself; the test reads the same
    // asset to compute expectations. Owner decision 1: the pack's status
    // never gates anything — it may stay 'unverified' in data while the app
    // shows no status semantics anywhere.
    final pack = validatePack(await rootBundle.loadString(kBundledChartAsset));
    expect(pack.demo, isFalse);
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: const PokerTrainer(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    Future<void> select(String key, String value) async {
      await tap(find.byKey(ValueKey(key)));
      await tap(find.text(value).last);
    }

    // No status chip on the landing: the identity line carries no status.
    expect(find.textContaining('Unverified'), findsNothing);

    // The bundled chart is 6-max: exercise CO facing BB's 3-bet to 9 BB.
    const hero = 'CO';
    const opponent = 'BB';
    final matches = pack.nodes.where(
      (s) =>
          s.state.scenario == 'Facing 3-bet' &&
          s.actor == hero &&
          s.history.lastWhere((a) => a.$2 == 'raise') ==
              (opponent, 'raise', 9000),
    );
    expect(
      matches,
      hasLength(1),
      reason: '${pack.key}: expected one $hero vs $opponent 9 BB 3-bet chart',
    );
    final target = matches.single;
    expect(
      target.hands['T9s']?.reachable,
      isTrue,
      reason: '${pack.key}: ${target.id} needs a reachable T9s entry',
    );
    final row = target.hands['T9s']!;

    // Ranges: filter to the exact spot and open its chart.
    await tap(find.text('Ranges'));
    await select('filterActor', hero);
    await select('filterScenario', 'Facing 3-bet');
    await tap(find.byKey(ValueKey('node_${target.id}')));
    final matrix = tester.widget<StudyMatrix>(find.byType(StudyMatrix));
    expect(matrix.spot.id, target.id);
    await tap(find.byKey(const ValueKey('cell_T9s')));
    for (final (i, p) in row.p.indexed) {
      expect(
        find.textContaining(
          '${choiceLabel(target, i, pack.stackMbb)} ${percentage(p)}',
        ),
        findsOneWidget,
      );
    }
    await tap(find.text('Close'));
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Preflop: the same spot trains in the scored loop. Focus pins the
    // scenario; the promoted position chip row pins the seat; launch starts
    // a normal run (no preview route anywhere).
    await tap(find.text('Preflop'));
    await tap(find.text('Facing a 3-bet').first);
    await tap(find.byKey(const ValueKey('position_$hero')));
    await tap(find.byKey(const ValueKey('launch')));
    expect(find.byType(Question), findsOneWidget);
    await tap(find.byKey(const ValueKey('action-0')));
    // The loop grades in-app: the shared verdict banner appears.
    expect(find.byKey(const ValueKey('verdict-banner')), findsOneWidget);
    expect(find.textContaining('Unverified'), findsNothing);

    // The scored launch is stored like any other: one run, saved filters.
    final store = StudyStore(db.database);
    final runs = await store.history(pack.key);
    expect(runs, hasLength(1));
    expect(runs.single.filters['scenario'], 'Facing 3-bet');
    expect(runs.single.filters['actor'], hero);
    expect(runs.single.filters['practice'], false);
  });
}
