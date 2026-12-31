import 'package:flutter/material.dart';

const terms = <String, String>{
  'NLHE': 'No-limit Texas hold’em. Combine any five of your two cards and the five board cards to make the best hand.',
  'BB · SB': 'Big blind and small blind. BB also measures bets: 3 BB means three times the big blind. Here SB posts 0.5 BB.',
  'BTN': 'Button or dealer position. The small and big blinds sit immediately to its left.',
  'CO · HJ · LJ': 'Cutoff, hijack and lojack, in order moving back from the button. In six-max the cutoff acts after the hijack.',
  'UTG': 'Under the gun: first to act preflop. UTG+1 and UTG+2 are the next early seats in larger games.',
  'RFI': 'Raise first in. Everyone before you folded; a raise to 3 BB includes any blind you already posted.',
  'Complete · check': 'Completing matches the big blind from the small blind. Checking passes the action without adding chips when nothing is owed.',
  '3-bet · 4-bet · 5-bet': 'The blind counts as the first bet preflop. An open is the second bet; the first re-raise is the 3-bet. These are counts, not sizes.',
  'Cold 4-bet': 'A player who did not open or 3-bet makes the 4-bet.',
  'Squeeze · overcall': 'After an open and a call, another player can re-raise (squeeze) or also call (overcall).',
  'Combo · s · o': 'A combo is a specific two-card holding. AKs groups four suited ace-kings; AKo groups twelve offsuit combinations before blockers.',
  'Range · mix': 'A range is a collection of holdings and weights. Playing one hand in multiple ways is mixing, not an instruction to alternate.',
  'Reach': 'A supplied weight for arriving at a decision with a hand. A missing weight is unknown, not zero.',
  'EV': 'Expected value. With comparable action EVs, loss is best minus chosen EV. The result of one deal is not its EV.',
  'RNG': 'Random number generator. Tickets 00–99 map a strategy to actions in a fixed order for execution practice.',
  'Effective stack': 'The maximum each player can match against the other. Heads-up this is the smaller stack.',
  'Rake · cap · drop': 'Rake is a fee collected under specified rules. The cap limits it, and an additional fixed drop may apply.',
  'Out · blocker': 'An out is an unseen card that improves a hand to a target. A blocker is a known card that removes possible holdings.',
  'Equity · pot odds': 'Equity is your expected share at showdown. With no further betting or rake, break-even equity for a call is its cost divided by the final pot.',
  'MDF': 'Minimum defence frequency. In a simple one-bet heads-up bluff model, defend pot ÷ (pot + bet) to deny automatic profit to a zero-equity bluff.',
};

class Glossary extends StatelessWidget {
  const Glossary({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Glossary')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          for (final term in terms.entries)
            ListTile(title: Text(term.key), subtitle: Text(term.value)),
        ],
      ),
    ),
  );
}
