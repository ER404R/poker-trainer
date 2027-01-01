/// The graphic table for the postflop drill: a two-player felt with the
/// opponent on top and the hero at the bottom, the board and hero cards,
/// stacks, pot, history and the hero position. Cards are drawn from two-char
/// codes ('Ks'); nothing here invents data — every label comes from the
/// [FlopPrompt].
library;

import 'package:flutter/material.dart';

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

/// The two-player table: felt, seats with stacks, pot, board, history and
/// the hero hand (or hidden cards in range mode).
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
    final opponent = heroIsOop ? spot.ip : spot.oop;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              '${spot.opener} opened 3 BB · ${spot.caller} called',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            _chip(
              'You: ${heroIsOop ? spot.oop : spot.ip} · ${heroIsOop ? 'OOP' : 'IP'}',
              _mint,
              const ValueKey<String>('hero-position'),
            ),
            if (prompt.facingBet)
              _chip(
                prompt.actions.length == 2 ? 'Facing raise' : 'Facing bet',
                _amber,
                const ValueKey<String>('facing-bet'),
              ),
          ],
        ),
        const SizedBox(height: 10),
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
        Text(
          prompt.history.join(' · '),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, color: _muted),
        ),
        const SizedBox(height: 10),
        SizedBox(
          key: const ValueKey<String>('postflop-table'),
          height: 168,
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
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _seat('You', prompt.stacks[prompt.player], true),
                ),
              ),
              Center(
                child: Text(
                  'Pot ${_bb(prompt.pot)} BB',
                  style: const TextStyle(
                    fontSize: 15,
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
                  const Text(
                    'Range mode — cards hidden',
                    style: TextStyle(fontSize: 13, color: _muted),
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

  Widget _seat(String label, double stack, bool hero) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: hero ? const Color(0xFF14332C) : const Color(0xFF2B2320),
            shape: BoxShape.circle,
            border: Border.all(color: hero ? _mint : _amber, width: 2),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w900,
              color: hero ? _mint : _amber,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${_bb(stack)} BB',
          style: const TextStyle(fontSize: 12, color: Colors.white70),
        ),
      ],
    );
  }

  Widget _chip(String text, Color color, Key key) => Container(
    key: key,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withAlpha(0x22),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: color.withAlpha(0x66)),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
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
