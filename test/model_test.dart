import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/model.dart';

const String _ranks = 'AKQJT98765432';

Hand _hand(String name) => hands.firstWhere((h) => h.name == name);

String _cellName(int row, int col) {
  if (row == col) return '${_ranks[row]}${_ranks[col]}';
  if (row < col) return '${_ranks[row]}${_ranks[col]}s';
  return '${_ranks[col]}${_ranks[row]}o'; // higher rank first
}

int _combosAt(int row, int col) => row == col ? 6 : (row < col ? 4 : 12);

List<Hand> _pureRaiseGrid() {
  final out = <Hand>[];
  for (var i = 0; i < 13; i++) {
    for (var j = 0; j < 13; j++) {
      out.add(
        Hand(
          name: _cellName(i, j),
          combos: _combosAt(i, j),
          raise: 1.0,
          foldEv: -0.1,
          raiseEv: 0,
        ),
      );
    }
  }
  return out;
}

void main() {
  group('demo fixture', () {
    test('covers all 169 classes with 1326 combos', () {
      expect(hands, hasLength(169));
      expect(hands.map((h) => h.name).toSet(), hasLength(169));
      expect(hands.fold<int>(0, (sum, h) => sum + h.combos), 1326);
      expect(hands.where((h) => h.handClass == HandClass.pair), hasLength(13));
      expect(
        hands.where((h) => h.handClass == HandClass.suited),
        hasLength(78),
      );
      expect(
        hands.where((h) => h.handClass == HandClass.offsuit),
        hasLength(78),
      );
    });

    test('row-major canonical order: AA AKs ... A2s, AKo KK KQs ... 22', () {
      expect(hands[0].name, 'AA');
      expect(hands[1].name, 'AKs');
      expect(hands[12].name, 'A2s');
      expect(hands[13].name, 'AKo');
      expect(hands[14].name, 'KK');
      expect(hands[15].name, 'KQs');
      expect(hands[26].name, 'AQo');
      expect(hands[27].name, 'KQo');
      expect(hands[28].name, 'QQ');
      expect(hands[168].name, '22');
      for (var i = 0; i < 13; i++) {
        for (var j = 0; j < 13; j++) {
          expect(hands[i * 13 + j].name, _cellName(i, j));
        }
      }
    });

    test('artificial (row + col) % 4 pattern with spec overrides', () {
      for (var i = 0; i < 13; i++) {
        for (var j = 0; j < 13; j++) {
          final hand = hands[i * 13 + j];
          final name = _cellName(i, j);
          expect(hand.combos, _combosAt(i, j));
          if (name == 'K7s') {
            // Spec §7 example row: fold 70 / raise 30, EV 0/0.
            expect(hand.raise, closeTo(0.3, 1e-12));
            expect(hand.foldEv, 0);
            expect(hand.raiseEv, 0);
          } else if (name == kMissingEvHandName) {
            expect(hand.raise, 0);
            expect(hand.foldEv, isNull);
            expect(hand.raiseEv, isNull);
          } else {
            switch ((i + j) % 4) {
              case 0: // Pure raise, supported EV 0, unsupported -0.1.
                expect(hand.raise, 1.0);
                expect(hand.foldEv, -0.1);
                expect(hand.raiseEv, 0);
              case 1:
              case 3: // Pure fold, supported EV 0, unsupported -0.1.
                expect(hand.raise, 0);
                expect(hand.foldEv, 0);
                expect(hand.raiseEv, -0.1);
              default: // 50/50 mix, tied EVs.
                expect(hand.raise, 0.5);
                expect(hand.foldEv, 0);
                expect(hand.raiseEv, 0);
            }
          }
        }
      }
    });

    test('K7s matches the spec §7 example row', () {
      final k7s = _hand('K7s');
      expect(k7s.combos, 4);
      expect(k7s.raise, closeTo(0.3, 1e-12));
      expect(k7s.fold, closeTo(0.7, 1e-12));
      expect(k7s.foldEv, 0);
      expect(k7s.raiseEv, 0);
    });

    test('the missing-EV hand has null EVs, never zero', () {
      final hand = _hand(kMissingEvHandName);
      expect(hand.foldEv, isNull);
      expect(hand.raiseEv, isNull);
      expect(hand.loss(true), isNull);
      expect(hand.loss(false), isNull);
    });
  });

  group('Hand action support, loss and errors (spec §6)', () {
    test('the mixed K7s supports both actions', () {
      final k7s = _hand('K7s');
      expect(k7s.supported(true), isTrue);
      expect(k7s.supported(false), isTrue);
      expect(k7s.error(true), isFalse);
      expect(k7s.error(false), isFalse);
      expect(k7s.loss(true), 0);
      expect(k7s.loss(false), 0);
    });

    test('a 50/50 mix supports both actions with tied EVs', () {
      final mix = _hand('KK');
      expect(mix.raise, 0.5);
      expect(mix.supported(true), isTrue);
      expect(mix.supported(false), isTrue);
      expect(mix.error(true), isFalse);
      expect(mix.loss(true), 0);
    });

    test('pure fold hands only support fold and error on raise', () {
      final ak = _hand('AKs'); // (0+1)%4 == 1 -> pure fold
      expect(ak.supported(false), isTrue);
      expect(ak.supported(true), isFalse);
      expect(ak.loss(false), 0);
      expect(ak.loss(true), closeTo(0.1, 1e-12));
      expect(ak.error(true), isTrue); // outside the 0.01 BB tolerance
      expect(ak.error(false), isFalse);
    });

    test('pure raise hands only support raise and error on fold', () {
      final aa = _hand('AA'); // (0+0)%4 == 0 -> pure raise
      expect(aa.supported(true), isTrue);
      expect(aa.supported(false), isFalse);
      expect(aa.loss(true), 0);
      expect(aa.loss(false), closeTo(0.1, 1e-12));
      expect(aa.error(false), isTrue);
      expect(aa.error(true), isFalse);
    });

    test('unsupported with unavailable EV is an error', () {
      final hand = _hand(kMissingEvHandName);
      expect(hand.error(true), isTrue);
      expect(hand.error(false), isFalse);
    });

    test('loss is null when either EV is missing, not just the chosen one', () {
      final partial = Hand(name: 'T9s', combos: 4, raise: 0.5, foldEv: 0);
      expect(partial.loss(false), isNull);
      expect(partial.loss(true), isNull);
    });

    test('tolerance boundary uses custom EVs', () {
      final far = Hand(
        name: '99',
        combos: 6,
        raise: 0,
        foldEv: 0,
        raiseEv: -0.5,
      );
      expect(far.loss(true), closeTo(0.5, 1e-12));
      expect(far.error(true), isTrue);
      final near = Hand(
        name: '98',
        combos: 6,
        raise: 0,
        foldEv: 0,
        raiseEv: -0.005,
      );
      expect(near.loss(true), closeTo(0.005, 1e-12));
      expect(near.error(true), isFalse); // within tolerance
    });

    test('a supported action with a large EV gap is still not an error', () {
      final mixed = Hand(
        name: 'T8s',
        combos: 4,
        raise: 0.3,
        foldEv: 0,
        raiseEv: -1,
      );
      expect(mixed.error(true), isFalse);
      expect(mixed.loss(true), 1);
    });
  });

  group('frequency score (spec §6 example)', () {
    test('70/30 against 50/50 scores 80 and against 100/0 scores 70', () {
      const reference = {'fold': 0.7, 'raise': 0.3};
      expect(
        frequencyScore({'fold': 0.5, 'raise': 0.5}, reference),
        closeTo(80, 1e-12),
      );
      expect(
        frequencyScore({'fold': 1.0, 'raise': 0.0}, reference),
        closeTo(70, 1e-12),
      );
      expect(frequencyScore(reference, reference), closeTo(100, 1e-12));
    });
  });

  group('range comparison (spec §6/§6A)', () {
    test('§6A.F: 6 extra and 4 missing, not 2 net extra', () {
      final user = {for (final h in hands) h.name: h.raise};
      user['55'] = 1;
      user.remove('ATs');
      final result = compareRange(user);
      expect(result.extra, 6);
      expect(result.missing, 4);
      expect(result.score, closeTo(100 * (1 - 10 / 1326), 1e-9));
      expect(result.deviations.map((h) => h.name), ['55', 'ATs']);
    });

    test('custom grids score by their own supplied coverage', () {
      final reference = [
        Hand(name: 'AA', combos: 6, raise: 1.0),
        Hand(name: 'AKs', combos: 4, raise: 0),
      ];
      final result = compareRange({'AA': 0.0}, reference: reference);
      expect(result.extra, 0);
      expect(result.missing, closeTo(6, 1e-9));
      expect(result.score, closeTo(40, 1e-9)); // 100 × (1 − 6/10)
    });

    test('both parts are reported even when they net to zero', () {
      final reference = [
        Hand(name: 'AKs', combos: 4, raise: 0.5),
        Hand(name: 'KQs', combos: 4, raise: 0.5),
      ];
      final result = compareRange({'AKs': 1.0}, reference: reference);
      expect(result.extra, closeTo(2, 1e-9));
      expect(result.missing, closeTo(2, 1e-9));
      expect(result.score, closeTo(50, 1e-9)); // coverage 8, total diff 4
    });

    test('absent user entries mean fold against the fixture', () {
      final expectedMissing = hands.fold<double>(
        0,
        (sum, h) => sum + h.raise * h.combos,
      );
      final result = compareRange({});
      expect(result.extra, 0);
      expect(result.missing, closeTo(expectedMissing, 1e-9));
      expect(result.score, closeTo(100 * (1 - expectedMissing / 1326), 1e-9));
      expect(
        result.deviations.map((h) => h.name).toSet(),
        hands.where((h) => h.raise > 0).map((h) => h.name).toSet(),
      );
    });

    test('an exact reference match scores 100 with no deviations', () {
      final result = compareRange({for (final h in hands) h.name: h.raise});
      expect(result.score, closeTo(100, 1e-9));
      expect(result.extra, closeTo(0, 1e-9));
      expect(result.missing, closeTo(0, 1e-9));
      expect(result.deviations, isEmpty);
    });

    test('raising everything is truly all-wrong against the fixture', () {
      final expectedExtra = hands.fold<double>(
        0,
        (sum, h) => sum + (1.0 - h.raise) * h.combos,
      );
      final result = compareRange({for (final h in hands) h.name: 1.0});
      expect(result.extra, closeTo(expectedExtra, 1e-9));
      expect(result.missing, closeTo(0, 1e-9));
      expect(result.score, closeTo(100 * (1 - expectedExtra / 1326), 1e-9));
      final expectedDeviations = hands.where((h) => h.raise < 1.0).toList();
      expect(result.deviations, hasLength(expectedDeviations.length));
      // Largest weighted deviation first, monotone by construction.
      var previous = double.infinity;
      for (final h in result.deviations) {
        final weighted = (1.0 - h.raise) * h.combos;
        expect(weighted, lessThanOrEqualTo(previous));
        previous = weighted;
      }
    });

    test('all-wrong against a custom full pure grid scores exactly 0', () {
      final result = compareRange({}, reference: _pureRaiseGrid());
      expect(result.score, 0);
      expect(result.extra, 0);
      expect(result.missing, closeTo(1326, 1e-9));
      expect(result.deviations, hasLength(169));
      expect(result.deviations.first.name, 'AKo'); // 12-combo offsuit first
    });
  });

  group('nearest hand (spec §6A)', () {
    test('every hand has an eligible candidate of the same class', () {
      for (final hand in hands) {
        final contrast = nearest(hand);
        expect(contrast.name, isNot(hand.name));
        expect(contrast.handClass, hand.handClass);
        final differentActions =
            (contrast.raise > 0) != (hand.raise > 0) ||
            (contrast.fold > 0) != (hand.fold > 0);
        final change = (contrast.raise - hand.raise).abs();
        expect(
          differentActions || change >= 0.2 - 1e-9,
          isTrue,
          reason: 'nearest must be a genuine contrast for ${hand.name}',
        );
      }
    });

    test('prefers changing just one rank', () {
      expect(nearest(_hand('K7s')).name, 'A7s');
      expect(nearest(_hand('K8s')).name, 'Q8s');
      expect(nearest(_hand('AA')).name, 'KK');
      expect(nearest(_hand('55')).name, '66');
    });
  });

  group('deals (seeded selection)', () {
    test('ten unique prompts, deterministic per seed', () {
      final first = deals(42);
      expect(first, hasLength(10));
      expect(first.map((d) => d.hand.name).toSet(), hasLength(10));
      final second = deals(42);
      expect(
        second.map((d) => '${d.hand.name} ${d.first}${d.second}').toList(),
        first.map((d) => '${d.hand.name} ${d.first}${d.second}').toList(),
      );
    });

    test('always includes K7s, the missing-EV hand and a pure raise', () {
      for (final seed in [0, 1, 7, 123, 999]) {
        final drawn = deals(seed);
        final names = drawn.map((d) => d.hand.name).toList();
        expect(names, contains('K7s'));
        expect(names, contains(kMissingEvHandName));
        expect(drawn.any((d) => d.hand.raise == 1.0), isTrue);
        expect(names.toSet(), hasLength(10));
      }
    });

    test('suits are legal: suited hands share a suit, no duplicate cards', () {
      final fixtureNames = hands.map((h) => h.name).toSet();
      for (final seed in [0, 1, 7, 123, 999]) {
        for (final deal in deals(seed)) {
          expect(fixtureNames, contains(deal.hand.name));
          expect(deal.first, isNot(deal.second));
          expect(deal.first[0], deal.hand.name[0]);
          if (deal.hand.handClass == HandClass.suited) {
            expect(deal.first[1], deal.second[1]);
            expect(deal.first[0], isNot(deal.second[0]));
          } else {
            expect(deal.first[1], isNot(deal.second[1]));
          }
        }
      }
    });

    test('different seeds select different prompts', () {
      final a = deals(1).map((d) => d.hand.name).toList();
      final b = deals(2).map((d) => d.hand.name).toList();
      expect(a, isNot(b));
    });
  });

  group('session', () {
    test('progress and feedback state', () {
      final prompts = deals(5);
      expect(prompts, hasLength(10));
      final started = DateTime.utc(2026, 12, 30);

      final fresh = Session(
        id: 1,
        started: started,
        prompts: prompts,
        answers: const [],
        index: 0,
      );
      expect(fresh.finished, isFalse);
      expect(fresh.feedback, isFalse);

      final answered = Session(
        id: 1,
        started: started,
        prompts: prompts,
        answers: const [true],
        index: 0,
      );
      expect(answered.finished, isFalse);
      expect(answered.feedback, isTrue);

      final next = Session(
        id: 1,
        started: started,
        prompts: prompts,
        answers: const [true],
        index: 1,
      );
      expect(next.finished, isFalse);
      expect(next.feedback, isFalse);

      final done = Session(
        id: 1,
        started: started,
        prompts: prompts,
        answers: List<bool>.filled(10, true),
        index: 10,
      );
      expect(done.finished, isTrue);
      expect(done.feedback, isFalse);
    });

    test('fields are exposed as given', () {
      final prompts = deals(5);
      final started = DateTime.utc(2026, 1, 1);
      final session = Session(
        id: 9,
        started: started,
        prompts: prompts,
        answers: const [false, true],
        index: 1,
      );
      expect(session.id, 9);
      expect(session.started, started);
      expect(session.prompts, same(prompts));
      expect(session.answers, [false, true]); // true = raise
      expect(session.index, 1);
    });
  });
}
