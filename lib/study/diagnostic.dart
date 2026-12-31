import 'dart:math';

import '../packs/classes.dart';
import '../packs/pack.dart';
import 'engine.dart';
import 'types.dart';

typedef _Candidate = ({Spot spot, String hand, bool boundary, bool mixed});

/// A frozen prompt's node, bucket and mode are the checkpoint blueprint.
/// A checkpoint never substitutes a different node, revision or bucket.
List<Prompt> diagnostic(
  Pack pack,
  int seed,
  List<Run> history, {
  Run? baseline,
}) {
  final rng = Random(seed);
  final seen = <String, int>{};
  final repaired = <String>{};
  for (final r in history.where((r) => r.finished && r.profile == pack.key)) {
    for (final (i, a) in r.answers.indexed) {
      final key = r.prompts[i].key;
      seen[key] = max(seen[key] ?? 0, a.utcMs);
      if (r.mode == Mode.repair) repaired.add(key);
    }
  }
  final pool = <_Candidate>[];
  for (final spot in pack.nodes) {
    final edge = boundaries(spot);
    for (final h in spot.hands.entries.where((e) => e.value.reachable)) {
      pool.add((
        spot: spot,
        hand: h.key,
        boundary: edge.contains(h.key),
        mixed: h.value.p.where((p) => p > 0).length > 1,
      ));
    }
  }
  pool.shuffle(rng);
  final chosen = <Prompt>[];
  final positions = <String, int>{}, scenarios = <String, int>{};
  String key(_Candidate c) => '${c.spot.id}/${c.hand}';
  (int, int, int, int, int) rank(_Candidate c) {
    final scenario = c.spot.state.scenario;
    return (
      const {'RFI', 'Facing open'}.contains(scenario) ? 0 : 1,
      scenarios[scenario] ?? 0,
      positions[c.spot.actor] ?? 0,
      repaired.contains(key(c)) ? 1 : 0,
      seen[key(c)] ?? -1,
    );
  }

  bool better(_Candidate a, _Candidate b) {
    final x = rank(a), y = rank(b);
    if (x.$1 != y.$1) return x.$1 < y.$1;
    if (x.$2 != y.$2) return x.$2 < y.$2;
    if (x.$3 != y.$3) return x.$3 < y.$3;
    if (x.$4 != y.$4) return x.$4 < y.$4;
    return x.$5 < y.$5;
  }

  void take(String bucket, {String? node}) {
    final eligible = pool.where(
      (c) =>
          (node == null || c.spot.id == node) &&
          switch (bucket) {
            'frequency' => c.mixed,
            'boundary' => c.boundary,
            _ => true,
          },
    );
    if (eligible.isEmpty) return;
    final c = eligible.reduce((best, c) => better(c, best) ? c : best);
    pool.remove(c);
    positions.update(c.spot.actor, (n) => n + 1, ifAbsent: () => 1);
    scenarios.update(c.spot.state.scenario, (n) => n + 1, ifAbsent: () => 1);
    final cards = holdings(c.hand);
    final deal = cards[rng.nextInt(cards.length)];
    chosen.add(
      Prompt(
        node: c.spot.id,
        hand: c.hand,
        first: deal.$1,
        second: deal.$2,
        ticket: 0,
        mode: bucket == 'frequency' ? Mode.frequency : Mode.drill,
        reason: bucket,
      ),
    );
  }

  if (baseline == null) {
    // Reserve scarce mixed rows first: they also qualify as boundary rows.
    for (var i = 0; i < 5; i++) {
      take('frequency');
    }
    for (var i = 0; i < 10; i++) {
      take('boundary');
    }
    while (chosen.length < 20 && pool.isNotEmpty) {
      take('ordinary');
    }
  } else {
    if (baseline.profile != pack.key ||
        !baseline.finished ||
        baseline.answers.length != baseline.prompts.length) {
      throw StateError('Coverage changed: start a new baseline');
    }
    for (final bucket in ['frequency', 'boundary', 'ordinary']) {
      for (final p in baseline.prompts.where((p) => p.reason == bucket)) {
        take(bucket, node: p.node);
      }
    }
    if (chosen.length != baseline.prompts.length) {
      throw StateError('Blueprint not covered: start a new baseline');
    }
  }
  return chosen..shuffle(rng);
}

/// Raw counts rather than a leak label. Skip ungraded or assisted answers.
Map<String, ({int errors, int count})> evidence(
  Pack pack,
  Run run, {
  bool openings = false,
  bool family = false,
}) {
  final result = <String, ({int errors, int count})>{};
  for (final (i, answer) in run.answers.indexed) {
    if (answer.assisted || answer.status != 'answered') continue;
    final p = run.prompts[i];
    final spot = pack.nodes.firstWhere((s) => s.id == p.node);
    if (openings && spot.state.scenario != 'RFI') continue;
    final error = grade(
      pack,
      p,
      choice: answer.choice,
      split: answer.split,
    ).error;
    if (error == null) continue;
    final key = openings
        ? p.node
        : family
        ? '${handFamily(p.hand)} · ${p.reason}'
        : '${spot.state.scenario} · ${spot.actor} · ${p.reason}';
    final old = result[key] ?? (errors: 0, count: 0);
    result[key] = (errors: old.errors + (error ? 1 : 0), count: old.count + 1);
  }
  return result;
}

Spot? weakestOpening(Pack pack, Run run) {
  final groups = evidence(pack, run, openings: true);
  if (groups.isEmpty) return null;
  double rate(String node) =>
      (groups[node]!.errors + 1) / (groups[node]!.count + 2);
  final id = groups.keys.reduce((a, b) => rate(a) >= rate(b) ? a : b);
  return pack.nodes.firstWhere((s) => s.id == id);
}
