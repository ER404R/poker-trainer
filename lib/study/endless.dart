/// The endless preflop drill — the primary mobile experience: one continuous
/// chess-puzzles-like flow. Deal, tap an action, instant verdict, next. No
/// sessions, no logging, no summaries, no skip; the only persistence is the
/// streak through [recordDecision].
///
/// Prompts come from [selectPrompts] in batches of [_batchSize] on the
/// already simplified pack and cycle in memory — the batch never grows, and
/// the last hand's key is excluded from the next batch so hands do not repeat
/// back-to-back. Correctness is `p[choice] > 0`: the loaded chart already
/// removes sub-threshold actions, so no EV tolerance applies.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../packs/labels.dart' show choiceLabel, preflopSpotLabel;
import '../packs/pack.dart' show Pack, Spot;
import 'engine.dart' show selectPrompts, wholePercentages;
import 'feedback.dart' show spotOf;
import 'question.dart' show HeroCards;
import 'range_explorer.dart' show RangeExplorer;
import 'streak.dart' show Streak, recordDecision, streakProvider;
import 'table_view.dart' show EndlessTableView, kOpponentAccent;
import 'types.dart' show Mode, Prompt;

const Color _actionBg = Color(0xFF22303C);
const Color _mint = Color(0xFF63E6BE);
const Color _amber = Color(0xFFF2B33D);
const Color _good = Color(0xFF4ADE80);
const Color _bad = Color(0xFFF87171);
const Color _muted = Color(0xFF9AA7B4);
const Color _inkOnMint = Color(0xFF101820);

/// Hands are drawn in batches and cycled forever; the batch is replaced, not
/// appended to, so nothing accumulates.
const int _batchSize = 30;

/// The endless drill screen. Push it as its own route ([push]); back pops it
/// immediately — every streak write is independent of this route.
class EndlessDrill extends ConsumerStatefulWidget {
  const EndlessDrill({
    super.key,
    required this.pack,
    this.actor,
    this.scenario,
    this.node,
    this.seconds = 0,
  });

  final Pack pack;
  final String? actor;
  final String? scenario;
  final String? node;

  /// Seconds per hand; 0 disables the countdown.
  final int seconds;

  /// Pushes the drill as its own Scaffold route via the navigator.
  static Future<void> push(
    BuildContext context, {
    required Pack pack,
    String? actor,
    String? scenario,
    String? node,
    int seconds = 0,
  }) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => EndlessDrill(
        pack: pack,
        actor: actor,
        scenario: scenario,
        node: node,
        seconds: seconds,
      ),
    ),
  );

  @override
  ConsumerState<EndlessDrill> createState() => _EndlessDrillState();
}

class _EndlessDrillState extends ConsumerState<EndlessDrill>
    with WidgetsBindingObserver {
  final ScrollController _scroll = ScrollController();
  final GlobalKey _verdictKey = GlobalKey();

  int _seed = 0;
  List<Prompt> _batch = const <Prompt>[];
  int _cursor = 0;

  /// -1 until answered; the chosen action index afterwards. `_timedOut` marks
  /// a reveal with no decision: the streak stays untouched and nothing is
  /// recorded or logged.
  int _chosen = -1;
  bool _timedOut = false;
  bool _saveFailed = false;

  /// Latest known streak, set from [recordDecision] so the header updates
  /// instantly; the provider value backs it before the first answer.
  Streak? _streak;

  Timer? _timer;
  int _remaining = 0;
  bool _paused = false;

  Prompt get _current => _batch[_cursor];

  bool get _answered => _chosen >= 0 || _timedOut;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _seed = DateTime.now().microsecondsSinceEpoch & 0x7FFFFFFF;
    _draw();
    _arm();
  }

  @override
  void dispose() {
    _stopTimer();
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  /// Draw one batch; [exclude] keeps the previous hand from repeating at the
  /// batch boundary. The seed advances so every batch is a fresh draw.
  void _draw({String? exclude}) {
    _batch = selectPrompts(
      widget.pack,
      seed: _seed,
      mode: Mode.drill,
      count: _batchSize,
      actor: widget.actor,
      scenario: widget.scenario,
      node: widget.node,
      exclude: exclude == null ? const <String>{} : <String>{exclude},
    );
    // A one-hand pool must never strand the drill: when the excluded repeat
    // empties the pool, deal it again rather than lose the ability to play.
    if (_batch.isEmpty && exclude != null) {
      _batch = selectPrompts(
        widget.pack,
        seed: _seed,
        mode: Mode.drill,
        count: _batchSize,
        actor: widget.actor,
        scenario: widget.scenario,
        node: widget.node,
      );
    }
    _cursor = 0;
    _seed++;
  }

  Streak get _shownStreak =>
      _streak ??
      ref.watch(streakProvider(widget.pack.key)).value ??
      (current: 0, best: 0);

  // ---- hand flow -----------------------------------------------------------

  /// One tap records exactly one decision: [_chosen] is set synchronously
  /// before the async streak write, so a second tap (or a fast double-tap)
  /// can never double count.
  Future<void> _answer(int index) async {
    if (_answered || _batch.isEmpty) return;
    setState(() {
      _chosen = index;
      _stopTimer();
    });
    _revealFeedback();
    final row = spotOf(widget.pack, _current.node)?.hands[_current.hand];
    final p = row?.p ?? const <double>[];
    final correct = index < p.length && p[index] > 0;
    try {
      final streak = await recordDecision(
        ref,
        widget.pack.key,
        correct: correct,
      );
      if (mounted) setState(() => _streak = streak);
    } catch (_) {
      // The decision is shown either way; only the streak write failed.
      if (mounted) setState(() => _saveFailed = true);
    }
  }

  /// Countdown zero: reveal the answer without recording anything — no red
  /// verdict, no streak change, no skipped log.
  void _timeout() {
    if (_answered || widget.seconds <= 0) return;
    _stopTimer(); // the periodic clock stops the moment it fires.
    setState(() => _timedOut = true);
    _revealFeedback();
  }

  /// Next hand. Guarded on [_answered] so a double tap cannot skip twice.
  void _advance() {
    if (!_answered) return;
    final lastKey = _current.key;
    _cursor++;
    if (_cursor >= _batch.length) _draw(exclude: lastKey);
    setState(() {
      _chosen = -1;
      _timedOut = false;
      _saveFailed = false;
    });
    _arm();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _revealFeedback() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _verdictKey.currentContext;
      if (context != null) {
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 200),
          alignment: .1,
        );
      }
    });
  }

  // ---- countdown -----------------------------------------------------------

  void _arm() {
    _stopTimer();
    if (widget.seconds <= 0) return;
    _remaining = widget.seconds;
    if (!_paused) _tick();
  }

  void _tick() {
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _remaining -= 1);
      if (_remaining <= 0) _timeout();
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
        _paused = true;
        _stopTimer();
      case AppLifecycleState.resumed:
        _paused = false;
        if (!_answered && widget.seconds > 0 && _remaining > 0) _tick();
      default:
        break;
    }
  }

  // ---- build ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final prompt = _batch.isEmpty ? null : _current;
    final spot = prompt == null ? null : spotOf(widget.pack, prompt.node);
    return Scaffold(
      appBar: AppBar(
        title: prompt == null ? const Text('Preflop') : _header(_shownStreak),
        titleSpacing: 0,
      ),
      body: SafeArea(
        child: prompt == null || spot == null
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No hands match these filters.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : _body(prompt, spot),
      ),
    );
  }

  Widget _body(Prompt prompt, Spot spot) {
    return Column(
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                EndlessTableView(pack: widget.pack, spot: spot),
                const SizedBox(height: 12),
                HeroCards(prompt: prompt),
                const SizedBox(height: 12),
                _spotCaption(spot),
                if (_answered) ...<Widget>[
                  const SizedBox(height: 12),
                  _feedback(spot, prompt),
                ],
                if (_saveFailed) ...<Widget>[
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      const Icon(Icons.warning_amber, size: 14, color: _amber),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'The streak could not be saved.',
                          style: const TextStyle(fontSize: 12, color: _amber),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        _actionBar(spot, prompt),
      ],
    );
  }

  Widget _spotCaption(Spot spot) {
    final label = preflopSpotLabel(spot);
    final facing =
        spot.state.scenario == 'Facing open' ||
        spot.state.scenario == 'Facing 3-bet';
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: spot.actor,
            style: const TextStyle(color: _mint),
          ),
          TextSpan(
            text: label.substring(spot.actor.length),
            style: facing ? const TextStyle(color: kOpponentAccent) : null,
          ),
        ],
      ),
      key: const ValueKey('spot-caption'),
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
    );
  }

  /// Compact top row: the streak (current / best) and the countdown.
  Widget _header(Streak streak) {
    return Padding(
      padding: const EdgeInsets.only(right: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Flexible(
            child: Semantics(
              excludeSemantics: true,
              label: 'Streak ${streak.current}, best ${streak.best}.',
              child: Container(
                key: const ValueKey<String>('streak'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x33F2B33D),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0x66F2B33D)),
                ),
                // FittedBox keeps the streak text fully inside the chip at
                // every width and text scale instead of overflowing.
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
          ),
          if (widget.seconds > 0 && !_answered) const SizedBox(width: 8),
          if (widget.seconds > 0 && !_answered)
            Container(
              key: const ValueKey<String>('timer'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white10,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: Colors.white12),
              ),
              child: Text(
                '$_remaining s',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white70,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The instant feedback: verdict banner, mix descriptor and proportional
  /// bars with the chosen action highlighted. No confidence, details,
  /// reference extras or side drills — just the verdict and the mix.
  Widget _feedback(Spot spot, Prompt prompt) {
    final p = spot.hands[prompt.hand]!.p;
    final shares = wholePercentages(p);
    final live = [
      for (final (i, v) in p.indexed)
        if (v > 0) i,
    ];
    final top = shares.reduce((a, b) => a > b ? a : b);
    final leaders = live.where((i) => shares[i] == top).toList();
    final mixed = live.length > 1;
    // At 51/49 there is little practical difference. Keep the actual split
    // visible without suggesting one action is substantially better.
    final nearEven = live.length == 2 && top > 50 && top <= 55;
    final dom = leaders.length == 1 && !nearEven ? leaders.single : null;
    final correct = _chosen >= 0 && p[_chosen] > 0;
    final (IconData icon, Color color, Color bg, Color border) = _timedOut
        ? (Icons.hourglass_disabled, _muted, Colors.white10, Colors.white12)
        : correct
        ? (
            Icons.check_circle,
            _good,
            const Color(0x334ADE80),
            const Color(0x664ADE80),
          )
        : (
            Icons.cancel,
            _bad,
            const Color(0x33F87171),
            const Color(0x66F87171),
          );
    final String word = _timedOut ? 'Time' : (correct ? 'Correct' : 'Wrong');
    String describePlay() {
      if (!mixed) {
        final action = choiceLabel(spot, live.single, widget.pack.stackMbb);
        return correct ? action : 'Chart: $action';
      }
      if (nearEven) return 'Nearly even mix';
      if (leaders.length == live.length) return 'Equal mix';
      if (!correct) return 'Valid actions';
      if (!leaders.contains(_chosen)) return 'Less frequent';
      if (dom != null) return 'Most played';
      return 'Tied for most played';
    }

    final note = describePlay();
    final choice = _timedOut
        ? 'Streak unchanged'
        : 'You chose ${choiceLabel(spot, _chosen, widget.pack.stackMbb)}';
    return Column(
      key: _verdictKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(
          liveRegion: true,
          label: '$word. $choice. $note',
          excludeSemantics: true,
          child: Container(
            key: const ValueKey<String>('verdict-banner'),
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 22, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 10,
                        children: [
                          Text(
                            word,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: color,
                            ),
                          ),
                          if (!correct || mixed)
                            Text(choice, style: const TextStyle(fontSize: 13)),
                        ],
                      ),
                      Text(note, style: const TextStyle(fontSize: 15)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (mixed) ...<Widget>[
          const SizedBox(height: 12),
          for (final i in live) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _mixRow(spot, i, shares[i], dom),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Stack(
                      children: <Widget>[
                        Container(height: 8, color: Colors.white10),
                        FractionallySizedBox(
                          widthFactor: shares[i] / 100,
                          child: Container(
                            height: 8,
                            color: i == _chosen && !_timedOut
                                ? _good
                                : dom == i
                                ? const Color(0x9963E6BE)
                                : Colors.white30,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }

  /// One mix bar row: the action label, the 'You' marker on a chosen
  /// play in range, the 'Most played' marker only
  /// when the rounded shares do not tie, and the share itself.
  Widget _mixRow(Spot spot, int i, int share, int? dom) {
    final String label = choiceLabel(spot, i, widget.pack.stackMbb);
    final bool chosen = i == _chosen && !_timedOut;
    final bool mostPlayed = dom == i && !chosen;
    final String semantic = <String>[
      label,
      '$share%',
      if (chosen) 'you',
      if (mostPlayed) 'most played',
    ].join(', ');
    return Semantics(
      label: semantic,
      excludeSemantics: true,
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: chosen ? FontWeight.w800 : FontWeight.w600,
                color: chosen ? _mint : null,
              ),
            ),
          ),
          if (chosen) ...<Widget>[
            const SizedBox(width: 6),
            const Text(
              'You',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: _mint,
              ),
            ),
          ],
          if (mostPlayed) ...<Widget>[
            const SizedBox(width: 6),
            const Text(
              'Most played',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Colors.white70,
              ),
            ),
          ],
          const SizedBox(width: 8),
          Text(
            '$share%',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  /// The pinned bottom bar: big neutral action buttons before the answer,
  /// Ranges and Next after it. Neutral styling keeps the answer
  /// unrevealed; pack order is kept.
  Widget _actionBar(Spot spot, Prompt prompt) {
    return ConstrainedBox(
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
              if (_answered)
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('show-ranges'),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => RangeExplorer(
                              pack: widget.pack,
                              spot: spot,
                              hand: prompt.hand,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.grid_on_rounded, size: 20),
                        label: const FittedBox(child: Text('Ranges')),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(56),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey<String>('advance'),
                        onPressed: _advance,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(56),
                          textStyle: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                          backgroundColor: _mint,
                          foregroundColor: _inkOnMint,
                        ),
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Next'),
                        ),
                      ),
                    ),
                  ],
                )
              else if (spot.actions.length <= 3)
                Column(
                  children: <Widget>[
                    for (int i = 0; i < spot.actions.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(height: 8),
                      ElevatedButton(
                        key: ValueKey<String>('action-$i'),
                        onPressed: () => _answer(i),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 52),
                          backgroundColor: _actionBg,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            choiceLabel(spot, i, widget.pack.stackMbb),
                          ),
                        ),
                      ),
                    ],
                  ],
                )
              else
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (int i = 0; i < spot.actions.length; i++)
                      ElevatedButton(
                        key: ValueKey<String>('action-$i'),
                        onPressed: () => _answer(i),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(120, 52),
                          backgroundColor: _actionBg,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            choiceLabel(spot, i, widget.pack.stackMbb),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
