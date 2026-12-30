import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/betting.dart';

const _seats6 = <String>['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB'];
const _stack = 100000; // 100 BB

FormatException _err(void Function() body) {
  try {
    body();
  } on FormatException catch (e) {
    return e;
  }
  fail('expected FormatException');
}

List<(String, String, int)> _h(List<List<String>> rows) =>
    rows.map((r) => (r[0], r[1], int.parse(r[2]))).toList();

List<(String, int?)> _a(List<(String, int?)> rows) => rows;

void main() {
  group('seatsFor', () {
    test('4–9 in preflop action order per spec §3', () {
      expect(seatsFor(4), <String>['CO', 'BTN', 'SB', 'BB']);
      expect(seatsFor(5), <String>['HJ', 'CO', 'BTN', 'SB', 'BB']);
      expect(seatsFor(6), <String>['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB']);
      expect(seatsFor(7), <String>['UTG', 'LJ', 'HJ', 'CO', 'BTN', 'SB', 'BB']);
      expect(seatsFor(8), <String>[
        'UTG',
        'UTG+1',
        'LJ',
        'HJ',
        'CO',
        'BTN',
        'SB',
        'BB',
      ]);
      expect(seatsFor(9), <String>[
        'UTG',
        'UTG+1',
        'UTG+2',
        'LJ',
        'HJ',
        'CO',
        'BTN',
        'SB',
        'BB',
      ]);
    });

    test('rejects counts outside 4–9', () {
      expect(() => seatsFor(3), throwsFormatException);
      expect(() => seatsFor(10), throwsFormatException);
    });
  });

  group('scenarios', () {
    test('top-level and class consts expose the ten spec labels', () {
      expect(scenarios, <String>[
        'RFI',
        'Facing open',
        'Facing 3-bet',
        'Open + call',
        'Squeeze response',
        'Cold 4-bet',
        'Facing 4-bet',
        'Facing 5-bet',
        'All-in',
        'Blind option',
      ]);
      expect(BettingState.scenarios, scenarios);
      expect(scenarios.toSet(), hasLength(10));
    });
  });

  group('profile validation', () {
    test('seats must be the exact canonical order', () {
      final e = _err(
        () => replay(
          seats: <String>['HJ', 'UTG', 'CO', 'BTN', 'SB', 'BB'],
          stackMbb: _stack,
          history: [],
          actor: 'UTG',
          actions: [('fold', null)],
        ),
      );
      expect(e.source, 'seats');
    });

    test('stack must be 100000 or 200000', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: 150000,
          history: [],
          actor: 'UTG',
          actions: [('fold', null)],
        ),
      );
      expect(e.source, 'stackMbb');
      final st = replay(
        seats: _seats6,
        stackMbb: 200000,
        history: [],
        actor: 'UTG',
        actions: [('fold', null), ('raise', 3000)],
      );
      expect(st.scenario, 'RFI');
    });

    test('unknown actor throws with path actor', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: [],
          actor: 'UTG+1',
          actions: [('fold', null)],
        ),
      );
      expect(e.source, 'actor');
    });
  });

  group('spec BB calculations (§10)', () {
    test('CO opens to 3, BTN calls, SB folds: BB sees 7.5 BB, owes 2 BB', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'fold', '0'],
          ['HJ', 'fold', '0'],
          ['CO', 'raise', '3000'],
          ['BTN', 'call', '3000'],
          ['SB', 'fold', '0'],
        ]),
        actor: 'BB',
        actions: _a([('fold', null), ('call', null), ('raise', 12000)]),
      );
      expect(st.potMbb, 7500);
      expect(st.callMbb, 2000);
      // Single open plus caller, folds in between.
      expect(st.scenario, 'Open + call');
      expect(st.folded, <String>{'UTG', 'HJ', 'SB'});
      expect(st.pending, <String>['BB']);
      expect(st.lastRaiseMbb, 2000);
      expect(st.contributions['CO'], 3000);
      expect(st.contributions['BTN'], 3000);
      expect(st.contributions['SB'], 500);
      expect(st.contributions['BB'], 1000);
      // A raise to 12 BB costs 11 more.
      expect(12000 - st.contributions['BB']!, 11000);
    });

    test('BTN folds instead: BB sees 4.5 BB, owes 2 BB', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'fold', '0'],
          ['HJ', 'fold', '0'],
          ['CO', 'raise', '3000'],
          ['BTN', 'fold', '0'],
          ['SB', 'fold', '0'],
        ]),
        actor: 'BB',
        actions: _a([('fold', null), ('raise', 12000)]),
      );
      expect(st.potMbb, 4500);
      expect(st.callMbb, 2000);
      expect(st.scenario, 'Facing open');
    });
  });

  group('RFI, blind option and limps', () {
    test('empty history, actor UTG is RFI', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: [],
        actor: 'UTG',
        actions: _a([('fold', null), ('raise', 3000)]),
      );
      expect(st.scenario, 'RFI');
      expect(st.potMbb, 1500);
      expect(st.callMbb, 1000);
      expect(st.lastRaiseMbb, 0);
      expect(st.pending, _seats6);
    });

    test('SB unopened is RFI with the completion available', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'fold', '0'],
          ['HJ', 'fold', '0'],
          ['CO', 'fold', '0'],
          ['BTN', 'fold', '0'],
        ]),
        actor: 'SB',
        actions: _a([('fold', null), ('complete', null), ('raise', 3000)]),
      );
      expect(st.scenario, 'RFI');
      expect(st.callMbb, 500);
    });

    test('BB after the SB completion is the blind option', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'fold', '0'],
          ['HJ', 'fold', '0'],
          ['CO', 'fold', '0'],
          ['BTN', 'fold', '0'],
          ['SB', 'complete', '1000'],
        ]),
        actor: 'BB',
        actions: _a([('check', null), ('raise', 3000)]),
      );
      expect(st.scenario, 'Blind option');
      expect(st.potMbb, 2000);
      expect(st.callMbb, 0);
      expect(st.pending, <String>['BB']);
    });

    test('no limp: only the SB may complete an unopened pot', () {
      final e1 = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'call', '1000'],
          ]),
          actor: 'HJ',
          actions: _a([('fold', null)]),
        ),
      );
      expect(e1.source, 'history[0]');
      final e2 = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: [],
          actor: 'UTG',
          actions: _a([('call', null)]),
        ),
      );
      expect(e2.source, 'actions[0]');
    });

    test('complete only unopened, never responding to an open', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3000'],
            ['HJ', 'fold', '0'],
            ['CO', 'fold', '0'],
            ['BTN', 'fold', '0'],
            ['SB', 'complete', '3000'],
          ]),
          actor: 'BB',
          actions: _a([('fold', null)]),
        ),
      );
      expect(e.source, 'history[4]');
    });

    test('no all-in RFI', () {
      final e1 = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'allIn', '100000'],
          ]),
          actor: 'HJ',
          actions: _a([('fold', null)]),
        ),
      );
      expect(e1.source, 'history[0]');
      final e2 = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: [],
          actor: 'UTG',
          actions: _a([('allIn', null)]),
        ),
      );
      expect(e2.source, 'actions[0]');
    });
  });

  group('turn order and closed betting', () {
    test('out-of-turn history throws with history[i]', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['HJ', 'fold', '0'],
          ]),
          actor: 'CO',
          actions: _a([('fold', null)]),
        ),
      );
      expect(e.source, 'history[0]');
    });

    test('the opening raise must be exactly to 3000', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3500'],
          ]),
          actor: 'HJ',
          actions: _a([('fold', null)]),
        ),
      );
      expect(e.source, 'history[0]');
    });

    test('minimum raise enforced; full-stack raise excepted', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3000'],
            ['HJ', 'raise', '4000'],
          ]),
          actor: 'CO',
          actions: _a([('fold', null)]),
        ),
      );
      expect(e.source, 'history[1]');
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'raise', '3000'],
          ['HJ', 'allIn', '100000'],
        ]),
        actor: 'CO',
        actions: _a([('fold', null), ('allIn', null)]),
      );
      expect(st.scenario, 'All-in');
      expect(st.lastRaiseMbb, 97000);
    });

    test('raise caps at the stack', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '100001'],
          ]),
          actor: 'HJ',
          actions: _a([('fold', null)]),
        ),
      );
      expect(e.source, 'history[0]');
    });

    test('no artificial raise cap: five raises by two players is legal', () {
      final st = replay(
        seats: _seats6,
        stackMbb: 200000,
        history: _h([
          ['UTG', 'fold', '0'],
          ['HJ', 'fold', '0'],
          ['CO', 'raise', '3000'],
          ['BTN', 'raise', '9000'],
          ['SB', 'fold', '0'],
          ['BB', 'fold', '0'],
          ['CO', 'raise', '24000'],
          ['BTN', 'raise', '150000'],
        ]),
        actor: 'CO',
        actions: _a([('fold', null)]),
      );
      expect(st.scenario, 'Facing 5-bet');
      expect(st.lastRaiseMbb, 126000);
    });

    test('closed betting is not a decision', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3000'],
            ['HJ', 'call', '3000'],
            ['CO', 'call', '3000'],
            ['BTN', 'fold', '0'],
            ['SB', 'fold', '0'],
            ['BB', 'fold', '0'],
          ]),
          actor: 'UTG',
          actions: _a([('check', null)]),
        ),
      );
      expect(e.source, 'actor');
    });

    test('history may not continue after closed betting', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3000'],
            ['HJ', 'call', '3000'],
            ['CO', 'call', '3000'],
            ['BTN', 'fold', '0'],
            ['SB', 'fold', '0'],
            ['BB', 'fold', '0'],
            ['UTG', 'raise', '6000'],
          ]),
          actor: 'UTG',
          actions: _a([('fold', null)]),
        ),
      );
      expect(e.source, 'history[6]');
    });

    test('history ends when everyone has folded', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'fold', '0'],
            ['HJ', 'fold', '0'],
            ['CO', 'fold', '0'],
            ['BTN', 'fold', '0'],
            ['SB', 'fold', '0'],
            ['BB', 'fold', '0'],
          ]),
          actor: 'UTG',
          actions: _a([('fold', null)]),
        ),
      );
      expect(e.source, 'history[5]');
    });
  });

  group('voluntary participants', () {
    test('a fourth voluntary raise in history is rejected', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3000'],
            ['HJ', 'call', '3000'],
            ['CO', 'call', '3000'],
            ['BTN', 'raise', '12000'],
          ]),
          actor: 'SB',
          actions: _a([('fold', null)]),
        ),
      );
      expect(e.source, 'history[3]');
    });

    test('a fourth voluntary call in the choices is rejected', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3000'],
            ['HJ', 'call', '3000'],
            ['CO', 'call', '3000'],
          ]),
          actor: 'BTN',
          actions: _a([('fold', null), ('call', null)]),
        ),
      );
      expect(e.source, 'actions[1]');
    });

    test('a third participant may enter with a raise', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'raise', '3000'],
          ['HJ', 'call', '3000'],
          ['CO', 'fold', '0'],
          ['BTN', 'fold', '0'],
          ['SB', 'fold', '0'],
        ]),
        actor: 'BB',
        actions: _a([('fold', null), ('raise', 12000)]),
      );
      expect(st.scenario, 'Open + call');
      expect(st.callMbb, 2000);
    });
  });

  group('node action choices', () {
    test('raise requires toMbb; allIn derives it', () {
      final e = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: [],
          actor: 'UTG',
          actions: _a([('raise', null)]),
        ),
      );
      expect(e.source, 'actions[0]');
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'raise', '3000'],
        ]),
        actor: 'HJ',
        actions: _a([('fold', null), ('allIn', null)]),
      );
      expect(st.scenario, 'Facing open');
      final e2 = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3000'],
          ]),
          actor: 'HJ',
          actions: _a([('allIn', 50000)]),
        ),
      );
      expect(e2.source, 'actions[0]');
    });

    test('duplicate effective choices rejected', () {
      // Raise to the full stack duplicates all-in.
      final e1 = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3000'],
            ['HJ', 'fold', '0'],
          ]),
          actor: 'CO',
          actions: _a([('raise', 100000), ('allIn', null)]),
        ),
      );
      expect(e1.source, 'actions[1]');
      // A call that costs the stack duplicates all-in.
      final e2 = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3000'],
            ['HJ', 'allIn', '100000'],
          ]),
          actor: 'CO',
          actions: _a([('call', null), ('allIn', null)]),
        ),
      );
      expect(e2.source, 'actions[1]');
      // Call and complete are the same choice for the SB.
      final e3 = _err(
        () => replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'fold', '0'],
            ['HJ', 'fold', '0'],
            ['CO', 'fold', '0'],
            ['BTN', 'fold', '0'],
          ]),
          actor: 'SB',
          actions: _a([('call', null), ('complete', null)]),
        ),
      );
      expect(e3.source, 'actions[1]');
    });

    test('raise to the full stack is allowed as the sole such choice', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'raise', '3000'],
          ['HJ', 'fold', '0'],
        ]),
        actor: 'CO',
        actions: _a([('raise', 100000)]),
      );
      expect(st.scenario, 'Facing open');
    });
  });

  group('scenario mapping', () {
    test('open + call', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'raise', '3000'],
          ['HJ', 'call', '3000'],
        ]),
        actor: 'CO',
        actions: _a([('fold', null), ('call', null), ('raise', 10000)]),
      );
      expect(st.scenario, 'Open + call');
      expect(st.pending, <String>['CO', 'BTN', 'SB', 'BB']);
      expect(st.callMbb, 3000);
    });

    test('squeeze response: entered actor, caller before the raise', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'fold', '0'],
          ['HJ', 'fold', '0'],
          ['CO', 'raise', '3000'],
          ['BTN', 'call', '3000'],
          ['SB', 'fold', '0'],
          ['BB', 'raise', '12000'],
        ]),
        actor: 'CO',
        actions: _a([('fold', null), ('call', null), ('raise', 30000)]),
      );
      expect(st.scenario, 'Squeeze response');
      expect(st.lastRaiseMbb, 9000);
      expect(st.callMbb, 9000);
      expect(st.pending, <String>['CO', 'BTN']);
    });

    test('squeeze response survives later folds', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'fold', '0'],
          ['HJ', 'fold', '0'],
          ['CO', 'raise', '3000'],
          ['BTN', 'call', '3000'],
          ['SB', 'fold', '0'],
          ['BB', 'raise', '12000'],
          ['CO', 'fold', '0'],
        ]),
        actor: 'BTN',
        actions: _a([('fold', null), ('call', null), ('allIn', null)]),
      );
      expect(st.scenario, 'Squeeze response');
    });

    test('cold 4-bet: two raises, actor has not volunteered', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'raise', '3000'],
          ['HJ', 'raise', '6000'],
        ]),
        actor: 'CO',
        actions: _a([('fold', null), ('raise', 20000)]),
      );
      expect(st.scenario, 'Cold 4-bet');
    });

    test('facing 3-bet: entered actor, no earlier caller', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'fold', '0'],
          ['HJ', 'fold', '0'],
          ['CO', 'raise', '3000'],
          ['BTN', 'raise', '9000'],
          ['SB', 'fold', '0'],
          ['BB', 'fold', '0'],
        ]),
        actor: 'CO',
        actions: _a([('fold', null), ('call', null), ('raise', 24000)]),
      );
      expect(st.scenario, 'Facing 3-bet');
      expect(st.lastRaiseMbb, 6000);
    });

    test('facing 4-bet', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'fold', '0'],
          ['HJ', 'fold', '0'],
          ['CO', 'raise', '3000'],
          ['BTN', 'raise', '9000'],
          ['SB', 'fold', '0'],
          ['BB', 'fold', '0'],
          ['CO', 'raise', '24000'],
        ]),
        actor: 'BTN',
        actions: _a([('fold', null), ('call', null), ('raise', 50000)]),
      );
      expect(st.scenario, 'Facing 4-bet');
      expect(st.lastRaiseMbb, 15000);
      expect(st.callMbb, 15000);
    });

    test('facing 5-bet', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'fold', '0'],
          ['HJ', 'fold', '0'],
          ['CO', 'raise', '3000'],
          ['BTN', 'raise', '9000'],
          ['SB', 'fold', '0'],
          ['BB', 'fold', '0'],
          ['CO', 'raise', '24000'],
          ['BTN', 'raise', '50000'],
        ]),
        actor: 'CO',
        actions: _a([('fold', null), ('call', null), ('allIn', null)]),
      );
      expect(st.scenario, 'Facing 5-bet');
      expect(st.lastRaiseMbb, 26000);
      expect(st.callMbb, 26000);
    });

    test('any prior all-in is the All-in scenario', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'raise', '3000'],
          ['HJ', 'allIn', '100000'],
        ]),
        actor: 'CO',
        actions: _a([('fold', null), ('allIn', null)]),
      );
      expect(st.scenario, 'All-in');
      expect(st.potMbb, 104500);
      expect(st.pending, <String>['CO', 'BTN', 'SB', 'BB', 'UTG']);
    });

    for (final action in ['allIn', 'raise']) {
      test('short shove ($action) preserves the last full raise', () {
        final st = replay(
          seats: _seats6,
          stackMbb: _stack,
          history: _h([
            ['UTG', 'raise', '3000'],
            ['HJ', 'raise', '97000'],
            ['CO', action, '100000'],
          ]),
          actor: 'BTN',
          actions: _a([('fold', null)]),
        );
        expect(st.lastRaiseMbb, 94000);
        expect(st.scenario, 'All-in');
        expect(st.callMbb, 100000);
      });
    }

    test('pending is rotated to start with the actor', () {
      final st = replay(
        seats: _seats6,
        stackMbb: _stack,
        history: _h([
          ['UTG', 'raise', '3000'],
          ['HJ', 'fold', '0'],
          ['CO', 'fold', '0'],
        ]),
        actor: 'BTN',
        actions: _a([('fold', null), ('call', null)]),
      );
      expect(st.pending, <String>['BTN', 'SB', 'BB']);
      expect(st.pending.first, st.actor);
    });
  });

  group('synthetic fixture tree', () {
    for (final depth in [100, 200]) {
      test('syntheticPack($depth) replays and exercises every label', () {
        final raw =
            jsonDecode(syntheticPack(depth: depth)) as Map<String, dynamic>;
        final seats = (raw['seats'] as List).cast<String>();
        final stack = raw['stackMbb'] as int;
        final used = <String>{};
        for (final n in raw['nodes'] as List) {
          final m = n as Map<String, dynamic>;
          final history = (m['history'] as List)
              .map((e) => (e as List))
              .map((e) => (e[0] as String, e[1] as String, e[2] as int))
              .toList();
          final actions = (m['actions'] as List).map((a) {
            final am = a as Map<String, dynamic>;
            return (am['id'] as String, am['toMbb'] as int?);
          }).toList();
          final st = replay(
            seats: seats,
            stackMbb: stack,
            history: history,
            actor: m['actor'] as String,
            actions: actions,
          );
          used.add(st.scenario);
          expect(st.pending.first, m['actor'], reason: '${m['id']}');
        }
        expect(used.toSet(), scenarios.toSet());
      });
    }
  });
}
