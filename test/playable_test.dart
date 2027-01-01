// Unit tests for the effective-strategy derivation (lib/packs/playable.dart):
// the 20% cut, exact-boundary survival, proportional renormalisation without
// drift into zeros, missing/unreachable rows that are never promoted, no
// artificial folds or EVs, and the opener-facing-3-bet reach recomputation
// against the matching first-in chart (same seat and open size).
// Everything runs on hand-built packs; the bundled asset itself is covered
// by test/bundled_pack_test.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/betting.dart' show BettingState;
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/playable.dart';

BettingState _state(String actor, String scenario) => BettingState(
  actor: actor,
  contributions: const <String, int>{'CO': 0, 'BTN': 0, 'SB': 500, 'BB': 1000},
  folded: const <String>{},
  pending: const <String>[],
  potMbb: 1500,
  callMbb: 1000,
  lastRaiseMbb: 0,
  scenario: scenario,
);

Spot _node({
  required String id,
  required String actor,
  required String scenario,
  required List<(String, String, int)> history,
  required List<(String, int?)> actions,
  required Map<String, Strategy> hands,
}) => Spot(
  id: id,
  actor: actor,
  history: history,
  actions: actions,
  hands: hands,
  state: _state(actor, scenario),
);

Strategy _row(List<double> p, {double reach = 0.25, bool reachable = true}) =>
    reachable
    ? Strategy(p: p, evBb: null, reach: reach, reachable: true)
    : Strategy(p: const <double>[], evBb: null, reach: reach, reachable: false);

Pack _pack(List<Spot> nodes) => Pack(
  raw: 'raw',
  digest: 'digest',
  id: 'test-pack',
  revision: 1,
  demo: false,
  status: 'unverified',
  tree: 'test',
  seats: const <String>['CO', 'BTN', 'SB', 'BB'],
  stackMbb: 100000,
  blindsMbb: const <int>[500, 1000],
  anteMbb: 0,
  openToMbb: 3000,
  rake: const Rake(percent: 0, capMbb: 0, rule: 'none', dropMbb: 0),
  source: const <String, dynamic>{'attribution': 'test'},
  precisionBb: null,
  nodes: nodes,
  warnings: const <String>[],
  verificationGaps: const <String>[],
);

const _openActions = <(String, int?)>[
  ('fold', null),
  ('call', null),
  ('raise', 9000),
];
const _fourBetActions = <(String, int?)>[
  ('fold', null),
  ('call', null),
  ('raise', 27000),
];

void main() {
  test('cuts strictly below twenty percent and renormalises survivors', () {
    final source = _pack(<Spot>[
      _node(
        id: 'bb-vs-sb-3000',
        actor: 'BB',
        scenario: 'Facing open',
        history: const [
          ('CO', 'fold', 0),
          ('BTN', 'fold', 0),
          ('SB', 'raise', 3000),
        ],
        actions: _openActions,
        hands: <String, Strategy>{
          'AA': _row(<double>[0.95, 0.04, 0.01]),
          'KK': _row(<double>[0.6, 0.35, 0.05]),
          'QQ': _row(<double>[0.405, 0.405, 0.19]),
          'JJ': _row(<double>[0.82, 0.09, 0.09]),
        },
      ),
    ]);
    final hands = derivePlayable(source).nodes.single.hands;

    // Everything below the cut goes: one survivor takes the whole weight.
    expect(hands['AA']!.p, <double>[1.0, 0.0, 0.0]);
    // Both 9% actions are cut, so the 82/9/9 split becomes pure.
    expect(hands['JJ']!.p, <double>[1.0, 0.0, 0.0]);
    // Survivors renormalise proportionally; the sum is exactly one and the
    // cut position is an exact zero.
    final kk = hands['KK']!.p;
    expect(kk[0], closeTo(0.631578947368421, 1e-12));
    expect(kk[1], closeTo(0.3684210526315789, 1e-12));
    expect(kk[2], 0.0);
    expect(kk.reduce((a, b) => a + b), 1.0);
    // Removing the 19% raise leaves fold and call equally likely.
    final qq = hands['QQ']!.p;
    expect(qq[0], 0.5);
    expect(qq[1], 0.5);
    expect(qq[2], 0.0);
    expect(qq.reduce((a, b) => a + b), 1.0);
  });

  test(
    'exact twenty percent survives and untouched rows keep their doubles',
    () {
      final source = _pack(<Spot>[
        _node(
          id: 'bb-vs-sb-3000',
          actor: 'BB',
          scenario: 'Facing open',
          history: const [
            ('CO', 'fold', 0),
            ('BTN', 'fold', 0),
            ('SB', 'raise', 3000),
          ],
          actions: _openActions,
          hands: <String, Strategy>{
            'TT': _row(<double>[0.5, 0.3, 0.2]),
            'JJ': _row(<double>[0.82, 0.09, 0.09]),
          },
        ),
      ]);
      final hands = derivePlayable(source).nodes.single.hands;

      // A frequency of exactly 20% survives: all three kept, sum already one,
      // so the original doubles carry over untouched.
      expect(hands['TT']!.p, <double>[0.5, 0.3, 0.2]);
      expect(hands['TT']!.p, same(source.nodes.single.hands['TT']!.p));
      // Both 9% actions are strictly below 20%: cut positions stay exact
      // zeros — no floating drift is added to them.
      expect(hands['JJ']!.p[0], 1.0);
      expect(hands['JJ']!.p[1], 0.0);
      expect(hands['JJ']!.p[2], 0.0);
    },
  );

  test('missing and unreachable rows are never promoted, no folds or EVs', () {
    final source = _pack(<Spot>[
      _node(
        id: 'bb-vs-sb-3000',
        actor: 'BB',
        scenario: 'Facing open',
        history: const [
          ('CO', 'fold', 0),
          ('BTN', 'fold', 0),
          ('SB', 'raise', 3000),
        ],
        actions: _openActions,
        hands: <String, Strategy>{
          '66': _row(const <double>[], reach: 0.0, reachable: false),
          // '77' is missing on purpose.
          '55': _row(<double>[0.05, 0.05]), // defensive: nothing survives
        },
      ),
    ]);
    final node = derivePlayable(source).nodes.single;

    expect(node.hands.containsKey('77'), isFalse);
    expect(node.hands.length, 2);
    final unreachable = node.hands['66']!;
    expect(unreachable.reachable, isFalse);
    expect(unreachable.p, isEmpty);
    expect(unreachable.reach, 0.0);
    expect(unreachable.evBb, isNull);
    // Defensive path: a row whose every frequency is cut becomes unreachable.
    expect(node.hands['55']!.reachable, isFalse);
    expect(node.hands['55']!.p, isEmpty);
    // The actions list is never trimmed or padded.
    expect(node.actions, _openActions);
  });

  test('opener follow-ups take reach from the simplified opening raise', () {
    final source = _pack(<Spot>[
      _node(
        id: 'co-rfi',
        actor: 'CO',
        scenario: 'RFI',
        history: const [],
        actions: const [('fold', null), ('raise', 3000)],
        hands: <String, Strategy>{
          'AA': _row(<double>[0.5, 0.5], reach: 1.0),
          'KK': _row(<double>[0.95, 0.05], reach: 1.0),
          'QQ': _row(<double>[0.8, 0.2], reach: 1.0),
          'TT': _row(const <double>[], reach: 0.0, reachable: false),
          // '99' is missing on purpose.
        },
      ),
      _node(
        id: 'co-vs-co-3000-vs-sb-9000',
        actor: 'CO',
        scenario: 'Facing 3-bet',
        history: const [
          ('CO', 'raise', 3000),
          ('BTN', 'fold', 0),
          ('SB', 'raise', 9000),
          ('BB', 'fold', 0),
        ],
        actions: _fourBetActions,
        hands: <String, Strategy>{
          'AA': _row(<double>[0.34, 0.33, 0.33], reach: 0.5),
          'KK': _row(<double>[0.34, 0.33, 0.33], reach: 0.05),
          'QQ': _row(<double>[0.34, 0.33, 0.33], reach: 0.1),
          'TT': _row(const <double>[], reach: 0.0, reachable: false),
          // '99' is missing on purpose.
        },
      ),
    ]);
    final hands = derivePlayable(source).nodes[1].hands;

    // Simplified CO opens AA (0.5/1.0 = 0.5): reach recomputed, p untouched.
    expect(hands['AA']!.reachable, isTrue);
    expect(hands['AA']!.reach, 0.5);
    expect(hands['AA']!.p, <double>[0.34, 0.33, 0.33]);
    // Simplified CO never opens KK (raise 0.05 cut): unreachable, never dealt.
    expect(hands['KK']!.reachable, isFalse);
    expect(hands['KK']!.p, isEmpty);
    expect(hands['KK']!.reach, 0.0);
    // Exactly 20% opening frequency survives the cut: the follow-up stays.
    expect(hands['QQ']!.reachable, isTrue);
    expect(hands['QQ']!.reach, 0.2);
    // Already-unreachable and missing rows are never promoted.
    expect(hands['TT']!.reachable, isFalse);
    expect(hands.containsKey('99'), isFalse);
  });

  test('follow-ups need a matching RFI with the same seat and size', () {
    final source = _pack(<Spot>[
      // BTN's first-in chart raises to 2500, not the 3000 open.
      _node(
        id: 'btn-rfi',
        actor: 'BTN',
        scenario: 'RFI',
        history: const [],
        actions: const [('fold', null), ('raise', 2500)],
        hands: <String, Strategy>{
          'AA': _row(<double>[0.5, 0.5], reach: 1.0),
        },
      ),
      _node(
        id: 'btn-vs-btn-3000-vs-sb-9000',
        actor: 'BTN',
        scenario: 'Facing 3-bet',
        history: const [
          ('BTN', 'raise', 3000),
          ('SB', 'fold', 0),
          ('BB', 'fold', 0),
        ],
        actions: _fourBetActions,
        hands: <String, Strategy>{
          'AA': _row(<double>[0.34, 0.33, 0.33], reach: 0.05),
        },
      ),
    ]);
    final hands = derivePlayable(source).nodes[1].hands;
    // No matching RFI for the 3000 open: the reach stays as the chart had it.
    expect(hands['AA']!.reachable, isTrue);
    expect(hands['AA']!.reach, 0.05);
  });

  test('unrelated spots keep their reaches and the source is untouched', () {
    final source = _pack(<Spot>[
      _node(
        id: 'bb-vs-sb-3000',
        actor: 'BB',
        scenario: 'Facing open',
        history: const [
          ('CO', 'fold', 0),
          ('BTN', 'fold', 0),
          ('SB', 'raise', 3000),
        ],
        actions: _openActions,
        hands: <String, Strategy>{
          'AA': _row(<double>[0.95, 0.04, 0.01], reach: 0.25),
        },
      ),
    ]);
    final derived = derivePlayable(source);

    // The facing-open reach is unrelated to any opening chart: untouched.
    expect(derived.nodes.single.hands['AA']!.reach, 0.25);
    // File text, digest and metadata carry over unchanged.
    expect(derived.raw, 'raw');
    expect(derived.digest, 'digest');
    expect(derived.id, 'test-pack');
    expect(derived.revision, 1);
    expect(derived.source['attribution'], 'test');
    // The source pack keeps its original doubles.
    expect(source.nodes.single.hands['AA']!.p, <double>[0.95, 0.04, 0.01]);
    expect(source.nodes.single.hands['AA']!.reach, 0.25);
    expect(source.nodes.single.hands['AA']!.reachable, isTrue);
  });
}
