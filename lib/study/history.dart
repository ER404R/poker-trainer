/// Milestone 3/4 (spec §5, §6A): Material 3 session summary and study
/// history UI. Pure numbers come from stats.dart; per-hand review cards come
/// from question.dart. Only finished sessions are ever shown here — an
/// assessment in progress never leaks into review (spec §6A).
library;

import 'package:flutter/material.dart';

import '../packs/labels.dart';
import '../packs/pack.dart';
import 'question.dart';
import 'stats.dart';
import 'types.dart';

/// Session summary shown after a completed (and pushed) session: overall
/// statistics, category breakdown, EV coverage, confidence and non-answer
/// counts, a filtered per-hand review with notes and bookmarks, and a retry
/// of the focused set that never reveals prior answers (spec §5, §6, 6A).
class Summary extends StatefulWidget {
  const Summary({
    super.key,
    required this.run,
    required this.pack,
    required this.inspect,
    required this.retry,
    required this.annotate,
  });

  final Run run;
  final Pack pack;
  final void Function(Run run, int index) inspect;
  final ValueChanged<List<Prompt>> retry;
  final Future<void> Function(Run run, int index, String note, bool bookmarked)
  annotate;

  @override
  State<Summary> createState() => _SummaryState();
}

class _NoteOverride {
  const _NoteOverride(this.note, this.bookmarked);
  final String note;
  final bool bookmarked;
}

class _SummaryState extends State<Summary> {
  BreakdownDimension _dim = BreakdownDimension.family;
  ReviewFilter _filter = const ReviewFilter(mistakes: false);
  final Map<int, _NoteOverride> _overrides = <int, _NoteOverride>{};
  int? _expanded;
  bool _saving = false;

  /// Locally refreshed annotation state; falls back to the stored attempt.
  Attempt _attemptAt(int index) {
    final attempt = widget.run.answers[index];
    final override = _overrides[index];
    if (override == null) return attempt;
    return Attempt(
      choice: attempt.choice,
      split: attempt.split,
      sure: attempt.sure,
      assisted: attempt.assisted,
      status: attempt.status,
      note: override.note,
      bookmarked: override.bookmarked,
      date: attempt.date,
      utcMs: attempt.utcMs,
    );
  }

  /// The run with locally saved note/bookmark edits applied, so filters,
  /// the retry set and the displayed cards always see current annotations.
  Run _effectiveRun() {
    if (_overrides.isEmpty) return widget.run;
    return Run(
      id: widget.run.id,
      profile: widget.run.profile,
      seed: widget.run.seed,
      started: widget.run.started,
      mode: widget.run.mode,
      prompts: widget.run.prompts,
      answers: <Attempt>[
        for (var i = 0; i < widget.run.answers.length; i++) _attemptAt(i),
      ],
      index: widget.run.index,
      finished: widget.run.finished,
    );
  }

  Future<void> _saveAnnotation(int index, String note, bool bookmarked) async {
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      await widget.annotate(widget.run, index, note, bookmarked);
      if (!mounted) return;
      setState(() => _overrides[index] = _NoteOverride(note, bookmarked));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editNote(int index) async {
    final attempt = _attemptAt(index);
    final result = await showDialog<({String note, bool bookmarked})>(
      context: context,
      builder: (_) => _NoteDialog(
        hand: widget.run.prompts[index].hand,
        note: attempt.note,
        bookmarked: attempt.bookmarked,
      ),
    );
    if (result == null || !mounted) return;
    await _saveAnnotation(index, result.note, result.bookmarked);
  }

  String _actionLabel(AttemptOutcome outcome) {
    final choice = _attemptAt(outcome.index).choice;
    if (outcome.skipped) return 'Skipped';
    if (outcome.timedOut) return 'Timed out';
    if (outcome.splitEstimate) {
      return 'Estimate: ${outcome.answer.split!.map(percentage).join(' / ')}';
    }
    if (choice == null) return 'No choice';
    for (final node in widget.pack.nodes) {
      if (node.id == outcome.prompt.node &&
          choice >= 0 &&
          choice < node.actions.length) {
        return choiceLabel(node, choice, widget.pack.stackMbb);
      }
    }
    return 'Choice $choice';
  }

  Widget _resultChip(AttemptOutcome outcome) {
    final attempt = _attemptAt(outcome.index);
    final (String label, Color color) = switch (true) {
      _ when outcome.skipped => ('Skipped', Colors.blueGrey),
      _ when outcome.timedOut => ('Timeout', Colors.deepOrange),
      _ when outcome.contradiction => ('Flagged', Colors.purpleAccent),
      _ when outcome.splitEstimate => (
        'Split ${outcome.grade.score!.toStringAsFixed(1)}',
        outcome.mistake ? Colors.redAccent : Colors.tealAccent,
      ),
      _ when outcome.rngTicket => (
        outcome.rngCorrect ? 'Correct ticket' : 'Wrong ticket',
        outcome.rngCorrect ? Colors.tealAccent : Colors.redAccent,
      ),
      _ when outcome.mistake => ('Mistake', Colors.redAccent),
      _ when outcome.grade.label == 'near-tie' => ('Near tie', Colors.blueGrey),
      _ when outcome.supported => ('Supported', Colors.tealAccent),
      _ => ('Unknown', Colors.grey),
    };
    final suffix = attempt.assisted ? ' · assisted' : '';
    return _Chip(label: label + suffix, color: color);
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    if (!run.finished) {
      // Never show an assessment in progress.
      return const Center(
        child: Text(
          'Session in progress — review opens '
          'when it is finished.',
        ),
      );
    }
    final theme = Theme.of(context);
    final effective = _effectiveRun();
    final outcomes = outcomesFor(effective, widget.pack);
    final stats = statsFor(effective, widget.pack);
    final groups = breakdown(effective, widget.pack, _dim);
    final filtered = outcomes.where(_filter.matches).toList();
    final retrySet = retryPrompts(effective, widget.pack, _filter);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${modeName(run.mode)} · ${run.answers.length} responses',
                style: theme.textTheme.headlineSmall,
              ),
            ),
            if (widget.pack.demo)
              const _Chip(label: 'Demo · not personal', color: Colors.amber),
          ],
        ),
        Text(
          '${run.started.year}-${_two(run.started.month)}-${_two(run.started.day)}'
          ' · ${run.profile}',
          style: theme.textTheme.bodySmall,
        ),
        if (run.prompts.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No prompts in this session.'),
            ),
          ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Session statistics', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _Chip(
                      label: 'Supported ${stats.supported}/${stats.choices}',
                      color: Colors.tealAccent,
                    ),
                    _Chip(
                      label: 'Mistakes ${stats.mistakes}',
                      color: Colors.redAccent,
                    ),
                    _Chip(
                      label: stats.meanLoss == null
                          ? 'Mean loss: EV unavailable'
                          : 'Mean loss ${stats.meanLoss!.toStringAsFixed(2)} BB'
                                ' · EV coverage ${(stats.evCoverage * 100).toStringAsFixed(0)}%',
                      color: Colors.blueGrey,
                    ),
                    if (stats.splitCount > 0)
                      _Chip(
                        label:
                            'Split scores ${stats.splitCount}'
                            ' · mean ${stats.meanScore!.toStringAsFixed(1)}',
                        color: Colors.blueGrey,
                      ),
                    if (stats.rngCount > 0)
                      _Chip(
                        label:
                            'RNG tickets ${stats.rngCorrect}/${stats.rngCount}',
                        color: Colors.blueGrey,
                      ),
                    _Chip(
                      label: 'Skipped ${stats.skipped}',
                      color: Colors.grey,
                    ),
                    _Chip(
                      label: 'Timed out ${stats.timedOut}',
                      color: Colors.deepOrange,
                    ),
                    _Chip(
                      label: 'Unknown ${stats.unknown}',
                      color: Colors.grey,
                    ),
                    _Chip(
                      label: 'Assisted ${stats.assisted}',
                      color: Colors.grey,
                    ),
                    if (stats.confidentMistakes > 0)
                      _Chip(
                        label: 'Confident mistakes ${stats.confidentMistakes}',
                        color: Colors.redAccent,
                      ),
                    _Chip(
                      label: 'Unsure correct ${stats.unsureCorrect}',
                      color: Colors.amber,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text('Category breakdown', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        // Wrap (not SegmentedButton) so large text at 360 dp never overflows.
        Wrap(
          spacing: 8,
          children: [
            for (final dim in BreakdownDimension.values)
              _FilterChip(
                label: switch (dim) {
                  BreakdownDimension.family => 'Hands',
                  BreakdownDimension.scenario => 'Scenario',
                  BreakdownDimension.position => 'Position',
                },
                selected: _dim == dim,
                onSelected: (_) => setState(() => _dim = dim),
              ),
          ],
        ),
        const SizedBox(height: 8),
        for (final group in groups)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(group.label),
            subtitle: Text(
              '${group.mistakes}/${group.graded} mistakes'
              '${group.ranked ? '' : ' · under $kWeaknessMinSamples samples, not ranked'}',
            ),
            trailing: Text(
              '${(group.rate * 100).toStringAsFixed(0)}%',
              style: theme.textTheme.titleMedium?.copyWith(
                color: group.rate > 0 ? Colors.redAccent : Colors.tealAccent,
              ),
            ),
          ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: Text('Review', style: theme.textTheme.titleMedium)),
            TextButton(
              onPressed: filtered.isEmpty ? null : () => widget.retry(retrySet),
              child: Text('Retry ${retrySet.length}'),
            ),
          ],
        ),
        Text(
          'Retries hide the previous answer; the original attempt is kept.',
          style: theme.textTheme.bodySmall,
        ),
        Wrap(
          spacing: 8,
          children: [
            _FilterChip(
              label: 'Mistakes',
              selected: _filter.mistakes,
              onSelected: (v) => setState(
                () => _filter = ReviewFilter(
                  mistakes: v,
                  notes: _filter.notes,
                  bookmarks: _filter.bookmarks,
                  timeouts: _filter.timeouts,
                ),
              ),
            ),
            _FilterChip(
              label: 'Notes',
              selected: _filter.notes,
              onSelected: (v) => setState(
                () => _filter = ReviewFilter(
                  mistakes: _filter.mistakes,
                  notes: v,
                  bookmarks: _filter.bookmarks,
                  timeouts: _filter.timeouts,
                ),
              ),
            ),
            _FilterChip(
              label: 'Bookmarks',
              selected: _filter.bookmarks,
              onSelected: (v) => setState(
                () => _filter = ReviewFilter(
                  mistakes: _filter.mistakes,
                  notes: _filter.notes,
                  bookmarks: v,
                  timeouts: _filter.timeouts,
                ),
              ),
            ),
            _FilterChip(
              label: 'Skipped & timeouts',
              selected: _filter.timeouts,
              onSelected: (v) => setState(
                () => _filter = ReviewFilter(
                  mistakes: _filter.mistakes,
                  notes: _filter.notes,
                  bookmarks: _filter.bookmarks,
                  timeouts: v,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (filtered.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('Nothing matches this filter.'),
          ),
        for (final outcome in filtered) _handCard(outcome),
        if (_saving)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: LinearProgressIndicator(),
          ),
      ],
    );
  }

  Widget _handCard(AttemptOutcome outcome) {
    final theme = Theme.of(context);
    final index = outcome.index;
    final attempt = _attemptAt(index);
    final expanded = _expanded == index;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Wrap keeps the header intact at large text on 360 dp.
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              children: [
                Text(
                  '${index + 1}. ${outcome.prompt.hand}',
                  style: theme.textTheme.titleMedium,
                ),
                _resultChip(outcome),
                IconButton(
                  tooltip: attempt.bookmarked ? 'Remove bookmark' : 'Bookmark',
                  icon: Icon(
                    attempt.bookmarked
                        ? Icons.bookmark
                        : Icons.bookmark_border_rounded,
                  ),
                  onPressed: _saving
                      ? null
                      : () => _saveAnnotation(
                          index,
                          attempt.note,
                          !attempt.bookmarked,
                        ),
                ),
                IconButton(
                  tooltip: 'Note',
                  icon: Icon(
                    attempt.note.trim().isNotEmpty
                        ? Icons.sticky_note_2
                        : Icons.sticky_note_2_outlined,
                  ),
                  onPressed: _saving ? null : () => _editNote(index),
                ),
                TextButton(
                  onPressed: () => widget.inspect(widget.run, index),
                  child: const Text('Inspect'),
                ),
              ],
            ),
            Text(
              '${outcome.prompt.node} · answered: ${_actionLabel(outcome)}'
              '${attempt.date.isEmpty ? '' : ' · ${attempt.date}'}'
              '${attempt.sure == null
                  ? ''
                  : attempt.sure!
                  ? ' · sure'
                  : ' · unsure'}',
              style: theme.textTheme.bodySmall,
            ),
            if (attempt.note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  attempt.note,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.secondary,
                  ),
                ),
              ),
            if (expanded) ...[
              const SizedBox(height: 8),
              AnswerCard(
                pack: widget.pack,
                prompt: outcome.prompt,
                answer: attempt,
              ),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: Icon(
                  expanded ? Icons.expand_less : Icons.expand_more_rounded,
                ),
                label: Text(expanded ? 'Hide reference' : 'Show reference'),
                onPressed: () =>
                    setState(() => _expanded = expanded ? null : index),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// History of finished sessions (spec §5 Review): mode and demo separation,
/// recurrence/tendency insights with sample counts, and quick retry of the
/// mistake-focused set per session.
class StudyHistory extends StatefulWidget {
  const StudyHistory({
    super.key,
    this.insights,
    required this.runs,
    required this.pack,
    required this.inspect,
    required this.retry,
    required this.annotate,
  });

  final List<Run> runs;
  final Widget? insights;
  final Pack pack;
  final void Function(Run run, int index) inspect;
  final ValueChanged<List<Prompt>> retry;
  final Future<void> Function(Run run, int index, String note, bool bookmarked)
  annotate;

  @override
  State<StudyHistory> createState() => _StudyHistoryState();
}

class _StudyHistoryState extends State<StudyHistory> {
  Mode? _modeFilter;

  List<Run> get _runs {
    final runs = widget.runs.where((r) => r.finished).toList()
      ..sort((a, b) => b.started.compareTo(a.started));
    if (_modeFilter == null) return runs;
    return runs.where((r) => r.mode == _modeFilter).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final finished = widget.runs.where((r) => r.finished).toList();
    final modes = {for (final r in finished) r.mode};
    final tendencyGroups = widget.pack.demo
        ? <Tendency>[]
        : tendencies(
            finished,
            widget.pack,
          ).where((t) => t.samples > 1).toList();
    final recurrenceGroups = widget.pack.demo
        ? <Recurrence>[]
        : recurrences(finished, widget.pack).where((r) => r.recurring).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text('History', style: theme.textTheme.headlineSmall),
        if (widget.insights != null) widget.insights!,
        if (widget.pack.demo)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: _Chip(
              label: 'Demo pack · results never enter personal statistics',
              color: Colors.amber,
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            _FilterChip(
              label: 'All modes',
              selected: _modeFilter == null,
              onSelected: (_) => setState(() => _modeFilter = null),
            ),
            for (final mode in modes)
              _FilterChip(
                label: modeName(mode),
                selected: _modeFilter == mode,
                onSelected: (_) => setState(() => _modeFilter = mode),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (recurrenceGroups.isNotEmpty) ...[
          Text('Recurring mistakes', style: theme.textTheme.titleMedium),
          for (final rec in recurrenceGroups)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.repeat_rounded,
                color: Colors.redAccent,
              ),
              title: Text('${rec.hand} at ${rec.node}'),
              subtitle: Text(
                '${rec.exercise.title} · ${rec.runIds.length} sessions',
              ),
              children: [
                for (final run in finished.where(
                  (r) => rec.runIds.contains(r.id),
                ))
                  for (final o in outcomesFor(run, widget.pack))
                    if (o.mistake &&
                        !o.assisted &&
                        o.prompt.node == rec.node &&
                        o.prompt.hand == rec.hand &&
                        exerciseOf(o.prompt) == rec.exercise)
                      ListTile(
                        title: Text(
                          '${o.answer.date} · ${run.mode.title} #${o.index + 1}',
                        ),
                        onTap: () => _open(run),
                        trailing: TextButton(
                          onPressed: () => widget.retry([o.prompt]),
                          child: const Text('Retry'),
                        ),
                      ),
              ],
            ),
          const SizedBox(height: 16),
        ],
        if (tendencyGroups.isNotEmpty) ...[
          Text(
            'Tendencies (comparable prompts)',
            style: theme.textTheme.titleMedium,
          ),
          for (final t in tendencyGroups.take(8))
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('${t.hand} at ${t.node}'),
              subtitle: Text(
                '${t.samples} samples · ${t.mistakes} mistakes'
                '${t.labeled ? ' · most chosen: ${t.dominantAction}' : ' · label withheld below $kTendencyMinSamples samples'}',
              ),
              children: [
                const Text('Observed vs reference · percentage point change'),
                TextButton(
                  onPressed: () =>
                      widget.retry([t.evidence.first.outcome.prompt]),
                  child: const Text('Practise this hand'),
                ),
                for (final e in t.expectedShares.entries)
                  ListTile(
                    title: Text(e.key),
                    subtitle: Text(
                      _change(t.observedShares[e.key] ?? 0, e.value),
                    ),
                  ),
                for (final sample in t.evidence)
                  ListTile(
                    title: Text(
                      '${sample.outcome.answer.date} · ${sample.run.mode.title} #${sample.outcome.index + 1}',
                    ),
                    onTap: () => _open(sample.run),
                  ),
              ],
            ),
          const SizedBox(height: 16),
        ],
        Text('Sessions', style: theme.textTheme.titleMedium),
        if (_runs.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('No finished sessions yet.'),
          ),
        for (final run in _runs) _sessionRow(run),
      ],
    );
  }

  void _open(Run run) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(modeName(run.mode))),
        body: SafeArea(
          child: Summary(
            run: run,
            pack: widget.pack,
            inspect: widget.inspect,
            retry: widget.retry,
            annotate: widget.annotate,
          ),
        ),
      ),
    ),
  );

  Widget _sessionRow(Run run) {
    final stats = statsFor(run, widget.pack);
    final mistakes = retryPrompts(
      run,
      widget.pack,
      const ReviewFilter(mistakes: true),
    );
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        onTap: () => _open(run),
        title: Text('${modeName(run.mode)} · ${run.answers.length} responses'),
        subtitle: Text(
          '${run.started.year}-${_two(run.started.month)}-${_two(run.started.day)}'
          ' · ${run.profile}\n'
          '${stats.mistakes} mistakes'
          '${stats.meanLoss == null ? ' · EV unavailable' : ' · mean loss ${stats.meanLoss!.toStringAsFixed(2)} BB'}'
          '${stats.skipped + stats.timedOut > 0 ? ' · ${stats.skipped} skipped, ${stats.timedOut} timeouts' : ''}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Retry mistakes',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: mistakes.isEmpty ? null : () => widget.retry(mistakes),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}

String _two(int v) => v.toString().padLeft(2, '0');

String _change(double share, double expected) {
  final delta = 100 * (share - expected);
  return '${percentage(share)} vs ${percentage(expected)} · ${delta > 0 ? "+" : ""}${delta.toStringAsFixed(1)} pp';
}

/// Note and bookmark editor dialog; owns its controller so disposal follows
/// the dialog lifecycle instead of the caller's awaits.
class _NoteDialog extends StatefulWidget {
  const _NoteDialog({
    required this.hand,
    required this.note,
    required this.bookmarked,
  });

  final String hand;
  final String note;
  final bool bookmarked;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.note,
  );
  late bool _bookmarked = widget.bookmarked;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Hand ${widget.hand}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _controller,
              decoration: const InputDecoration(
                labelText: 'Note',
                hintText: 'Your own reasoning — never graded',
              ),
              minLines: 2,
              maxLines: 4,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Bookmarked'),
              value: _bookmarked,
              onChanged: (v) => setState(() => _bookmarked = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            note: _controller.text,
            bookmarked: _bookmarked,
          )),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(label, style: TextStyle(color: color, fontSize: 12)),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });
  final String label;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: onSelected,
    );
  }
}
