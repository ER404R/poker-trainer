// Real unit tests for decodePrompt plus widget tests for the postflop
// trainer against mocked gzip assets: hand vs range drills, range mode never
// touching the hidden hand, band/sizing estimates with near-tie tolerance,
// advanced Close option, one record per spot, no-repeat deals, Back to
// setup and the deal-error path.
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/design.dart';
import 'package:poker_trainer/postflop/data.dart';
import 'package:poker_trainer/postflop/page.dart';

const Timeout kTimeout = Timeout(Duration(seconds: 60));

final RegExp _streakPattern = RegExp(r'Streak (\d+) · Best (\d+)');

/// One gzip'd solver payload for [decodePrompt], matching the shipped shape.
Uint8List gzPayload({
  required String board,
  String opener = 'CO',
  String caller = 'BTN',
  String oop = 'CO',
  String ip = 'BTN',
  required int player,
  required List<List<Object?>> actions,
  required List<int> freq,
  required List<int> equity,
  required List<int> strong,
  List<List<Object?>> hands = const [
    <Object?>['AhKd', 100, 45, 40, 15, 30, 20, 110],
  ],
  int pot = 600,
}) {
  final data = <String, Object?>{
    'version': 1,
    'board': board,
    'opener': opener,
    'caller': caller,
    'oop': oop,
    'ip': ip,
    'exploitPct': 0.0,
    'nodes': <Object?>[
      <String, Object?>{
        'path': <int>[],
        'player': player,
        'actions': actions,
        'reach': 5000,
        'hands': hands,
        'freq': freq,
        'equity': equity,
        'strong': strong,
        'pot': pot,
      },
    ],
  };
  return Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(data))));
}

const List<List<Object?>> kCheckActions = <List<Object?>>[
  <Object?>['check', 0],
  <Object?>['bet', 240],
  <Object?>['bet', 600],
];

const List<List<Object?>> kFacingActions = <List<Object?>>[
  <Object?>['fold', 0],
  <Object?>['call', 600],
  <Object?>['raise', 1200],
];

void main() {
  group('decodePrompt', () {
    test('decodes labels, mixes and the facing-bet flag', () {
      final spot = FlopSpot(
        opener: 'CO',
        caller: 'BTN',
        oop: 'CO',
        ip: 'BTN',
        board: 'AsKd7h',
        file: 'f1',
      );
      final prompt = decodePrompt(
        spot,
        gzPayload(
          board: 'AsKd7h',
          player: 0,
          actions: kCheckActions,
          freq: <int>[50, 30, 20],
          equity: <int>[4800, 5200],
          strong: <int>[3500, 5000],
        ),
        Random(1),
      );
      expect(prompt.actions, <String>[
        'Check',
        'Bet 40% · 2.4 BB',
        'Bet 100% · 6 BB',
      ]);
      expect(prompt.facingBet, isFalse);
      expect(prompt.frequencies.reduce((a, b) => a + b), closeTo(1, 1e-9));
      expect(prompt.rangeFrequencies, <double>[.5, .3, .2]);
      expect(prompt.equity, <double>[.48, .52]);
      expect(prompt.hand, hasLength(2));
      // accepts: within 1% of the pot or a substantial mix.
      expect(prompt.accepts(0), isTrue);
      expect(prompt.accepts(1), isTrue);
      expect(
        prompt.accepts(2),
        isFalse,
      ); // 15% mix, 1.1 BB loss vs 0.06 pot cap
    });

    test('facing-bet nodes flag Fold as the first action', () {
      final spot = FlopSpot(
        opener: 'BTN',
        caller: 'CO',
        oop: 'CO',
        ip: 'BTN',
        board: 'QhJd2c',
        file: 'f2',
      );
      final prompt = decodePrompt(
        spot,
        gzPayload(
          board: 'QhJd2c',
          opener: 'BTN',
          caller: 'CO',
          player: 0,
          actions: kFacingActions,
          freq: <int>[55, 40, 5],
          equity: <int>[4200, 5800],
          strong: <int>[3000, 6000],
        ),
        Random(2),
      );
      expect(prompt.facingBet, isTrue);
      expect(prompt.actions.first, 'Fold');
    });

    test('checksum mismatch is rejected', () {
      final spot = FlopSpot(
        opener: 'CO',
        caller: 'BTN',
        oop: 'CO',
        ip: 'BTN',
        board: 'AsKd7h',
        file: 'f1',
        checksum: 'wrong',
      );
      expect(
        () => decodePrompt(
          spot,
          gzPayload(
            board: 'AsKd7h',
            player: 0,
            actions: kCheckActions,
            freq: <int>[50, 30, 20],
            equity: <int>[5000, 5000],
            strong: <int>[5000, 5000],
          ),
          Random(3),
        ),
        throwsFormatException,
      );
    });
  });

  group('widget', () {
    late DemoRepository db;

    setUp(() {
      db = DemoRepository.memory();
      addTearDown(db.close);
    });

    /// Serves the mocked gzip assets to rootBundle.
    void mockAssets(Map<String, Uint8List> assets) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler('flutter/assets', (ByteData? message) async {
            final key = utf8.decode(message!.buffer.asUint8List());
            final bytes = assets[key];
            return bytes == null ? null : ByteData.view(bytes.buffer);
          });
    }

    FlopSpot spot(String file, String board) => FlopSpot(
      opener: 'CO',
      caller: 'BTN',
      oop: 'CO',
      ip: 'BTN',
      board: board,
      file: file,
    );

    Map<String, Uint8List> assetsFor(Map<String, Uint8List> extra) => {
      'assets/postflop/f1':
          extra['f1'] ??
          gzPayload(
            board: 'AsKd7h',
            player: 0,
            actions: kCheckActions,
            freq: <int>[50, 30, 20],
            equity: <int>[4800, 5200],
            strong: <int>[3500, 5000],
          ),
      ...extra,
    };

    /// Deal runs through [compute] on a real isolate: settle with real
    /// async allowed — alternate frame pumps with real delays until the
    /// isolate answers.
    Future<void> settle(WidgetTester tester) => tester.runAsync(() async {
      for (var i = 0; i < 40; i++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });

    Future<void> pumpPage(
      WidgetTester tester, {
      required List<FlopSpot> spots,
      Map<String, Uint8List>? extraAssets,
      Size size = const Size(360, 800),
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      mockAssets(assetsFor(extraAssets ?? <String, Uint8List>{}));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(db),
            postflopProvider.overrideWithValue(AsyncValue.data(spots)),
          ],
          child: MaterialApp(theme: trainerTheme(), home: const PostflopPage()),
        ),
      );
      await settle(tester);
    }

    Future<void> startDrill(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey<String>('start')));
      await settle(tester);
      expect(
        find.byKey(const ValueKey<String>('postflop-table')),
        findsOneWidget,
      );
    }

    ({int current, int best}) readStreak(WidgetTester tester) {
      final chip = find.byKey(const ValueKey<String>('streak'));
      final text = tester.widget<Text>(
        find.descendant(of: chip, matching: find.byType(Text)),
      );
      final match = _streakPattern.firstMatch(text.data ?? '');
      expect(match, isNotNull);
      return (
        current: int.parse(match!.group(1)!),
        best: int.parse(match.group(2)!),
      );
    }

    testWidgets('setup lists one matchup entry per opener/caller pair', (
      tester,
    ) async {
      await pumpPage(
        tester,
        spots: <FlopSpot>[
          spot('f1', 'AsKd7h'),
          spot('f2', 'QhJd2c'), // same pair as f1
          FlopSpot(
            opener: 'BB',
            caller: 'CO',
            oop: 'CO',
            ip: 'BB',
            board: 'Ks7s2d',
            file: 'f3',
          ),
        ],
      );
      expect(find.text('Hand'), findsOneWidget);
      expect(find.text('Range'), findsOneWidget);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey<String>('advanced-toggle')),
            )
            .value,
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey<String>('matchup')));
      await settle(tester);
      // The selected display repeats 'All matchups'; the menu lists it once.
      expect(find.text('All matchups'), findsWidgets);
      expect(find.text('CO vs BTN'), findsOneWidget); // one per pair, not two
      expect(find.text('BB vs CO'), findsOneWidget);
    });

    testWidgets('hand drill: cards, solver stats, streak, no double submit', (
      tester,
    ) async {
      await pumpPage(tester, spots: <FlopSpot>[spot('f1', 'AsKd7h')]);
      await startDrill(tester);
      // Board As plus hand Ah: two 'A' ranks face up in hand mode.
      expect(find.text('A').evaluate().length, 2);

      // A double tap records exactly one decision.
      await tester.tap(find.byKey(const ValueKey<String>('action-1')));
      await tester.tap(find.byKey(const ValueKey<String>('action-1')));
      await settle(tester);
      expect(find.text('Correct'), findsOneWidget); // 40% mix is accepted
      expect(readStreak(tester), (current: 1, best: 1));
      // Exact hand-mode stats: hand frequency and EV loss.
      expect(find.textContaining('45%'), findsWidgets);
      expect(find.textContaining('0.2 BB'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey<String>('advance')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('action-2')));
      await settle(tester);
      expect(find.text('Not quite'), findsOneWidget); // 15%, 1.1 BB
      expect(readStreak(tester), (current: 0, best: 1));
    });

    testWidgets('undo restores the streak before the decision', (tester) async {
      await pumpPage(tester, spots: <FlopSpot>[spot('f1', 'AsKd7h')]);
      await startDrill(tester);
      await tester.tap(find.byKey(const ValueKey<String>('action-1')));
      await settle(tester);
      expect(readStreak(tester), (current: 1, best: 1));
      await tester.tap(find.byKey(const ValueKey<String>('undo')));
      await settle(tester);
      expect(readStreak(tester), (current: 0, best: 0));
      expect(find.byKey(const ValueKey<String>('action-1')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('advance')), findsNothing);
    });

    testWidgets('next deal avoids repeating the last spot', (tester) async {
      await pumpPage(
        tester,
        spots: <FlopSpot>[spot('f1', 'AsKd7h'), spot('f2', 'QhJd2c')],
        extraAssets: <String, Uint8List>{
          'assets/postflop/f2': gzPayload(
            board: 'QhJd2c',
            player: 0,
            actions: kCheckActions,
            freq: <int>[50, 30, 20],
            equity: <int>[5000, 5000],
            strong: <int>[5000, 5000],
            // Avoid the global suit permutation turning the default AhKd
            // hand into a board-pair duplicate.
            hands: const [
              <Object?>['Tc9d', 100, 45, 40, 15, 30, 20, 110],
            ],
          ),
        },
      );
      await startDrill(tester);
      // The deal order is random: f1's board AsKd7h shows a 7 and f2's
      // QhJd2c a Q; neither hand (AhKd, Tc9d) contains those ranks.
      final firstIsF1 = find.text('7').evaluate().isNotEmpty;
      await tester.tap(find.byKey(const ValueKey<String>('action-1')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('advance')));
      await settle(tester);
      // The next deal must show the other spot's board, never the same one.
      expect(find.text('7').evaluate().isNotEmpty, !firstIsF1);
      expect(find.text('Q').evaluate().isNotEmpty, firstIsF1);
    });

    testWidgets('range mode: band + sizing, purely range-level reveal', (
      tester,
    ) async {
      await pumpPage(tester, spots: <FlopSpot>[spot('f1', 'AsKd7h')]);
      await tester.tap(find.text('Range'));
      await settle(tester);
      await startDrill(tester);
      expect(find.text('Range mode — cards hidden'), findsOneWidget);
      expect(find.text('A').evaluate().length, 1); // board only, hand hidden

      expect(find.text('How often does CO Check?'), findsOneWidget);
      expect(find.text('Most frequent sizing when CO bets?'), findsOneWidget);
      // Range check frequency is 50% -> the 50–75% band; the 40% pot bet is
      // the most frequent sizing (30% vs 20% of the range). The question
      // cards sit in the scrolling body: bring each button into view first.
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('adv-band-2')),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('adv-band-2')));
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('adv-size-0')),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('adv-size-0')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('check-range')));
      await settle(tester);
      expect(find.text('Correct'), findsOneWidget);
      expect(find.textContaining('Range check: 50%'), findsOneWidget);
      expect(find.textContaining('Most frequent bet'), findsOneWidget);
      // Never hand-based: the 45% hand frequency and the losses are absent.
      expect(find.textContaining('45%'), findsNothing);
      expect(find.textContaining('1.1'), findsNothing);
      expect(find.textContaining('loss'), findsNothing);
    });

    testWidgets('range mode: borderline band estimates are accepted', (
      tester,
    ) async {
      await pumpPage(
        tester,
        spots: <FlopSpot>[spot('f4', 'AsKd7h')],
        extraAssets: <String, Uint8List>{
          'assets/postflop/f4': gzPayload(
            board: 'AsKd7h',
            player: 0,
            actions: kCheckActions,
            freq: <int>[26, 40, 34], // check 26%: just past the 25% edge
            equity: <int>[5000, 5000],
            strong: <int>[5000, 5000],
          ),
        },
      );
      await tester.tap(find.text('Range'));
      await settle(tester);
      await startDrill(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('adv-band-0')),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('adv-band-0')));
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('adv-size-0')),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('adv-size-0')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('check-range')));
      await settle(tester);
      expect(find.text('Correct'), findsOneWidget);
    });

    testWidgets('range mode: facing a bet asks the Fold frequency', (
      tester,
    ) async {
      await pumpPage(
        tester,
        spots: <FlopSpot>[
          FlopSpot(
            opener: 'BTN',
            caller: 'CO',
            oop: 'CO',
            ip: 'BTN',
            board: 'QhJd2c',
            file: 'f5',
          ),
        ],
        extraAssets: <String, Uint8List>{
          'assets/postflop/f5': gzPayload(
            board: 'QhJd2c',
            opener: 'BTN',
            caller: 'CO',
            player: 0,
            actions: kFacingActions,
            freq: <int>[55, 40, 5],
            equity: <int>[4200, 5800],
            strong: <int>[3000, 6000],
          ),
        },
      );
      await tester.tap(find.text('Range'));
      await settle(tester);
      await startDrill(tester);
      expect(find.text('How often does CO Fold?'), findsOneWidget);
      // 55% -> 50–75% band; the raise is the only sizing above the 5% bar,
      // so the sizing question is skipped and the fold band decides alone.
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('adv-band-2')),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('adv-band-2')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('check-range')));
      await settle(tester);
      expect(find.text('Correct'), findsOneWidget);
    });

    testWidgets('advanced: Close accepts near ties, real percentages show', (
      tester,
    ) async {
      await pumpPage(
        tester,
        spots: <FlopSpot>[spot('f6', 'AsKd7h')],
        extraAssets: <String, Uint8List>{
          'assets/postflop/f6': gzPayload(
            board: 'AsKd7h',
            player: 0,
            actions: kCheckActions,
            freq: <int>[50, 30, 20],
            equity: <int>[5000, 5000], // exact tie
            strong: <int>[4000, 4000],
          ),
        },
      );
      await tester.tap(find.byKey(const ValueKey<String>('advanced-toggle')));
      await settle(tester);
      await startDrill(tester);
      expect(find.text('Who has the range equity advantage?'), findsOneWidget);
      // Near tie: any answer is accepted.
      expect(find.byKey(const ValueKey<String>('action-1')), findsNothing);
      expect(
        find.text('Answer both advantage questions to continue.'),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('adv-equity-2')),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('adv-equity-2')));
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('adv-nut-2')),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('adv-nut-2')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('action-1')));
      await settle(tester);
      expect(find.text('Correct'), findsOneWidget);
      expect(find.text('CO 50% · BTN 50%'), findsOneWidget);
    });

    testWidgets('advanced: a clear lead rejects Close', (tester) async {
      await pumpPage(
        tester,
        spots: <FlopSpot>[spot('f7', 'AsKd7h')],
        extraAssets: <String, Uint8List>{
          'assets/postflop/f7': gzPayload(
            board: 'AsKd7h',
            player: 0,
            actions: kCheckActions,
            freq: <int>[50, 30, 20],
            equity: <int>[4800, 5200], // clear IP lead
            strong: <int>[3500, 5000],
          ),
        },
      );
      await tester.tap(find.byKey(const ValueKey<String>('advanced-toggle')));
      await settle(tester);
      await startDrill(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('adv-equity-2')),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('adv-equity-2')));
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('adv-nut-2')),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('adv-nut-2')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('action-1')));
      await settle(tester);
      expect(find.text('Not quite'), findsOneWidget);
      expect(find.text('CO 48% · BTN 52%'), findsOneWidget);
    });

    testWidgets('Back in the drill returns to setup', (tester) async {
      await pumpPage(tester, spots: <FlopSpot>[spot('f1', 'AsKd7h')]);
      await startDrill(tester);
      await tester.tap(find.byKey(const ValueKey<String>('back')));
      await settle(tester);
      expect(find.text('Postflop trainer'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('start')), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('postflop-table')),
        findsNothing,
      );
    });

    testWidgets('deal failure shows an error and stays recoverable', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(db),
            postflopProvider.overrideWithValue(
              AsyncValue<List<FlopSpot>>.error(
                StateError('boom'),
                StackTrace.empty,
              ),
            ),
          ],
          child: MaterialApp(theme: trainerTheme(), home: const PostflopPage()),
        ),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey<String>('start')));
      await settle(tester);
      expect(find.textContaining('Could not deal a spot'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('start')), findsOneWidget);
    });
  });
}
