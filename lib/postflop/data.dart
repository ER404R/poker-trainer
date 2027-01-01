import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../packs/labels.dart' show bb;

const _dir = 'assets/postflop';
final _random = Random();

// Only load the catalog at setup time. Even with hundreds of boards the
// phone decompresses just one matchup at a time, off the UI thread.
final postflopProvider = FutureProvider<List<FlopSpot>>((ref) async {
  final index = jsonDecode(await rootBundle.loadString('$_dir/index.json'));
  if (index['version'] != 1 || (index['spots'] as List).isEmpty) {
    throw const FormatException('Unsupported or empty postflop index');
  }
  return [
    for (final row in index['spots'])
      FlopSpot(
        opener: row['opener'],
        caller: row['caller'],
        oop: row['oop'],
        ip: row['ip'],
        board: row['board'],
        file: row['file'],
        checksum: row['sha256'],
      ),
  ];
});

class FlopSpot {
  const FlopSpot({
    required this.opener,
    required this.caller,
    required this.oop,
    required this.ip,
    required this.board,
    required this.file,
    this.checksum,
  });

  final String opener, caller, oop, ip, board, file;
  final String? checksum;

  Future<FlopPrompt> deal() async {
    final bytes = await rootBundle.load('$_dir/$file');
    return compute(_deal, (this, bytes));
  }
}

FlopPrompt _deal((FlopSpot, ByteData) input) {
  final (spot, bytes) = input;
  return decodePrompt(spot, Uint8List.sublistView(bytes), _random);
}

String _label(List action, int pot, int invested) {
  final amount = action[1] as int;
  return switch (action.first) {
    'check' => 'Check',
    'fold' => 'Fold',
    'call' => 'Call ${bb((amount - invested) * 10)}',
    'bet' => 'Bet ${(amount * 100 / pot).round()}% · ${bb(amount * 10)}',
    'raise' => 'Raise to ${bb(amount * 10)}',
    _ => throw const FormatException('Unknown flop action'),
  };
}

/// One line of the action history: who acted (the UI renders the acting
/// player as 'You') and what they did.
typedef FlopHistoryLine = ({String seat, bool hero, String text});

/// History wording: the acting player reads 'You check'/'You raise to 4';
/// the opponent keeps the third person ('BTN bets 33% · 2.4 BB').
String _historyText(bool hero, String label) {
  if (hero) return 'You ${label[0].toLowerCase()}${label.substring(1)}';
  return switch (label) {
    'Check' => 'checks',
    'Fold' => 'folds',
    _ when label.startsWith('Bet ') => 'bets ${label.substring(4)}',
    _ when label.startsWith('Call ') => 'calls ${label.substring(5)}',
    _ when label.startsWith('Raise ') => 'raises ${label.substring(6)}',
    _ => label,
  };
}

@visibleForTesting
FlopPrompt decodePrompt(FlopSpot spot, Uint8List bytes, Random random) {
  if (spot.checksum != null &&
      sha256.convert(bytes).toString() != spot.checksum) {
    throw const FormatException('Corrupt flop data');
  }
  final data = jsonDecode(utf8.decode(gzip.decode(bytes)));
  if (data['version'] != 1 ||
      data['board'] != spot.board ||
      data['opener'] != spot.opener ||
      data['caller'] != spot.caller ||
      data['oop'] != spot.oop ||
      data['ip'] != spot.ip ||
      !(data['exploitPct'] as num).isFinite ||
      data['exploitPct'] < 0 ||
      data['exploitPct'] > .5) {
    throw const FormatException('Unexpected flop solution');
  }
  // Sample decision points uniformly for practice, but don't quiz on lines
  // with <0.5% joint reach. Within each point deal by conditional combo mass.
  final nodes = {
    for (final node in data['nodes']) (node['path'] as List).join(','): node,
  };
  final playable = nodes.values.where((n) => n['reach'] >= 5000).toList();
  final node = playable[random.nextInt(playable.length)];
  final hands = node['hands'] as List;
  var roll = random.nextInt(
    hands.fold<int>(0, (sum, h) => sum + (h[1] as int)),
  );
  final row = hands.firstWhere((h) => (roll -= h[1] as int) < 0) as List;
  final seats = [spot.oop, spot.ip];
  final paid = [0, 0];
  final path = <int>[];
  final nodePlayer = node['player'] as int;
  final history = <FlopHistoryLine>[];
  for (final int i in node['path']) {
    final parent = nodes[path.join(',')];
    final actor = parent['player'] as int;
    final a = parent['actions'][i] as List;
    final isHero = actor == nodePlayer;
    history.add((
      seat: seats[actor],
      hero: isHero,
      text: _historyText(isHero, _label(a, parent['pot'], paid[actor])),
    ));
    paid[actor] = a[1] as int;
    path.add(i);
  }
  // Relabel all suits together. A board-only permutation changes blockers.
  const original = 'cdhs';
  final suits = original.split('')..shuffle(random);
  List<String> cards(String str) => [
    for (var i = 0; i < str.length; i += 2)
      str[i] + suits[original.indexOf(str[i + 1])],
  ];
  final p = nodePlayer;
  final actions = node['actions'] as List;
  final n = actions.length;
  List<double> shares(List weights) {
    final total = weights.cast<int>().reduce((a, b) => a + b);
    if (total <= 0) throw const FormatException('Empty strategy');
    return [for (final int w in weights) w / total];
  }

  return FlopPrompt(
    spot: spot,
    board: cards(spot.board),
    hand: cards(row.first),
    player: p,
    pot: (node['pot'] as int) / 100,
    stacks: [for (final value in paid) (9700 - value) / 100],
    history: history,
    actions: [
      for (final action in actions) _label(action, node['pot'], paid[p]),
    ],
    facingBet: actions.first.first == 'fold',
    frequencies: shares(row.sublist(2, 2 + n)),
    rangeFrequencies: shares(node['freq']),
    losses: [for (final int loss in row.skip(2 + n)) loss / 100],
    equity: [for (final int e in node['equity']) e / 10000],
    strong: [for (final int e in node['strong']) e / 10000],
  );
}

class FlopPrompt {
  const FlopPrompt({
    required this.spot,
    required this.board,
    required this.hand,
    required this.player,
    required this.pot,
    required this.stacks,
    required this.history,
    required this.actions,
    required this.facingBet,
    required this.frequencies,
    required this.rangeFrequencies,
    required this.losses,
    required this.equity,
    required this.strong,
  });

  final FlopSpot spot;
  final List<String> board, hand, actions;
  final List<FlopHistoryLine> history;
  final int player;
  final double pot;
  final bool facingBet;
  final List<double> stacks,
      frequencies,
      rangeFrequencies,
      losses,
      equity,
      strong;

  // Allow near-equivalent choices within 1% of the current pot as well
  // as substantial solver mixes. This is a training rule, not a GTO claim.
  bool accepts(int index) =>
      losses[index] <= pot * .01 || frequencies[index] >= .2;
}
