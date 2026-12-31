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
      var actions = 0;
      for (final spot in stored.nodes) {
        expect(spot.hands, hasLength(169));
        final source = totals[spot.id] as List;
        expect(source, hasLength(spot.actions.length));
        final sums = List.filled(source.length, 0.0);
        var weight = 0.0;
        for (final entry in spot.hands.entries) {
          final row = entry.value;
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
      stdout.writeln(
        '${stored.key}: ${stored.nodes.length} decisions, '
        '$actions action aggregates, maximum absolute difference $maxError',
      );
    },
  );
}
