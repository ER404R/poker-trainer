/// Milestone 1 pure-Dart domain: the synthetic demo fixture, seeded deal
/// selection, session state and scoring. No Flutter imports here by design
/// (spec §2: hand representation, scoring and scheduling stay in pure Dart
/// with unit tests).
///
/// The bundled strategy data is an unmistakably artificial demo pack for one
/// 6-max / 100 BB / open-to-3BB CO RFI node, laid over the standard 13x13
/// grid: cell (row, col) with (row + col) % 4 == 0 is a pure raise, 1 and 3
/// are pure folds, 2 is a 50/50 mix. Arbitrary EVs: the supported action of
/// every pure decision is 0 BB and its unsupported action -0.1 BB; mixes tie
/// at 0/0. Two spec overrides: K7s keeps the §7 example row (fold 70 /
/// raise 30, EV 0/0) and 55 is a pure fold with missing EV. Nothing here is
/// real or strategic data, and demo scores never enter personal statistics.
library;

import 'dart:math' as math;

/// Provisional near-tie tolerance in BB (spec §6), shown until a documented
/// solver uncertainty is available.
const double kEvToleranceBb = 0.01;

/// Total distinct card combinations in the 169-class grid (spec §10).
const int kTotalCombos = 1326;

/// Demo spot identity (spec §1/§7): 6-max, 100 BB, open to 3 BB, CO RFI.
const String kDemoPackId = 'demo-6-100';
const String kDemoNodeId = 'co-rfi';
const int kDemoSeats = 6;
const double kDemoStackBb = 100;
const double kDemoOpenToBb = 3;

/// The one fixture hand with missing EVs. Per spec §6 a missing EV is null,
/// never zero, and choosing its unsupported raise is an error.
const String kMissingEvHandName = '55';

const String _ranks = 'AKQJT98765432';
const List<String> _suits = ['♠', '♥', '♦', '♣'];

enum HandClass { pair, suited, offsuit }

/// A hand class with its demo reference strategy for the CO RFI spot.
class Hand {
  const Hand({
    required this.name,
    required this.combos,
    required this.raise,
    this.foldEv,
    this.raiseEv,
  });

  /// Standard abbreviation, e.g. 'K7s', 'K7o', '77'.
  final String name;

  /// Distinct card combinations: 6 for pairs, 4 suited, 12 offsuit.
  final int combos;

  /// Reference raise frequency as a fraction 0..1; fold is 1 - raise.
  final double raise;

  /// EV in big blinds. Null when the dataset has no EV, never treated as 0.
  final double? foldEv;
  final double? raiseEv;

  double get fold => 1.0 - raise;

  HandClass get handClass {
    if (name[0] == name[1]) return HandClass.pair;
    return name.endsWith('s') ? HandClass.suited : HandClass.offsuit;
  }

  /// (higher rank, lower rank) as indices into 'AKQJT98765432'.
  (int, int) get ranks => (_ranks.indexOf(name[0]), _ranks.indexOf(name[1]));

  /// Spec §6: a positive reference frequency means the action is supported.
  bool supported(bool raised) => raised ? raise > 0 : fold > 0;

  /// Spec §6 EV loss: max(EV) - chosen EV, in BB. Null when either EV is
  /// missing, since the best action cannot be ranked; never zero by default.
  double? loss(bool raised) {
    if (foldEv == null || raiseEv == null) return null;
    return math.max(foldEv!, raiseEv!) - (raised ? raiseEv! : foldEv!);
  }

  /// Spec §6: count an error only for an unsupported action that is outside
  /// the EV tolerance or has unavailable EV. Supported actions are never
  /// errors, and a rare supported action is never wrong for being rare.
  bool error(bool raised) {
    if (supported(raised)) return false;
    final evLoss = loss(raised);
    return evLoss == null || evLoss > kEvToleranceBb;
  }
}

/// All 169 hand classes in row-major standard matrix order: for each row
/// A..2, the cells left to right are AA, AKs ... A2s; then AKo, KK, KQs ...
/// K2s; then AQo, KQo, QQ ... (pairs on the diagonal, suited above, offsuit
/// below). This is the synthetic demo CO RFI fixture.
final List<Hand> hands = List<Hand>.unmodifiable(_buildDemoHands());

List<Hand> _buildDemoHands() {
  final out = <Hand>[];
  for (var i = 0; i < 13; i++) {
    for (var j = 0; j < 13; j++) {
      final name = i == j
          ? '${_ranks[i]}${_ranks[j]}'
          : i < j
          ? '${_ranks[i]}${_ranks[j]}s'
          : '${_ranks[j]}${_ranks[i]}o'; // higher rank first
      out.add(_demoHand(name, i, j));
    }
  }
  return out;
}

Hand _demoHand(String name, int row, int col) {
  final combos = row == col ? 6 : (row < col ? 4 : 12);
  if (name == 'K7s') {
    // Spec §7 example row: {"K7s":{"p":[0.7,0.3],"evBb":[0,0]}}.
    return Hand(name: name, combos: combos, raise: 0.3, foldEv: 0, raiseEv: 0);
  }
  if (name == kMissingEvHandName) {
    // Missing EV arrays are allowed (spec §7): null, never zero.
    return Hand(name: name, combos: combos, raise: 0);
  }
  switch ((row + col) % 4) {
    case 0: // Pure raise: supported raise EV 0, unsupported fold -0.1.
      return Hand(
        name: name,
        combos: combos,
        raise: 1.0,
        foldEv: -0.1,
        raiseEv: 0,
      );
    case 1:
    case 3: // Pure fold: supported fold EV 0, unsupported raise -0.1.
      return Hand(
        name: name,
        combos: combos,
        raise: 0,
        foldEv: 0,
        raiseEv: -0.1,
      );
    default: // 50/50 mix with tied EVs.
      return Hand(
        name: name,
        combos: combos,
        raise: 0.5,
        foldEv: 0,
        raiseEv: 0,
      );
  }
}

/// One practice prompt: a hand class plus its two dealt cards, e.g. 'K♠'.
class Deal {
  const Deal(this.hand, this.first, this.second);

  final Hand hand;
  final String first;
  final String second;
}

/// Ten unique practice prompts, deterministic for [seed]. Always includes
/// the mixed hand K7s, the missing-EV hand 55 and one pure raise, so every
/// session exercises a mixed choice and a missing-EV case. Suits are random
/// but legal: suited classes get one shared suit, no duplicate cards, and
/// every dealt hand is in the fixture (never an unreachable hand).
List<Deal> deals(int seed) {
  final rng = math.Random(seed);
  final pool = List<Hand>.of(hands)..shuffle(rng);
  final selected = <Hand>[
    _namedHand('K7s'),
    _namedHand(kMissingEvHandName),
    pool.firstWhere((h) => h.raise == 1.0),
  ];
  for (final hand in pool) {
    if (selected.length == 10) break;
    if (selected.any((s) => s.name == hand.name)) continue;
    selected.add(hand);
  }
  selected.shuffle(rng);
  return [for (final hand in selected) _deal(hand, rng)];
}

Deal _deal(Hand hand, math.Random rng) {
  final (r0, r1) = hand.ranks;
  final c0 = _ranks[r0];
  final c1 = _ranks[r1];
  if (hand.handClass == HandClass.suited) {
    final suit = _suits[rng.nextInt(_suits.length)];
    return Deal(hand, '$c0$suit', '$c1$suit');
  }
  // Pairs and offsuit hands need two different suits, never the same card.
  final s0 = rng.nextInt(_suits.length);
  final s1 = (s0 + 1 + rng.nextInt(_suits.length - 1)) % _suits.length;
  return Deal(hand, '$c0${_suits[s0]}', '$c1${_suits[s1]}');
}

/// A demo session over fixed prompts. [answers] holds one entry per answered
/// prompt (true = raise, false = fold); [index] runs 0..prompts.length and
/// prompts.length means the session is finished.
class Session {
  Session({
    required this.id,
    required this.started,
    required this.prompts,
    required this.answers,
    required this.index,
  });

  final int id;
  final DateTime started;
  final List<Deal> prompts;
  final List<bool> answers;
  final int index;

  bool get finished => index >= prompts.length;

  /// Feedback is visible exactly when the current prompt has been answered,
  /// i.e. answers.length == index + 1 and the session is not finished.
  bool get feedback => !finished && answers.length == index + 1;
}

/// Result of comparing a reconstructed range against a reference.
class RangeResult {
  const RangeResult({
    required this.score,
    required this.extra,
    required this.missing,
    required this.deviations,
  });

  /// Spec §6 range score, 0..100: 100 × (1 − Σ|Δraise|×combos / supplied
  /// coverage). Custom reference grids are scored by their own combination
  /// total; the full fixture scores against 1326.
  final double score;

  /// Raise combinations marked above the reference (selected action only,
  /// spec §6C positive part; reported even when it nets against [missing]).
  final double extra;

  /// Raise combinations marked below the reference (selected action only,
  /// spec §6C negative part).
  final double missing;

  /// Only differing hands, largest weighted deviation first, canonical order
  /// on ties.
  final List<Hand> deviations;
}

/// Spec §6/§6C reconstruction comparison. A missing user entry means fold.
/// [reference] defaults to the demo fixture; pass a custom list (such as a
/// spec example grid) to compare without touching the fixture. Scores use
/// the supplied reference's own combination coverage as the denominator.
/// Unknown user keys are ignored.
RangeResult compareRange(Map<String, double> raises, {List<Hand>? reference}) {
  final ref = reference ?? hands;
  var extra = 0.0;
  var missing = 0.0;
  var totalDifference = 0.0;
  var coverage = 0;
  final differing = <(int, double, Hand)>[];
  for (var i = 0; i < ref.length; i++) {
    final hand = ref[i];
    coverage += hand.combos;
    final user = raises[hand.name] ?? 0.0;
    final delta = user - hand.raise;
    if (delta > 0) extra += delta * hand.combos;
    if (delta < 0) missing += -delta * hand.combos;
    final weighted = delta.abs() * hand.combos;
    totalDifference += weighted;
    if (weighted > 1e-9) differing.add((i, weighted, hand));
  }
  differing.sort((a, b) {
    if (a.$2 != b.$2) return b.$2.compareTo(a.$2);
    return a.$1.compareTo(b.$1);
  });
  var score = coverage == 0 ? 0.0 : 100.0 * (1.0 - totalDifference / coverage);
  if (score < 0) score = 0;
  if (score > 100) score = 100;
  return RangeResult(
    score: score,
    extra: extra,
    missing: missing,
    deviations: [for (final d in differing) d.$3],
  );
}

/// Spec §6A nearest hand: the nearest eligible class of the same class
/// (pair / suited / offsuit) with a different supported action set or at
/// least 20 percentage points of change in one action. Prefers changing one
/// rank (minimal rank distance); ties break by largest frequency change,
/// then canonical order. Throws [StateError] only when no hand qualifies,
/// so the UI can hide the comparison.
Hand nearest(Hand hand) {
  final candidates = <Hand>[];
  for (final other in hands) {
    if (other.name == hand.name || other.handClass != hand.handClass) {
      continue;
    }
    final change = (other.raise - hand.raise).abs();
    final differentActions =
        (other.raise > 0) != (hand.raise > 0) ||
        (other.fold > 0) != (hand.fold > 0);
    if (!differentActions && change < 0.2 - 1e-9) continue;
    candidates.add(other);
  }
  candidates.sort((a, b) {
    final distance = _rankDistance(hand, a).compareTo(_rankDistance(hand, b));
    if (distance != 0) return distance;
    final changeA = (a.raise - hand.raise).abs();
    final changeB = (b.raise - hand.raise).abs();
    if (changeA != changeB) return changeB.compareTo(changeA);
    return hands.indexOf(a).compareTo(hands.indexOf(b));
  });
  if (candidates.isEmpty) {
    throw StateError('No eligible nearest hand for ${hand.name}.');
  }
  return candidates.first;
}

int _rankDistance(Hand a, Hand b) {
  final ra = a.ranks;
  final rb = b.ranks;
  return (ra.$1 - rb.$1).abs() + (ra.$2 - rb.$2).abs();
}

Hand _namedHand(String name) => hands.firstWhere((h) => h.name == name);

/// Spec §6 frequency score: 100 × (1 − 0.5 × Σ|p − q|) over complete action
/// probability vectors; a missing action counts as 0. Example: a 70/30
/// fold/raise reference against a 100/0 estimate scores 70.
double frequencyScore(Map<String, double> user, Map<String, double> reference) {
  final keys = <String>{...user.keys, ...reference.keys};
  var difference = 0.0;
  for (final key in keys) {
    difference += ((user[key] ?? 0.0) - (reference[key] ?? 0.0)).abs();
  }
  return 100.0 * (1.0 - 0.5 * difference);
}
