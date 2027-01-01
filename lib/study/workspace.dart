/// The single Preflop setup: one endless drill. Focus and position controls,
/// one 'Start a drill' button and a collapsed Advanced panel holding the two
/// optional filters (exact spot, timer). Nothing is persisted — every launch
/// starts fresh from the visible selections; only the streak survives
/// (study/streak.dart). Launch pushes [EndlessDrill] over this page, so the
/// selections stay intact on the way back.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../packs/labels.dart';
import '../packs/pack.dart';
import 'endless.dart';
import 'streak.dart';

/// Focus presets for the Preflop setup. Each preset pins one scenario filter;
/// only scenarios with reachable spots in the pack are offered.
const List<(String?, String)> _focusPresets = [
  (null, 'Train all'),
  ('RFI', 'Opening ranges'),
  ('Facing open', '3-bet vs open'),
  ('Facing 3-bet', 'Facing a 3-bet'),
];

const List<int> _seconds = [0, 5, 10, 20, 30, 60];

class Workspace extends ConsumerStatefulWidget {
  const Workspace({super.key, required this.pack});

  /// The one chart the app trains on.
  final Pack pack;

  @override
  ConsumerState<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends ConsumerState<Workspace> {
  String? actor, scenario, node;
  int seconds = 0;

  List<Spot> get _reachable => widget.pack.nodes
      .where((s) => s.hands.values.any((h) => h.reachable))
      .toList();

  Spot? get _selectedSpot {
    for (final s in widget.pack.nodes) {
      if (s.id == node) return s;
    }
    return null;
  }

  bool _focusAvailable(String? focus) =>
      focus == null || _reachable.any((s) => s.state.scenario == focus);

  bool _actorUsable(String? actor, String? scenario) =>
      actor == null ||
      _reachable.any(
        (s) =>
            s.actor == actor &&
            (scenario == null || s.state.scenario == scenario),
      );

  /// A focus change clears the spot and any position stale for the new
  /// scenario; Train all resets position, scenario and spot.
  void _applyFocus(String? focus) {
    setState(() {
      scenario = focus;
      node = null;
      if (focus == null || !_actorUsable(actor, focus)) actor = null;
    });
  }

  void _launch() {
    EndlessDrill.push(
      context,
      pack: widget.pack,
      actor: _selectedSpot?.actor ?? actor,
      scenario: _selectedSpot?.state.scenario ?? scenario,
      node: node,
      seconds: seconds,
    );
  }

  /// Succinct natural info for the current filter: how many spots it selects
  /// and the actions actually offered there. Raise wording follows the
  /// scenario (3-bet vs 4-bet).
  String _focusCopy(String? scenario, List<Spot> spots) {
    if (spots.isEmpty) return 'No spots match these filters.';
    final raiseTerm = switch (scenario) {
      'Facing open' => '3-bet',
      'Facing 3-bet' => '4-bet',
      _ => 'raise',
    };
    final terms = <String>[];
    for (final s in spots) {
      for (final (id, _) in s.actions) {
        final term = switch (id) {
          'fold' => 'fold',
          'call' || 'complete' => 'call',
          'raise' => raiseTerm,
          'allIn' => 'all-in',
          _ => id,
        };
        if (!terms.contains(term)) terms.add(term);
      }
    }
    final choices = switch (terms.length) {
      1 => terms[0],
      2 => '${terms[0]} or ${terms[1]}',
      _ => '${terms.sublist(0, terms.length - 1).join(', ')} or ${terms.last}',
    };
    return '${spots.length} ${spots.length == 1 ? 'spot' : 'spots'} · '
        '${choices[0].toUpperCase()}${choices.substring(1)}.';
  }

  Widget select<T>(
    String label,
    T value,
    Map<T, String> options,
    ValueChanged<T> change,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: ValueKey(label),
          isExpanded: true,
          itemHeight: null,
          value: value,
          items: [
            for (final option in options.entries)
              DropdownMenuItem(
                value: option.key,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: kMinInteractiveDimension,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(option.value),
                  ),
                ),
              ),
          ],
          onChanged: (next) {
            if (next != null) setState(() => change(next));
          },
        ),
      ),
    ),
  );

  Widget _label(ThemeData theme, String text) => Text(
    text,
    style: theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    ),
  );

  /// A labeled panel group: 'Focus' and 'Your position' carry their own
  /// headings instead of floating as unlabeled chip soup.
  Widget _group(ThemeData theme, String label, List<Widget> children) =>
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _label(theme, label),
            const SizedBox(height: 6),
            ...children,
          ],
        ),
      );

  /// One setup choice button: at least 48dp tall with responsive height,
  /// centred text that wraps instead of truncating at large text scales and
  /// a selected mint fill. Deliberately not a [ChoiceChip]: its avatar scaled
  /// with the text and stretched the label on narrow screens; this keeps
  /// seats in compact grid cells instead.
  Widget _choice(
    ThemeData theme,
    String key,
    String label,
    bool selected,
    VoidCallback onTap, {
    required double width,
  }) => Semantics(
    button: true,
    selected: selected,
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        key: ValueKey<String>(key),
        width: width,
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.secondaryContainer
              : theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.outlineVariant,
          ),
        ),
        // No leading check: the selected fill, mint border and bold mint
        // text carry the state without eating into the label width, so a
        // seat like 'BTN' never truncates. The label wraps to as many
        // lines as it needs and the button grows with it.
        child: Align(
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 3,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: selected
                  ? theme.colorScheme.onSecondaryContainer
                  : theme.colorScheme.onSurface,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    ),
  );

  /// Compact current/best streak pill next to the headline. The only saved
  /// state in the app; demo packs carry no personal statistics.
  Widget _streakPill(Streak streak) => Semantics(
    label: 'Current streak ${streak.current}. Best ${streak.best}.',
    excludeSemantics: true,
    child: Container(
      key: const ValueKey<String>('streaks'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0x33F2B33D),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0x66F2B33D)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.local_fire_department,
            size: 16,
            color: Colors.amber,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Streak ${streak.current} · Best ${streak.best}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.amber,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spots = _reachable;
    // Show the exact spot's seat and situation without narrowing the picker.
    // Clearing it restores the broader filters the user came from.
    final selected = _selectedSpot;
    final activeActor = selected?.actor ?? actor;
    final activeScenario = selected?.state.scenario ?? scenario;
    final filtered = spots.where(
      (s) =>
          (actor == null || s.actor == actor) &&
          (scenario == null || s.state.scenario == scenario),
    );
    final matching = filtered
        .where((s) => node == null || s.id == node)
        .toList();
    // Distinct positions offered by the current scenario, in table order;
    // every seat wraps into view — nothing hides behind a scroll.
    const seatOrder = ['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB'];
    final positionActors = <String>{
      for (final s in spots)
        if (scenario == null || s.state.scenario == scenario) s.actor,
    }.toList();
    final seats = [
      for (final seat in seatOrder)
        if (positionActors.contains(seat)) seat,
      for (final seat in positionActors)
        if (!seatOrder.contains(seat)) seat,
    ];
    // Surface only the filters that deviate from the defaults. The selected
    // spot already names its hero position, so a spot selection replaces the
    // position in the summary instead of repeating it.
    final summary = <String>[
      if (scenario != null)
        for (final (focus, label) in _focusPresets)
          if (focus == scenario) label,
      if (actor != null && node == null) actor!,
      if (_selectedSpot != null) preflopSpotLabel(_selectedSpot!),
      if (seconds > 0) 'Timer ${seconds}s',
    ];
    final streak = ref.watch(streakProvider(widget.pack.key));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Headline with the streak pill right-aligned on the same row.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text('Preflop', style: theme.textTheme.headlineMedium),
            if (!widget.pack.demo && streak.hasValue)
              _streakPill(streak.requireValue),
          ],
        ),
        if (widget.pack.demo)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Synthetic demo · not for study or personal statistics',
              style: TextStyle(color: Colors.amber),
            ),
          ),
        const SizedBox(height: 8),
        _group(theme, 'Focus', [
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final cell = (constraints.maxWidth - 8) / 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  // Balanced two-column grid of the four focus presets.
                  for (final (focus, label) in _focusPresets)
                    if (_focusAvailable(focus))
                      _choice(
                        theme,
                        'focus_$label',
                        label,
                        activeScenario == focus,
                        () => _applyFocus(focus),
                        width: cell,
                      ),
                ],
              );
            },
          ),
        ]),
        const SizedBox(height: 8),
        _group(theme, 'Your position', [
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              // Four flexible columns: seats fill rows of four and 'All'
              // takes whatever row space is left (two columns' width with
              // six seats) instead of a fixed cell of its own.
              final col = (constraints.maxWidth - 24) / 4;
              final free = (4 - seats.length % 4) % 4;
              final allCols = free == 0 ? 4 : free;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final seat in seats)
                    _choice(
                      theme,
                      'position_$seat',
                      seat,
                      activeActor == seat,
                      () => setState(() {
                        actor = seat;
                        node = null;
                      }),
                      width: col,
                    ),
                  _choice(
                    theme,
                    'position_all',
                    'All',
                    activeActor == null,
                    () => setState(() {
                      actor = null;
                      node = null;
                    }),
                    width: allCols * col + (allCols - 1) * 8,
                  ),
                ],
              );
            },
          ),
        ]),
        if (summary.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              summary.join(' · '),
              key: const ValueKey<String>('setupSummary'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 10),
          child: Text(
            _focusCopy(_selectedSpot?.state.scenario ?? scenario, matching),
            key: const ValueKey('focusDescription'),
            style: theme.textTheme.bodySmall,
          ),
        ),
        // The one launch: an endless drill under the current filters.
        FilledButton(
          key: const ValueKey('launch'),
          onPressed: matching.isEmpty ? null : _launch,
          child: const Text('Start a drill'),
        ),
        const SizedBox(height: 12),
        // The two optional filters, collapsed by default: the exact spot and
        // the timer. Nothing here persists.
        ExpansionTile(
          key: const ValueKey('advanced'),
          title: const Text('Advanced'),
          children: [
            select('Spot', node ?? '', {
              '': 'All matching spots',
              for (final s in filtered) s.id: preflopSpotLabel(s),
            }, (n) => node = n.isEmpty ? null : n),
            select('Timer', seconds, {
              0: 'Off',
              for (final s in _seconds.skip(1)) s: '$s seconds',
            }, (n) => seconds = n),
          ],
        ),
      ],
    );
  }
}
