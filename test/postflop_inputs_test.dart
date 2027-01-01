import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/playable.dart';

import '../tool/postflop/assemble.dart' as generator;

void main() {
  test('50 distinct flops even after canonical suit relabelling', () {
    final canonical = <String>{};
    for (final board in generator.boards) {
      final cards = RegExp('[2-9TJQKA][cdhs]')
          .allMatches(board)
          .map((match) => match.group(0)!)
          .toSet();
      expect(cards.length, 3);
      expect(cards.join(), board);
      final suits = <String, int>{};
      canonical.add(
        cards
            .map(
              (card) =>
                  '${card[0]}${suits.putIfAbsent(card[1], () => suits.length)}',
            )
            .join(),
      );
    }
    expect(canonical.length, 50);
  });

  test('all 15 matchups assign the actual opening and calling ranges', () {
    final pack = derivePlayable(
      validatePack(File(generator.source).readAsStringSync()),
    );
    const order = ['SB', 'BB', 'UTG', 'HJ', 'CO', 'BTN'];
    var count = 0;
    for (final (i, opener) in pack.seats.indexed) {
      for (final caller in pack.seats.skip(i + 1)) {
        final job = generator.matchup(pack, opener, caller);
        final config = job['config'];
        final tree = config['tree'];
        expect(tree['effective_stack'], 9700);
        final contribution = {'SB': 50, 'BB': 100};
        expect(
          tree['starting_pot'],
          750 - (contribution[opener] ?? 0) - (contribution[caller] ?? 0),
        );
        expect(order.indexOf(job['oop']), lessThan(order.indexOf(job['ip'])));
        for (final seat in ['oop', 'ip']) {
          final opening = job[seat] == opener;
          final id = opening ? '$opener-rfi' : '$caller-vs-$opener-3000';
          final hands = pack.nodes.singleWhere((s) => s.id == id).hands;
          final weights = <String, double>{};
          for (final tok in (config['range_$seat'] as String).split(',')) {
            final pair = tok.split(':');
            weights[pair.first] = double.parse(pair.last);
          }
          expect(weights, isNotEmpty);
          for (final row in hands.entries) {
            expect(weights[row.key] ?? 0, closeTo(row.value.p[1], 1e-8));
          }
        }
        count++;
      }
    }
    expect(count, 15);
  });
}
