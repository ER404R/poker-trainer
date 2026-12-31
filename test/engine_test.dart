// Milestone 3 unit tests for the pure-Dart teaching engine (spec §5, §6,
// §6A). Worked examples follow spec §6F and the §7 fixture row.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/types.dart';

Pack fixture({int depth = 100}) => validatePack(syntheticPack(depth: depth));

Spot node(Pack pack, String id) => pack.nodes.singleWhere((s) => s.id == id);

/// Minimal valid pack for strict grading cases (spec §7 shape).
String customJson({
  String packId = 'custom',
  int stackMbb = 100000,
  Map<String, dynamic>? rake,
  String tree = 'Synthetic test tree',
  Map<String, dynamic>? source,
  double? precisionBb,
  required List<Map<String, dynamic>> nodes,
}) => jsonEncode(<String, dynamic>{
  'schemaVersion': 1,
  'packId': packId,
  'revision': 1,
  'status': 'unverified',
  'seats': <String>['CO', 'BTN', 'SB', 'BB'],
  'stackMbb': stackMbb,
  'blindsMbb': <int>[500, 1000],
  'openToMbb': 3000,
  'rake':
      rake ??
      <String, dynamic>{
        'percent': 0,
        'capMbb': 0,
        'rule': 'none',
        'dropMbb': 0,
      },
  'tree': tree,
  'source': <String, dynamic>{
    'name': 'synthetic',
    'family': 'custom-v1',
    'precisionBb': ?precisionBb,
    ...?source,
  },
  'nodes': nodes,
});

Map<String, dynamic> rfiNode({
  String id = 'co-rfi',
  String actor = 'CO',
  List<List<dynamic>> history = const <List<dynamic>>[],
  List<Map<String, dynamic>> actions = const <Map<String, dynamic>>[
    <String, dynamic>{'id': 'fold'},
    <String, dynamic>{'id': 'raise', 'toMbb': 3000},
  ],
  required Map<String, dynamic> hands,
}) => <String, dynamic>{
  'id': id,
  'history': history,
  'actor': actor,
  'actions': actions,
  'hands': hands,
};

/// One node with the five grading shapes: pure raise with tied EV (AA), the
/// spec §7 70/30 mix row (K7s), a pure fold without EV (55), a pure fold
/// whose unsupported raise is a near tie (TT) and a supported 50/50 mix with
/// a 0.5 BB EV gap (QQ).
Pack gradingPack({double? precisionBb}) => validatePack(
  customJson(
    precisionBb: precisionBb,
    nodes: <Map<String, dynamic>>[
      rfiNode(
        hands: <String, dynamic>{
          'AA': <String, dynamic>{
            'p': <double>[0, 1],
            'evBb': <double>[0, 0],
          },
          'K7s': <String, dynamic>{
            'p': <double>[0.7, 0.3],
            'evBb': <double>[0, 0],
          },
          '55': <String, dynamic>{
            'p': <double>[1, 0],
          },
          'TT': <String, dynamic>{
            'p': <double>[1, 0],
            'evBb': <double>[0, 0],
          },
          'QQ': <String, dynamic>{
            'p': <double>[0.5, 0.5],
            'evBb': <double>[-0.5, 0],
          },
          'JJ': <String, dynamic>{
            'p': <double>[0.5, 0.5],
            'evBb': <double>[0, -0.5],
          },
        },
      ),
    ],
  ),
);

Prompt prompt(String hand, {Mode mode = Mode.drill, int ticket = 0}) => Prompt(
  node: 'co-rfi',
  hand: hand,
  first: 'A♠',
  second: 'A♦',
  ticket: ticket,
  mode: mode,
  reason: 'test',
);

void main() {
  group('tickets (spec §6 largest remainder)', () {
    test('70/30 allocates tickets 00–69 to fold and 70–99 to raise', () {
      final t = tickets(<double>[0.7, 0.3]);
      expect(t, hasLength(100));
      expect(t.sublist(0, 70), everyElement(0));
      expect(t.sublist(70), everyElement(1));
    });

    test('exact thirds tie-break by fixed order, not by luck', () {
      final thirds = tickets(<double>[1 / 3, 1 / 3, 1 / 3]);
      expect(thirds, hasLength(100));
      expect(thirds.where((x) => x == 0), hasLength(34));
      expect(thirds.where((x) => x == 1), hasLength(33));
      expect(thirds.where((x) => x == 2), hasLength(33));
      final near = tickets(<double>[0.335, 0.335, 0.33]);
      expect(near.where((x) => x == 0), hasLength(34));
      expect(near.where((x) => x == 1), hasLength(33));
      expect(near.where((x) => x == 2), hasLength(33));
    });

    test('stable tie order survives floating noise', () {
      // Mathematically equal remainders perturbed below the noise floor must
      // still tie by the fixed action index, never by rounding luck.
      const a = 0.3333333333335;
      final noisy = tickets(<double>[a, a + 1e-14, 1 - 2 * a - 1e-14]);
      expect(noisy.where((x) => x == 0), hasLength(34));
      expect(noisy.where((x) => x == 1), hasLength(33));
      expect(noisy.where((x) => x == 2), hasLength(33));
    });

    test('pure vectors are exact and deterministic', () {
      expect(tickets(<double>[1, 0]), List<int>.filled(100, 0));
      expect(tickets(<double>[0, 1]), List<int>.filled(100, 1));
      expect(tickets(<double>[0.7, 0.3]), tickets(<double>[0.7, 0.3]));
    });

    test('invalid vectors are rejected', () {
      expect(() => tickets(<double>[0.7, 0.2]), throwsArgumentError);
      expect(() => tickets(<double>[-0.5, 1.5]), throwsArgumentError);
    });
  });

  group('splitScore (spec §6 frequency score)', () {
    test('worked example: 70/30 against 100/0 scores 70', () {
      expect(splitScore(<double>[0.7, 0.3], <double>[1, 0]), closeTo(70, 1e-9));
    });

    test('identical vectors score 100 and opposite vectors score 0', () {
      expect(
        splitScore(<double>[0.7, 0.3], <double>[0.7, 0.3]),
        closeTo(100, 1e-9),
      );
      expect(splitScore(<double>[1, 0], <double>[0, 1]), closeTo(0, 1e-9));
    });

    test('three-action vectors score on the full sum', () {
      expect(
        splitScore(<double>[0.5, 0.3, 0.2], <double>[0.5, 0.3, 0.2]),
        closeTo(100, 1e-9),
      );
      expect(
        splitScore(<double>[0.5, 0.3, 0.2], <double>[0.4, 0.3, 0.3]),
        closeTo(90, 1e-9),
      );
    });

    test('length mismatch is an error, never a silent pad', () {
      expect(
        () => splitScore(<double>[0.7, 0.3], <double>[1, 0, 0]),
        throwsArgumentError,
      );
    });
  });
  group('grade (spec §6 scoring contract)', () {
    final pack = gradingPack();

    test('supported choices are never errors, rare ones included', () {
      final aa = grade(pack, prompt('AA'), choice: 1);
      expect(aa.supported, isTrue);
      expect(aa.error, isFalse);
      expect(aa.label, 'supported');
      expect(aa.loss, closeTo(0, 1e-9));
      final k7 = grade(pack, prompt('K7s'), choice: 1);
      expect(k7.supported, isTrue);
      expect(k7.error, isFalse);
    });

    test('unsupported without EV is an error and the loss stays null', () {
      final g = grade(pack, prompt('55'), choice: 1);
      expect(g.supported, isFalse);
      expect(g.error, isTrue);
      expect(g.loss, isNull);
      expect(g.label, 'error');
      // The supported fold of the same hand is fine, still with null loss.
      final ok = grade(pack, prompt('55'), choice: 0);
      expect(ok.supported, isTrue);
      expect(ok.error, isFalse);
      expect(ok.loss, isNull);
    });

    test('epsilon noise is not support, real small frequencies are', () {
      // Solver output carries ~1e-8 raises on pure-fold hands; they must not
      // count as range. A genuine 0.05% raise stays supported.
      final noisy = validatePack(
        customJson(
          packId: 'epsilon',
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                '93o': <String, dynamic>{
                  'p': <double>[1, 1e-8],
                },
                '94s': <String, dynamic>{
                  'p': <double>[0.9995, 0.0005],
                },
                '95s': <String, dynamic>{
                  'p': <double>[0.9999, 0.0001],
                },
                '87o': <String, dynamic>{
                  'p': <double>[1 - 5e-5, 5e-5],
                },
              },
            ),
          ],
        ),
      );
      final noise = grade(noisy, prompt('93o'), choice: 1);
      expect(noise.supported, isFalse);
      expect(noise.error, isTrue);
      final real = grade(noisy, prompt('94s'), choice: 1);
      expect(real.supported, isTrue);
      expect(grade(noisy, prompt('95s'), choice: 1).supported, isTrue);
      expect(real.error, isFalse);
      final below = grade(noisy, prompt('87o'), choice: 1);
      expect(below.supported, isFalse);
      expect(below.error, isTrue);
      final folds = grade(noisy, prompt('93o'), choice: 0);
      expect(folds.supported, isTrue);
      expect(folds.error, isFalse);
    });

    test('unsupported within EV tolerance is a near tie, not an error', () {
      final g = grade(pack, prompt('TT'), choice: 1);
      expect(g.supported, isFalse);
      expect(g.error, isFalse);
      expect(g.loss, closeTo(0, 1e-9));
      expect(g.label, 'near-tie');
    });

    test('supported action with a large EV gap is a flagged contradiction', () {
      final g = grade(pack, prompt('QQ'), choice: 0);
      expect(g.supported, isTrue);
      expect(g.contradiction, isTrue);
      expect(g.error, isNull); // pending review, excluded from scoring
      expect(g.loss, closeTo(0.5, 1e-9));
      expect(g.label, 'conflict');
      expect(g.tolerance, closeTo(0.01, 1e-9));
    });

    test('a documented pack precision replaces the provisional tolerance', () {
      final precise = validatePack(
        customJson(
          precisionBb: 0.2,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'JJ': <String, dynamic>{
                  'p': <double>[0, 1],
                  'evBb': <double>[0, -0.15],
                },
              },
            ),
          ],
        ),
      );
      final g = grade(precise, prompt('JJ'), choice: 0);
      expect(g.tolerance, closeTo(0.2, 1e-9));
      expect(g.error, isFalse);
      expect(g.label, 'near-tie');
    });

    test('missing and unreachable rows are unknown, never folds or errors', () {
      final missing = grade(pack, prompt('27o'), choice: 1);
      expect(missing.label, 'unknown');
      expect(missing.supported, isNull);
      expect(missing.error, isNull);
      expect(missing.loss, isNull);
      expect(missing.score, isNull);
      // The fixture marks class 22 (last row) unreachable outside RFI nodes.
      final opt = fixture();
      final unreach = grade(
        opt,
        Prompt(
          node: 'option',
          hand: '22',
          first: '2♠',
          second: '2♦',
          ticket: 0,
          mode: Mode.drill,
          reason: 'test',
        ),
        choice: 1,
      );
      expect(unreach.label, 'unknown');
      expect(unreach.supported, isNull);
    });

    test('nothing submitted is skipped, never an error', () {
      final g = grade(pack, prompt('AA'));
      expect(g.label, 'skipped');
      expect(g.supported, isNull);
      expect(g.error, isNull);
    });

    test('RNG tickets grade execution separately from strategy knowledge', () {
      // Spec §6F: a 70/30 fold/raise spot permits either decision; ticket 12
      // is fold (00–69), so choosing raise fails only RNG execution.
      expect(tickets(<double>[0.7, 0.3])[12], 0);
      final wrong = grade(
        pack,
        prompt('K7s', mode: Mode.rng, ticket: 12),
        choice: 1,
      );
      expect(wrong.supported, isTrue); // raise is in the range
      expect(wrong.error, isTrue);
      expect(wrong.label, 'rng');
      final right = grade(
        pack,
        prompt('K7s', mode: Mode.rng, ticket: 12),
        choice: 0,
      );
      expect(right.error, isFalse);
      expect(right.label, 'supported');
      expect(
        () =>
            grade(pack, prompt('K7s', mode: Mode.rng, ticket: 100), choice: 0),
        throwsArgumentError,
      );
      // A correct ticket is never an error, but a flagged contradiction on
      // the ticketed action still stays pending review.
      expect(tickets(<double>[0.5, 0.5])[50], 1);
      final conflict = grade(
        pack,
        prompt('JJ', mode: Mode.rng, ticket: 50),
        choice: 1,
      );
      expect(conflict.supported, isTrue);
      expect(conflict.contradiction, isTrue);
      expect(conflict.error, isNull);
      expect(conflict.label, 'conflict');
    });

    test('split estimates score via splitScore and below 90 are errors', () {
      final bad = grade(
        pack,
        prompt('K7s', mode: Mode.frequency),
        split: <double>[1, 0],
      );
      expect(bad.score, closeTo(70, 1e-9));
      expect(bad.error, isTrue);
      expect(bad.label, 'frequency');
      expect(bad.supported, isNull);
      final good = grade(
        pack,
        prompt('K7s', mode: Mode.frequency),
        split: <double>[0.7, 0.3],
      );
      expect(good.score, closeTo(100, 1e-9));
      expect(good.error, isFalse);
    });

    test('out-of-range choices are rejected', () {
      expect(() => grade(pack, prompt('AA'), choice: 5), throwsArgumentError);
      expect(() => grade(pack, prompt('AA'), choice: -1), throwsArgumentError);
    });
  });

  group('boundaries and nearest hand (spec §5, §6A.B)', () {
    test('the fixture boundary subset covers all mixed hands and adjacent '
        'pure hands only', () {
      final co = node(fixture(), 'co-rfi');
      final boundary = boundaries(co);
      // Every mixed hand is a boundary hand, isolated ones included.
      for (final entry in co.hands.entries) {
        if (entry.value.p.where((v) => v > 0).length >= 2) {
          expect(boundary, contains(entry.key));
        }
      }
      expect(boundary, contains('AA')); // KK is a mixed diagonal neighbour.
      expect(boundary, contains('K7s'));
      // 55 is pure fold; its consecutive diagonal neighbours 44 and 66 are
      // pure raises, a different dominant action.
      expect(boundary, contains('55'));
      expect(boundary, isNotEmpty);
    });

    test('an isolated mixed hand is a boundary even with no neighbours', () {
      final pack = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'K7s': <String, dynamic>{
                  'p': <double>[0.7, 0.3],
                },
              },
            ),
          ],
        ),
      );
      expect(boundaries(pack.nodes.single), <String>{'K7s'});
    });

    test('pure hands need grid adjacency to a different dominant action', () {
      final acrossDiagonal = validatePack(
        customJson(
          nodes: [
            rfiNode(
              hands: {
                'AA': {
                  'p': [1, 0],
                },
                'AKo': {
                  'p': [0, 1],
                },
                'AKs': {
                  'p': [0, 1],
                },
              },
            ),
          ],
        ),
      );
      expect(boundaries(acrossDiagonal.nodes.single), isEmpty);
      // Orthogonally adjacent suited hands across the fold/raise divide.
      final adjacent = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AKs': <String, dynamic>{
                  'p': <double>[1, 0],
                },
                'AQs': <String, dynamic>{
                  'p': <double>[0, 1],
                },
              },
            ),
          ],
        ),
      );
      expect(boundaries(adjacent.nodes.single), <String>{'AKs', 'AQs'});

      // Same dominants, far apart: no boundary at all.
      final distant = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AKs': <String, dynamic>{
                  'p': <double>[1, 0],
                },
                '98s': <String, dynamic>{
                  'p': <double>[0, 1],
                },
              },
            ),
          ],
        ),
      );
      expect(boundaries(distant.nodes.single), isEmpty);

      // Consecutive diagonal pairs are adjacent; AA/QQ are not.
      final pairs = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[1, 0],
                },
                'KK': <String, dynamic>{
                  'p': <double>[0, 1],
                },
                'QQ': <String, dynamic>{
                  'p': <double>[0, 1],
                },
              },
            ),
          ],
        ),
      );
      expect(boundaries(pairs.nodes.single), <String>{'AA', 'KK'});
    });

    test('nearest hand keeps the pair class and the nearest rank', () {
      final co = node(fixture(), 'co-rfi');
      expect(neighbour(co, 'AA'), 'KK');
      expect(neighbour(co, 'AKs'), isNotNull);
      expect(neighbour(co, '72o'), isNotNull);
    });

    test(
      'nearest hand prefers changing one rank before distance or change',
      () {
        final pack = validatePack(
          customJson(
            nodes: <Map<String, dynamic>>[
              rfiNode(
                hands: <String, dynamic>{
                  'JTs': <String, dynamic>{
                    'p': <double>[0.5, 0.5],
                  },
                  'QTs': <String, dynamic>{
                    'p': <double>[0.3, 0.7],
                  },
                  'Q9s': <String, dynamic>{
                    'p': <double>[0, 1],
                  },
                },
              ),
            ],
          ),
        );
        final spot = pack.nodes.single;
        // QTs changes one rank and only 20 points; Q9s changes both ranks and
        // 100 points. The one-rank change wins before distance or change.
        expect(neighbour(spot, 'JTs'), 'QTs');
      },
    );

    test('nearest hand ties break by canonical hand order', () {
      final pack = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'JTs': <String, dynamic>{
                  'p': <double>[0.5, 0.5],
                },
                'QTs': <String, dynamic>{
                  'p': <double>[1, 0],
                },
                'J9s': <String, dynamic>{
                  'p': <double>[0, 1],
                },
              },
            ),
          ],
        ),
      );
      final spot = pack.nodes.single;
      // Both candidates change 50 points and are one rank away; QTs comes
      // first in canonical order.
      expect(neighbour(spot, 'JTs'), 'QTs');
    });

    test('nearest hand never crosses the suited/offsuit class boundary', () {
      final pack = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AKs': <String, dynamic>{
                  'p': <double>[0.5, 0.5],
                },
                'AKo': <String, dynamic>{
                  'p': <double>[0, 1],
                },
                'AQs': <String, dynamic>{
                  'p': <double>[1, 0],
                },
              },
            ),
          ],
        ),
      );
      final spot = pack.nodes.single;
      expect(neighbour(spot, 'AKs'), 'AQs');
    });

    test('no eligible neighbour means null and an empty boundary subset', () {
      final pack = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[1, 0],
                },
              },
            ),
          ],
        ),
      );
      final spot = pack.nodes.single;
      expect(boundaries(spot), isEmpty);
      expect(neighbour(spot, 'AA'), isNull);
      expect(neighbour(spot, '72o'), isNull); // missing row.
    });
  });

  group('selectPrompts (spec §5 selection)', () {
    final pack = fixture();
    final co = node(pack, 'co-rfi');

    List<String> keys(List<Prompt> ps) =>
        ps.map((p) => '${p.node}/${p.hand}').toList();

    test('selection is deterministic for the same seed', () {
      final a = selectPrompts(pack, seed: 7, mode: Mode.drill, count: 20);
      final b = selectPrompts(pack, seed: 7, mode: Mode.drill, count: 20);
      expect(keys(a), keys(b));
      expect(
        keys(selectPrompts(pack, seed: 8, mode: Mode.drill, count: 20)),
        isNot(keys(a)),
      );
    });

    test('the full pool is served without repeats, then stops', () {
      // 5 RFI nodes carry all 169 rows; the 12 restricted nodes carry 168
      // (class 22 is explicitly unreachable), so the pool is 2861.
      final ps = selectPrompts(pack, seed: 3, mode: Mode.drill, count: 4000);
      expect(ps, hasLength(2861));
      expect(keys(ps).toSet(), hasLength(2861));
      expect(ps.map((p) => p.node).toSet(), hasLength(17));
    });

    test('unreachable hands are never dealt and cards are legal', () {
      final ps = selectPrompts(pack, seed: 5, mode: Mode.drill, count: 500);
      for (final p in ps) {
        if (p.hand == '22') expect(p.node, endsWith('rfi'));
        expect(p.first, isNot(p.second));
        final pair = p.hand.length == 2;
        final suited = p.hand.length == 3 && p.hand[2] == 's';
        if (pair) {
          expect(p.first[0], p.second[0]);
        } else if (suited) {
          expect(p.first[1], p.second[1]);
        } else {
          expect(p.first[1], isNot(p.second[1]));
        }
      }
    });

    test('zero count and empty pools return empty', () {
      expect(selectPrompts(pack, seed: 1, mode: Mode.drill, count: 0), isEmpty);
      expect(
        selectPrompts(
          pack,
          seed: 1,
          mode: Mode.drill,
          count: 5,
          actor: 'UTG',
          node: 'option',
        ),
        isEmpty,
      );
    });

    test('actor, scenario and node filters apply', () {
      final byNode = selectPrompts(
        pack,
        seed: 2,
        mode: Mode.drill,
        count: 5,
        node: 'co-rfi',
      );
      expect(byNode, hasLength(5));
      expect(byNode.every((p) => p.node == 'co-rfi'), isTrue);
      final byActor = selectPrompts(
        pack,
        seed: 2,
        mode: Mode.drill,
        count: 5,
        actor: 'BB',
      );
      expect(byActor.every((p) => node(pack, p.node).actor == 'BB'), isTrue);
      final byScenario = selectPrompts(
        pack,
        seed: 2,
        mode: Mode.drill,
        count: 5,
        scenario: 'RFI',
      );
      expect(
        byScenario.every((p) => node(pack, p.node).state.scenario == 'RFI'),
        isTrue,
      );
    });

    test('excludeObvious keeps only mixed strategies', () {
      final ps = selectPrompts(
        pack,
        seed: 4,
        mode: Mode.drill,
        count: 10,
        node: 'co-rfi',
        excludeObvious: true,
      );
      expect(ps, hasLength(10));
      for (final p in ps) {
        final positives = co.hands[p.hand]!.p.where((v) => v > 0).length;
        expect(positives, 2);
        expect(p.reason, 'reach');
      }
    });

    test('a missing reach anywhere makes the whole spot uniform practice', () {
      final pack = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[1, 0],
                  'reach': 1,
                },
                'K7s': <String, dynamic>{
                  'p': <double>[0.7, 0.3],
                },
              },
            ),
          ],
        ),
      );
      final ps = selectPrompts(pack, seed: 1, mode: Mode.drill, count: 2);
      expect(ps, hasLength(2));
      // AA carries reach 1, but K7s has none: the spot samples uniformly
      // and every prompt is labelled practice, never mixed weighting.
      expect(ps.every((p) => p.reason == 'practice'), isTrue);
      expect(ps.map((p) => p.hand).toSet(), <String>{'AA', 'K7s'});
    });

    test('bucket restrictions filter candidate spots before drawing', () {
      final pack = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              id: 'pure-node',
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[1, 0],
                },
                '55': <String, dynamic>{
                  'p': <double>[0, 1],
                },
              },
            ),
            rfiNode(
              id: 'mixed-node',
              actor: 'BTN',
              history: <List<dynamic>>[
                <dynamic>['CO', 'fold', 0],
              ],
              hands: <String, dynamic>{
                'K7s': <String, dynamic>{
                  'p': <double>[0.7, 0.3],
                },
                '99': <String, dynamic>{
                  'p': <double>[0.5, 0.5],
                },
              },
            ),
          ],
        ),
      );
      // Diagnostic boundary bucket (2 of 4): pure-node holds no boundary
      // hands at all, so both boundary draws must come from mixed-node
      // instead of failing on an empty restricted spot.
      final ps = selectPrompts(pack, seed: 2, mode: Mode.diagnostic, count: 4);
      expect(ps, hasLength(4));
      expect(
        ps.where((p) => p.reason.startsWith('diagnostic-boundary')).length,
        2,
      );
      expect(
        ps
            .where((p) => p.reason.startsWith('diagnostic-boundary'))
            .every((p) => p.node == 'mixed-node'),
        isTrue,
      );
    });

    test('exclude keys avoid repeats until the pool is exhausted', () {
      final exclude = {'co-rfi/AA', 'co-rfi/K7s'};
      final ps = selectPrompts(
        pack,
        seed: 6,
        mode: Mode.drill,
        count: 5,
        node: 'co-rfi',
        exclude: exclude,
      );
      expect(ps, hasLength(5));
      expect(keys(ps).toSet().intersection(exclude), isEmpty);
      // Exhausting the pool returns empty; the caller resets the set.
      final exhausted = selectPrompts(
        pack,
        seed: 6,
        mode: Mode.drill,
        count: 200,
        node: 'co-rfi',
        exclude: {for (final name in co.hands.keys) 'co-rfi/$name'},
      );
      expect(exhausted, isEmpty);
    });

    test('boundary mode draws boundary hands and falls back when empty', () {
      final ps = selectPrompts(
        pack,
        seed: 9,
        mode: Mode.boundary,
        count: 10,
        node: 'co-rfi',
      );
      expect(ps, hasLength(10));
      final boundary = boundaries(co);
      expect(ps.every((p) => boundary.contains(p.hand)), isTrue);
      expect(ps.every((p) => p.reason.contains('boundary')), isTrue);

      // A spot with no boundary hands at all falls back to regular drills.
      final solo = validatePack(
        customJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[1, 0],
                },
              },
            ),
          ],
        ),
      );
      final fallback = selectPrompts(
        solo,
        seed: 9,
        mode: Mode.boundary,
        count: 5,
      );
      expect(fallback, hasLength(1));
      expect(fallback.single.reason, contains('fallback'));
    });

    test('frequency and rng modes select mixed hands with visible tickets', () {
      for (final mode in <Mode>[Mode.frequency, Mode.rng]) {
        final ps = selectPrompts(
          pack,
          seed: 11,
          mode: mode,
          count: 8,
          node: 'co-rfi',
        );
        expect(ps, hasLength(8));
        for (final p in ps) {
          expect(co.hands[p.hand]!.p.where((v) => v > 0).length, 2);
          expect(p.ticket, inInclusiveRange(0, 99));
        }
      }
    });

    test('diagnostic mixes boundary, frequency and ordinary prompts', () {
      final ps = selectPrompts(
        pack,
        seed: 13,
        mode: Mode.diagnostic,
        count: 20,
      );
      expect(ps, hasLength(20));
      expect(keys(ps).toSet(), hasLength(20));
      int countWhere(bool Function(Prompt) test) => ps.where(test).length;
      expect(countWhere((p) => p.reason.startsWith('diagnostic-boundary')), 10);
      expect(countWhere((p) => p.reason.startsWith('diagnostic-frequency')), 5);
      expect(countWhere((p) => p.reason.startsWith('diagnostic-general')), 5);
      for (final p in ps.where(
        (p) => p.reason.startsWith('diagnostic-boundary'),
      )) {
        expect(boundaries(node(pack, p.node)).contains(p.hand), isTrue);
      }
    });

    test('daily keeps the 2/5 boundary share and fills from general', () {
      final ps = selectPrompts(pack, seed: 17, mode: Mode.daily, count: 25);
      expect(ps, hasLength(25));
      expect(keys(ps).toSet(), hasLength(25));
      int countWhere(bool Function(Prompt) test) => ps.where(test).length;
      expect(countWhere((p) => p.reason.startsWith('daily-boundary')), 10);
      expect(
        countWhere(
          (p) =>
              p.reason.startsWith('daily') &&
              !p.reason.startsWith('daily-boundary'),
        ),
        15,
      );
    });
  });
}
