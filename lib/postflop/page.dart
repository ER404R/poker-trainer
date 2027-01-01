/// The postflop trainer: a compact Android-first drill over solver-backed
/// flop spots, styled like the preflop endless drill. Setup picks hand vs
/// range mode, the optional advanced advantage questions and the matchup
/// (one entry per opener/caller pair); the drill then deals one spot at a
/// time: table, board, stacks, pot, history and the question for the mode.
///
/// Hand mode drills the dealt hand against the solver (exact frequencies,
/// EV loss, [FlopPrompt.accepts]). Range mode NEVER touches the hidden hand:
/// it asks for a range-level frequency estimate (Check/Fold band) and the
/// most frequent bet sizing, graded solely from [FlopPrompt.rangeFrequencies]
/// with near-tie tolerance, and reveals only range-level numbers.
///
/// One decision is recorded per scored spot on the shared `postflop:v1`
/// streak — nothing preflop is touched. Back returns to setup.
library;

import 'dart:math' show Random;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../study/providers.dart' show storeProvider;
import '../study/streak.dart' show Streak, recordDecision, streakProvider;
import 'data.dart';
import 'ui_table.dart' show PostflopTable;

const Color _actionBg = Color(0xFF22303C);
const Color _mint = Color(0xFF63E6BE);
const Color _amber = Color(0xFFF2B33D);
const Color _good = Color(0xFF4ADE80);
const Color _bad = Color(0xFFF87171);
const Color _inkOnMint = Color(0xFF101820);
const Color _noteInk = Color(0xFFB5C3CE);

const String _streakKey = 'postflop:v1';

/// Near-tie tolerance for the advanced advantage questions and range
/// band/sizing grading: within this gap any answer is accepted.
const double _tieTolerance = 0.03;

/// Hand mode drills the dealt hand; range mode hides the cards and asks
/// range-level strategy only.
enum _Mode { hand, range }

class PostflopPage extends ConsumerStatefulWidget {
  const PostflopPage({super.key});

  @override
  ConsumerState<PostflopPage> createState() => _PostflopPageState();
}

class _PostflopPageState extends ConsumerState<PostflopPage> {
  final Random _random = Random();

  _Mode _mode = _Mode.hand;
  bool _advanced = false;
  String? _matchup; // null = All; otherwise an 'opener|caller' pair key.
  bool _busy = false;
  String? _dealError;
  String? _lastFile; // keeps the next deal from repeating the last spot.

  FlopPrompt? _prompt;

  // Hand mode: -1 until answered, the chosen action index afterwards.
  int _chosen = -1;
  // Range mode: the chosen frequency band (0..3) and sizing action index.
  int? _band;
  int? _size;
  // Advanced: 0 = OOP side, 1 = IP side, 2 = Close.
  int? _equityChoice;
  int? _nutChoice;

  bool _answered = false;
  bool _correct = false;
  bool _saveFailed = false;
  Streak? _streak;
  Streak? _preStreak; // the streak as it was before the current decision.
  final _scroll = ScrollController();
  int _request = 0;

  bool get _advantagesReady =>
      !_advanced || (_equityChoice != null && _nutChoice != null);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Streak get _shownStreak =>
      _streak ??
      ref.watch(streakProvider(_streakKey)).value ??
      (current: 0, best: 0);

  // ---- deal / answer flow --------------------------------------------------

  Future<void> _deal() async {
    if (_busy) return;
    final request = ++_request;
    setState(() {
      _busy = true;
      _dealError = null;
    });
    try {
      final spots = await ref.read(postflopProvider.future);
      var pool = spots
          .where(
            (s) => _matchup == null || '${s.opener}|${s.caller}' == _matchup,
          )
          .toList();
      if (pool.isEmpty) throw StateError('No postflop spots available.');
      // Avoid repeating the last spot while options remain.
      if (pool.length > 1 && _lastFile != null) {
        final others = pool.where((s) => s.file != _lastFile).toList();
        if (others.isNotEmpty) pool = others;
      }
      final spot = pool[_random.nextInt(pool.length)];
      final prompt = await spot.deal();
      if (!mounted || request != _request) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      setState(() {
        _busy = false;
        _prompt = prompt;
        _lastFile = spot.file;
        _chosen = -1;
        _band = null;
        _size = null;
        _equityChoice = null;
        _nutChoice = null;
        _answered = false;
        _correct = false;
        _saveFailed = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _busy = false;
        _dealError = switch (error) {
          FormatException() =>
            'Could not deal a spot: the bundled solution data looks corrupt.',
          StateError() => 'Could not deal a spot: no spots match this setup.',
          _ => 'Could not deal a spot. Try again.',
        };
        _prompt = null;
      });
    }
  }

  void _toSetup() {
    setState(() {
      _request++;
      _busy = false;
      _prompt = null;
      _dealError = null;
      _chosen = -1;
      _band = null;
      _size = null;
      _equityChoice = null;
      _nutChoice = null;
      _answered = false;
    });
  }

  /// One tap records exactly one decision. In hand mode the solver's
  /// [FlopPrompt.accepts] rule decides; range mode grades only the range
  /// answers; advanced adds the two advantage questions either way.
  Future<void> _submit(bool ok) async {
    if (_answered || _prompt == null || _busy || !_advantagesReady) return;
    final correct =
        ok &&
        _advOk(prompt0.equity, _equityChoice) &&
        _advOk(prompt0.strong, _nutChoice);
    setState(() {
      _answered = true;
      _correct = correct;
      _preStreak = _shownStreak;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    try {
      final streak = await recordDecision(ref, _streakKey, correct: correct);
      if (mounted) setState(() => _streak = streak);
    } catch (_) {
      // The verdict is shown either way; only the streak write failed.
      if (mounted) setState(() => _saveFailed = true);
    }
  }

  /// Restore the streak as it was before this decision and re-open the spot,
  /// so a mis-tap on a phone button is recoverable.
  Future<void> _undo() async {
    final pre = _preStreak;
    if (!_answered || _prompt == null || pre == null) return;
    setState(() {
      _answered = false;
      _correct = false;
      _chosen = -1;
      _band = null;
      _size = null;
      _equityChoice = null;
      _nutChoice = null;
      _streak = pre;
    });
    try {
      await ref.read(storeProvider).saveSetting('streak:$_streakKey', {
        'current': pre.current,
        'best': pre.best,
      });
      ref.invalidate(streakProvider(_streakKey));
    } catch (_) {
      // The local state is restored; only the store write stays failed.
    }
  }

  /// Hand-mode answer: record the chosen action, then grade it.
  void _answerHand(int index) {
    if (_answered || !_advantagesReady) return;
    setState(() => _chosen = index);
    _submit(prompt0.accepts(index));
  }

  FlopPrompt get prompt0 => _prompt!;

  /// The advanced advantage rule: a near tie accepts any answer (including
  /// Close); otherwise only the leading side is correct.
  bool _advOk(List<double> values, int? choice) {
    if (!_advanced) return true;
    if ((values[0] - values[1]).abs() <= _tieTolerance) return true;
    return choice == (values[0] >= values[1] ? 0 : 1);
  }

  // ---- range-mode questions (never hand-based) -----------------------------

  /// The action the frequency question targets: Fold when facing a bet,
  /// otherwise Check. Located by label only — no hand data involved.
  int? get _freqActionIndex {
    final p = prompt0;
    final word = p.facingBet ? 'Fold' : 'Check';
    for (int i = 0; i < p.actions.length; i++) {
      if (p.actions[i].startsWith(word)) return i;
    }
    return null;
  }

  /// Bet/raise sizing actions. The sizing question appears only when several
  /// exist and the betting range share is meaningful (>= 5%).
  List<int> get _betActionIndices {
    final p = prompt0;
    return [
      for (int i = 0; i < p.actions.length; i++)
        if (p.actions[i].startsWith('Bet') || p.actions[i].startsWith('Raise'))
          i,
    ];
  }

  bool get _showSizeQuestion =>
      _betActionIndices.length > 1 &&
      _betActionIndices
              .map((i) => prompt0.rangeFrequencies[i])
              .fold<double>(0, (a, b) => a + b) >=
          .05;

  /// Band grading with near-tie tolerance: the band edges stretch by 5
  /// percentage points so borderline estimates are accepted.
  bool _bandCorrect(double freqPct, int band) {
    final lo = band * 25 - 5;
    final hi = (band + 1) * 25 + 5;
    return freqPct >= lo && freqPct < hi;
  }

  bool _sizeCorrect(int chosen) {
    final idx = _betActionIndices;
    final top = idx
        .map((i) => prompt0.rangeFrequencies[i])
        .reduce((a, b) => a > b ? a : b);
    return top - prompt0.rangeFrequencies[chosen] <= _tieTolerance;
  }

  void _pickBand(int band) {
    if (_answered) return;
    setState(() => _band = band);
  }

  void _pickSize(int index) {
    if (_answered) return;
    setState(() => _size = index);
  }

  void _pickEquity(int side) {
    if (_answered) return;
    setState(() => _equityChoice = side);
  }

  void _pickNut(int side) {
    if (_answered) return;
    setState(() => _nutChoice = side);
  }

  // ---- build ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final prompt = _prompt;
    return Scaffold(
      appBar: AppBar(
        title: _header(_shownStreak),
        titleSpacing: prompt == null ? 16 : 0,
        leading: prompt == null
            ? null
            : IconButton(
                key: const ValueKey<String>('back'),
                icon: const Icon(Icons.arrow_back),
                tooltip: 'Back to setup',
                onPressed: _toSetup,
              ),
      ),
      body: SafeArea(
        child: prompt == null
            ? _setup()
            : PopScope(
                // System back returns to setup instead of exiting the app.
                canPop: false,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) _toSetup();
                },
                child: _drill(prompt),
              ),
      ),
    );
  }

  /// Compact top row: the current/best streak chip, matching preflop.
  Widget _header(Streak streak) => Padding(
    padding: const EdgeInsets.only(right: 16),
    child: Semantics(
      excludeSemantics: true,
      label: 'Streak ${streak.current}, best ${streak.best}.',
      child: Container(
        key: const ValueKey<String>('streak'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: _amber.withAlpha(0x33),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: _amber.withAlpha(0x66)),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            'Streak ${streak.current} · Best ${streak.best}',
            maxLines: 1,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: _amber,
            ),
          ),
        ),
      ),
    ),
  );

  // ---- setup ---------------------------------------------------------------

  /// One dropdown entry per opener/caller pair, never per board file.
  List<(String, String)> _pairs(List<FlopSpot> spots) {
    final seen = <String, (String, String)>{};
    for (final s in spots) {
      seen.putIfAbsent('${s.opener}|${s.caller}', () => (s.opener, s.caller));
    }
    return seen.values.toList();
  }

  Widget _setup() {
    final spots = ref.watch(postflopProvider).value ?? const <FlopSpot>[];
    return ListView(
      padding: const EdgeInsets.all(18),
      children: <Widget>[
        Text(
          'Postflop trainer',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        const Text(
          'Solver-backed flop spots. Hand mode drills your exact hand; '
          'range mode hides the cards and estimates range strategy.',
        ),
        const SizedBox(height: 16),
        SegmentedButton<_Mode>(
          key: const ValueKey<String>('mode'),
          segments: const <ButtonSegment<_Mode>>[
            ButtonSegment<_Mode>(
              value: _Mode.hand,
              label: Text('Hand'),
              icon: Icon(Icons.style),
            ),
            ButtonSegment<_Mode>(
              value: _Mode.range,
              label: Text('Range'),
              icon: Icon(Icons.grid_on),
            ),
          ],
          selected: <_Mode>{_mode},
          onSelectionChanged: (s) => setState(() => _mode = s.first),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          key: const ValueKey<String>('advanced-toggle'),
          value: _advanced,
          onChanged: (v) => setState(() => _advanced = v),
          title: const Text('Advanced questions'),
          subtitle: const Text(
            'Adds range equity advantage and nut advantage questions first.',
          ),
          contentPadding: EdgeInsets.zero,
        ),
        const SizedBox(height: 8),
        InputDecorator(
          decoration: const InputDecoration(labelText: 'Matchup'),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String?>(
              key: const ValueKey<String>('matchup'),
              isExpanded: true,
              value: _matchup,
              items: <DropdownMenuItem<String?>>[
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('All matchups'),
                ),
                for (final (opener, caller) in _pairs(spots))
                  DropdownMenuItem<String?>(
                    value: '$opener|$caller',
                    child: Text('$opener vs $caller'),
                  ),
              ],
              onChanged: (v) => setState(() => _matchup = v),
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (_dealError != null) ...<Widget>[
          Text(_dealError!, style: TextStyle(color: _bad)),
          const SizedBox(height: 12),
        ],
        FilledButton.icon(
          key: const ValueKey<String>('start'),
          onPressed: _busy ? null : _deal,
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.play_arrow),
          label: Text(_busy ? 'Dealing…' : 'Start drill'),
        ),
      ],
    );
  }

  // ---- drill ---------------------------------------------------------------

  Widget _drill(FlopPrompt prompt) {
    return Column(
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (_answered) ...<Widget>[
                  _feedback(prompt),
                  const SizedBox(height: 12),
                ],
                PostflopTable(prompt: prompt, hideHand: _mode == _Mode.range),
                // The main question stays next to the table; the advanced
                // questions sit below so the spot never scrolls away first.
                if (_mode == _Mode.range && _advantagesReady)
                  ..._rangeQuestions(prompt),
                if (_advanced) ...<Widget>[
                  const SizedBox(height: 12),
                  _advantageQuestion(
                    prompt,
                    title: 'Who has the range equity advantage?',
                    note: 'Which range has more equity? Choose Close for a near tie.',
                    values: prompt.equity,
                    choice: _equityChoice,
                    onPick: _pickEquity,
                    prefix: 'equity',
                  ),
                  const SizedBox(height: 8),
                  _advantageQuestion(
                    prompt,
                    title: 'Who has the nut advantage?',
                    note:
                        'We estimate this by comparing the share of each '
                        'range with at least 80% equity.',
                    values: prompt.strong,
                    choice: _nutChoice,
                    onPick: _pickNut,
                    prefix: 'nut',
                  ),
                ],
                if (_saveFailed) ...<Widget>[
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      const Icon(Icons.warning_amber, size: 14, color: _amber),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'The streak could not be saved.',
                          style: TextStyle(fontSize: 12, color: _amber),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        _actionBar(prompt),
      ],
    );
  }

  /// The range-mode questions, built solely from [FlopPrompt.rangeFrequencies]
  /// and action labels — the hidden hand never appears here.
  List<Widget> _rangeQuestions(FlopPrompt prompt) {
    final freqIndex = _freqActionIndex;
    if (freqIndex == null) return const <Widget>[];
    final word = prompt.facingBet ? 'Fold' : 'Check';
    final asker = prompt.player == 0 ? prompt.spot.oop : prompt.spot.ip;
    final widgets = <Widget>[
      const SizedBox(height: 12),
      _questionCard(
        key: const ValueKey<String>('band-question'),
        title: 'How often does $asker $word?',
        note: 'Use the board, positions and action so far. Borderline answers count.',
        options: const <String>['0–25%', '25–50%', '50–75%', '75–100%'],
        choice: _band,
        prefix: 'band',
        onPick: _pickBand,
      ),
    ];
    if (_showSizeQuestion) {
      widgets.addAll(<Widget>[
        const SizedBox(height: 8),
        _questionCard(
          key: const ValueKey<String>('size-question'),
          title: 'Most frequent sizing when $asker bets?',
          note: 'Pick the most common bet size in the range.',
          options: <String>[
            for (final i in _betActionIndices) prompt.actions[i],
          ],
          choice: _size == null ? null : _betActionIndices.indexOf(_size!),
          prefix: 'size',
          onPick: (local) => _pickSize(_betActionIndices[local]),
        ),
      ]);
    }
    return widgets;
  }

  /// A neutral multiple-choice card; after the reveal it shows the real
  /// percentage next to the correct option.
  Widget _questionCard({
    required Key key,
    required String title,
    required String note,
    required List<String> options,
    required int? choice,
    required String prefix,
    required ValueChanged<int> onPick,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF192630),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF354653)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(note, style: const TextStyle(fontSize: 13, color: _noteInk)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (int i = 0; i < options.length; i++)
                OutlinedButton(
                  key: ValueKey<String>('adv-$prefix-$i'),
                  onPressed: _answered ? null : () => onPick(i),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(72, 44),
                    backgroundColor: choice == i
                        ? const Color(0xFF20473F)
                        : null,
                    foregroundColor: choice == i ? _mint : null,
                  ),
                  child: Text(
                    options[i],
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// One advanced advantage question: side chips plus Close, answered before
  /// the main play; after the reveal the real percentages appear.
  Widget _advantageQuestion(
    FlopPrompt prompt, {
    required String title,
    required String note,
    required List<double> values,
    required int? choice,
    required ValueChanged<int> onPick,
    required String prefix,
  }) {
    final labels = <String>[prompt.spot.oop, prompt.spot.ip, 'Close'];
    return Container(
      key: ValueKey<String>('adv-$prefix'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF192630),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF354653)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(note, style: const TextStyle(fontSize: 13, color: _noteInk)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (int side = 0; side < 3; side++)
                OutlinedButton(
                  key: ValueKey<String>('adv-$prefix-$side'),
                  onPressed: _answered ? null : () => onPick(side),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(88, 44),
                    backgroundColor: choice == side
                        ? const Color(0xFF20473F)
                        : null,
                    foregroundColor: choice == side ? _mint : null,
                  ),
                  child: Text(
                    labels[side],
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
          if (_answered) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '${labels[0]} ${(values[0] * 100).round()}% · '
              '${labels[1]} ${(values[1] * 100).round()}%',
              style: const TextStyle(fontSize: 13, color: Colors.white70),
            ),
          ],
        ],
      ),
    );
  }

  /// The reveal: hand mode shows exact solver stats and EV loss; range mode
  /// shows only range-level frequencies and the estimate verdict.
  Widget _feedback(FlopPrompt prompt) {
    if (_mode == _Mode.range) return _rangeFeedback(prompt);
    final best = _bestAction(prompt);
    final shares = [for (final v in prompt.frequencies) (v * 100).round()];
    final chosenLoss = prompt.losses[_chosen];
    final explanation = _chosen == best
        ? '${prompt.actions[best]} is the solver best: '
              '${shares[best]}% frequency, ${_bb(chosenLoss)} BB loss.'
        : 'Best is ${prompt.actions[best]} '
              '(${shares[best]}% frequency, ${_bb(prompt.losses[best])} BB loss); '
              'your play loses ${_bb(chosenLoss)} BB.';
    final reason = _handReason(prompt, shares);
    return Column(
      key: const ValueKey<String>('verdict-banner'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _verdictBanner(reason.isEmpty ? explanation : '$explanation $reason'),
        const SizedBox(height: 12),
        for (int i = 0; i < prompt.actions.length; i++) ...<Widget>[
          _statRow(prompt, i, shares[i], best, perHand: true),
        ],
      ],
    );
  }

  int _bestAction(FlopPrompt prompt) =>
      prompt.losses.indexOf(prompt.losses.reduce((a, b) => a < b ? a : b));

  /// Why the hand-mode verdict landed as it did, in plain terms: the accept
  /// rule behind a correct non-best play, or the cost of a rejected one
  /// (plus any missed advanced advantage question).
  String _handReason(FlopPrompt prompt, List<int> shares) {
    if (_correct && _chosen != _bestAction(prompt)) {
      return prompt.losses[_chosen] <= prompt.pot * .01
          ? 'Accepted: within 1% pot of the best EV.'
          : 'Accepted: a 20%+ mix in the solver range.';
    }
    if (!_correct) {
      final parts = <String>[
        'Rejected: costs ${_bb(prompt.losses[_chosen])} BB '
            '(${(prompt.losses[_chosen] / prompt.pot * 100).round()}% pot) '
            'at ${shares[_chosen]}% frequency.',
      ];
      if (_advanced) {
        if (!_advOk(prompt.equity, _equityChoice)) {
          parts.add(
            '${prompt.equity[0] >= prompt.equity[1] ? prompt.spot.oop : prompt.spot.ip} '
            'leads on equity.',
          );
        }
        if (!_advOk(prompt.strong, _nutChoice)) {
          parts.add(
            '${prompt.strong[0] >= prompt.strong[1] ? prompt.spot.oop : prompt.spot.ip} '
            'leads on nuts.',
          );
        }
      }
      return parts.join(' ');
    }
    return '';
  }

  /// Purely range-level reveal: range frequencies and the estimate answers.
  /// No hand frequencies, no losses, no EV.
  Widget _rangeFeedback(FlopPrompt prompt) {
    final freqIndex = _freqActionIndex;
    final idx = _betActionIndices;
    final word = prompt.facingBet ? 'fold' : 'check';
    final words = <String>[];
    final missed = <String>[];
    if (freqIndex != null) {
      final freqPct = prompt.rangeFrequencies[freqIndex] * 100;
      words.add('Range $word: ${freqPct.round()}%');
      if (_band != null) {
        const bands = <String>['0–25%', '25–50%', '50–75%', '75–100%'];
        words.add('(your band: ${bands[_band!]})');
        if (!_bandCorrect(freqPct, _band!)) missed.add('Band missed');
      }
    }
    if (_showSizeQuestion && idx.isNotEmpty) {
      final top = idx
          .map((i) => prompt.rangeFrequencies[i])
          .reduce((a, b) => a > b ? a : b);
      final topIndex = idx.firstWhere((i) => prompt.rangeFrequencies[i] == top);
      words.add(
        'Most frequent bet: ${prompt.actions[topIndex]} '
        '(${(top * 100).round()}% of the range)',
      );
      if (_size != null) {
        words.add('(your pick: ${prompt.actions[_size!]})');
        if (!_sizeCorrect(_size!)) missed.add('Sizing missed');
      }
    }
    // One bar row per distinct revealed action (the frequency action first).
    final shown = <int>{?freqIndex, ...prompt.actions.asMap().keys};
    return Column(
      key: const ValueKey<String>('verdict-banner'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _verdictBanner(
          [
            if (missed.isNotEmpty) '${missed.join(' · ')} — ',
            ...words,
          ].join(' '),
        ),
        const SizedBox(height: 12),
        for (final i in shown)
          _statRow(
            prompt,
            i,
            (prompt.rangeFrequencies[i] * 100).round(),
            -1,
            perHand: false,
          ),
      ],
    );
  }

  Widget _verdictBanner(String explanation) => Semantics(
    liveRegion: true,
    label: '${_correct ? 'Correct' : 'Not quite'}. $explanation',
    excludeSemantics: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: _correct ? _good.withAlpha(0x33) : _bad.withAlpha(0x33),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _correct ? _good.withAlpha(0x66) : _bad.withAlpha(0x66),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            _correct ? Icons.check_circle : Icons.cancel,
            size: 22,
            color: _correct ? _good : _bad,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  _correct ? 'Correct' : 'Not quite',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: _correct ? _good : _bad,
                  ),
                ),
                Text(explanation, style: const TextStyle(fontSize: 14)),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  /// One action row: label, share and (hand mode only) the EV loss, with a
  /// proportional bar. [best] is -1 in range mode, where no loss is shown.
  Widget _statRow(
    FlopPrompt prompt,
    int i,
    int share,
    int best, {
    required bool perHand,
  }) {
    final lossText = perHand ? ' · ${_bb(prompt.losses[i])} BB' : '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  prompt.actions[i],
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: i == _chosen
                        ? FontWeight.w800
                        : FontWeight.w600,
                    color: i == _chosen ? _mint : null,
                  ),
                ),
              ),
              if (i == best)
                const Text(
                  'Best',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.white70,
                  ),
                ),
              const SizedBox(width: 8),
              Text(
                '$share%$lossText',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(
              children: <Widget>[
                Container(height: 8, color: Colors.white10),
                FractionallySizedBox(
                  widthFactor: share / 100,
                  child: Container(
                    height: 8,
                    color: i == _chosen
                        ? (_correct ? _good : _bad)
                        : i == best
                        ? _mint.withAlpha(0x99)
                        : Colors.white30,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The pinned bottom bar: neutral answers before the reveal, Next after.
  /// The styling stays neutral so nothing hints at the answer.
  Widget _actionBar(FlopPrompt prompt) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .42,
    ),
    child: SingleChildScrollView(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Colors.white12)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (!_advantagesReady)
              const Text('Answer both advantage questions to continue.')
            else if (_answered) ...<Widget>[
              FilledButton(
                key: const ValueKey<String>('advance'),
                onPressed: _busy ? null : _deal,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  textStyle: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                  backgroundColor: _mint,
                  foregroundColor: _inkOnMint,
                ),
                child: const Text('Next'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const ValueKey<String>('undo'),
                onPressed: _busy ? null : _undo,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  foregroundColor: Colors.white70,
                ),
                child: const Text(
                  'Undo this answer',
                  style: TextStyle(fontSize: 14),
                ),
              ),
            ] else if (_mode == _Mode.hand)
              Column(
                children: <Widget>[
                  for (int i = 0; i < prompt.actions.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(height: 8),
                    ElevatedButton(
                      key: ValueKey<String>('action-$i'),
                      onPressed: () => _answerHand(i),
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 52),
                        backgroundColor: _actionBg,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        prompt.actions[i],
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ],
              )
            else
              FilledButton(
                key: const ValueKey<String>('check-range'),
                onPressed: _band == null || (_showSizeQuestion && _size == null)
                    ? null
                    : () {
                        final freqIndex = _freqActionIndex;
                        final ok =
                            freqIndex != null &&
                            _bandCorrect(
                              prompt.rangeFrequencies[freqIndex] * 100,
                              _band!,
                            ) &&
                            (_showSizeQuestion ? _sizeCorrect(_size!) : true);
                        setState(() => _chosen = -1);
                        _submit(ok);
                      },
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  textStyle: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                  backgroundColor: _mint,
                  foregroundColor: _inkOnMint,
                ),
                child: const Text('Check estimate'),
              ),
          ],
        ),
      ),
    ),
  );
}

String _bb(double value) {
  final rounded = value.roundToDouble();
  return value == rounded ? rounded.toStringAsFixed(0) : value.toString();
}
