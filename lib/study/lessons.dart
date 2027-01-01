import 'package:flutter/material.dart';

class Lesson {
  const Lesson(
    this.title,
    this.definition,
    this.example,
    this.limit,
    this.question,
    this.options,
    this.correct,
    this.explanation,
  );
  final String title, definition, example, limit, question, explanation;
  final List<String> options;
  final int correct;
}

const lessons = [
  Lesson(
    'Count combinations',
    'A hand class groups actual two-card holdings. A pair has six suit combinations, a suited class four and an offsuit class twelve.',
    'A range containing every AKs and half the AKo holdings contains 4 + 0.5 × 12 = 10 combinations.',
    'These counts assume no known cards. A decision reached after earlier action may also need reach weights.',
    'Which adds more combinations: every QQ or half of QJo?',
    ['Every QQ', 'Half of QJo', 'They add the same'],
    2,
    'QQ has six combinations. Half of twelve QJo combinations is also six.',
  ),
  Lesson(
    'Position and action',
    'Before the flop, action starts to the left of the big blind. Each live seat behind you can still change the price.',
    'After UTG and HJ fold six-handed, CO acts with BTN, SB and BB still waiting. If CO opens and BTN calls, the blinds still decide.',
    'The number of players waiting does not tell us how they will respond or how many will see a flop.',
    'An unopened pot reaches BTN. How many opponents are still to act?',
    ['One', 'Two', 'Three'],
    1,
    'Both blinds still have a decision.',
  ),
  Lesson(
    'Reading a mixed hand',
    'One action at 100% means always take it. When two or more actions have a share, any of them counts as correct.',
    'At 70% fold and 30% raise, folding is the main play. Raising is the less common play, not a mistake.',
    'The trainer drops actions below 20% and redistributes their share. For example, 95% fold and 5% raise becomes 100% fold.',
    'At 70% fold and 30% raise, which actions keep your streak?',
    ['Fold', 'Raise', 'Both'],
    2,
    'Both actions are in the range. The percentages tell you how often to use each one.',
  ),
  Lesson(
    'Price versus realization',
    'Pot odds give the break-even equity for a call that ends the betting. Equity realization describes how much of a hand’s raw equity translates into value during play.',
    'If the pot includes a bet and totals 100 BB, calling 50 BB gives a final pot of 150 BB. Break-even equity is 50 ÷ 150 = 33.33%.',
    'This calculation ignores rake and later betting. Having that much raw equity alone does not justify a call with streets to come.',
    'If the pot is 90 BB including the bet and you call 30 BB, what equity breaks even with no more bets or rake?',
    ['33.33%', '25%', '50%'],
    1,
    '30 ÷ (90 + 30) = 25%.',
  ),
  Lesson(
    'Blockers',
    'A known card removes every opposing combination that contains it.',
    'Holding A♠ leaves three aces. That reduces possible AA from six combinations to three.',
    'Removing combinations is not enough to determine an opponent’s action frequencies.',
    'With one ace known and no kings known, how many combinations of AK remain, suited or not?',
    ['Twelve', 'Sixteen', 'Nine'],
    0,
    'Three available aces times four available kings gives twelve.',
  ),
  Lesson(
    'Effective stacks',
    'Heads-up, the smaller starting stack caps what each player can contribute against the other.',
    'With 100 and 200 BB to start, at most 100 BB per player can be matched. After both put in 3 BB, another 97 BB can be matched.',
    'Extra players can create side pots. This example does not substitute a solved strategy at another depth.',
    'Starting heads-up with 80 and 120 BB, both have put in 12 BB. How much more can each match?',
    ['80 BB', '108 BB', '68 BB'],
    2,
    '80 − 12 = 68 BB.',
  ),
];

class LessonLink extends StatelessWidget {
  const LessonLink({super.key});
  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.school_outlined),
    title: const Text('Lessons'),
    subtitle: const Text('Six concepts · worked examples and drills'),
    onTap: () => Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Lessons')),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [for (final lesson in lessons) _Card(lesson)],
            ),
          ),
        ),
      ),
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card(this.lesson);
  final Lesson lesson;
  @override
  Widget build(BuildContext context) => Card(
    child: ExpansionTile(
      title: Text(lesson.title),
      childrenPadding: const EdgeInsets.all(16),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(lesson.definition),
        const SizedBox(height: 12),
        Text(lesson.example),
        const SizedBox(height: 12),
        Text(
          lesson.limit,
          style: TextStyle(color: Theme.of(context).colorScheme.secondary),
        ),
        const Divider(),
        FilledButton.tonal(
          onPressed: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => _Recall(lesson)),
          ),
          child: const Text('Try a recall drill'),
        ),
      ],
    ),
  );
}

class _Recall extends StatefulWidget {
  const _Recall(this.lesson);
  final Lesson lesson;
  @override
  State<_Recall> createState() => _RecallState();
}

class _RecallState extends State<_Recall> {
  int? pick;
  @override
  Widget build(BuildContext context) {
    final l = widget.lesson;
    return Scaffold(
      appBar: AppBar(title: const Text('Recall drill')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(l.question, style: Theme.of(context).textTheme.titleLarge),
            for (final (i, option) in l.options.indexed)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: FilledButton.tonal(
                  onPressed: pick == null
                      ? () => setState(() => pick = i)
                      : null,
                  child: Text(option),
                ),
              ),
            if (pick != null) ...[
              const SizedBox(height: 16),
              Text(
                '${pick == l.correct ? "Correct" : "Check the example"} · ${l.explanation}',
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Back to lessons'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
