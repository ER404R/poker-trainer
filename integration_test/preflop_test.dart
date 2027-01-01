import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';
import 'package:poker_trainer/packs/labels.dart';
import 'package:poker_trainer/packs/providers.dart';
import 'package:poker_trainer/study/matrix.dart';
import 'package:poker_trainer/study/endless.dart';
import 'package:poker_trainer/study/question.dart';
import 'package:poker_trainer/study/store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Ranges browse and the focused Preflop loop share one chart', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: const PokerTrainer(),
      ),
    );
    await tester.pumpAndSettle();
    final pack = await ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
      listen: false,
    ).read(chartProvider.future);
    expect(pack.demo, isFalse);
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

    // Ranges: the guided flow — position, situation, opponent.
    await tap(find.text('Ranges'));
    await tap(find.byKey(ValueKey('pos_$hero')));
    await tap(find.byKey(ValueKey('scen_Facing 3-bet')));
    await tap(find.byKey(ValueKey('opp_$opponent')));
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
    await tap(find.byKey(const ValueKey('range-close')));

    // Both screens use the same simplified strategy and reachability.
    await tap(find.text('Preflop').last);
    await tap(find.text('Facing a 3-bet').first);
    await tap(find.byKey(const ValueKey('position_$hero')));
    await tap(find.byKey(const ValueKey('advanced')));
    await select('Spot', preflopSpotLabel(target));
    await tap(find.byKey(const ValueKey('launch')));
    final drill = tester.widget<EndlessDrill>(find.byType(EndlessDrill));
    expect(drill.actor, hero);
    expect(drill.scenario, 'Facing 3-bet');
    expect(drill.node, target.id);
    expect(drill.pack, same(pack));
    final hand = tester.widget<HeroCards>(find.byType(HeroCards)).prompt.hand;
    final ranges = find.byKey(const ValueKey('show-ranges'));
    expect(ranges, findsNothing);
    await tap(find.byKey(const ValueKey('action-0')));
    // The loop grades in-app: the shared verdict banner appears.
    expect(find.byKey(const ValueKey('verdict-banner')), findsOneWidget);
    expect(find.textContaining('Unverified'), findsNothing);

    await tap(ranges);
    StudyMatrix currentMatrix() =>
        tester.widget<StudyMatrix>(find.byType(StudyMatrix));
    expect(currentMatrix().spot, same(target));
    expect(currentMatrix().hand, hand);
    await tap(find.byKey(const ValueKey('next-position')));
    expect(currentMatrix().spot.actor, 'BTN');
    expect(currentMatrix().spot.history.lastWhere((a) => a.$2 == 'raise'), (
      opponent,
      'raise',
      9000,
    ));
    expect(currentMatrix().hand, hand);
    await tap(find.byKey(const ValueKey('range-close')));
    expect(find.byKey(const ValueKey('verdict-banner')), findsOneWidget);
    expect(tester.widget<HeroCards>(find.byType(HeroCards)).prompt.hand, hand);
    await tap(find.byKey(const ValueKey('advance')));
    expect(ranges, findsNothing);
    expect(await StudyStore(db.database).history(pack.key), isEmpty);
  });
}
