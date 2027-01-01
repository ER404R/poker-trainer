import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/postflop/data.dart';

void main() {
  const dir = 'assets/postflop';
  test('bundled flop data supports IP, OOP and check-raise decisions', () {
    final catalog = jsonDecode(File('$dir/index.json').readAsStringSync());
    final rows = catalog['spots'] as List;
    expect(rows.length, greaterThanOrEqualTo(3));
    final random = Random(197);
    final actors = <int>{};
    var facedRaise = false;
    var canCheckRaise = false;
    for (final row in rows.take(3)) {
      final spot = FlopSpot(
        opener: row['opener'],
        caller: row['caller'],
        ip: row['ip'],
        oop: row['oop'],
        board: row['board'],
        file: row['file'],
        checksum: row['sha256'],
      );
      final bytes = File('$dir/${spot.file}').readAsBytesSync();
      final dead =
          (spot.ip == 'BB' || spot.oop == 'BB' ? 0 : 1) +
          (spot.oop == 'SB' ? 0 : .5);
      for (var i = 0; i < 24; i++) {
        final p = decodePrompt(spot, bytes, random);
        actors.add(p.player);
        expect(
          p.board.map((c) => c[0]).join(),
          spot.board.replaceAll(RegExp('[cdhs]'), ''),
        );
        expect({...p.board, ...p.hand}, hasLength(5));
        expect(p.equity.reduce((a, b) => a + b), closeTo(1, .001));
        expect(p.player, p.history.length % 2);
        expect(
          p.pot,
          closeTo(6 + dead + 194 - p.stacks.first - p.stacks.last, .02),
        );
        expect(p.losses, hasLength(p.actions.length));
        expect(p.losses.reduce(min), 0);
        expect(p.accepts(p.losses.indexOf(0)), isTrue);
        for (final shares in [p.rangeFrequencies, p.frequencies]) {
          expect(shares, hasLength(p.actions.length));
          expect(shares.reduce((a, b) => a + b), closeTo(1, 1e-6));
        }
        facedRaise |= p.history.any(
          (line) => RegExp(r'raise[s]? to').hasMatch(line.text),
        );
        canCheckRaise |=
            p.facingBet &&
            p.player == 0 &&
            p.history.length == 2 &&
            p.actions.last.startsWith('Raise to');
      }
      bytes[0] ^= 1;
      expect(() => decodePrompt(spot, bytes, random), throwsFormatException);
    }
    expect(actors, {0, 1});
    expect(facedRaise, isTrue);
    expect(canCheckRaise, isTrue);
  });
}
