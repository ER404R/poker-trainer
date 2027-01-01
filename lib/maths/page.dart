import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../study/streak.dart';
import 'calculator.dart';
import 'exercises.dart';

class MathsLink extends StatelessWidget {
  const MathsLink({super.key});
  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.calculate_outlined),
    title: const Text('Maths & equity'),
    subtitle: const Text('Drills and showdown calculator'),
    onTap: () => Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const Maths()),
    ),
  );
}

/// Short drills and the equity calculator. Answers are never logged and no
/// history is read back: the only tracked state is each drill's
/// consecutive-correct streak (current and best).
class Maths extends ConsumerStatefulWidget {
  const Maths({super.key});
  @override
  ConsumerState<Maths> createState() => _MathsState();
}

class _MathsState extends ConsumerState<Maths> {
  final rng = Random();
  final input = TextEditingController();
  String? error;
  bool? correct;
  bool saving = false;
  Concept? current;
  int seed = 0;
  Streak? result;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void pick(Concept? c) => setState(() {
    seed = rng.nextInt(1 << 31);
    current = c;
    correct = null;
    error = null;
    result = null;
    input.clear();
  });

  Future<void> check(Exercise q) async {
    if (saving || correct != null) return;
    final response = double.tryParse(input.text.trim().replaceAll(',', '.'));
    if (response == null ||
        !response.isFinite ||
        response < 0 ||
        (q.percent ? response > 100 : response != response.round())) {
      setState(
        () => error = q.percent
            ? 'Enter a percentage from 0 to 100.'
            : 'Enter a whole number.',
      );
      return;
    }
    setState(() => saving = true);
    try {
      final passed = q.accepts(response);
      final streak = await recordDecision(
        ref,
        'maths:${current!.name}',
        correct: passed,
      );
      if (!mounted) return;
      setState(() {
        correct = passed;
        result = streak;
        error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not record the streak. Try again.');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = current;
    final q = c == null ? null : exercise(c, seed);
    return Scaffold(
      appBar: AppBar(title: Text(c?.title ?? 'Maths & equity')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: q == null
              ? [
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.functions),
                    label: const Text('Equity calculator'),
                    onPressed: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const EquityCalculator(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Choose a short drill. Only your streak is kept — answers are not logged.',
                  ),
                  for (final topic in Concept.values) topicTile(topic),
                ]
              : [
                  Text(
                    q.question,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),
                  Text(q.assumption),
                  const SizedBox(height: 18),
                  TextField(
                    controller: input,
                    enabled: correct == null && !saving,
                    keyboardType: TextInputType.numberWithOptions(
                      decimal: q.percent,
                    ),
                    decoration: InputDecoration(
                      labelText: q.percent
                          ? 'Percentage · two decimals'
                          : 'Count',
                      suffixText: q.unit,
                      errorText: error,
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => check(q),
                  ),
                  const SizedBox(height: 12),
                  if (correct == null)
                    FilledButton(
                      onPressed: saving ? null : () => check(q),
                      child: const Text('Check answer'),
                    )
                  else ...[
                    Text(
                      '${correct! ? "Correct" : "Not quite"} · ${q.answer}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(q.explanation),
                    if (result != null)
                      Text('Streak ${result!.current} · Best ${result!.best}'),
                    FilledButton(
                      onPressed: () => pick(c),
                      child: const Text('Another question'),
                    ),
                  ],
                  TextButton(
                    onPressed: saving ? null : () => pick(null),
                    child: const Text('All maths drills'),
                  ),
                ],
        ),
      ),
    );
  }

  Widget topicTile(Concept topic) {
    final value = ref
        .watch(streakProvider('maths:${topic.name}'))
        .asData
        ?.value;
    return ListTile(
      title: Text(topic.title),
      subtitle: value != null && (value.current > 0 || value.best > 0)
          ? Text('Streak ${value.current} · Best ${value.best}')
          : null,
      trailing: const Icon(Icons.chevron_right),
      onTap: () => pick(topic),
    );
  }
}
