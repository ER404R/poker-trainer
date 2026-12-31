import 'dart:math';

import '../packs/classes.dart';
import '../study/schedule.dart';
import '../study/types.dart';

enum Concept {
  odds('Pot odds'),
  bluff('Bluff break-even'),
  defence('Minimum defence'),
  outs('Count clean outs'),
  estimate('Rule of 2 and 4'),
  exact('Exact draw probability'),
  combos('Combinations'),
  blockers('Blocker removal');

  const Concept(this.title);
  final String title;
}

double requiredEquity(int potIncludingBet, int call) =>
    call / (potIncludingBet + call);
double requiredFolds(int pot, int bet) => bet / (pot + bet);
double minimumDefence(int pot, int bet) => pot / (pot + bet);
double hitProbability(int outs, {required bool flop}) =>
    flop ? 1 - (47 - outs) / 47 * (46 - outs) / 46 : outs / 46;

class Exercise {
  const Exercise(
    this.question,
    this.assumption,
    this.value,
    this.explanation, {
    this.percent = true,
  });
  final String question, assumption, explanation;
  final double value;
  final bool percent;
  String get unit => percent ? '%' : '';
  String get answer => '${value.toStringAsFixed(percent ? 2 : 0)}$unit';
  bool accepts(double response) =>
      response.isFinite && (value - response).abs() <= (percent ? 0.01 : 0);
}

const _clean =
    'Count only the named target. Assume clean outs, no redraws and no other ways to win.';
const _bluff =
    'Heads-up, single bet, no rake or future betting. A pure bluff wins nothing if called.';

Exercise exercise(Concept concept, int seed) {
  final rng = Random(seed);
  final pot = [80, 90, 100, 120, 150][rng.nextInt(5)];
  final bet = [20, 25, 30, 40, 50][rng.nextInt(5)];
  final (draw, outs, reason) = [
    ('A♠ 6♠ on K♠ 9♠ 2♦', 9, 'Nine spades remain: 13 − 4.'),
    ('8♥ 7♦ on 6♣ 5♠ K♦', 8, 'Any four or nine completes a straight: 4 + 4.'),
    ('J♠ T♦ on 8♣ 7♥ 2♥', 4, 'Only the four nines fill the inside straight.'),
  ][rng.nextInt(3)];
  final target = outs == 9 ? 'flush' : 'straight';
  final flop = rng.nextBool();
  final street = flop ? 'flop' : 'turn';
  final left = flop ? 2 : 1;
  switch (concept) {
    case Concept.odds:
      return Exercise(
        'The pot is $pot BB including the bet. Calling costs $bet BB. What equity breaks even?',
        'No further action, no rake. Assume you realize your full equity.',
        100 * requiredEquity(pot, bet),
        'Call ÷ final pot = $bet ÷ ${pot + bet}.',
      );
    case Concept.bluff:
      return Exercise(
        'Bet $bet BB into $pot BB. How often must the opponent fold to break even?',
        _bluff,
        100 * requiredFolds(pot, bet),
        'Risk ÷ (reward + risk) = $bet ÷ ${pot + bet}.',
      );
    case Concept.defence:
      return Exercise(
        'Facing a bet of $bet BB into $pot BB, what is the MDF?',
        '$_bluff This is a model, not a command to call.',
        100 * minimumDefence(pot, bet),
        'One minus the break-even fold frequency: $pot ÷ ${pot + bet}.',
      );
    case Concept.outs:
      return Exercise(
        '$draw. How many outs complete the $target on the turn?',
        _clean,
        outs.toDouble(),
        reason,
        percent: false,
      );
    case Concept.estimate:
      return Exercise(
        'On the $street with $outs clean outs, estimate the chance to hit by the river using the rule of 2 and 4.',
        'Estimate only. You will see $left more ${flop ? "cards" : "card"} without further bets.',
        outs * left * 2.0,
        '$outs × ${left * 2}%. Exact: ${(100 * hitProbability(outs, flop: flop)).toStringAsFixed(2)}%.',
      );
    case Concept.exact:
      return Exercise(
        'On the $street with $outs clean outs, what is the exact chance to hit by the river?',
        'Same outs on every draw. Round to two decimals. Do not use the approximation.',
        100 * hitProbability(outs, flop: flop),
        flop
            ? 'One minus missing twice: 1 − ${47 - outs}/47 × ${46 - outs}/46.'
            : '$outs outs among 46 unknown cards.',
      );
    case Concept.combos:
      final h = handNames[rng.nextInt(handNames.length)];
      return Exercise(
        'How many combinations make up $h?',
        'No known cards.',
        comboCount(h).toDouble(),
        h.length == 2
            ? 'Choose two suits from four: 4 × 3 ÷ 2.'
            : h.endsWith('s')
            ? 'One holding per suit.'
            : 'Four first suits times three different second suits.',
        percent: false,
      );
    case Concept.blockers:
      final h = ['AA', 'AKs', 'AKo'][rng.nextInt(3)];
      return Exercise(
        'A♠ is known. How many $h holdings remain?',
        'No other cards are known.',
        holdings(h, blocked: {'A♠'}).length.toDouble(),
        h == 'AA'
            ? 'Three available aces: 3 × 2 ÷ 2.'
            : h == 'AKs'
            ? 'Only hearts, clubs and diamonds remain.'
            : 'Three available aces, each with three off-suit kings.',
        percent: false,
      );
  }
}

/// Versioned, solver-independent maths records. Never share a key with
/// decision, range, frequency or RNG practice.
const mathKey = 'maths:v1';

/// Check the seed as well as the saved result, so restoring history cannot
/// silently reverse a scheduled outcome or change the question it came from.
bool validMaths(Json data) {
  final rows = data['records'];
  if (rows is! List) return false;
  for (final row in rows) {
    if (row is! Json ||
        row['utcMs'] is! int ||
        row['seed'] is! int ||
        row['response'] is! num ||
        row['date'] is! String) {
      return false;
    }
    final day = DateTime.tryParse('${row['date']}T00:00:00Z');
    final c = Concept.values.where((c) => c.name == row['concept']).firstOrNull;
    if (day == null || dayOf(day) != row['date'] || c == null) return false;
    final q = exercise(c, row['seed']);
    final response = (row['response'] as num).toDouble();
    if (!response.isFinite ||
        response < 0 ||
        (q.percent ? response > 100 : response != response.round()) ||
        q.value != row['value'] ||
        row['correct'] != q.accepts(response)) {
      return false;
    }
  }
  return true;
}

CardState mathCard(Concept concept, List<Json> history) {
  var card = newCard(
    id: '$mathKey:${concept.name}',
    node: concept.name,
    hand: '',
    exercise: 'maths',
  );
  for (final row in history.where((r) => r['concept'] == concept.name)) {
    final success = row['correct'] == true;
    card = advance(
      card,
      CardEvent(
        date: row['date'],
        error: !success,
        success: success,
        confident: false,
      ),
    );
  }
  return card;
}
