import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/history.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  testWidgets('Finished sessions open their summary, not the first solution', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final pack = validatePack(syntheticPack());
    final prompts = selectPrompts(
      pack,
      seed: 4,
      mode: Mode.frequency,
      count: 3,
    );
    final first = prompts.first;
    final p = pack.nodes
        .firstWhere((s) => s.id == first.node)
        .hands[first.hand]!
        .p;
    Run run(bool finished) => Run(
      id: finished ? 1 : 2,
      profile: pack.key,
      seed: 4,
      started: DateTime(2026),
      mode: finished ? Mode.frequency : Mode.test,
      prompts: prompts,
      answers: [Attempt(split: p)],
      index: 1,
      finished: finished,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudyHistory(
            runs: [run(true), run(false)],
            pack: pack,
            inspect: (_, _) => fail('wrong route'),
            retry: (_) {},
            annotate: (_, _, _, _) async {},
          ),
        ),
      ),
    );
    expect(find.text('Test'), findsNothing);
    await tester.tap(find.textContaining('1 responses'));
    await tester.pumpAndSettle();
    expect(find.byType(Summary), findsOneWidget);
    expect(find.textContaining('mean 100.0'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('Split 100.0'), 200);
    expect(find.text('Unknown'), findsNothing);
  });
}
