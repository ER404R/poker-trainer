import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/diagnostic.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  final pack = validatePack(syntheticPack());
  final prompts = diagnostic(pack, 13, []);
  final baseline = Run(
    id: 1,
    profile: pack.key,
    seed: 13,
    started: DateTime(2026),
    mode: Mode.diagnostic,
    prompts: prompts,
    answers: [
      for (final p in prompts)
        p.mode == Mode.frequency
            ? Attempt(
                split: pack.nodes
                    .singleWhere((s) => s.id == p.node)
                    .hands[p.hand]!
                    .p,
                utcMs: 1,
              )
            : const Attempt(choice: 0, utcMs: 1),
    ],
    index: prompts.length,
    finished: true,
  );
  test('diagnostic balanced, deterministic and without replacement', () {
    expect(prompts.map((p) => p.key).toSet(), hasLength(20));
    expect(prompts.where((p) => p.reason == 'boundary'), hasLength(10));
    expect(prompts.where((p) => p.mode == Mode.frequency), hasLength(5));
    expect(prompts.where((p) => p.reason == 'ordinary'), hasLength(5));
    expect(
      prompts.map((p) => p.node).toSet(),
      containsAll(['bb-sb', 'co-rfi']),
    );
    expect(jsonEncode(prompts), jsonEncode(diagnostic(pack, 13, [])));
    expect(weakestOpening(pack, baseline)?.state.scenario, 'RFI');
    expect(
      evidence(pack, baseline).values.fold<int>(0, (n, g) => n + g.count),
      20,
    );
  });
  test(
    'checkpoint preserves bucket mix and avoids previously tested hands',
    () {
      final cp = diagnostic(pack, 13, [baseline], baseline: baseline);
      String bucket(Prompt p) => '${p.node}:${p.reason}:${p.mode}';
      expect(cp.map(bucket), unorderedEquals(prompts.map(bucket)));
      expect(
        cp
            .map((p) => p.key)
            .toSet()
            .intersection(prompts.map((p) => p.key).toSet()),
        isEmpty,
      );
      expect(
        () => diagnostic(
          validatePack(syntheticPack(depth: 200)),
          13,
          [],
          baseline: baseline,
        ),
        throwsStateError,
      );
    },
  );
  test('insufficient data never leads to silent repetition', () {
    final data = jsonDecode(syntheticPack()) as Json;
    final first = data['nodes'].first as Json;
    data['nodes'] = [first];
    (first['hands'] as Json).removeWhere(
      (k, v) => !{'55', 'AA', 'AQo'}.contains(k),
    );
    expect(diagnostic(validatePack(jsonEncode(data)), 0, []), hasLength(3));
  });
}
