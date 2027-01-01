// Run from the project root. Only the resulting Python file is needed on
// the GPU machine. No copy of the app, private charts or Flutter required.
import 'dart:convert';
import 'dart:io';

import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/playable.dart';

const pin = 'eb3496c8b2cbf376e142d60da10cbaea31c05b74';
const source = 'assets/bundled/gtopen-6-100-nfnd-0-0-r2.json';

// Curated, not distribution-weighted. Suits can be relabelled in the app.
const boards = [
  'Ks7d2c',
  'JsTs8d',
  '7s6d5s',
  'AsQd4c',
  '9h9c2s',
  'Ac7d2s',
  'Ah5h3d',
  'AdKd8s',
  'AsJhTs',
  'Ac6c6d',
  'KhJh8c',
  'KcQsTd',
  'Ks9s4s',
  'Kd5h4d',
  'KcKh6s',
  'QhJc4s',
  'Qd9d3c',
  'Qc8h5s',
  'Qh7h2h',
  'QsQd8s',
  'Jh8d3c',
  'Jc9c4s',
  'Js7h6d',
  'Jd5c5s',
  'JcTc9c',
  'Th9d8s',
  'Td8d6s',
  'Ts5c2h',
  'TcTs3d',
  'Tc7c4c',
  '9s8d7h',
  '9h7h5d',
  '9c6s2c',
  '9d8d7d',
  '8s8d3c',
  '8h7c4s',
  '8s5d2c',
  '8c6c3s',
  '7d5h3d',
  '7c7h6h',
  '6d5s4c',
  '6s4s2d',
  '5c4c3c',
  '5s5c2c',
  '4d3h2s',
  'AdAs4h',
  'Ah9h4h',
  'KsQc3s',
  'QcTs9h',
  '8d8h8s',
];

String range(Spot spot, String action) {
  final i = spot.actions.indexWhere((a) => a.$1 == action);
  final weights = [
    for (final h in spot.hands.entries)
      if (h.value.reachable && h.value.p[i] > 0)
        '${h.key}:${h.value.p[i].clamp(0, 1)}',
  ];
  if (weights.isEmpty) throw StateError('Empty ${spot.id} $action');
  return weights.join(',');
}

Map<String, dynamic> matchup(Pack pack, String opener, String caller) {
  final names = [opener, caller];
  // Postflop order starts in the small blind rather than UTG.
  final order = ['SB', 'BB', ...pack.seats.take(4)];
  names.sort((a, b) => order.indexOf(a).compareTo(order.indexOf(b)));
  final ranges = {
    opener: range(
      pack.nodes.singleWhere((s) => s.id == '$opener-rfi'),
      'raise',
    ),
    caller: range(
      pack.nodes.singleWhere((s) => s.id == '$caller-vs-$opener-3000'),
      'call',
    ),
  };
  final dead =
      (names.contains('SB') ? 0 : 50) + (names.contains('BB') ? 0 : 100);
  final sizes = [
    for (final bets in [
      [33, 75, 125],
      [75],
      [75],
    ])
      {
        'bet': [
          for (final b in bets) {'PotPct': b},
        ],
        'raise': [
          {'PotPct': 60},
        ],
        'donk': <int>[],
      },
  ];
  return {
    'opener': opener,
    'caller': caller,
    'oop': names.first,
    'ip': names.last,
    'config': {
      'range_oop': ranges[names.first],
      'range_ip': ranges[names.last],
      'tree': {
        'starting_pot': 600 + dead,
        'effective_stack': 9700,
        'rake_pct': 0,
        'rake_cap': 0,
        'oop': sizes,
        'ip': sizes,
        'allin_threshold': 0.85,
        'add_allin': false,
        'max_raises': 1,
      },
    },
  };
}

void main() {
  final pack = derivePlayable(validatePack(File(source).readAsStringSync()));
  final matchups = [
    for (final (i, seat) in pack.seats.indexed)
      for (final caller in pack.seats.skip(i + 1)) matchup(pack, seat, caller),
  ];
  // First three form a small, playable CPU starter pack.
  final jobs = <List<int>>[
    [13, 0],
    [10, 1],
    [2, 2],
  ];
  for (var b = 0; b < boards.length; b++) {
    for (var m = 0; m < matchups.length; m++) {
      if (!jobs.take(3).any((j) => j.first == m && j.last == b)) {
        jobs.add([m, b]);
      }
    }
  }
  if (matchups.length != 15 ||
      boards.toSet().length != 50 ||
      jobs.length != 750) {
    throw StateError('Invalid postflop schedule');
  }
  final dir = Directory('private')..createSync(recursive: true);
  final exporter =
      '''
${File('tool/postflop/solve.rs').readAsStringSync()}
#[allow(dead_code)]
mod exporter {
${File('tool/postflop/export.rs').readAsStringSync()}
}
''';
  final runner = File('tool/postflop/runner.py').readAsStringSync();
  final output = File('${dir.path}/generate_flops.py');
  output.writeAsStringSync('''#!/usr/bin/env python3
# Generated with dart run tool/postflop/assemble.dart. Transfer this file alone.
# GTOpen, Apache-2.0. Bundled 6-max 100 BB no-rake r2 ranges, simplified at 20%.
# CachyOS: working nvidia-smi, git, Python 3, Rust/Cargo >=1.98, C build tools.
# For CUDA runtime compilation without the full toolkit:
# python3 -m pip install --target "\$HOME/.local/cuda-nvrtc" nvidia-cuda-nvrtc-cu12
# Run: python3 generate_flops.py  (Ctrl+C, repeat in the same folder to resume)
# Return: flop-work/postflop-v1.tar.gz after all 750 solves.
import json
PIN = '$pin'
EXPORT_RS = ${jsonEncode(exporter)}
_pairs = json.loads(r"""${jsonEncode(matchups)}""")
_boards = ${jsonEncode(boards)}
INPUTS = [dict(_pairs[m], config=dict(_pairs[m]['config'], board=_boards[b]))
          for m,b in ${jsonEncode(jobs)}]
$runner
''');
  stdout.writeln(output.path);
}
