/// Milestone 3/4 (spec §5, §6A): Material 3 session summary and study
/// history UI. Pure numbers come from stats.dart; per-hand review cards come
/// from question.dart. Only finished sessions are ever shown here — an
/// assessment in progress never leaks into review (spec §6A).
library;

import 'package:flutter/material.dart';

import '../packs/labels.dart';
import '../packs/pack.dart';
import 'feedback.dart' show isNearTie;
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

  /// Mistakes lead by default when the session has them; a clean session
  /// opens on every hand so nothing hides behind a filter.
  late ReviewFilter _filter = ReviewFilter(
    mistakes: statsFor(widget.run, widget.pack).mistakes > 0,
  );
  final Map<int, _NoteOverride> _overrides = <int, _NoteOverride>{};
  int? _expanded;
  bool _saving = false;

  /// Practice runs are unscored: no annotation actions, only the note.
  bool get _practice => widget.run.filters['practice'] == true;

  /// True when the review set is exactly the mistake filter: the retry
  /// button then names the set as mistakes.
  bool get _mistakesOnly =>
      _filter.mistakes &&
      !_filter.notes &&
      !_filter.bookmarks &&
      !_filter.timeouts;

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
    // Brief §7: the new verdict vocabulary — 'Not in chart', 'Also
    // acceptable', 'Correct', 'No data' — replacing In range / Near tie /
    // Error / Unknown.
    final (String label, Color color) = switch (true) {
      _ when outcome.skipped => ('Skipped', Colors.blueGrey.shade100),
      _ when outcome.timedOut => ('Timeout', Colors.amber.shade200),
      _ when outcome.contradiction => ('Not graded', Colors.blueGrey.shade100),
      _ when outcome.splitEstimate => (
        'Split ${outcome.grade.score!.toStringAsFixed(1)}',
        outcome.mistake ? Colors.red.shade200 : Colors.tealAccent,
      ),
      _ when outcome.rngTicket => (
        outcome.rngCorrect ? 'Correct ticket' : 'Ticket miss',
        outcome.rngCorrect
            ? Colors.tealAccent
            : outcome.supported || isNearTie(outcome.grade)
            ? Colors.amber.shade200
            : Colors.red.shade200,
      ),
      _ when outcome.mistake => ('Not in chart', Colors.red.shade200),
      _ when outcome.grade.label == 'near-tie' => (
        'Also acceptable',
        Colors.tealAccent,
      ),
      _ when outcome.supported => ('Correct', Colors.tealAccent),
      _ => ('No data', Colors.grey),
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
    // Practice runs carry no saved annotations: the summary keeps its
    // unscored note and hides every annotation action.
    final practice = _practice;
    final effective = _effectiveRun();
    final outcomes = outcomesFor(effective, widget.pack);
    final stats = statsFor(effective, widget.pack);
    final groups = breakdown(effective, widget.pack, _dim);
    final filtered = outcomes.where(_filter.matches).toList();
    // Brief §7: the mistakes filter leads with sure-but-wrong answers.
    if (_filter.mistakes) {
      final confident = filtered
          .where((AttemptOutcome o) => o.confidentMistake)
          .toList();
      final rest = filtered
          .where((AttemptOutcome o) => !o.confidentMistake)
          .toList();
      filtered
        ..clear()
        ..addAll(confident)
        ..addAll(rest);
    }
    final retrySet = retryPrompts(effective, widget.pack, _filter);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        // The demo caveat sits on its own line: beside the headline it
        // squeezed the title into a tall narrow wrap on 360 dp.
        Text(
          '${modeName(run.mode)} · ${_plural(run.answers.length, 'response')}',
          style: theme.textTheme.headlineMedium,
        ),
        if (widget.pack.demo)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _Chip(label: 'Demo · not personal', color: Colors.amber),
            ),
          ),
        Text(
          '${run.started.year}-${_two(run.started.month)}-${_two(run.started.day)}',
          style: theme.textTheme.bodySmall,
        ),
        // Practice runs (brief §3): the summary says plainly that nothing
        // reached Review.
        if (run.filters['practice'] == true)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Practice — not saved to Review',
              key: ValueKey<String>('practice-note'),
              style: TextStyle(color: Colors.grey),
            ),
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
                // Mistakes lead the summary (brief §7). Mean loss appears
                // only when EVs exist: the shipped charts carry none, and a
                // permanent '—' is noise, not information.
                Row(
                  children: [
                    Expanded(
                      child: _BigStat(
                        label: 'Mistakes',
                        value: '${stats.mistakes}',
                      ),
                    ),
                    if (stats.meanLoss != null)
                      Expanded(
                        child: _BigStat(
                          label: 'Mean loss',
                          value: '${stats.meanLoss!.toStringAsFixed(2)} BB',
                        ),
                      ),
                    Expanded(
                      child: _BigStat(
                        label: 'Best streak',
                        value: '${bestStreakFor(run, widget.pack)}',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // The chip wall is trimmed to coverage and assistance; every
                // other count lives in the per-hand review below. Zero EV
                // coverage is hidden with the mean loss it would explain.
                if (stats.evKnown > 0 || stats.assisted > 0)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (stats.evKnown > 0)
                        _Chip(
                          label:
                              'EV coverage '
                              '${(stats.evCoverage * 100).toStringAsFixed(0)}%',
                          color: Colors.blueGrey,
                        ),
                      if (stats.assisted > 0)
                        _Chip(
                          label: 'Assisted ${stats.assisted}',
                          color: Colors.grey,
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        // Category breakdown is a secondary insight: collapsed by default so
        // the first relevant hand stays immediately visible.
        ExpansionTile(
          key: const ValueKey('breakdown-tile'),
          tilePadding: EdgeInsets.zero,
          title: Text('Category breakdown', style: theme.textTheme.titleMedium),
          children: [
            // Wrap (not SegmentedButton) so large text at 360 dp never
            // overflows.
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
                  group.mistakes == 0
                      ? '${group.graded} ${group.graded == 1 ? 'answer' : 'answers'}, none wrong'
                      : '${group.mistakes} of ${group.graded} '
                            '${group.graded == 1 ? 'answer' : 'answers'} wrong'
                            '${group.ranked ? '' : ' · under $kWeaknessMinSamples samples, not ranked'}',
                ),
                trailing: Text(
                  '${(group.rate * 100).toStringAsFixed(0)}%',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: group.rate > 0
                        ? Colors.redAccent
                        : Colors.tealAccent,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: Text('Review', style: theme.textTheme.titleMedium)),
            TextButton(
              onPressed: filtered.isEmpty ? null : () => widget.retry(retrySet),
              // The retry set is exactly the filtered hands: name them as
              // mistakes only when the filter is mistakes-only.
              child: Text(
                _mistakesOnly
                    ? 'Retry ${_plural(retrySet.length, 'mistake')}'
                    : 'Retry ${retrySet.length}',
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          children: [
            _FilterChip(
              label: 'All hands',
              selected:
                  !_filter.mistakes &&
                  !_filter.notes &&
                  !_filter.bookmarks &&
                  !_filter.timeouts,
              onSelected: (_) => setState(
                () => _filter = const ReviewFilter(
                  mistakes: false,
                  notes: false,
                  bookmarks: false,
                  timeouts: false,
                ),
              ),
            ),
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
            if (!practice) ...[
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
            ],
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
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              // A mistakes-only filter over a clean session is not an empty
              // filter: say so plainly instead of 'nothing matches'.
              stats.mistakes == 0 && _mistakesOnly
                  ? 'No mistakes in this session — nothing to retry.'
                  : 'Nothing matches this filter.',
            ),
          ),
        for (final outcome in filtered) _handCard(outcome),
        // The retry contract lives below the answers, not above them.
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Retries hide the previous answer; the original attempt is kept.',
            style: theme.textTheme.bodySmall,
          ),
        ),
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
                // Brief §7: 'Inspect' becomes 'See chart'.
                TextButton(
                  onPressed: () => widget.inspect(widget.run, index),
                  child: const Text('See chart'),
                ),
              ],
            ),
            Text(
              '${_spotLabel(widget.pack, outcome.prompt.node)}\n'
              '${outcome.skipped || outcome.timedOut ? '' : 'You: '}${_actionLabel(outcome)}'
              '${attempt.sure == null
                  ? ''
                  : attempt.sure!
                  ? ' · sure'
                  : ' · unsure'}',
              style: theme.textTheme.bodyMedium,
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
              // Brief §7: bookmark and note live inside the expanded card —
              // never for practice runs, which save no annotations.
              if (!_practice)
                Row(
                  children: [
                    IconButton(
                      tooltip: attempt.bookmarked
                          ? 'Remove bookmark'
                          : 'Bookmark',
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
                  ],
                ),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: Icon(
                  expanded ? Icons.expand_less : Icons.expand_more_rounded,
                ),
                label: Text(expanded ? 'Hide feedback' : 'Show feedback'),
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
    this.onPrimary,
    required this.runs,
    required this.pack,
    required this.inspect,
    required this.retry,
    required this.annotate,
  });

  final List<Run> runs;
  final Widget? insights;

  /// Empty-state CTA (brief §7): status line plus one FilledButton.
  final VoidCallback? onPrimary;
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

  // Practice runs never enter the Review listing: only the best streak is
  // written for them, and that lives in setup, not here.
  List<Run> get _runs {
    final runs =
        widget.runs
            .where((r) => r.finished && r.filters['practice'] != true)
            .toList()
          ..sort((a, b) => b.started.compareTo(a.started));
    if (_modeFilter == null) return runs;
    return runs.where((r) => r.mode == _modeFilter).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final finished = widget.runs
        .where((r) => r.finished && r.filters['practice'] != true)
        .toList();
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
        Text('Review', style: theme.textTheme.headlineMedium),
        if (widget.pack.demo)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: _Chip(
              label: 'Demo pack · results never enter personal statistics',
              color: Colors.amber,
            ),
          ),
        // Empty state: one purpose line plus one CTA. Retention insights,
        // mode filters and empty insight sections stay hidden until a
        // finished session exists to fill them.
        if (finished.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Finished drills land here: mistakes, notes and '
                      'trends per session.',
                      key: const ValueKey<String>('review-empty-note'),
                      style: theme.textTheme.bodyMedium,
                    ),
                    if (widget.onPrimary != null) ...[
                      const SizedBox(height: 12),
                      FilledButton(
                        key: const ValueKey<String>('review-empty-cta'),
                        onPressed: widget.onPrimary,
                        child: const Text('Start a drill'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          )
        else ...[
          // Mode filter only when sessions actually span modes.
          if (modes.length > 1) ...[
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
          ],
          const SizedBox(height: 16),
          // Sessions lead: the list is the primary content.
          Text('Sessions', style: theme.textTheme.titleMedium),
          if (_runs.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text('No sessions in this mode.'),
            )
          else
            for (final run in _runs) _sessionRow(run),
          // Secondary insights below the sessions.
          if (widget.insights != null) ...[
            const SizedBox(height: 16),
            widget.insights!,
          ],
          if (recurrenceGroups.isNotEmpty) ...[
            Text('Recurring mistakes', style: theme.textTheme.titleMedium),
            for (final rec in recurrenceGroups)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.repeat_rounded,
                  color: Colors.redAccent,
                ),
                title: Text(
                  '${rec.hand} · ${_spotLabel(widget.pack, rec.node)}',
                ),
                subtitle: Text(
                  '${rec.exercise.title} · ${_plural(rec.runIds.length, 'session')}',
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
                title: Text('${t.hand} · ${_spotLabel(widget.pack, t.node)}'),
                subtitle: Text(
                  '${_plural(t.samples, 'sample')} · '
                  '${_plural(t.mistakes, 'mistake')}'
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
        ],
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
    // Brief §7: mode · date over hands and mistakes — no pack key, no
    // mean loss unless EVs exist.
    final String date =
        '${run.started.year}-${_two(run.started.month)}-${_two(run.started.day)}';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        onTap: () => _open(run),
        title: Text('${modeName(run.mode)} · $date'),
        subtitle: Text(
          '${_plural(run.answers.length, 'hand')} · '
          '${_plural(stats.mistakes, 'mistake')}'
          '${stats.meanLoss == null ? '' : ' · mean loss ${stats.meanLoss!.toStringAsFixed(2)} BB'}',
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

/// '1 hand' / '3 hands': counts never read with a plural on one.
String _plural(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

/// Friendly spot label for a node id, so insights never expose raw keys.
String _spotLabel(Pack pack, String nodeId) {
  for (final Spot spot in pack.nodes) {
    if (spot.id == nodeId) return preflopSpotLabel(spot);
  }
  return nodeId;
}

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

/// One of the three big numbers leading the summary (brief §7).
class _BigStat extends StatelessWidget {
  const _BigStat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(label, style: theme.textTheme.bodySmall),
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
