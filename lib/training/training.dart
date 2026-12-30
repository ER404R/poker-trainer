import 'dart:math' show max, min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../demo/model.dart';

// Demo palette, mirroring lib/ranges/ranges.dart (spec §4: dark, high
// contrast, mint raise / slate fold / amber demo labels).
const Color _mint = Color(0xFF63E6BE);
const Color _slate = Color(0xFF52647A);
const Color _cardBg = Color(0xFF192630);
const Color _amber = Color(0xFFF2B33D);
const Color _suitRed = Color(0xFFB91C38);
const Color _good = Color(0xFF4ADE80);
const Color _bad = Color(0xFFF87171);
const Color _muted = Color(0xFF9AA7B4);
const Color _inkOnMint = Color(0xFF101820);

const double _maxBodyWidth = 900;

final BoxDecoration _cardDeco = BoxDecoration(
  color: _cardBg,
  borderRadius: BorderRadius.circular(14),
  border: Border.all(color: Colors.white10),
);

String _pct(double fraction) => '${(fraction * 100).round()}%';

String _two(int n) => n.toString().padLeft(2, '0');

String _fmtDate(DateTime t) =>
    '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}';

/// Spec §6A nearest hand, hidden when no eligible class exists (the model
/// throws StateError in that case) or when it is the hand itself.
Hand? _contrastOf(Hand hand) {
  try {
    final other = nearest(hand);
    return other.name == hand.name ? null : other;
  } on StateError {
    return null;
  }
}

/// Review EV line: same rule as [_evLine] — near tie only when the actual EV
/// gap is within the provisional tolerance.
String _reviewEvText(Hand hand, double? loss) {
  if (loss == null) return 'EV unavailable';
  final gap = (hand.foldEv! - hand.raiseEv!).abs();
  if (gap <= kEvToleranceBb) {
    return 'EV near tie (gap ${gap.toStringAsFixed(2)} BB)';
  }
  return 'EV loss ${loss.toStringAsFixed(2)} BB';
}

int _correctCount(Session s) {
  var n = 0;
  final graded = min(s.answers.length, s.prompts.length);
  for (var i = 0; i < graded; i++) {
    if (!s.prompts[i].hand.error(s.answers[i])) n++;
  }
  return n;
}

/// EV line per spec §6: missing EV is null, never zero. A near tie is claimed
/// only when the actual EV gap between the two actions is within the visible
/// provisional tolerance; a clear best action is reported by its loss alone.
Widget _evLine(Hand hand, bool answer) {
  final foldEv = hand.foldEv;
  final raiseEv = hand.raiseEv;
  if (foldEv == null || raiseEv == null) {
    return const Text(
      'EV unavailable for this spot.',
      style: TextStyle(fontSize: 12, color: _muted),
    );
  }
  final gap = (foldEv - raiseEv).abs();
  final tol = kEvToleranceBb.toStringAsFixed(2);
  if (gap <= kEvToleranceBb) {
    return Text(
      'EV loss ${hand.loss(answer)!.toStringAsFixed(2)} BB · Near tie '
      '(provisional tolerance $tol BB).',
      style: const TextStyle(fontSize: 12, color: _muted),
    );
  }
  final loss = hand.loss(answer) ?? gap;
  return Text(
    'EV loss ${loss.toStringAsFixed(2)} BB.',
    style: const TextStyle(fontSize: 12, color: _muted),
  );
}

/// Milestone 1 drill: single decisions at the exact spec §7 demo spot
/// (6-max, 100 BB, no rake, CO opens to 3 BB after UTG and HJ fold).
/// Embedded body without AppBar: the parent Scaffold owns chrome, navigation,
/// the busy guard and switching to Review after the 10th Next.
class Drill extends StatelessWidget {
  const Drill({
    super.key,
    required this.session,
    required this.onAnswer,
    required this.onNext,
    required this.inspect,
    required this.busy,
  });

  final Session session;
  final ValueChanged<bool> onAnswer;
  final VoidCallback onNext;
  final ValueChanged<Hand> inspect;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final hasCurrent =
        !s.finished && s.index >= 0 && s.index < s.prompts.length;
    final deal = hasCurrent ? s.prompts[s.index] : null;
    final answered = hasCurrent && s.feedback;
    final canAnswer = hasCurrent && !answered && !busy;

    return Focus(
      autofocus: true,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is! KeyDownEvent || busy) return KeyEventResult.ignored;
        if (answered && event.logicalKey == LogicalKeyboardKey.digit3) {
          onNext();
          return KeyEventResult.handled;
        }
        if (!canAnswer) return KeyEventResult.ignored;
        switch (event.logicalKey) {
          case LogicalKeyboardKey.digit1:
          case LogicalKeyboardKey.numpad1:
            onAnswer(false);
            return KeyEventResult.handled;
          case LogicalKeyboardKey.digit2:
          case LogicalKeyboardKey.numpad2:
            onAnswer(true);
            return KeyEventResult.handled;
          default:
            return KeyEventResult.ignored;
        }
      },
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxBodyWidth),
            child: Column(
              children: <Widget>[
                _heading(context, s),
                Expanded(
                  child: SingleChildScrollView(
                    // Recreate on question/feedback changes so the scroll
                    // position resets and feedback is visible immediately.
                    key: ValueKey<String>(
                      'drill-scroll-${s.index}-${answered ? 'feedback' : 'question'}',
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (answered && deal != null) ...<Widget>[
                          // Hero and feedback on top once answered, so the
                          // result is visible without scrolling.
                          _heroCards(deal),
                          const SizedBox(height: 12),
                          _feedbackCard(deal, s.answers[s.index]),
                          const SizedBox(height: 12),
                          const _SpotTable(),
                          const SizedBox(height: 12),
                          const _PotAndHistory(),
                        ] else ...<Widget>[
                          const _SpotTable(),
                          const SizedBox(height: 12),
                          const _PotAndHistory(),
                          if (deal != null) ...<Widget>[
                            SizedBox(
                              height: MediaQuery.sizeOf(context).height * 0.08,
                            ),
                            _heroCards(deal),
                          ],
                        ],
                        if (s.finished) ...<Widget>[
                          const SizedBox(height: 12),
                          _summaryCard(s),
                        ],
                      ],
                    ),
                  ),
                ),
                _actionBar(s, deal, answered, canAnswer),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(BuildContext context, Session s) {
    final total = s.prompts.isEmpty ? 10 : s.prompts.length;
    final decided = min(s.answers.length, total);
    final question = min(s.index + 1, total);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                'Drill',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 8),
              const _DemoChip(),
              const Spacer(),
              Flexible(
                child: Text(
                  s.finished ? 'Complete' : 'Decision $question / $total',
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 13, color: _muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '$kDemoSeats-max · ${kDemoStackBb.toInt()} BB · CO · Open size '
            '${kDemoOpenToBb.toInt()} BB · no rake',
            style: const TextStyle(fontSize: 12, color: _muted),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: total == 0 ? 0 : decided / total,
            minHeight: 4,
            backgroundColor: Colors.white10,
            valueColor: const AlwaysStoppedAnimation<Color>(_mint),
          ),
        ],
      ),
    );
  }

  Widget _heroCards(Deal deal) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        const Text('Hero · CO', style: TextStyle(fontSize: 13, color: _muted)),
        _cardChip(deal.first),
        _cardChip(deal.second),
        Text(
          deal.hand.name,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }

  Widget _cardChip(String card) {
    final red = card.contains('♥') || card.contains('♦');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F7F9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
      ),
      child: Text(
        card,
        style: TextStyle(
          fontSize: 34,
          fontWeight: FontWeight.w700,
          color: red ? _suitRed : _inkOnMint,
        ),
      ),
    );
  }

  Widget _feedbackCard(Deal deal, bool answer) {
    final hand = deal.hand;
    final contrast = _contrastOf(hand);
    final supported = hand.supported(answer);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDeco,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Flexible(
                child: Text(
                  answer ? 'You raised' : 'You folded',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: answer ? _mint : Colors.white,
                  ),
                ),
              ),
              const Spacer(),
              _VerdictChip(supported: supported),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Profile raises ${_pct(hand.raise)} · folds ${_pct(hand.fold)}.',
            style: const TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 4),
          _evLine(hand, answer),
          if (contrast != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              'Nearest contrast: ${contrast.name} raises '
              '${_pct(contrast.raise)}.',
              style: const TextStyle(fontSize: 12, color: _muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _summaryCard(Session s) {
    final total = s.prompts.length;
    final graded = min(s.answers.length, total);
    final correct = _correctCount(s);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDeco,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Session complete',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            '$correct / $graded correct',
            style: const TextStyle(fontSize: 20, color: _mint),
          ),
          const SizedBox(height: 4),
          const Text(
            'Demo results never enter personal statistics.',
            style: TextStyle(fontSize: 12, color: _muted),
          ),
        ],
      ),
    );
  }

  Widget _actionBar(Session s, Deal? deal, bool answered, bool canAnswer) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final wide = constraints.maxWidth > 640;
        final awaiting =
            !s.finished &&
            s.index >= 0 &&
            s.index < s.prompts.length &&
            !answered;
        return Container(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Colors.white12)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (awaiting)
                Row(
                  children: <Widget>[
                    Expanded(child: _answerButton(false, canAnswer)),
                    const SizedBox(width: 12),
                    Expanded(child: _answerButton(true, canAnswer)),
                  ],
                )
              else
                Row(
                  children: <Widget>[
                    if (answered && deal != null) ...<Widget>[
                      SizedBox(
                        width: 148,
                        child: OutlinedButton.icon(
                          key: const ValueKey<String>('matrix'),
                          onPressed: () => inspect(deal.hand),
                          icon: const Icon(Icons.grid_view, size: 18),
                          label: const Text('Matrix'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(child: _nextButton(s, busy)),
                  ],
                ),
              if (wide) ...<Widget>[
                const SizedBox(height: 6),
                const Text(
                  'Keys: 1 = fold · 2 = raise · 3 = advance',
                  style: TextStyle(fontSize: 11, color: _muted),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _answerButton(bool raised, bool enabled) {
    return ElevatedButton(
      key: ValueKey<String>(raised ? 'raise' : 'fold'),
      onPressed: enabled ? () => onAnswer(raised) : null,
      style: ElevatedButton.styleFrom(
        minimumSize: const Size(double.infinity, 48),
        backgroundColor: raised ? _mint : _slate,
        foregroundColor: raised ? _inkOnMint : Colors.white,
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(raised ? 'Raise to ${kDemoOpenToBb.toInt()} BB' : 'Fold'),
      ),
    );
  }

  Widget _nextButton(Session s, bool busy) {
    return FilledButton(
      key: const ValueKey<String>('next'),
      onPressed: busy ? null : onNext,
      style: FilledButton.styleFrom(
        minimumSize: const Size(double.infinity, 48),
        backgroundColor: _mint,
        foregroundColor: _inkOnMint,
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(s.index + 1 >= s.prompts.length ? 'Finish' : 'Next'),
      ),
    );
  }
}

/// Compact pot and action-history strip for the spec §7 demo node:
/// blinds 0.5/1, pot 1.5 BB, UTG and HJ folded, hero to act in CO.
class _PotAndHistory extends StatelessWidget {
  const _PotAndHistory();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Text(
              'Pot 1.5 BB',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Raise to ${kDemoOpenToBb.toStringAsFixed(1)} BB · '
                'blinds 0.5/1',
                style: const TextStyle(fontSize: 12, color: _muted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: const <Widget>[
            _ActionTag('UTG fold'),
            _ActionTag('HJ fold'),
            _ActionTag('CO — you', highlight: true),
          ],
        ),
      ],
    );
  }
}

/// Compact 6-max spot table: seats, dealer, stacks, contributions, folded
/// seats (spec §4 and §7 node "co-rfi").
class _SpotTable extends StatelessWidget {
  const _SpotTable();

  static const List<String> _seats = <String>[
    'UTG',
    'HJ',
    'CO',
    'BTN',
    'SB',
    'BB',
  ];
  static const List<String> _contrib = <String>['0', '0', '0', '0', '0.5', '1'];
  static const List<String> _status = <String>[
    'Fold',
    'Fold',
    'You',
    'Dealer',
    '—',
    '—',
  ];

  @override
  Widget build(BuildContext context) {
    final stack = kDemoStackBb.toInt();
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // Flex columns need a bounded width; fill the available width and,
        // with large text scale, keep a readable minimum and scroll.
        final scale = max(1.0, MediaQuery.textScalerOf(context).scale(11) / 11);
        final minWidth = 300.0 * scale;
        final width = constraints.maxWidth.isFinite
            ? max(constraints.maxWidth - 18, minWidth)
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
                  for (int i = 1; i <= _seats.length; i++)
                    i: const FlexColumnWidth(1),
                },
                children: <TableRow>[
                  TableRow(
                    children: <Widget>[
                      _cell(context, '', label: true),
                      _cell(context, _seats[0]),
                      _cell(context, _seats[1]),
                      _cell(context, _seats[2], color: _mint, bold: true),
                      _cell(context, _seats[3]),
                      _cell(context, _seats[4]),
                      _cell(context, _seats[5]),
                    ],
                  ),
                  TableRow(
                    children: <Widget>[
                      _cell(context, 'Stack BB', label: true),
                      for (int i = 0; i < _seats.length - 2; i++)
                        _cell(context, '$stack'),
                      _cell(context, '${stack - 0.5}'),
                      _cell(context, '${stack - 1}'),
                    ],
                  ),
                  TableRow(
                    children: <Widget>[
                      _cell(context, 'Contrib BB', label: true),
                      for (final String v in _contrib) _cell(context, v),
                    ],
                  ),
                  TableRow(
                    children: <Widget>[
                      _cell(context, 'State', label: true),
                      _cell(
                        context,
                        _status[0],
                        color: Colors.white70,
                        bold: true,
                      ),
                      _cell(
                        context,
                        _status[1],
                        color: Colors.white70,
                        bold: true,
                      ),
                      _cell(context, _status[2], color: _mint, bold: true),
                      _cell(context, _status[3], color: Colors.white70),
                      _cell(context, _status[4], color: _muted),
                      _cell(context, _status[5], color: _muted),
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

class _ActionTag extends StatelessWidget {
  const _ActionTag(this.label, {this.highlight = false});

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

class _VerdictChip extends StatelessWidget {
  const _VerdictChip({required this.supported});

  final bool supported;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: supported ? const Color(0x2E4ADE80) : const Color(0x2EF87171),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        supported ? 'In range' : 'Not in range',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: supported ? _good : _bad,
        ),
      ),
    );
  }
}

/// Milestone 1 saved review: demo sessions newest first, each expandable to a
/// per-hand review with the nearest-hand comparison (spec §6A). Supports demo
/// sessions that are only partially answered. Embedded body without AppBar.
class Review extends StatelessWidget {
  const Review({super.key, required this.sessions, required this.inspect});

  final List<Session> sessions;
  final ValueChanged<Hand> inspect;

  @override
  Widget build(BuildContext context) {
    final ordered = <Session>[...sessions]
      ..sort((Session a, Session b) {
        final byStart = b.started.compareTo(a.started);
        return byStart != 0 ? byStart : b.id.compareTo(a.id);
      });
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxBodyWidth),
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          'Review',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(width: 8),
                        const _DemoChip(),
                      ],
                    ),
                    const Text(
                      'Saved demo sessions · newest first',
                      style: TextStyle(fontSize: 12, color: _muted),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ordered.isEmpty
                    ? const _EmptyReview()
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: ordered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (_, int i) =>
                            _SessionCard(session: ordered[i], inspect: inspect),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyReview extends StatelessWidget {
  const _EmptyReview();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'No saved sessions yet.\nFinish a demo drill to review it here.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: _muted),
        ),
      ),
    );
  }
}

class _SessionCard extends StatefulWidget {
  const _SessionCard({required this.session, required this.inspect});

  final Session session;
  final ValueChanged<Hand> inspect;

  @override
  State<_SessionCard> createState() => _SessionCardState();
}

class _SessionCardState extends State<_SessionCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final total = s.prompts.length;
    final graded = min(s.answers.length, total);
    final correct = _correctCount(s);
    return Container(
      decoration: _cardDeco,
      child: Column(
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              flex: 5,
                              child: Text(
                                'Session #${s.id}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const _DemoChip(),
                            const Spacer(),
                            Icon(
                              _expanded ? Icons.expand_less : Icons.expand_more,
                              size: 20,
                              color: _muted,
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_fmtDate(s.started.toLocal())} · '
                          '$graded/$total answered'
                          '${s.finished ? ' · finished' : ' · in progress'}',
                          style: const TextStyle(fontSize: 12, color: _muted),
                        ),
                        if (graded > 0) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            '$correct / $graded correct',
                            style: TextStyle(
                              fontSize: 12,
                              color: correct == graded ? _good : _muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...<Widget>[
            const Divider(height: 1, color: Colors.white12),
            for (int i = 0; i < graded; i++) _handRow(s, i),
            if (!s.finished && graded < total)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Text(
                  '${total - graded} questions remaining',
                  style: const TextStyle(fontSize: 12, color: _muted),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _handRow(Session s, int i) {
    final deal = s.prompts[i];
    final answer = s.answers[i];
    final hand = deal.hand;
    final ok = !hand.error(answer);
    final loss = hand.loss(answer);
    final contrast = _contrastOf(hand);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 26,
            child: Text(
              '#${i + 1}',
              style: const TextStyle(fontSize: 11, color: _muted),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      hand.name,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFFF4F7F9),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      child: Text(
                        '${deal.first} ${deal.second}',
                        style: const TextStyle(fontSize: 13, color: _inkOnMint),
                      ),
                    ),
                    _okChip(ok),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  'You ${answer ? 'raised' : 'folded'} · profile raises '
                  '${_pct(hand.raise)}',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  _reviewEvText(hand, loss),
                  style: const TextStyle(fontSize: 11, color: _muted),
                ),
                if (contrast != null)
                  Text(
                    'Compare ${contrast.name}: raises ${_pct(contrast.raise)}',
                    style: const TextStyle(fontSize: 11, color: _mint),
                  ),
              ],
            ),
          ),
          IconButton(
            key: ValueKey<String>('review_matrix_${s.id}_$i'),
            onPressed: () => widget.inspect(hand),
            icon: const Icon(Icons.grid_view, size: 18),
            tooltip: 'Inspect ${hand.name} in the matrix',
          ),
        ],
      ),
    );
  }

  Widget _okChip(bool ok) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: ok ? const Color(0x2E4ADE80) : const Color(0x2EF87171),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        ok ? 'Correct' : 'Missed',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: ok ? _good : _bad,
        ),
      ),
    );
  }
}
