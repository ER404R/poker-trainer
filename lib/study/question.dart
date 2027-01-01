import 'package:flutter/material.dart';

import 'types.dart';

/// Show both the dealt cards and the hand notation used in Ranges.
class HeroCards extends StatelessWidget {
  const HeroCards({super.key, required this.prompt});

  final Prompt prompt;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _PlayingCard(prompt.first),
        const SizedBox(width: 10),
        _PlayingCard(prompt.second),
        const SizedBox(width: 12),
        Text(
          prompt.hand,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ],
    ),
  );
}

class _PlayingCard extends StatelessWidget {
  const _PlayingCard(this.card);

  final String card;

  @override
  Widget build(BuildContext context) {
    final red = card.contains('♥') || card.contains('♦');
    final ink = red ? const Color(0xFFB91C38) : const Color(0xFF101820);
    return Container(
      width: 64,
      height: 92,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF7FAFC),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 14,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 48,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  card[0],
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: ink,
                  ),
                ),
              ),
              Text(
                card.substring(1),
                style: TextStyle(fontSize: 36, color: ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
