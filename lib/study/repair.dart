import 'dart:math';

import '../packs/classes.dart';
import '../packs/pack.dart';
import 'engine.dart';
import 'types.dart';

/// Never alter the original prompt list. A repair is a separate, optional
/// session with one related question, 3–5 intervening questions and a retry.
List<Prompt> repairRound(Pack pack, Run run, List<Run> history) {
  if (!run.finished || run.mode == Mode.repair || run.profile != pack.key) {
    return [];
  }
  final rng = Random(run.seed);
  final seen = <String>{
    for (final r in [...history, run])
      if (r.profile == pack.key)
        for (final p in r.prompts.take(r.answers.length)) p.key,
  };
  Prompt deal(Spot spot, String hand, Mode mode, String reason) {
    final options = holdings(hand);
    final cards = options[rng.nextInt(options.length)];
    return Prompt(
      node: spot.id,
      hand: hand,
      first: cards.$1,
      second: cards.$2,
      ticket: rng.nextInt(100),
      mode: mode,
      reason: reason,
    );
  }

  for (final (i, answer) in run.answers.indexed) {
    if (answer.assisted || answer.status != 'answered') continue;
    final p = run.prompts[i];
    final result = grade(pack, p, choice: answer.choice, split: answer.split);
    if (result.error != true || result.contradiction) continue;
    final spot = pack.nodes.firstWhere((s) => s.id == p.node);
    final near = neighbour(spot, p.hand);
    final candidate =
        [
              ?near,
              ...spot.hands.keys.where(
                (h) => handFamily(h) == handFamily(p.hand),
              ),
            ]
            .where(
              (h) =>
                  spot.hands[h]!.reachable && !seen.contains('${spot.id}/$h'),
            )
            .firstOrNull;
    if (candidate == null) continue;
    final related = deal(spot, candidate, Mode.drill, 'related');
    final exclude = {
      ...seen,
      related.key,
      for (final node in pack.nodes)
        for (final h in node.hands.keys)
          if (h == p.hand ||
              h == candidate ||
              (node.id == spot.id && handFamily(h) == handFamily(p.hand)))
            '${node.id}/$h',
    };
    final between = selectPrompts(
      pack,
      seed: run.seed,
      mode: Mode.drill,
      count: 3 + rng.nextInt(3),
      exclude: exclude,
    );
    if (between.length < 3) continue;
    final mode = const {Mode.frequency, Mode.rng}.contains(p.mode)
        ? p.mode
        : Mode.drill;
    return [related, ...between, deal(spot, p.hand, mode, 'spaced retry')];
  }
  return [];
}
