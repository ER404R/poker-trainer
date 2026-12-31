import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/coach.dart';
import 'package:poker_trainer/study/lessons.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  testWidgets(
    'baseline reconstruction persists and opens the three biggest gaps',
    (tester) async {
      final db = DemoRepository.memory();
      addTearDown(db.close);
      final store = StudyStore(db.database);
      final pack = validatePack(syntheticPack());
      final baseline = Run(
        id: 1,
        seed: 8,
        index: 1,
        profile: pack.key,
        started: DateTime(2026, 12, 31),
        finished: true,
        mode: Mode.diagnostic,
        prompts: const [
          Prompt(
            node: 'co-rfi',
            hand: 'AA',
            first: 'A♠',
            second: 'A♥',
            ticket: 0,
            mode: Mode.drill,
            reason: 'ordinary',
          ),
        ],
        answers: const [Attempt(choice: 0, date: '2026-12-31')],
      );
      List<Prompt>? launched;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Coach(
                pack: pack,
                runs: [baseline],
                store: store,
                demo: true,
                launch: (_, _, p) => launched = p,
                review: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reconstruct CO opening range'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('submitButton')));
      await tester.pumpAndSettle();
      final practise = find.byKey(const ValueKey('practiseButton'));
      await tester.ensureVisible(practise);
      await tester.pumpAndSettle();
      await tester.tap(practise);
      await tester.pumpAndSettle();
      expect(launched, hasLength(3));
      final spot = pack.nodes.singleWhere((s) => s.id == 'co-rfi');
      expect(launched!.every((p) => spot.hands.containsKey(p.hand)), isTrue);
      expect((await store.drawings(pack.key)).single.answers, hasLength(169));
    },
  );
  for (final demo in [true, false]) {
    testWidgets('Recommendation reproducible, demo=$demo', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final db = DemoRepository.memory();
      addTearDown(db.close);
      final raw = jsonDecode(syntheticPack());
      if (!demo) {
        raw['status'] = 'unverified';
        raw['source']['name'] = 'fixture';
      }
      final pack = validatePack(jsonEncode(raw));
      final store = StudyStore(db.database, now: () => DateTime(2026, 12, 31));
      final launched = <(Mode, int, List<Prompt>)>[];
      Future<void> start() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Coach(
                  pack: pack,
                  runs: const [],
                  store: store,
                  demo: demo,
                  launch: (m, s, p) => launched.add((m, s, p)),
                  review: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await start();
      await tester.tap(find.byKey(const ValueKey('baseline')));
      expect(launched.single.$1, Mode.diagnostic);
      expect(launched.single.$3, hasLength(20));
      if (demo) {
        expect(find.textContaining('Remembered'), findsNothing);
        expect(find.byKey(const ValueKey('daily')), findsNothing);
        return;
      }
      await tester.tap(find.text('Skip for now'));
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('daily'));
      await tester.tap(button);
      await tester.pumpWidget(const SizedBox());
      await start();
      await tester.tap(button);
      expect(launched.last.$1, Mode.daily);
      expect(launched.last.$3, hasLength(25));
      expect(launched.last.$2, launched[1].$2);
      expect(
        launched.last.$3.map((p) => p.toJson()),
        launched[1].$3.map((p) => p.toJson()),
      );
    });
  }
  testWidgets('Lessons work with no profile or storage', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LessonLink())),
    );
    await tester.tap(find.text('Lessons'));
    await tester.pumpAndSettle();
    expect(lessons, hasLength(6));
    await tester.tap(find.text(lessons.first.title));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try a recall drill'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('They add the same'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Correct ·'), findsOneWidget);
  });
}
