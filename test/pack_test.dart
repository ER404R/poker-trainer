// Milestone 2 unit tests for the pure-Dart pack validator (spec §7).
// Fixtures live in fixtures/ and the exact spec §7 example is
// fixtures/partial.json.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/betting.dart';
import 'package:poker_trainer/packs/pack.dart';

String fixtureRaw() => File('fixtures/partial.json').readAsStringSync();

Map<String, dynamic> fixtureMap() =>
    jsonDecode(fixtureRaw()) as Map<String, dynamic>;

String packJson(void Function(Map<String, dynamic> m) edit) {
  final Map<String, dynamic> m = fixtureMap();
  edit(m);
  return jsonEncode(m);
}

Matcher throwsPath(String fragment) => throwsA(
  predicate((Object e) => e is FormatException && e.message.contains(fragment)),
);

const String _ranks = 'AKQJT98765432';

List<String> allHandClasses() {
  final List<String> out = <String>[];
  for (int i = 0; i < 13; i++) {
    out.add('${_ranks[i]}${_ranks[i]}');
  }
  for (int i = 0; i < 13; i++) {
    for (int j = i + 1; j < 13; j++) {
      out.add('${_ranks[i]}${_ranks[j]}s');
      out.add('${_ranks[i]}${_ranks[j]}o');
    }
  }
  return out;
}

void main() {
  test('maxPackBytes is 8 MiB', () {
    expect(maxPackBytes, 8 * 1024 * 1024);
  });

  test('validates the exact spec §7 fixture', () {
    final String raw = fixtureRaw();
    final Pack pack = validatePack(raw);
    expect(pack.raw, raw);
    expect(pack.id, 'demo-6-100');
    expect(pack.key, 'demo-6-100@1');
    expect(pack.demo, isTrue);
    expect(pack.status, 'demo');
    expect(pack.revision, 1);
    expect(pack.stackMbb, 100000);
    expect(pack.seats, <String>['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB']);
    expect(pack.tree, 'Synthetic RFI only');
    expect(pack.precisionBb, isNull);
    expect(pack.rake.percent, 0);
    expect(pack.rake.rule, 'none');
    expect(pack.source['name'], 'synthetic');
    expect(pack.digest, sha256.convert(utf8.encode(raw)).toString());

    expect(pack.nodes, hasLength(1));
    final Spot node = pack.nodes.single;
    expect(node.id, 'co-rfi');
    expect(node.actor, 'CO');
    expect(node.history, <(String, String, int)>[
      ('UTG', 'fold', 0),
      ('HJ', 'fold', 0),
    ]);
    expect(node.actions, <(String, int?)>[('fold', null), ('raise', 3000)]);
    // Only the provided rows exist; missing rows are never folds.
    expect(node.hands.keys, <String>['K7s']);
    final Strategy k7 = node.hands['K7s']!;
    expect(k7.p, <double>[0.7, 0.3]);
    expect(k7.evBb, <double>[0, 0]);
    expect(k7.reach, 1);
    expect(k7.reachable, isTrue);
    expect(node.state, isA<BettingState>());

    expect(
      pack.warnings,
      contains(
        'source is not marked redistributable or personalBackup; '
        'it will be omitted from backups unless permitted',
      ),
    );
    expect(
      pack.verificationGaps,
      contains('demo/synthetic data: not verified strategy content'),
    );
    // Metadata and coverage gaps are checked regardless of self-declared
    // status, so the bare demo fixture reports its missing fields too.
    expect(pack.verificationGaps, contains('source/attribution missing'));
    expect(pack.verificationGaps, contains('source/permittedUse missing'));
    expect(
      pack.verificationGaps,
      contains('source/settings/openToMbb must be 3000'),
    );
    expect(
      pack.verificationGaps,
      contains('source/validationRecord missing or empty'),
    );
    expect(
      pack.verificationGaps,
      contains(
        'node co-rfi: 1/169 class rows present (explicit unreachable rows count)',
      ),
    );
  });

  test('rejects oversized packs gracefully', () {
    final String big = packJson(
      (Map<String, dynamic> m) => m['tree'] = 'x' * (9 * 1024 * 1024),
    );
    expect(() => validatePack(big), throwsPath('limit is 8388608'));
  });

  test('rejects unsupported schema versions', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          m['schemaVersion'] = 2;
        }),
      ),
      throwsPath('schemaVersion'),
    );
  });

  test('restricts pack and node id charsets', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          m['packId'] = 'demo 6';
        }),
      ),
      throwsPath('packId'),
    );
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          (m['nodes'] as List<dynamic>).first['id'] = 'co rfi';
        }),
      ),
      throwsPath('nodes/0/id'),
    );
  });

  test('rejects bad revision and status', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          m['revision'] = 0;
        }),
      ),
      throwsPath('revision'),
    );
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          m['status'] = 'beta';
        }),
      ),
      throwsPath('status'),
    );
  });

  test('requires canonical seats for the table size', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          m['seats'] = <String>['CO', 'BTN', 'SB', 'BB', 'UTG', 'HJ'];
        }),
      ),
      throwsPath('seats/'),
    );
  });

  test('rejects off-spec stack sizes', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          m['stackMbb'] = 150000;
        }),
      ),
      throwsPath('stackMbb'),
    );
  });

  test('rejects duplicate node ids', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final List<dynamic> nodes = m['nodes'] as List<dynamic>;
          nodes.add(nodes[0]);
        }),
      ),
      throwsPath('duplicate node id'),
    );
  });

  test('rejects invalid hand classes', () {
    for (final String bad in <String>[
      'AKx',
      'k7s',
      'A3',
      'A1s',
      'AAA',
      'KAo',
      '7Ks',
    ]) {
      expect(
        () => validatePack(
          packJson((Map<String, dynamic> m) {
            final Map<String, dynamic> hands =
                (m['nodes'] as List<dynamic>).first['hands']
                    as Map<String, dynamic>;
            hands[bad] = <String, dynamic>{
              'p': <double>[0.5, 0.5],
            };
          }),
        ),
        throwsPath('hands/$bad'),
        reason: bad,
      );
    }
  });

  test('rejects mismatched p lengths and bad sums', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> row =
              ((m['nodes'] as List<dynamic>).first['hands']
                      as Map<String, dynamic>)['K7s']
                  as Map<String, dynamic>;
          row['p'] = <double>[0.5, 0.2, 0.3];
        }),
      ),
      throwsPath('hands/K7s/p'),
    );
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> row =
              ((m['nodes'] as List<dynamic>).first['hands']
                      as Map<String, dynamic>)['K7s']
                  as Map<String, dynamic>;
          row['p'] = <double>[0.5, 0.6];
        }),
      ),
      throwsPath('outside 0.0001 of one'),
    );
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> row =
              ((m['nodes'] as List<dynamic>).first['hands']
                      as Map<String, dynamic>)['K7s']
                  as Map<String, dynamic>;
          row['p'] = <double>[-0.1, 1.1];
        }),
      ),
      throwsPath('non-negative'),
    );
  });

  test('normalizes rounding only inside tolerance', () {
    final Pack pack = validatePack(
      packJson((Map<String, dynamic> m) {
        final Map<String, dynamic> row =
            ((m['nodes'] as List<dynamic>).first['hands']
                    as Map<String, dynamic>)['K7s']
                as Map<String, dynamic>;
        row['p'] = <double>[0.50005, 0.5];
      }),
    );
    final List<double> p = pack.nodes.single.hands['K7s']!.p;
    expect(p.reduce((double a, double b) => a + b), closeTo(1.0, 1e-9));
    expect(p, <Matcher>[closeTo(0.5, 1e-9), closeTo(0.5, 1e-9)]);
    expect(
      pack.warnings,
      contains('probability sums normalized within the 0.0001 tolerance'),
    );
  });

  test('rejects nonfinite numbers', () {
    // 1e999 parses to Infinity, which JSON text can express.
    final String raw = fixtureRaw().replaceFirst(
      '"p":[0.7,0.3]',
      '"p":[1e999,0]',
    );
    expect(() => validatePack(raw), throwsPath('finite'));
  });

  test('allows missing action EV only via absence or null', () {
    final Pack absent = validatePack(
      packJson((Map<String, dynamic> m) {
        final Map<String, dynamic> row =
            ((m['nodes'] as List<dynamic>).first['hands']
                    as Map<String, dynamic>)['K7s']
                as Map<String, dynamic>;
        row.remove('evBb');
      }),
    );
    expect(absent.nodes.single.hands['K7s']!.evBb, isNull);

    final Pack nulled = validatePack(
      packJson((Map<String, dynamic> m) {
        final Map<String, dynamic> row =
            ((m['nodes'] as List<dynamic>).first['hands']
                    as Map<String, dynamic>)['K7s']
                as Map<String, dynamic>;
        row['evBb'] = null;
      }),
    );
    expect(nulled.nodes.single.hands['K7s']!.evBb, isNull);

    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> row =
              ((m['nodes'] as List<dynamic>).first['hands']
                      as Map<String, dynamic>)['K7s']
                  as Map<String, dynamic>;
          row['evBb'] = <double>[0, 0, 0];
        }),
      ),
      throwsPath('hands/K7s/evBb'),
    );
  });

  test('explicit unreachable markers', () {
    final Pack pack = validatePack(
      packJson((Map<String, dynamic> m) {
        final Map<String, dynamic> hands =
            (m['nodes'] as List<dynamic>).first['hands']
                as Map<String, dynamic>;
        hands['AKo'] = <String, dynamic>{'unreachable': true};
        hands['T9s'] = <String, dynamic>{'reach': 0};
      }),
    );
    final Map<String, Strategy> hands = pack.nodes.single.hands;
    expect(hands['AKo']!.reachable, isFalse);
    expect(hands['AKo']!.p, isEmpty);
    expect(hands['T9s']!.reachable, isFalse);
    expect(hands['T9s']!.reach, 0);

    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> hands =
              (m['nodes'] as List<dynamic>).first['hands']
                  as Map<String, dynamic>;
          hands['AKo'] = <String, dynamic>{
            'unreachable': true,
            'p': <double>[1, 0],
          };
        }),
      ),
      throwsPath('must not carry'),
    );
  });

  test('backup permission requires redistributable or personalBackup', () {
    final Pack shared = validatePack(
      packJson((Map<String, dynamic> m) {
        (m['source'] as Map<String, dynamic>)['redistributable'] = true;
      }),
    );
    expect(
      shared.warnings.any((String w) => w.contains('omitted from backups')),
      isFalse,
    );
    final Pack personal = validatePack(
      packJson((Map<String, dynamic> m) {
        (m['source'] as Map<String, dynamic>)['personalBackup'] = true;
      }),
    );
    expect(
      personal.warnings.any((String w) => w.contains('omitted from backups')),
      isFalse,
    );
    final Pack none = validatePack(fixtureRaw());
    expect(
      none.warnings.any((String w) => w.contains('omitted from backups')),
      isTrue,
    );
  });

  test('metadata and class-row gaps apply regardless of status', () {
    final Pack pack = validatePack(
      packJson((Map<String, dynamic> m) {
        m['status'] = 'unverified';
      }),
    );
    // The self-declared flag is never trusted and never gates the checks.
    for (final String field in kRequiredSourceFields) {
      if (field == 'name') continue; // fixture names the synthetic source
      expect(
        pack.verificationGaps,
        contains('source/$field missing'),
        reason: field,
      );
    }
    expect(
      pack.verificationGaps,
      contains('source/settings/openToMbb must be 3000'),
    );
    expect(
      pack.verificationGaps,
      contains('source/settings/flatCallCapMbb must be a non-negative integer'),
    );
    expect(
      pack.verificationGaps,
      contains('source/validationRecord missing or empty'),
    );
    expect(
      pack.verificationGaps,
      contains(
        'node co-rfi: 1/169 class rows present (explicit unreachable rows count)',
      ),
    );
    expect(
      pack.verificationGaps,
      contains('demo/synthetic data: not verified strategy content'),
    );
  });

  test('complete metadata and 169 rows leave no gaps', () {
    final Pack pack = validatePack(
      packJson((Map<String, dynamic> m) {
        m['status'] = 'unverified';
        final Map<String, dynamic> source = m['source'] as Map<String, dynamic>;
        source['name'] = 'acme-solver';
        source['attribution'] = 'Acme Solver Ltd';
        source['permittedUse'] = 'personal study';
        source['exportDate'] = '2026-01-01T00:00:00Z';
        source['solverBuild'] = 'build-42';
        source['settings'] = <String, dynamic>{
          'openToMbb': 3000,
          'flatCallCapMbb': 0,
        };
        source['postflopModel'] = 'none (preflop only)';
        source['evConvention'] = 'bb, unrounded';
        source['qualityNotes'] = 'checked against export';
        source['validationRecord'] = <String, dynamic>{
          'by': 'erik',
          'at': '2026-01-02',
        };
        source['redistributable'] = true;
        final Map<String, dynamic> hands =
            (m['nodes'] as List<dynamic>).first['hands']
                as Map<String, dynamic>;
        for (final String cls in allHandClasses()) {
          hands[cls] = cls == 'K7s'
              ? <String, dynamic>{
                  'p': <double>[0.7, 0.3],
                  'evBb': <double>[0, 0],
                  'reach': 1,
                }
              : <String, dynamic>{'unreachable': true};
        }
      }),
    );
    expect(pack.nodes.single.hands, hasLength(169));
    expect(pack.verificationGaps, isEmpty);
  });

  test('rejects unknown actor and actors folded in history', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          (m['nodes'] as List<dynamic>).first['actor'] = 'K';
        }),
      ),
      throwsPath('nodes/0/actor'),
    );
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> node =
              (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
          node['history'] = <List<dynamic>>[
            <dynamic>['UTG', 'fold', 0],
            <dynamic>['CO', 'fold', 0],
          ];
        }),
      ),
      throwsPath('nodes/0'),
    );
  });

  test('raise sizing rules', () {
    // Duplicate raise targets are rejected.
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> node =
              (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
          node['actions'] = <Map<String, dynamic>>[
            <String, dynamic>{'id': 'fold'},
            <String, dynamic>{'id': 'raise', 'toMbb': 3000},
            <String, dynamic>{'id': 'raise', 'toMbb': 3000},
          ];
          final Map<String, dynamic> row =
              ((node['hands'] as Map<String, dynamic>)['K7s'])
                  as Map<String, dynamic>;
          row['p'] = <double>[0.34, 0.33, 0.33];
          row['evBb'] = <double>[0, 0, 0];
        }),
      ),
      throwsPath('duplicate raise target'),
    );
    // Distinct raise sizes are allowed (a 3-bet node after an open and call).
    final Pack pack = validatePack(
      packJson((Map<String, dynamic> m) {
        final Map<String, dynamic> node =
            (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
        node['history'] = <List<dynamic>>[
          <dynamic>['UTG', 'raise', 3000],
          <dynamic>['HJ', 'fold', 0],
          <dynamic>['CO', 'call', 3000],
        ];
        node['actor'] = 'BTN';
        node['actions'] = <Map<String, dynamic>>[
          <String, dynamic>{'id': 'fold'},
          <String, dynamic>{'id': 'raise', 'toMbb': 9000},
          <String, dynamic>{'id': 'raise', 'toMbb': 12000},
        ];
        final Map<String, dynamic> row =
            ((node['hands'] as Map<String, dynamic>)['K7s'])
                as Map<String, dynamic>;
        row['p'] = <double>[0.34, 0.33, 0.33];
        row['evBb'] = <double>[0, 0, 0];
      }),
    );
    expect(pack.nodes.single.actions, hasLength(3));
    // Raise without a size is rejected.
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> node =
              (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
          node['actions'] = <Map<String, dynamic>>[
            <String, dynamic>{'id': 'fold'},
            <String, dynamic>{'id': 'raise'},
          ];
          final Map<String, dynamic> row =
              ((node['hands'] as Map<String, dynamic>)['K7s'])
                  as Map<String, dynamic>;
          row['p'] = <double>[0.5, 0.5];
          row['evBb'] = <double>[0, 0];
        }),
      ),
      throwsPath('toMbb'),
    );
  });

  test('key follows packId@revision and digest follows content', () {
    final Pack a = validatePack(fixtureRaw());
    final Pack b = validatePack(
      packJson((Map<String, dynamic> m) {
        m['revision'] = 2;
        m['tree'] = 'Synthetic RFI plus calls';
      }),
    );
    expect(a.key, 'demo-6-100@1');
    expect(b.key, 'demo-6-100@2');
    expect(a.digest, isNot(b.digest));
    expect(validatePack(fixtureRaw()).digest, a.digest);
  });

  test('call, complete and allIn accept explicit correct sizes', () {
    // A correct explicit call size is allowed.
    final Pack callOk = validatePack(
      packJson((Map<String, dynamic> m) {
        final Map<String, dynamic> node =
            (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
        node['history'] = <List<dynamic>>[
          <dynamic>['UTG', 'raise', 3000],
          <dynamic>['HJ', 'fold', 0],
          <dynamic>['CO', 'call', 3000],
        ];
        node['actor'] = 'BTN';
        node['actions'] = <Map<String, dynamic>>[
          <String, dynamic>{'id': 'fold'},
          <String, dynamic>{'id': 'call', 'toMbb': 3000},
        ];
        final Map<String, dynamic> row =
            ((node['hands'] as Map<String, dynamic>)['K7s'])
                as Map<String, dynamic>;
        row['p'] = <double>[0.5, 0.5];
        row['evBb'] = <double>[0, 0];
      }),
    );
    expect(callOk.nodes.single.actions, hasLength(2));

    // A wrong explicit call size is rejected by the engine.
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> node =
              (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
          node['history'] = <List<dynamic>>[
            <dynamic>['UTG', 'raise', 3000],
            <dynamic>['HJ', 'fold', 0],
            <dynamic>['CO', 'call', 3000],
          ];
          node['actor'] = 'BTN';
          node['actions'] = <Map<String, dynamic>>[
            <String, dynamic>{'id': 'fold'},
            <String, dynamic>{'id': 'call', 'toMbb': 2500},
          ];
          final Map<String, dynamic> row =
              ((node['hands'] as Map<String, dynamic>)['K7s'])
                  as Map<String, dynamic>;
          row['p'] = <double>[0.5, 0.5];
          row['evBb'] = <double>[0, 0];
        }),
      ),
      throwsPath('nodes/0'),
    );

    // allIn may carry the full-stack size explicitly.
    final Pack allInOk = validatePack(
      packJson((Map<String, dynamic> m) {
        final Map<String, dynamic> node =
            (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
        node['history'] = <List<dynamic>>[
          <dynamic>['UTG', 'raise', 3000],
          <dynamic>['HJ', 'fold', 0],
        ];
        node['actor'] = 'CO';
        node['actions'] = <Map<String, dynamic>>[
          <String, dynamic>{'id': 'fold'},
          <String, dynamic>{'id': 'call', 'toMbb': 3000},
          <String, dynamic>{'id': 'allIn', 'toMbb': 100000},
        ];
        final Map<String, dynamic> row =
            ((node['hands'] as Map<String, dynamic>)['K7s'])
                as Map<String, dynamic>;
        row['p'] = <double>[0.34, 0.33, 0.33];
        row['evBb'] = <double>[0, 0, 0];
      }),
    );
    expect(allInOk.nodes.single.actions, hasLength(3));

    // A wrong allIn size is rejected.
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> node =
              (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
          node['history'] = <List<dynamic>>[
            <dynamic>['UTG', 'raise', 3000],
            <dynamic>['HJ', 'fold', 0],
          ];
          node['actor'] = 'CO';
          node['actions'] = <Map<String, dynamic>>[
            <String, dynamic>{'id': 'fold'},
            <String, dynamic>{'id': 'call', 'toMbb': 3000},
            <String, dynamic>{'id': 'allIn', 'toMbb': 50000},
          ];
          final Map<String, dynamic> row =
              ((node['hands'] as Map<String, dynamic>)['K7s'])
                  as Map<String, dynamic>;
          row['p'] = <double>[0.34, 0.33, 0.33];
          row['evBb'] = <double>[0, 0, 0];
        }),
      ),
      throwsPath('nodes/0'),
    );

    // The SB completion may carry the explicit big-blind size; hero is BB.
    final Pack completeOk = validatePack(
      packJson((Map<String, dynamic> m) {
        final Map<String, dynamic> node =
            (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
        node['history'] = <List<dynamic>>[
          <dynamic>['UTG', 'fold', 0],
          <dynamic>['HJ', 'fold', 0],
          <dynamic>['CO', 'fold', 0],
          <dynamic>['BTN', 'fold', 0],
          <dynamic>['SB', 'complete', 1000],
        ];
        node['actor'] = 'BB';
        node['actions'] = <Map<String, dynamic>>[
          <String, dynamic>{'id': 'check'},
          <String, dynamic>{'id': 'raise', 'toMbb': 3000},
        ];
        final Map<String, dynamic> row =
            ((node['hands'] as Map<String, dynamic>)['K7s'])
                as Map<String, dynamic>;
        row['p'] = <double>[0.5, 0.5];
        row['evBb'] = <double>[0, 0];
      }),
    );
    expect(completeOk.nodes.single.actions, hasLength(2));

    // A wrong completion size in history is rejected.
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> node =
              (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
          node['history'] = <List<dynamic>>[
            <dynamic>['UTG', 'fold', 0],
            <dynamic>['HJ', 'fold', 0],
            <dynamic>['CO', 'fold', 0],
            <dynamic>['BTN', 'fold', 0],
            <dynamic>['SB', 'complete', 500],
          ];
          node['actor'] = 'BB';
          node['actions'] = <Map<String, dynamic>>[
            <String, dynamic>{'id': 'check'},
            <String, dynamic>{'id': 'raise', 'toMbb': 3000},
          ];
          final Map<String, dynamic> row =
              ((node['hands'] as Map<String, dynamic>)['K7s'])
                  as Map<String, dynamic>;
          row['p'] = <double>[0.5, 0.5];
          row['evBb'] = <double>[0, 0];
        }),
      ),
      throwsPath('nodes/0'),
    );
  });

  test('fold and check take no size', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> node =
              (m['nodes'] as List<dynamic>).first as Map<String, dynamic>;
          node['actions'] = <Map<String, dynamic>>[
            <String, dynamic>{'id': 'fold', 'toMbb': 3000},
          ];
          final Map<String, dynamic> row =
              ((node['hands'] as Map<String, dynamic>)['K7s'])
                  as Map<String, dynamic>;
          row['p'] = <double>[1];
          row['evBb'] = <double>[0];
        }),
      ),
      throwsPath('takes no size'),
    );
  });

  test('rejects unreachable true with positive reach', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          final Map<String, dynamic> hands =
              (m['nodes'] as List<dynamic>).first['hands']
                  as Map<String, dynamic>;
          hands['AKo'] = <String, dynamic>{'unreachable': true, 'reach': 0.5};
        }),
      ),
      throwsPath('positive reach'),
    );
  });

  test('requires the hands container', () {
    expect(
      () => validatePack(
        packJson((Map<String, dynamic> m) {
          (m['nodes'] as List<dynamic>).first.remove('hands');
        }),
      ),
      throwsPath('nodes/0/hands'),
    );
  });

  test('settings and validation record gaps', () {
    final Pack pack = validatePack(
      packJson((Map<String, dynamic> m) {
        final Map<String, dynamic> source = m['source'] as Map<String, dynamic>;
        source['settings'] = <String, dynamic>{
          'openToMbb': 2500,
          'flatCallCapMbb': -5,
        };
        source['validationRecord'] = '   ';
      }),
    );
    expect(
      pack.verificationGaps,
      contains('source/settings/openToMbb must be 3000'),
    );
    expect(
      pack.verificationGaps,
      contains('source/settings/flatCallCapMbb must be a non-negative integer'),
    );
    expect(
      pack.verificationGaps,
      contains('source/validationRecord missing or empty'),
    );
  });
}
