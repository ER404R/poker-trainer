/// Milestone 3 (spec §6, §6A, §5): pure-Dart scoring for a reconstructed
/// 13x13 grid. No Flutter imports: scoring must be auditable and testable
/// in isolates and unit tests.
///
/// Contract (spec §6, §6A):
/// - Cell frequency score comes from the shared engine:
///   `splitScore(p, q) = 100 × (1 − 0.5 × Σ|p_i − q_i|)` (0..100).
/// - Range score is the weighted mean of cell scores. RFI weights each cell
///   by its combination count (6 pair, 4 suited, 12 offsuit). Conditional
///   spots use supplied reach weights when every reachable row carries one;
///   otherwise the combo weights are a labelled fallback
///   ([GridResult.weightedByReach] is false).
/// - Boundary score is the same weighted mean restricted to the reference
///   boundary subset from the engine, so correctly folded easy hands cannot
///   hide a weak boundary. Null when no boundary cells are defined.
/// - Unavailable cells (rows missing from the spot) are excluded and the
///   coverage is reported; a partial grid never claims a full-range result.
/// - Missed and extra combinations are computed per selected action only,
///   never summed over actions, with mutually exclusive hand families
///   (spec §6A.E). For a pure action the positive and negative parts of
///   (user − reference) × combos are reported even when their net is zero.
library;

import '../packs/classes.dart';
import '../packs/labels.dart';
import '../packs/pack.dart';
import 'engine.dart';

/// The five mutually exclusive hand families used for missed/extra reports
/// (spec §6A.E), in canonical order.
const List<String> kReportFamilies = <String>[
  'Pairs',
  'Suited aces',
  'Offsuit aces',
  'Other suited',
  'Other offsuit',
];

/// Per-action missed/extra combination counts for one reconstructed grid
/// (spec §6A.C, §6A.E).
class ActionBreakdown {
  const ActionBreakdown({
    required this.actionIndex,
    required this.actionId,
    required this.extraCombos,
    required this.missedCombos,
    required this.byFamily,
  });

  /// Index into `spot.actions` this breakdown belongs to.
  final int actionIndex;

  /// Raw action id, e.g. 'raise'.
  final String actionId;

  /// Σ max(0, user − reference) × combos over scored cells.
  final double extraCombos;

  /// Σ max(0, reference − user) × combos over scored cells.
  final double missedCombos;

  /// Extra/missed combos per hand family, always for all five families.
  final Map<String, (double extra, double missed)> byFamily;
}

/// One cell's largest deviation, used for the detailed cell report.
class CellDifference {
  const CellDifference({
    required this.hand,
    required this.actionIndex,
    required this.user,
    required this.reference,
    required this.weighted,
  });

  final String hand;
  final int actionIndex;
  final double user;
  final double reference;

  /// |user − reference| × cell weight (combos or reach).
  final double weighted;
}

/// Result of scoring one reconstructed grid (spec §6, §6A.E).
class GridResult {
  const GridResult({
    required this.score,
    required this.boundaryScore,
    required this.differences,
    required this.cells,
    required this.scoredClasses,
    required this.totalClasses,
    required this.weightedByReach,
    required this.byAction,
  });

  /// Weighted range score, 0..100.
  final double score;

  /// Weighted score over the reference boundary subset only; null when the
  /// engine defines no boundary cells for this spot.
  final double? boundaryScore;

  /// The three largest weighted deviations as display strings, ordered by
  /// largest weighted deviation, ties in canonical hand order. Feeds the
  /// practise set (spec §6A.A.4).
  final List<String> differences;

  /// Every non-zero deviation, same order as [differences] (superset).
  final List<CellDifference> cells;

  /// Number of scored (available and reachable) hand classes.
  final int scoredClasses;

  /// Total hand classes in the grid (169). Coverage is scoredClasses of
  /// totalClasses; partial data must never be presented as full-range.
  final int totalClasses;

  /// False when reach weights were unavailable and combo weights were used
  /// as a labelled fallback for a conditional spot.
  final bool weightedByReach;

  /// Missed/extra breakdown per modeled action, in spot action order.
  final List<ActionBreakdown> byAction;
}

/// The baseline action index for a spot (spec §5): fold when modeled (RFI
/// always starts all fold), otherwise the first modeled action.
int baselineActionIndex(Spot spot) {
  final fold = spot.actions.indexWhere((a) => a.$1 == 'fold');
  return fold >= 0 ? fold : 0;
}

/// The baseline action vector for a spot: 100% on the baseline action.
List<double> baselineVector(Spot spot) {
  return List<double>.filled(spot.actions.length, 0)
    ..[baselineActionIndex(spot)] = 1.0;
}

/// Score [answers] (per-hand action vectors; missing rows mean the baseline
/// vector) against the reference in [spot].
GridResult scoreGrid(Spot spot, Map<String, List<double>> answers) {
  final int nActions = spot.actions.length;
  final List<double> baseline = baselineVector(spot);

  // Scoring weight per cell: reach weights for conditional spots when every
  // reachable row carries one, combo weights for RFI and as the labelled
  // fallback (spec §6).
  final bool rfi = spot.state.scenario == 'RFI';
  final bool reachAvailable =
      !rfi &&
      spot.hands.values.where((h) => h.reachable).every((h) => h.reach != null);

  double weightFor(String name) {
    if (rfi) return comboCount(name).toDouble();
    if (reachAvailable) return comboCount(name) * spot.hands[name]!.reach!;
    return comboCount(name).toDouble();
  }

  // Scored cells: rows present and reachable (spec §6: exclude unavailable).
  final List<String> scored = <String>[
    for (final String name in handNames)
      if (spot.hands[name] != null && spot.hands[name]!.reachable) name,
  ];

  double totalWeight = 0;
  double weightedScore = 0;
  double boundaryWeight = 0;
  double boundaryScoreSum = 0;
  final List<CellDifference> cells = <CellDifference>[];

  final Set<String> boundary = engineBoundaries(spot);

  for (final String name in scored) {
    final Strategy hand = spot.hands[name]!;
    final List<double> q = _userVector(spot, answers, name, baseline, nActions);
    final double w = weightFor(name);
    final double cellScore = splitScore(hand.p, q);
    totalWeight += w;
    weightedScore += w * cellScore;
    if (boundary.contains(name)) {
      boundaryWeight += w;
      boundaryScoreSum += w * cellScore;
    }

    // Largest deviation across actions for the cell report.
    int worst = 0;
    double worstDelta = 0;
    for (int k = 0; k < nActions; k++) {
      final double d = (q[k] - hand.p[k]).abs();
      if (d > worstDelta) {
        worstDelta = d;
        worst = k;
      }
    }
    if (worstDelta > 0) {
      cells.add(
        CellDifference(
          hand: name,
          actionIndex: worst,
          user: q[worst],
          reference: hand.p[worst],
          weighted: worstDelta * w,
        ),
      );
    }
  }

  cells.sort((a, b) {
    final int byWeight = b.weighted.compareTo(a.weighted);
    return byWeight != 0
        ? byWeight
        : handNames.indexOf(a.hand).compareTo(handNames.indexOf(b.hand));
  });

  final double score = totalWeight == 0 ? 0 : weightedScore / totalWeight;
  final double? boundaryScore = boundaryWeight == 0
      ? null
      : boundaryScoreSum / boundaryWeight;

  // Per-action missed/extra for the selected action report (spec §6A.C:
  // never summed over actions).
  final List<ActionBreakdown> byAction = <ActionBreakdown>[];
  for (int k = 0; k < nActions; k++) {
    double extra = 0;
    double missed = 0;
    final Map<String, (double, double)> fam = {
      for (final String f in kReportFamilies) f: (0.0, 0.0),
    };
    for (final String name in scored) {
      final Strategy hand = spot.hands[name]!;
      final List<double> q = _userVector(
        spot,
        answers,
        name,
        baseline,
        nActions,
      );
      final double combos = comboCount(name).toDouble();
      final double extraPart = (q[k] - hand.p[k]) * combos;
      if (extraPart > 0) extra += extraPart;
      if (-extraPart > 0) missed += -extraPart;
      final (double e, double m) = fam[handFamily(name)]!;
      fam[handFamily(name)] = (
        e + (extraPart > 0 ? extraPart : 0),
        m + (extraPart < 0 ? -extraPart : 0),
      );
    }
    byAction.add(
      ActionBreakdown(
        actionIndex: k,
        actionId: spot.actions[k].$1,
        extraCombos: extra,
        missedCombos: missed,
        byFamily: fam,
      ),
    );
  }

  return GridResult(
    score: score,
    boundaryScore: boundaryScore,
    differences: [
      for (final CellDifference c in cells.take(3)) _diffLabel(spot, c),
    ],
    cells: cells,
    scoredClasses: scored.length,
    totalClasses: handNames.length,
    weightedByReach: rfi || reachAvailable,
    byAction: byAction,
  );
}

/// Display string for one cell difference, e.g. `AKs: Raise to 3 BB 50% vs
/// 20%` (uses the labels helpers).
String _diffLabel(Spot spot, CellDifference c) {
  final String label = actionLabel(spot.actions[c.actionIndex]);
  return '${c.hand}: $label ${_pct(c.user)} vs ${_pct(c.reference)}';
}

String _pct(double v) => '${(v * 100).toStringAsFixed(2)}%';

/// A missing drawing entry denotes the chosen baseline, never a partial split.
List<double> _userVector(
  Spot spot,
  Map<String, List<double>> answers,
  String name,
  List<double> baseline,
  int nActions,
) {
  final List<double>? a = answers[name];
  if (a == null) return baseline;
  if (a.length != nActions ||
      a.any((v) => !v.isFinite || v < 0 || v > 1) ||
      (a.fold<double>(0, (sum, v) => sum + v) - 1).abs() > 1e-6) {
    throw ArgumentError('Incomplete split for $name');
  }
  return a;
}

/// Indirection so the engine import stays the single source of the boundary
/// subset definition (spec §6A.E: defined from the reference before scoring).
Set<String> engineBoundaries(Spot spot) => boundaries(spot);
