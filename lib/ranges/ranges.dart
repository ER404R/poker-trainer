import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../demo/model.dart';

/// Demo palette (spec: dark, high contrast, mint raise / slate fold / amber demo).
const Color kRangeMint = Color(0xFF63E6BE);
const Color kRangeSlate = Color(0xFF52647A);
const Color kRangeSurface = Color(0xFF101820);
const Color kRangeRaised = Color(0xFF192630);
const Color kRangeAmber = Color(0xFFF2B33D);

const List<String> _ranks = [
  'A',
  'K',
  'Q',
  'J',
  'T',
  '9',
  '8',
  '7',
  '6',
  '5',
  '4',
  '3',
  '2',
];

/// Paintable raise frequencies, including 0 (erase) so exact references such
/// as K7s = 30% are reachable.
const List<double> kBrushValues = [0.0, 0.3, 0.5, 1.0];

String _pct(double fraction) => '${(fraction * 100).round()}%';

/// Exact combo counts, e.g. 1.2 (never rounded to 1).
String _fmtCombos(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

enum _View { grid, list }

/// Milestone 1 range screen: browse a reference range or reconstruct it from
/// memory. Embedded body (no AppBar) so callers can push it inside their own
/// Scaffold.
class Ranges extends StatefulWidget {
  const Ranges({super.key, this.initialHand, this.reconstruct = false});

  /// Hand highlighted in browse mode (inspector target). It is NOT a
  /// reconstruction preselection: reconstruction always starts all fold.
  final Hand? initialHand;

  /// Start directly in reconstruction mode (all hands fold).
  final bool reconstruct;

  @override
  State<Ranges> createState() => _RangesState();
}

class _RangesState extends State<Ranges> {
  late bool _reconstruct;
  late Map<String, double> _user;
  final List<Map<String, double>> _undoStack = [];
  RangeResult? _result;
  _View _view = _View.grid;
  double _brush = 1.0;
  bool _zoomEnabled = true;

  // Drag-painting stroke bookkeeping.
  bool _strokeActive = false;
  bool _strokeChanged = false;
  final GlobalKey _gridKey = GlobalKey();

  static const double _gutter = 26.0; // rank-label gutter width
  static const double _headerHeight = 20.0; // rank-label header row height

  @override
  void initState() {
    super.initState();
    _reconstruct = widget.reconstruct;
    _user = {}; // Always start all fold.
  }

  bool get _locked => _result != null;

  void _pushUndo() {
    _undoStack.add(Map<String, double>.of(_user));
    if (_undoStack.length > 64) _undoStack.removeAt(0);
  }

  void _undo() {
    if (_undoStack.isEmpty || _locked) return;
    setState(() => _user = _undoStack.removeLast());
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kRangeRaised,
        title: const Text('Clear range?'),
        content: const Text('Removes every hand you painted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            key: const ValueKey('clearConfirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _locked) return;
    setState(() {
      _pushUndo();
      _user = {};
    });
  }

  /// Toggling Browse/Reconstruct preserves existing painting.
  void _setMode(bool reconstruct) {
    if (reconstruct == _reconstruct) return;
    setState(() {
      _reconstruct = reconstruct;
    });
  }

  void _submit() {
    setState(() => _result = compareRange(_user));
  }

  /// Clear retry: back to all fold, unlocked, no result.
  void _retry() {
    setState(() {
      _user = {};
      _result = null;
      _undoStack.clear();
    });
  }

  // ---- Painting (reconstruct) -------------------------------------------------

  void _paint(String name, {bool forStroke = false}) {
    if (_locked) return;
    if ((_user[name] ?? 0.0) == _brush) return;
    if (_brush == 0.0) {
      _user.remove(name);
    } else {
      _user[name] = _brush;
    }
    if (forStroke) _strokeChanged = true;
    setState(() {});
  }

  /// Map a global point to the cell under it. Uses the grid's own rendered
  /// size so it stays exact when width- or height-constrained.
  void _paintAtGlobal(Offset globalPosition) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final local = box.globalToLocal(globalPosition);
    final cellWidth = (box.size.width - _gutter) / 13;
    final cellHeight = (box.size.height - _headerHeight) / 13;
    final col = ((local.dx - _gutter) / cellWidth).floor();
    final row = ((local.dy - _headerHeight) / cellHeight).floor();
    if (row < 0 || row > 12 || col < 0 || col > 12) return;
    _paint(hands[row * 13 + col].name, forStroke: true);
  }

  void _onStrokeStart(Offset globalPosition) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (_strokeActive) return;
    if (box == null) return;
    _strokeActive = true;
    _strokeChanged = false;
    _pushUndo();
    _paintAtGlobal(globalPosition);
  }

  void _onStrokeUpdate(DragUpdateDetails details) {
    if (!_strokeActive) return;
    _paintAtGlobal(details.globalPosition);
  }

  void _onStrokeEnd() {
    if (!_strokeActive) return;
    _strokeActive = false;
    if (!_strokeChanged && _undoStack.isNotEmpty) {
      // Nothing painted; drop the snapshot pushed at stroke start.
      _undoStack.removeLast();
    }
  }

  // ---- Exact-value dialog (browse) -------------------------------------------

  void _showHandDetails(Hand hand) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kRangeRaised,
        title: Text('${hand.name} • ${hand.combos} combos'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Raise ${_pct(hand.raise)} / Fold ${_pct(1 - hand.raise)}'),
            if (hand.foldEv != null)
              Text('Fold EV ${hand.foldEv!.toStringAsFixed(2)} BB')
            else
              const Text('Fold EV unavailable'),
            if (hand.raiseEv != null)
              Text('Raise EV ${hand.raiseEv!.toStringAsFixed(2)} BB')
            else
              const Text('Raise EV unavailable'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  // ---- Grid -------------------------------------------------------------------

  Widget _grid(BoxConstraints constraints) {
    final cell = math.max(
      4.0,
      math.min(
        (constraints.maxWidth - _gutter) / 13,
        (constraints.maxHeight - _headerHeight) / 13,
      ),
    );
    final labelStyle = Theme.of(context).textTheme.labelSmall;
    final grid = Column(
      key: _gridKey,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: _headerHeight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: _gutter),
              for (var c = 0; c < 13; c++)
                SizedBox(
                  width: cell,
                  child: Text(
                    _ranks[c],
                    textAlign: TextAlign.center,
                    style: labelStyle,
                  ),
                ),
            ],
          ),
        ),
        for (var r = 0; r < 13; r++)
          SizedBox(
            height: cell,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: _gutter,
                  child: Center(child: Text(_ranks[r], style: labelStyle)),
                ),
                for (var c = 0; c < 13; c++) _cell(hands[r * 13 + c], cell),
              ],
            ),
          ),
      ],
    );
    final painted = GestureDetector(
      dragStartBehavior: DragStartBehavior.down,
      onTapUp: _reconstruct && !_locked
          ? (d) {
              _onStrokeStart(d.globalPosition);
              _onStrokeEnd();
            }
          : null,
      onPanStart: _reconstruct && !_locked
          ? (d) {
              _onStrokeStart(d.globalPosition);
            }
          : null,
      onPanUpdate: _reconstruct && !_locked ? _onStrokeUpdate : null,
      onPanEnd: _reconstruct ? (_) => _onStrokeEnd() : null,
      onPanCancel: _reconstruct ? _onStrokeEnd : null,
      child: grid,
    );
    return _zoomEnabled
        ? InteractiveViewer(
            minScale: 1,
            maxScale: 3.5,
            scaleEnabled: _zoomEnabled,
            panEnabled: _zoomEnabled && !_reconstruct,
            child: Center(child: painted),
          )
        : Center(child: painted);
  }

  /// Dark-backed hand name so it stays readable over mint/slate bands.
  Widget _nameChip(String name, double cell) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      decoration: BoxDecoration(
        color: kRangeSurface.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        name,
        style: TextStyle(
          fontSize: (cell * 0.34).clamp(6.0, 11.0),
          fontWeight: FontWeight.w700,
          color: Colors.white,
          height: 1.1,
        ),
      ),
    );
  }

  Widget _cell(Hand hand, double cell) {
    final name = hand.name;
    final isInitial =
        !_reconstruct &&
        widget.initialHand != null &&
        widget.initialHand!.name == name;
    Widget child;
    if (!_reconstruct) {
      // Browse: proportional bands, exact values on tap.
      child = GestureDetector(
        key: ValueKey('cell_$name'),
        onTap: () => _showHandDetails(hand),
        child: Stack(
          children: [
            Positioned.fill(child: _bands(hand)),
            Center(child: FittedBox(child: _nameChip(name, cell))),
            if (isInitial)
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    margin: const EdgeInsets.all(1),
                    decoration: BoxDecoration(
                      border: Border.all(color: kRangeAmber, width: 2),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    } else {
      // Reconstruct: painted value, reference hidden.
      final value = _user[name] ?? 0.0;
      child = GestureDetector(
        key: ValueKey('cell_$name'),
        child: Stack(
          children: [
            Positioned.fill(
              child: Container(
                margin: const EdgeInsets.all(1),
                decoration: BoxDecoration(
                  color: value >= 1.0
                      ? kRangeMint
                      : value > 0
                      ? kRangeAmber
                      : kRangeSlate.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: kRangeSurface),
                ),
              ),
            ),
            Center(child: FittedBox(child: _nameChip(name, cell))),
            if (value > 0 && value < 1.0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Text(
                  _pct(value),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: (cell * 0.30).clamp(6.0, 10.0),
                    fontWeight: FontWeight.w700,
                    color: kRangeSurface,
                    height: 1.1,
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return SizedBox(
      key: ValueKey('slot_$name'),
      width: cell,
      height: cell,
      child: child,
    );
  }

  Widget _bands(Hand hand) {
    return Stack(
      children: [
        Positioned.fill(
          child: Container(
            margin: const EdgeInsets.all(1),
            decoration: BoxDecoration(
              color: kRangeSlate.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: kRangeSurface),
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: FractionallySizedBox(
            heightFactor: hand.raise.clamp(0.0, 1.0),
            child: Container(
              margin: const EdgeInsets.all(1),
              decoration: BoxDecoration(
                color: kRangeMint,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _legend() {
    Widget swatch(Color color, String label, {bool outline = false}) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: outline ? Colors.transparent : color,
              borderRadius: BorderRadius.circular(2),
              border: Border.all(
                color: outline ? kRangeAmber : color,
                width: outline ? 2 : 1,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ],
      );
    }

    return Wrap(
      spacing: 12,
      children: [
        swatch(kRangeMint, 'Raise'),
        swatch(kRangeSlate, 'Fold'),
        if (_reconstruct)
          swatch(kRangeAmber, 'Mixed raise')
        else if (widget.initialHand != null)
          swatch(kRangeAmber, 'Inspected hand', outline: true),
      ],
    );
  }

  // ---- List view (accessible editor) -----------------------------------------

  Widget _list() {
    return ListView.builder(
      itemCount: 169,
      itemBuilder: (context, index) {
        final hand = hands[index];
        final name = hand.name;
        final user = _user[name] ?? 0.0;
        return ListTile(
          key: ValueKey('row_$name'),
          dense: true,
          title: Text(name),
          subtitle: Text('${hand.combos} combos'),
          onTap: _reconstruct ? null : () => _showHandDetails(hand),
          trailing: _reconstruct
              ? TextButton(
                  key: ValueKey('cycle_$name'),
                  onPressed: _locked
                      ? null
                      : () {
                          _pushUndo();
                          setState(() {
                            final next = kBrushValues.firstWhere(
                              (v) => v > user + 1e-9,
                              orElse: () => 0.0,
                            );
                            if (next == 0.0) {
                              _user.remove(name);
                            } else {
                              _user[name] = next;
                            }
                          });
                        },
                  child: Text(_pct(user)),
                )
              : Text(_pct(hand.raise)),
        );
      },
    );
  }

  // ---- Results (scrollable, full available height, editing locked) -----------

  Widget _resultView() {
    final result = _result!;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      children: [
        Text(
          'Score ${result.score.toStringAsFixed(1)} • missed ${_fmtCombos(result.missing)} combos • extra ${_fmtCombos(result.extra)} combos',
          key: const ValueKey('scoreLine'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 8),
        if (result.deviations.isEmpty)
          const Text('Range matched exactly.')
        else
          for (final hand in result.deviations) _deviationRow(hand),
      ],
    );
  }

  Widget _deviationRow(Hand hand) {
    final user = _user[hand.name] ?? 0.0;
    final delta = (user - hand.raise) * hand.combos;
    final direction = delta > 0 ? 'extra' : 'missed';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(
        '${hand.name}: you ${_pct(user)} vs ref ${_pct(hand.raise)} • $direction ${_fmtCombos(delta.abs())} combos',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }

  // ---- Build ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            'Ranges',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'DEMO · CO RFI',
                            textAlign: TextAlign.right,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: kRangeAmber,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_locked)
                      const Text('Raise combinations · All 169 hands')
                    else ...[
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('Browse')),
                          ButtonSegment(
                            value: true,
                            label: Text('Reconstruct'),
                          ),
                        ],
                        selected: {_reconstruct},
                        onSelectionChanged: (s) => _setMode(s.first),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SegmentedButton<_View>(
                            segments: const [
                              ButtonSegment(
                                value: _View.grid,
                                label: Text('Grid'),
                              ),
                              ButtonSegment(
                                value: _View.list,
                                label: Text('List'),
                              ),
                            ],
                            selected: {_view},
                            showSelectedIcon: false,
                            onSelectionChanged: (s) =>
                                setState(() => _view = s.first),
                          ),
                          if (_reconstruct && _view == _View.grid)
                            SegmentedButton<double>(
                              segments: [
                                for (final v in kBrushValues)
                                  ButtonSegment(
                                    value: v,
                                    label: Text(
                                      v == 0 ? '0' : '${(v * 100).round()}',
                                    ),
                                  ),
                              ],
                              selected: {_brush},
                              showSelectedIcon: false,
                              onSelectionChanged: (s) =>
                                  setState(() => _brush = s.first),
                            ),
                          if (_view == _View.grid)
                            IconButton(
                              key: const ValueKey('zoomToggle'),
                              tooltip: 'Toggle zoom',
                              onPressed: () =>
                                  setState(() => _zoomEnabled = !_zoomEnabled),
                              icon: Icon(
                                _zoomEnabled ? Icons.zoom_in : Icons.zoom_out,
                              ),
                            ),
                          if (_reconstruct) ...[
                            IconButton(
                              key: const ValueKey('undoButton'),
                              tooltip: 'Undo',
                              onPressed: _locked || _undoStack.isEmpty
                                  ? null
                                  : _undo,
                              icon: const Icon(Icons.undo),
                            ),
                            IconButton(
                              key: const ValueKey('clearButton'),
                              tooltip: 'Clear',
                              onPressed: _locked ? null : _clear,
                              icon: const Icon(Icons.layers_clear),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      if (_view == _View.grid)
                        _legend()
                      else if (_reconstruct)
                        const Text(
                          'Tap a percentage to change the raise frequency.',
                        ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: _locked
                      ? _resultView()
                      : _view == _View.grid
                      ? LayoutBuilder(builder: (context, c) => _grid(c))
                      : _list(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    const Spacer(),
                    if (_locked)
                      OutlinedButton(
                        key: const ValueKey('retryButton'),
                        onPressed: _retry,
                        child: const Text('Retry'),
                      )
                    else if (_reconstruct)
                      FilledButton(
                        key: const ValueKey('submitButton'),
                        onPressed: _submit,
                        child: const Text('Submit'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
