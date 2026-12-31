// Milestone 3 (spec §4, §5, §6A.B): the Question widget and AnswerCard at
// 360 × 800, scaled text and desktop widths. Contract checks: zero-based
// index, total = 0 unlimited, ValueKey('action-$i') and ValueKey('advance'),
// answer non-null only during feedback, double-submit guard, assessment
// suppression, Learn hint, Frequency split editor, visible RNG ticket.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/question.dart';
import 'package:poker_trainer/study/types.dart';

Pack demoPack() => validatePack(syntheticPack());

/// Non-demo variant of the fixture: the streak chip is hidden for demo
/// packs, so the chip contract is asserted on this one. The pack status is
/// irrelevant to the Question widget — the app ignores it entirely.
Pack studyPack() {
  final Map<String, dynamic> raw =
      jsonDecode(syntheticPack()) as Map<String, dynamic>;
  raw['status'] = 'unverified';
  return validatePack(jsonEncode(raw));
}

/// A minimal pack for near-tie and mix-shape cases: AA is a true 50/50 tie,
/// KK folds against a 0.005 BB gap (near tie), QQ is a 99/1 mix.
Pack tinyPack() => validatePack('''
{
  "schemaVersion": 1,
  "packId": "tiny-6-100",
  "revision": 1,
  "status": "demo",
  "source": {
    "name": "synthetic",
    "attribution": "test",
    "exportDate": "2026-01-01",
    "solverBuild": "test",
    "postflopModel": "test",
    "evConvention": "test",
    "qualityNotes": "test",
    "permittedUse": "test",
    "redistributable": true
  },
  "seats": ["UTG", "HJ", "CO", "BTN", "SB", "BB"],
  "stackMbb": 100000,
  "blindsMbb": [500, 1000],
  "anteMbb": 0,
  "openToMbb": 3000,
  "rake": {"percent": 0, "capMbb": 0, "rule": "none", "dropMbb": 0},
  "tree": "Test tree",
  "nodes": [
    {
      "id": "co-rfi",
      "actor": "CO",
      "history": [["UTG", "fold", 0], ["HJ", "fold", 0]],
      "actions": [{"id": "fold"}, {"id": "raise", "toMbb": 3000}],
      "hands": {
        "AA": {"p": [0.5, 0.5], "evBb": [0, 0], "reach": 1},
        "KK": {"p": [0, 1], "evBb": [0, 0.005], "reach": 1},
        "QQ": {"p": [0.99, 0.01], "evBb": [0, 0], "reach": 1}
      }
    }
  ]
}
''');

Prompt prompt(
  String hand, {
  Mode mode = Mode.drill,
  int ticket = 0,
  String node = 'co-rfi',
}) => Prompt(
  node: node,
  hand: hand,
  first: 'K♠',
  second: '7♠',
  ticket: ticket,
  mode: mode,
  reason: 'test',
);

void main() {
  late List<Attempt> submitted;
  late int nextCount;
  late int matrixCount;
  late int practiseCount;
  late int frequencyCount;

  setUp(() {
    submitted = <Attempt>[];
    nextCount = 0;
    matrixCount = 0;
    practiseCount = 0;
    frequencyCount = 0;
  });

  Question question({
    required Prompt prompt,
    int index = 0,
    int total = 10,
    bool assessment = false,
    bool busy = false,
    Attempt? answer,
    int streak = 0,
    bool unscored = false,
    Pack? pack,
  }) => Question(
    pack: pack ?? demoPack(),
    prompt: prompt,
    index: index,
    total: total,
    assessment: assessment,
    busy: busy,
    answer: answer,
    streak: streak,
    unscored: unscored,
    submit: submitted.add,
    onNext: () => nextCount++,
    onMatrix: () => matrixCount++,
    onPractise: () => practiseCount++,
    onFrequency: () => frequencyCount++,
  );

  Future<void> pump(
    WidgetTester tester,
    Widget widget, {
    Size size = const Size(360, 800),
    double scale = 1.0,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: widget)));
    await tester.pumpAndSettle();
  }

  testWidgets('decision layout, keys and double-submit guard at 360×800', (
    tester,
  ) async {
    await pump(tester, question(prompt: prompt('K7s')));

    // Progress and the friendly spot label replace the old profile meta
    // (brief §5).
    expect(find.text('Question 1 / 10'), findsOneWidget);
    expect(find.text('Demo'), findsOneWidget);
    expect(find.text('CO · Open first in'), findsOneWidget);

    // One compact history row: every seat exactly once, sizes included,
    // no 'fold' vs 'folded' duplicates. Tap opens the full table sheet.
    expect(find.byKey(const ValueKey<String>('seat-strip')), findsOneWidget);
    expect(find.text('UTG fold'), findsOneWidget);
    expect(find.text('HJ fold'), findsOneWidget);
    expect(find.text('CO you'), findsOneWidget);
    expect(find.text('BTN 100'), findsOneWidget);
    expect(find.text('SB 99.5'), findsOneWidget);
    expect(find.text('BB 99'), findsOneWidget);
    expect(find.text('UTG folded'), findsNothing);
    expect(find.text('CO — you'), findsNothing);
    // The full table is not always on: it opens as a sheet.
    expect(find.text('Dealer'), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('seat-strip')));
    await tester.pumpAndSettle();
    expect(find.text('Dealer'), findsOneWidget);
    expect(find.text('Stack BB'), findsOneWidget);
    // Dismiss the sheet by tapping outside it.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.text('Pot 1.5 BB'), findsOneWidget);
    expect(find.textContaining('To call 1 BB'), findsOneWidget);
    // The position lives in the centered spot label only.
    expect(find.text('Position · CO'), findsNothing);
    // Crisp cards render rank and suit as separate glyphs.
    expect(find.text('K'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    expect(find.text('♠'), findsNWidgets(2));
    expect(find.text('K7s'), findsWidgets); // hero hand class.

    // Labelled, neutral action buttons, zero-based keys.
    expect(find.byKey(const ValueKey<String>('action-0')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('action-1')), findsOneWidget);
    expect(find.text('Fold'), findsWidgets);
    expect(find.text('Raise to 3 BB'), findsWidgets);
    // No answer revealed before submitting: no verdict or reference yet.
    expect(find.textContaining('Reference:'), findsNothing);
    expect(find.byKey(const ValueKey<String>('advance')), findsNothing);

    // Submit once; a second tap is guarded (spec §4: disable double submits).
    await tester.tap(find.byKey(const ValueKey<String>('action-1')));
    await tester.pumpAndSettle();
    expect(submitted, hasLength(1));
    expect(submitted.single.choice, 1);
    expect(submitted.single.assisted, isFalse);
    expect(submitted.single.sure, isNull);
    await tester.tap(find.byKey(const ValueKey<String>('action-1')));
    await tester.pumpAndSettle();
    expect(submitted, hasLength(1));
  });

  testWidgets('feedback shows the headline, capped facts and anchored Next', (
    tester,
  ) async {
    await pump(
      tester,
      question(prompt: prompt('K7s'), answer: const Attempt(choice: 1)),
    );

    // The anchored chip says what was chosen once; the card does not repeat it.
    expect(find.text('You raised to 3 BB.'), findsNothing);
    expect(find.text('You chose Raise to 3 BB'), findsOneWidget);
    // Brief §4: one plain verdict word, and proportional bars instead of a
    // duplicate reference line.
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')),
      findsOneWidget,
    );
    expect(find.text('Mix'), findsOneWidget);
    expect(find.text('Fold'), findsOneWidget); // bar label.
    expect(find.text('70%'), findsOneWidget);
    expect(find.text('Raise to 3 BB'), findsOneWidget); // bar label.
    expect(find.text('30%'), findsOneWidget);
    expect(find.text('You'), findsOneWidget); // chosen action marker.
    expect(find.text('Most played'), findsOneWidget); // unique dominant marker.
    expect(find.text('In range'), findsNothing);
    expect(find.text('Near tie'), findsNothing);
    expect(find.text('Error'), findsNothing);
    expect(find.text('Reference: Fold 70% · Raise to 3 BB 30%.'), findsNothing);
    expect(find.text('Raise to 3 BB is in the chart at 30%.'), findsNothing);
    expect(find.textContaining('Estimate the full split next.'), findsNothing);
    // Every secondary fact sits behind the single 'Details' tile.
    expect(find.text('EV loss 0.00 BB.'), findsNothing);
    expect(find.textContaining('Nearest contrast:'), findsNothing);
    final details = find.byKey(const ValueKey<String>('details'));
    expect(details, findsOneWidget);
    await tester.ensureVisible(details);
    await tester.pumpAndSettle();
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text('EV loss 0.00 BB.'), findsOneWidget);
    expect(find.textContaining('Nearest contrast:'), findsOneWidget);

    // The chart entry stays easy and outside the tile; practise, estimate
    // and the suited/offsuit counterpart fold into Details.
    final matrix = find.byKey(const ValueKey<String>('matrix'));
    expect(find.text('See chart'), findsOneWidget);
    await tester.ensureVisible(matrix);
    await tester.pumpAndSettle();
    await tester.tap(matrix);
    expect(matrixCount, 1);

    final practise = find.byKey(const ValueKey<String>('practise'));
    final frequency = find.byKey(const ValueKey<String>('frequency'));
    for (final Finder target in <Finder>[practise, frequency]) {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
    }
    await tester.pumpAndSettle();
    expect(practiseCount, 1);
    expect(frequencyCount, 1);

    // Suited/offsuit counterpart for the same ranks (spec §6A.B).
    final counterpart = find.byKey(const ValueKey<String>('counterpart'));
    await tester.ensureVisible(counterpart);
    await tester.pumpAndSettle();
    expect(find.text('Show K7o'), findsOneWidget);
    await tester.tap(counterpart);
    await tester.pumpAndSettle();
    expect(find.textContaining('Counterpart K7o:'), findsOneWidget);

    // Next stays anchored in the bottom bar (one thumb, spec §6A.B).
    await tester.tap(find.byKey(const ValueKey<String>('advance')));
    await tester.pumpAndSettle();
    expect(nextCount, 1);
  });

  testWidgets('assessment hides hint, matrix, feedback and solution', (
    tester,
  ) async {
    await pump(
      tester,
      question(
        prompt: prompt('K7s', mode: Mode.learn),
        assessment: true,
        answer: const Attempt(choice: 1),
        pack: studyPack(),
      ),
    );
    // The live streak never shows during an assessment: a reset after a
    // wrong answer would leak the verdict.
    expect(find.byKey(const ValueKey<String>('streak-chip')), findsNothing);
    expect(find.textContaining('Streak '), findsNothing);
    expect(find.text('Answer recorded.'), findsNothing);
    expect(find.textContaining('You chose Raise to 3 BB.'), findsOneWidget);
    expect(
      find.text(
        'Feedback and solution access stay hidden during the assessment.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Reference:'), findsNothing);
    expect(find.text('In range'), findsNothing);
    expect(find.byKey(const ValueKey<String>('matrix')), findsNothing);
    expect(find.byKey(const ValueKey<String>('practise')), findsNothing);
    expect(find.byKey(const ValueKey<String>('hint')), findsNothing);
    expect(find.byKey(const ValueKey<String>('counterpart')), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('advance')));
    await tester.pumpAndSettle();
    expect(nextCount, 1);
  });

  testWidgets('Learn hint reveals the reference and marks the attempt', (
    tester,
  ) async {
    await pump(tester, question(prompt: prompt('K7s', mode: Mode.learn)));
    expect(find.byKey(const ValueKey<String>('hint')), findsOneWidget);
    expect(find.textContaining('Reference:'), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('hint')));
    await tester.pumpAndSettle();
    expect(
      find.text('Reference: Fold 70% · Raise to 3 BB 30%.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey<String>('action-0')));
    await tester.pumpAndSettle();
    expect(submitted.single.choice, 0);
    expect(submitted.single.assisted, isTrue);
  });

  testWidgets('optional confidence is unset by default', (tester) async {
    await pump(tester, question(prompt: prompt('K7s')));
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey<String>('sure')))
          .selected,
      isFalse,
    );
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey<String>('unsure')))
          .selected,
      isFalse,
    );
    await tester.tap(find.byKey(const ValueKey<String>('sure')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey<String>('sure')))
          .selected,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey<String>('action-0')));
    await tester.pumpAndSettle();
    expect(submitted.single.sure, isTrue);
  });

  testWidgets('frequency mode edits the split and submits it', (tester) async {
    await pump(tester, question(prompt: prompt('K7s', mode: Mode.frequency)));
    expect(find.byKey(const ValueKey<String>('action-0')), findsNothing);
    expect(find.text('Sum: 0% — a complete split totals 100%'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('submit')))
          .onPressed,
      isNull,
    );
    tester.widget<Slider>(find.byType(Slider).first).onChanged!(1);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('submit')));
    await tester.pumpAndSettle();
    expect(submitted.single.split, <double>[1, 0]);

    // After answering: the graded estimate is scored in the banner, not left
    // as 'Not graded', and the reveal facts sit behind the tile.
    await pump(
      tester,
      question(
        prompt: prompt('K7s', mode: Mode.frequency),
        answer: const Attempt(split: <double>[1, 0]),
      ),
    );
    expect(find.text('Score 70 / 100'), findsOneWidget);
    expect(find.text('Not graded'), findsNothing);
    expect(find.text('You submitted a split estimate.'), findsNothing);
    expect(
      find.text('Your estimate: Fold 100% · Raise to 3 BB 0%. Best: Fold.'),
      findsNothing,
    );
    await tester.ensureVisible(find.byKey(const ValueKey<String>('details')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('details')));
    await tester.pumpAndSettle();
    expect(
      find.text('Your estimate: Fold 100% · Raise to 3 BB 0%. Best: Fold.'),
      findsOneWidget,
    );
    expect(find.text('Frequency score 70 / 100.'), findsOneWidget);
  });

  testWidgets('rng mode shows the ticket, hides the mapping until answered', (
    tester,
  ) async {
    await pump(
      tester,
      question(prompt: prompt('K7s', mode: Mode.rng, ticket: 12)),
    );
    expect(find.text('Ticket 12'), findsOneWidget);
    expect(find.textContaining('Reference mapping:'), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('action-0')));
    await tester.pumpAndSettle();
    expect(submitted.single.choice, 0);

    await pump(
      tester,
      question(
        prompt: prompt('K7s', mode: Mode.rng, ticket: 12),
        answer: const Attempt(choice: 1),
      ),
    );
    expect(find.text('Ticket 12 maps to Fold.'), findsOneWidget);
    expect(find.text('Valid action · '), findsOneWidget);
    expect(find.byIcon(Icons.cancel), findsNothing);
    expect(
      find.text('Reference mapping: Fold 00–69 · Raise to 3 BB 70–99.'),
      findsNothing,
    );
    // RNG keeps the ticket vocabulary as its tappable tag (brief §4) while
    // the banner word stays the chart verdict: execution and validity are
    // separate facts, never merged.
    expect(find.byKey(const ValueKey<String>('verdict-fact')), findsOneWidget);
    expect(find.text('Ticket miss'), findsOneWidget);
    expect(find.text('Mix'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey<String>('details')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('details')));
    await tester.pumpAndSettle();
    expect(find.text('Ticket 12 maps to Fold.'), findsOneWidget);
    expect(
      find.text('Reference mapping: Fold 00–69 · Raise to 3 BB 70–99.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')),
      findsOneWidget,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('verdict-fact')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('verdict-fact')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('help-title')), findsOneWidget);
  });

  testWidgets('unlimited sessions, busy guard and skipped status', (
    tester,
  ) async {
    await pump(tester, question(prompt: prompt('K7s'), total: 0));
    expect(find.text('Question 1 · unlimited'), findsOneWidget);

    await pump(tester, question(prompt: prompt('K7s'), busy: true));
    await tester.tap(find.byKey(const ValueKey<String>('action-0')));
    await tester.pumpAndSettle();
    expect(submitted, isEmpty);

    await pump(
      tester,
      question(
        prompt: prompt('K7s'),
        answer: const Attempt(status: 'skipped'),
        busy: true,
      ),
    );
    expect(find.text('Skipped'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('advance')));
    await tester.pumpAndSettle();
    expect(nextCount, 0); // busy blocks Next too.
  });

  testWidgets('desktop keyboard: numbered actions and Enter to advance', (
    tester,
  ) async {
    await pump(
      tester,
      question(prompt: prompt('K7s')),
      size: const Size(800, 600),
    );
    expect(find.textContaining('Keys: 1–2 = choose action'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pumpAndSettle();
    expect(submitted.single.choice, 1);

    await pump(
      tester,
      question(prompt: prompt('K7s'), answer: const Attempt(choice: 1)),
      size: const Size(800, 600),
    );
    expect(find.textContaining('Keys: Enter = next'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(nextCount, 1);
  });

  testWidgets('scaled text at 360×800 stays legible and tappable', (
    tester,
  ) async {
    await pump(tester, question(prompt: prompt('K7s')), scale: 1.4);
    final action = find.byKey(const ValueKey<String>('action-1'));
    expect(action, findsOneWidget);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(submitted.single.choice, 1);
  });

  testWidgets('feedback at 360×800 with 1.4 scale stays tappable', (
    tester,
  ) async {
    await pump(
      tester,
      question(prompt: prompt('K7s'), answer: const Attempt(choice: 1)),
      scale: 1.4,
    );
    expect(find.text('Mix'), findsOneWidget);
    final advance = find.byKey(const ValueKey<String>('advance'));
    await tester.ensureVisible(advance);
    await tester.pumpAndSettle();
    await tester.tap(advance);
    await tester.pumpAndSettle();
    expect(nextCount, 1);
  });

  testWidgets('a near tie reads positive with its tag', (tester) async {
    await pump(tester, question(pack: tinyPack(), prompt: prompt('KK')));
    await tester.tap(find.byKey(const ValueKey<String>('action-0')));
    await tester.pumpAndSettle();
    await pump(
      tester,
      question(
        pack: tinyPack(),
        prompt: prompt('KK'),
        answer: const Attempt(choice: 0),
      ),
    );
    expect(find.text('Correct'), findsOneWidget);
    expect(find.text('Also acceptable (within 0.01 BB)'), findsOneWidget);
    expect(find.text('Wrong'), findsNothing);
  });

  testWidgets('a 50/50 chart implies no single best action', (tester) async {
    await pump(tester, question(pack: tinyPack(), prompt: prompt('AA')));
    await tester.tap(find.byKey(const ValueKey<String>('action-0')));
    await tester.pumpAndSettle();
    await pump(
      tester,
      question(
        pack: tinyPack(),
        prompt: prompt('AA'),
        answer: const Attempt(choice: 0),
      ),
    );
    expect(find.text('Mix'), findsOneWidget);
    expect(find.text('Fold'), findsOneWidget);
    expect(find.text('Raise to 3 BB'), findsOneWidget);
    expect(find.text('50%'), findsNWidgets(2));
    expect(find.text('You'), findsOneWidget);
    // Tied shares carry no chart marker.
    expect(find.text('Most played'), findsNothing);
  });

  testWidgets('a 99/1 chart keeps both shares readable', (tester) async {
    await pump(tester, question(pack: tinyPack(), prompt: prompt('QQ')));
    await tester.tap(find.byKey(const ValueKey<String>('action-1')));
    await tester.pumpAndSettle();
    await pump(
      tester,
      question(
        pack: tinyPack(),
        prompt: prompt('QQ'),
        answer: const Attempt(choice: 1),
      ),
    );
    expect(find.text('Mix'), findsOneWidget);
    expect(find.text('Fold'), findsOneWidget);
    expect(find.text('99%'), findsOneWidget);
    expect(find.text('Raise to 3 BB'), findsOneWidget);
    expect(find.text('1%'), findsOneWidget);
    expect(
      find.text('Most played'),
      findsOneWidget,
    ); // Fold is the unique main play.
    await pump(
      tester,
      question(
        pack: tinyPack(),
        prompt: prompt('QQ'),
        answer: const Attempt(choice: 0),
      ),
    );
    expect(find.text('Correct · '), findsOneWidget);
    expect(find.text('99%'), findsOneWidget);
    expect(find.byIcon(Icons.cancel), findsNothing);
  });

  testWidgets('AnswerCard reuses the feedback for history review', (
    tester,
  ) async {
    await pump(
      tester,
      Builder(
        builder: (BuildContext context) => SingleChildScrollView(
          child: AnswerCard(
            pack: demoPack(),
            prompt: prompt('K7s'),
            answer: const Attempt(choice: 1),
          ),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')),
      findsOneWidget,
    );
    expect(find.text('Mix'), findsOneWidget);
    expect(find.text('Fold'), findsOneWidget);
    expect(find.text('70%'), findsOneWidget);
    expect(find.text('Raise to 3 BB'), findsOneWidget);
    expect(find.text('30%'), findsOneWidget);
    expect(find.text('Reference: Fold 70% · Raise to 3 BB 30%.'), findsNothing);
    // Review keeps every secondary fact, outcome sentence included, behind
    // the single tile.
    expect(find.text('K7s · K♠ 7♠'), findsOneWidget);
    expect(find.text('You raised to 3 BB.'), findsNothing);
    expect(find.textContaining('Nearest contrast:'), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey<String>('details')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('details')));
    await tester.pumpAndSettle();
    expect(find.text('You raised to 3 BB.'), findsOneWidget);
    expect(find.textContaining('Nearest contrast:'), findsOneWidget);

    await pump(
      tester,
      Builder(
        builder: (BuildContext context) => SingleChildScrollView(
          child: AnswerCard(
            pack: demoPack(),
            prompt: prompt('K7s'),
            answer: const Attempt(status: 'timeout'),
          ),
        ),
      ),
    );
    expect(
      find.text('Timed out — no answer recorded. Not recorded as a fold.'),
      findsOneWidget,
    );
    // A skipped/timeout attempt has no verdict copy: the banner says so.
    expect(find.text('Not graded'), findsOneWidget);
  });

  testWidgets('streak chip shows the in-memory streak only', (tester) async {
    // The chip is neutral information, never a verdict: it shows the current
    // streak only — the personal best lives in setup and the summary. Demo
    // packs hide the chip entirely.
    await pump(tester, question(prompt: prompt('K7s'), pack: studyPack()));
    expect(find.byKey(const ValueKey<String>('streak-chip')), findsOneWidget);
    expect(find.text('Streak 0'), findsOneWidget);
    expect(find.textContaining('local best'), findsNothing);

    await pump(
      tester,
      question(prompt: prompt('K7s'), streak: 2, pack: studyPack()),
    );
    expect(find.text('Streak 2'), findsOneWidget);
    // No verdict wording leaks into the pre-answer header.
    expect(find.textContaining('Correct ·'), findsNothing);
    expect(find.textContaining('Chart:'), findsNothing);
  });

  testWidgets('streak chip is hidden for demo packs', (tester) async {
    await pump(tester, question(prompt: prompt('K7s')));
    expect(find.byKey(const ValueKey<String>('streak-chip')), findsNothing);
  });

  testWidgets('practice runs add one muted not-scored line', (tester) async {
    await pump(
      tester,
      question(
        prompt: prompt('K7s'),
        answer: const Attempt(choice: 1),
        unscored: true,
      ),
    );
    expect(find.byKey(const ValueKey<String>('unscored-note')), findsOneWidget);
    expect(find.text('Practice — not scored'), findsOneWidget);

    await pump(
      tester,
      question(prompt: prompt('K7s'), answer: const Attempt(choice: 1)),
    );
    expect(find.text('Practice — not scored'), findsNothing);
  });

  testWidgets('the header help button opens the help sheet', (tester) async {
    await pump(tester, question(prompt: prompt('K7s')));
    await tester.tap(find.byKey(const ValueKey<String>('help')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('help-title')), findsOneWidget);
    expect(find.text('Help'), findsOneWidget);
    // The Practice entry says plainly what is and is not kept; scroll the
    // sheet list to reach it.
    await tester.scrollUntilVisible(
      find.text('Practice'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Practice'), findsOneWidget);
    expect(find.textContaining('not saved to Review'), findsOneWidget);
    expect(find.textContaining('best streak'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
  });
}
