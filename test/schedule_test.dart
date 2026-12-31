// Milestone 4 unit tests for the pure-Dart scheduler (spec §5, §6A.D/E/F).
// Worked examples follow spec §6F; packs use status 'unverified' with
// source.name 'fixture' so non-demo synthetic data replays (the catalog
// only offers verified packs in the app).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/classes.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/study/schedule.dart';
import 'package:poker_trainer/study/types.dart';

/// Local calendar day n after 2026-01-01, built through the DateTime
/// constructor so the expectations are timezone/DST independent.
String day(int n) {
  final d = DateTime(2026, 1, 1 + n);
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

String schedJson({
  String packId = 'sched',
  String name = 'fixture',
  String status = 'unverified',
  required List<Map<String, dynamic>> nodes,
}) => jsonEncode(<String, dynamic>{
  'schemaVersion': 1,
  'packId': packId,
  'revision': 1,
  'status': status,
  'seats': <String>['CO', 'BTN', 'SB', 'BB'],
  'stackMbb': 100000,
  'blindsMbb': <int>[500, 1000],
  'openToMbb': 3000,
  'rake': <String, dynamic>{
    'percent': 0,
    'capMbb': 0,
    'rule': 'none',
    'dropMbb': 0,
  },
  'tree': 'Synthetic test tree',
  'source': <String, dynamic>{'name': name, 'family': 'sched-v1'},
  'nodes': nodes,
});

Map<String, dynamic> rfiNode({
  String id = 'co-rfi',
  String actor = 'CO',
  List<List<dynamic>> history = const <List<dynamic>>[],
  required Map<String, dynamic> hands,
}) => <String, dynamic>{
  'id': id,
  'history': history,
  'actor': actor,
  'actions': const <Map<String, dynamic>>[
    <String, dynamic>{'id': 'fold'},
    <String, dynamic>{'id': 'raise', 'toMbb': 3000},
  ],
  'hands': hands,
};

Map<String, dynamic> handRow({
  required double fold,
  required double raise,
  List<double>? ev,
}) => <String, dynamic>{
  'p': <double>[fold, raise],
  'evBb': ?ev,
};

/// Six graded shapes: AA pure fold with a 0.5 BB mistake gap, K7s 70/30 mix,
/// 55 pure fold without EV, QQ 50/50 with a contradiction gap, JJ 50/50 with
/// a supported-mix gap, TT pure raise and 99 pure raise with a 0.005 near tie.
Pack basePack() => validatePack(
  schedJson(
    nodes: <Map<String, dynamic>>[
      rfiNode(
        hands: <String, dynamic>{
          'AA': handRow(fold: 1, raise: 0, ev: <double>[0, -0.5]),
          'K7s': handRow(fold: 0.7, raise: 0.3, ev: <double>[0, 0]),
          '55': handRow(fold: 1, raise: 0),
          'QQ': handRow(fold: 0.5, raise: 0.5, ev: <double>[-0.5, 0]),
          'JJ': handRow(fold: 0.5, raise: 0.5, ev: <double>[0, -0.5]),
          'TT': handRow(fold: 0, raise: 1, ev: <double>[-0.1, 0]),
          '99': handRow(fold: 0, raise: 1, ev: <double>[0.005, 0]),
        },
      ),
    ],
  ),
);

Prompt mkPrompt({
  String node = 'co-rfi',
  required String hand,
  Mode mode = Mode.drill,
  int ticket = 0,
}) {
  final deal = holdings(hand).first;
  return Prompt(
    node: node,
    hand: hand,
    first: deal.$1,
    second: deal.$2,
    ticket: ticket,
    mode: mode,
    reason: 'test',
  );
}

Attempt mkAttempt({
  int? choice,
  List<double>? split,
  bool? sure,
  bool assisted = false,
  String status = 'answered',
  String date = '2026-01-01',
}) => Attempt(
  choice: choice,
  split: split,
  sure: sure,
  assisted: assisted,
  status: status,
  date: date,
);

Run mkRun({
  required int id,
  required String date,
  required List<Prompt> prompts,
  required List<Attempt> answers,
  String profile = 'sched@1',
  bool finished = true,
  Mode runMode = Mode.drill,
}) => Run(
  id: id,
  profile: profile,
  seed: 1,
  started: DateTime.parse(date),
  mode: runMode,
  prompts: prompts,
  answers: answers,
  index: answers.length,
  finished: finished,
);

/// One prompt/answer pair on [date] for [hand], finished, pinned to the pack.
Run pairRun({
  required int id,
  required String date,
  required String hand,
  int? choice,
  List<double>? split,
  bool? sure,
  bool assisted = false,
  String status = 'answered',
  String node = 'co-rfi',
  Mode mode = Mode.drill,
  int ticket = 0,
  String profile = 'sched@1',
  bool finished = true,
  String? answerDate,
}) => mkRun(
  id: id,
  date: date,
  profile: profile,
  finished: finished,
  prompts: <Prompt>[
    mkPrompt(node: node, hand: hand, mode: mode, ticket: ticket),
  ],
  answers: <Attempt>[
    mkAttempt(
      choice: choice,
      split: split,
      sure: sure,
      assisted: assisted,
      status: status,
      date: answerDate ?? date,
    ),
  ],
);

CardState cardOf(Schedule s, String hand, [String exercise = kDecision]) =>
    s.cards.singleWhere((c) => c.hand == hand && c.exercise == exercise);

List<String> sig(List<Prompt> ps) => [
  for (final p in ps)
    '${p.key}|${p.mode.name}|${p.reason}|${p.ticket}|${p.first}${p.second}',
];

void main() {
  group('replay and spaced repetition (spec §5, §6A.D, §6F)', () {
    test('the §6F worked example: error, repair, ladder, retained', () {
      final pack = basePack();
      final runs = <Run>[
        pairRun(id: 1, date: day(0), hand: 'AA', choice: 1, sure: true),
        pairRun(id: 2, date: day(0), hand: 'AA', choice: 0),
        pairRun(id: 3, date: day(1), hand: 'AA', choice: 0),
        pairRun(id: 4, date: day(4), hand: 'AA', choice: 0),
        pairRun(id: 5, date: day(11), hand: 'AA', choice: 0),
      ];
      // Confident error day 0: a one-day review.
      final s0 = schedule(pack, runs.take(1).toList(), day(0));
      expect(cardOf(s0, 'AA').due, day(1));
      expect(cardOf(s0, 'AA').interval, 1);
      expect(cardOf(s0, 'AA').streak, 0);
      expect(cardOf(s0, 'AA').confident, isTrue);
      // The correct repair the same day never clears the scheduled review.
      final s0b = schedule(pack, runs.take(2).toList(), day(0));
      expect(cardOf(s0b, 'AA').due, day(1));
      expect(s0b.correctedToday, 1);
      // Success on the due date advances to three days.
      final s1 = schedule(pack, runs.take(3).toList(), day(1));
      expect(cardOf(s1, 'AA').due, day(4));
      expect(cardOf(s1, 'AA').interval, 3);
      expect(s1.rememberedLater, 1);
      // Success on day 4 schedules day 11; not yet retained (gap < 7).
      final s4 = schedule(pack, runs.take(4).toList(), day(4));
      expect(cardOf(s4, 'AA').due, day(11));
      expect(cardOf(s4, 'AA').interval, 7);
      expect(cardOf(s4, 'AA').streak, 2);
      expect(cardOf(s4, 'AA').retained, isFalse);
      // Success on day 11 earns retained status and continues at 14 days.
      final s = schedule(pack, runs, day(11));
      expect(cardOf(s, 'AA').retained, isTrue);
      expect(cardOf(s, 'AA').due, day(25));
      expect(cardOf(s, 'AA').interval, 14);
      expect(cardOf(s, 'AA').streak, 3);
      expect(s.retained, 1);
      expect(s.correctedToday, 0);
      expect(s.rememberedLater, 1);
      expect(s.activeDays, 4);
      expect(s.due, isEmpty); // day 25 is beyond today.
    });

    test('a focused retry never serves a scheduled review', () {
      final result = schedule(basePack(), [
        pairRun(id: 1, date: day(0), hand: 'AA', choice: 1),
        mkRun(
          id: 2,
          date: day(1),
          runMode: Mode.repair,
          prompts: [mkPrompt(node: 'co-rfi', hand: 'AA')],
          answers: [mkAttempt(choice: 0, date: day(1))],
        ),
      ], day(1));
      expect(result.due.single.hand, 'AA');
      expect(result.rememberedLater, 0);
    });

    test('the §6F miss variant: a miss on day 11 schedules day 12', () {
      final pack = basePack();
      final runs = <Run>[
        pairRun(id: 1, date: day(0), hand: 'AA', choice: 1, sure: true),
        pairRun(id: 2, date: day(0), hand: 'AA', choice: 0),
        pairRun(id: 3, date: day(1), hand: 'AA', choice: 0),
        pairRun(id: 4, date: day(4), hand: 'AA', choice: 0),
        pairRun(id: 5, date: day(11), hand: 'AA', choice: 1),
      ];
      final s = schedule(pack, runs, day(11));
      expect(cardOf(s, 'AA').due, day(12));
      expect(cardOf(s, 'AA').streak, 0);
      expect(cardOf(s, 'AA').retained, isFalse);
      expect(cardOf(s, 'AA').interval, 1);
    });

    test('a first success on a new card starts at one day', () {
      final s = schedule(basePack(), <Run>[
        pairRun(id: 1, date: day(0), hand: 'AA', choice: 0),
      ], day(0));
      expect(cardOf(s, 'AA').due, day(1));
      expect(cardOf(s, 'AA').interval, 1);
      expect(cardOf(s, 'AA').streak, 1);
      expect(cardOf(s, 'AA').retained, isFalse);
      expect(s.correctedToday, 0);
      expect(s.rememberedLater, 0);
    });

    test('a premature retry leaves the due date unchanged', () {
      final s = schedule(basePack(), <Run>[
        pairRun(id: 1, date: day(0), hand: 'AA', choice: 0),
        pairRun(id: 2, date: day(0), hand: 'AA', choice: 0),
      ], day(0));
      expect(cardOf(s, 'AA').due, day(1));
      expect(cardOf(s, 'AA').streak, 1); // cannot advance twice the same day.
    });

    test('day arithmetic survives month ends, year ends and DST', () {
      final pack = basePack();
      // Month end and year end.
      final me = schedule(pack, <Run>[
        pairRun(id: 1, date: '2026-01-31', hand: 'AA', choice: 1),
      ], '2026-01-31');
      expect(cardOf(me, 'AA').due, '2026-02-01');
      final ye = schedule(pack, <Run>[
        pairRun(id: 1, date: '2026-12-31', hand: 'AA', choice: 1),
      ], '2026-12-31');
      expect(cardOf(ye, 'AA').due, '2027-01-01');
      // The EU DST switch (2026-03-29): a 23-hour day cannot shift a day.
      final dst = schedule(pack, <Run>[
        pairRun(id: 1, date: '2026-03-28', hand: 'AA', choice: 1),
      ], '2026-03-28');
      expect(cardOf(dst, 'AA').due, '2026-03-29');
      final dst2 = schedule(pack, <Run>[
        pairRun(id: 1, date: '2026-03-28', hand: 'AA', choice: 1),
        pairRun(id: 2, date: '2026-03-29', hand: 'AA', choice: 0),
      ], '2026-03-29');
      expect(cardOf(dst2, 'AA').due, '2026-04-01'); // 29 + 3 calendar days.
    });

    test('only finished runs pinned to this pack replay', () {
      final pack = basePack();
      final s = schedule(pack, <Run>[
        pairRun(id: 1, date: day(0), hand: 'AA', choice: 0),
        pairRun(id: 2, date: day(0), hand: 'AA', choice: 1, profile: 'other@1'),
        pairRun(id: 3, date: day(0), hand: 'AA', choice: 1, finished: false),
        pairRun(id: 4, date: day(0), hand: '55', choice: 0, node: 'missing'),
      ], day(0));
      expect(s.cards, hasLength(1));
      expect(cardOf(s, 'AA').streak, 1);
      expect(s.activeDays, 1);
    });

    test('an empty answer date falls back to the run start day', () {
      final s = schedule(basePack(), <Run>[
        pairRun(id: 1, date: day(0), hand: 'AA', choice: 1, answerDate: ''),
      ], day(0));
      expect(cardOf(s, 'AA').due, day(1));
    });

    test('demo and synthetic packs never produce adaptive state', () {
      final demo = validatePack(syntheticPack(depth: 100));
      final s = schedule(demo, <Run>[], day(0));
      expect(s.cards, isEmpty);
      expect(s.due, isEmpty);
      expect(s.weak, isEmpty);
      expect(s.correctedToday, 0);
      expect(s.rememberedLater, 0);
      expect(s.retained, 0);
      expect(s.activeDays, 0);
      // Labelled demo drills still deal; no weakness or retention appears.
      expect(s.daily(1), hasLength(kDailySize));

      final synth = validatePack(
        schedJson(
          name: 'synthetic',
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                'AA': handRow(fold: 1, raise: 0, ev: <double>[0, -0.5]),
              },
            ),
          ],
        ),
      );
      expect(schedule(synth, <Run>[], day(0)).cards, isEmpty);
    });

    test('invalid days are rejected', () {
      expect(
        () => schedule(basePack(), <Run>[], 'not-a-date'),
        throwsArgumentError,
      );
      expect(
        () => schedule(
          basePack(),
          <Run>[],
          day(0),
          drawings: <({String node, String date, double score})>[
            (node: 'co-rfi', date: '2026-13-45', score: 50),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('neutral outcomes never schedule: assisted, contradiction, '
        'timeouts, skips, unknown references', () {
      final pack = basePack();
      Schedule one(Run r) => schedule(pack, <Run>[r], day(0));
      expect(
        one(pairRun(id: 1, date: day(0), hand: 'AA', choice: 1, assisted: true))
            .cards,
        isEmpty,
      );
      expect(
        one(pairRun(id: 1, date: day(0), hand: 'QQ', choice: 0)).cards,
        isEmpty, // supported with a 0.5 BB gap: contradiction, pending review.
      );
      expect(
        one(
          pairRun(
            id: 1,
            date: day(0),
            hand: 'AA',
            choice: 1,
            status: 'timeout',
          ),
        ).cards,
        isEmpty,
      );
      expect(
        one(pairRun(id: 1, date: day(0), hand: 'AA', status: 'skipped')).cards,
        isEmpty,
      );
      expect(
        one(pairRun(id: 1, date: day(0), hand: 'AKs', choice: 0)).cards,
        isEmpty, // missing reference row: unknown, never a fold.
      );
      // A near tie outside support is not an error: it is a success.
      final near = one(pairRun(id: 1, date: day(0), hand: '99', choice: 0));
      expect(cardOf(near, '99').interval, 1);
      expect(cardOf(near, '99').due, day(1));
    });

    test('drawing events replay as range cards', () {
      final s = schedule(
        basePack(),
        <Run>[],
        day(1),
        drawings: <({String node, String date, double score})>[
          (node: 'nope', date: day(0), score: 50),
          (node: 'co-rfi', date: day(0), score: 50),
          (node: 'co-rfi', date: day(1), score: 95),
        ],
      );
      expect(s.cards, hasLength(1));
      final range = s.cards.single;
      expect(range.hand, '');
      expect(range.exercise, kRange);
      // Low score day 0 → due day 1; high score on the due date advances
      // one interval to three days and counts as remembered later.
      expect(range.due, day(4));
      expect(range.interval, 3);
      expect(range.streak, 1);
      expect(s.rememberedLater, 1);
      expect(s.activeDays, 2);

      // A good drawing on a new range card starts at one day.
      final fresh = schedule(
        basePack(),
        <Run>[],
        day(0),
        drawings: <({String node, String date, double score})>[
          (node: 'co-rfi', date: day(0), score: 95),
        ],
      );
      expect(fresh.cards.single.due, day(1));
      expect(fresh.cards.single.interval, 1);
    });
  });

  /// A pack with three RFI nodes (CO, BTN, SB), each holding [count]
  /// identical pure-fold rows with a 0.5 BB mistake gap.
  Pack multiPack(int count) {
    final hands = <String, dynamic>{
      for (final h in handNames.take(count))
        h: handRow(fold: 1, raise: 0, ev: <double>[0, -0.5]),
    };
    return validatePack(
      schedJson(
        nodes: <Map<String, dynamic>>[
          rfiNode(id: 'co-rfi', actor: 'CO', hands: hands),
          rfiNode(
            id: 'btn-rfi',
            actor: 'BTN',
            history: <List<dynamic>>[
              <dynamic>['CO', 'fold', 0],
            ],
            hands: hands,
          ),
          rfiNode(
            id: 'sb-rfi',
            actor: 'SB',
            history: <List<dynamic>>[
              <dynamic>['CO', 'fold', 0],
              <dynamic>['BTN', 'fold', 0],
            ],
            hands: hands,
          ),
        ],
      ),
    );
  }

  Run attempts({
    required int id,
    required String node,
    required String actor,
    required List<String> hands,
    required List<bool> mistakes,
    required String date,
    List<bool?>? sure,
  }) {
    final prompts = <Prompt>[];
    final answers = <Attempt>[];
    for (var i = 0; i < hands.length; i++) {
      prompts.add(mkPrompt(node: node, hand: hands[i]));
      answers.add(
        mkAttempt(
          choice: mistakes[i] ? 1 : 0,
          sure: sure == null ? null : sure[i],
          date: date,
        ),
      );
    }
    return mkRun(id: id, date: date, prompts: prompts, answers: answers);
  }

  group('weak groups (spec §5, §6A.D)', () {
    test('ranking, raw counts and the minimum sample', () {
      final pack = multiPack(12);
      final hands = handNames.take(12).toList();
      final s = schedule(pack, <Run>[
        attempts(
          id: 1,
          node: 'co-rfi',
          actor: 'CO',
          hands: hands,
          mistakes: <bool>[
            true,
            true,
            true,
            true,
            true,
            true,
            false,
            false,
            false,
            false,
            false,
            false,
          ],
          sure: <bool?>[
            true,
            true,
            true,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
          ],
          date: day(0),
        ),
        attempts(
          id: 2,
          node: 'btn-rfi',
          actor: 'BTN',
          hands: hands,
          mistakes: <bool>[
            true,
            true,
            false,
            false,
            false,
            false,
            false,
            false,
            false,
            false,
            false,
            false,
          ],
          date: day(0),
        ),
        attempts(
          id: 3,
          node: 'sb-rfi',
          actor: 'SB',
          hands: hands.take(5).toList(),
          mistakes: <bool>[false, false, false, false, false],
          date: day(0),
        ),
      ], day(0));
      // SB has only five attempts: exploration, never a weak group.
      expect(s.weak, hasLength(2));
      expect(s.weak[0].scenario, 'RFI');
      expect(s.weak[0].actor, 'CO');
      expect(s.weak[0].exercise, kDecision);
      expect(s.weak[0].errors, 6);
      expect(s.weak[0].attempts, 12);
      expect(s.weak[0].confidentErrors, 3);
      expect(s.weak[0].rate, closeTo(7 / 14, 1e-9));
      expect(s.weak[1].actor, 'BTN');
      expect(s.weak[1].errors, 2);
      expect(s.weak[1].attempts, 12);
    });

    test('ties break by confident errors, then oldest practice', () {
      final pack = multiPack(10);
      final hands = handNames.take(10).toList();
      List<bool> twoMistakes() => <bool>[
        true,
        true,
        false,
        false,
        false,
        false,
        false,
        false,
        false,
        false,
      ];
      // Equal rates: the confident group ranks first.
      final confident = schedule(pack, <Run>[
        attempts(
          id: 1,
          node: 'co-rfi',
          actor: 'CO',
          hands: hands,
          mistakes: twoMistakes(),
          sure: <bool?>[
            true,
            true,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
          ],
          date: day(0),
        ),
        attempts(
          id: 2,
          node: 'btn-rfi',
          actor: 'BTN',
          hands: hands,
          mistakes: twoMistakes(),
          date: day(0),
        ),
      ], day(0));
      expect(confident.weak.map((g) => g.actor).toList(), <String>[
        'CO',
        'BTN',
      ]);

      // Equal rates and confident counts: the older practice ranks first.
      final older = schedule(pack, <Run>[
        attempts(
          id: 1,
          node: 'co-rfi',
          actor: 'CO',
          hands: hands,
          mistakes: twoMistakes(),
          date: day(0),
        ),
        attempts(
          id: 2,
          node: 'btn-rfi',
          actor: 'BTN',
          hands: hands,
          mistakes: twoMistakes(),
          date: day(1),
        ),
      ], day(1));
      expect(older.weak.map((g) => g.actor).toList(), <String>['CO', 'BTN']);
    });

    test('only the last 50 eligible attempts per group count', () {
      final pack = basePack();
      final prompts = <Prompt>[];
      final answers = <Attempt>[];
      for (var i = 0; i < 60; i++) {
        prompts.add(mkPrompt(hand: 'AA'));
        answers.add(mkAttempt(choice: i < 20 ? 1 : 0, date: day(i)));
      }
      final s = schedule(pack, <Run>[
        mkRun(id: 1, date: day(0), prompts: prompts, answers: answers),
      ], day(59));
      expect(s.weak, hasLength(1));
      // The window drops the first ten of sixty attempts: ten errors remain.
      expect(s.weak.single.attempts, 50);
      expect(s.weak.single.errors, 10);
    });

    test('RNG mistakes are never pooled with decision evidence', () {
      final pack = multiPack(12);
      final hands = handNames.take(12).toList();
      final rngPrompts = <Prompt>[];
      final rngAnswers = <Attempt>[];
      for (final h in hands) {
        rngPrompts.add(
          mkPrompt(node: 'co-rfi', hand: h, mode: Mode.rng, ticket: 50),
        );
        // Pure fold: ticket 50 maps to fold, so raising fails execution only.
        rngAnswers.add(mkAttempt(choice: 1, sure: true, date: day(0)));
      }
      final s = schedule(pack, <Run>[
        mkRun(id: 1, date: day(0), prompts: rngPrompts, answers: rngAnswers),
        attempts(
          id: 2,
          node: 'co-rfi',
          actor: 'CO',
          hands: hands,
          mistakes: List<bool>.filled(12, true),
          date: day(0),
        ),
      ], day(0));
      expect(s.weak, hasLength(2));
      expect(s.weak.map((g) => g.exercise).toSet(), <String>{kRng, kDecision});
      // Separate card keys per exercise as well.
      expect(s.cards, hasLength(24));
      expect(cardOf(s, hands.first, kRng).interval, 1);
      expect(cardOf(s, hands.first, kDecision).interval, 1);
    });
  });

  group('due queue (spec §6A.D)', () {
    test('oldest overdue first, then confident mistakes, then stable ID', () {
      final pack = basePack();
      final s = schedule(pack, <Run>[
        pairRun(id: 1, date: day(4), hand: 'AA', choice: 1, sure: true),
        pairRun(id: 2, date: day(4), hand: '55', choice: 1),
        pairRun(id: 3, date: day(5), hand: 'TT', choice: 0),
      ], day(6));
      // AA and 55 are due day 5 (AA confident first); TT is due day 6.
      expect(s.due.map((c) => c.hand).toList(), <String>['AA', '55', 'TT']);
      expect(s.due.map((c) => c.due).toList(), <String>[
        day(5),
        day(5),
        day(6),
      ]);
    });

    test('unserved due items are never lost', () {
      final pack = multiPack(12);
      final hands = handNames.take(12).toList();
      final s = schedule(pack, <Run>[
        attempts(
          id: 1,
          node: 'co-rfi',
          actor: 'CO',
          hands: hands,
          mistakes: List<bool>.filled(12, true),
          date: day(0),
        ),
      ], day(0));
      expect(s.due, isEmpty); // due day 1 is tomorrow, not yet due.
      final tomorrow = schedule(pack, <Run>[
        attempts(
          id: 1,
          node: 'co-rfi',
          actor: 'CO',
          hands: hands,
          mistakes: List<bool>.filled(12, true),
          date: day(0),
        ),
      ], day(1));
      expect(tomorrow.due, hasLength(12));
    });
  });

  group('daily selection (spec §5, §6A.D)', () {
    test('due reviews come first with their exercise modes', () {
      final pack = basePack();
      final s = schedule(pack, <Run>[
        pairRun(id: 1, date: day(0), hand: 'AA', choice: 1),
        pairRun(
          id: 2,
          date: day(0),
          hand: 'K7s',
          split: <double>[0.7, 0.3],
          mode: Mode.frequency,
        ),
        pairRun(
          id: 3,
          date: day(0),
          hand: '55',
          choice: 0,
          mode: Mode.rng,
          ticket: 0,
        ),
      ], day(1));
      final ps = s.daily(2);
      expect(ps.take(3).map((p) => p.hand).toList(), <String>[
        '55',
        'AA',
        'K7s',
      ]);
      expect(ps[0].mode, Mode.rng);
      expect(ps[1].mode, Mode.drill);
      expect(ps[2].mode, Mode.frequency);
      expect(ps.take(3).every((p) => p.reason == 'due'), isTrue);
      expect(ps.where((p) => p.reason != 'due'), hasLength(greaterThan(3)));
    });

    test('weak group error hands fill the weak/boundary bucket', () {
      final pack = validatePack(
        schedJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                for (final h in handNames.take(12))
                  h: handRow(fold: 1, raise: 0, ev: <double>[0, -0.5]),
              },
            ),
          ],
        ),
      );
      final hands = handNames.take(10).toList();
      final prompts = <Prompt>[];
      final answers = <Attempt>[];
      for (var i = 0; i < 10; i++) {
        prompts.add(mkPrompt(hand: hands[i]));
        answers.add(mkAttempt(choice: i < 5 ? 1 : 0, date: day(0)));
      }
      final s = schedule(pack, <Run>[
        mkRun(id: 1, date: day(0), prompts: prompts, answers: answers),
      ], day(0));
      expect(s.weak, hasLength(1));
      final ps = s.daily(1);
      final weak = ps.where((p) => p.reason == 'weak').toList();
      // Most recent errors first: hands[4] down to hands[0].
      expect(
        weak.map((p) => p.hand).toList(),
        hands.take(5).toList().reversed.toList(),
      );
      expect(weak.every((p) => p.mode == Mode.drill), isTrue);
    });

    test('boundary hands fill the weak/boundary bucket when weak is empty', () {
      final s = schedule(basePack(), <Run>[], day(0));
      final ps = s.daily(1);
      final boundary = ps.where((p) => p.reason == 'boundary').toList();
      // Mixed K7s/QQ/JJ plus TT: its consecutive diagonal neighbour JJ is a
      // 50/50 mix with a different dominant action.
      expect(boundary.map((p) => p.hand).toSet(), <String>{
        'K7s',
        'QQ',
        'JJ',
        'TT',
      });
      expect(boundary.every((p) => p.mode == Mode.drill), isTrue);
      // No duplicates across buckets.
      expect(ps.map((p) => p.key).toSet(), hasLength(ps.length));
    });

    test('five exploration slots are reserved and shortages fill', () {
      final pack = validatePack(
        schedJson(
          nodes: <Map<String, dynamic>>[
            rfiNode(
              hands: <String, dynamic>{
                for (final h in handNames.take(30))
                  h: handRow(fold: 1, raise: 0),
              },
            ),
          ],
        ),
      );
      final hands = handNames.take(12).toList();
      final prompts = <Prompt>[];
      final answers = <Attempt>[];
      for (var i = 0; i < 12; i++) {
        prompts.add(mkPrompt(hand: hands[i]));
        answers.add(mkAttempt(choice: 1, date: day(0)));
      }
      final run = mkRun(
        id: 1,
        date: day(0),
        prompts: prompts,
        answers: answers,
      );
      final s = schedule(pack, <Run>[run], day(1));
      final ps = s.daily(1);
      expect(ps.where((p) => p.reason == 'due'), hasLength(kDueShare));
      expect(ps.where((p) => p.reason == 'general'), hasLength(kGeneralShare));
      expect(
        ps,
        hasLength(kDailySize),
      ); // 10 due + 2 weak + 5 general + 8 fill.
      expect(ps.map((p) => p.key).toSet(), hasLength(ps.length));

      // Without due pressure the general and fill buckets reach 25.
      final empty = schedule(pack, <Run>[], day(0));
      final plain = empty.daily(1);
      expect(plain, hasLength(kDailySize));
      expect(
        plain.every((p) => p.reason == 'general' || p.reason == 'fill'),
        isTrue,
      );
    });

    test('daily is fully deterministic for a seed', () {
      final s = schedule(basePack(), <Run>[], day(0));
      expect(sig(s.daily(3)), sig(s.daily(3)));
      expect(sig(s.daily(3)), isNot(sig(s.daily(4))));
    });
  });
}
