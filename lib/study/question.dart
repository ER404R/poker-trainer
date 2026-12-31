/// Milestone 3 (spec §4, §5, §6A.B): the study decision widget and the
/// reusable per-hand feedback card. Material 3, embedded under the parent's
/// SafeArea: the parent owns the AppBar, timer, skip, pause, persistence,
/// routing and assessment suppression.
///
/// Contract: [index] is zero-based, `total == 0` means unlimited, and
/// [answer] is non-null only during feedback. Every action button carries
/// ValueKey('action-$i') (0-based) and the advance button ValueKey('advance').
/// Action buttons are neutral and stay in pack order — the answer is never
/// revealed through colours or ordering (spec §4).
library;

import 'dart:math' show max, min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../packs/betting.dart' show BettingState;
import '../packs/classes.dart' show handNames;
import '../packs/labels.dart';
import '../packs/pack.dart';
import 'engine.dart';
import 'feedback.dart';
import 'help.dart';
import 'types.dart';

// Dark, high-contrast palette for the question card (spec §4).
const Color _cardBg = Color(0xFF192630);
const Color _actionBg = Color(0xFF22303C);
const Color _mint = Color(0xFF63E6BE);
const Color _amber = Color(0xFFF2B33D);
const Color _good = Color(0xFF4ADE80);
const Color _bad = Color(0xFFF87171);
const Color _muted = Color(0xFF9AA7B4);
const Color _inkOnMint = Color(0xFF101820);
const Color _suitRed = Color(0xFFB91C38);

final BoxDecoration _cardDeco = BoxDecoration(
  color: _cardBg,
  borderRadius: BorderRadius.circular(14),
  border: Border.all(color: Colors.white10),
);

String _two(int n) => n.toString().padLeft(2, '0');

/// The decision screen body (spec §4, brief §5): one compact progress row
/// with streak and help in the header; the centered spot label and hero
/// cards, then the feedback card once answered; pot, call and the single
/// table/history strip below. Actions are anchored at the bottom with the
/// compact confidence row above them. Scroll the whole body; at 360 × 800
/// and with scaled text nothing overflows.
class Question extends StatefulWidget {
  const Question({
    super.key,
    required this.pack,
    required this.prompt,
    required this.index,
    required this.total,
    required this.assessment,
    required this.busy,
    required this.answer,
    required this.streak,
    required this.unscored,
    required this.submit,
    required this.onNext,
    required this.onMatrix,
    required this.onPractise,
    required this.onFrequency,
  });

  final Pack pack;
  final Prompt prompt;

  /// Zero-based prompt index.
  final int index;

  /// Session length; 0 means unlimited.
  final int total;

  /// True for test, diagnostic and checkpoint runs: no hint, matrix, feedback
  /// or solution access (spec §4, §6A).
  final bool assessment;

  final bool busy;

  /// Non-null only during feedback (spec Run.feedback).
  final Attempt? answer;

  /// In-memory consecutive-correct streak (correct +1, wrong 0, no verdict
  /// unchanged). The personal best lives in the setup/summary, not here.
  final int streak;

  /// Practice run: the same card, one muted 'Practice — not scored' line.
  final bool unscored;

  final ValueChanged<Attempt> submit;
  final VoidCallback onNext;
  final VoidCallback onMatrix;
  final VoidCallback onPractise;
  final VoidCallback onFrequency;

  @override
  State<Question> createState() => _QuestionState();
}

class _QuestionState extends State<Question> {
  /// Double-submit guard on top of the parent's busy flag (spec §4: disable
  /// double submits). Reset when the prompt changes.
  bool _sent = false;
  bool _hintShown = false;

  /// Optional Sure/Unsure confidence, unset by default (spec §6A.A.2).
  bool? _sure;

  /// Frequency-mode split estimate, one weight per modeled action.
  List<double> _split = const <double>[];

  @override
  void initState() {
    super.initState();
    _split = List<double>.filled(_actionCount, 0);
  }

  @override
  void didUpdateWidget(Question oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.prompt.key != widget.prompt.key ||
        oldWidget.index != widget.index) {
      _sent = false;
      _hintShown = false;
      _sure = null;
      _split = List<double>.filled(_actionCount, 0);
    } else if (oldWidget.busy && !widget.busy && !_answered) {
      // The write failed; leave the same deal and selections available.
      _sent = false;
    }
  }

  int get _actionCount =>
      spotOf(widget.pack, widget.prompt.node)?.actions.length ?? 0;

  bool get _answered => widget.answer != null;

  bool get _interactive => !_answered && !widget.busy && !_sent;

  bool get _isLearn => widget.prompt.mode == Mode.learn && !widget.assessment;

  bool get _isFrequency => widget.prompt.mode == Mode.frequency;

  bool get _complete =>
      (_split.fold<double>(0, (sum, p) => sum + p) - 1).abs() < 1e-8;

  void _submitChoice(int index) {
    if (_sent || _answered || widget.busy) return;
    _sent = true;
    widget.submit(Attempt(choice: index, sure: _sure, assisted: _isLearn));
  }

  void _submitSplit() {
    if (_sent || _answered || widget.busy || !_complete) return;
    _sent = true;
    widget.submit(
      Attempt(
        split: List<double>.unmodifiable(_split),
        sure: _sure,
        assisted: _hintShown,
      ),
    );
  }

  KeyEventResult _onKeyEvent(KeyEvent event, Spot? spot) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_answered) {
      final bool advance =
          event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter;
      if (advance && !widget.busy) {
        widget.onNext();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (widget.busy || _sent || _isFrequency || spot == null) {
      return KeyEventResult.ignored;
    }
    final int? action = _digitAction(event.logicalKey);
    if (action != null && action < spot.actions.length) {
      _submitChoice(action);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Numbered action keys on desktop (spec §4): 1..9 map to actions 0..8.
  int? _digitAction(LogicalKeyboardKey key) {
    switch (key) {
      case LogicalKeyboardKey.digit1:
      case LogicalKeyboardKey.numpad1:
        return 0;
      case LogicalKeyboardKey.digit2:
      case LogicalKeyboardKey.numpad2:
        return 1;
      case LogicalKeyboardKey.digit3:
      case LogicalKeyboardKey.numpad3:
        return 2;
      case LogicalKeyboardKey.digit4:
      case LogicalKeyboardKey.numpad4:
        return 3;
      case LogicalKeyboardKey.digit5:
      case LogicalKeyboardKey.numpad5:
        return 4;
      case LogicalKeyboardKey.digit6:
      case LogicalKeyboardKey.numpad6:
        return 5;
      case LogicalKeyboardKey.digit7:
      case LogicalKeyboardKey.numpad7:
        return 6;
      case LogicalKeyboardKey.digit8:
      case LogicalKeyboardKey.numpad8:
        return 7;
      case LogicalKeyboardKey.digit9:
      case LogicalKeyboardKey.numpad9:
        return 8;
      default:
        return null;
    }
  }

  /// The graded feedback for the current answer, hidden during assessment.
  ({Grade grade, StudyFeedback feedback})? _feedbackFor(Attempt answer) {
    if (_answered && !widget.assessment) {
      final Grade g = grade(
        widget.pack,
        widget.prompt,
        choice: answer.choice,
        split: answer.split,
      );
      return (
        grade: g,
        feedback: buildFeedback(
          pack: widget.pack,
          prompt: widget.prompt,
          answer: answer,
          grade: g,
        ),
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final Spot? spot = spotOf(widget.pack, widget.prompt.node);
    final Attempt? answer = widget.answer;
    final bool answered = _answered;
    final ({Grade grade, StudyFeedback feedback})? result = answer == null
        ? null
        : _feedbackFor(answer);

    return Focus(
      autofocus: true,
      onKeyEvent: (FocusNode node, KeyEvent event) => _onKeyEvent(event, spot),
      child: Column(
        children: <Widget>[
          if (MediaQuery.sizeOf(context).height >= 540) _header(context, spot),
          Expanded(
            child: SingleChildScrollView(
              // Reset scroll on question/feedback changes so the feedback is
              // visible immediately (same rule as the milestone 1 drill).
              key: ValueKey<String>(
                'question-scroll-${widget.index}-${answered ? 'feedback' : 'question'}',
              ),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (MediaQuery.sizeOf(context).height < 540)
                    _header(context, spot),
                  if (!widget.assessment &&
                      widget.prompt.reason.contains('fallback'))
                    const Text('No boundary hands available · regular drill'),
                  if (widget.prompt.reason.contains('practice') ||
                      (spot?.hands.values.any(
                            (row) => row.reachable && row.reach == null,
                          ) ??
                          false))
                    const Text('Practice · reach unavailable'),
                  // One strong, centered spot label: the position line lives
                  // here, never duplicated beside the cards (brief §5).
                  if (spot != null) ...<Widget>[
                    Text(
                      preflopSpotLabel(spot),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  HeroCards(prompt: widget.prompt),
                  if (result != null) ...<Widget>[
                    const SizedBox(height: 12),
                    _FeedbackCard(
                      result: result,
                      pack: widget.pack,
                      prompt: widget.prompt,
                      spot: spot,
                      busy: widget.busy,
                      unscored: widget.unscored,
                      onMatrix: widget.onMatrix,
                      onPractise: widget.onPractise,
                      onFrequency: widget.onFrequency,
                    ),
                  ],
                  if (!answered && widget.prompt.mode == Mode.rng) ...<Widget>[
                    const SizedBox(height: 12),
                    _TicketCard(ticket: widget.prompt.ticket),
                  ],
                  if (!answered && _isFrequency && spot != null) ...<Widget>[
                    const SizedBox(height: 12),
                    _SplitEditor(
                      spot: spot,
                      stackMbb: widget.pack.stackMbb,
                      split: _split,
                      enabled: _interactive,
                      onChanged: (int i, double v) =>
                          setState(() => _split[i] = v),
                    ),
                  ],
                  if (_isLearn && !answered) ...<Widget>[
                    const SizedBox(height: 12),
                    _HintCard(
                      spot: spot,
                      stackMbb: widget.pack.stackMbb,
                      shown: _hintShown,
                      hand: widget.prompt.hand,
                    ),
                  ],
                  if (answered && widget.assessment) ...<Widget>[
                    const SizedBox(height: 12),
                    _AssessmentAnsweredCard(
                      spot: spot,
                      stackMbb: widget.pack.stackMbb,
                      answer: answer!,
                    ),
                  ],
                  if (spot != null) ...<Widget>[
                    const SizedBox(height: 12),
                    PotLine(spot: spot),
                    const SizedBox(height: 10),
                    _TableStrip(pack: widget.pack, spot: spot),
                  ],
                ],
              ),
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .42,
            ),
            child: SingleChildScrollView(child: _actionBar(context, spot)),
          ),
        ],
      ),
    );
  }

  /// One compact row: progress, streak and the 48dp help entry — the mode
  /// name lives in the parent's app bar, never twice (brief §5).
  Widget _header(BuildContext context, Spot? spot) {
    final int decided = widget.index + (_answered ? 1 : 0);
    final String progress = widget.total == 0
        ? 'Question ${widget.index + 1} · unlimited'
        : 'Question ${min(widget.index + 1, widget.total)} / ${widget.total}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  progress,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _muted,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (widget.pack.demo) const _DemoChip(),
              const SizedBox(width: 8),
              // In-memory streak only (brief §5): the personal best lives in
              // setup and the summary, and the live streak is hidden during
              // assessments so a reset never leaks the verdict. Tap for the
              // one-line explanation.
              if (!widget.pack.demo && !widget.assessment)
                GestureDetector(
                  onTap: () => showHelpSheet(context, term: 'Streak'),
                  child: Semantics(
                    label: 'Streak ${widget.streak}.',
                    child: Container(
                      key: const ValueKey<String>('streak-chip'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x33F2B33D),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0x66F2B33D)),
                      ),
                      child: Text(
                        'Streak ${widget.streak}',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: _amber,
                        ),
                      ),
                    ),
                  ),
                ),
              IconButton(
                key: const ValueKey<String>('help'),
                onPressed: () => showHelpSheet(context),
                icon: const Icon(Icons.help_outline, size: 20),
                tooltip: 'Help',
              ),
            ],
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            // total == 0 is unlimited: no fixed progress fraction.
            value: widget.total == 0 ? 0 : decided / widget.total,
            minHeight: 4,
            backgroundColor: Colors.white10,
            valueColor: const AlwaysStoppedAnimation<Color>(_mint),
          ),
        ],
      ),
    );
  }

  Widget _actionBar(BuildContext context, Spot? spot) {
    final List<(String, int?)> actions =
        spot?.actions ?? const <(String, int?)>[];
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool wide = constraints.maxWidth > 640;
        final bool answered = _answered;
        final bool interactive = _interactive;
        return Container(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Colors.white12)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // Compact confidence row directly above the buttons (brief §5):
              // optional and cost-free, never evidence of correctness.
              if (!answered) ...<Widget>[
                _ConfidenceRow(
                  sure: _sure,
                  enabled: interactive,
                  onSure: (bool v) => setState(() => _sure = v),
                ),
                const SizedBox(height: 8),
              ],
              if (answered)
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _OutcomeChip(
                        outcomeText(widget.answer!, spot, widget.pack.stackMbb),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 148,
                      child: FilledButton(
                        key: const ValueKey<String>('advance'),
                        onPressed: widget.busy ? null : widget.onNext,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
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
              else if (_isFrequency)
                FilledButton(
                  key: const ValueKey<String>('submit'),
                  onPressed: interactive && _complete ? _submitSplit : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                    backgroundColor: _mint,
                    foregroundColor: _inkOnMint,
                  ),
                  child: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Submit estimate'),
                  ),
                )
              else if (actions.isNotEmpty)
                // Brief §5: full-width stacked buttons when three actions or
                // fewer, a wrapping grid beyond that. Neutral styling: no
                // colour or ordering reveals the answer; pack order is kept.
                actions.length <= 3
                    ? Column(
                        children: <Widget>[
                          for (int i = 0; i < actions.length; i++) ...<Widget>[
                            if (i > 0) const SizedBox(height: 8),
                            ElevatedButton(
                              key: ValueKey<String>('action-$i'),
                              onPressed: interactive
                                  ? () => _submitChoice(i)
                                  : null,
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(double.infinity, 48),
                                backgroundColor: _actionBg,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  choiceLabel(spot!, i, widget.pack.stackMbb),
                                ),
                              ),
                            ),
                          ],
                        ],
                      )
                    : Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          for (int i = 0; i < actions.length; i++)
                            ElevatedButton(
                              key: ValueKey<String>('action-$i'),
                              onPressed: interactive
                                  ? () => _submitChoice(i)
                                  : null,
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(96, 48),
                                backgroundColor: _actionBg,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  choiceLabel(spot!, i, widget.pack.stackMbb),
                                ),
                              ),
                            ),
                        ],
                      ),
              if (_isLearn && !answered) ...<Widget>[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey<String>('hint'),
                  onPressed: interactive
                      ? () => setState(() => _hintShown = !_hintShown)
                      : null,
                  icon: const Icon(Icons.lightbulb_outline, size: 18),
                  label: Text(_hintShown ? 'Hide hint' : 'Hint'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    foregroundColor: _amber,
                  ),
                ),
              ],
              if (wide && !_isFrequency) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  answered
                      ? 'Keys: Enter = next'
                      : 'Keys: 1–${actions.length} = choose action',
                  style: const TextStyle(fontSize: 11, color: _muted),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Per-hand feedback card reused by history review (spec §5 Review, §6A.B):
/// outcome, reference percentages, EV facts, nearest comparison with the
/// suited/offsuit counterpart toggle, split score and RNG mapping. Read-only;
/// the parent owns navigation, notes and bookmarks.
class AnswerCard extends StatelessWidget {
  const AnswerCard({
    super.key,
    required this.pack,
    required this.prompt,
    required this.answer,
  });

  final Pack pack;
  final Prompt prompt;
  final Attempt answer;

  @override
  Widget build(BuildContext context) {
    final Spot? spot = spotOf(pack, prompt.node);
    final Grade g = grade(
      pack,
      prompt,
      choice: answer.choice,
      split: answer.split,
    );
    final StudyFeedback feedback = buildFeedback(
      pack: pack,
      prompt: prompt,
      answer: answer,
      grade: g,
    );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDeco,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // The hand identity stays visible in review: the banner alone does
          // not say which hand the verdict belongs to.
          Text(
            '${prompt.hand} · ${prompt.first} ${prompt.second}',
            style: const TextStyle(fontSize: 13, color: _muted),
          ),
          const SizedBox(height: 6),
          FeedbackPanel(
            feedback: feedback,
            grade: g,
            rng: prompt.mode == Mode.rng,
            spot: spot,
            hand: prompt.hand,
            stackMbb: pack.stackMbb,
          ),
        ],
      ),
    );
  }
}

// ---- shared board pieces ---------------------------------------------------

/// The compact spot table (spec §4): positions, dealer, stacks,
/// contributions and folded seats, for any 4–9 seat pack. It fits the
/// available width (cells scale their text down as needed); wider packs
/// scroll horizontally and everything scales with large text.
class SpotTable extends StatelessWidget {
  const SpotTable({super.key, required this.pack, required this.spot});

  final Pack pack;
  final Spot spot;

  String _stateFor(String seat) {
    final BettingState state = spot.state;
    if (state.folded.contains(seat)) return 'Fold';
    if (seat == spot.actor) return 'You';
    if (seat == 'BTN') return 'Dealer';
    if (state.pending.contains(seat)) return 'To act';
    return '—';
  }

  Widget _stateCell(BuildContext context, String seat) {
    return switch (_stateFor(seat)) {
      'Fold' => _cell(context, 'Fold', color: Colors.white70, bold: true),
      'You' => _cell(context, 'You', color: _mint, bold: true),
      'To act' => _cell(context, 'To act', color: Colors.white70),
      'Dealer' => _cell(context, 'Dealer', color: Colors.white70),
      _ => _cell(context, '—', color: _muted),
    };
  }

  @override
  Widget build(BuildContext context) {
    final List<String> seats = pack.seats;
    final BettingState state = spot.state;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double scale = max(
          1.0,
          MediaQuery.textScalerOf(context).scale(11) / 11,
        );
        final double minWidth = (64 + 46 * seats.length) * scale;
        // Fit the available width whenever there is one: six seats stay fully
        // visible at 360 dp instead of clipping the last column or scrolling
        // the row labels out of view. Cells shrink their text (FittedBox)
        // rather than overflow.
        final double width = constraints.maxWidth.isFinite
            ? constraints.maxWidth - 18
            : minWidth;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: _cardDeco,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              child: Table(
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: <int, TableColumnWidth>{
                  0: FixedColumnWidth(64 * scale),
                  for (int i = 1; i <= seats.length; i++)
                    i: const FlexColumnWidth(1),
                },
                children: <TableRow>[
                  TableRow(
                    children: <Widget>[
                      _cell(context, '', label: true),
                      for (final String seat in seats)
                        _cell(
                          context,
                          seat,
                          color: seat == spot.actor ? _mint : null,
                          bold: seat == spot.actor,
                        ),
                    ],
                  ),
                  TableRow(
                    children: <Widget>[
                      _cell(context, 'Stack BB', label: true),
                      for (final String seat in seats)
                        _cell(
                          context,
                          bb(pack.stackMbb - state.contributions[seat]!),
                        ),
                    ],
                  ),
                  TableRow(
                    children: <Widget>[
                      _cell(context, 'Contrib BB', label: true),
                      for (final String seat in seats)
                        _cell(context, bb(state.contributions[seat]!)),
                    ],
                  ),
                  TableRow(
                    children: <Widget>[
                      _cell(context, 'State', label: true),
                      for (final String seat in seats)
                        _stateCell(context, seat),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _cell(
    BuildContext context,
    String text, {
    Color? color,
    bool bold = false,
    bool label = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: label ? Alignment.centerLeft : Alignment.center,
        child: Text(
          text,
          textAlign: label ? TextAlign.left : TextAlign.center,
          style: TextStyle(
            fontSize: label ? 10 : 11,
            color:
                color ??
                (label ? _muted : Theme.of(context).textTheme.bodySmall?.color),
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

/// Pot and amount to call, front and centre (spec §4): the pot is bold, the
/// call is a mint chip so the price of acting is never buried. The total
/// raise size is already in the spot title and action history.
class PotLine extends StatelessWidget {
  const PotLine({super.key, required this.spot});

  final Spot spot;

  @override
  Widget build(BuildContext context) {
    final BettingState state = spot.state;
    // Wrap keeps pot and call on one line at real widths and degrades to a
    // second line under huge text instead of overflowing.
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Text(
          'Pot ${bb(state.potMbb)}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        if (state.callMbb > 0)
          Container(
            key: const ValueKey<String>('to-call'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0x2263E6BE),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0x6663E6BE)),
            ),
            child: Text(
              'To call ${bb(state.callMbb)}',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: _mint,
              ),
            ),
          ),
      ],
    );
  }
}

/// One compact, readable history: wrapping chips
/// where every seat appears exactly once — acted seats show their action
/// with the size ('UTG fold', 'CO raise 3 BB'), the actor shows 'you', and
/// untouched seats keep their stack ('BTN 100'). No 'fold' vs 'folded'
/// duplicates. Tapping opens the full [SpotTable] sheet.
class _TableStrip extends StatelessWidget {
  const _TableStrip({required this.pack, required this.spot});

  final Pack pack;
  final Spot spot;

  /// Stack in BB without the unit: 99500 → '99.5', 1000 → '1'.
  static String _bb(int mbb) {
    final String s = (mbb / 1000).toStringAsFixed(1);
    return s.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  String _verb(String action, int target) => switch (action) {
    'fold' => 'fold',
    'check' => 'check',
    'call' => 'call ${bb(target)}',
    'complete' => 'complete ${bb(target)}',
    'raise' => 'raise ${bb(target)}',
    'allIn' => 'all-in ${bb(target)}',
    _ => action,
  };

  String _chip(String seat) {
    final BettingState state = spot.state;
    for (final (String s, String action, int target) in spot.history) {
      if (s == seat) return '$seat ${_verb(action, target)}';
    }
    if (state.folded.contains(seat)) return '$seat fold';
    if (seat == spot.actor) return '$seat you';
    return '$seat ${_bb(pack.stackMbb - (state.contributions[seat] ?? 0))}';
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: const ValueKey<String>('seat-strip'),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (BuildContext sheetContext) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  preflopSpotLabel(spot),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                SpotTable(pack: pack, spot: spot),
              ],
            ),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.table_rows_outlined, size: 16, color: _muted),
              SizedBox(width: 6),
              Text('Table', style: TextStyle(color: _muted, fontSize: 13)),
              Icon(Icons.expand_more, size: 18, color: _muted),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final String seat in pack.seats)
                _Chip(_chip(seat), highlight: seat == spot.actor),
            ],
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, {this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: highlight ? const Color(0x3363E6BE) : Colors.white10,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: highlight ? const Color(0x6663E6BE) : Colors.white12,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          color: highlight ? _mint : _muted,
          fontWeight: highlight ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
    );
  }
}

/// Hero cards and hand class (spec §4): two crisp playing cards centred as
/// one unit, with the hand notation beside them in large bold type.
class HeroCards extends StatelessWidget {
  const HeroCards({super.key, required this.prompt});

  final Prompt prompt;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        _PlayingCard(prompt.first),
        const SizedBox(width: 10),
        _PlayingCard(prompt.second),
        const SizedBox(width: 12),
        Text(
          prompt.hand,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ],
    );
  }
}

/// A crisp white playing card: rank in the corner, suit centred, soft lift.
class _PlayingCard extends StatelessWidget {
  const _PlayingCard(this.card);

  /// One card string, e.g. 'K♠'.
  final String card;

  @override
  Widget build(BuildContext context) {
    final bool red = card.contains('♥') || card.contains('♦');
    final Color ink = red ? _suitRed : _inkOnMint;
    return Container(
      width: 64,
      height: 92,
      decoration: BoxDecoration(
        color: const Color(0xFFF7FAFC),
        borderRadius: BorderRadius.circular(14),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Stack(
        children: <Widget>[
          if (card.length >= 2) ...<Widget>[
            Positioned(
              left: 8,
              top: 6,
              child: Text(
                card[0],
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: ink,
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 10,
              child: Text(
                card[1],
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 36, color: ink),
              ),
            ),
          ] else
            Center(
              child: Text(card, style: TextStyle(fontSize: 28, color: ink)),
            ),
        ],
      ),
    );
  }
}

class _DemoChip extends StatelessWidget {
  const _DemoChip();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0x33F2B33D),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0x66F2B33D)),
      ),
      child: const Text(
        'Demo',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: _amber,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

/// RNG execution prompt: the visible random ticket 00–99 (spec §5 frequency).
/// The mapping stays hidden until answered.
class _TicketCard extends StatelessWidget {
  const _TicketCard({required this.ticket});

  final int ticket;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDeco,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Ticket ${_two(ticket)}',
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              color: _mint,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Choose the action the reference maps to this ticket. '
            'The mapping is shown after you answer.',
            style: TextStyle(fontSize: 12, color: _muted),
          ),
        ],
      ),
    );
  }
}

/// Split editor for frequency estimates (spec §5 frequency): one weight per
/// modeled action in fixed pack order.
class _SplitEditor extends StatelessWidget {
  const _SplitEditor({
    required this.spot,
    required this.stackMbb,
    required this.split,
    required this.enabled,
    required this.onChanged,
  });

  final Spot spot;
  final int stackMbb;
  final List<double> split;
  final bool enabled;
  final void Function(int index, double value) onChanged;

  @override
  Widget build(BuildContext context) {
    final double sum = split.fold(0, (double a, double b) => a + b);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDeco,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            'Estimate the full action split.',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          for (int i = 0; i < spot.actions.length; i++)
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    choiceLabel(spot, i, stackMbb),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                SizedBox(
                  width: 56,
                  child: Text(
                    percentage(split[i]),
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 13, color: _muted),
                  ),
                ),
                Expanded(
                  child: Slider(
                    divisions: 100,
                    value: split[i].clamp(0, 1),
                    onChanged: enabled ? (double v) => onChanged(i, v) : null,
                  ),
                ),
              ],
            ),
          Text(
            'Sum: ${percentage(sum)}'
            '${(sum - 1).abs() > 0.005 ? ' — a complete split totals 100%' : ''}',
            style: TextStyle(
              fontSize: 12,
              color: (sum - 1).abs() > 0.005 ? _amber : _muted,
            ),
          ),
        ],
      ),
    );
  }
}

/// Learn-mode hint (spec §5: reveal hints; assisted attempts are excluded
/// from tests). The hint is the reference split for this hand.
class _HintCard extends StatelessWidget {
  const _HintCard({
    required this.spot,
    required this.stackMbb,
    required this.shown,
    required this.hand,
  });

  final Spot? spot;
  final int stackMbb;
  final bool shown;
  final String hand;

  @override
  Widget build(BuildContext context) {
    if (!shown) return const SizedBox.shrink();
    final Strategy? row = spot?.hands[hand];
    final String text = row == null || !row.reachable
        ? 'This hand is not in the reference for this spot.'
        : 'Reference: ${splitText(spot!, row.p, stackMbb)}.';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0x22F2B33D),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x55F2B33D)),
      ),
      child: Text(text, style: const TextStyle(fontSize: 13, color: _amber)),
    );
  }
}

/// Optional Sure/Unsure toggle before submission, unset by default
/// (spec §6A.A.2: confidence is never evidence of correctness).
class _ConfidenceRow extends StatelessWidget {
  const _ConfidenceRow({
    required this.sure,
    required this.enabled,
    required this.onSure,
  });

  final bool? sure;
  final bool enabled;
  final ValueChanged<bool> onSure;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        const Text(
          'Confidence (optional)',
          style: TextStyle(fontSize: 12, color: _muted),
        ),
        // Keep both options together if large type pushes them below the label.
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            SizedBox(
              height: kMinInteractiveDimension,
              child: ChoiceChip(
                key: const ValueKey<String>('sure'),
                showCheckmark: false,
                label: const Text('Sure'),
                selected: sure == true,
                onSelected: enabled ? (_) => onSure(true) : null,
              ),
            ),
            SizedBox(
              height: kMinInteractiveDimension,
              child: ChoiceChip(
                key: const ValueKey<String>('unsure'),
                showCheckmark: false,
                label: const Text('Unsure'),
                selected: sure == false,
                onSelected: enabled ? (_) => onSure(false) : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Post-answer state during an assessment: the choice is acknowledged, but
/// no feedback, matrix or solution access is shown (spec §4, §6A).
class _AssessmentAnsweredCard extends StatelessWidget {
  const _AssessmentAnsweredCard({
    required this.spot,
    required this.stackMbb,
    required this.answer,
  });

  final Spot? spot;
  final int stackMbb;
  final Attempt answer;

  @override
  Widget build(BuildContext context) {
    final String chosen = answer.choice != null && spot != null
        ? 'You chose ${choiceLabel(spot!, answer.choice!, stackMbb)}.'
        : answer.status == 'skipped'
        ? 'Skipped — no answer recorded.'
        : answer.status == 'timeout'
        ? 'Timed out — no answer recorded.'
        : 'Estimate recorded.';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDeco,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(chosen, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text(
            'Feedback and solution access stay hidden during the assessment.',
            style: TextStyle(fontSize: 12, color: _muted),
          ),
        ],
      ),
    );
  }
}

/// The post-answer feedback card (brief §4, §6): warnings once, the plain
/// verdict word, proportional frequency bars, one easy 'See chart' entry, and
/// every secondary fact and action (compare, drill, estimate) folded into a
/// single 'Details' tile. Practice runs add one muted 'Practice — not scored'
/// line.
class _FeedbackCard extends StatelessWidget {
  const _FeedbackCard({
    required this.result,
    required this.pack,
    required this.prompt,
    required this.spot,
    required this.busy,
    required this.unscored,
    required this.onMatrix,
    required this.onPractise,
    required this.onFrequency,
  });

  final ({Grade grade, StudyFeedback feedback}) result;
  final Pack pack;
  final Prompt prompt;
  final Spot? spot;
  final bool busy;
  final bool unscored;
  final VoidCallback onMatrix;
  final VoidCallback onPractise;
  final VoidCallback onFrequency;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDeco,
      child: FeedbackPanel(
        feedback: result.feedback,
        grade: result.grade,
        rng: prompt.mode == Mode.rng,
        unscored: unscored,
        busy: busy,
        showActions: true,
        // The anchored 'You chose …' chip next to Next already says it once.
        hideChoiceOutcome: true,
        spot: spot,
        hand: prompt.hand,
        stackMbb: pack.stackMbb,
        onMatrix: onMatrix,
        onPractise: onPractise,
        onFrequency: onFrequency,
      ),
    );
  }
}

/// The shared feedback body: warnings, verdict banner, frequency bars, the
/// easy chart entry and one 'Details' tile holding every secondary fact and
/// action. Used by the live drill card and the history review card alike, so
/// both deduplicate the same way.
class FeedbackPanel extends StatelessWidget {
  const FeedbackPanel({
    super.key,
    required this.feedback,
    required this.grade,
    required this.rng,
    this.spot,
    this.hand = '',
    this.stackMbb = 0,
    this.unscored = false,
    this.busy = false,
    this.showActions = false,
    this.hideChoiceOutcome = false,
    this.onMatrix,
    this.onPractise,
    this.onFrequency,
  });

  final StudyFeedback feedback;
  final Grade grade;
  final bool rng;
  final Spot? spot;
  final String hand;
  final int stackMbb;
  final bool unscored;
  final bool busy;
  final bool showActions;
  final bool hideChoiceOutcome;
  final VoidCallback? onMatrix;
  final VoidCallback? onPractise;
  final VoidCallback? onFrequency;

  @override
  Widget build(BuildContext context) {
    final List<MixEntry> mix = feedback.mix ?? const <MixEntry>[];
    final List<Fact> facts = <Fact>[
      for (final Fact fact in feedback.facts)
        if (fact.text != feedback.detail &&
            !(hideChoiceOutcome &&
                fact.kind == FactKind.outcome &&
                fact.text.startsWith('You')))
          fact,
    ];
    final bool mixed = feedback.next == NextExercise.frequency;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final String warning in feedback.warnings)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(Icons.warning_amber, size: 14, color: _amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    warning,
                    style: const TextStyle(fontSize: 12, color: _amber),
                  ),
                ),
              ],
            ),
          ),
        VerdictBanner(feedback: feedback, grade: grade, rng: rng),
        if (mix.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          MixBars(mix: mix),
        ],
        if (unscored) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            'Practice — not scored',
            key: const ValueKey<String>('unscored-note'),
            style: const TextStyle(fontSize: 12, color: _muted),
          ),
        ],
        if (showActions) ...<Widget>[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey<String>('matrix'),
            onPressed: busy ? null : onMatrix,
            icon: const Icon(Icons.grid_view, size: 18),
            label: const Text('See chart'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
              key: const ValueKey<String>('details'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 4),
              title: Text(
                'Details',
                style: const TextStyle(fontSize: 13, color: _muted),
              ),
              children: <Widget>[
                _FactsList(facts: facts),
                if (spot != null)
                  _CounterpartToggle(
                    spot: spot!,
                    stackMbb: stackMbb,
                    hand: hand,
                  ),
                if (showActions)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        OutlinedButton.icon(
                          key: const ValueKey<String>('practise'),
                          onPressed: busy ? null : onPractise,
                          icon: const Icon(Icons.fitness_center, size: 18),
                          label: const Text('Drill this spot'),
                        ),
                        if (mixed)
                          OutlinedButton.icon(
                            key: const ValueKey<String>('frequency'),
                            onPressed: busy ? null : onFrequency,
                            icon: const Icon(Icons.percent, size: 18),
                            label: const Text('Estimate the split'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Proportional frequency bars (brief §4): one row per supported action —
/// label, share, and a bar scaled to the share. The chosen action is marked
/// 'You' in mint; a different main play is marked 'Most played'. A genuine tie
/// carries no chart marker, so no single best is implied. Small supported
/// shares keep a visible stub instead of a zero-width bar.
class MixBars extends StatelessWidget {
  const MixBars({super.key, required this.mix});

  final List<MixEntry> mix;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final MixEntry entry in mix)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        entry.label,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (entry.chosen) ...<Widget>[
                      const SizedBox(width: 6),
                      Text(
                        'You',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: _mint,
                        ),
                      ),
                    ],
                    if (entry.dominant &&
                        !entry.chosen &&
                        mix.length > 1) ...<Widget>[
                      const SizedBox(width: 6),
                      Text(
                        'Most played',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    Text(
                      mixPercentage(entry.p),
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
                        widthFactor: max(0.02, entry.p),
                        child: Container(
                          height: 8,
                          color: entry.chosen
                              ? _mint
                              : entry.dominant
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
    );
  }
}

/// The typed §6A.C facts, each with an icon. Warnings render once above the
/// verdict banner, never repeated here.
class _FactsList extends StatelessWidget {
  const _FactsList({required this.facts});

  final List<Fact> facts;

  static IconData _icon(FactKind kind) => switch (kind) {
    FactKind.outcome => Icons.person_outline,
    FactKind.reference => Icons.percent,
    FactKind.evLoss => Icons.trending_down,
    FactKind.nearTie => Icons.balance,
    FactKind.comparison => Icons.compare_arrows,
    FactKind.split => Icons.pie_chart_outline,
    FactKind.ticket => Icons.casino_outlined,
    FactKind.evidenceGap => Icons.help_outline,
    FactKind.dataWarning => Icons.warning_amber,
    FactKind.note => Icons.info_outline,
    FactKind.reconstruction => Icons.grid_view,
    FactKind.depthContrast => Icons.swap_vert,
  };

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final Fact fact in facts)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(_icon(fact.kind), size: 14, color: _muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    fact.text,
                    style: TextStyle(
                      fontSize: 12,
                      color: fact.kind == FactKind.outcome
                          ? Colors.white
                          : _muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The post-answer verdict banner (shared by the feedback card and the
/// review answer card): the [StudyFeedback.headline] names the correct
/// action in words next to the verdict icon (brief §4). The tag replaces
/// the retired chip vocabulary and opens a one-line help sheet on tap.
class VerdictBanner extends StatelessWidget {
  const VerdictBanner({
    super.key,
    required this.feedback,
    required this.grade,
    required this.rng,
  });

  final StudyFeedback feedback;
  final Grade grade;
  final bool rng;

  @override
  Widget build(BuildContext context) {
    // A valid strategy can still miss a particular RNG ticket. Reserve red
    // for a strategy error and explain the execution miss separately.
    final validMiss =
        rng &&
        feedback.tag == 'Ticket miss' &&
        (grade.supported == true || isNearTie(grade));
    final verdict = grade.contradiction ? null : grade.error;
    final (IconData icon, Color color) = switch (verdict) {
      true when validMiss => (Icons.casino_outlined, _amber),
      false => (Icons.check_circle, _good),
      true => (Icons.cancel, _bad),
      _ => (Icons.help_outline, _muted),
    };
    final (Color bg, Color border) = switch (verdict) {
      true when validMiss => (const Color(0x33FBBF24), const Color(0x66FBBF24)),
      false => (const Color(0x334ADE80), const Color(0x664ADE80)),
      true => (const Color(0x33F87171), const Color(0x66F87171)),
      _ => (Colors.white10, Colors.white12),
    };
    final String word = grade.contradiction
        ? 'Not graded'
        : feedback.headline ?? 'Not graded';
    final term = feedback.tag ?? (helpTerms.containsKey(word) ? word : null);
    final tag = feedback.tag;
    final body = Container(
      // The banner is identified as a whole by 'verdict-banner'.
      key: const ValueKey<String>('verdict-banner'),
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: DefaultTextStyle(
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                  child: Wrap(
                    children: [
                      if (word == 'Mix' && verdict == false)
                        const Text('Correct · '),
                      if (word == 'Mix' && validMiss)
                        const Text('Valid action · '),
                      Text(word),
                    ],
                  ),
                ),
              ),
              if (term != null)
                const Icon(Icons.info_outline, size: 18, color: Colors.white70),
            ],
          ),
          if (tag != null &&
              tag != 'Not in chart' &&
              tag != 'No data for this hand')
            Text(
              tag,
              key: const ValueKey<String>('verdict-fact'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          if (feedback.detail != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              feedback.detail!,
              style: const TextStyle(fontSize: 14, color: Colors.white),
            ),
          ],
        ],
      ),
    );
    if (term == null) return body;
    return InkWell(
      onTap: () => showHelpSheet(context, term: term),
      borderRadius: BorderRadius.circular(12),
      child: body,
    );
  }
}

/// Suited/offsuit counterpart toggle (spec §6A.B: offer the same ranks
/// separately for the other suitedness). Hidden for pairs and when the
/// counterpart is missing from the spot.
class _CounterpartToggle extends StatefulWidget {
  const _CounterpartToggle({
    required this.spot,
    required this.stackMbb,
    required this.hand,
  });

  final Spot spot;
  final int stackMbb;
  final String hand;

  @override
  State<_CounterpartToggle> createState() => _CounterpartToggleState();
}

class _CounterpartToggleState extends State<_CounterpartToggle> {
  bool _shown = false;

  String? get _counterpart {
    if (widget.hand.length != 3) return null;
    final String other = widget.hand[2] == 's'
        ? '${widget.hand.substring(0, 2)}o'
        : '${widget.hand.substring(0, 2)}s';
    return handNames.contains(other) ? other : null;
  }

  @override
  Widget build(BuildContext context) {
    final String? other = _counterpart;
    if (other == null) return const SizedBox.shrink();
    final Strategy? row = widget.spot.hands[other];
    final bool available = row != null && row.reachable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 6),
        OutlinedButton(
          key: const ValueKey<String>('counterpart'),
          onPressed: () => setState(() => _shown = !_shown),
          child: Text(_shown ? 'Hide $other' : 'Show $other'),
        ),
        if (_shown)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              available
                  ? 'Counterpart $other: '
                        '${splitText(widget.spot, row.p, widget.stackMbb)}.'
                  : 'Counterpart $other is not in the reference for this spot.',
              style: const TextStyle(fontSize: 12, color: _muted),
            ),
          ),
      ],
    );
  }
}

/// The chosen-action chip anchored next to Next during feedback.
class _OutcomeChip extends StatelessWidget {
  const _OutcomeChip(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Text(text, style: const TextStyle(fontSize: 13)),
    );
  }
}

/// The anchored outcome sentence for a submitted answer.
String outcomeText(Attempt answer, Spot? spot, int stackMbb) {
  if (answer.status == 'skipped') return 'Skipped';
  if (answer.status == 'timeout') return 'Timed out';
  if (answer.split != null) return 'Split estimate submitted';
  if (answer.choice != null && spot != null) {
    return 'You chose ${choiceLabel(spot, answer.choice!, stackMbb)}';
  }
  return 'Answer recorded';
}
