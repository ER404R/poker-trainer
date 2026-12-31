// Targeted tests for the position-vs-position chart converter
// (tool/position_ranges.dart): the three supported combinations, the full
// 6-max 35-spot grid, partial charts and structural refusals. Everything is
// synthetic; no real chart data is used. Structural validation only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/pack.dart';

import '../tool/position_ranges.dart';

/// All ordered (earlier, later) seat pairs for the fixed 6-max table.
List<(String, String)> get _pairs => <(String, String)>[
  for (int i = 0; i < kSeats.length; i++)
    for (int j = i + 1; j < kSeats.length; j++) (kSeats[i], kSeats[j]),
];

/// A minimal valid chart header with the given ranges.
Map<String, dynamic> _chart(List<Map<String, dynamic>> ranges) =>
    <String, dynamic>{
      'packId': 'test-chart',
      'revision': 1,
      'source': <String, dynamic>{
        'name': 'synthetic',
        'attribution': 'unit test',
        'permittedUse': 'private',
      },
      'ranges': ranges,
    };

String _json(Map<String, dynamic> chart) => jsonEncode(chart);

/// Builds a chart from [ranges], converts it and returns the validated pack.
Pack _convert(List<Map<String, dynamic>> ranges) =>
    convertPositionRanges(_json(_chart(ranges)));

/// One range entry; omit [defender]/[threeBettor] for an opener-only RFI.
Map<String, dynamic> _range({
  String opener = 'BTN',
  String? defender,
  String? threeBettor,
  Map<String, dynamic>? hands,
}) {
  final Map<String, dynamic> range = <String, dynamic>{
    'opener': opener,
    'hands':
        hands ??
        <String, dynamic>{
          'T9s': <int>[20, 60, 20],
        },
  };
  if (defender != null) range['defender'] = defender;
  if (threeBettor != null) range['threeBettor'] = threeBettor;
  return range;
}

void main() {
  test('converts the example BTN T9s vs BB 3-bet flow', () {
    final Pack pack = _convert(<Map<String, dynamic>>[
      _range(opener: 'BTN', threeBettor: 'BB'),
    ]);
    expect(pack.nodes, hasLength(1));
    final Spot node = pack.nodes.single;
    expect(node.id, 'btn-vs-bb-3bet');
    expect(node.actor, 'BTN');
    expect(node.state.scenario, 'Facing 3-bet');
    expect(node.history, <(String, String, int)>[
      ('UTG', 'fold', 0),
      ('HJ', 'fold', 0),
      ('CO', 'fold', 0),
      ('BTN', 'raise', 3000),
      ('SB', 'fold', 0),
      ('BB', 'raise', 9000),
    ]);
    expect(node.actions, <(String, int?)>[
      ('fold', null),
      ('call', null),
      ('raise', 27000),
    ]);
    // Percentages become probabilities; no EV or reach is invented.
    final Strategy t9s = node.hands['T9s']!;
    expect(t9s.p, <double>[0.2, 0.6, 0.2]);
    expect(t9s.evBb, isNull);
    expect(t9s.reach, isNull);
    expect(t9s.reachable, isTrue);
  });

  test('converts the opener-plus-defender facing-open flow', () {
    final Pack pack = _convert(<Map<String, dynamic>>[
      _range(
        opener: 'CO',
        defender: 'BTN',
        hands: <String, dynamic>{
          'A5s': <int>[50, 25, 25],
        },
      ),
    ]);
    final Spot node = pack.nodes.single;
    expect(node.id, 'co-vs-btn');
    expect(node.actor, 'BTN'); // the defender faces the open
    expect(node.state.scenario, 'Facing open');
    expect(node.history, <(String, String, int)>[
      ('UTG', 'fold', 0),
      ('HJ', 'fold', 0),
      ('CO', 'raise', 3000),
    ]);
    expect(node.actions, <(String, int?)>[
      ('fold', null),
      ('call', null),
      ('raise', 9000),
    ]);
    expect(node.hands['A5s']!.p, <double>[0.5, 0.25, 0.25]);
  });

  test('converts the opener-only RFI flow', () {
    final Pack pack = _convert(<Map<String, dynamic>>[
      _range(
        opener: 'SB',
        hands: <String, dynamic>{
          'K7s': <int>[70, 30],
        },
      ),
    ]);
    final Spot node = pack.nodes.single;
    expect(node.id, 'sb-rfi');
    expect(node.actor, 'SB');
    expect(node.state.scenario, 'RFI');
    expect(node.history, <(String, String, int)>[
      ('UTG', 'fold', 0),
      ('HJ', 'fold', 0),
      ('CO', 'fold', 0),
      ('BTN', 'fold', 0),
    ]);
    expect(node.actions, <(String, int?)>[('fold', null), ('raise', 3000)]);
    expect(node.hands['K7s']!.p, <double>[0.7, 0.3]);
  });

  test('converts the full 6-max 35-spot grid', () {
    final List<Map<String, dynamic>> ranges = <Map<String, dynamic>>[];
    // Opener-only RFI for the five seats that open first in.
    for (final String opener in kOpeningSeats) {
      ranges.add(
        _range(
          opener: opener,
          hands: <String, dynamic>{
            '72o': <int>[50, 50],
          },
        ),
      );
    }
    // Defender facing the open, and opener facing the 3-bet, for all 15 pairs.
    for (final (String opener, String later) in _pairs) {
      ranges.add(
        _range(
          opener: opener,
          defender: later,
          hands: <String, dynamic>{
            '72o': <int>[40, 40, 20],
          },
        ),
      );
      ranges.add(
        _range(
          opener: opener,
          threeBettor: later,
          hands: <String, dynamic>{
            '72o': <int>[30, 50, 20],
          },
        ),
      );
    }
    final Pack pack = _convert(ranges);
    expect(pack.nodes, hasLength(35));

    final Set<String> openers = <String>{};
    final Set<(String, String)> facingOpen = _pairs.toSet();
    final Set<(String, String)> facingThreeBet = _pairs.toSet();
    for (final Spot spot in pack.nodes) {
      final List<(String, String, int)> raises = spot.history
          .where((a) => a.$2 == 'raise')
          .toList();
      switch (spot.state.scenario) {
        case 'RFI':
          expect(spot.actions, <(String, int?)>[
            ('fold', null),
            ('raise', 3000),
          ]);
          expect(raises, isEmpty);
          expect(openers.add(spot.actor), isTrue);
        case 'Facing open':
          expect(raises, hasLength(1));
          expect(raises.single.$3, 3000);
          expect(spot.actions, <(String, int?)>[
            ('fold', null),
            ('call', null),
            ('raise', 9000),
          ]);
          expect(facingOpen.remove((raises.single.$1, spot.actor)), isTrue);
        case 'Facing 3-bet':
          expect(raises, hasLength(2));
          expect(raises.first.$1, spot.actor); // the opener is the actor
          expect(raises.last.$3, 9000); // facing a 9 BB 3-bet
          expect(spot.actions, <(String, int?)>[
            ('fold', null),
            ('call', null),
            ('raise', 27000),
          ]);
          expect(facingThreeBet.remove((spot.actor, raises.last.$1)), isTrue);
        default:
          fail('unexpected scenario ${spot.state.scenario}');
      }
    }
    expect(openers, kOpeningSeats.toSet());
    expect(facingOpen, isEmpty, reason: 'every opener/defender pair covered');
    expect(
      facingThreeBet,
      isEmpty,
      reason: 'every opener/3-bettor pair covered',
    );
  });

  test('partial charts keep only the hands present and add no defaults', () {
    final Pack pack = _convert(<Map<String, dynamic>>[
      _range(
        hands: <String, dynamic>{
          'AA': <int>[10, 90],
          'T9s': <int>[20, 80],
        },
      ),
    ]);
    final Spot node = pack.nodes.single;
    expect(node.hands.keys, <String>['AA', 'T9s']);
    expect(
      node.hands,
      hasLength(2),
    ); // no 169-class defaults, no folds for gaps
  });

  test('output is unverified, non-redistributable and carries no record', () {
    final Pack pack = _convert(<Map<String, dynamic>>[
      _range(
        hands: <String, dynamic>{
          'T9s': <int>[50, 50],
          'AA': <int>[20, 80],
        },
      ),
    ]);
    expect(pack.status, 'unverified');
    expect(pack.demo, isFalse);
    expect(pack.source['redistributable'], isFalse);
    expect(pack.source['personalBackup'], isFalse);
    expect(pack.source.containsKey('validationRecord'), isFalse);
    expect(
      pack.verificationGaps,
      contains('source/validationRecord missing or empty'),
    );
    // Warnings note the omitted backup, never a promotion to verified.
    expect(pack.warnings.join(' '), contains('not marked redistributable'));
  });

  group('refusals', () {
    void refuses(String label, Map<String, dynamic> chart) {
      test('rejects $label', () {
        expect(
          () => convertPositionRanges(_json(chart)),
          throwsFormatException,
        );
      });
    }

    refuses('an unknown top-level field', <String, dynamic>{
      ..._chart(<Map<String, dynamic>>[_range()]),
      'status': 'verified',
    });
    refuses('a verified status field', <String, dynamic>{
      ..._chart(<Map<String, dynamic>>[_range()]),
      'status': 'verified',
    });
    refuses('an unknown source field', <String, dynamic>{
      ..._chart(<Map<String, dynamic>>[_range()]),
      'source': <String, dynamic>{
        'name': 'synthetic',
        'attribution': 'unit test',
        'permittedUse': 'private',
        'validationRecord': 'done',
      },
    });
    refuses('an empty source field', <String, dynamic>{
      ..._chart(<Map<String, dynamic>>[_range()]),
      'source': <String, dynamic>{
        'name': 'synthetic',
        'attribution': '',
        'permittedUse': 'private',
      },
    });
    refuses(
      'an unknown range field',
      _chart(<Map<String, dynamic>>[
        <String, dynamic>{..._range(), 'sizing': 9},
      ]),
    );
    refuses(
      'defender and threeBettor together',
      _chart(<Map<String, dynamic>>[_range(defender: 'BB', threeBettor: 'SB')]),
    );
    refuses(
      'a defender before the opener (wrong order)',
      _chart(<Map<String, dynamic>>[_range(opener: 'BTN', defender: 'HJ')]),
    );
    refuses(
      'a threeBettor before the opener (wrong order)',
      _chart(<Map<String, dynamic>>[_range(opener: 'BTN', threeBettor: 'CO')]),
    );
    refuses(
      'the big blind as opener',
      _chart(<Map<String, dynamic>>[_range(opener: 'BB')]),
    );
    refuses(
      'duplicate spots',
      _chart(<Map<String, dynamic>>[
        _range(opener: 'BTN', defender: 'BB'),
        _range(opener: 'BTN', defender: 'BB'),
      ]),
    );
    refuses(
      'an illegal hand class',
      _chart(<Map<String, dynamic>>[
        _range(
          hands: <String, dynamic>{
            'AK': <int>[50, 50],
          },
        ),
      ]),
    );
    refuses(
      'an unexpected RFI size',
      _chart(<Map<String, dynamic>>[
        _range(
          hands: <String, dynamic>{
            'T9s': <int>[20, 60, 20],
          },
        ),
      ]),
    );
    refuses(
      'an unexpected facing-open size',
      _chart(<Map<String, dynamic>>[
        _range(
          defender: 'BB',
          hands: <String, dynamic>{
            'T9s': <int>[40, 60],
          },
        ),
      ]),
    );
    refuses(
      'a percentage above 100',
      _chart(<Map<String, dynamic>>[
        _range(
          hands: <String, dynamic>{
            'T9s': <int>[150, -50],
          },
        ),
      ]),
    );
    refuses(
      'percentages that do not sum to 100',
      _chart(<Map<String, dynamic>>[
        _range(
          hands: <String, dynamic>{
            'T9s': <int>[50, 40],
          },
        ),
      ]),
    );
    refuses(
      'an empty hand row',
      _chart(<Map<String, dynamic>>[
        _range(hands: <String, dynamic>{'T9s': <int>[]}),
      ]),
    );
    refuses(
      'an empty hands object',
      _chart(<Map<String, dynamic>>[_range(hands: <String, dynamic>{})]),
    );
    refuses('an empty ranges list', _chart(<Map<String, dynamic>>[]));
    refuses('a revision below 1', <String, dynamic>{
      ..._chart(<Map<String, dynamic>>[_range()]),
      'revision': 0,
    });
    refuses('an invalid pack id', <String, dynamic>{
      ..._chart(<Map<String, dynamic>>[_range()]),
      'packId': 'bad id!',
    });
    refuses(
      'an EV/reach object instead of percentages',
      _chart(<Map<String, dynamic>>[
        _range(
          hands: <String, dynamic>{
            'T9s': <String, dynamic>{
              'p': <int>[20, 60, 20],
            },
          },
        ),
      ]),
    );
  });

  test(
    'CLI converts a file, refuses overwrite and enforces the size limit',
    () {
      final Directory dir = Directory.systemTemp.createTempSync(
        'position_ranges',
      );
      addTearDown(() => dir.deleteSync(recursive: true));

      final List<String> outLines = <String>[];
      final List<String> errLines = <String>[];
      // Usage error when the argument count is wrong.
      expect(convertMain(<String>[], out: outLines.add, err: errLines.add), 1);
      expect(errLines.last, contains('usage:'));

      // Missing input file.
      expect(
        convertMain(
          <String>['missing.json', '${dir.path}/out.json'],
          out: outLines.add,
          err: errLines.add,
        ),
        1,
      );
      expect(errLines.last, contains('unreadable file'));

      // Successful conversion writes the pack and reports the spot count.
      final File input = File('${dir.path}/in.json')
        ..writeAsStringSync(
          _json(
            _chart(<Map<String, dynamic>>[
              _range(opener: 'BTN', threeBettor: 'BB'),
            ]),
          ),
        );
      final File output = File('${dir.path}/out.json');
      expect(
        convertMain(
          <String>[input.path, output.path],
          out: outLines.add,
          err: errLines.add,
        ),
        0,
      );
      expect(outLines.last, contains('1 spots converted'));
      final Pack written = validatePack(output.readAsStringSync());
      expect(written.status, 'unverified');
      expect(written.nodes.single.actor, 'BTN');

      // Refuses to overwrite an existing output.
      expect(
        convertMain(
          <String>[input.path, output.path],
          out: outLines.add,
          err: errLines.add,
        ),
        1,
      );
      expect(errLines.last, contains('refusing to overwrite'));

      // An invalid chart fails with a clear message and leaves no output.
      final File bad = File('${dir.path}/bad.json')
        ..writeAsStringSync('{not json');
      final File badOut = File('${dir.path}/bad-out.json');
      expect(
        convertMain(
          <String>[bad.path, badOut.path],
          out: outLines.add,
          err: errLines.add,
        ),
        1,
      );
      expect(errLines.last, contains('invalid chart'));
      expect(badOut.existsSync(), isFalse);

      // Oversized input is rejected before parsing.
      final huge = File('${dir.path}/huge.json').openSync(mode: FileMode.write);
      huge.truncateSync(maxPackBytes + 1);
      huge.closeSync();
      expect(
        convertMain(
          <String>[huge.path, '${dir.path}/huge-out.json'],
          out: outLines.add,
          err: errLines.add,
        ),
        1,
      );
      expect(errLines.last, contains('exceeds 8 MiB'));
    },
  );
}
