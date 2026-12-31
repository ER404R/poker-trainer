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
    // Brief §7: session rows are mode · date over hands and mistakes —
    // no pack key anywhere in the listing, and a single mode offers no
    // misleading mode filter.
    expect(find.textContaining(pack.key), findsNothing);
    expect(find.text('All modes'), findsNothing);
    expect(find.textContaining('2026-01-01'), findsOneWidget);
    expect(find.textContaining('1 hand'), findsOneWidget);
    await tester.tap(find.textContaining('2026-01-01'));
    await tester.pumpAndSettle();
    expect(find.byType(Summary), findsOneWidget);
    // The empty EV stat and the zero coverage chip are hidden because the
    // charts carry no EVs.
    expect(find.text('Mean loss'), findsNothing);
    expect(find.text('Best streak'), findsOneWidget);
    expect(find.textContaining('EV coverage'), findsNothing);
    expect(find.text('Frequency · 1 response'), findsOneWidget);
    // Category breakdown sits behind a collapsed tile: its dimension chips
    // stay out of the way of the first hand.
    expect(find.text('Category breakdown'), findsOneWidget);
    expect(find.text('Hands'), findsNothing);
    // A clean session opens on every hand, so the retry names the plain
    // set, and the retry contract lives below the answers.
    expect(find.text('Retry 1'), findsOneWidget);
    expect(find.textContaining('Supported'), findsNothing);
    expect(find.textContaining('Unsure correct'), findsNothing);
    await tester.scrollUntilVisible(find.textContaining('Split 100.0'), 200);
    await tester.pumpAndSettle();
    expect(find.text('Unknown'), findsNothing);
    await tester.scrollUntilVisible(
      find.text(
        'Retries hide the previous answer; the original attempt is kept.',
      ),
      200,
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Retries hide the previous answer; the original attempt is kept.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('summary opens on mistakes and retries name the mistake set', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final pack = validatePack(syntheticPack());
    final prompts = selectPrompts(pack, seed: 4, mode: Mode.drill, count: 2);
    List<double> refFor(int i) => pack.nodes
        .firstWhere((s) => s.id == prompts[i].node)
        .hands[prompts[i].hand]!
        .p;
    List<double> flip(List<double> ref) => [
      for (final double v in ref) v > 0.5 ? 0 : 1,
    ];
    final run = Run(
      id: 1,
      profile: pack.key,
      seed: 4,
      started: DateTime(2026),
      mode: Mode.drill,
      prompts: prompts,
      answers: [
        Attempt(split: refFor(0)),
        Attempt(split: flip(refFor(1))),
      ],
      index: 2,
      finished: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Summary(
            run: run,
            pack: pack,
            inspect: (_, _) => fail('wrong route'),
            retry: (_) {},
            annotate: (_, _, _, _) async {},
          ),
        ),
      ),
    );
    // Mistakes lead: the correct first hand stays behind the default
    // mistakes filter and the retry names the mistake set.
    expect(find.text('2. ${prompts[1].hand}'), findsOneWidget);
    expect(find.text('1. ${prompts[0].hand}'), findsNothing);
    expect(find.text('Retry 1 mistake'), findsOneWidget);
    // One tap on 'All hands' restores the full set and the plain count.
    await tester.tap(find.text('All hands'));
    await tester.pumpAndSettle();
    expect(find.text('1. ${prompts[0].hand}'), findsOneWidget);
    expect(find.text('Retry 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('practice runs stay out of Review; empty state offers a CTA', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final pack = validatePack(syntheticPack());
    final prompts = selectPrompts(pack, seed: 4, mode: Mode.drill, count: 3);
    Run practice() => Run(
      id: 1,
      profile: pack.key,
      seed: 4,
      started: DateTime(2026),
      mode: Mode.drill,
      prompts: prompts,
      answers: [Attempt(choice: 0)],
      index: 1,
      finished: true,
      filters: const {'practice': true},
    );
    int primary = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudyHistory(
            runs: [practice()],
            pack: pack,
            inspect: (_, _) => fail('wrong route'),
            retry: (_) {},
            annotate: (_, _, _, _) async {},
            onPrimary: () => primary++,
            insights: const Text('Retention insights'),
          ),
        ),
      ),
    );
    // The only finished run is practice: Review explains its purpose once
    // and offers one FilledButton CTA — no retention insight, no mode
    // filter and no empty insight sections while nothing is scored.
    expect(find.textContaining('Finished drills land here'), findsOneWidget);
    expect(find.text('Retention insights'), findsNothing);
    expect(find.text('All modes'), findsNothing);
    final cta = find.byKey(const ValueKey<String>('review-empty-cta'));
    expect(cta, findsOneWidget);
    await tester.tap(cta);
    expect(primary, 1);
  });

  testWidgets('practice summary notes the run and hides annotation actions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final pack = validatePack(syntheticPack());
    final prompts = selectPrompts(pack, seed: 4, mode: Mode.drill, count: 1);
    final run = Run(
      id: 1,
      profile: pack.key,
      seed: 4,
      started: DateTime(2026),
      mode: Mode.drill,
      prompts: prompts,
      answers: [Attempt(choice: 0)],
      index: 1,
      finished: true,
      filters: const {'practice': true},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Summary(
            run: run,
            pack: pack,
            inspect: (_, _) => fail('wrong route'),
            retry: (_) {},
            annotate: (_, _, _, _) async {},
          ),
        ),
      ),
    );
    // The unscored note stays; annotation filters and actions are gone.
    expect(
      find.textContaining('Practice — not saved to Review'),
      findsOneWidget,
    );
    expect(find.text('Notes'), findsNothing);
    expect(find.text('Bookmarks'), findsNothing);
    await tester.scrollUntilVisible(find.text('Show feedback'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show feedback'));
    await tester.pumpAndSettle();
    expect(find.byType(IconButton), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
