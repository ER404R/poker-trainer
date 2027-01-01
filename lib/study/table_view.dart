/// The graphic table for the endless drill (primary mobile experience): an
/// oval felt with every seat of the pack positioned around it, the hero
/// highlighted, the dealer marked, action labels with sizes and fold
/// distinction — every label taken from [Spot.history] and the betting state,
/// nothing invented — and the pot and call at the centre.
library;

import 'dart:math' show cos, pi, sin;

import 'package:flutter/material.dart';

import '../packs/labels.dart' show bb;
import '../packs/pack.dart' show Pack, Spot;

const Color _mint = Color(0xFF63E6BE);

/// Same warm accent in the spot caption and on the seat that raised.
const Color kOpponentAccent = Color(0xFFFFCE80);
const Color _inkOnMint = Color(0xFF101820);
const double _chip = 44;

class EndlessTableView extends StatelessWidget {
  const EndlessTableView({super.key, required this.pack, required this.spot});

  final Pack pack;
  final Spot spot;

  /// The last action this seat took in [Spot.history], with its size. Null
  /// when the seat has not acted yet.
  String? _seatAction(String seat) {
    (String, String, int)? last;
    for (final entry in spot.history) {
      if (entry.$1 == seat) last = entry;
    }
    if (last == null) return null;
    final (_, action, target) = last;
    return switch (action) {
      'fold' => 'Folded',
      'check' => 'Checked',
      'call' => 'Called ${bb(target)}',
      'complete' => 'Completed ${bb(target)}',
      'raise'
          when spot.state.scenario == 'Facing 3-bet' && seat != spot.actor =>
        '3-bet ${bb(target)}',
      'raise' => 'Opened ${bb(target)}',
      'allIn' => 'all-in ${bb(target)}',
      _ => action,
    };
  }

  @override
  Widget build(BuildContext context) {
    final seats = pack.seats;
    final hero = seats.indexOf(spot.actor);
    final labelHeight = (MediaQuery.textScalerOf(context).scale(12) * 1.5)
        .clamp(18.0, 27.0);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final width = constraints.maxWidth;
        final height = (width * .72).clamp(228.0, 300.0);
        // Seats sit on the felt rim, hero at the bottom centre; the rest are
        // spread evenly around the oval in seat order.
        final rx = width / 2 - _chip / 2 - 8;
        final ry = height / 2 - _chip / 2 - labelHeight - 3;
        return SizedBox(
          key: const ValueKey<String>('endless-table'),
          width: double.infinity,
          height: height,
          child: Stack(
            children: <Widget>[
              CustomPaint(
                painter: _FeltPainter(),
                child: const SizedBox.expand(),
              ),
              Center(
                child: SizedBox(
                  width: width * .63,
                  child: FittedBox(fit: BoxFit.scaleDown, child: _potAndCall()),
                ),
              ),
              for (int i = 0; i < seats.length; i++)
                _seat(seats, i, hero, width, height, rx, ry, labelHeight),
            ],
          ),
        );
      },
    );
  }

  /// The pot in bold and the price to call as a mint chip, at the felt
  /// centre — the price of acting is never buried.
  Widget _potAndCall() {
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Text(
          'Pot ${bb(spot.state.potMbb)}',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        if (spot.state.callMbb > 0)
          Container(
            key: const ValueKey<String>('to-call'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0x2263E6BE),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0x6663E6BE)),
            ),
            child: Text(
              'To call ${bb(spot.state.callMbb)}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: _mint,
              ),
            ),
          ),
      ],
    );
  }

  Widget _seat(
    List<String> seats,
    int index,
    int hero,
    double width,
    double height,
    double rx,
    double ry,
    double labelHeight,
  ) {
    final seat = seats[index];
    final angle = pi / 2 + (index - hero) * 2 * pi / seats.length;
    final cx = width / 2 + rx * cos(angle);
    final cy = height / 2 + ry * sin(angle);
    final isHero = seat == spot.actor;
    final isRaiser =
        !isHero &&
        !spot.state.folded.contains(seat) &&
        spot.history.any(
          (a) => a.$1 == seat && (a.$2 == 'raise' || a.$2 == 'allIn'),
        );
    final accent = isHero
        ? _mint
        : isRaiser
        ? kOpponentAccent
        : null;
    final isDealer = seat == 'BTN';
    final folded = spot.state.folded.contains(seat);
    final action = _seatAction(seat);
    // The hero keeps its own prior action visible ('You · Opened 3 BB') so a
    // facing-open or facing-3bet spot shows the hero's opening raise too.
    final label = isHero
        ? (action == null ? 'You' : 'You · $action')
        : (action ?? '');
    final above = cy < height / 2;
    final semantic = <String>[
      seat,
      if (isHero) 'you',
      if (isDealer) 'dealer',
      ?action,
    ].join(', ');
    return Semantics(
      label: semantic,
      excludeSemantics: true,
      child: Stack(
        children: <Widget>[
          Positioned(
            left: cx - _chip / 2,
            top: cy - _chip / 2,
            child: Opacity(
              opacity: folded ? .8 : 1,
              child: Container(
                width: _chip,
                height: _chip,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent ?? const Color(0xFF14332C),
                  border: Border.all(
                    color: accent ?? Colors.white24,
                    width: accent != null ? 2 : 1,
                  ),
                ),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      seat,
                      style: TextStyle(
                        fontSize: accent == null ? 13 : 16,
                        fontWeight: accent == null
                            ? FontWeight.w600
                            : FontWeight.w900,
                        color: accent == null ? Colors.white : _inkOnMint,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (isDealer)
            Positioned(
              left: cx + _chip / 2 - 10,
              top: cy - _chip / 2,
              child: Container(
                width: 16,
                height: 16,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: _mint,
                ),
                child: Text(
                  'D',
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: _inkOnMint,
                  ),
                ),
              ),
            ),
          if (label.isNotEmpty)
            Positioned(
              left: cx - (isHero ? 75 : 42),
              width: isHero ? 150 : 84,
              height: labelHeight,
              top: above
                  ? cy - _chip / 2 - labelHeight - 2
                  : cy + _chip / 2 + 2,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF102921),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: accent == null ? 12 : 14,
                      fontWeight: folded ? FontWeight.w400 : FontWeight.w800,
                      color: accent ?? (folded ? Colors.white70 : Colors.white),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The oval felt: a dark green ellipse with a subtle radial lift and an inner
/// betting line. Purely decorative.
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
      rect.deflate(10),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white24,
    );
  }

  @override
  bool shouldRepaint(_FeltPainter oldDelegate) => false;
}
