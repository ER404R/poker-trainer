import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/betting.dart';
import 'package:poker_trainer/packs/classes.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/grid_score.dart';

/// The synthetic CO RFI spot: 6-max, 100 BB, open to 3 BB, fold/raise.
Spot coRfi() {
  final Pack pack = validatePack(syntheticPack());
  return pack.nodes.firstWhere((n) => n.id == 'co-rfi');
}

/// A hand-built RFI spot for the spec §6A.F worked example: the reference
/// folds everything except K7s (fully open); the user opens 77 (extra 6
/// combos) and misses K7s (4 missing).
Spot workedExample() {
  final hands = <String, Strategy>{
    for (final String name in handNames)
      name: Strategy(
        p: name == 'K7s' ? const <double>[0, 1] : const <double>[1, 0],
        evBb: null,
        reach: null,
        reachable: true,
      ),
  };
  return Spot(
    id: 'worked',
    actor: 'CO',
    history: const [],
    actions: const [('fold', null), ('raise', 3000)],
    hands: hands,
    state: BettingState(
      actor: 'CO',
      contributions: const {'CO': 0},
      folded: const {},
      pending: const ['CO'],
      potMbb: 1500,
      callMbb: 0,
      lastRaiseMbb: 0,
      scenario: 'RFI',
    ),
  );
}

/// A conditional spot with only some rows present, for coverage and
/// unavailable/unreachable exclusion.
Spot partialConditional({bool withReach = true, bool unreachable = false}) {
  final names = handNames.take(5).toList();
  final hands = <String, Strategy>{
    for (final String name in names)
      name: unreachable && name == names.last
          ? Strategy(p: const [], evBb: null, reach: 0, reachable: false)
          : Strategy(
              p: const [0.5, 0.5],
              evBb: null,
              reach: withReach ? 1 : null,
              reachable: true,
            ),
  };
  return Spot(
    id: 'partial',
    actor: 'BTN',
    history: const [],
    actions: const [('fold', null), ('call', 3000)],
    hands: hands,
    state: BettingState(
      actor: 'BTN',
      contributions: const {'BTN': 0},
      folded: const {},
      pending: const ['BTN'],
      potMbb: 1500,
      callMbb: 3000,
      lastRaiseMbb: 0,
      scenario: 'Facing open',
    ),
  );
}

void main() {
  group('exact and wrong grids', () {
    test('the reference itself scores 100 with no differences', () {
      final Spot spot = coRfi();
      final answers = {
        for (final String name in handNames) name: spot.hands[name]!.p,
      };
      final GridResult result = scoreGrid(spot, answers);
      expect(result.score, 100.0);
      expect(result.cells, isEmpty);
      expect(result.differences, isEmpty);
      expect(result.scoredClasses, 169);
      expect(result.totalClasses, 169);
      // When a boundary subset exists, a perfect grid scores it perfectly.
      expect(result.boundaryScore, anyOf(null, 100.0));
    });

    test('all baseline fold scores below the reference', () {
      final Spot spot = coRfi();
      final GridResult result = scoreGrid(spot, {});
      expect(result.score, lessThan(100));
      expect(result.score, greaterThan(0));
      expect(result.differences.length, 3);
      expect(result.weightedByReach, isTrue); // RFI is combo-weighted.
    });

    test('spec §6A.F: 6 extra and 4 missed, score 100×(1−10/1326)', () {
      final Spot spot = workedExample();
      final GridResult result = scoreGrid(spot, {
        '77': const [0, 1], // opens a pair the reference folds: 6 extra.
        'K7s': const [1, 0], // misses the fully opened class: 4 missing.
      });
      expect(result.score, closeTo(100 * (1 - 10 / 1326), 1e-9));
      final ActionBreakdown raise = result.byAction.firstWhere(
        (b) => b.actionId == 'raise',
      );
      expect(raise.extraCombos, 6);
      expect(raise.missedCombos, 4);
      expect(raise.byFamily['Pairs']!.$1, 6);
      expect(raise.byFamily['Pairs']!.$2, 0);
      expect(raise.byFamily['Other suited']!.$1, 0);
      expect(raise.byFamily['Other suited']!.$2, 4);
      expect(result.cells.length, 2);
      expect(result.differences.first, contains('77'));
    });

    test('both extra and missing report when the net difference is zero', () {
      // workedExample opens K7s (4 combos). The user opens 54s instead:
      // 4 extra and 4 missed — net zero, but both parts are reported.
      final Spot spot = workedExample();
      final GridResult result = scoreGrid(spot, {
        '54s': const [0, 1],
      });
      final ActionBreakdown raise = result.byAction.firstWhere(
        (b) => b.actionId == 'raise',
      );
      expect(raise.extraCombos, 4);
      expect(raise.missedCombos, 4);
      expect(raise.extraCombos - raise.missedCombos, 0);
    });

    test('fold breakdown counts the complement of the raise breakdown', () {
      final Spot spot = workedExample();
      final GridResult result = scoreGrid(spot, {
        '77': const [0, 1],
        'K7s': const [1, 0],
      });
      final ActionBreakdown fold = result.byAction.firstWhere(
        (b) => b.actionId == 'fold',
      );
      expect(fold.extraCombos, 4); // folded the opened class.
      expect(fold.missedCombos, 6); // opened a folded class.
    });
  });

  group('coverage, weights and differences', () {
    test('missing rows are excluded and coverage is reported', () {
      final Spot spot = partialConditional();
      final GridResult result = scoreGrid(spot, {});
      expect(result.scoredClasses, 5);
      expect(result.totalClasses, 169);
      expect(result.weightedByReach, isTrue); // reach weights supplied.
    });

    test('an unreachable row is excluded from scoring', () {
      final Spot spot = partialConditional(unreachable: true);
      final GridResult result = scoreGrid(spot, {});
      expect(result.scoredClasses, 4);
    });

    test('conditional spot without reach falls back and is labelled', () {
      final Spot spot = partialConditional(withReach: false);
      final GridResult result = scoreGrid(spot, {});
      expect(result.weightedByReach, isFalse);
    });

    test('differences are ordered by largest weighted deviation', () {
      // Two deviations: 77 (6 combos) and K7s (4 combos); 77 must come first.
      final Spot spot = workedExample();
      final GridResult result = scoreGrid(spot, {
        '77': const [0, 1],
        'K7s': const [1, 0],
      });
      expect(result.differences, hasLength(2));
      expect(result.differences[0], startsWith('77:'));
      expect(result.differences[1], startsWith('K7s:'));
      expect(result.cells.first.weighted, 6);
      expect(result.cells[1].weighted, 4);
    });

    test('boundary score is defined from the reference before scoring', () {
      final Spot spot = coRfi();
      final GridResult result = scoreGrid(spot, {});
      final Set<String> boundary = boundaries(spot);
      if (boundary.isEmpty) {
        expect(result.boundaryScore, isNull);
      } else {
        expect(result.boundaryScore, isNotNull);
        expect(result.boundaryScore!, inInclusiveRange(0, 100));
      }
    });

    test('splitScore follows the spec frequency formula', () {
      // 70/30 against 50/50 scores 80 (spec §6).
      expect(splitScore(const [0.7, 0.3], const [0.5, 0.5]), closeTo(80, 1e-9));
      expect(
        splitScore(const [1.0, 0.0], const [1.0, 0.0]),
        closeTo(100, 1e-9),
      );
      expect(splitScore(const [1.0, 0.0], const [0.0, 1.0]), closeTo(0, 1e-9));
    });
  });

  group('baseline helpers', () {
    test('RFI baseline is fold', () {
      expect(baselineActionIndex(coRfi()), 0);
      expect(baselineVector(coRfi()), const [1.0, 0.0]);
    });

    test('non-RFI baseline is the first action when fold is missing', () {
      final Spot spot = partialConditional();
      expect(baselineActionIndex(spot), 0);
    });
  });
}
