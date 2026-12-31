/// Experimental preview route for unverified imported preflop packs
/// (docs/PREFLOP.md): a pushed Material Scaffold where the player can try up
/// to [kPreviewHandLimit] hands of a pack that has never been verified.
///
/// Preview contract:
/// - the 'Unverified · preview only' banner stays visible throughout; each
///   pick shows the shared VerdictBanner plus the note 'Unscored preview —
///   unverified chart, counts toward best streak only';
/// - no training writes: no StudyStore run, no saved scores, no verification.
///   The only persistence is the personal best streak in the preferences
///   table; the rest of the state is in-memory and dies with the route;
/// - one legal action per spot: reference action percentages stay hidden
///   until the player picks, then every action shows its percentage with the
///   player's choice highlighted;
/// - 'Next' advances through the session and 'Done' on the last hand pops
///   the route; back pops too because nothing else is saved;
/// - scroll-safe at 360 × 800 with scaled text, large touch targets, preflop
///   only. The compact table, cards and history follow the same pattern as
///   lib/study/question.dart.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../packs/labels.dart';
import '../packs/pack.dart' show Pack, Spot, Strategy;
import 'engine.dart' show Grade, grade;
import 'feedback.dart' show spotOf;
import 'question.dart'
    show HeroCards, HistoryTags, PotLine, SpotTable, VerdictBanner, outcomeText;
import 'store.dart';
import 'types.dart' show Attempt, Mode, Prompt;

// Dark, high-contrast palette mirroring lib/study/question.dart.
const Color _cardBg = Color(0xFF192630);
const Color _actionBg = Color(0xFF22303C);
const Color _mint = Color(0xFF63E6BE);
const Color _amber = Color(0xFFF2B33D);
const Color _muted = Color(0xFF9AA7B4);
const Color _inkOnMint = Color(0xFF101820);

final BoxDecoration _cardDeco = BoxDecoration(
  color: _cardBg,
  borderRadius: BorderRadius.circular(14),
  border: Border.all(color: Colors.white10),
);

/// The preview session cap: the player tries about ten hands.
const int kPreviewHandLimit = 10;

/// The experimental preflop preview. [pack] is an unverified imported pack
/// (its status is never trusted or changed here) and [prompts] are the
/// candidate hands; at most [kPreviewHandLimit] of them are offered. [store]
/// and [packKey] persist only the personal best streak.
class PreflopPreview extends StatefulWidget {
  const PreflopPreview({
    super.key,
    required this.pack,
    required this.prompts,
    required this.store,
    required this.packKey,
  });

  final Pack pack;
  final List<Prompt> prompts;
  final StudyStore store;
  final String packKey;

  @override
  State<PreflopPreview> createState() => _PreflopPreviewState();
}

class _PreflopPreviewState extends State<PreflopPreview> {
  int _index = 0;
  int? _choice;

  // Same streak rule as the scored player: correct +1, wrong 0, no verdict
  // unchanged. Only the personal best reaches the store.
  int _streak = 0;
  int _best = 0;

  int get _count => widget.prompts.length.clamp(0, kPreviewHandLimit);

  @override
  void initState() {
    super.initState();
    _loadBest();
  }

  Future<void> _loadBest() async {
    final best = await widget.store.streakBest(widget.packKey);
    if (mounted) setState(() => _best = best);
  }

  @override
  void didUpdateWidget(PreflopPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.prompts != widget.prompts) {
      _index = 0;
      _choice = null;
      _streak = 0;
    }
    // A different pack carries a different personal best: reload it, the
    // same way a prompt change resets the session state.
    if (oldWidget.packKey != widget.packKey) _loadBest();
  }

  /// One legal action per spot: the first pick wins, nothing changes after.
  /// The pick is graded for the banner and the streak; nothing else is
  /// written.
  void _choose(int index) {
    if (_choice != null) return;
    setState(() => _choice = index);
    unawaited(_recordStreak());
  }

  Future<void> _recordStreak() async {
    final Grade g = grade(widget.pack, widget.prompts[_index], choice: _choice);
    // Same verdict source of truth as the scored player: error false is a
    // correct decision, true is wrong, null is no verdict (unchanged).
    final bool? correct = switch (g.error) {
      false => true,
      true => false,
      _ => null,
    };
    if (correct == null) return;
    _streak = correct ? _streak + 1 : 0;
    final best = await widget.store.recordStreak(
      widget.packKey,
      _streak,
      correct: correct,
    );
    if (mounted) setState(() => _best = best);
  }

  void _advance() {
    if (_index >= _count - 1) return;
    setState(() {
      _index++;
      _choice = null;
    });
  }

  void _done() => Navigator.pop(context);

  String get _rake => rakeLabel(<String, dynamic>{
    'percent': widget.pack.rake.percent,
    'capMbb': widget.pack.rake.capMbb,
    'rule': widget.pack.rake.rule,
    'dropMbb': widget.pack.rake.dropMbb,
  });

  @override
  Widget build(BuildContext context) {
    final Prompt? prompt = _count == 0 ? null : widget.prompts[_index];
    final Spot? spot = prompt == null ? null : spotOf(widget.pack, prompt.node);
    final bool last = _index >= _count - 1;
    final row = spot?.hands[prompt?.hand];
    final available = row != null && row.reachable;
    final canAdvance = _choice != null || !available;
    return Scaffold(
      appBar: AppBar(title: const Text('Preflop preview')),
      body: SafeArea(
        child: Column(
          children: <Widget>[
            // Always visible: the preview is explicitly unverified, preflop
            // only; only the best streak is written (see the reveal note).
            _banner(),
            Expanded(
              child: prompt == null
                  ? _emptyBody()
                  : SingleChildScrollView(
                      // Reset the scroll between hands and reveals so new
                      // content starts at the top (same rule as Question).
                      key: ValueKey<String>(
                        'preview-scroll-$_index-${_choice != null}',
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          _header(_count),
                          const SizedBox(height: 12),
                          if (spot == null)
                            Text('Spot ${prompt.node} unavailable.')
                          else if (!available)
                            Text('${prompt.hand} unavailable at this spot.')
                          else
                            Text(
                              preflopSpotLabel(spot),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          const SizedBox(height: 8),
                          HeroCards(prompt: prompt, actor: spot?.actor ?? '—'),
                          if (spot != null &&
                              available &&
                              _choice != null) ...<Widget>[
                            const SizedBox(height: 12),
                            _RevealCard(
                              pack: widget.pack,
                              prompt: prompt,
                              spot: spot,
                              row: row,
                              choice: _choice!,
                            ),
                          ],
                          if (canAdvance) ...<Widget>[
                            const SizedBox(height: 16),
                            FilledButton(
                              key: ValueKey<String>(last ? 'done' : 'advance'),
                              onPressed: last ? _done : _advance,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(52),
                                backgroundColor: _mint,
                                foregroundColor: _inkOnMint,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(last ? 'Done' : 'Next'),
                              ),
                            ),
                          ],
                          if (spot != null) ...<Widget>[
                            const SizedBox(height: 12),
                            PotLine(spot: spot),
                            const SizedBox(height: 12),
                            HistoryTags(spot: spot, actor: spot.actor),
                            const SizedBox(height: 12),
                            SpotTable(pack: widget.pack, spot: spot),
                          ],
                        ],
                      ),
                    ),
            ),
            if (spot != null && !canAdvance)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .35,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: _Actions(
                    spot: spot,
                    stackMbb: widget.pack.stackMbb,
                    onChoose: _choose,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _banner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      color: const Color(0x22F2B33D),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: const <Widget>[
          Text(
            'Unverified · preview only',
            key: ValueKey<String>('preview-unverified'),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: _amber,
            ),
          ),
          SizedBox(height: 2),
          Text(
            'Choose an action to see the split. Nothing is scored; the best '
            'streak counts.',
            style: TextStyle(fontSize: 12, color: _muted),
          ),
        ],
      ),
    );
  }

  Widget _emptyBody() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('No hands in this preview.'),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey<String>('done'),
              onPressed: _done,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: _mint,
                foregroundColor: _inkOnMint,
              ),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }

  /// Session progress, pack depth and rake. The scenario rides on the
  /// shared PotLine below, exactly as in the Question screen.
  Widget _header(int total) {
    final int decided = _index + (_choice != null ? 1 : 0);
    final String profile = <String>[
      '${widget.pack.seats.length}-max',
      bb(widget.pack.stackMbb),
      _rake,
      '${widget.pack.id} r${widget.pack.revision}',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Hand ${_index + 1} / $total',
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: decided / total,
          minHeight: 4,
          backgroundColor: Colors.white10,
          valueColor: const AlwaysStoppedAnimation<Color>(_mint),
        ),
        const SizedBox(height: 6),
        // Same in-memory streak rule as the scored player; only the best is
        // persisted (preview-streak-note in the reveal explains it).
        Text(
          'Streak $_streak · local best $_best',
          style: const TextStyle(fontSize: 12, color: _amber),
        ),
        const SizedBox(height: 6),
        Text(profile, style: const TextStyle(fontSize: 12, color: _muted)),
      ],
    );
  }
}

/// The post-choice reveal: the shared verdict banner with the streak note,
/// then every modeled action with its reference percentage and the player's
/// choice highlighted.
class _RevealCard extends StatelessWidget {
  const _RevealCard({
    required this.pack,
    required this.prompt,
    required this.spot,
    required this.row,
    required this.choice,
  });

  final Pack pack;
  final Prompt prompt;
  final Spot spot;
  final Strategy row;
  final int choice;

  @override
  Widget build(BuildContext context) {
    // The same grading source of truth as the scored player: the preview
    // check is not scored, but the streak counts.
    final Grade g = grade(pack, prompt, choice: choice);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDeco,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          VerdictBanner(grade: g, rng: prompt.mode == Mode.rng),
          const SizedBox(height: 6),
          Text(
            'Unscored preview — unverified chart, counts toward best '
            'streak only',
            key: const ValueKey<String>('preview-streak-note'),
            style: const TextStyle(fontSize: 12, color: _muted),
          ),
          const SizedBox(height: 2),
          Text(
            outcomeText(Attempt(choice: choice), spot, pack.stackMbb),
            style: const TextStyle(fontSize: 13, color: _muted),
          ),
          const SizedBox(height: 10),
          for (int i = 0; i < spot.actions.length; i++)
            _SplitRow(
              text:
                  '${choiceLabel(spot, i, pack.stackMbb)} '
                  '${percentage(row.p[i])}',
              chosen: i == choice,
            ),
        ],
      ),
    );
  }
}

/// One reference percentage row ('Fold 70%'); the chosen action's row is
/// highlighted in mint.
class _SplitRow extends StatelessWidget {
  const _SplitRow({required this.text, required this.chosen});

  final String text;
  final bool chosen;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: chosen ? const Color(0x3363E6BE) : Colors.white10,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: chosen ? const Color(0x6663E6BE) : Colors.white12,
        ),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                color: chosen ? _mint : Colors.white70,
                fontWeight: chosen ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
          if (chosen) ...<Widget>[
            const Text(
              'Your choice',
              style: TextStyle(
                fontSize: 11,
                color: _mint,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}

/// All modeled options for the spot, in the file's order.
class _Actions extends StatelessWidget {
  const _Actions({
    required this.spot,
    required this.stackMbb,
    required this.onChoose,
  });

  final Spot spot;
  final int stackMbb;
  final ValueChanged<int> onChoose;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (int i = 0; i < spot.actions.length; i++)
          ElevatedButton(
            key: ValueKey<String>('action-$i'),
            onPressed: () => onChoose(i),
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(110, 52),
              backgroundColor: _actionBg,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(choiceLabel(spot, i, stackMbb)),
            ),
          ),
      ],
    );
  }
}
