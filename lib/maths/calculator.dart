import 'package:flutter/material.dart';

import '../packs/classes.dart';
import 'equity.dart';

/// Input cards may be pasted as As Kh, A♠K♥ or a mix of the two.
List<String> parseCards(String input) {
  final s = input.replaceAll(RegExp(r'[\s,]'), '').toUpperCase();
  if (s.length.isOdd) {
    throw const FormatException('Use rank and suit, e.g. As Kh.');
  }
  final cards = <String>[];
  for (int i = 0; i < s.length; i += 2) {
    final symbol = s[i + 1];
    final suit = 'SHDC'.indexOf(symbol);
    if (!ranks.contains(s[i]) || (suit < 0 && !suits.contains(symbol))) {
      throw FormatException(
        'Unknown card ${s.substring(i, i + 2)}. Use T for ten.',
      );
    }
    cards.add(s[i] + (suit < 0 ? symbol : suits[suit]));
  }
  return cards;
}

Map<String, double> parseRange(String input) {
  final weights = <String, double>{};
  for (final term in input.trim().split(RegExp(r'[,\s]+'))) {
    final parts = term.split(':');
    final hand = parts.first;
    final percent = parts.length == 1 ? 100.0 : double.tryParse(parts.last);
    if (!handNames.contains(hand) ||
        parts.length > 2 ||
        weights.containsKey(hand) ||
        percent == null ||
        !percent.isFinite ||
        percent <= 0 ||
        percent > 100) {
      throw FormatException(
        'Invalid or repeated class “$term”. Example: AA AKs:50 AKo:25',
      );
    }
    weights[hand] = percent / 100;
  }
  return weights;
}

class EquityCalculator extends StatefulWidget {
  const EquityCalculator({super.key});
  @override
  State<EquityCalculator> createState() => _EquityCalculatorState();
}

class _EquityCalculatorState extends State<EquityCalculator> {
  final hero = TextEditingController(text: 'As Kh');
  final board = TextEditingController(text: 'Qh Js 2c');
  final villain = TextEditingController(text: 'Qc Qd');
  final range = TextEditingController(text: 'QQ JJ AKs:50');
  bool weighted = false;
  EquityJob? job;
  String? message;
  EquityResult? result;
  static const seed = 41;

  @override
  void dispose() {
    job?.cancel();
    job = null;
    for (final c in [hero, board, villain, range]) {
      c.dispose();
    }
    super.dispose();
  }

  void reset([String? status]) => setState(() {
    result = null;
    message = status;
  });

  Future<void> run() async {
    if (job != null) return;
    reset();
    EquityJob? pending;
    try {
      final h = parseCards(hero.text), b = parseCards(board.text);
      final v = weighted ? null : parseCards(villain.text);
      final cards = [...h, ...b, ...?v];
      if (h.length != 2 ||
          v != null && v.length != 2 ||
          !{0, 3, 4, 5}.contains(b.length)) {
        throw const FormatException(
          'Use two hole cards per hand and 0, 3, 4 or 5 board cards.',
        );
      }
      if (cards.toSet().length != cards.length) {
        throw const FormatException('Cards cannot repeat.');
      }
      pending = calculateEquity(
        hero: h,
        board: b,
        villain: v,
        weights: weighted ? parseRange(range.text) : null,
        seed: seed,
        trials: 20000,
      );
      setState(() => job = pending);
      final value = await pending.result;
      if (mounted && job == pending) setState(() => result = value);
    } catch (e) {
      if (mounted && job == pending) {
        reset(e is FormatException ? e.message : '$e');
      }
    } finally {
      if (mounted && job == pending) setState(() => job = null);
    }
  }

  Widget field(TextEditingController c, String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: TextField(
      controller: c,
      enabled: job == null,
      autocorrect: false,
      minLines: 1,
      maxLines: c == range ? 5 : 1,
      onChanged: (_) => reset(),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Heads-up equity')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text(
            'Showdown only · no folding, rake or future betting. A tie counts as half.',
          ),
          const Text('Suits: s ♠, h ♥, d ♦, c ♣. T means ten.'),
          field(hero, 'Hero cards'),
          field(board, 'Board · optional'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Against a weighted range'),
            value: weighted,
            onChanged: job != null
                ? null
                : (v) {
                    weighted = v;
                    reset();
                  },
          ),
          if (weighted) ...[
            const Text(
              'Enter classes separated by spaces. AKs:50 gives each available suited AK combo half weight. No suffix means 100%. Blocked cards are removed before normalizing.',
            ),
            field(range, 'Classes and percentages'),
          ] else
            field(villain, 'Opponent cards'),
          if (job == null)
            FilledButton(onPressed: run, child: const Text('Calculate equity'))
          else ...[
            const LinearProgressIndicator(),
            OutlinedButton(
              onPressed: () {
                final current = job;
                job = null;
                current?.cancel();
                reset('Cancelled');
              },
              child: const Text('Cancel'),
            ),
          ],
          const SizedBox(height: 12),
          if (message != null) Text(message!),
          if (result case final r?) ...[
            Text(
              'Hero equity ${(100 * r.equity).toStringAsFixed(2)}%',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text('${r.combinations} legal opponent combinations'),
            Text(
              r.exact
                  ? 'Exact · ${r.trials} outcomes enumerated'
                  : 'Estimate · ${r.trials} trials · seed $seed\nApprox. 95% margin ±${(100 * r.uncertainty).toStringAsFixed(2)} percentage points',
            ),
          ],
        ],
      ),
    ),
  );
}
