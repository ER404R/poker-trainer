import 'dart:convert';

import 'model.dart';

/// Test fixture only: artificial action-index patterns for exercising the
/// importer and trainer in tests. Not generated from a chart, not intended
/// to resemble a poker strategy.
String syntheticPack({int depth = 100}) {
  if (depth != 100 && depth != 200) throw ArgumentError.value(depth);
  const seats = ['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB'];
  final nodes = <Map<String, Object>>[];
  const fold = {'id': 'fold'};
  const call = {'id': 'call'};
  const shove = {'id': 'allIn'};
  Map<String, Object> raise(int bb) => {'id': 'raise', 'toMbb': bb * 1000};
  List<Object> f(String seat) => [seat, 'fold', 0];
  List<Object> r(String seat, int bb) => [seat, 'raise', bb * 1000];

  void node(
    String id,
    String actor,
    List<List<Object>> history,
    List<Map<String, Object>> actions,
  ) {
    final rows = <String, Object>{};
    for (final (i, hand) in hands.indexed) {
      if (id == 'co-rfi' && depth == 100) {
        rows[hand.name] = {
          'p': [hand.fold, hand.raise],
          if (hand.foldEv != null) 'evBb': [hand.foldEv, hand.raiseEv],
          'reach': 1,
        };
        continue;
      }
      if (!id.endsWith('rfi') && i == 168) {
        rows[hand.name] = {'unreachable': true};
        continue;
      }
      final n = actions.length;
      final offset = i + nodes.length + depth ~/ 100;
      final p = List.filled(n, 0.0);
      p[offset % n] = 1;
      if (offset % 4 == 0) {
        p[offset % n] = 0.7;
        p[(offset + 1) % n] = 0.3;
      }
      rows[hand.name] = {
        'p': p,
        if (i % 9 != 0) 'evBb': [for (final x in p) x > 0 ? 0 : -0.1],
        if (id.endsWith('rfi')) 'reach': 1,
      };
    }
    nodes.add({
      'id': id,
      'actor': actor,
      'history': history,
      'actions': actions,
      'hands': rows,
    });
  }

  for (final seat in seats.take(5)) {
    node(
      '${seat.toLowerCase()}-rfi',
      seat,
      [...seats.takeWhile((s) => s != seat).map(f)],
      [
        fold,
        if (seat == 'SB') {'id': 'complete'},
        raise(3),
      ],
    );
  }
  final blinds = seats.take(4).map(f).toList();
  node(
    'option',
    'BB',
    [
      ...blinds,
      ['SB', 'complete', 1000],
    ],
    [
      {'id': 'check'},
      raise(3),
    ],
  );
  node('bb-sb', 'BB', [...blinds, r('SB', 3)], [fold, call, raise(9)]);
  final co = [f('UTG'), f('HJ'), r('CO', 3)];
  node('btn-co', 'BTN', co, [fold, call, raise(9)]);
  final bb = [...co, f('BTN'), f('SB')];
  node('bb-co', 'BB', bb, [fold, call, raise(12), raise(14)]);
  final caller = [
    ...co,
    ['BTN', 'call', 3000],
    f('SB'),
  ];
  node('overcall', 'BB', caller, [fold, call, raise(12)]);
  final squeeze = [...caller, r('BB', 12)];
  node('squeezed', 'CO', squeeze, [fold, call, raise(30)]);
  node('caller', 'BTN', [...squeeze, f('CO')], [fold, call, shove]);
  final threeBet = [...co, r('BTN', 9)];
  node('cold-four', 'SB', threeBet, [fold, raise(25)]);
  final back = [...threeBet, f('SB'), f('BB')];
  node('vs-three', 'CO', back, [fold, call, raise(24), shove]);
  final fourBet = [...back, r('CO', 24)];
  node('vs-four', 'BTN', fourBet, [fold, call, raise(50), shove]);
  node('vs-five', 'CO', [...fourBet, r('BTN', 50)], [fold, call, shove]);
  node(
    'vs-shove',
    'CO',
    [
      ...fourBet,
      ['BTN', 'allIn', depth * 1000],
    ],
    [fold, call],
  );

  return jsonEncode({
    'schemaVersion': 1,
    'packId': 'synthetic-6-$depth',
    'revision': 2,
    'status': 'demo',
    'source': {
      'name': 'synthetic',
      'family': 'synthetic-v1',
      'solverVersion': null,
      'precisionBb': null,
      'redistributable': true,
    },
    'seats': seats,
    'stackMbb': depth * 1000,
    'blindsMbb': [500, 1000],
    'anteMbb': 0,
    'openToMbb': 3000,
    'rake': {'percent': 0, 'capMbb': 0, 'rule': 'none', 'dropMbb': 0},
    'tree': 'Artificial pattern · restricted betting tree',
    'nodes': nodes,
  });
}
