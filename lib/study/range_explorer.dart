/// Focused range navigation around one hero hand.
///
/// The drill passes a [hand] and gets a compact comparison chart. The Ranges
/// library passes no hand and keeps the normal grid/list matrix, while both
/// modes can move between the comparable hero positions in this pack.
library;

import 'package:flutter/material.dart';

import '../packs/labels.dart';
import '../packs/pack.dart';
import 'matrix.dart';

/// A pushed route for comparing one hand across hero positions.
class RangeExplorer extends StatefulWidget {
  const RangeExplorer({
    super.key,
    required this.pack,
    required this.spot,
    this.hand,
  });

  final Pack pack;
  final Spot spot;

  /// The drill's original hand. It stays highlighted on every comparison and
  /// is named in the header even when this spot does not open it.
  final String? hand;

  @override
  State<RangeExplorer> createState() => _RangeExplorerState();
}

class _RangeExplorerState extends State<RangeExplorer> {
  late List<Spot> _comparisons;
  late int _index;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(RangeExplorer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spot != widget.spot || oldWidget.pack != widget.pack) {
      _reset();
    }
  }

  void _reset() {
    final key = _comparisonKey(widget.spot);
    final byActor = {widget.spot.actor: widget.spot};
    if (key != null) {
      for (final spot in widget.pack.nodes) {
        if (_comparisonKey(spot) == key) {
          byActor.putIfAbsent(spot.actor, () => spot);
        }
      }
    }
    _comparisons = [for (final seat in widget.pack.seats) ?byActor[seat]];
    _index = _comparisons.indexOf(widget.spot);
  }

  /// Vary only the hero seat. Keep the opponent and every bet size, including
  /// the hero's own opening size when comparing responses to a 3-bet.
  String? _comparisonKey(Spot spot) {
    if (spot.state.scenario == 'RFI') {
      final size = _raiseTarget(spot);
      return size == null ? null : 'RFI|$size';
    }
    final line = [
      for (final (seat, action, amount) in spot.history)
        if (action != 'fold')
          '${seat == spot.actor ? "hero" : seat}:$action:$amount',
    ];
    return '${spot.state.scenario}|${line.join(">")}';
  }

  static int? _raiseTarget(Spot spot) {
    for (final (String id, int? target) in spot.actions) {
      if (id == 'raise') return target;
    }
    return null;
  }

  void _move(int delta) {
    final int count = _comparisons.length;
    if (count < 2) return;
    setState(() => _index = (_index + delta) % count);
  }

  String _title(Spot spot) {
    if (widget.hand != null && spot.state.scenario == 'RFI') {
      final size = _raiseTarget(spot);
      if (size != null) return '${spot.actor} · Open ${bb(size)}';
    }
    return preflopSpotLabel(spot);
  }

  Widget _navigationTitle(Spot spot) {
    final bool canMove = _comparisons.length > 1;
    Widget arrow({
      required IconData icon,
      required String label,
      required ValueKey<String> key,
      required int delta,
    }) {
      return IconButton(
        key: key,
        tooltip: label,
        onPressed: () => _move(delta),
        icon: Icon(icon),
      );
    }

    return Row(
      children: [
        if (canMove)
          arrow(
            icon: Icons.chevron_left,
            label: 'Previous position',
            key: const ValueKey<String>('previous-position'),
            delta: -1,
          ),
        Expanded(
          // Scale rather than ellipsize: the full actor/opponent/sizing title
          // stays readable when the OS text scale grows (QA finding).
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              _title(spot),
              key: const ValueKey<String>('current-position'),
              textAlign: TextAlign.center,
              maxLines: 2,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
        if (canMove)
          arrow(
            icon: Icons.chevron_right,
            label: 'Next position',
            key: const ValueKey<String>('next-position'),
            delta: 1,
          ),
      ],
    );
  }

  Widget _heroSummary(Spot spot) {
    final String hand = widget.hand!;
    final Strategy? row = spot.hands[hand];
    final bool available = row != null && row.reachable;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .24,
      ),
      child: SingleChildScrollView(
        key: ValueKey(spot.id),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              hand,
              key: const ValueKey<String>('hero-hand'),
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            if (!available)
              Text(
                row != null && spot.state.scenario == 'Facing 3-bet'
                    ? '${spot.actor} does not open $hand.'
                    : 'No strategy available for $hand in this spot.',
                key: const ValueKey<String>('hero-summary'),
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              )
            else
              Wrap(
                key: const ValueKey<String>('hero-summary'),
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 2,
                children: [
                  for (int index = 0; index < spot.actions.length; index++)
                    if (row.p[index] > 0)
                      Text(
                        '${choiceLabel(spot, index, widget.pack.stackMbb)} '
                        '${percentage(row.p[index])}',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Spot spot = _comparisons[_index];
    final bool compact = widget.hand != null;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          key: const ValueKey<String>('range-close'),
          tooltip: 'Close',
          onPressed: () {
            Navigator.of(context).maybePop();
          },
          icon: const Icon(Icons.close),
        ),
        title: _navigationTitle(spot),
        titleSpacing: 0,
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (compact) _heroSummary(spot),
            Expanded(
              child: StudyMatrix(
                key: ValueKey<String>('matrix_${spot.id}'),
                pack: widget.pack,
                spot: spot,
                hand: widget.hand,
                compact: compact,
                showAppBar: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
