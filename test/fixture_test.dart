import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/model.dart';
import 'package:poker_trainer/packs/betting.dart';
import 'package:poker_trainer/packs/labels.dart';
import 'package:poker_trainer/packs/pack.dart';

void main() {
  test('fixed point labels preserve exact sizes including full stacks', () {
    expect(bb(500), '0.5 BB');
    expect(bb(10125), '10.125 BB');
    expect(actionLabel(('raise', 100000)), 'Raise to 100 BB');
    expect(percentage(0), '0%');
    expect(percentage(1), '100%');
    expect(percentage(0.7), '70%');
    // Epsilon noise displays as '<0.01%' and counts as zero for grading;
    // the threshold itself displays as '0.01%' and stays in range.
    expect(percentage(1e-8), '<0.01%');
    expect(percentage(kFrequencyEpsilon), '0.01%');
    expect(mixPercentage(1e-8), '0%');
    expect(mixPercentage(kFrequencyEpsilon), '<1%');
    expect(mixPercentage(.0005), '<1%');
    expect(mixPercentage(.9995), '>99%');
    expect(mixPercentage(.99999999), '100%');
  });
  test('no seat, depth or opening substitution on import', () {
    final raw = jsonDecode(syntheticPack()) as Map<String, dynamic>;
    final node = raw['nodes'].first as Map<String, dynamic>;
    raw['nodes'] = [node];
    for (final n in [4, 5, 6, 7, 8, 9]) {
      raw['seats'] = seatsFor(n);
      node['actor'] = seatsFor(n).first;
      for (final depth in [100000, 200000]) {
        raw['stackMbb'] = depth;
        final pack = validatePack(jsonEncode(raw));
        expect(pack.seats.length, n);
        expect(pack.stackMbb, depth);
      }
    }
    for (final target in [2500, 4000]) {
      raw['openToMbb'] = target;
      expect(() => validatePack(jsonEncode(raw)), throwsFormatException);
    }
    raw['openToMbb'] = 3000;
    raw['blindsMbb'] = [1000, 2000];
    expect(() => validatePack(jsonEncode(raw)), throwsFormatException);
  });
  for (final depth in [100, 200]) {
    test('synthetic $depth BB tree is valid, complete and isolated', () {
      final pack = validatePack(syntheticPack(depth: depth));
      expect(pack.demo, isTrue);
      expect(pack.verificationGaps, isNotEmpty);
      expect(pack.stackMbb, depth * 1000);
      expect(pack.nodes, hasLength(17));
      expect(
        pack.nodes.map((s) => s.state.scenario).toSet(),
        scenarios.toSet(),
      );
      expect(
        pack.nodes.where((s) => s.state.scenario == 'RFI').map((s) => s.actor),
        ['UTG', 'HJ', 'CO', 'BTN', 'SB'],
      );
      for (final spot in pack.nodes) {
        expect(spot.hands, hasLength(169));
        expect(spot.state.pending.first, spot.actor);
      }
      final co = pack.nodes.singleWhere((s) => s.id == 'co-rfi');
      final vsThree = pack.nodes.singleWhere((s) => s.id == 'vs-three');
      expect(aggregateOpen(vsThree), isNull);
      expect(choiceLabel(vsThree, 1, pack.stackMbb), 'Call to 9 BB');
      expect(choiceLabel(vsThree, 3, pack.stackMbb), 'All-in $depth BB');
      if (depth == 100) {
        expect(
          aggregateOpen(co),
          closeTo(
            hands.fold<double>(0, (a, hand) => a + hand.raise * hand.combos) /
                1326,
            1e-8,
          ),
        );
        for (final hand in hands) {
          expect(co.hands[hand.name]!.p, [hand.fold, hand.raise]);
        }
      }
    });
  }
}
