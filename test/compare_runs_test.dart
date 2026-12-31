import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/labels.dart';
import 'package:poker_trainer/packs/pack.dart';

import '../tool/gtopen/compare.dart';

void main() {
  Map<String, dynamic> sample() {
    final doc = jsonDecode(syntheticPack()) as Map<String, dynamic>;
    doc['nodes'] = [
      (doc['nodes'] as List).singleWhere((s) => s['id'] == 'co-rfi'),
    ];
    doc['source']['settings'] = {
      'iterations': 100,
      'config': {'limp': false},
      'modelGapsBb': List.filled(6, .05),
    };
    return doc;
  }

  test('comparison weighs changes by shared reach and combinations', () {
    final doc = sample();
    final before = validatePack(jsonEncode(doc));
    doc['source']['settings']['iterations'] = 500;
    final hand = doc['nodes'][0]['hands']['K7s'];
    hand['reach'] = .5;
    hand['p'] = [0.2, 0.8];
    final report = compareRuns(before, validatePack(jsonEncode(doc)));
    expect(report, contains('100 → 500 iterations'));
    // Four K7s combos × 50% reach × 50% change, over 1324 weighted combos.
    expect(report, contains('moved ${percentage(1 / 1324)}, peak 50% (K7s)'));
    expect(report, contains('169 shared positive-reach rows'));
    expect(report, contains('Stability is not verification'));
  });

  test(
    'refuses to attribute different rules or action sets to iteration count',
    () {
      final before = validatePack(jsonEncode(sample()));
      for (final doc in [
        sample()..['source']['settings']['config']['limp'] = true,
        sample()..['rake']['percent'] = 1,
        sample()..['nodes'][0]['id'] = 'another',
      ]) {
        final after = validatePack(jsonEncode(doc));
        expect(() => compareRuns(before, after), throwsFormatException);
      }
    },
  );
}
