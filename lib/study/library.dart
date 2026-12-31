/// Milestone 3 (spec §4 Ranges tab, §5 Reconstruct, §6A.A.4, §6B): the
/// embedded full-body study library. The parent shell owns the AppBar and
/// navigation; this widget fills the Ranges tab body inside its own SafeArea
/// and adds no AppBar of its own.
///
/// Browsing is the default: spots are listed with friendly preflop labels
/// ([preflopSpotLabel]) and compact position/scenario filters that only offer
/// the positions and scenarios this pack actually contains. Partial packs stay
/// honest: tiles report missing rows and the matrix marks unavailable cells.
///
/// Reconstruction is a secondary control next to the browse list and never
/// dominates it:
/// - A reconstruction mode switch launches [StudyMatrix] as a full-screen
///   route; submitting persists the complete grid through [StudyStore.draw]
///   and previous drawings reopen as exact read-only results (spec §5).
/// - The three largest weighted gaps launch a short practice set through
///   [practise] after the matrix route is popped (spec §6A.A.4).
///
/// The app ships one chart set, so there is nothing to compare against:
/// browse, reconstruct and practise all work on the single pack.
///
/// [previewOnly] (set by the Workspace for the unverified chart) makes the
/// whole tab a read-only preview: no reconstruction, drawings or practice,
/// and the status always reads 'Unverified · preview only' — the honest
/// status of the one chart the app ships.
library;

import 'dart:math';

import 'package:flutter/material.dart';

import '../packs/betting.dart' show scenarios;
import '../packs/classes.dart' show holdings;
import '../packs/labels.dart';
import '../packs/pack.dart';
import 'matrix.dart';
import 'store.dart';
import 'types.dart';

class StudyLibrary extends StatefulWidget {
  const StudyLibrary({
    super.key,
    required this.pack,
    required this.store,
    required this.practise,
    this.previewOnly = false,
  });

  /// The one chart the app ships.
  final Pack pack;

  final StudyStore store;

  /// Launches a practice set from the top gaps (spec §6A.A.4). The matrix
  /// route is popped before this fires.
  final ValueChanged<List<Prompt>> practise;

  /// Read-only preview for the unverified chart (set by the Workspace):
  /// browsing only, no reconstruction, drawings or practice.
  final bool previewOnly;

  @override
  State<StudyLibrary> createState() => _StudyLibraryState();
}

class _StudyLibraryState extends State<StudyLibrary> {
  bool _reconstruct = false;
  String? _actor;
  String? _scenario;
  List<Drawing> _drawings = const [];

  @override
  void initState() {
    super.initState();
    // Unverified previews never fetch drawings.
    if (!widget.previewOnly) _refreshDrawings();
  }

  Future<void> _refreshDrawings() async {
    if (widget.previewOnly) return;
    final drawings = await widget.store.drawings(widget.pack.key);
    if (!mounted) return;
    setState(() => _drawings = drawings);
  }

  /// The status line: preview is always 'Unverified · preview only';
  /// otherwise the chart's own status (demo, unverified or verified).
  String get _statusLabel => widget.previewOnly
      ? 'Unverified · preview only'
      : (widget.pack.demo ? 'Demo' : widget.pack.status);

  /// Filter choices: only positions and scenarios this pack actually
  /// contains, in canonical seat/scenario order.
  List<String> get _actorOptions {
    final present = widget.pack.nodes.map((s) => s.actor).toSet();
    return [
      for (final String seat in widget.pack.seats)
        if (present.contains(seat)) seat,
      for (final String actor in present)
        if (!widget.pack.seats.contains(actor)) actor,
    ];
  }

  List<String> get _scenarioOptions {
    final present = widget.pack.nodes.map((s) => s.state.scenario).toSet();
    return [
      for (final String scenario in scenarios)
        if (present.contains(scenario)) scenario,
      for (final String scenario in present)
        if (!scenarios.contains(scenario)) scenario,
    ];
  }

  List<Spot> get _visibleSpots => widget.pack.nodes
      .where(
        (s) =>
            (_actor == null || s.actor == _actor) &&
            (_scenario == null || s.state.scenario == _scenario),
      )
      .toList();

  Spot? _spotById(String id) {
    for (final Spot spot in widget.pack.nodes) {
      if (spot.id == id) return spot;
    }
    return null;
  }

  void _open(Spot spot, {Drawing? previous}) {
    final NavigatorState navigator = Navigator.of(context);
    final bool editable = previous == null && !widget.previewOnly;
    navigator
        .push<void>(
          MaterialPageRoute(
            builder: (_) => StudyMatrix(
              pack: widget.pack,
              spot: spot,
              reconstruct: editable && _reconstruct,
              previewOnly: widget.previewOnly,
              previous: previous?.answers,
              onSave: editable
                  ? (Map<String, List<double>> map) =>
                        widget.store.draw(widget.pack.key, spot.id, map)
                  : null,
              onPractise: editable
                  ? (List<String> labels) {
                      // Pop the matrix route first so the practice session
                      // opens over the library, not over the matrix.
                      navigator.pop();
                      widget.practise(_gapPrompts(spot, labels));
                    }
                  : null,
            ),
          ),
        )
        .then((_) => _refreshDrawings());
  }

  /// Prompts for the largest weighted gaps (spec §6A.A.4): one prompt per
  /// differing hand; the original session preserves the dealt cards.
  List<Prompt> _gapPrompts(Spot spot, List<String> differences) {
    final rng = Random();
    return differences.map((hand) {
      final options = holdings(hand);
      final (first, second) = options[rng.nextInt(options.length)];
      return Prompt(
        node: spot.id,
        hand: hand,
        first: first,
        second: second,
        ticket: 0,
        mode: Mode.repair,
        reason: 'top gaps',
      );
    }).toList();
  }

  Widget _spotTile(Spot spot) {
    // Honest partial packs: report rows the source actually provided.
    final partial = spot.hands.length < kHandClassCount;
    final notes = <String>[
      spot.id,
      if (partial) '${spot.hands.length}/$kHandClassCount rows',
    ];
    return ListTile(
      key: ValueKey('node_${spot.id}'),
      title: Text(
        preflopSpotLabel(spot),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(notes.join(' • ')),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(spot),
    );
  }

  Widget _drawingTile(int index, Drawing drawing) {
    final Spot? spot = _spotById(drawing.node);
    return ListTile(
      key: ValueKey('drawing_$index'),
      title: Text(spot == null ? drawing.node : preflopSpotLabel(spot)),
      subtitle: Text('Saved ${drawing.date} • reopen exact result'),
      trailing: Icon(spot == null ? Icons.help_outline : Icons.grid_view),
      onTap: spot == null ? null : () => _open(spot, previous: drawing),
    );
  }

  /// Compact filter dropdown: an 'All' entry plus only the actual choices in
  /// the pack. Long labels ellipsize so narrow windows never overflow. The
  /// fixed 48dp strip keeps this control a comfortable touch target on
  /// phones; the workspace setup fields use their own dense styling.
  Widget _filterDropdown({
    required ValueKey<String> key,
    required String hint,
    required String? value,
    required List<String> options,
    required ValueChanged<String?> onChanged,
  }) {
    return SizedBox(
      height: kMinInteractiveDimension,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: key,
          isDense: true,
          isExpanded: true,
          value: value ?? '',
          hint: Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis),
          items: [
            DropdownMenuItem<String>(
              value: '',
              child: Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            for (final String option in options)
              DropdownMenuItem<String>(
                value: option,
                child: Text(
                  option,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (String? v) =>
              onChanged(v == null || v.isEmpty ? null : v),
        ),
      ),
    );
  }

  static Map<String, dynamic> _rakeMap(Pack pack) => {
    'percent': pack.rake.percent,
    'capMbb': pack.rake.capMbb,
    'rule': pack.rake.rule,
    'dropMbb': pack.rake.dropMbb,
  };

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Pack pack = widget.pack;
    final List<Spot> visible = _visibleSpots;
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${pack.key} • $_statusLabel',
                        key: const ValueKey('libraryProfile'),
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        '${pack.seats.length}-max • ${bb(pack.stackMbb)} stack • '
                        '${rakeLabel(_rakeMap(pack))}',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      // Compact browse filters: only real pack choices.
                      Row(
                        children: [
                          Expanded(
                            child: _filterDropdown(
                              key: const ValueKey('filterActor'),
                              hint: 'All positions',
                              value: _actor,
                              options: _actorOptions,
                              onChanged: (String? actor) => setState(() {
                                _actor = actor;
                                _scenario = null;
                              }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _filterDropdown(
                              key: const ValueKey('filterScenario'),
                              hint: 'All scenarios',
                              value: _scenario,
                              options: _scenarioOptions,
                              onChanged: (String? scenario) =>
                                  setState(() => _scenario = scenario),
                            ),
                          ),
                        ],
                      ),
                      if (!widget.previewOnly) ...[
                        const SizedBox(height: 8),
                        SegmentedButton<bool>(
                          key: const ValueKey('modeToggle'),
                          segments: const [
                            ButtonSegment<bool>(
                              value: false,
                              label: Text('Browse'),
                            ),
                            ButtonSegment<bool>(
                              value: true,
                              label: Text('Reconstruct'),
                            ),
                          ],
                          selected: {_reconstruct},
                          showSelectedIcon: false,
                          onSelectionChanged: (Set<bool> s) =>
                              setState(() => _reconstruct = s.first),
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      Text(
                        'Spots (${visible.length} of ${pack.nodes.length})',
                        key: const ValueKey('spotCount'),
                        style: theme.textTheme.titleSmall,
                      ),
                      if (visible.isEmpty)
                        const Text('No spots match these filters.'),
                      for (final Spot spot in visible) _spotTile(spot),
                      if (!widget.previewOnly && _drawings.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          'Previous drawings',
                          style: theme.textTheme.titleSmall,
                        ),
                        for (final (int i, Drawing d) in _drawings.indexed)
                          _drawingTile(i, d),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
