// V1 §9 equity engine unit tests: exact hand-versus-hand comparison on a
// full board, exact board-completion enumeration, weighted class ranges
// with per-combo frequencies, blocking and renormalisation, seeded Monte
// Carlo, wheel/kicker correctness, uncertainty, cancellation and validation
// errors.
import 'dart:math' show sqrt;

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/maths/equity.dart';

Future<EquityResult> run({
  required List<String> hero,
  List<String> board = const <String>[],
  List<String>? villain,
  Map<String, double>? weights,
  int seed = 1,
  int trials = 20000,
}) => calculateEquity(
  hero: hero,
  board: board,
  villain: villain,
  weights: weights,
  seed: seed,
  trials: trials,
).result;

void main() {
  group('exact hand versus hand on a full board (spec §9)', () {
    test('AA versus 72o is exact and wins outright', () async {
      final r = await run(
        hero: <String>['A♠', 'A♥'],
        villain: <String>['7♥', '2♦'],
        board: <String>['K♦', 'Q♠', 'J♣', '9♦', '8♣'],
      );
      expect(r.exact, isTrue);
      expect(r.equity, 1.0);
      expect(r.uncertainty, 0.0);
      expect(r.trials, 1);
      expect(r.combinations, 1);
    });

    test('identical aces tie and count half', () async {
      final r = await run(
        hero: <String>['A♠', 'A♥'],
        villain: <String>['A♦', 'A♣'],
        board: <String>['K♦', 'Q♠', 'J♣', '9♦', '8♣'],
      );
      expect(r.exact, isTrue);
      expect(r.equity, 0.5);
    });

    test('the wheel is a five-high straight and loses to six-high', () async {
      const board = <String>['2♥', '3♥', '4♥', '5♥', 'J♦'];
      final wheel = await run(
        hero: <String>['A♠', 'K♠'],
        villain: <String>['6♠', '7♠'],
        board: board,
      );
      expect(wheel.equity, 0.0); // hero wheel (5-high), villain 2-3-4-5-6.
      final six = await run(
        hero: <String>['6♠', '7♠'],
        villain: <String>['A♠', 'K♠'],
        board: board,
      );
      expect(six.equity, 1.0);
    });

    test('a straight flush beats a flush', () async {
      final r = await run(
        hero: <String>['6♥', '7♥'],
        villain: <String>['A♥', 'K♥'],
        board: <String>['2♥', '3♥', '4♥', '5♥', '9♦'],
      );
      // Hero 3-4-5-6-7 hearts; villain five hearts is only a flush.
      expect(r.equity, 1.0);
    });

    test('a flush beats a plain straight', () async {
      final r = await run(
        hero: <String>['A♥', 'K♥'],
        villain: <String>['6♠', '7♠'],
        board: <String>['2♥', '3♥', '4♥', '5♥', '9♦'],
      );
      // Hero five hearts (no straight); villain the wheel straight.
      expect(r.equity, 1.0);
    });

    test('quads beat trips on a seven-card evaluation', () async {
      final r = await run(
        hero: <String>['2♥', '2♠'],
        villain: <String>['A♥', 'A♦'],
        board: <String>['2♦', '2♣', 'A♠', 'K♦', '3♥'],
      );
      expect(r.equity, 1.0);
    });

    test('a full house beats trips', () async {
      final r = await run(
        hero: <String>['8♥', '8♠'],
        villain: <String>['A♦', 'K♦'],
        board: <String>['8♦', 'K♥', 'K♠', 'J♣', '3♥'],
      );
      // Hero 8-8-8-K-K full house; villain K-K-K trips only.
      expect(r.equity, 1.0);
    });

    test('kickers decide identical high-card hands', () async {
      const board = <String>['2♠', '3♥', '4♦', '7♠', '9♣'];
      final better = await run(
        hero: <String>['A♠', 'K♥'],
        villain: <String>['A♦', 'Q♠'],
        board: board,
      );
      expect(better.equity, 1.0);
      final worse = await run(
        hero: <String>['A♠', 'Q♥'],
        villain: <String>['A♦', 'K♠'],
        board: board,
      );
      expect(worse.equity, 0.0);
    });

    test('a shared wheel ties at half equity', () async {
      final r = await run(
        hero: <String>['A♠', 'A♥'],
        villain: <String>['A♦', 'A♣'],
        board: <String>['2♥', '3♥', '4♥', '5♠', 'K♦'],
      );
      expect(r.equity, 0.5);
      expect(r.exact, isTrue);
    });
  });

  group('exact board completions (spec §9)', () {
    test('a four-card board enumerates every completion exactly', () async {
      final r = await run(
        hero: <String>['9♠', '9♥'],
        villain: <String>['J♦', 'J♠'],
        board: <String>['2♥', '3♦', '4♣', '5♠'],
      );
      // Hero wins on the two nines (trips); every six and every ace ties
      // (both sides make the wheel); the remaining 38 cards leave the jacks
      // ahead.
      expect(r.exact, isTrue);
      expect(r.uncertainty, 0.0);
      expect(r.trials, 44); // every completion evaluated.
      expect(r.combinations, 1); // one legal villain hand.
      expect(r.equity, closeTo(6 / 44, 1e-12));
    });
  });

  group('weighted ranges: exact or seeded Monte Carlo (spec §9)', () {
    test('exclude zero mass before the exact-space cutoff', () async {
      // Exactly 20 surviving combinations times C(45, 2) = 19,800.
      final r = await calculateEquity(
        hero: ['2♣', '3♦'],
        board: ['4♠', '5♣', '6♥'],
        weights: {'AKo': 1, 'QJs': 1, 'KTs': 1, 'AA': 0},
      ).result;
      expect(r.exact, isTrue);
      expect(r.combinations, 20);
      expect(r.trials, 19800);
    });
    test('a single unblocked combo ties every draw', () async {
      final r = await run(
        hero: <String>['A♠', 'A♥'],
        weights: <String, double>{'AA': 1},
        trials: 5000,
      );
      expect(r.exact, isFalse); // preflop space C(50,5) exceeds the limit.
      // Flush potential on random boards makes tiny deviations possible.
      expect(r.equity, closeTo(0.5, 0.02));
      expect(r.combinations, 1); // only A♦A♣ survives the hero aces.
      expect(r.trials, 5000);
      expect(r.uncertainty, greaterThan(0));
    });

    test('hero cards block combos', () async {
      final r = await run(
        hero: <String>['A♥', 'K♥'],
        weights: <String, double>{'AKs': 1},
        trials: 1000,
      );
      expect(r.combinations, 3); // AKs has four combos, A♥K♥ removes one.
      // Every combo is A-K versus A-K; hero hearts allow rare flush wins.
      expect(r.equity, closeTo(0.5, 0.02));
    });

    test('per-combo weights with blockers enumerate exactly', () async {
      final r = await run(
        hero: <String>['K♠', 'K♥'],
        board: <String>['2♠', '3♥', '4♦', '7♠', '9♣'],
        weights: <String, double>{'AA': 3, 'KK': 1},
      );
      // Weights are per-combo frequencies: AA holds 6 combos × weight 3 = 18;
      // the hero's kings block KK down to K♦K♣ × weight 1 = 1. P(KK) = 1/19
      // and KK versus KK ties, so the exact equity is 0.5/19. The full board
      // keeps the space (7 combos × 1 completion) below the exact limit.
      expect(r.exact, isTrue);
      expect(r.uncertainty, 0.0);
      expect(r.combinations, 7); // legal opponent combinations.
      expect(r.trials, 7); // one outcome per combo on a full board.
      expect(r.equity, closeTo(1 / 38, 1e-12));
    });

    test('weighted exact covers board completions too', () async {
      final r = await run(
        hero: <String>['A♠', 'A♥'],
        board: <String>['2♥', '3♦', '4♣', '5♠'],
        weights: <String, double>{'AA': 1},
      );
      // A♦A♣ survives the blockers; 1 combo × C(46, 1) stays under the exact
      // limit. Both sides hold identical aces on every completion, so every
      // outcome is a tie.
      expect(r.exact, isTrue);
      expect(r.uncertainty, 0.0);
      expect(r.combinations, 1);
      expect(r.trials, 44); // C(44, 1): the eight known cards are out.
      expect(r.equity, closeTo(0.5, 1e-9));
    });

    test('the same seed reproduces the Monte Carlo exactly', () async {
      final a = await run(
        hero: <String>['K♠', 'K♥'],
        weights: <String, double>{'AA': 1, 'KK': 1},
        seed: 7,
        trials: 5000,
      );
      final b = await run(
        hero: <String>['K♠', 'K♥'],
        weights: <String, double>{'AA': 1, 'KK': 1},
        seed: 7,
        trials: 5000,
      );
      expect(a.equity, b.equity);
      expect(a.uncertainty, b.uncertainty);
      expect(a.trials, 5000);
    });

    test('uncertainty is the 95% half-width of the estimate', () async {
      final r = await run(
        hero: <String>['A♠', 'A♥'],
        weights: <String, double>{'AA': 1},
        trials: 5000,
      );
      expect(
        r.uncertainty,
        closeTo(1.96 * sqrt(r.equity * (1 - r.equity) / r.trials), 1e-12),
      );
    });

    test(
      'an empty board with an explicit villain samples completions',
      () async {
        final r = await run(
          hero: <String>['A♠', 'A♥'],
          villain: <String>['7♥', '2♦'],
          trials: 5000,
        );
        expect(r.exact, isFalse); // C(48,5) completions exceed the limit.
        expect(r.combinations, 1); // one legal villain hand.
        expect(r.trials, 5000);
        expect(r.equity, greaterThan(0.75)); // AA dominates 72o.
        expect(r.uncertainty, greaterThan(0));
      },
    );
  });

  group('cancellation (spec §9)', () {
    test('cancel kills the job and errors the result', () async {
      final job = calculateEquity(
        hero: <String>['A♠', 'K♦'],
        board: const <String>[],
        weights: <String, double>{'AA': 1, '72o': 1},
        trials: 20000000,
      );
      job.cancel();
      job.cancel(); // idempotent.
      await expectLater(job.result, throwsStateError);
    });

    test('cancel after completion is a no-op', () async {
      final job = calculateEquity(
        hero: <String>['A♠', 'A♥'],
        board: const <String>[],
        villain: <String>['7♥', '2♦'],
        trials: 500,
      );
      final before = await job.result;
      job.cancel();
      final after = await job.result;
      expect(after.equity, before.equity);
    });
  });

  group('validation errors', () {
    test('card shape, legality and distinctness', () {
      Future<EquityResult> call({
        List<String> hero = const <String>['A♠', 'A♥'],
        List<String> board = const <String>[],
        List<String>? villain,
        Map<String, double>? weights,
        int trials = 1000,
      }) => calculateEquity(
        hero: hero,
        board: board,
        villain: villain,
        weights: weights,
        trials: trials,
      ).result;
      expect(() => call(hero: <String>['A♠']), throwsArgumentError);
      expect(() => call(hero: <String>['A♠', 'A♥', 'K♦']), throwsArgumentError);
      expect(() => call(hero: <String>['A♠', 'A♠']), throwsArgumentError);
      expect(() => call(hero: <String>['A1', 'K♦']), throwsArgumentError);
      expect(() => call(hero: <String>['AX', 'K♦']), throwsArgumentError);
      expect(
        () => call(board: <String>['2♠', '3♥', '4♦', '5♠', 'K♦', 'A♠']),
        throwsArgumentError,
      );
      expect(
        () => call(villain: <String>['7♥', '2♦', '3♠']),
        throwsArgumentError,
      );
      expect(() => call(villain: <String>['A♥', 'K♥']), throwsArgumentError);
      expect(() => call(board: <String>['A♥', 'Q♥']), throwsArgumentError);
    });

    test('exactly one villain model', () {
      Future<EquityResult> call({
        List<String> hero = const <String>['A♠', 'A♥'],
        List<String>? villain,
        Map<String, double>? weights,
      }) => calculateEquity(
        hero: hero,
        board: const <String>[],
        villain: villain,
        weights: weights,
      ).result;
      expect(
        () => call(
          villain: <String>['7♥', '2♦'],
          weights: <String, double>{'AA': 1},
        ),
        throwsArgumentError,
      );
      expect(() => call(), throwsArgumentError); // neither.
    });

    test('weights and trials validation', () {
      Future<EquityResult> call({
        List<String> hero = const <String>['A♠', 'A♥'],
        List<String> board = const <String>[],
        List<String>? villain,
        Map<String, double>? weights,
        int trials = 1000,
      }) => calculateEquity(
        hero: hero,
        board: board,
        villain: villain,
        weights: weights,
        trials: trials,
      ).result;
      expect(
        () => call(weights: <String, double>{'AKX': 1}),
        throwsArgumentError,
      );
      expect(
        () => call(weights: <String, double>{'AA': -1}),
        throwsArgumentError,
      );
      expect(
        () => call(
          hero: <String>['A♠', 'A♥'],
          board: <String>['A♦', 'A♣'],
          weights: <String, double>{'AA': 1},
        ),
        throwsArgumentError, // every combo blocked by hero and board.
      );
      expect(
        () => call(
          hero: <String>['A♠', 'A♥'],
          villain: <String>['7♥', '2♦'],
          trials: 0,
        ),
        throwsArgumentError,
      );
    });
  });
}
