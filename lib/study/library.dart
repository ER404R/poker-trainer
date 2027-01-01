/// Browse the same strategy used for play, as a guided flow: pick a
/// position, then the situation. Opening ranges open immediately; facing
/// spots ask for the opponent position first.
library;

import 'package:flutter/material.dart';

import '../packs/betting.dart' show scenarios;
import '../packs/labels.dart';
import '../packs/pack.dart';
import 'range_explorer.dart';

class StudyLibrary extends StatefulWidget {
  const StudyLibrary({super.key, required this.pack});

  /// The one chart the app ships.
  final Pack pack;

  @override
  State<StudyLibrary> createState() => _StudyLibraryState();
}

class _StudyLibraryState extends State<StudyLibrary> {
  String? _actor;
  String? _scenario;
  String? _opp;

  /// Positions this pack actually contains, in canonical seat order.
  List<String> get _actorOptions {
    final present = widget.pack.nodes.map((s) => s.actor).toSet();
    return [
      for (final String seat in widget.pack.seats)
        if (present.contains(seat)) seat,
      for (final String actor in present)
        if (!widget.pack.seats.contains(actor)) actor,
    ];
  }

  /// Situations this position actually has, in canonical order.
  List<String> get _scenarioChoices {
    final present = _positionSpots.map((s) => s.state.scenario).toSet();
    return [
      for (final String scenario in scenarios)
        if (present.contains(scenario)) scenario,
      for (final String scenario in present)
        if (!scenarios.contains(scenario)) scenario,
    ];
  }

  List<Spot> get _positionSpots => _actor == null
      ? const <Spot>[]
      : widget.pack.nodes.where((s) => s.actor == _actor).toList();

  List<Spot> get _scenarioSpots => _scenario == null
      ? const <Spot>[]
      : _positionSpots.where((s) => s.state.scenario == _scenario).toList();

  /// The seat that acted last before the spot (the opener or 3-bettor).
  String _opponentOf(Spot spot) =>
      spot.history.where((a) => a.$2 != 'fold').last.$1;

  bool get _facing => _scenario == 'Facing open' || _scenario == 'Facing 3-bet';

  /// Opponent positions behind the facing situations of this position.
  List<String> get _oppChoices {
    if (!_facing) return const <String>[];
    final seats = <String>{for (final s in _scenarioSpots) _opponentOf(s)};
    return [
      for (final String seat in widget.pack.seats)
        if (seats.contains(seat)) seat,
      for (final String seat in seats)
        if (!widget.pack.seats.contains(seat)) seat,
    ];
  }

  /// Spots the current selections resolve to. Facing situations stay open
  /// until an opponent is chosen.
  List<Spot> get _matching {
    if (_scenario == null) return const <Spot>[];
    if (_facing) {
      if (_opp == null) return const <Spot>[];
      return _scenarioSpots.where((s) => _opponentOf(s) == _opp).toList();
    }
    return _scenarioSpots;
  }

  void _open(Spot spot) {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => RangeExplorer(pack: widget.pack, spot: spot),
      ),
    );
  }

  void _pickPosition(String seat) => setState(() {
    _actor = seat;
    _scenario = null;
    _opp = null;
  });

  /// Situations open as soon as they resolve to a single spot.
  void _pickScenario(String scenario) {
    setState(() {
      _scenario = scenario;
      _opp = null;
    });
    if (scenario == 'RFI') _openUnique();
  }

  void _pickOpp(String seat) {
    setState(() => _opp = seat);
    _openUnique();
  }

  void _openUnique() {
    final List<Spot> matching = _matching;
    if (matching.length == 1) _open(matching.single);
  }

  /// Situation part of a spot label: the friendly label minus its
  /// 'Hero · ' prefix, because the hero position is the selection.
  String _situation(Spot spot) {
    final String label = preflopSpotLabel(spot);
    final int split = label.indexOf(' · ');
    return split < 0 ? label : label.substring(split + 3);
  }

  Widget _chip({
    required ValueKey<String> key,
    required String label,
    required bool selected,
    required ValueChanged<bool> onTap,
  }) => ChoiceChip(
    key: key,
    label: Text(label),
    selected: selected,
    onSelected: onTap,
  );

  Widget _spotTile(Spot spot) => ListTile(
    key: ValueKey('node_${spot.id}'),
    title: Text(_situation(spot), maxLines: 2, overflow: TextOverflow.ellipsis),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => _open(spot),
  );

  /// Friendly label for a situation chip: 'RFI' reads as opening ranges.
  String _scenarioLabel(String scenario) =>
      scenario == 'RFI' ? 'Opening ranges' : scenario;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Pack pack = widget.pack;
    final List<Spot> matching = _matching;
    final bool showTiles = _scenario != null && !_facing
        ? true
        : _opp != null && matching.length > 1;
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Material(
            type: MaterialType.transparency,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              children: [
                // Brief §8: header 'Ranges' + one plain identity line.
                Text(
                  'Ranges',
                  key: const ValueKey('libraryProfile'),
                  style: theme.textTheme.headlineMedium,
                ),
                Text(
                  chartIdentity(pack),
                  key: const ValueKey('library-identity'),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                Text('Position', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final String seat in _actorOptions)
                      _chip(
                        key: ValueKey<String>('pos_$seat'),
                        label: seat,
                        selected: _actor == seat,
                        onTap: (_) => _pickPosition(seat),
                      ),
                  ],
                ),
                if (_actor != null) ...[
                  const SizedBox(height: 16),
                  Text('Situation', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final String scenario in _scenarioChoices)
                        _chip(
                          key: ValueKey<String>('scen_$scenario'),
                          label: _scenarioLabel(scenario),
                          selected: _scenario == scenario,
                          onTap: (_) => _pickScenario(scenario),
                        ),
                    ],
                  ),
                  if (_facing) ...[
                    const SizedBox(height: 16),
                    Text('Opponent', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final String seat in _oppChoices)
                          _chip(
                            key: ValueKey<String>('opp_$seat'),
                            label: seat,
                            selected: _opp == seat,
                            onTap: (_) => _pickOpp(seat),
                          ),
                      ],
                    ),
                  ],
                  if (showTiles) ...[
                    const SizedBox(height: 12),
                    for (final Spot spot in matching) _spotTile(spot),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
