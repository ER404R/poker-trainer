// Milestone 3 unit tests for strict cross-profile comparison (spec §6B and
// the §6F worked examples).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/match.dart' as study;

Pack fixture({int depth = 100}) => validatePack(syntheticPack(depth: depth));

Spot node(Pack pack, String id) => pack.nodes.singleWhere((s) => s.id == id);

/// Minimal valid pack for comparison cases (spec §7 shape).
String customJson({
  String packId = 'custom',
  int stackMbb = 100000,
  int seats = 4,
  Map<String, dynamic>? rake,
  String tree = 'Synthetic test tree',
  String? family = 'custom-v1',
  Map<String, dynamic>? settings,
  required List<Map<String, dynamic>> nodes,
}) => jsonEncode(<String, dynamic>{
  'schemaVersion': 1,
  'packId': packId,
  'revision': 1,
  'status': 'unverified',
  'seats': seats == 4
      ? <String>['CO', 'BTN', 'SB', 'BB']
      : <String>['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB'],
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
    'family': ?family,
    'settings': ?settings,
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

/// A facing-open node: hero acts after one open and any folds between.
Map<String, dynamic> facingNode({
  String id = 'btn-open',
  String actor = 'BTN',
  required List<List<dynamic>> history,
  List<Map<String, dynamic>> actions = const <Map<String, dynamic>>[
    <String, dynamic>{'id': 'fold'},
    <String, dynamic>{'id': 'call'},
    <String, dynamic>{'id': 'raise', 'toMbb': 9000},
  ],
}) => rfiNode(
  id: id,
  actor: actor,
  history: history,
  actions: actions,
  hands: <String, dynamic>{
    'AA': <String, dynamic>{
      'p': <double>[0.6, 0.2, 0.2],
    },
  },
);

void main() {
  group('family helper', () {
    test('reads the explicit source family and rejects absence', () {
      expect(study.family(fixture()), 'synthetic-v1');
      final bare = validatePack(
        customJson(
          family: null,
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
      expect(study.family(bare), isNull);
    });
  });

  group('depth contrasts', () {
    test('worked example: 40% and 65% raise rates yield +25 points', () {
      final a = validatePack(
        customJson(
          packId: 'depth-100',
          stackMbb: 100000,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.6, 0.4],
                },
              },
            ),
          ],
        ),
      );
      final b = validatePack(
        customJson(
          packId: 'depth-200',
          stackMbb: 200000,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.35, 0.65],
                },
              },
            ),
          ],
        ),
      );
      final spot = a.nodes.single;
      final matched = study.matches(a, spot, b);
      expect(matched, hasLength(1));
      expect(matched.single.id, spot.id);
      expect(b.stackMbb, 200000);
      // Raise 40% -> 65% is +25 percentage points; fold loses the same.
      expect(
        study.deltas(spot.hands['AA']!, matched.single.hands['AA']!),
        <double>[-25, 25],
      );
    });

    test('the fixture pairs identical nodes across 100 and 200 BB', () {
      final a = fixture();
      final b = fixture(depth: 200);
      final matched = study.matches(a, node(a, 'co-rfi'), b);
      expect(matched.map((s) => s.id).toList(), <String>['co-rfi']);
      expect(matched.single.actor, 'CO');
      expect(matched.single.history, node(a, 'co-rfi').history);
      expect(matched.single.actions, node(a, 'co-rfi').actions);
    });

    test('a rake change makes the comparison disappear (spec §6F)', () {
      final a = validatePack(
        customJson(
          packId: 'rake-0',
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.6, 0.4],
                },
              },
            ),
          ],
        ),
      );
      final b = validatePack(
        customJson(
          packId: 'rake-5',
          stackMbb: 200000,
          rake: <String, dynamic>{
            'percent': 5,
            'capMbb': 2000,
            'rule': 'contributed',
            'dropMbb': 0,
          },
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.35, 0.65],
                },
              },
            ),
          ],
        ),
      );
      expect(study.matches(a, a.nodes.single, b), isEmpty);
    });

    test('table size, tree and node id must all match exactly', () {
      final six = validatePack(
        customJson(
          packId: 'six-100',
          seats: 6,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              history: <List<dynamic>>[
                <dynamic>['UTG', 'fold', 0],
                <dynamic>['HJ', 'fold', 0],
              ],
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[1, 0],
                },
              },
            ),
          ],
        ),
      );
      final four = validatePack(
        customJson(
          packId: 'four-200',
          stackMbb: 200000,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0, 1],
                },
              },
            ),
          ],
        ),
      );
      expect(study.matches(six, six.nodes.single, four), isEmpty);

      final renamed = validatePack(
        customJson(
          packId: 'renamed-200',
          stackMbb: 200000,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              id: 'other-id',
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0, 1],
                },
              },
            ),
          ],
        ),
      );
      expect(study.matches(four, four.nodes.single, renamed), isEmpty);

      final otherTree = validatePack(
        customJson(
          packId: 'other-tree',
          stackMbb: 200000,
          tree: 'Different tree',
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0, 1],
                },
              },
            ),
          ],
        ),
      );
      expect(study.matches(four, four.nodes.single, otherTree), isEmpty);
    });
  });
  group('position contrasts', () {
    test('the fixture pairs every unopened RFI seat with the others', () {
      final pack = fixture();
      final matched = study.matches(pack, node(pack, 'co-rfi'), pack);
      expect(matched.map((s) => s.id).toList(), <String>[
        'utg-rfi',
        'hj-rfi',
        'btn-rfi',
      ]);
      // SB also models a completion, so its action list is not equal.
      // The spot itself is never its own position contrast.
      expect(matched.map((s) => s.id), isNot(contains('co-rfi')));
    });

    test('only folds implied by the position change may differ', () {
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
            rfiNode(
              id: 'btn-rfi',
              actor: 'BTN',
              history: <List<dynamic>>[
                <dynamic>['CO', 'fold', 0],
              ],
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[1, 0],
                },
              },
            ),
            // Same hero-relative shape but different action order: no match.
            rfiNode(
              id: 'sb-extra',
              actor: 'SB',
              history: <List<dynamic>>[
                <dynamic>['CO', 'fold', 0],
                <dynamic>['BTN', 'fold', 0],
              ],
              actions: <Map<String, dynamic>>[
                <String, dynamic>{'id': 'fold'},
                <String, dynamic>{'id': 'complete'},
                <String, dynamic>{'id': 'raise', 'toMbb': 3000},
              ],
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[1, 0, 0],
                },
              },
            ),
          ],
        ),
      );
      final matched = study.matches(pack, node(pack, 'co-rfi'), pack);
      expect(matched.map((s) => s.id).toList(), <String>['btn-rfi']);
    });

    test(
      'raises in the history are not folds implied by a position change',
      () {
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
              rfiNode(
                id: 'btn-open',
                actor: 'BTN',
                history: <List<dynamic>>[
                  <dynamic>['CO', 'raise', 3000],
                ],
                actions: <Map<String, dynamic>>[
                  <String, dynamic>{'id': 'fold'},
                  <String, dynamic>{'id': 'call'},
                  <String, dynamic>{'id': 'raise', 'toMbb': 6000},
                ],
                hands: <String, dynamic>{
                  'AA': <String, dynamic>{
                    'p': <double>[1, 0, 0],
                  },
                },
              ),
            ],
          ),
        );
        expect(study.matches(pack, node(pack, 'co-rfi'), pack), isEmpty);
        // Facing-open nodes are not RFI-style position contrasts either.
        expect(study.matches(pack, node(pack, 'btn-open'), pack), isEmpty);
      },
    );

    test(
      'the fixture keeps raised-history nodes out of position contrasts',
      () {
        final pack = fixture();
        // bb-co faces an open plus two folds: not fold-until-hero.
        expect(study.matches(pack, node(pack, 'bb-co'), pack), isEmpty);
        expect(study.matches(pack, node(pack, 'option'), pack), isEmpty);
      },
    );
  });

  group('cross-pack family rules and deltas', () {
    test('without an explicit equal family the comparison disappears', () {
      final a = validatePack(
        customJson(
          packId: 'no-fam-a',
          family: null,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.6, 0.4],
                },
              },
            ),
          ],
        ),
      );
      final b = validatePack(
        customJson(
          packId: 'no-fam-b',
          family: null,
          stackMbb: 200000,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.35, 0.65],
                },
              },
            ),
          ],
        ),
      );
      expect(study.matches(a, a.nodes.single, b), isEmpty);

      final c = validatePack(
        customJson(
          packId: 'fam-x',
          family: 'x',
          stackMbb: 200000,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.35, 0.65],
                },
              },
            ),
          ],
        ),
      );
      final d = validatePack(
        customJson(
          packId: 'fam-y',
          family: 'y',
          stackMbb: 200000,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.35, 0.65],
                },
              },
            ),
          ],
        ),
      );
      expect(study.matches(a, a.nodes.single, c), isEmpty);
      expect(study.matches(c, c.nodes.single, d), isEmpty);
    });

    test('deltas are signed percentage points in action order', () {
      expect(
        study.deltas(
          const Strategy(p: <double>[0.4, 0.6], evBb: null, reachable: true),
          const Strategy(p: <double>[0.65, 0.35], evBb: null, reachable: true),
        ),
        <double>[25, -25],
      );
      expect(
        () => study.deltas(
          const Strategy(p: <double>[0.4, 0.6], evBb: null, reachable: true),
          const Strategy(p: <double>[1], evBb: null, reachable: true),
        ),
        throwsArgumentError,
      );
    });
  });

  group('facing-open position contrasts', () {
    /// Six-max pack with BTN, SB and BB all facing the same CO open.
    Pack facingPack({int raiseTo = 9000, String sbExtra = 'fold'}) {
      final List<List<dynamic>> btn = <List<dynamic>>[
        <dynamic>['UTG', 'fold', 0],
        <dynamic>['HJ', 'fold', 0],
        <dynamic>['CO', 'raise', 3000],
      ];
      return validatePack(
        customJson(
          seats: 6,
          nodes: <Map<String, dynamic>>[
            facingNode(id: 'btn-open', actor: 'BTN', history: btn),
            facingNode(
              id: 'sb-open',
              actor: 'SB',
              history: <List<dynamic>>[
                ...btn,
                <dynamic>['BTN', sbExtra, sbExtra == 'fold' ? 0 : 3000],
              ],
              actions: <Map<String, dynamic>>[
                <String, dynamic>{'id': 'fold'},
                <String, dynamic>{'id': 'call'},
                <String, dynamic>{'id': 'raise', 'toMbb': raiseTo},
              ],
            ),
            facingNode(
              id: 'bb-open',
              actor: 'BB',
              history: <List<dynamic>>[
                ...btn,
                <dynamic>['BTN', 'fold', 0],
                <dynamic>['SB', 'fold', 0],
              ],
            ),
          ],
        ),
      );
    }

    test('a facing-open hero seat change matches with only implied folds', () {
      final pack = facingPack();
      final matched = study.matches(pack, node(pack, 'btn-open'), pack);
      expect(matched.map((s) => s.id).toList(), <String>['sb-open', 'bb-open']);
      for (final t in matched) {
        expect(
          study.contrast(pack, node(pack, 'btn-open'), pack, t),
          study.Contrast.position,
        );
      }
      // Deltas are computed per hand in action order.
      expect(
        study.deltas(
          node(pack, 'btn-open').hands['AA']!,
          node(pack, 'sb-open').hands['AA']!,
        ),
        <double>[0, 0, 0],
      );
    });

    test('a non-fold action between the heroes breaks the contrast', () {
      final pack = facingPack(sbExtra: 'call');
      // SB now faces CO + a BTN call: not a fold implied by position, so the
      // SB pair hides while the two-fold BB pair remains.
      expect(
        study.matches(pack, node(pack, 'btn-open'), pack).map((s) => s.id),
        <String>['bb-open'],
      );
      expect(
        study.contrast(
          pack,
          node(pack, 'btn-open'),
          pack,
          node(pack, 'sb-open'),
        ),
        isNull,
      );
    });

    test('raise sizes must match exactly', () {
      final pack = facingPack();
      // In the base pack every facing node pairs; with a 10 BB raise the SB
      // pair disappears while the equal-sized BB pair remains.
      expect(
        study.matches(pack, node(pack, 'btn-open'), pack).map((s) => s.id),
        contains('sb-open'),
      );
      final other = facingPack(raiseTo: 10000);
      expect(
        study.matches(pack, node(pack, 'btn-open'), other).map((s) => s.id),
        isNot(contains('sb-open')),
      );
    });

    test('only the opener can move for a fixed hero facing one open', () {
      final pack = facingPack();
      // Same hero and actions, but here UTG opens and CO folds: a different
      // shared prefix, so the length-compatible SB pair still hides.
      final other = validatePack(
        customJson(
          seats: 6,
          nodes: <Map<String, dynamic>>[
            facingNode(
              id: 'btn-open',
              actor: 'BTN',
              history: <List<dynamic>>[
                <dynamic>['UTG', 'raise', 3000],
                <dynamic>['HJ', 'fold', 0],
                <dynamic>['CO', 'fold', 0],
              ],
            ),
            facingNode(
              id: 'sb-open',
              actor: 'SB',
              history: <List<dynamic>>[
                <dynamic>['UTG', 'raise', 3000],
                <dynamic>['HJ', 'fold', 0],
                <dynamic>['CO', 'fold', 0],
                <dynamic>['BTN', 'call', 3000],
              ],
            ),
          ],
        ),
      );
      final paired = study.matches(pack, node(pack, 'btn-open'), other);
      expect(paired.single.id, 'btn-open');
    });
  });

  group('settings strictness and contrast classification', () {
    test('divergent calculation settings hide the depth pair', () {
      final a = validatePack(
        customJson(
          packId: 'set-0',
          settings: <String, dynamic>{'openToMbb': 3000, 'flatCallCapMbb': 0},
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.6, 0.4],
                },
              },
            ),
          ],
        ),
      );
      final b = validatePack(
        customJson(
          packId: 'set-1',
          stackMbb: 200000,
          settings: <String, dynamic>{'openToMbb': 3000, 'flatCallCapMbb': 100},
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.35, 0.65],
                },
              },
            ),
          ],
        ),
      );
      expect(study.matches(a, a.nodes.single, b), isEmpty);
      // Equal settings still match.
      final c = validatePack(
        customJson(
          packId: 'set-2',
          stackMbb: 200000,
          settings: <String, dynamic>{'openToMbb': 3000, 'flatCallCapMbb': 0},
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.35, 0.65],
                },
              },
            ),
          ],
        ),
      );
      expect(study.matches(a, a.nodes.single, c), hasLength(1));
    });

    test('one side declaring settings the other lacks hides the pair', () {
      final a = validatePack(
        customJson(
          packId: 'only-a',
          settings: <String, dynamic>{'openToMbb': 3000, 'flatCallCapMbb': 0},
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.6, 0.4],
                },
              },
            ),
          ],
        ),
      );
      final b = validatePack(
        customJson(
          packId: 'only-b',
          stackMbb: 200000,
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': <String, dynamic>{
                  'p': <double>[0.35, 0.65],
                },
              },
            ),
          ],
        ),
      );
      expect(study.matches(a, a.nodes.single, b), isEmpty);
    });

    test('contrast classifies depth and position and hides ambiguity', () {
      final pack = fixture();
      final deep = fixture(depth: 200);
      expect(
        study.contrast(pack, node(pack, 'co-rfi'), deep, node(deep, 'co-rfi')),
        study.Contrast.depth,
      );
      expect(
        study.contrast(pack, node(pack, 'co-rfi'), pack, node(pack, 'btn-rfi')),
        study.Contrast.position,
      );
      // bb-co and option share no comparable shape: ambiguous pairs stay
      // hidden (null) and never appear in matches.
      expect(
        study.contrast(pack, node(pack, 'bb-co'), pack, node(pack, 'option')),
        isNull,
      );
      expect(study.matches(pack, node(pack, 'bb-co'), pack), isEmpty);
    });
  });
}
