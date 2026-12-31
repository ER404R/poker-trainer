/// V1 §9 equity engine: heads-up hand versus hand and hand versus weighted
/// class range. Pure Dart — no Flutter, no external dependencies; the only
/// project import is the shared card-class vocabulary in
/// ../packs/classes.dart.
///
/// Contracts honoured (spec §9):
/// - Cards are two-character symbols (rank in 'AKQJT98765432', suit in
///   '♠♥♦♣'); hero, board and villain must be legal and pairwise distinct.
/// - Exactly one villain model: either two explicit cards or weights keyed
///   by hand class. A weight is the frequency of EACH combo of its class:
///   weights {'AA': 1, 'AKs': 1} makes every one of the six AA holdings and
///   every one of the four AKs holdings equally likely before blockers.
///   Weighted combos come from `holdings(class, blocked:)`, so hero and board
///   cards remove blocked combos; the survivors are renormalised to sum to
///   one.
/// - Evaluation is five- and seven-card only (wheel A-2-3-4-5 included,
///   kickers decided, ties count half). A board shorter than five is
///   completed before every comparison.
/// - Small spaces are enumerated exactly: an explicit villain (one legal
///   combination) whenever its board-completion space is at most
///   [kExactSpaceLimit], and every weighted range whose space — combinations
///   times the board completions — is at most [kExactSpaceLimit], which
///   includes all weighted full boards. Larger spaces run a seeded Monte
///   Carlo of [trials] draws and report the 95% half-width uncertainty
///   1.96·√(p(1−p)/n); exact results carry uncertainty exactly 0.
/// - [EquityResult.combinations] is always the count of legal opponent
///   combinations (one for an explicit villain); [EquityResult.trials] is
///   the number of outcomes actually evaluated.
/// - The calculation runs in an isolate; any failure inside it is sent back
///   over the port so the future always completes. [EquityJob.cancel] kills
///   the isolate, closes its port and completes [EquityJob.result] with an
///   error. Validation errors are [ArgumentError] and never reach the
///   isolate.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:math';

import '../packs/classes.dart';

/// 95% normal-approximation half-width factor.
const double _kZ95 = 1.96;

/// Spaces up to this size are enumerated exactly: an explicit villain's board
/// completions, and weighted ranges measured as combinations times board
/// completions. Larger spaces fall back to the seeded Monte Carlo.
const int kExactSpaceLimit = 20000;

/// One finished equity calculation. [equity] is the hero's fraction (ties
/// count half); [uncertainty] is the 95% half-width of the estimate and
/// exactly zero for [exact] results; [trials] counts the outcomes actually
/// evaluated (enumerated cases when exact, Monte Carlo draws otherwise);
/// [combinations] is the number of legal opponent combinations — always one
/// for an explicit villain, the number of surviving weighted holdings
/// otherwise.
class EquityResult {
  const EquityResult({
    required this.equity,
    required this.uncertainty,
    required this.trials,
    required this.exact,
    required this.combinations,
  });

  final double equity, uncertainty;
  final int trials, combinations;
  final bool exact;
}

/// A running equity job: [result] completes with the [EquityResult] (or an
/// error — including [StateError] when [cancel] wins the race), [cancel]
/// kills the isolate and cleans up.
class EquityJob {
  EquityJob._({required this._port, required this._completer});

  Isolate? _isolate;
  final ReceivePort _port;
  final Completer<EquityResult> _completer;
  bool _cancelled = false;

  Future<EquityResult> get result => _completer.future;

  /// Cancels the calculation: the isolate is killed immediately, the port
  /// is closed and [result] completes with a [StateError]. A no-op once the
  /// result has arrived.
  void cancel() {
    if (_completer.isCompleted) return;
    _cancelled = true;
    _isolate?.kill(priority: Isolate.immediate);
    _port.close();
    _completer.completeError(StateError('Equity calculation cancelled'));
  }
}

/// Starts an equity calculation for [hero] (two cards) on [board] (zero to
/// five cards) against either [villain] (two cards, exact while the board
/// completion space stays small) or [weights] (hand-class frequencies,
/// seeded Monte Carlo of [trials] draws). [seed] makes the Monte Carlo
/// reproducible. Validation is synchronous; the computation runs in an
/// isolate.
EquityJob calculateEquity({
  required List<String> hero,
  required List<String> board,
  List<String>? villain,
  Map<String, double>? weights,
  int seed = 1,
  int trials = 20000,
}) {
  _checkCards(hero, 'hero', exactly: 2);
  _checkCards(board, 'board', max: 5);
  if (villain != null) _checkCards(villain, 'villain', exactly: 2);
  if ((villain == null) == (weights == null)) {
    throw ArgumentError(
      'provide exactly one of villain (two cards) or weights',
    );
  }
  final seen = <String>{...hero, ...board, ...?villain};
  if (seen.length != hero.length + board.length + (villain?.length ?? 0)) {
    throw ArgumentError(
      'cards must be distinct across hero, board and villain',
    );
  }
  if (trials <= 0) {
    throw ArgumentError.value(trials, 'trials', 'must be positive');
  }

  final combos = <List<String>>[];
  final probs = <double>[];
  if (weights != null) {
    final blocked = seen.toSet();
    double total = 0;
    final shares = <double>[];
    for (final entry in weights.entries) {
      if (!handNames.contains(entry.key)) {
        throw ArgumentError.value(entry.key, 'weights', 'unknown hand class');
      }
      final weight = entry.value;
      if (!weight.isFinite || weight < 0) {
        throw ArgumentError.value(
          weight,
          'weights',
          'weights must be finite and non-negative',
        );
      }
      if (weight == 0) continue;
      // The weight is the frequency of EACH combo of the class: every legal
      // holding carries the full weight, never a share of it.
      final holding = holdings(entry.key, blocked: blocked);
      total += weight * holding.length;
      for (final h in holding) {
        combos.add(<String>[h.$1, h.$2]);
        shares.add(weight);
      }
    }
    if (combos.isEmpty || total <= 0 || !total.isFinite) {
      throw ArgumentError(
        'the weighted space is empty or the weights are out of range',
      );
    }
    // Blocked holdings are already gone; renormalise the survivors to one.
    // Store each combo's own probability (not cumulative); the isolate
    // rebuilds a cumulative array for Monte Carlo sampling.
    for (final share in shares) {
      probs.add(share / total);
    }
  }

  final completer = Completer<EquityResult>();
  final port = ReceivePort();
  final job = EquityJob._(port: port, completer: completer);
  Isolate.spawn(_equityMain, <dynamic>[
    port.sendPort,
    hero,
    board,
    villain,
    combos,
    probs,
    seed,
    trials,
  ]).then(
    (isolate) {
      job._isolate = isolate;
      // A cancel that arrived before the spawn landed still kills it.
      if (job._cancelled) isolate.kill(priority: Isolate.immediate);
    },
    onError: (Object error) {
      port.close();
      if (!completer.isCompleted) completer.completeError(error);
    },
  );
  port.listen((dynamic message) {
    port.close();
    if (completer.isCompleted) return;
    if (message is EquityResult) {
      completer.complete(message);
    } else {
      completer.completeError(
        message is Exception ? message : StateError('$message'),
      );
    }
  });
  return job;
}

// ---- isolate entry point ----------------------------------------------------

/// Runs in the calculation isolate. Any failure is sent back over the port
/// so the parent's future always completes instead of hanging.
void _equityMain(List<dynamic> args) {
  final send = args[0] as SendPort;
  try {
    _runEquity(send, args);
  } catch (error) {
    send.send('equity calculation failed: $error');
  }
}

/// Every comparison is five or seven cards: a short board is completed
/// first. An explicit villain (one legal combination) enumerates the
/// completion space exactly while it stays small and runs the seeded Monte
/// Carlo otherwise. A weighted range enumerates every (combo, completion)
/// pair exactly while combinations times the completions stay small — which
/// includes all weighted full boards — and runs the seeded Monte Carlo
/// otherwise.
void _runEquity(SendPort send, List<dynamic> args) {
  final hero = (args[1] as List).cast<String>();
  final board = (args[2] as List).cast<String>();
  final villain = args[3] as List<String>?;
  final combos = (args[4] as List).cast<List<String>>();
  final probs = (args[5] as List).cast<double>();
  final seed = args[6] as int;
  final trials = args[7] as int;
  final rng = Random(seed);
  final need = 5 - board.length;

  var wins = 0; // hero wins
  var ties = 0;
  if (villain != null) {
    if (need == 0) {
      // One deterministic case against the exact hand.
      final v = _evaluate(<String>[...villain, ...board]);
      final h = _evaluate(<String>[...hero, ...board]);
      if (h > v) {
        wins = 1;
      } else if (h == v) {
        ties = 1;
      }
      Isolate.exit(
        send,
        EquityResult(
          equity: (wins + 0.5 * ties).toDouble(),
          uncertainty: 0,
          trials: 1,
          exact: true,
          combinations: 1,
        ),
      );
    }
    final deck = _deckExcluding(<String>{...hero, ...villain, ...board});
    final space = _binomial(deck.length, need);
    if (space <= kExactSpaceLimit) {
      // Exact enumeration of every board completion.
      for (final completion in _combosOf(deck, need)) {
        final full = <String>[...board, ...completion];
        final h = _evaluate(<String>[...hero, ...full]);
        final v = _evaluate(<String>[...villain, ...full]);
        if (h > v) {
          wins++;
        } else if (h == v) {
          ties++;
        }
      }
      Isolate.exit(
        send,
        EquityResult(
          equity: (wins + 0.5 * ties) / space,
          uncertainty: 0,
          trials: space,
          exact: true,
          combinations: 1, // one legal villain hand.
        ),
      );
    }
    // Large completion space: seeded Monte Carlo over completions.
    for (var t = 0; t < trials; t++) {
      final completion = _draw(rng, deck, need);
      final full = <String>[...board, ...completion];
      final h = _evaluate(<String>[...hero, ...full]);
      final v = _evaluate(<String>[...villain, ...full]);
      if (h > v) {
        wins++;
      } else if (h == v) {
        ties++;
      }
    }
    _emitSampled(send, wins, ties, trials, 1);
  }

  // Weighted space: combinations × board completions decides exact vs
  // Monte Carlo; a short board is completed per case.
  // Both hero and the sampled opponent have two cards removed.
  final space = combos.length * _binomial(48 - board.length, need);
  if (space <= kExactSpaceLimit) {
    // Exact: every (combo, completion) pair weighted by its probability.
    var equity = 0.0;
    var evaluated = 0;
    for (var i = 0; i < combos.length; i++) {
      final combo = combos[i];
      final completions = _combosOf(
        _deckExcluding(<String>{...hero, ...board, ...combo}),
        need,
      );
      final pairProb = probs[i] / completions.length;
      for (final completion in completions) {
        final h = _evaluate(<String>[...hero, ...board, ...completion]);
        final v = _evaluate(<String>[...combo, ...board, ...completion]);
        equity += pairProb * (h > v ? 1 : (h == v ? 0.5 : 0));
        evaluated++;
      }
    }
    Isolate.exit(
      send,
      EquityResult(
        equity: equity,
        uncertainty: 0,
        trials: evaluated,
        exact: true,
        combinations: combos.length,
      ),
    );
  }
  // Seeded Monte Carlo: sample one combo per draw, then complete the board.
  final cum = <double>[];
  double running = 0;
  for (final p in probs) {
    running += p;
    cum.add(running);
  }
  final total = cum[cum.length - 1];
  for (var t = 0; t < trials; t++) {
    final combo = combos[_sample(cum, rng.nextDouble() * total)];
    final hCards = <String>[...hero, ...board];
    final vCards = <String>[...combo, ...board];
    if (need > 0) {
      final completion = _draw(
        rng,
        _deckExcluding(<String>{...hero, ...board, ...combo}),
        need,
      );
      hCards.addAll(completion);
      vCards.addAll(completion);
    }
    final h = _evaluate(hCards);
    final v = _evaluate(vCards);
    if (h > v) {
      wins++;
    } else if (h == v) {
      ties++;
    }
  }
  _emitSampled(send, wins, ties, trials, combos.length);
}

void _emitSampled(
  SendPort send,
  int wins,
  int ties,
  int trials,
  int combinations,
) {
  final p = (wins + 0.5 * ties) / trials;
  Isolate.exit(
    send,
    EquityResult(
      equity: p,
      uncertainty: _kZ95 * sqrt(p * (1 - p) / trials),
      trials: trials,
      exact: false,
      combinations: combinations,
    ),
  );
}

/// All 52 cards minus [used].
List<String> _deckExcluding(Set<String> used) => <String>[
  for (final r in ranks.split(''))
    for (final s in suits.split(''))
      if (!used.contains(r + s)) r + s,
];

/// C(n, k).
int _binomial(int n, int k) {
  if (k < 0 || k > n) return 0;
  var result = 1;
  for (var i = 0; i < k; i++) {
    result = result * (n - i) ~/ (i + 1);
  }
  return result;
}

/// Every k-element combination of [items] in index order.
List<List<String>> _combosOf(List<String> items, int k) {
  final out = <List<String>>[];
  void walk(int start, List<String> acc) {
    if (acc.length == k) {
      out.add(List<String>.of(acc));
      return;
    }
    for (var i = start; i <= items.length - (k - acc.length); i++) {
      acc.add(items[i]);
      walk(i + 1, acc);
      acc.removeLast();
    }
  }

  walk(0, <String>[]);
  return out;
}

/// [k] distinct cards drawn uniformly without replacement from [pool].
List<String> _draw(Random rng, List<String> pool, int k) {
  final out = <String>[];
  final rest = List<String>.of(pool);
  for (var i = 0; i < k; i++) {
    final j = i + rng.nextInt(rest.length - i);
    final tmp = rest[i];
    rest[i] = rest[j];
    rest[j] = tmp;
    out.add(rest[i]);
  }
  return out;
}

/// First cumulative weight at or above [x] (cum is ascending and sums to one).
int _sample(List<double> cum, double x) {
  var lo = 0;
  var hi = cum.length - 1;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2;
    if (cum[mid] < x) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

// ---- card and hand evaluation ------------------------------------------------

/// Numeric rank: Ace high (14) down to 2. The ranks string runs A..2, so the
/// value is 14 minus the index.
int _rank(String card) => 14 - ranks.indexOf(card[0]);

bool _isCard(String card) =>
    card.length == 2 && ranks.contains(card[0]) && suits.contains(card[1]);

void _checkCards(List<String> cards, String name, {int? exactly, int? max}) {
  if (exactly != null && cards.length != exactly) {
    throw ArgumentError.value(cards.length, name, 'expected $exactly cards');
  }
  if (max != null && cards.length > max) {
    throw ArgumentError.value(cards.length, name, 'at most $max cards');
  }
  for (final card in cards) {
    if (!_isCard(card)) {
      throw ArgumentError.value(card, name, 'illegal card symbol');
    }
  }
}

/// Best score from five to seven cards: every five-card subset is scored and
/// the best wins. Higher is better; equal scores tie.
int _evaluate(List<String> cards) {
  if (cards.length == 5) return _score5(cards);
  var best = -1;
  final n = cards.length;
  for (var mask = 0; mask < (1 << n); mask++) {
    if (_popcount(mask) != 5) continue;
    final subset = <String>[];
    for (var i = 0; i < n; i++) {
      if ((mask >> i) & 1 == 1) subset.add(cards[i]);
    }
    final s = _score5(subset);
    if (s > best) best = s;
  }
  return best;
}

int _popcount(int mask) {
  var c = 0;
  while (mask != 0) {
    mask &= mask - 1;
    c++;
  }
  return c;
}

int _encode(int category, List<int> tiebreak) {
  var score = category;
  for (var i = 0; i < 5; i++) {
    score = score * 15 + (i < tiebreak.length ? tiebreak[i] : 0);
  }
  return score;
}

/// Five-card category score: 8 straight flush (wheel included) down to
/// 0 high card, kickers breaking ties within a category.
int _score5(List<String> cards) {
  final counts = <int, int>{};
  final suitCounts = <String, int>{};
  for (final card in cards) {
    final r = _rank(card);
    counts[r] = (counts[r] ?? 0) + 1;
    suitCounts[card[1]] = (suitCounts[card[1]] ?? 0) + 1;
  }
  final present = counts.keys.toSet();
  final flush = suitCounts.values.any((v) => v == 5);
  int? straightHigh;
  for (var high = 14; high >= 6; high--) {
    if (present.containsAll(<int>[
      high,
      high - 1,
      high - 2,
      high - 3,
      high - 4,
    ])) {
      straightHigh = high;
      break;
    }
  }
  // Wheel: A-2-3-4-5 is a five-high straight.
  if (straightHigh == null && present.containsAll(<int>{14, 5, 4, 3, 2})) {
    straightHigh = 5;
  }

  final byCount = counts.entries.toList()
    ..sort(
      (a, b) => a.value != b.value
          ? b.value.compareTo(a.value)
          : b.key.compareTo(a.key),
    );
  List<int> kickers(int atLeast) {
    final used = <int>{
      for (final e in byCount)
        if (e.value >= atLeast) e.key,
    };
    return (counts.keys.where((r) => !used.contains(r)).toList()
      ..sort((a, b) => b.compareTo(a)));
  }

  final quad = byCount.first;
  if (flush && straightHigh != null) return _encode(8, <int>[straightHigh]);
  if (quad.value == 4) {
    return _encode(7, <int>[quad.key, ...kickers(4).take(1)]);
  }
  if (quad.value == 3 && byCount[1].value == 2) {
    return _encode(6, <int>[quad.key, byCount[1].key]);
  }
  if (flush) {
    final fs = suitCounts.entries.firstWhere((e) => e.value == 5).key;
    final inFlush = <int>{
      for (final c in cards)
        if (c[1] == fs) _rank(c),
    }.toList()..sort((a, b) => b.compareTo(a));
    return _encode(5, inFlush);
  }
  if (straightHigh != null) return _encode(4, <int>[straightHigh]);
  if (quad.value == 3) {
    return _encode(3, <int>[quad.key, ...kickers(3).take(2)]);
  }
  if (quad.value == 2 && byCount[1].value == 2) {
    return _encode(2, <int>[quad.key, byCount[1].key, ...kickers(2).take(1)]);
  }
  if (quad.value == 2) {
    return _encode(1, <int>[quad.key, ...kickers(2).take(3)]);
  }
  final high = counts.keys.toList()..sort((a, b) => b.compareTo(a));
  return _encode(0, high.take(5).toList());
}
