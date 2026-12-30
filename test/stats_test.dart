import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/stats.dart';
import 'package:poker_trainer/study/types.dart';

/// Small synthetic pack: one CO RFI node with fold/raise-3BB and three hand
/// rows — a pure raise with EV (AA), a 70/30 mix with EV (K7s, spec §7 row)
/// and a pure fold without EV (55). Missing rows (e.g. 27o) are unknown.
Pack _pack({String status = 'unverified', String id = 'test-4'}) =>
    validatePack(
      jsonEncode(<String, dynamic>{
        'schemaVersion': 1,
        'packId': id,
        'revision': 1,
        'status': status,
        'seats': <String>['CO', 'BTN', 'SB', 'BB'],
        'stackMbb': 100000,
        'blindsMbb': <int>[500, 1000],
        'openToMbb': 3000,
        'source': <String, dynamic>{
          'name': 'synthetic',
          'attribution': 'test fixture',
          'exportDate': '2026-12-01',
          'solverBuild': 'test-1',
          'postflopModel': 'none',
          'evConvention': 'test',
          'qualityNotes': 'synthetic test data',
          'permittedUse': 'personal study',
          'validationRecord': 'manual check',
          'redistributable': true,
        },
        'rake': <String, dynamic>{
          'percent': 0,
          'capMbb': 0,
          'rule': 'none',
          'dropMbb': 0,
        },
        'tree': 'Synthetic test tree',
        'nodes': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'co-rfi',
            'history': <List<dynamic>>[],
            'actor': 'CO',
            'actions': <Map<String, dynamic>>[
              <String, dynamic>{'id': 'fold'},
              <String, dynamic>{'id': 'raise', 'toMbb': 3000},
            ],
            'hands': <String, dynamic>{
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
              // Supported raise with a large EV gap: a contradiction flag.
              'TT': <String, dynamic>{
                'p': <double>[0, 1],
                'evBb': <double>[0, -5],
              },
            },
          },
        ],
      }),
    );

Prompt _prompt(String hand, {Mode mode = Mode.test, int ticket = 0}) => Prompt(
  node: 'co-rfi',
  hand: hand,
  first: 'A♠',
  second: 'A♦',
  reason: 'test',
  ticket: ticket,
  mode: mode,
);

Run _run({
  required int id,
  required List<Prompt> prompts,
  required List<Attempt> answers,
  Mode mode = Mode.test,
  bool finished = true,
}) => Run(
  id: id,
  seed: 1,
  index: id,
  mode: mode,
  started: DateTime.utc(2026, 12, 1, 10),
  finished: finished,
  prompts: prompts,
  answers: answers,
  profile: 'test-4@1',
);

void main() {
  final pack = _pack();

  Run mixedRun() => _run(
    id: 1,
    prompts: <Prompt>[
      _prompt('AA'),
      _prompt('K7s'),
      _prompt('55'),
      _prompt('AA'),
      _prompt('K7s'),
      _prompt('27o'), // missing row: unknown, never a fold.
    ],
    answers: <Attempt>[
      Attempt(choice: 1), // supported raise.
      Attempt(choice: 1, sure: true), // supported mix, never wrong.
      Attempt(choice: 1, sure: true), // unsupported, no EV: mistake.
      Attempt(status: 'skipped'),
      Attempt(status: 'timeout'),
      Attempt(choice: 1), // unknown reference.
    ],
  );

  group('statsFor', () {
    test('counts graded, supported, mistakes, skipped, timeout, unknown', () {
      final stats = statsFor(mixedRun(), pack);
      expect(stats.total, 6);
      expect(stats.graded, 3); // Missing rows do not inflate the denominator.
      expect(stats.choices, 3);
      expect(stats.supported, 2);
      expect(stats.mistakes, 1);
      expect(stats.skipped, 1);
      expect(stats.timedOut, 1);
      expect(stats.unknown, 1); // only the missing 27o row.
      expect(stats.confidentMistakes, 1);
      // Spec §6: a rare supported action is never wrong for being rare.
      expect(stats.mistakes, 1);
    });

    test('split estimates are not unknown and score separately', () {
      final run = _run(
        id: 10,
        prompts: <Prompt>[_prompt('K7s', mode: Mode.frequency)],
        answers: <Attempt>[
          Attempt(split: <double>[0.5, 0.5]),
        ],
      );
      final stats = statsFor(run, pack);
      expect(stats.unknown, 0);
      expect(stats.choices, 0);
      expect(stats.splitCount, 1);
      expect(stats.meanScore, closeTo(80, 1e-9)); // 70/30 vs 50/50 scores 80.
      expect(stats.mistakes, 1); // below the review cut of 90.
    });

    test('rng tickets grade separately from strategy knowledge', () {
      // Ticket 12 falls in the 70% fold band of the 70/30 K7s mix.
      final prompt = _prompt('K7s', mode: Mode.rng, ticket: 12);
      final wrong = _run(
        id: 11,
        mode: Mode.rng,
        prompts: <Prompt>[prompt],
        answers: <Attempt>[Attempt(choice: 1)],
      );
      final wrongStats = statsFor(wrong, pack);
      expect(wrongStats.supported, 1); // the action itself is supported.
      expect(wrongStats.rngCount, 1);
      expect(wrongStats.rngCorrect, 0);
      expect(wrongStats.mistakes, 1); // execution error only.
      final right = _run(
        id: 12,
        mode: Mode.rng,
        prompts: <Prompt>[prompt],
        answers: <Attempt>[Attempt(choice: 0)],
      );
      final rightStats = statsFor(right, pack);
      expect(rightStats.rngCorrect, 1);
      expect(rightStats.mistakes, 0);
    });

    test('unsure correct excludes unknown and contradictions', () {
      final run = _run(
        id: 13,
        prompts: <Prompt>[_prompt('TT'), _prompt('27o')],
        answers: <Attempt>[
          Attempt(choice: 1, sure: false), // contradiction: excluded.
          Attempt(choice: 1, sure: false), // unknown reference: excluded.
        ],
      );
      final stats = statsFor(run, pack);
      expect(stats.contradictions, 1);
      expect(stats.unknown, 1);
      expect(stats.mistakes, 0);
      expect(stats.unsureCorrect, 0);
    });

    test(
      'mean loss covers only attempts with EV; coverage shown beside it',
      () {
        final stats = statsFor(mixedRun(), pack);
        expect(stats.evKnown, 2);
        expect(stats.meanLoss, 0);
        expect(stats.evCoverage, closeTo(2 / 3, 1e-9));
      },
    );

    test('mean loss stays null when no EV is available', () {
      final run = _run(
        id: 2,
        prompts: <Prompt>[_prompt('55')],
        answers: <Attempt>[Attempt(choice: 0)],
      );
      final stats = statsFor(run, pack);
      expect(stats.meanLoss, isNull);
      expect(stats.evKnown, 0);
    });

    test('assisted attempts are reported separately', () {
      final run = _run(
        id: 3,
        prompts: <Prompt>[_prompt('AA')],
        answers: <Attempt>[Attempt(choice: 1, assisted: true)],
      );
      final stats = statsFor(run, pack);
      expect(stats.assisted, 1);
      expect(stats.supported, 1);
    });

    test('demo runs never enter personal statistics', () {
      final demo = _pack(status: 'demo', id: 'demo-4');
      final runs = <Run>[mixedRun()];
      expect(personalRuns(runs, demo), isEmpty);
      expect(personalRuns(runs, pack), runs);
    });
  });

  group('breakdown', () {
    test('hand family groups carry numerator and denominator', () {
      final groups = {
        for (final g in breakdown(mixedRun(), pack, BreakdownDimension.family))
          g.label: g,
      };
      expect(groups['Pairs']!.graded, 2); // AA and 55.
      expect(groups['Pairs']!.mistakes, 1); // the 55 raise.
      expect(groups['Other suited']!.graded, 1);
      expect(groups['Other suited']!.mistakes, 0);
      expect(groups.containsKey('Other offsuit'), isFalse);
      expect(groups['Pairs']!.ranked, isFalse); // under 10 samples.
    });

    test('position groups use the acting seat of the node', () {
      final groups = breakdown(mixedRun(), pack, BreakdownDimension.position);
      expect(groups.single.label, 'CO');
    });
  });

  group('review filter and retry', () {
    test('mistakes filter selects only triggered attempts', () {
      final outcomes = reviewOutcomes(mixedRun(), pack, const ReviewFilter());
      expect(outcomes.map((o) => o.index).toList(), <int>[2]);
    });

    test('notes and bookmarks filter independently', () {
      final run = _run(
        id: 4,
        prompts: <Prompt>[_prompt('AA'), _prompt('K7s')],
        answers: <Attempt>[
          Attempt(choice: 1, note: 'watch the jam range'),
          Attempt(choice: 1, bookmarked: true),
        ],
      );
      expect(
        reviewOutcomes(
          run,
          pack,
          const ReviewFilter(mistakes: false, notes: true),
        ).map((o) => o.index),
        <int>[0],
      );
      expect(
        reviewOutcomes(
          run,
          pack,
          const ReviewFilter(mistakes: false, bookmarks: true),
        ).map((o) => o.index),
        <int>[1],
      );
    });

    test('retry set returns prompts without any prior answer data', () {
      final prompts = retryPrompts(
        mixedRun(),
        pack,
        const ReviewFilter(mistakes: true),
      );
      expect(prompts.map((p) => p.hand).toList(), <String>['55']);
    });
  });

  group('tendencies and recurrences', () {
    test(
      'tendencies dedupe same prompt per day and compare observed vs expected',
      () {
        final runs = <Run>[
          _run(
            id: 5,
            prompts: <Prompt>[_prompt('K7s'), _prompt('K7s')],
            answers: <Attempt>[
              Attempt(choice: 0, date: '2026-12-01'),
              Attempt(
                choice: 1,
                date: '2026-12-01',
              ), // same prompt/day: skipped.
            ],
          ),
        ];
        final t = tendencies(runs, pack).single;
        expect(t.samples, 1); // first attempt per prompt per day only.
        expect(t.observedShares['fold'], 1.0);
        expect(t.expectedShares['fold'], closeTo(0.7, 1e-9));
        expect(t.expectedShares['raise'], closeTo(0.3, 1e-9));
        expect(t.labeled, isFalse);
        expect(t.dominantAction, isNull); // withheld below 30 samples.
      },
    );

    test('tendencies exclude assisted, rng, frequency, repair and splits', () {
      final runs = <Run>[
        _run(
          id: 14,
          mode: Mode.rng,
          prompts: <Prompt>[_prompt('K7s', mode: Mode.rng, ticket: 12)],
          answers: <Attempt>[Attempt(choice: 0, date: '2026-12-02')],
        ),
        _run(
          id: 15,
          prompts: <Prompt>[_prompt('K7s')],
          answers: <Attempt>[Attempt(choice: 0, assisted: true)],
        ),
        _run(
          id: 16,
          prompts: <Prompt>[_prompt('K7s', mode: Mode.frequency)],
          answers: <Attempt>[
            Attempt(split: <double>[0.7, 0.3]),
          ],
        ),
        _run(
          id: 17,
          mode: Mode.repair,
          prompts: <Prompt>[_prompt('K7s')],
          answers: <Attempt>[Attempt(choice: 0)],
        ),
      ];
      expect(tendencies(runs, pack), isEmpty);
    });

    test('recurrences list hands mistaken in multiple sessions', () {
      final runs = <Run>[
        _run(
          id: 6,
          prompts: <Prompt>[_prompt('55')],
          answers: <Attempt>[Attempt(choice: 1)],
        ),
        _run(
          id: 7,
          prompts: <Prompt>[_prompt('55')],
          answers: <Attempt>[Attempt(choice: 1)],
        ),
        _run(
          id: 8,
          prompts: <Prompt>[_prompt('AA')],
          answers: <Attempt>[Attempt(choice: 1)],
        ),
      ];
      final rec = recurrences(runs, pack);
      expect(rec.single.hand, '55');
      expect(rec.single.runIds, <int>[6, 7]);
      expect(rec.single.recurring, isTrue);
    });
  });

  group('mode separation', () {
    test('mode labels exist for every mode and runs keep their mode', () {
      for (final mode in Mode.values) {
        expect(modeName(mode), isNotEmpty);
      }
      final run = _run(
        id: 9,
        mode: Mode.frequency,
        prompts: <Prompt>[_prompt('K7s', mode: Mode.frequency)],
        answers: <Attempt>[
          Attempt(split: <double>[0.7, 0.3], sure: true),
        ],
      );
      expect(run.mode, Mode.frequency);
      final stats = statsFor(run, pack);
      expect(stats.choices, 0);
      expect(stats.splitCount, 1);
      expect(stats.unknown, 0);
      expect(stats.meanScore, closeTo(100, 1e-9));
    });
  });
}
