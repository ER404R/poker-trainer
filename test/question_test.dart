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
/// packs, so the chip contract is asserted on this one. Verification is
/// irrelevant to the Question widget.
Pack studyPack() {
  final Map<String, dynamic> raw =
      jsonDecode(syntheticPack()) as Map<String, dynamic>;
  raw['status'] = 'unverified';
  return validatePack(jsonEncode(raw));
}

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
    int best = 0,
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
    best: best,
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

    // Progress, profile and the compact spot table (spec §4).
    expect(find.text('Question 1 / 10'), findsOneWidget);
    expect(find.text('Demo'), findsOneWidget);
    expect(find.textContaining('6-max · 100 BB'), findsOneWidget);
    for (final String seat in <String>['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB']) {
      expect(find.text(seat), findsOneWidget);
    }
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Dealer'), findsOneWidget);
    expect(find.text('Fold'), findsWidgets); // UTG and HJ folded.
    expect(find.text('Pot 1.5 BB'), findsOneWidget);
    expect(find.textContaining('To call 1 BB'), findsOneWidget);
    expect(find.text('UTG fold'), findsOneWidget);
    expect(find.text('HJ fold'), findsOneWidget);
    expect(find.text('CO — you'), findsOneWidget);
    expect(find.text('K♠'), findsOneWidget);
    expect(find.text('7♠'), findsOneWidget);
    expect(find.text('K7s'), findsWidgets); // hero label and hand name.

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

  testWidgets('feedback shows facts, comparison and anchored Next', (
    tester,
  ) async {
    await pump(
      tester,
      question(prompt: prompt('K7s'), answer: const Attempt(choice: 1)),
    );

    expect(find.text('You raised to 3 BB.'), findsOneWidget);
    expect(
      find.text('Reference: Fold 70% · Raise to 3 BB 30%.'),
      findsOneWidget,
    );
    // The verdict banner carries one unambiguous wording; the fine-grained
    // fact chip stays as its child.
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')),
      findsOneWidget,
    );
    expect(find.text('Correct'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('verdict-fact')), findsOneWidget);
    expect(find.text('In range'), findsOneWidget);
    expect(
      find.textContaining('Estimate the full split next.'),
      findsOneWidget,
    );
    expect(find.text('EV loss 0.00 BB.'), findsOneWidget);
    expect(find.textContaining('Nearest contrast:'), findsOneWidget);

    // Post-answer actions: matrix, practise and the mixed-split offer.
    final matrix = find.byKey(const ValueKey<String>('matrix'));
    final practise = find.byKey(const ValueKey<String>('practise'));
    final frequency = find.byKey(const ValueKey<String>('frequency'));
    for (final Finder target in <Finder>[matrix, practise, frequency]) {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
    }
    await tester.pumpAndSettle();
    expect(matrixCount, 1);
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
    expect(find.text('You chose Raise to 3 BB'), findsOneWidget);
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
      ),
    );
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

    // After answering: the graded estimate, not the action buttons.
    await pump(
      tester,
      question(
        prompt: prompt('K7s', mode: Mode.frequency),
        answer: const Attempt(split: <double>[1, 0]),
      ),
    );
    expect(find.text('You submitted a split estimate.'), findsOneWidget);
    expect(
      find.text('Your estimate: Fold 100% · Raise to 3 BB 0%.'),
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
    expect(
      find.text('Reference mapping: Fold 00–69 · Raise to 3 BB 70–99.'),
      findsOneWidget,
    );
    // The banner reports the execution miss unambiguously; the fact chip
    // keeps the RNG wording.
    expect(
      find.byKey(const ValueKey<String>('verdict-banner')),
      findsOneWidget,
    );
    expect(find.text('Wrong'), findsOneWidget);
    expect(find.text('Ticket miss'), findsOneWidget);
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
    expect(find.text('Correct'), findsOneWidget);
    expect(find.text('In range'), findsOneWidget);
    expect(
      find.text('Reference: Fold 70% · Raise to 3 BB 30%.'),
      findsOneWidget,
    );
    // The hand identity stays visible in review.
    expect(find.text('K7s · K♠ 7♠'), findsOneWidget);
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
    // A skipped/timeout attempt has no grade: the banner says so explicitly.
    expect(find.text('Not graded'), findsOneWidget);
    expect(find.text('Unknown'), findsOneWidget);
  });

  testWidgets('streak chip shows the in-memory streak and stored best', (
    tester,
  ) async {
    // The chip is neutral information, never a verdict: it shows the current
    // streak and the personal best exactly as the player passes them. Demo
    // packs hide the chip entirely (no Best-streak tile to explain it).
    await pump(tester, question(prompt: prompt('K7s'), pack: studyPack()));
    expect(find.byKey(const ValueKey<String>('streak-chip')), findsOneWidget);
    expect(find.text('Streak 0 · local best 0'), findsOneWidget);

    await pump(
      tester,
      question(prompt: prompt('K7s'), streak: 2, best: 7, pack: studyPack()),
    );
    expect(find.text('Streak 2 · local best 7'), findsOneWidget);
    // No verdict wording leaks into the pre-answer header.
    expect(find.text('Correct'), findsNothing);
    expect(find.text('Wrong'), findsNothing);
  });

  testWidgets('streak chip is hidden for demo packs', (tester) async {
    await pump(tester, question(prompt: prompt('K7s')));
    expect(find.byKey(const ValueKey<String>('streak-chip')), findsNothing);
  });
}
