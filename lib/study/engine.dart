/// Milestone 3 offline teaching engine (spec §5, §6, §6A): deterministic
/// prompt selection, boundary and nearest-hand discovery, RNG ticket
/// allocation, frequency scoring and typed grading. Pure Dart, no Flutter
/// imports, no model inference and no network access.
///
/// Selection contract (spec §5):
/// - Eligible spots are selected evenly; hands within a spot are weighted by
///   combination count times the known reach probability at that spot. When
///   reach is unknown, eligible classes are sampled uniformly and the prompt
///   reason is labelled 'practice'.
/// - Unreachable hands are never dealt; suits are randomised uniformly within
///   each class with no duplicate cards.
/// - `exclude` holds 'node/hand' keys so unlimited continuation avoids repeats
///   until the pool is exhausted; the caller resets the set afterwards. When
///   nothing eligible remains the result is empty.
/// - Boundary mode draws boundary hands and falls back to ordinary prompts
///   with a 'fallback' reason when no boundary hand exists (spec §5:
///   "Fall back to regular drills if empty and say so").
///
/// Scoring contract (spec §6): see [tickets], [splitScore] and [grade].
library;

import 'dart:math' show Random;

import '../packs/classes.dart';
import '../packs/labels.dart';
import '../packs/pack.dart';
import 'types.dart';

/// Provisional near-tie tolerance in BB (spec §6) until a documented solver
/// uncertainty is available; [Pack.precisionBb] overrides it per pack.
const double kEvToleranceBb = 0.01;

/// Spec §6 review trigger: reconstruction/frequency scores below this are
/// review-worthy.
const double kReviewScoreCut = 90;

/// Spec §6A.B nearest hand: at least this many percentage points of change in
/// one action makes a class a contrast even with an identical supported set.
const double kContrastChange = 0.2;

/// Typed grading result (spec §6). Nulls are meaningful: a missing reference
/// row, an unreachable hand and unavailable EV are unknown, never zero.
class Grade {
  const Grade({
    this.supported,
    this.error,
    this.contradiction = false,
    this.loss,
    this.score,
    this.tolerance = kEvToleranceBb,
    this.label = 'unknown',
  });

  /// Spec §6 action support: a positive reference frequency means supported.
  /// Null when the reference row is missing or unreachable, or when only a
  /// split estimate was submitted.
  final bool? supported;

  /// True only for review-triggering errors (spec §6): an unsupported choice
  /// outside tolerance or without EV, a wrong RNG ticket, or a split score
  /// below [kReviewScoreCut]. Null while a flagged contradiction is pending
  /// review; never true for a rare supported action.
  final bool? error;

  /// Spec §6: contradiction between a supported action and a large EV gap;
  /// excluded from adaptive scoring pending data review.
  final bool contradiction;

  /// Raw EV loss in BB (best EV minus chosen EV); null when EV is missing,
  /// never zero.
  final double? loss;

  /// Spec §6 frequency score for a supplied split estimate; null otherwise.
  final double? score;

  /// The EV tolerance in BB actually applied (pack precision or provisional).
  final double tolerance;

  /// Stable machine label: 'unknown', 'skipped', 'supported', 'near-tie',
  /// 'error', 'conflict', 'rng', 'frequency'.
  final String label;
}

// ---- prompt selection (spec §5) --------------------------------------------

class _HandCand {
  const _HandCand(this.name, this.weight, this.practice, this.mixed);

  final String name;

  /// combos × reach when reach is known, 1.0 for the uniform practice path.
  final double weight;
  final bool practice;

  /// True when at least two actions carry positive weight (spec §6: a
  /// supported action is never proof that the player knows the split).
  final bool mixed;
}

/// Deterministic prompt selection for [mode] (spec §5, §6A).
///
/// [actor], [scenario] and [node] filter eligible spots; [excludeObvious]
/// skips pure (single-action) strategies; [exclude] holds 'node/hand' keys to
/// avoid repeats in unlimited continuation. Selection is seeded: the same
/// [seed] and arguments always produce the same prompts, sampled without
/// replacement. Reasons carry 'practice' for uniform (reach-unknown)
/// sampling and 'fallback' when a boundary draw exhausts its pool.
List<Prompt> selectPrompts(
  Pack pack, {
  required int seed,
  required Mode mode,
  required int count,
  String? actor,
  String? scenario,
  String? node,
  bool excludeObvious = false,
  Set<String> exclude = const <String>{},
}) {
  if (count <= 0) return const <Prompt>[];
  final rng = Random(seed);
  final spots = <Spot>[
    for (final s in pack.nodes)
      if ((node == null || s.id == node) &&
          (actor == null || s.actor == actor) &&
          (scenario == null || s.state.scenario == scenario))
        s,
  ];
  if (spots.isEmpty) return const <Prompt>[];

  final mixedOnly = mode == Mode.frequency || mode == Mode.rng;
  // Boundary sets are only needed by the boundary, diagnostic and daily
  // modes; never compute them for the other modes.
  final needsBoundary =
      mode == Mode.boundary || mode == Mode.diagnostic || mode == Mode.daily;
  final boundarySets = <String, Set<String>>{
    if (needsBoundary)
      for (final s in spots) s.id: boundaries(s),
  };

  List<_HandCand> poolFor(Spot s, {required bool boundaryOnly}) {
    // Spec §5: hands by combination count times known reach probability. A
    // single missing reach anywhere in an eligible spot makes the whole spot
    // uniform practice sampling, never a mix of weighted and uniform hands.
    final reachKnown = s.hands.values
        .where((h) => h.reachable)
        .every((h) => h.reach != null);
    final out = <_HandCand>[];
    for (final entry in s.hands.entries) {
      final strategy = entry.value;
      if (!strategy.reachable) continue;
      if (exclude.contains('${s.id}/${entry.key}')) continue;
      final mixed = _isMixed(strategy);
      if (excludeObvious && !mixed) continue;
      if (mixedOnly && !mixed) continue;
      if (boundaryOnly && !boundarySets[s.id]!.contains(entry.key)) continue;
      out.add(
        _HandCand(
          entry.key,
          reachKnown ? comboCount(entry.key) * strategy.reach! : 1.0,
          !reachKnown,
          mixed,
        ),
      );
    }
    return out;
  }

  var boundaryPool = mode == Mode.boundary;
  var handsBySpot = <String, List<_HandCand>>{};
  for (final s in spots) {
    final list = poolFor(s, boundaryOnly: boundaryPool);
    if (list.isNotEmpty) handsBySpot[s.id] = list;
  }
  // Spec §5 Boundary: fall back to regular drills when the boundary pool is
  // empty, and say so in the reason.
  if (boundaryPool && handsBySpot.isEmpty) {
    boundaryPool = false;
    for (final s in spots) {
      final list = poolFor(s, boundaryOnly: false);
      if (list.isNotEmpty) handsBySpot[s.id] = list;
    }
  }

  final out = <Prompt>[];
  final used = <String>{};

  bool draw(
    String bucket, {
    bool Function(String spotId, _HandCand cand)? restrict,
  }) {
    // Restrict first filters the candidate spots: a bucket only considers
    // spots that still hold an unused candidate passing the restriction.
    final live = handsBySpot.entries
        .where(
          (e) => e.value.any(
            (c) =>
                !used.contains('${e.key}/${c.name}') &&
                (restrict == null || restrict(e.key, c)),
          ),
        )
        .toList();
    if (live.isEmpty) return false;
    final entry = live[rng.nextInt(live.length)];
    final candidates = <_HandCand>[
      for (final c in entry.value)
        if (!used.contains('${entry.key}/${c.name}') &&
            (restrict == null || restrict(entry.key, c)))
          c,
    ];
    var total = 0.0;
    for (final c in candidates) {
      total += c.weight;
    }
    var roll = rng.nextDouble() * total;
    var picked = candidates.last;
    for (final c in candidates) {
      roll -= c.weight;
      if (roll <= 0) {
        picked = c;
        break;
      }
    }
    used.add('${entry.key}/${picked.name}');
    final options = holdings(picked.name);
    final deal = options[rng.nextInt(options.length)];
    out.add(
      Prompt(
        node: entry.key,
        hand: picked.name,
        first: deal.$1,
        second: deal.$2,
        ticket: mode == Mode.rng || mode == Mode.frequency
            ? rng.nextInt(100)
            : 0,
        mode: mode,
        reason: _reason(
          bucket,
          picked.practice,
          boundaryFallback: !boundaryPool && mode == Mode.boundary,
        ),
      ),
    );
    return true;
  }

  bool isBoundaryHand(String spotId, _HandCand c) =>
      boundarySets[spotId]!.contains(c.name);

  switch (mode) {
    case Mode.diagnostic:
      // Spec §6A.A: 10 boundary, 5 mixed-frequency and 5 ordinary prompts for
      // 20, scaled to [count]; shortages fill from eligible general prompts.
      final boundaryCount = count ~/ 2;
      final frequencyCount = count ~/ 4;
      for (var i = 0; i < boundaryCount && out.length < count; i++) {
        draw('diagnostic-boundary', restrict: isBoundaryHand);
      }
      for (var i = 0; i < frequencyCount && out.length < count; i++) {
        draw('diagnostic-frequency', restrict: (_, c) => c.mixed);
      }
      while (out.length < count) {
        if (!draw('diagnostic-general')) break;
      }
    case Mode.daily:
      // Spec §5 Daily 25: 10 due reviews cannot be computed here (the
      // scheduler owns attempt history), so the weak/boundary share keeps its
      // 10/25 proportion and shortages fill from eligible general prompts.
      final boundaryCount = (count * 2 / 5).round();
      for (var i = 0; i < boundaryCount && out.length < count; i++) {
        draw('daily-boundary', restrict: isBoundaryHand);
      }
      while (out.length < count) {
        if (!draw('daily')) break;
      }
    default:
      while (out.length < count) {
        if (!draw(mode == Mode.boundary ? 'boundary' : _generalBucket)) break;
      }
  }
  return out;
}

const String _generalBucket = 'reach';

String _reason(String bucket, bool practice, {required bool boundaryFallback}) {
  if (boundaryFallback) return practice ? 'fallback-practice' : 'fallback';
  if (bucket == _generalBucket) return practice ? 'practice' : 'reach';
  return practice ? '$bucket-practice' : bucket;
}

bool _isMixed(Strategy s) {
  var positives = 0;
  for (final v in s.p) {
    if (v >= kFrequencyEpsilon) positives++;
  }
  return positives >= 2;
}

// ---- boundary and nearest hand (spec §5, §6A.B) -----------------------------

/// The boundary subset of [spot], defined from the reference before any
/// scoring (spec §5, §6A.E): ALL mixed hands — isolated ones included — plus
/// pure hands orthogonally adjacent to a different dominant action within
/// the same region (suited above, offsuit below the diagonal), and pairs
/// with consecutive diagonal neighbours.
Set<String> boundaries(Spot spot) {
  final out = <String>{};
  final index = <String, int>{
    for (final entry in handNames.indexed) entry.$2: entry.$1,
  };
  for (final entry in spot.hands.entries) {
    if (!entry.value.reachable) continue;
    if (_isMixed(entry.value) || _hasAdjacentContrast(spot, entry.key, index)) {
      out.add(entry.key);
    }
  }
  return out;
}

/// The dominant action of a strategy: the largest weight, lowest index on
/// ties.
int _dominant(Strategy s) {
  var best = 0;
  for (var i = 1; i < s.p.length; i++) {
    if (s.p[i] > s.p[best]) best = i;
  }
  return best;
}

bool _hasAdjacentContrast(Spot spot, String name, Map<String, int> index) {
  final dominant = _dominant(spot.hands[name]!);
  final i = index[name]!;
  final row = i ~/ 13, column = i % 13;
  final steps = row == column
      ? const [(-1, -1), (1, 1)]
      : const [(-1, 0), (1, 0), (0, -1), (0, 1)];
  for (final (dr, dc) in steps) {
    final r = row + dr, c = column + dc;
    if (r < 0 || c < 0 || r >= 13 || c >= 13) continue;
    if ((r - c).sign != (row - column).sign) continue;
    final other = spot.hands[handNames[r * 13 + c]];
    if (other != null && other.reachable && _dominant(other) != dominant) {
      return true;
    }
  }
  return false;
}

/// Spec §6A.B: a different supported action set or at least 20 percentage
/// points of change in one action.
bool _contrastEligible(Strategy a, Strategy b) {
  for (var i = 0; i < a.p.length; i++) {
    if ((a.p[i] >= kFrequencyEpsilon) != (b.p[i] >= kFrequencyEpsilon)) {
      return true;
    }
    if ((a.p[i] - b.p[i]).abs() >= kContrastChange - 1e-9) return true;
  }
  return false;
}

/// The nearest eligible class of [spot] for [hand] (spec §6A.B): suitedness
/// or pair class stays constant, changing just one rank is preferred before
/// any distance, then the minimal rank distance, then the largest frequency
/// change, then canonical hand order. Null when no hand qualifies or [hand]
/// is missing/unreachable.
String? neighbour(Spot spot, String hand) {
  final source = spot.hands[hand];
  if (source == null || !source.reachable) return null;
  final sourceClass = _classOf(hand);
  final index = <String, int>{
    for (final entry in handNames.indexed) entry.$2: entry.$1,
  };
  String? best;
  var bestOneRank = false;
  var bestDistance = 0;
  var bestChange = 0.0;
  var bestIndex = 0;
  for (final name in handNames) {
    if (name == hand) continue;
    final candidate = spot.hands[name];
    if (candidate == null || !candidate.reachable) continue;
    if (_classOf(name) != sourceClass) continue;
    if (!_contrastEligible(source, candidate)) continue;
    final oneRank = _changesOneRank(hand, name);
    final distance = _rankDistance(hand, name);
    final change = _maxChange(source, candidate);
    final nameIndex = index[name]!;
    if (best == null ||
        _better(
          oneRank,
          distance,
          change,
          nameIndex,
          bestOneRank,
          bestDistance,
          bestChange,
          bestIndex,
        )) {
      best = name;
      bestOneRank = oneRank;
      bestDistance = distance;
      bestChange = change;
      bestIndex = nameIndex;
    }
  }
  return best;
}

/// Candidate ordering (spec §6A.B): changing one rank first, then the
/// minimal rank distance, then the largest frequency change, then canonical
/// hand order.
bool _better(
  bool oneRank,
  int distance,
  double change,
  int index,
  bool bestOneRank,
  int bestDistance,
  double bestChange,
  int bestIndex,
) =>
    (oneRank && !bestOneRank) ||
    (oneRank == bestOneRank &&
        (distance < bestDistance ||
            (distance == bestDistance &&
                (change > bestChange ||
                    (change == bestChange && index < bestIndex)))));

/// True when exactly one rank of the class changes: for pairs the pair rank
/// moves by one step; for suited/offsuit hands one rank stays put.
bool _changesOneRank(String a, String b) {
  if (a.length == 2) {
    return (ranks.indexOf(a[0]) - ranks.indexOf(b[0])).abs() == 1;
  }
  return (a[0] == b[0]) != (a[1] == b[1]);
}

String _classOf(String name) => name.length == 2
    ? 'pair'
    : name[2] == 's'
    ? 'suited'
    : 'offsuit';

int _rankDistance(String a, String b) =>
    (ranks.indexOf(a[0]) - ranks.indexOf(b[0])).abs() +
    (ranks.indexOf(a[1]) - ranks.indexOf(b[1])).abs();

double _maxChange(Strategy a, Strategy b) {
  var change = 0.0;
  for (var i = 0; i < a.p.length; i++) {
    final d = (a.p[i] - b.p[i]).abs();
    if (d > change) change = d;
  }
  return change;
}

// ---- RNG tickets and frequency score (spec §6) ------------------------------

/// Allocate whole percentages by largest remainder so even three-way
/// strategies display a total of 100%, never 99% or 101%.
List<int> wholePercentages(List<double> p) {
  double total = 0;
  for (final v in p) {
    if (v < 0) {
      throw ArgumentError.value(v, 'p', 'probabilities must be non-negative');
    }
    total += v;
  }
  if ((total - 1).abs() > 1e-6) {
    throw ArgumentError.value(p, 'p', 'probabilities must sum to one');
  }
  final counts = <int>[];
  final remainders = <double>[];
  for (final v in p) {
    final quota = v * 100;
    counts.add(quota.floor());
    remainders.add(quota - quota.floorToDouble());
  }
  final remaining = 100 - counts.fold<int>(0, (int a, int b) => a + b);
  // Quantise remainders so floating noise cannot reorder mathematically
  // equal quotas: the tie order stays the fixed action index ascending.
  final keys = <int>[for (final r in remainders) (r * 1e9).round()];
  final order = List<int>.generate(p.length, (int i) => i)
    ..sort((int i, int j) {
      final byRemainder = keys[j].compareTo(keys[i]);
      return byRemainder != 0 ? byRemainder : i.compareTo(j);
    });
  for (var k = 0; k < remaining; k++) {
    counts[order[k]]++;
  }
  return counts;
}

/// 00–99 mapped to action indices by largest remainder with a fixed tie order
/// (the action index ascending). Deterministic; graded separately from
/// strategy knowledge in RNG mode.
List<int> tickets(List<double> p) {
  final counts = wholePercentages(p);
  return <int>[
    for (var i = 0; i < counts.length; i++)
      for (var k = 0; k < counts[i]; k++) i,
  ];
}

/// Spec §6 frequency score for complete probability vectors:
/// 100 × (1 − 0.5 × Σ|p − q|), clamped to 0..100. Example: 70/30 against
/// 100/0 scores 70. Length mismatch is an error, never a silent pad.
double splitScore(List<double> p, List<double> q) {
  if (p.length != q.length) {
    throw ArgumentError(
      'probability vectors must have equal length (${p.length} vs ${q.length})',
    );
  }
  double difference = 0;
  for (var i = 0; i < p.length; i++) {
    difference += (p[i] - q[i]).abs();
  }
  final score = 100 * (1 - 0.5 * difference);
  return score < 0 ? 0 : (score > 100 ? 100 : score);
}

// ---- typed grading (spec §6) -------------------------------------------------

/// Grades one attempt against the reference in [pack].
///
/// Spec §6 rules implemented:
/// - Missing reference rows and unreachable hands are unknown ([Grade.label]
///   'unknown', all metrics null), never a fold and never an error.
/// - A positive reference frequency means supported; supported actions are
///   never errors, and a rare supported action is never wrong for being rare.
/// - An unsupported action is an error only outside the EV tolerance or with
///   unavailable EV; inside tolerance it is a near tie, not an error.
/// - Missing EV is null, never zero ([Grade.loss] stays null).
/// - A supported action with a large EV gap is flagged as a contradiction and
///   excluded from adaptive scoring ([Grade.error] null) pending review.
/// - The RNG ticket is graded separately from strategy knowledge: in
///   [Mode.rng] a choice differing from the ticket's action is an execution
///   error ('rng') even when the action itself is supported, while the
///   correct ticket is never graded as unsupported or an error unless the
///   reference row is flagged as a contradiction.
/// - A split estimate scores via [splitScore]; below [kReviewScoreCut] it is
///   an error ('frequency').
/// - Nothing submitted is 'skipped', never an error.
Grade grade(Pack pack, Prompt prompt, {int? choice, List<double>? split}) {
  Spot? spot;
  for (final s in pack.nodes) {
    if (s.id == prompt.node) {
      spot = s;
      break;
    }
  }
  if (spot == null) return const Grade();
  final strategy = spot.hands[prompt.hand];
  if (strategy == null || !strategy.reachable) return const Grade();
  if (choice == null && split == null) return const Grade(label: 'skipped');

  final tolerance = pack.precisionBb ?? kEvToleranceBb;
  final p = strategy.p;
  if (choice != null && (choice < 0 || choice >= p.length)) {
    throw ArgumentError.value(choice, 'choice', 'no such action at the node');
  }

  bool? supported;
  bool? error;
  double? loss;
  var contradiction = false;
  var label = 'supported';
  if (choice != null) {
    supported = p[choice] >= kFrequencyEpsilon;
    final ev = strategy.evBb;
    if (ev != null) {
      var best = ev.first;
      for (final v in ev) {
        if (v > best) best = v;
      }
      loss = best - ev[choice];
    }
    if (supported) {
      if (loss != null && loss > tolerance) {
        // Spec §6: flag supported-vs-large-EV-gap contradictions for data
        // review; error stays null while pending review.
        contradiction = true;
        label = 'conflict';
      } else {
        error = false;
      }
    } else if (ev == null) {
      // Spec §6 review trigger: unsupported choice without EV.
      error = true;
      label = 'error';
    } else if (loss! <= tolerance) {
      // Near tie outside support: not an error.
      error = false;
      label = 'near-tie';
    } else {
      error = true;
      label = 'error';
    }
  }

  double? score;
  if (split != null) {
    score = splitScore(p, split);
    if (score < kReviewScoreCut) {
      error = true;
      label = 'frequency';
    } else if (choice == null) {
      error = false;
      label = 'frequency';
    }
  }

  if (prompt.mode == Mode.rng && choice != null) {
    final ticket = prompt.ticket;
    if (ticket < 0 || ticket >= 100) {
      throw ArgumentError.value(ticket, 'ticket', 'tickets run 00–99');
    }
    if (choice != tickets(p)[ticket]) {
      error = true;
      label = 'rng';
    } else if (!contradiction && error != true) {
      // Spec §6F: a 70/30 spot permits either decision — the correct ticket
      // is execution, never graded as unsupported or an error unless the
      // reference itself is flagged (contradiction stays pending review).
      error = false;
      label = 'supported';
    }
  }

  return Grade(
    supported: supported,
    error: error,
    contradiction: contradiction,
    loss: loss,
    score: score,
    tolerance: tolerance,
    label: label,
  );
}
