import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/providers.dart';
import 'package:poker_trainer/study/contrast.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/history.dart';
import 'package:poker_trainer/study/player.dart';
import 'package:poker_trainer/study/question.dart';
import 'package:poker_trainer/study/store.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Contrast requires both actions and a prediction before reveal', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final pack = validatePack(syntheticPack());
    final store = StudyStore(db.database);
    await tester.pumpWidget(
      MaterialApp(
        home: ContrastDrill(pack: pack, store: store),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    Future<void> choose(String key, String value) async {
      await tap(find.byKey(ValueKey(key)));
      await tap(find.text(value).last);
    }

    await choose('spotSelect', 'CO · RFI');
    await choose('handSelect', 'AA');
    await choose('actionA', 'Fold');
    await choose('actionB', 'Raise to 3 BB');
    final submit = find.byKey(const ValueKey('contrastSubmit'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tap(find.text('Same rounded %'));
    expect(find.textContaining('Reference —'), findsNothing);
    await tap(submit);
    expect(find.textContaining('Reference —'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('deltaRow_0')), findsOneWidget);
    final index = await store.setting(contrastIndexKey(pack.key));
    expect(index['keys'], hasLength(1));
  });

  testWidgets('Baseline → reconstruct → practise the largest gaps', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final pack = validatePack(syntheticPack());
    final store = StudyStore(db.database);
    final run = await store.start(
      pack.key,
      Mode.diagnostic,
      37,
      selectPrompts(pack, seed: 37, mode: Mode.drill, count: 1, node: 'co-rfi'),
    );
    await store.submit(run, const Attempt(choice: 0));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(db),
          // The shell trains on the one bundled chart; feed the synthetic
          // fixture through the test seam so store data and UI agree.
          bundledChartJsonProvider.overrideWithValue(
            Future<String>.value(syntheticPack()),
          ),
        ],
        child: const PokerTrainer(),
      ),
    );
    await tester.pumpAndSettle();
    // The shell lands on the standalone Home; the Ranges tab opens the
    // library, where reconstruction launches from the mode toggle.
    await tester.tap(find.text('Ranges'));
    await tester.pumpAndSettle();
    Future<void> tap(Finder item) async {
      await tester.scrollUntilVisible(
        item,
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Reconstruct'));
    await tap(find.byKey(const ValueKey('node_co-rfi')));
    await tester.tap(find.byKey(const ValueKey('submitButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('coverage 169/169'), findsOneWidget);
    // The practise button sits below the fold of the matrix route.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('practiseButton')),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('practiseButton')));
    await tester.pumpAndSettle();
    expect(find.byType(Question), findsOneWidget);
    final saved = (await store.history(pack.key)).first;
    expect(saved.mode, Mode.repair);
    expect(saved.prompts, hasLength(3));
    expect((await store.drawings(pack.key)).single.answers, hasLength(169));
  });
  testWidgets('Offline exercise modes save independent responses', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final pack = validatePack(syntheticPack());
    final store = StudyStore(db.database);
    Future<void> tap(String key) async {
      final item = find.byKey(ValueKey(key));
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    for (final mode in Mode.values.where((m) => m != Mode.contrast)) {
      final exercise = switch (mode) {
        Mode.diagnostic || Mode.checkpoint => Mode.frequency,
        Mode.daily || Mode.repair => Mode.drill,
        _ => mode,
      };
      final prompts = selectPrompts(
        pack,
        mode: exercise,
        seed: 51,
        node: mode == Mode.boundary ? 'vs-four' : 'co-rfi',
        count: 1,
      );
      final run = await store.start(pack.key, mode, 51, prompts);
      await tester.pumpWidget(
        MaterialApp(
          home: StudyPlayer(
            key: ValueKey(run.id),
            pack: pack,
            run: run,
            store: store,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Reference:'), findsNothing);
      if (mode == Mode.learn) {
        await tap('hint');
        expect(find.textContaining('Reference:'), findsOneWidget);
      }
      if (mode == Mode.rng) {
        expect(find.textContaining('Ticket '), findsWidgets);
      }
      if (exercise == Mode.frequency) {
        tester.widget<Slider>(find.byType(Slider).first).onChanged!(1);
        await tester.pumpAndSettle();
        await tap('submit');
      } else {
        await tap('action-0');
      }
      if (!mode.assessment) await tap('advance');
      expect(find.byType(Summary), findsOneWidget);
      final saved = (await store.history(pack.key)).first;
      expect(saved.finished, isTrue);
      expect(saved.mode, mode);
      final response = saved.answers.single;
      expect(response.assisted, mode == Mode.learn);
      expect(response.split != null, exercise == Mode.frequency);
    }
  });

  testWidgets('Drill, relaunch during a blind assessment', (tester) async {
    final dir = await Directory.systemTemp.createTemp('study');
    final path = '${dir.path}/study.db';
    var db = DemoRepository.withPath(path);
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    // The shell trains on the one bundled chart; feed the synthetic fixture
    // through the test seam so the workspace lands on the fixture's data
    // ('Choose exercise' with no demo tiles).
    final fixture = validatePack(syntheticPack());
    Future<void> start() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(db),
            bundledChartJsonProvider.overrideWithValue(
              Future<String>.value(syntheticPack()),
            ),
          ],
          child: const PokerTrainer(),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await start();
    // The shell lands on the standalone Home: open the Preflop tab, whose
    // setup carries the launch button directly.
    await tester.tap(find.text('Preflop'));
    await tester.pumpAndSettle();
    final list = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    final launch = find.byKey(const ValueKey('launch'));
    await tester.scrollUntilVisible(launch, 150, scrollable: list);
    await tap(launch);
    final action = find.byKey(const ValueKey('action-0'));
    await tap(action);
    expect(find.text('Matrix'), findsOneWidget);
    await tap(find.byKey(const ValueKey('advance')));
    final store = StudyStore(db.database);
    final drill = (await store.history(fixture.key)).single;
    expect(drill.index, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await store.finish(drill);
    final prompts = selectPrompts(fixture, seed: 33, mode: Mode.test, count: 2);
    await store.start(fixture.key, Mode.test, 33, prompts);
    await start();
    await tap(action);
    expect(find.text('Matrix'), findsNothing);
    expect(find.byType(AnswerCard), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await db.close();
    db = DemoRepository.withPath(path);
    await start();
    expect(find.text('Ranges'), findsNothing);
    expect(
      tester.widget<Question>(find.byType(Question)).prompt.toJson(),
      prompts.last.toJson(),
    );
    await tap(action);
    expect(find.byType(Summary), findsOneWidget);
    expect(
      (await StudyStore(db.database).history(fixture.key)).first.answers,
      hasLength(2),
    );
  });
}
