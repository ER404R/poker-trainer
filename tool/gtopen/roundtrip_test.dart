// Opt-in desktop test; no private data is needed for the app's CI suite.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/classes.dart';
import 'package:poker_trainer/packs/pack.dart';

void main() {
  test(
    'private GTOpen export survives catalog import without promotion',
    () async {
      const path = String.fromEnvironment('PACK');
      expect(
        path,
        isNotEmpty,
        reason: 'Pass --dart-define=PACK=/path/to/pack.json',
      );
      final db = DemoRepository.memory();
      addTearDown(db.close);
      final original = validatePack(await File(path).readAsString());
      await db.catalog.install(original);
      final stored = await db.catalog.load(original.key);
      expect(stored.digest, original.digest);
      expect(stored.status, 'unverified');
      expect(stored.demo, isFalse);
      expect(stored.verificationGaps, [
        'source/validationRecord missing or empty',
      ]);
      await expectLater(
        db.catalog.verify(stored.key, 'test'),
        throwsStateError,
      );
      expect((await db.catalog.list()).single.status, 'Unverified');

      final settings = stored.source['settings'] as Map;
      final totals = settings['actionFrequencies'] as Map;
      expect(totals, hasLength(stored.nodes.length));
      var maxError = 0.0;
      var maxReachError = 0.0;
      var actions = 0;
      final openings = {
        for (final s in stored.nodes)
          if (s.state.scenario == 'RFI') s.actor: s,
      };
      final pairs = {
        for (final (i, seat) in stored.seats.indexed)
          for (final later in stored.seats.skip(i + 1)) (seat, later),
      };
      final facingOpen = {...pairs}, facingThreeBet = {...pairs};
      expect(
        openings.keys,
        unorderedEquals(stored.seats.take(stored.seats.length - 1)),
      );
      for (final spot in stored.nodes) {
        expect(spot.hands, hasLength(169));
        final raises = spot.history.where((a) => a.$2 == 'raise').toList();
        expect(
          spot.history.every((a) => a.$2 == 'fold' || a.$2 == 'raise'),
          isTrue,
        );
        switch (spot.state.scenario) {
          case 'RFI':
            expect(spot.actions, [('fold', null), ('raise', 3000)]);
          case 'Facing open':
            expect(facingOpen.remove((raises.single.$1, spot.actor)), isTrue);
            expect(spot.actions, [
              ('fold', null),
              ('call', null),
              ('raise', 9000),
            ]);
          case 'Facing 3-bet':
            expect(raises.first.$1, spot.actor);
            expect(raises.last.$3, 9000);
            expect(facingThreeBet.remove((spot.actor, raises.last.$1)), isTrue);
            expect(spot.actions, [
              ('fold', null),
              ('call', null),
              ('raise', 27000),
            ]);
          default:
            fail('Unexpected exported line: ${spot.id}');
        }
        final source = totals[spot.id] as List;
        expect(source, hasLength(spot.actions.length));
        final sums = List.filled(source.length, 0.0);
        var weight = 0.0;
        for (final entry in spot.hands.entries) {
          final row = entry.value;
          // A first decision has unit own reach. When action returns to
          // the opener, own reach must match that hand's opening frequency.
          final expectedReach = raises.length == 2
              ? openings[spot.actor]!.hands[entry.key]!.p[1]
              : 1.0;
          final reachError = ((row.reach ?? 0) - expectedReach).abs();
          expect(
            reachError,
            lessThan(0.000001),
            reason: '${spot.id} ${entry.key}',
          );
          maxReachError = math.max(maxReachError, reachError);
          if (!row.reachable) continue;
          final combos = comboCount(entry.key) * row.reach!;
          weight += combos;
          for (var i = 0; i < sums.length; i++) {
            sums[i] += combos * row.p[i];
          }
        }
        expect(weight, greaterThan(0));
        for (var i = 0; i < sums.length; i++) {
          final error = (sums[i] / weight - (source[i] as num)).abs();
          expect(error, lessThan(0.000001), reason: '${spot.id} action $i');
          maxError = math.max(maxError, error);
          actions++;
        }
      }
      expect(facingOpen, isEmpty, reason: 'Missing responses to opens');
      expect(facingThreeBet, isEmpty, reason: 'Missing responses to 3-bets');
      stdout.writeln(
        '${stored.key}: ${stored.nodes.length} decisions, '
        '$actions action aggregates, maximum absolute difference $maxError, '
        'maximum reach difference $maxReachError',
      );
    },
  );
}
