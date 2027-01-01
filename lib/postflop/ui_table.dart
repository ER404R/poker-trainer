/// The graphic table for the postflop drill: a two-player felt with the
/// opponent on top and the hero at the bottom, the board and hero cards,
/// stacks, pot, history and the hero position. Cards are drawn from two-char
/// codes ('Ks'); nothing here invents data — every label comes from the
/// [FlopPrompt].
library;

import 'package:flutter/material.dart';

import '../study/table_view.dart' show kOpponentAccent;
import 'data.dart' show FlopPrompt;

const Color _mint = Color(0xFF63E6BE);
const Color _amber = Color(0xFFF2B33D);
const Color _muted = Color(0xFF9AA7B4);

const Map<String, String> _suitGlyph = <String, String>{
  's': '\u2660',
  'h': '\u2665',
  'd': '\u2666',
  'c': '\u2663',
};

/// One playing card from a two-char code ('Ks'): rank and suit glyph, red
/// for hearts and diamonds.
class PostflopCard extends StatelessWidget {
  const PostflopCard(this.code, {this.size = 0, super.key});

  /// Two-char card code, e.g. 'Ks'.
  final String code;

  /// Zero picks the compact default (44×62); larger sizes for hero cards.
  final double size;

  @override
  Widget build(BuildContext context) {
    final suit = code.length > 1 ? code[1].toLowerCase() : '';
    final glyph = _suitGlyph[suit] ?? suit.toUpperCase();
    const suitNames = <String, String>{
      's': 'spades',
      'h': 'hearts',
      'd': 'diamonds',
      'c': 'clubs',
    };
    final red = suit == 'h' || suit == 'd';
    final ink = red ? const Color(0xFFB91C38) : const Color(0xFF101820);
    final w = size <= 0 ? 44.0 : size;
    final h = size <= 0 ? 62.0 : size * 1.41;
    return Semantics(
      label: '${code[0]} of ${suitNames[suit] ?? 'unknown'}',
      excludeSemantics: true,
      child: Container(
        width: w,
        height: h,
        decoration: BoxDecoration(
          color: const Color(0xFFF7FAFC),
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [
            BoxShadow(
              color: Colors.black26,
              blurRadius: 10,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: w - 10,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    code[0],
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                ),
                Text(glyph, style: TextStyle(fontSize: 26, color: ink)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A face-down card used when the hand is hidden (range mode).
class CardBack extends StatelessWidget {
  const CardBack({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 48,
    height: 68,
    decoration: BoxDecoration(
      color: const Color(0xFF22303C),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0xFF354653)),
    ),
    child: const Center(
      child: Text('?', style: TextStyle(fontSize: 22, color: _muted)),
    ),
  );
}

/// The two-player table: the situation chips, the board, one line of action
/// history per action, the felt with stacks and pot, and the hero hand (or
/// hidden cards in range mode). Everything scales with the text scaler so
/// the situation stays readable on a phone at large text sizes.
class PostflopTable extends StatelessWidget {
  const PostflopTable({
    super.key,
    required this.prompt,
    required this.hideHand,
  });

  final FlopPrompt prompt;
  final bool hideHand;

  @override
  Widget build(BuildContext context) {
    final spot = prompt.spot;
    final heroIsOop = prompt.player == 0;
    final heroSeat = heroIsOop ? spot.oop : spot.ip;
    final opponent = heroIsOop ? spot.ip : spot.oop;
    final scaler = MediaQuery.textScalerOf(context);
    // Same derivation as the preflop table: the felt grows with the largest
    // seat label instead of clipping it.
    final labelHeight = (scaler.scale(12) * 1.5).clamp(18.0, 27.0);
    final last = prompt.history.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (prompt.facingBet) ...<Widget>[
          Center(
            child: _chip(
              prompt.history.isEmpty
                  ? 'Facing bet'
                  : 'Facing ${prompt.history.last.seat} '
                        '${prompt.history.last.text}',
              _amber,
              const ValueKey<String>('facing-bet'),
              scaler,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Center(
          child: _chip(
            'You act · $heroSeat · ${heroIsOop ? 'OOP' : 'IP'}',
            _mint,
            const ValueKey<String>('hero-position'),
            scaler,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '${spot.opener} opened 3 BB · ${spot.caller} called',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: scaler.scale(12), color: _muted),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            for (final card in prompt.board) ...<Widget>[
              PostflopCard(card),
              const SizedBox(width: 8),
            ],
          ],
        ),
        const SizedBox(height: 6),
        // The situation is the point of the drill: one line per action, the
        // acting player in mint, the opponent in the warm accent, the action
        // that led here in full white bold.
        for (final (i, line) in prompt.history.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text.rich(
              TextSpan(
                children: <InlineSpan>[
                  TextSpan(
                    text: '${line.hero ? 'You' : line.seat} ',
                    style: TextStyle(
                      fontSize: scaler.scale(14),
                      fontWeight: FontWeight.w800,
                      color: line.hero ? _mint : kOpponentAccent,
                    ),
                  ),
                  TextSpan(
                    text: line.text,
                    style: TextStyle(
                      fontSize: scaler.scale(14),
                      fontWeight: i == last ? FontWeight.w800 : FontWeight.w600,
                      color: i == last ? Colors.white : Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 10),
        SizedBox(
          key: const ValueKey<String>('postflop-table'),
          height: (2 * labelHeight + 132).clamp(168.0, 216.0),
          width: double.infinity,
          child: Stack(
            children: <Widget>[
              CustomPaint(
                painter: _FeltPainter(),
                child: const SizedBox.expand(),
              ),
              Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: _seat(
                    opponent,
                    prompt.stacks[1 - prompt.player],
                    false,
                    scaler,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _seat(
                    'You',
                    prompt.stacks[prompt.player],
                    true,
                    scaler,
                  ),
                ),
              ),
              Center(
                child: Text(
                  'Pot ${_bb(prompt.pot)} BB',
                  style: TextStyle(
                    fontSize: scaler.scale(16),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        hideHand
            ? Column(
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: const <Widget>[
                      CardBack(),
                      SizedBox(width: 8),
                      CardBack(),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Range mode — cards hidden',
                    style: TextStyle(fontSize: scaler.scale(13), color: _muted),
                  ),
                ],
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  for (final card in prompt.hand) ...<Widget>[
                    PostflopCard(card, size: 52),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
      ],
    );
  }

  Widget _seat(String label, double stack, bool hero, TextScaler scaler) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: hero ? const Color(0xFF14332C) : const Color(0xFF2B2320),
            shape: BoxShape.circle,
            border: Border.all(color: hero ? _mint : kOpponentAccent, width: 2),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: scaler.scale(15),
              fontWeight: FontWeight.w900,
              color: hero ? _mint : kOpponentAccent,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${_bb(stack)} BB',
          style: TextStyle(
            fontSize: scaler.scale(13),
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ],
    );
  }

  Widget _chip(String text, Color color, Key key, TextScaler scaler) =>
      Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withAlpha(0x22),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withAlpha(0x66)),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: scaler.scale(13),
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
      );
}

String _bb(double value) {
  final rounded = value.roundToDouble();
  return value == rounded ? rounded.toStringAsFixed(0) : value.toString();
}

/// The oval felt: a dark green ellipse with a subtle radial lift and an
/// inner betting line. Purely decorative.
class _FeltPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.drawOval(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -.2),
          radius: 1,
          colors: <Color>[Color(0xFF1E6B45), Color(0xFF113F29)],
          stops: <double>[0, 1],
        ).createShader(rect),
    );
    canvas.drawOval(
      rect.deflate(8),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white24,
    );
  }

  @override
  bool shouldRepaint(_FeltPainter oldDelegate) => false;
}
