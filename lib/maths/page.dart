import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../study/providers.dart';
import '../study/types.dart';
import 'calculator.dart';
import 'exercises.dart';

class MathsLink extends StatelessWidget {
  const MathsLink({super.key});
  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.calculate_outlined),
    title: const Text('Maths & equity'),
    subtitle: const Text('Drills and showdown calculator · no pack needed'),
    onTap: () => Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const Maths()),
    ),
  );
}

class Maths extends ConsumerStatefulWidget {
  const Maths({super.key});
  @override
  ConsumerState<Maths> createState() => _MathsState();
}

class _MathsState extends ConsumerState<Maths> {
  List<Json>? history;
  final rng = Random();
  final input = TextEditingController();
  String? error;
  bool? correct;
  bool saving = false;
  Concept? current;
  int seed = 0;
  @override
  void initState() {
    super.initState();
    ref.read(storeProvider).setting(mathKey).then((value) {
      if (mounted) {
        setState(
          () =>
              history = (value['records'] as List? ?? []).cast<Json>().toList(),
        );
      }
    });
  }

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
      final store = ref.read(storeProvider);
      final now = store.now();
      final passed = q.accepts(response);
      final rows = <Json>[
        ...history!,
        {
          'concept': current!.name,
          'seed': seed,
          'date': dayOf(now),
          'utcMs': now.millisecondsSinceEpoch,
          'response': response,
          'value': q.value,
          'correct': passed,
        },
      ];
      await store.saveSetting(mathKey, {'records': rows});
      if (!mounted) return;
      setState(() {
        history = rows;
        correct = passed;
        error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not save your response. Try again.');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = history;
    final c = current;
    final q = c == null ? null : exercise(c, seed);
    return Scaffold(
      appBar: AppBar(title: Text(c?.title ?? 'Maths & equity')),
      body: SafeArea(
        child: rows == null
            ? const LinearProgressIndicator()
            : ListView(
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
                          'Choose a short drill. Maths results are kept separate from strategy practice.',
                        ),
                        for (final topic in Concept.values)
                          topicTile(topic, rows),
                        if (rows.isNotEmpty)
                          ExpansionTile(
                            title: const Text('Previous responses'),
                            children: [
                              for (final row in rows.reversed.take(50))
                                ListTile(
                                  title: Text(
                                    '${row['date']} · ${Concept.values.byName(row['concept']).title}',
                                  ),
                                  subtitle: Text(
                                    '${exercise(Concept.values.byName(row['concept']), row['seed']).question}\nYou: ${row['response']} · Answer: ${(row['value'] as num).toStringAsFixed(2)}',
                                  ),
                                ),
                            ],
                          ),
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

  Widget topicTile(Concept topic, List<Json> rows) {
    final attempts = rows.where((r) => r['concept'] == topic.name);
    final due = mathCard(topic, rows).due;
    final today = dayOf(ref.read(storeProvider).now());
    return ListTile(
      title: Text(topic.title),
      subtitle: attempts.isEmpty
          ? null
          : Text(
              '${attempts.where((r) => r['correct'] == true).length}/${attempts.length} correct · ${due.compareTo(today) <= 0 ? "due now" : "due $due"}',
            ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => pick(topic),
    );
  }
}
