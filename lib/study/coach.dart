import 'dart:math';

import 'package:flutter/material.dart';

import '../packs/classes.dart';
import '../packs/labels.dart' show preflopSpotLabel;
import '../packs/pack.dart';
import 'diagnostic.dart';
import 'grid_score.dart';
import 'matrix.dart';
import 'repair.dart';
import 'schedule.dart';
import 'store.dart';
import 'types.dart';

typedef Launch = void Function(Mode mode, int seed, List<Prompt> prompts);

/// Reconstruct the recommendation from the same frozen evidence on relaunch.
/// A session stores both the seed and the selection reason for each prompt.
int dailySeed(String profile, String date) =>
    '$profile/$date'.codeUnits.fold(0, (v, c) => (v * 31 + c) & 0x7fffffff);

class Coach extends StatefulWidget {
  const Coach({
    super.key,
    required this.pack,
    required this.store,
    required this.runs,
    required this.launch,
    required this.review,
    required this.demo,
    this.retention = false,
  });
  final Pack pack;
  final StudyStore store;
  final List<Run> runs;
  final Launch launch;
  final void Function(Run) review;
  final bool demo, retention;
  @override
  State<Coach> createState() => _CoachState();
}

class _CoachState extends State<Coach> {
  Pack get pack => widget.pack;
  StudyStore get store => widget.store;
  List<Run> get runs => widget.runs;
  String get skipKey => 'baseline:${pack.key}';
  bool skipped = false;
  final expandedCards = <String>{};
  Schedule? plan;
  String today = '';
  int get seed => dailySeed(pack.key, today);
  late final AppLifecycleListener listener;

  @override
  void initState() {
    super.initState();
    listener = AppLifecycleListener(onResume: load);
    load();
  }

  @override
  void didUpdateWidget(Coach oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (runs.length != oldWidget.runs.length ||
        pack.key != oldWidget.pack.key) {
      load();
    }
  }

  @override
  void dispose() {
    listener.dispose();
    super.dispose();
  }

  Future<void> load() async {
    today = dayOf(store.now());
    if (widget.demo) return;
    final prefs = await store.setting(skipKey);
    final drawings = await store.drawings(pack.key);
    if (!mounted) return;
    final result = schedule(
      pack,
      runs,
      today,
      drawings: [
        for (final d in drawings.reversed)
          (
            node: d.node,
            date: d.date,
            score: scoreGrid(spot(d.node), d.answers).score,
          ),
      ],
    );
    setState(() {
      plan = result;
      skipped = prefs['skip'] == true;
    });
  }

  Spot spot(String node) => pack.nodes.firstWhere((s) => s.id == node);
  Future<void> reconstruct(Spot node) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => StudyMatrix(
          pack: pack,
          spot: node,
          reconstruct: true,
          onSave: (v) => store.draw(pack.key, node.id, v),
          onPractise: (hands) {
            Navigator.pop(context);
            final random = Random(seed);
            widget.launch(Mode.repair, seed, [
              for (final hand in hands) gapPrompt(node, hand, random),
            ]);
          },
        ),
      ),
    );
    if (mounted) await load();
  }

  Prompt gapPrompt(
    Spot node,
    String hand,
    Random random, {
    Mode mode = Mode.drill,
    String reason = 'range gap',
  }) {
    final cards = holdings(hand);
    final deal = cards[random.nextInt(cards.length)];
    return Prompt(
      node: node.id,
      hand: hand,
      first: deal.$1,
      second: deal.$2,
      ticket: random.nextInt(100),
      mode: mode,
      reason: reason,
    );
  }

  Widget _retention(Schedule data) => ExpansionTile(
    title: const Text('Retention over time'),
    subtitle: Text(
      '${data.activeDays} active ${data.activeDays == 1 ? 'day' : 'days'}',
    ),
    children: [
      ListTile(
        title: Text('Retained: ${data.retained}'),
        subtitle: Text(
          'Corrected today: ${data.correctedToday} · Remembered later: ${data.rememberedLater}',
        ),
      ),
      const Text(
        'Only unassisted first scheduled attempts count as later recall. Two later successes are needed, the last at least seven days after the mistake.',
      ),
      for (final c in data.cards)
        ExpansionTile(
          key: ValueKey(c.id),
          onExpansionChanged: (open) => setState(() {
            if (open) {
              expandedCards.add(c.id);
            } else {
              expandedCards.remove(c.id);
            }
          }),
          title: Text(
            '${preflopSpotLabel(spot(c.node))} · ${c.hand} · ${c.exercise}',
          ),
          subtitle: Text(
            '${c.retained ? "Retained" : "${c.streak} scheduled successes"} · due ${c.due}',
          ),
          children: [
            if (c.exercise == 'range')
              TextButton(
                onPressed: () => reconstruct(spot(c.node)),
                child: const Text('Redraw'),
              )
            else if (expandedCards.contains(c.id)) ...[
              TextButton(
                onPressed: () => widget.launch(Mode.repair, seed, [
                  gapPrompt(
                    spot(c.node),
                    c.hand,
                    Random(seed),
                    mode: switch (c.exercise) {
                      'frequency' => Mode.frequency,
                      'rng' => Mode.rng,
                      _ => Mode.drill,
                    },
                    reason: 'retention retry',
                  ),
                ]),
                child: const Text('Practise this hand'),
              ),
              for (final r in runs)
                for (final (i, p) in r.prompts.take(r.answers.length).indexed)
                  if (p.node == c.node &&
                      p.hand == c.hand &&
                      (p.mode == Mode.frequency
                              ? 'frequency'
                              : p.mode == Mode.rng
                              ? 'rng'
                              : 'decision') ==
                          c.exercise)
                    ListTile(
                      title: Text(
                        '${r.answers[i].date} · ${r.mode.title} #${i + 1}',
                      ),
                      subtitle: Text(p.reason),
                      onTap: () => widget.review(r),
                    ),
            ],
          ],
        ),
    ],
  );

  Widget report(Run base, Run check) {
    final before = evidence(pack, base);
    final after = evidence(pack, check);
    final oldFamilies = evidence(pack, base, family: true);
    final newFamilies = evidence(pack, check, family: true);
    final families = oldFamilies.keys.toSet().intersection(
      newFamilies.keys.toSet(),
    );
    final keys = base.prompts.map((p) => p.key).toSet();
    final overlap = check.prompts.where((p) => keys.contains(p.key)).length;
    final matched = before.keys.toSet().intersection(after.keys.toSet());
    return ExpansionTile(
      title: const Text('Checkpoint vs baseline'),
      subtitle: Text(
        '${check.answers.length} prompts · $overlap repeated hands · ${matched.length} comparable groups',
      ),
      children: [
        const Text('Errors / graded, baseline → checkpoint'),
        for (final group in matched)
          ListTile(
            title: Text(group),
            subtitle: Text(
              '${before[group]!.errors}/${before[group]!.count} → ${after[group]!.errors}/${after[group]!.count}',
            ),
          ),
        const Text('By hand family and exercise'),
        for (final family in families)
          ListTile(
            title: Text(family),
            subtitle: Text(
              '${oldFamilies[family]!.errors}/${oldFamilies[family]!.count} → ${newFamilies[family]!.errors}/${newFamilies[family]!.count}',
            ),
          ),
        if (matched.length != before.length ||
            matched.length != after.length ||
            families.length != oldFamilies.length ||
            families.length != newFamilies.length)
          const Text('Coverage differs. Unmatched groups excluded.'),
        TextButton(
          onPressed: () => widget.review(check),
          child: const Text('Review checkpoint'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = plan;
    if (!widget.demo && data == null) return const LinearProgressIndicator();
    if (widget.retention) {
      return data == null ? const SizedBox.shrink() : _retention(data);
    }
    final last = runs.firstOrNull;
    final repair = last == null ? <Prompt>[] : repairRound(pack, last, runs);
    final base = runs
        .where(
          (r) =>
              r.mode == Mode.diagnostic && r.answers.length == r.prompts.length,
        )
        .firstOrNull;
    final check = runs
        .where(
          (r) =>
              r.mode == Mode.checkpoint &&
              r.answers.length == r.prompts.length &&
              r.id > (base?.id ?? 0),
        )
        .firstOrNull;
    final test = check ?? base;
    final opening = test == null ? null : weakestOpening(pack, test);
    final days = {
      for (final run in runs)
        if (run.id > (test?.id ?? 0) && run.mode != Mode.repair)
          for (final a in run.answers)
            if (!a.assisted && a.status == 'answered') a.date,
    }..removeAll(test?.answers.map((a) => a.date) ?? const []);
    final baseline = base == null ? diagnostic(pack, seed, runs) : <Prompt>[];
    final daily = data?.daily(seed) ?? <Prompt>[];
    final weak = data?.weak.firstOrNull;
    final shortDue = data?.due.where((c) => c.exercise != 'range').length ?? 0;
    final offer = !widget.demo && !skipped && base == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (base == null && baseline.isNotEmpty && !skipped)
          Card(
            child: Column(
              children: [
                ListTile(
                  key: const ValueKey('baseline'),
                  title: Text(
                    '${widget.demo ? "Demo · " : ""}Baseline · ${baseline.length} questions',
                  ),
                  subtitle: const Text(
                    'Find hands to revisit. Answers stay hidden until submission.',
                  ),
                  onTap: () => widget.launch(Mode.diagnostic, seed, baseline),
                ),
                if (offer)
                  TextButton(
                    onPressed: () async {
                      await store.saveSetting(skipKey, {'skip': true});
                      if (mounted) setState(() => skipped = true);
                    },
                    child: const Text('Skip for now'),
                  ),
              ],
            ),
          ),
        if (base == null && skipped && baseline.isNotEmpty)
          TextButton(
            onPressed: () => widget.launch(Mode.diagnostic, seed, baseline),
            child: Text('Take baseline · ${baseline.length} questions'),
          ),
        if (data != null && !offer && daily.isNotEmpty) ...[
          Text(
            '$shortDue short ${shortDue == 1 ? 'review' : 'reviews'} due · ${data.activeDays} active ${data.activeDays == 1 ? 'day' : 'days'}',
          ),
          Text(
            weak == null
                ? 'Explore available positions and boundaries.'
                : '${weak.actor} · ${weak.scenario} · ${weak.exercise}: ${weak.errors}/${weak.attempts} recent errors.',
          ),
          FilledButton(
            key: const ValueKey('daily'),
            onPressed: () => widget.launch(Mode.daily, seed, daily),
            child: Text('Start daily · ${daily.length} questions'),
          ),
          Text(
            'Corrected today: ${data.correctedToday} · Remembered later: ${data.rememberedLater}',
          ),
          for (final c in data.due.where((c) => c.exercise == 'range'))
            ListTile(
              title: Text(
                'Reconstruction due · ${preflopSpotLabel(spot(c.node))}',
              ),
              onTap: () => reconstruct(spot(c.node)),
            ),
        ],
        if (repair.isNotEmpty && last != null)
          ListTile(
            title: Text('Try these hands again · ${repair.length} questions'),
            subtitle: const Text(
              'Optional repair round. A correction does not clear scheduled review.',
            ),
            onTap: () => widget.launch(Mode.repair, last.seed, repair),
          ),
        if (repair.isEmpty &&
            last != null &&
            !widget.demo &&
            data!.cards.any((card) => card.lastError == today))
          const Text(
            'Mistakes stay due tomorrow, even without enough unrelated questions for a repair round.',
          ),
        if (opening != null)
          ListTile(
            title: Text('Reconstruct ${opening.actor} opening range'),
            subtitle: const Text(
              'Based on the latest assessment. Practise the three largest gaps.',
            ),
            onTap: () => reconstruct(opening),
          ),
        if (base != null && days.length >= 7)
          ListTile(
            title: Text(
              'Optional checkpoint · ${base.prompts.length} questions',
            ),
            subtitle: Text(
              '${days.length} more study days · same exercise mix',
            ),
            onTap: () => widget.launch(
              Mode.checkpoint,
              seed,
              diagnostic(pack, seed, runs, baseline: base),
            ),
          ),
        if (base != null && check != null) report(base, check),
        if (test != null)
          TextButton(
            onPressed: () => widget.review(test),
            child: Text('Review ${test.mode.title.toLowerCase()} evidence'),
          ),
      ],
    );
  }
}
