/// Milestone 3 follow-up (spec §4, §5, §6A): the study player orchestrator.
/// A full Scaffold shown as the root (it replaces the shell until [onClose],
/// it is never pushed). It owns every callback into [Question]: the busy and
/// error guards, the per-hand clock persisted through [StudyStore.clock] and
/// paused on background, the timeout skip (recorded as a separate status,
/// never an automatic fold), pause/resume, close-to-save, finish early and
/// discard with confirmation. Assessments cannot leave through back or hints
/// until submitted or confirmed discarded.
///
/// Unlimited runs never finish on pool exhaustion — hands cycle (spec §5).
/// Within a cycle no hand repeats: the cycle's seen keys are excluded from
/// every draw. When the pool exhausts, a new cycle starts: the seen set
/// clears, a fresh deterministic seed (run seed + cycle number) draws again
/// and the first prompt of the cycle carries a `cycle <N>` marker in its
/// reason, preserving any practice/fallback label. Continuation batches stay
/// at the initial prompt count capped at 25 — never doubling — and follow the
/// run's `actor`, `scenario`, `node` and `excludeObvious` filters. An empty
/// draw only snacks and keeps the run. Feedback bookmark and note actions go
/// through [StudyStore.annotate]; the note editor is the shared [editStudyNote]
/// dialog. The matrix — and the summary's inspect — open [StudyMatrix] for the
/// selected hand as its own route; finishing shows [Summary] in place.
///
/// Retries, "practise this spot" and "estimate split" start short optional
/// extra sets through [StudyStore.start] once the current run has finished —
/// an ongoing run is never silently dropped or finished: the player offers a
/// queue or an explicit finish with confirmation. Retry runs use
/// [Mode.repair]; rng and frequency prompts keep their own mode, everything
/// else is retried as drill. Practise and frequency target the current hand
/// first, even when it is the only hand in the pool.
///
/// The widget may be disposed as soon as [onClose] fires: every async
/// continuation is guarded and the clock and lifecycle observer are released
/// in dispose.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../packs/pack.dart';
import 'engine.dart';
import 'history.dart';
import 'matrix.dart';
import 'note.dart';
import 'question.dart';
import 'stats.dart' show sessionStreaks;
import 'store.dart';
import 'types.dart';

class StudyPlayer extends StatefulWidget {
  const StudyPlayer({
    super.key,
    required this.pack,
    required this.run,
    required this.store,
    required this.onClose,
  });

  final Pack pack;
  final Run run;
  final StudyStore store;
  final VoidCallback onClose;

  @override
  State<StudyPlayer> createState() => _StudyPlayerState();
}

class _StudyPlayerState extends State<StudyPlayer> with WidgetsBindingObserver {
  late Run _run;
  bool _busy = false;
  bool _paused = false;
  bool _backgroundPaused = false;
  int _remaining = 0;
  Timer? _timer;
  final List<List<Prompt>> _queued = <List<Prompt>>[];

  // Unlimited-run cycling (spec §5): the current cycle number, the keys seen
  // within it and the fixed continuation batch size.
  int _cycle = 0;
  Set<String> _cycleSeen = <String>{};
  int _batchSize = 0;

  // Streak rule per decision: correct +1, wrong resets to 0, no verdict
  // keeps the streak. The current streak is in-memory only; the personal
  // best is persisted through StudyStore.recordStreak (the setup chip and
  // the summary read it back — the question header never shows it).
  int _streak = 0;

  /// Practice run (owner decision 2): the same card, one muted 'Practice —
  /// not scored' line; only the best streak persists.
  bool get _unscored => _run.filters['practice'] == true;

  static const Color _barBg = Color(0xFF22303C);

  @override
  void initState() {
    super.initState();
    _run = widget.run;
    _streak = sessionStreaks(_run, widget.pack).current;
    _remaining = widget.run.remaining;
    // Every continuation batch keeps the initial size, capped at 25: batches
    // never grow (the old length-based count doubled on every append).
    _batchSize = math.min(25, _run.prompts.length);
    _initCycle();
    WidgetsBinding.instance.addObserver(this);
    _syncClock();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // ---- clock (spec §5: timer, pause on background, timeout skip) ----------

  void _syncClock() {
    if (!mounted) return; // Never (re)start a timer for a disposed state.
    final bool active =
        !_run.finished &&
        !_paused &&
        !_backgroundPaused &&
        !_busy &&
        !_run.feedback &&
        _run.seconds > 0;
    if (active) {
      _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _persistClock() {
    if (_run.seconds <= 0 || _run.finished) return;
    // Best effort: a failing write must never crash the tick loop.
    unawaited(
      widget.store.clock(_run, _remaining).catchError((Object error) {
        debugPrint('clock persist failed: $error');
      }),
    );
  }

  void _tick() {
    if (!mounted) return;
    if (_busy ||
        _paused ||
        _backgroundPaused ||
        _run.feedback ||
        _run.finished) {
      _syncClock();
      return;
    }
    _remaining = (_remaining - 1).clamp(0, _run.seconds);
    if (_remaining <= 0) {
      _syncClock();
      // Spec §5: timeout records a separate status, never an automatic fold.
      _submit(Attempt(status: 'timeout'));
    } else {
      _persistClock();
      if (mounted) setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _backgroundPaused = false;
        _syncClock();
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        if (!_backgroundPaused) {
          _backgroundPaused = true;
          _persistClock();
        }
        _syncClock();
    }
  }

  String get _clockLabel {
    final int m = _remaining ~/ 60;
    final int s = _remaining % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  // ---- guarded store operations -------------------------------------------

  Future<void> _guard(Future<void> Function() op) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await op();
    } catch (error, stack) {
      debugPrint('$error\n$stack');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not save. $error')));
      }
    } finally {
      // Never touch the clock or the UI once the state is disposed.
      if (mounted) {
        setState(() => _busy = false);
        _syncClock();
      }
    }
  }

  /// Adopts a freshly loaded run, including its persisted per-hand clock.
  void _adopt(Run run) {
    if (run.id != _run.id) _streak = 0;
    _run = run;
    _remaining = run.remaining;
    if (mounted) setState(() {});
  }

  Future<void> _submit(Attempt answer) => _guard(() async {
    final Run before = _run;
    _adopt(await widget.store.submit(_run, answer));
    await _applyStreak(before, answer);
  });

  /// Streak rule per decision (spec: correct +1, wrong 0, no verdict
  /// unchanged). The grade comes from the same [Grade] source of truth as the
  /// feedback card; the personal best is written through the store.
  Future<void> _applyStreak(Run before, Attempt answer) async {
    final Grade g = grade(
      widget.pack,
      before.prompts[before.index],
      choice: answer.choice,
      split: answer.split,
    );
    // Verdict source of truth: error false is a correct decision, true is
    // wrong, null is no verdict (streak unchanged).
    final bool? correct = switch (g.error) {
      false => true,
      true => false,
      _ => null,
    };
    if (correct == null || g.contradiction) return;
    _streak = correct ? _streak + 1 : 0;
    // The personal best persists through the store; the return value is not
    // shown inside the drill (setup and summary read it back).
    await widget.store.recordStreak(widget.pack.key, _streak, correct: correct);
  }

  Future<void> _next() => _guard(() async {
    if (_run.finished || !_run.feedback) return;
    if (_run.unlimited && _run.index + 1 == _run.prompts.length) {
      final List<Prompt> batch = _continuation();
      if (batch.isEmpty) {
        // Spec §5: an exhausted pool never finishes an unlimited run — the
        // player snacks, keeps the run and retries the draw next advance.
        _snack('No hands left in this pool right now.');
        return;
      }
      _adopt(await widget.store.next(_run, append: batch));
    } else {
      _adopt(await widget.store.next(_run));
    }
    if (_run.finished) await _onFinished();
  });

  /// Spec §5 cycling: within a cycle no hand repeats — the cycle's seen keys
  /// are excluded. When the pool exhausts, a new cycle starts: the seen set
  /// clears, a fresh deterministic seed (run seed + cycle) draws again and the
  /// first prompt of the cycle carries a `cycle <N>` marker in its reason,
  /// preserving any practice/fallback label for the Question UI.
  List<Prompt> _continuation() {
    var batch = _draw(_cycleSeen);
    if (batch.isEmpty) {
      _cycle++;
      _cycleSeen = <String>{};
      batch = _draw(const <String>{});
      if (batch.isNotEmpty) {
        final Prompt first = batch.first;
        batch = <Prompt>[
          Prompt(
            node: first.node,
            hand: first.hand,
            first: first.first,
            second: first.second,
            ticket: first.ticket,
            mode: first.mode,
            reason: 'cycle $_cycle ${first.reason}',
          ),
          ...batch.skip(1),
        ];
      }
    }
    _cycleSeen.addAll(<String>{for (final p in batch) p.key});
    return batch;
  }

  List<Prompt> _draw(Set<String> exclude) {
    final Json filters = _run.filters;
    return selectPrompts(
      widget.pack,
      seed: _run.seed + _cycle,
      mode: _run.mode,
      count: _batchSize,
      actor: filters['actor'] as String?,
      scenario: filters['scenario'] as String?,
      node: filters['node'] as String?,
      excludeObvious: filters['excludeObvious'] == true,
      exclude: exclude,
    );
  }

  /// Restores cycle state from the persisted prompts: the last `cycle <N>`
  /// marker names the current cycle and the prompts after it are this cycle's
  /// seen keys. A run without markers is in cycle 0 with everything seen.
  void _initCycle() {
    _cycle = 0;
    _cycleSeen = <String>{};
    var cycleStart = 0;
    for (var i = 0; i < _run.prompts.length; i++) {
      final int? n = _cycleNumberOf(_run.prompts[i].reason);
      if (n != null) {
        _cycle = n;
        cycleStart = i;
      }
    }
    for (var i = cycleStart; i < _run.prompts.length; i++) {
      _cycleSeen.add(_run.prompts[i].key);
    }
  }

  static final RegExp _cycleMarker = RegExp(r'^cycle (\d+)\b');

  static int? _cycleNumberOf(String reason) {
    final RegExpMatch? match = _cycleMarker.firstMatch(reason);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  Future<void> _onFinished() async {
    _syncClock();
    if (_queued.isNotEmpty) await _begin(_queued.removeAt(0));
  }

  // ---- extra sets: retries, practise, frequency (spec §6A.B) --------------

  /// Retry contract: the run is Mode.repair; rng and frequency prompts keep
  /// their own mode, every other prompt is retried as drill.
  List<Prompt> _repairPrompts(List<Prompt> prompts) => [
    for (final Prompt p in prompts)
      p.mode == Mode.rng || p.mode == Mode.frequency
          ? p
          : Prompt(
              node: p.node,
              hand: p.hand,
              first: p.first,
              second: p.second,
              ticket: p.ticket,
              mode: Mode.drill,
              reason: p.reason,
            ),
  ];

  Future<void> _begin(List<Prompt> prompts) async {
    final List<Prompt> mapped = _repairPrompts(prompts);
    if (mapped.isEmpty) return;
    _adopt(
      await widget.store.start(
        _run.profile,
        Mode.repair,
        _run.seed,
        mapped,
        seconds: _run.seconds,
        filters: _run.filters,
      ),
    );
  }

  /// Never silently drops or finishes the ongoing run: offer a queue or an
  /// explicit finish with confirmation.
  Future<void> _extraSet(List<Prompt> prompts) async {
    if (_busy || prompts.isEmpty) return;
    if (_run.finished) {
      await _guard(() => _begin(prompts));
      return;
    }
    final String? choice = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Start the extra set?'),
        content: const Text(
          'This session is still in progress. Queue the set for after it '
          'ends, or finish this session now and start it immediately.',
        ),
        actions: [
          TextButton(
            key: const ValueKey<String>('extraCancel'),
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey<String>('extraQueue'),
            onPressed: () => Navigator.pop(dialogContext, 'queue'),
            child: const Text('Queue'),
          ),
          FilledButton(
            key: const ValueKey<String>('extraFinish'),
            onPressed: () => Navigator.pop(dialogContext, 'finish'),
            child: const Text('Finish and start'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'queue') {
      _queued.add(prompts);
      _snack('Queued — it starts when this session ends.');
      return;
    }
    await _guard(() async {
      // The requested set runs first; any earlier queue follows it.
      _queued.insert(0, prompts);
      _adopt(await widget.store.finish(_run));
      await _onFinished();
    });
  }

  /// Both extras target the CURRENT hand first, even when it is the only hand
  /// in the pool: the set is the current prompt converted to the extra's mode,
  /// followed by other prompts of the same node.
  void _practise() {
    final Prompt prompt = _run.current;
    final List<Prompt> others = selectPrompts(
      widget.pack,
      seed: _run.seed,
      mode: Mode.drill,
      count: 4,
      node: prompt.node,
      exclude: {prompt.key},
    );
    _extraSet(<Prompt>[_asMode(prompt, Mode.drill), ...others]);
  }

  void _frequency() {
    final Prompt prompt = _run.current;
    final List<Prompt> others = selectPrompts(
      widget.pack,
      seed: _run.seed,
      mode: Mode.frequency,
      count: 2,
      node: prompt.node,
      exclude: {prompt.key},
    );
    _extraSet(<Prompt>[_asMode(prompt, Mode.frequency), ...others]);
  }

  static Prompt _asMode(Prompt p, Mode mode) => Prompt(
    node: p.node,
    hand: p.hand,
    first: p.first,
    second: p.second,
    ticket: p.ticket,
    mode: mode,
    reason: p.reason,
  );

  // ---- close, finish early, discard (spec §5) -----------------------------

  Future<void> _handleBack() async {
    if (_busy) return;
    if (_run.finished) {
      widget.onClose();
      return;
    }
    if (_run.mode.assessment || _unscored) {
      // Spec §6A: an assessment leaves only through submit (the run finishing)
      // or a confirmed discard — never a silent back.
      await _confirmDiscard();
      return;
    }
    await _saveAndClose();
  }

  Future<void> _saveAndClose() async {
    if (_busy) return;
    try {
      await widget.store.clock(_run, _remaining);
    } catch (_) {
      // Best effort: the run itself is already persisted per hand.
    }
    if (mounted) widget.onClose();
  }

  Future<void> _finishEarly() async {
    if (_busy || _run.finished) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Finish now?'),
        content: const Text(
          'End this session and review submitted answers? Unseen hands will not be graded.',
        ),
        actions: [
          TextButton(
            key: const ValueKey<String>('finishKeep'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep studying'),
          ),
          FilledButton(
            key: const ValueKey<String>('finishConfirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Finish'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _guard(() async {
      _adopt(await widget.store.finish(_run));
      await _onFinished();
    });
  }

  Future<void> _confirmDiscard() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text(_unscored ? 'Leave practice?' : 'Discard session?'),
        content: Text(
          _unscored
              ? 'You can’t resume this practice session. Your best streak will stay saved.'
              : _run.mode.assessment
              ? 'The assessment and all of its answers are deleted.'
              : 'All answers in this session are deleted.',
        ),
        actions: [
          TextButton(
            key: const ValueKey<String>('discardKeep'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep playing'),
          ),
          FilledButton(
            key: const ValueKey<String>('discardConfirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_unscored ? 'Leave' : 'Discard'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _guard(() async {
      await widget.store.discard(_run);
      _queued.clear();
      widget.onClose();
    });
  }

  // ---- annotations (spec §5: bookmark and note through the store) ---------

  Future<void> _toggleBookmark() => _guard(() async {
    final Attempt attempt = _run.answers[_run.index];
    await widget.store.annotate(
      _run,
      _run.index,
      attempt.note,
      !attempt.bookmarked,
    );
    _adopt(
      await widget.store
          .history(_run.profile, id: _run.id)
          .then((List<Run> runs) => runs.single),
    );
  });

  Future<void> _editNote() async {
    if (_busy) return;
    final Attempt attempt = _run.answers[_run.index];
    // The shared dialog returns only the note; the bookmark flag is carried
    // through unchanged (the fixed editStudyNote signature has no slot).
    final String? note = await editStudyNote(context, attempt.note);
    if (note == null || !mounted) return;
    await _guard(() async {
      await widget.store.annotate(_run, _run.index, note, attempt.bookmarked);
      _adopt(
        await widget.store
            .history(_run.profile, id: _run.id)
            .then((List<Run> runs) => runs.single),
      );
    });
  }

  // ---- navigation ----------------------------------------------------------

  Spot? _spotOf(String nodeId) {
    for (final Spot spot in widget.pack.nodes) {
      if (spot.id == nodeId) return spot;
    }
    return null;
  }

  void _openMatrix() {
    if (_busy) return;
    final Spot? spot = _spotOf(_run.current.node);
    if (spot == null) return;
    Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (BuildContext context) =>
            StudyMatrix(pack: widget.pack, spot: spot, hand: _run.current.hand),
      ),
    );
  }

  /// The summary's inspect shows the study matrix for the selected hand —
  /// never another answer card (spec §5 review).
  void _inspect(Run run, int index) {
    final Prompt prompt = run.prompts[index];
    final Spot? spot = _spotOf(prompt.node);
    if (spot == null) return;
    Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (BuildContext context) =>
            StudyMatrix(pack: widget.pack, spot: spot, hand: prompt.hand),
      ),
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _togglePause() {
    setState(() => _paused = !_paused);
    _syncClock();
  }

  // ---- build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        appBar: _appBar(),
        body: SafeArea(child: _body()),
      ),
    );
  }

  AppBar _appBar() {
    return AppBar(
      leading: !_run.finished && !_run.mode.assessment
          ? IconButton(
              key: const ValueKey('saveExit'),
              tooltip: _unscored ? 'Leave practice' : 'Save and exit',
              onPressed: _busy ? null : _handleBack,
              icon: const Icon(Icons.arrow_back),
            )
          : null,
      title: Text(
        _run.finished
            ? 'Summary'
            : _unscored
            ? 'Practice'
            : _run.mode.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleMedium,
      ),
      actions: <Widget>[
        if (_run.seconds > 0 && !_run.finished && !_run.feedback)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Center(
              child: Text(
                _clockLabel,
                key: const ValueKey<String>('timer'),
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ),
        if (_run.feedback && !_run.mode.assessment && !_unscored)
          IconButton(
            key: const ValueKey<String>('bookmark'),
            tooltip: _run.answers[_run.index].bookmarked
                ? 'Remove bookmark'
                : 'Bookmark',
            onPressed: _busy ? null : _toggleBookmark,
            icon: Icon(
              _run.answers[_run.index].bookmarked
                  ? Icons.bookmark
                  : Icons.bookmark_border_rounded,
            ),
          ),
        if (_run.feedback && !_run.mode.assessment && !_unscored)
          IconButton(
            key: const ValueKey<String>('note'),
            tooltip: 'Note',
            onPressed: _busy ? null : _editNote,
            icon: Icon(
              _run.answers[_run.index].note.trim().isNotEmpty
                  ? Icons.sticky_note_2
                  : Icons.sticky_note_2_outlined,
            ),
          ),
        if (!_run.finished && !_run.feedback)
          IconButton(
            key: const ValueKey('skip'),
            tooltip: 'Skip hand',
            onPressed: _busy || _paused
                ? null
                : () => _submit(const Attempt(status: 'skipped')),
            icon: const Icon(Icons.skip_next),
          ),
        if (!_run.finished && !_run.feedback)
          IconButton(
            key: ValueKey<String>(_paused ? 'resume' : 'pause'),
            tooltip: _paused ? 'Resume' : 'Pause',
            onPressed: _busy ? null : _togglePause,
            icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
          ),
        if (!_run.finished)
          PopupMenuButton<String>(
            key: const ValueKey('session-menu'),
            tooltip: 'Session options',
            enabled: !_busy,
            onSelected: (action) async {
              if (action == 'finish') {
                await _finishEarly();
              } else {
                await _confirmDiscard();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                key: ValueKey('finish'),
                value: 'finish',
                child: Text('Finish early'),
              ),
              PopupMenuItem(
                key: const ValueKey('discard'),
                value: 'discard',
                child: Text(
                  _unscored ? 'Leave practice' : 'Discard session',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ),
        if (_run.finished)
          IconButton(
            key: const ValueKey<String>('close'),
            tooltip: 'Close',
            onPressed: _saveAndClose,
            icon: const Icon(Icons.close),
          ),
      ],
    );
  }

  Widget _body() {
    if (_run.finished) {
      if (_queued.isEmpty) return _summaryBody();
      return _queuedCard();
    }
    return Column(
      children: <Widget>[
        if (_paused)
          Container(
            key: const ValueKey<String>('pausedBanner'),
            width: double.infinity,
            color: _barBg,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: const Text(
              'Session paused — press Resume to continue.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13),
            ),
          ),
        Expanded(
          child: Question(
            key: ValueKey((_run.id, _run.index)),
            pack: widget.pack,
            prompt: _run.current,
            index: _run.index,
            total: _run.unlimited ? 0 : _run.prompts.length,
            assessment: _run.mode.assessment,
            busy: _busy || _paused,
            answer: _run.feedback ? _run.answers[_run.index] : null,
            streak: _streak,
            unscored: _unscored,
            submit: _submit,
            onNext: _next,
            onMatrix: _openMatrix,
            onPractise: _practise,
            onFrequency: _frequency,
          ),
        ),
      ],
    );
  }

  Widget _summaryBody() {
    return Summary(
      run: _run,
      pack: widget.pack,
      inspect: _inspect,
      retry: _extraSet,
      annotate: (Run run, int index, String note, bool bookmarked) =>
          widget.store.annotate(run, index, note, bookmarked),
    );
  }

  Widget _queuedCard() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text(
              'Session finished — a queued set is waiting.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey<String>('queuedStart'),
              onPressed: _busy
                  ? null
                  : () => _guard(() => _begin(_queued.removeAt(0))),
              child: const Text('Start queued set'),
            ),
          ],
        ),
      ),
    );
  }
}
