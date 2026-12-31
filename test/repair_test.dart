import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/repair.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  final pack = validatePack(syntheticPack());
  final prompts = selectPrompts(pack, seed: 2, mode: Mode.test, count: 5);
  final p = prompts.first;
  final spot = pack.nodes.firstWhere((s) => s.id == p.node);
  Run run({bool finished = true, Mode mode = Mode.test}) => Run(
    id: 7,
    profile: pack.key,
    seed: 2,
    started: DateTime(2026),
    mode: mode,
    prompts: prompts,
    answers: [
      Attempt(choice: spot.hands[p.hand]!.p.indexOf(0)),
      for (int i = 1; i < 5; i++) const Attempt(status: 'skipped'),
    ],
    index: 5,
    finished: finished,
  );
  test(
    'optional repair is related, spaced, reproducible and never changes a test',
    () {
      final original = run();
      final round = repairRound(pack, original, []);
      expect(round.length, inInclusiveRange(5, 7));
      expect(round.first.node, p.node);
      expect(round.first.hand, isNot(p.hand));
      expect(round.last.key, p.key);
      expect(round.map((p) => p.key).toSet().length, round.length);
      expect(jsonEncode(round), jsonEncode(repairRound(pack, original, [])));
      expect(original.prompts, hasLength(5));
      expect(repairRound(pack, run(finished: false), []), isEmpty);
      expect(repairRound(pack, run(mode: Mode.repair), []), isEmpty);
    },
  );
}
