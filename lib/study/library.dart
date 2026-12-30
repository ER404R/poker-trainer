/// Milestone 3 (spec §4 Ranges tab, §5 Reconstruct, §6A.A.4, §6B): the
/// embedded full-body study library. The parent shell owns the AppBar and
/// navigation; this widget fills the Ranges tab body inside its own SafeArea
/// and adds no AppBar of its own.
///
/// - Select a spot to browse or reconstruct it with [StudyMatrix], pushed as
///   a full-screen route (spec §5 Reconstruct).
/// - Submitting a reconstruction persists the complete grid through
///   [StudyStore.draw]; previous drawings reopen as exact read-only results.
/// - The three largest weighted gaps launch a short practice set through
///   [practise] after the matrix route is popped (spec §6A.A.4).
/// - An optional second profile is compared only through strict matches
///   ([matches]); both profile labels stay visible in the matrix difference
///   grid (spec §4, §6B). Unverified profiles never appear in the comparison
///   list (spec §1, §7).
library;

import 'package:flutter/material.dart';

import '../packs/catalog.dart';
import '../packs/classes.dart' show handNames, holdings;
import '../packs/labels.dart';
import '../packs/pack.dart';
import 'match.dart';
import 'matrix.dart';
import 'store.dart';
import 'types.dart';

class StudyLibrary extends StatefulWidget {
  const StudyLibrary({
    super.key,
    required this.pack,
    required this.profiles,
    required this.catalog,
    required this.store,
    required this.practise,
  });

  /// The active profile's pack.
  final Pack pack;

  /// All installed profiles; only demo and verified ones may be compared.
  final List<Profile> profiles;

  final Catalog catalog;
  final StudyStore store;

  /// Launches a practice set from the top gaps (spec §6A.A.4). The matrix
  /// route is popped before this fires.
  final ValueChanged<List<Prompt>> practise;

  @override
  State<StudyLibrary> createState() => _StudyLibraryState();
}

class _StudyLibraryState extends State<StudyLibrary> {
  bool _reconstruct = false;
  String? _compareKey;
  Pack? _comparePack;
  String? _compareError;
  List<Drawing> _drawings = const [];

  @override
  void initState() {
    super.initState();
    _refreshDrawings();
  }

  Future<void> _refreshDrawings() async {
    final drawings = await widget.store.drawings(widget.pack.key);
    if (!mounted) return;
    setState(() => _drawings = drawings);
  }

  Future<void> _selectCompare(String? key) async {
    setState(() {
      _compareKey = key;
      _compareError = null;
      _comparePack = null;
    });
    if (key == null) return;
    try {
      final pack = await widget.catalog.load(key);
      if (!mounted || key != _compareKey) return;
      setState(() => _comparePack = pack);
    } catch (error) {
      if (!mounted || key != _compareKey) return;
      setState(() => _compareError = '$error');
    }
  }

  /// Demo or verified profiles only, and only within the same data class as
  /// the active pack: an unverified pack is never offered and demo data never
  /// contrasts with verified data (spec §1 release distinction, §7).
  Iterable<Profile> get _comparable => widget.profiles.where(
    (p) => (p.demo || p.verified) && p.demo == widget.pack.demo,
  );

  Spot? _spotById(String id) {
    for (final Spot spot in widget.pack.nodes) {
      if (spot.id == id) return spot;
    }
    return null;
  }

  void _open(Spot spot, {Drawing? previous}) {
    final NavigatorState navigator = Navigator.of(context);
    // Compare through strict matches only: the first rigorously comparable
    // spot of the selected profile, hidden when there is none (spec §6B).
    Spot? other;
    if (previous == null && _comparePack != null) {
      final matched = matches(widget.pack, spot, _comparePack!);
      if (matched.isNotEmpty) other = matched.first;
    }
    navigator
        .push<void>(
          MaterialPageRoute(
            builder: (_) => StudyMatrix(
              pack: widget.pack,
              spot: spot,
              reconstruct: _reconstruct,
              otherPack: other == null ? null : _comparePack,
              otherSpot: other,
              previous: previous?.answers,
              onSave: previous == null
                  ? (Map<String, List<double>> map) =>
                        widget.store.draw(widget.pack.key, spot.id, map)
                  : null,
              onPractise: previous == null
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
  /// differing hand, deterministic first legal deal, repair mode.
  List<Prompt> _gapPrompts(Spot spot, List<String> differences) => [
    for (final String label in differences)
      if (handNames.contains(label.split(':').first.trim()))
        () {
          final String hand = label.split(':').first.trim();
          final (String first, String second) = holdings(hand).first;
          return Prompt(
            node: spot.id,
            hand: hand,
            first: first,
            second: second,
            ticket: 0,
            mode: Mode.repair,
            reason: 'top gaps',
          );
        }(),
  ];

  Widget _spotTile(Spot spot) {
    final bool noMatch =
        _comparePack != null &&
        matches(widget.pack, spot, _comparePack!).isEmpty;
    return ListTile(
      key: ValueKey('node_${spot.id}'),
      title: Text('${spot.actor} • ${spot.state.scenario}'),
      subtitle: Text(noMatch ? '${spot.id} • no comparable spot' : spot.id),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(spot),
    );
  }

  Widget _drawingTile(int index, Drawing drawing) {
    final Spot? spot = _spotById(drawing.node);
    return ListTile(
      key: ValueKey('drawing_$index'),
      title: Text(drawing.node),
      subtitle: Text('Saved ${drawing.date} • reopen exact result'),
      trailing: Icon(spot == null ? Icons.help_outline : Icons.grid_view),
      onTap: spot == null ? null : () => _open(spot, previous: drawing),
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
                        '${pack.id}@${pack.revision} • '
                        '${pack.demo ? 'Demo' : pack.status}',
                        key: const ValueKey('libraryProfile'),
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        '${pack.seats.length}-max • ${bb(pack.stackMbb)} stack • '
                        '${rakeLabel(_rakeMap(pack))}',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                key: const ValueKey('compareProfile'),
                                isExpanded: true,
                                value: _compareKey,
                                hint: const Text('Compare with'),
                                items: [
                                  for (final Profile p in _comparable)
                                    DropdownMenuItem(
                                      value: p.key,
                                      child: Text('${p.status} · ${p.key}'),
                                    ),
                                ],
                                onChanged: _selectCompare,
                              ),
                            ),
                          ),
                          if (_compareKey != null)
                            IconButton(
                              key: const ValueKey('clearCompare'),
                              tooltip: 'Clear comparison',
                              onPressed: () => _selectCompare(null),
                              icon: const Icon(Icons.close),
                            ),
                        ],
                      ),
                      if (_compareError != null)
                        Text(
                          _compareError!,
                          key: const ValueKey('compareError'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      if (_comparePack != null)
                        Text(
                          'Comparing with ${_comparePack!.key}',
                          key: const ValueKey('compareActive'),
                          style: theme.textTheme.bodySmall,
                        ),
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
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      Text('Spots', style: theme.textTheme.titleSmall),
                      for (final Spot spot in pack.nodes) _spotTile(spot),
                      if (_drawings.isNotEmpty) ...[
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
