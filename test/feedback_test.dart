// Milestone 3 (spec §6A.C, §6, §6F): the typed feedback builder is pure
// Dart and deterministic — every number is asserted against the synthetic
// fixture or a hand-built pack, with the §6 worked examples verbatim.
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/feedback.dart';
import 'package:poker_trainer/study/types.dart';

Pack demoPack() => validatePack(syntheticPack());

/// A minimal valid pack for the near-tie, contradiction and missing-row
/// cases. AA is a 50/50 mix with a 0.4 BB EV gap on the supported side
/// (contradiction); KK is a pure raise with a 0.005 BB fold-EV gap (near
/// tie). The no-hands node exercises a missing reference row.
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
        "AA": {"p": [0.5, 0.5], "evBb": [0.4, 0], "reach": 1},
        "KK": {"p": [0, 1], "evBb": [0, 0.005], "reach": 1},
        "QQ": {"p": [0.99, 0.01], "evBb": [0, 0], "reach": 1},
        "JJ": {"p": [0.99999999, 0.00000001], "reach": 1}
      }
    },
    {
      "id": "no-hands",
      "actor": "BTN",
      "history": [["UTG", "fold", 0], ["HJ", "fold", 0], ["CO", "fold", 0]],
      "actions": [{"id": "fold"}, {"id": "raise", "toMbb": 3000}],
      "hands": {}
    }
  ]
}
''');

Prompt prompt(
  String node,
  String hand, {
  Mode mode = Mode.drill,
  int ticket = 0,
}) => Prompt(
  node: node,
  hand: hand,
  first: 'K♠',
  second: '7♠',
  ticket: ticket,
  mode: mode,
  reason: 'test',
);

bool hasText(StudyFeedback feedback, String text) =>
    feedback.facts.any((Fact fact) => fact.text == text);

void main() {
  group('decision feedback (spec §6A.C)', () {
    test('supported mix offers the full split next (§6D)', () {
      final Pack pack = demoPack();
      final Prompt p = prompt('co-rfi', 'K7s');
      final Grade g = grade(pack, p, choice: 1);
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 1),
        grade: g,
        nearest: (_) => null,
      );
      expect(f.templateId, 'supported-mix');
      expect(f.next, NextExercise.frequency);
      expect(hasText(f, 'You raised to 3 BB.'), isTrue);
      // The duplicate reference line is gone: the bars carry the shares.
      expect(hasText(f, 'Reference: Fold 70% · Raise to 3 BB 30%.'), isFalse);
      expect(hasText(f, 'Raise to 3 BB is in the chart at 30%.'), isFalse);
      expect(hasText(f, 'EV loss 0.00 BB.'), isTrue);
      // Brief §4: one plain verdict word, and structured shares for the
      // proportional bars with chosen and unique-dominant markers.
      expect(f.headline, 'Mix');
      expect(f.tag, isNull);
      expect(f.mix, hasLength(2));
      expect(f.mix![0].label, 'Fold');
      expect(f.mix![0].dominant, isTrue);
      expect(f.mix![0].chosen, isFalse);
      expect(f.mix![1].label, 'Raise to 3 BB');
      expect(f.mix![1].chosen, isTrue);
      expect(f.mix![1].dominant, isFalse);
    });

    test('supported pure action never claims a split (§6)', () {
      final Pack pack = demoPack();
      final Prompt p = prompt('co-rfi', 'AA');
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 1),
        grade: grade(pack, p, choice: 1),
        nearest: (_) => null,
      );
      expect(f.templateId, 'supported');
      expect(hasText(f, 'Raise to 3 BB is in the chart at 100%.'), isFalse);
      expect(
        f.facts.any((Fact fact) => fact.text.contains('Estimate the full')),
        isFalse,
      );
      expect(f.next, NextExercise.none);
      expect(f.headline, 'Correct');
      expect(f.tag, isNull);
      expect(f.mix, hasLength(1));
      expect(f.mix!.single.label, 'Raise to 3 BB');
      expect(f.mix!.single.chosen, isTrue);
      expect(f.mix!.single.dominant, isTrue);
    });

    test('missed opening follows the §6A.C pattern', () {
      final Pack pack = demoPack();
      final Prompt p = prompt('co-rfi', 'AA');
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 0),
        grade: grade(pack, p, choice: 0),
        nearest: (_) => 'K7s',
      );
      expect(f.templateId, 'missed-open');
      expect(hasText(f, 'You folded.'), isTrue);
      expect(hasText(f, 'The chart opens AA 100% of the time.'), isTrue);
      expect(hasText(f, 'The reference does not use Fold with AA.'), isFalse);
      expect(hasText(f, 'EV loss 0.10 BB.'), isTrue);
      expect(
        hasText(
          f,
          'Nearest contrast: K7s — Fold 70% · Raise to 3 BB '
          '30%.',
        ),
        isTrue,
      );
      expect(f.next, NextExercise.compare);
      // Brief §4: one plain verdict word, the chart action as a supporting
      // sentence, and the retired 'Error' chip as 'Not in chart'.
      expect(f.headline, 'Wrong');
      expect(f.detail, 'The chart plays Raise to 3 BB.');
      expect(f.tag, 'Not in chart');
    });

    test('near tie outside support is within the visible tolerance (§6)', () {
      final Pack pack = tinyPack();
      // KK is a pure raise with a 0.005 BB fold-EV gap: folding is
      // unsupported but inside the provisional tolerance.
      final Prompt p = prompt('co-rfi', 'KK');
      final Grade g = grade(pack, p, choice: 0);
      expect(g.supported, isFalse);
      expect(g.error, isFalse, reason: 'inside tolerance, not an error');
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 0),
        grade: g,
        nearest: (_) => null,
      );
      expect(f.templateId, 'near-tie');
      expect(
        hasText(
          f,
          'The reference does not use this action. Its EV is within 0.01 BB '
          'of the best action.',
        ),
        isTrue,
      );
      expect(
        f.facts.any((Fact fact) => fact.text.contains('EV loss')),
        isFalse,
        reason: 'a near tie is not reported as a cost',
      );
      // Brief §4: near ties read positive, and the retired 'Near tie' chip
      // becomes a tappable tag.
      expect(f.tag, 'Also acceptable (within 0.01 BB)');
      expect(f.headline, 'Correct');
    });

    test('unsupported without EV omits every EV clause (§6A.C)', () {
      final Pack pack = demoPack();
      // 55 is the fixture hand with a missing EV array (demo/model.dart).
      final Prompt p = prompt('co-rfi', '55');
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 1),
        grade: grade(pack, p, choice: 1),
        nearest: (_) => null,
      );
      expect(f.templateId, 'unsupported');
      // The missing-EV gap surfaces once, only because it changes the verdict.
      expect(hasText(f, 'EV unavailable for this spot.'), isTrue);
      expect(
        f.facts.any((Fact fact) => fact.text.contains('EV loss')),
        isFalse,
      );
      expect(
        hasText(f, 'The reference does not use Raise to 3 BB with 55.'),
        isFalse,
      );
      expect(f.headline, 'Wrong');
      expect(f.tag, 'Not in chart');
    });

    test('missing and unreachable rows are never folds (§3)', () {
      final Pack pack = tinyPack();
      final StudyFeedback missing = buildFeedback(
        pack: pack,
        prompt: prompt('no-hands', 'AKs'),
        answer: const Attempt(choice: 0),
        grade: grade(pack, prompt('no-hands', 'AKs'), choice: 0),
      );
      expect(missing.templateId, 'evidence-gap');
      expect(
        hasText(missing, 'Hand AKs is not in the reference for this spot.'),
        isTrue,
      );
      expect(missing.headline, 'No chart data for this hand');
      expect(missing.tag, 'No data for this hand');

      final Pack demo = demoPack();
      final Prompt unreachable = prompt('btn-co', '22');
      final StudyFeedback f = buildFeedback(
        pack: demo,
        prompt: unreachable,
        answer: const Attempt(choice: 0),
        grade: grade(demo, unreachable, choice: 0),
      );
      expect(f.templateId, 'evidence-gap');
      expect(
        hasText(
          f,
          'Hand 22 is marked unreachable in the reference for this '
          'spot.',
        ),
        isTrue,
      );
      expect(
        f.facts.any((Fact fact) => fact.text.contains('Fold 0%')),
        isFalse,
      );
    });

    test(
      'a flagged contradiction warns first and suspends the verdict (§6)',
      () {
        final Pack pack = tinyPack();
        final Prompt p = prompt('co-rfi', 'AA');
        final Grade g = grade(pack, p, choice: 1);
        expect(g.contradiction, isTrue);
        expect(g.error, isNull);
        final StudyFeedback f = buildFeedback(
          pack: pack,
          prompt: p,
          answer: const Attempt(choice: 1),
          grade: g,
          nearest: (_) => null,
        );
        expect(f.warnings.single, contains('Data review'));
        expect(describeFeedback(f).startsWith(f.warnings.single), isTrue);
      },
    );
  });

  group('split and RNG feedback (spec §6, §5)', () {
    test('a 100/0 estimate against 70/30 scores 70 (§6 worked example)', () {
      final Pack pack = demoPack();
      final Prompt p = prompt('co-rfi', 'K7s', mode: Mode.frequency);
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(split: <double>[1, 0]),
        grade: grade(pack, p, split: const <double>[1, 0]),
        nearest: (_) => null,
      );
      expect(f.templateId, 'split');
      expect(hasText(f, 'You submitted a split estimate.'), isTrue);
      // Brief §4: the reveal row marks the chart's best action next to the
      // player's estimate.
      expect(
        hasText(f, 'Your estimate: Fold 100% · Raise to 3 BB 0%. Best: Fold.'),
        isTrue,
      );
      expect(hasText(f, 'Frequency score 70 / 100.'), isTrue);
      // Brief §4: a split estimate is scored in the banner, never 'Not graded'.
      expect(f.headline, 'Score 70 / 100');
    });

    test('a 50/50 estimate against 70/30 scores 80 (§6 worked example)', () {
      final Pack pack = demoPack();
      final Prompt p = prompt('co-rfi', 'K7s', mode: Mode.frequency);
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(split: <double>[0.5, 0.5]),
        grade: grade(pack, p, split: const <double>[0.5, 0.5]),
        nearest: (_) => null,
      );
      expect(hasText(f, 'Frequency score 80 / 100.'), isTrue);
    });

    test('a tied chart implies no single best in the reveal row (§6)', () {
      final Pack pack = tinyPack();
      // AA is a true 50/50 tie: the reveal row must not name a best action.
      final Prompt p = prompt('co-rfi', 'AA', mode: Mode.frequency);
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(split: <double>[0.5, 0.5]),
        grade: grade(pack, p, split: const <double>[0.5, 0.5]),
        nearest: (_) => null,
      );
      expect(
        hasText(f, 'Your estimate: Fold 50% · Raise to 3 BB 50%.'),
        isTrue,
      );
      expect(f.facts.any((Fact fact) => fact.text.contains('Best:')), isFalse);
    });

    test('a rounded 50/50 split has no Most played marker', () {
      expect(uniqueDominant([.501, .499]), isNull);
      expect(uniqueDominant([.49, .51]), 1);
    });

    test('99/1 keeps both shares and 1e-8 noise stays out (§6)', () {
      final Pack pack = tinyPack();
      final Prompt mix = prompt('co-rfi', 'QQ');
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: mix,
        answer: const Attempt(choice: 1),
        grade: grade(pack, mix, choice: 1),
        nearest: (_) => null,
      );
      expect(f.headline, 'Mix');
      expect(f.mix, hasLength(2));
      expect(f.mix!.map((MixEntry e) => e.label).toList(), <String>[
        'Fold',
        'Raise to 3 BB',
      ]);
      // Whole-percent shares: 99/1 reads as an instruction, never 0% for the
      // small supported side.
      expect(f.mix![0].p, 0.99);
      expect(f.mix![1].p, 0.01);
      expect(f.mix![1].chosen, isTrue);
      expect(f.mix![0].dominant, isTrue);
      // Epsilon noise: an unsupported 1e-8 action never becomes a bar.
      final Prompt noisy = prompt('co-rfi', 'JJ');
      final StudyFeedback g = buildFeedback(
        pack: pack,
        prompt: noisy,
        answer: const Attempt(choice: 1),
        grade: grade(pack, noisy, choice: 1),
        nearest: (_) => null,
      );
      expect(g.mix, hasLength(1));
      expect(g.headline, 'Wrong');
    });

    test('the ticket mapping is shown after answering (§5 frequency)', () {
      final Pack pack = demoPack();
      final Prompt p = prompt('co-rfi', 'K7s', mode: Mode.rng, ticket: 12);
      // 70/30 allocates 00–69 to fold and 70–99 to raise by largest
      // remainder (§6). Ticket 12 maps to fold; raising fails execution.
      final Grade g = grade(pack, p, choice: 1);
      expect(g.error, isTrue);
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 1),
        grade: g,
        nearest: (_) => null,
      );
      expect(f.templateId, 'ticket');
      expect(hasText(f, 'Ticket 12 maps to Fold.'), isTrue);
      expect(
        hasText(f, 'Reference mapping: Fold 00–69 · Raise to 3 BB 70–99.'),
        isTrue,
      );
      expect(
        hasText(
          f,
          'RNG execution is graded separately from strategy '
          'knowledge.',
        ),
        isTrue,
      );
      // RNG keeps the ticket vocabulary as its tag (brief §4) while the
      // headline word stays the chart verdict: execution and validity stay
      // separate, never merged into one line.
      expect(f.tag, 'Ticket miss');
      expect(f.headline, 'Mix');
    });

    test('a matching ticket is not an execution error (§6)', () {
      final Pack pack = demoPack();
      final Prompt p = prompt('co-rfi', 'K7s', mode: Mode.rng, ticket: 12);
      final Grade g = grade(pack, p, choice: 0);
      expect(g.error, isFalse);
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 0),
        grade: g,
        nearest: (_) => null,
      );
      expect(hasText(f, 'Ticket 12 maps to Fold.'), isTrue);
      expect(
        f.facts.any((Fact fact) => fact.text.contains('graded separately')),
        isFalse,
      );
      expect(f.tag, 'Correct ticket');
      expect(f.headline, 'Mix');
    });

    test('ticket ranges group contiguous tickets', () {
      expect(ticketRanges(const <int>[0, 0, 1]), const <(int, int, int)>[
        (0, 0, 1),
        (1, 2, 2),
      ]);
    });
  });

  group('status and attempt notes (spec §5, §6A.A.2)', () {
    test('timeout and skipped stay separate and never mean a fold', () {
      final Pack pack = demoPack();
      final Prompt p = prompt('co-rfi', 'K7s');
      for (final (String status, String text) in const [
        ('timeout', 'Timed out — no answer recorded. Not recorded as a fold.'),
        ('skipped', 'Skipped — no answer recorded.'),
      ]) {
        final StudyFeedback f = buildFeedback(
          pack: pack,
          prompt: p,
          answer: Attempt(status: status),
          grade: grade(pack, p),
          nearest: (_) => null,
        );
        expect(f.templateId, 'status');
        expect(hasText(f, text), isTrue);
        // The bars still carry the reference shares once; no verdict copy
        // until a choice is graded.
        expect(hasText(f, 'Reference: Fold 70% · Raise to 3 BB 30%.'), isFalse);
        expect(f.mix, hasLength(2));
        expect(f.mix!.every((MixEntry e) => !e.chosen), isTrue);
        expect(f.headline, isNull);
        expect(f.tag, isNull);
      }
    });

    test('assisted, confident-error and unsure-correct notes', () {
      final Pack pack = demoPack();
      final Prompt p = prompt('co-rfi', 'AA');
      final StudyFeedback assisted = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 1, assisted: true),
        grade: grade(pack, p, choice: 1),
        nearest: (_) => null,
      );
      expect(
        hasText(assisted, 'Assisted attempt — excluded from tests.'),
        isTrue,
      );

      final StudyFeedback confidentError = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 0, sure: true),
        grade: grade(pack, p, choice: 0),
        nearest: (_) => null,
      );
      expect(
        hasText(confidentError, 'Confident error flagged for review.'),
        isTrue,
      );

      final StudyFeedback unsureCorrect = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 1, sure: false),
        grade: grade(pack, p, choice: 1),
        nearest: (_) => null,
      );
      expect(
        hasText(
          unsureCorrect,
          'Uncertain correct answer flagged for a later check.',
        ),
        isTrue,
      );
    });
  });

  group('typed §6A.C templates and rendering', () {
    test('reconstruction reports extra and missed separately (§6A.F)', () {
      final Fact f = reconstructionFact(
        extra: 6,
        missing: 4,
        largestFamily: 'Pairs',
        evidence: 'calc grid compare(raise)',
      );
      expect(f.kind, FactKind.reconstruction);
      expect(
        f.text,
        'You included 6 extra combos and missed 4. Your largest gap was '
        'Pairs.',
      );
    });

    test('depth contrast reports signed percentage points (§6A.F)', () {
      final Fact up = depthContrastFact(
        action: 'raise',
        depthLow: 100,
        low: 0.40,
        depthHigh: 200,
        high: 0.65,
        evidence: 'calc depth pair',
      );
      expect(
        up.text,
        'At 100 BB the raise frequency is 40%. At 200 BB it is 65%. The '
        'change is +25 percentage points.',
      );
      final Fact down = depthContrastFact(
        action: 'raise',
        depthLow: 100,
        low: 0.65,
        depthHigh: 200,
        high: 0.40,
        evidence: 'calc depth pair',
      );
      expect(down.text, endsWith('-25 percentage points.'));
    });

    test('describeFeedback renders warnings first, then every fact', () {
      const StudyFeedback f = StudyFeedback(
        templateId: 'x',
        facts: <Fact>[
          Fact(FactKind.outcome, 'one', 'e1'),
          Fact(FactKind.reference, 'two', 'e2'),
        ],
        warnings: <String>['warn'],
      );
      expect(describeFeedback(f), 'warn\none\ntwo');
    });

    test('every fact carries an evidence reference', () {
      final Pack pack = demoPack();
      final Prompt p = prompt('co-rfi', 'K7s', mode: Mode.rng, ticket: 12);
      final StudyFeedback f = buildFeedback(
        pack: pack,
        prompt: p,
        answer: const Attempt(choice: 1, sure: true),
        grade: grade(pack, p, choice: 1),
      );
      expect(f.facts, isNotEmpty);
      for (final Fact fact in f.facts) {
        expect(fact.evidence, isNotEmpty);
      }
    });
  });
}
