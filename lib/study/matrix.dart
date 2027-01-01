/// Milestone 3 (spec §4, §5 Reconstruct, §6A, §6E): the study matrix screen —
/// a Material 3 multi-action 13x13 grid and reconstruction editor for
/// imported spots. Pushed as a route on its own Scaffold/AppBar; designed for
/// 360x800 phones (scaled theme text, wide panels capped at 900 dp).
///
/// Reference mode shows proportional action bands per cell with exact values,
/// combinations, reach and EVs on tap. Reconstruction mode starts every hand
/// at the baseline (fold for RFI, a selectable legal action otherwise),
/// paints arbitrary 100% splits with a brush, drag, undo and clear, requires
/// 100% per cell, and reports score, boundary score, coverage, missed/extra
/// combos by selected action and hand family, individual cells and the three
/// largest weighted differences. An optional matched second spot adds a
/// difference grid with both profile labels visible. The grid is always
/// pinch/pan zoomable (brief §8): cells are never the only touch path.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../packs/classes.dart';
import '../packs/labels.dart';
import '../packs/pack.dart';
import 'grid_score.dart';

/// Stable action colours (spec §4: stable action colours with text or
/// patterns; every dialog and legend names the action explicitly).
const Color kMatrixFold = Color(0xFF52647A);
const Color kMatrixCheck = Color(0xFF8A97A8);
const Color kMatrixCall = Color(0xFF63D995);
const Color kMatrixComplete = Color(0xFFFFD666);
const Color kMatrixRaise = Color(0xFFFF944D);
const Color kMatrixAllIn = Color(0xFFE57368);
const Color kMatrixSurface = Color(0xFF101820);
const Color kMatrixRaised = Color(0xFF192630);
const Color kMatrixHighlight = Color(0xFFF2B33D);
const Color _matrixPositive = Color(0xFF63E6BE);

Color actionColor(String id) => switch (id) {
  'fold' => kMatrixFold,
  'check' => kMatrixCheck,
  'call' => kMatrixCall,
  'complete' => kMatrixComplete,
  'raise' => kMatrixRaise,
  'allIn' => kMatrixAllIn,
  _ => kMatrixFold,
};

/// Brush presets for the paint brush: arbitrary 100% splits of one action.
const List<double> kBrushValues = <double>[0.0, 0.25, 0.5, 0.75, 1.0];

enum _View { grid, list, diff }

/// The 13x13 matrix and reconstruction editor for one imported spot.
class StudyMatrix extends StatefulWidget {
  const StudyMatrix({
    super.key,
    required this.pack,
    required this.spot,
    this.hand,
    this.reconstruct = false,
    this.otherPack,
    this.otherSpot,
    this.onSave,
    this.previous,
    this.onPractise,
    this.compact = false,
    this.showAppBar = true,
  });

  final Pack pack;
  final Spot spot;

  /// Hand highlighted in reference mode (inspector target).
  final String? hand;

  /// Start directly in reconstruction mode.
  final bool reconstruct;

  /// Optional matched spot for the difference grid (spec §4).
  final Pack? otherPack;
  final Spot? otherSpot;

  /// Called once with the complete submitted grid for persistence.
  final Future<void> Function(Map<String, List<double>>)? onSave;

  /// A previously submitted grid: starts as a read-only result.
  final Map<String, List<double>>? previous;

  /// Launches a practice set from the three largest weighted differences.
  final void Function(List<String>)? onPractise;

  /// Drill range view: keep the grid, tap detail and a compact action color
  /// key, but drop the browse-only view switch and gesture help.
  final bool compact;

  /// Set false when [RangeExplorer] supplies the route chrome and title.
  final bool showAppBar;

  @override
  State<StudyMatrix> createState() => _StudyMatrixState();
}

class _StudyMatrixState extends State<StudyMatrix> {
  late Map<String, List<double>> _answers;
  final List<Map<String, List<double>>> _undoStack = [];
  GridResult? _result;
  _View _view = _View.grid;
  double _brush = 1.0;
  late int _paintAction;
  late int _baselineAction;
  late int _reportAction;

  // Drag-painting stroke bookkeeping.
  bool _strokeActive = false;
  bool _strokeChanged = false;
  final GlobalKey _gridKey = GlobalKey();

  static const double _gutter = 26.0;
  static const double _headerHeight = 20.0;

  @override
  void initState() {
    super.initState();
    _baselineAction = baselineActionIndex(widget.spot);
    // RFI paints the opening action by default; other spots start on the
    // baseline action.
    final raise = widget.spot.actions.indexWhere((a) => a.$1 == 'raise');
    _paintAction = raise >= 0 ? raise : _baselineAction;
    _reportAction = _paintAction;
    final previous = widget.previous;
    if (previous != null) {
      _answers = _copy(previous);
      _result = scoreGrid(widget.spot, _answers);
      _view = _View.grid;
    } else {
      _answers = {};
    }
  }

  bool get _locked => _result != null;

  /// Reconstruction editing runs until a submitted result locks the grid.
  bool get _editing => widget.reconstruct && !_locked;

  static Map<String, List<double>> _copy(Map<String, List<double>> src) => {
    for (final e in src.entries) e.key: List<double>.of(e.value),
  };

  List<double> get _baseline =>
      List<double>.filled(widget.spot.actions.length, 0)
        ..[_baselineAction] = 1.0;

  List<double> _vector(String name) => _answers[name] ?? _baseline;

  /// The complete submitted grid: every available and reachable cell carries
  /// its full action vector (baseline where untouched).
  Map<String, List<double>> _completeAnswers() {
    final out = <String, List<double>>{};
    for (final String name in handNames) {
      final Strategy? hand = widget.spot.hands[name];
      if (hand == null || !hand.reachable) continue;
      out[name] = List<double>.of(_vector(name));
    }
    return out;
  }

  // ---- Undo / clear ----------------------------------------------------------

  void _pushUndo() {
    _undoStack.add(_copy(_answers));
    if (_undoStack.length > 64) _undoStack.removeAt(0);
  }

  void _undo() {
    if (_undoStack.isEmpty || _locked) return;
    setState(() => _answers = _undoStack.removeLast());
  }

  Future<void> _clear() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kMatrixRaised,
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
      _answers = {};
    });
  }

  // ---- Painting (reconstruct) -------------------------------------------------

  /// Paints [_brush] into [_paintAction]; the remaining mass is distributed
  /// equally over the other actions so every cell sums to 100%.
  void _paint(String name, {bool forStroke = false}) {
    if (!_editing) return;
    final Strategy? hand = widget.spot.hands[name];
    if (hand == null || !hand.reachable) return;
    final int n = widget.spot.actions.length;
    final double v = _brush.clamp(0.0, 1.0);
    final List<double> q = List<double>.filled(n, 0);
    q[_paintAction] = n == 1 ? 1 : v;
    if (n > 1) {
      final double rest = (1.0 - v) / (n - 1);
      for (int k = 0; k < n; k++) {
        if (k != _paintAction) q[k] = rest;
      }
    }
    _answers[name] = q;
    if (forStroke) _strokeChanged = true;
    setState(() {});
  }

  void _paintAtGlobal(Offset globalPosition) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final Offset local = box.globalToLocal(globalPosition);
    final double cellWidth = (box.size.width - _gutter) / 13;
    final double cellHeight = (box.size.height - _headerHeight) / 13;
    final int col = ((local.dx - _gutter) / cellWidth).floor();
    final int row = ((local.dy - _headerHeight) / cellHeight).floor();
    if (row < 0 || row > 12 || col < 0 || col > 12) return;
    _paint(handNames[row * 13 + col], forStroke: true);
  }

  void _onStrokeStart(Offset globalPosition) {
    if (_strokeActive) return;
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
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
      _undoStack.removeLast();
    }
  }

  /// Cycle one cell's painted action through the brush presets (list view).
  void _cycle(String name) {
    if (!_editing) return;
    final double current = _vector(name)[_paintAction];
    final double next = kBrushValues.firstWhere(
      (v) => v > current + 1e-9,
      orElse: () => 0.0,
    );
    _pushUndo();
    _brush = next;
    _paint(name);
  }

  /// Arbitrary split editor: sliders per action. Apply stays disabled until
  /// the sliders sum to exactly 100% (spec §5: require 100% per cell) and
  /// the reference is never revealed before submission (spec §4).
  Future<void> _editSplit(String name) async {
    if (!_editing) return;
    final int n = widget.spot.actions.length;
    final List<int> values = [
      for (final double v in _vector(name)) (v * 100).round(),
    ];
    final bool? apply = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final int total = values.fold(0, (a, b) => a + b);
          return AlertDialog(
            scrollable: true,
            backgroundColor: kMatrixRaised,
            title: Text('$name • ${comboCount(name)} combos'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int k = 0; k < n; k++)
                  Row(
                    children: [
                      SizedBox(
                        width: 110,
                        child: Text(
                          choiceLabel(widget.spot, k, widget.pack.stackMbb),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          key: ValueKey('splitSlider_$k'),
                          min: 0,
                          max: 100,
                          divisions: 100,
                          value: values[k].toDouble(),
                          label: '${values[k]}%',
                          onChanged: (double v) =>
                              setDialogState(() => values[k] = v.round()),
                        ),
                      ),
                      SizedBox(
                        width: 44,
                        child: Text('${values[k]}%', textAlign: TextAlign.end),
                      ),
                    ],
                  ),
                Text(
                  'Total $total%',
                  key: const ValueKey('splitTotal'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: total == 100 ? _matrixPositive : kMatrixAllIn,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('splitApply'),
                onPressed: total == 100
                    ? () => Navigator.of(context).pop(true)
                    : null,
                child: const Text('Apply'),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || apply != true) return;
    setState(() {
      _pushUndo();
      _answers[name] = _normalise(values);
    });
  }

  static List<double> _normalise(List<int> percent) {
    final int total = percent.fold(0, (a, b) => a + b);
    if (total == 0) {
      return List<double>.filled(percent.length, 0);
    }
    final List<double> out = [for (final int p in percent) p / total];
    // Correct rounding drift on the largest weight.
    final double residual = 1.0 - out.fold(0.0, (a, b) => a + b);
    if (residual != 0) {
      int largest = 0;
      for (int k = 1; k < out.length; k++) {
        if (out[k] > out[largest]) largest = k;
      }
      out[largest] += residual;
    }
    return out;
  }

  // ---- Submit -----------------------------------------------------------------

  bool _saving = false;
  String? _saveError;

  /// Submit: persist the complete grid through [StudyMatrix.onSave] first.
  /// A failed save keeps the grid editable and reports the error so the
  /// player can retry (spec §4: preserve the work across interruption).
  Future<void> _submit() async {
    if (_saving || !_editing) return;
    final Map<String, List<double>> map = _completeAnswers();
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final result = scoreGrid(widget.spot, map);
      await widget.onSave?.call(map);
      if (!mounted) return;
      setState(() {
        _answers = map;
        _result = result;
        _saving = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = 'Could not save the drawing: $error';
      });
    }
  }

  void _retry() {
    setState(() {
      _answers = {};
      _result = null;
      _saveError = null;
      _undoStack.clear();
    });
  }

  // ---- Reference detail dialog --------------------------------------------------

  void _showHandDetails(String name) {
    final Strategy? hand = widget.spot.hands[name];
    final other = widget.otherSpot?.hands[name];
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        backgroundColor: kMatrixRaised,
        title: Text('$name • ${comboCount(name)} combos'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hand == null)
              const Text('No data for this hand (unavailable).')
            else if (!hand.reachable)
              const Text('Unreachable at this spot.')
            else ...[
              if (_view == _View.diff)
                Text(
                  'A · ${preflopSpotLabel(widget.spot)} · ${bb(widget.pack.stackMbb)}',
                ),
              for (int k = 0; k < widget.spot.actions.length; k++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '${choiceLabel(widget.spot, k, widget.pack.stackMbb)} '
                    '${percentage(hand.p[k])}'
                    '${hand.evBb == null ? '' : ' • EV ${hand.evBb![k].toStringAsFixed(2)} BB'}',
                  ),
                ),
              if (hand.reach != null)
                Text(
                  'Reach ${percentage(hand.reach!)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (_view == _View.diff && widget.otherPack != null) ...[
                Text(
                  'B · ${preflopSpotLabel(widget.otherSpot!)} · ${bb(widget.otherPack!.stackMbb)}',
                ),
                if (other == null || !other.reachable)
                  const Text('Comparison unavailable')
                else
                  for (final (k, p) in other.p.indexed)
                    Text(
                      '${choiceLabel(widget.otherSpot!, k, widget.otherPack!.stackMbb)} '
                      '${percentage(p)} · B − A: ${p > hand.p[k] ? "+" : ""}'
                      '${((p - hand.p[k]) * 100).toStringAsFixed(2)} pp',
                    ),
              ],
            ],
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
    double cell = math.max(
      4.0,
      math.min(
        (constraints.maxWidth - _gutter) / 13,
        (constraints.maxHeight - _headerHeight) / 13,
      ),
    );
    // Editing cells carry the 48dp tap floor so a mis-tap cannot easily hit
    // the wrong hand. The grid grows past a phone viewport in that mode, so
    // the zoom viewer stays available and allows zooming out to reach every
    // cell (pinch zooms, single-finger drag paints).
    if (_editing) cell = math.max(cell, kMinInteractiveDimension);
    final labelStyle = Theme.of(context).textTheme.labelSmall;
    // Follow the actual cell, not both ranks on each axis. AKo and AKs
    // occupy opposite sides of the diagonal.
    final hero = handNames.indexOf(widget.hand ?? '');
    final heroStyle = labelStyle?.copyWith(
      color: Colors.white,
      fontWeight: FontWeight.w800,
      decoration: TextDecoration.underline,
      decorationColor: kMatrixHighlight,
    );
    final Widget grid = Column(
      key: _gridKey,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: _headerHeight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: _gutter),
              for (int c = 0; c < 13; c++)
                SizedBox(
                  width: cell,
                  child: Text(
                    ranks[c],
                    textAlign: TextAlign.center,
                    style: hero >= 0 && c == hero % 13 ? heroStyle : labelStyle,
                  ),
                ),
            ],
          ),
        ),
        for (int r = 0; r < 13; r++)
          SizedBox(
            height: cell,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: _gutter,
                  child: Center(
                    child: Text(
                      ranks[r],
                      style: hero >= 0 && r == hero ~/ 13
                          ? heroStyle
                          : labelStyle,
                    ),
                  ),
                ),
                for (int c = 0; c < 13; c++) _cell(handNames[r * 13 + c], cell),
              ],
            ),
          ),
      ],
    );
    final Widget painted = GestureDetector(
      dragStartBehavior: DragStartBehavior.down,
      onPanStart: _editing ? (d) => _onStrokeStart(d.globalPosition) : null,
      onPanUpdate: _editing ? _onStrokeUpdate : null,
      onPanEnd: _editing ? (_) => _onStrokeEnd() : null,
      onPanCancel: _editing ? _onStrokeEnd : null,
      child: grid,
    );
    // Brief §8: the grid is always pinch/pan zoomable, so cells are never
    // the only touch path. Edit mode keeps its own zoom/pan behaviour.
    return InteractiveViewer(
      minScale: _editing ? 0.5 : 1,
      maxScale: 3.5,
      panEnabled: !_editing,
      // The edit-mode grid exceeds a phone viewport: let it size to its
      // natural content (clipped) and allow zooming out to see it all.
      constrained: !_editing,
      child: Center(child: painted),
    );
  }

  Widget _nameChip(String name, double cell, List<double>? shares) {
    // On mostly solid cells the action colour is the information. Don't
    // cover it with a dark label. A backing is only needed across a split.
    final solid = shares?.indexWhere((p) => p >= .90) ?? -1;
    final ink = solid < 0
        ? Colors.white
        : _onBand(actionColor(widget.spot.actions[solid].$1));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: solid >= 0
          ? null
          : BoxDecoration(
              color: kMatrixSurface.withValues(alpha: 0.90),
              borderRadius: BorderRadius.circular(3),
            ),
      child: Text(
        name,
        style: TextStyle(
          // The chip always sits inside a FittedBox that rescales it to the
          // cell, so this floor only keeps the label proportions sane; zoom
          // and the detail dialog carry readability and the exact values.
          fontSize: (cell * 0.34).clamp(11.0, 12.0),
          fontWeight: FontWeight.w700,
          color: ink,
          height: 1.1,
        ),
      ),
    );
  }

  Widget _cell(String name, double cell) {
    final bool highlighted =
        !_editing && widget.hand != null && widget.hand == name;
    final frame = highlighted ? math.min(3.5, cell * .14) : 0.0;
    Widget child;
    if (_view == _View.diff && widget.otherSpot != null) {
      child = _diffCell(name, cell);
    } else if (!_editing) {
      // Reference bands (also shown for a read-only previous result).
      final hand = widget.spot.hands[name];
      child = Semantics(
        button: true,
        label: _cellLabel(name),
        child: GestureDetector(
          key: ValueKey('cell_$name'),
          onTap: () => _showHandDetails(name),
          child: Stack(
            children: [
              Positioned.fill(child: _bands(name)),
              Center(
                child: Padding(
                  padding: EdgeInsets.all(frame),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _nameChip(
                      name,
                      cell,
                      hand?.reachable == true ? hand!.p : null,
                    ),
                  ),
                ),
              ),
              if (highlighted)
                Positioned.fill(
                  key: ValueKey('hero_highlight_$name'),
                  child: IgnorePointer(
                    child: Stack(
                      children: [
                        // Dark outer edge keeps the marker readable on light
                        // action bands; the white core is the high-contrast
                        // hand frame (QA: gold-on-gold call cells were weak).
                        Positioned.fill(
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: kMatrixSurface,
                                width: frame,
                              ),
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: Container(
                            margin: EdgeInsets.all(frame * .3),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: Colors.white,
                                width: frame * .7,
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    } else {
      // Painted user split.
      final List<double> q = _vector(name);
      final Strategy? hand = widget.spot.hands[name];
      final bool unavailable = hand == null || !hand.reachable;
      child = Semantics(
        button: true,
        label: _cellLabel(name),
        child: GestureDetector(
          key: ValueKey('cell_$name'),
          onTap: unavailable ? null : () => _editSplit(name),
          child: Stack(
            children: [
              Positioned.fill(child: _userBands(q, unavailable)),
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _nameChip(name, cell, unavailable ? null : q),
                ),
              ),
              if (!unavailable && q[_paintAction] > 0 && q[_paintAction] < 1)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Text(
                    '${(q[_paintAction] * 100).round()}%',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: (cell * 0.30).clamp(9.0, 10.0),
                      fontWeight: FontWeight.w700,
                      // Legible on whatever band sits under the label.
                      color: _onBand(_bottomBand(q)),
                      height: 1.1,
                    ),
                  ),
                ),
            ],
          ),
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

  Widget _bands(String name) {
    final Strategy? hand = widget.spot.hands[name];
    if (hand == null) {
      return Container(
        margin: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: kMatrixFold.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: kMatrixSurface),
        ),
        child: const Center(
          child: Icon(Icons.help_outline, size: 10, color: Colors.white38),
        ),
      );
    }
    if (!hand.reachable) {
      return Container(
        margin: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: kMatrixSurface,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Colors.white24),
        ),
        child: const Center(
          child: Icon(Icons.block, size: 10, color: Colors.white38),
        ),
      );
    }
    return _stackBands(hand.p);
  }

  Widget _userBands(List<double> q, bool unavailable) {
    if (unavailable) return _bands('');
    return _stackBands(q);
  }

  Widget _stackBands(List<double> p) {
    return Container(
      margin: const EdgeInsets.all(.65),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(3)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int k = 0; k < p.length; k++)
            if (p[k] >= kFrequencyEpsilon)
              Expanded(
                flex: math.max(1, (p[k] * 1000).round()),
                child: ColoredBox(
                  color: actionColor(widget.spot.actions[k].$1),
                ),
              ),
        ],
      ),
    );
  }

  /// The colour painted under the bottom percentage label: the last
  /// non-zero action slice of the stacked bands.
  Color _bottomBand(List<double> q) {
    for (int k = q.length - 1; k >= 0; k--) {
      if (q[k] > 0) return actionColor(widget.spot.actions[k].$1);
    }
    return kMatrixSurface;
  }

  /// Text colour with at least 4.5:1 contrast over a painted band: white on
  /// dark bands (e.g. the slate fold colour), the dark surface on light ones.
  static Color _onBand(Color band) =>
      _luminance(band) < 0.179 ? Colors.white : kMatrixSurface;

  /// WCAG relative luminance (0..1) of [color].
  static double _luminance(Color color) {
    double channel(double v) => v <= 0.03928
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * channel(color.r) +
        0.7152 * channel(color.g) +
        0.0722 * channel(color.b);
  }

  /// Screen-reader label for a grid cell: the hand name plus its split, so
  /// the colour-only grid stays usable without sight (spec §4). The list
  /// view keeps its own plain rows.
  String _cellLabel(String name) {
    final Strategy? hand = widget.spot.hands[name];
    if (hand == null || !hand.reachable) return '$name unavailable';
    if (_view == _View.diff && widget.otherSpot != null) {
      final Strategy? other = widget.otherSpot!.hands[name];
      if (other == null || !other.reachable) {
        return '$name comparison unavailable';
      }
      final double delta = other.p[_paintAction] - hand.p[_paintAction];
      return delta == 0
          ? '$name, no difference'
          : '$name, ${delta > 0 ? 'higher' : 'lower'} in B by '
                '${(delta * 100).abs().round()} points';
    }
    final List<double> p = _editing ? _vector(name) : hand.p;
    final List<String> parts = [
      for (int k = 0; k < widget.spot.actions.length; k++)
        if (p[k] > 0)
          '${actionLabel(widget.spot.actions[k])} ${percentage(p[k])}',
    ];
    return '$name, ${parts.join(', ')}';
  }

  Widget _diffCell(String name, double cell) {
    final Strategy? a = widget.spot.hands[name];
    final Strategy? b = widget.otherSpot!.hands[name];
    if (a == null || b == null || !a.reachable || !b.reachable) {
      return Tooltip(
        message: '$name · comparison unavailable',
        child: const Center(child: Icon(Icons.block, size: 12)),
      );
    }
    final double delta = b.p[_paintAction] - a.p[_paintAction];
    final Color color = delta > 0
        ? _matrixPositive.withValues(
            alpha: (0.25 + 0.75 * delta.abs()).clamp(0, 1),
          )
        : delta < 0
        ? kMatrixAllIn.withValues(
            alpha: (0.25 + 0.75 * delta.abs()).clamp(0, 1),
          )
        : kMatrixSurface;
    return Semantics(
      button: true,
      label: _cellLabel(name),
      child: GestureDetector(
        key: ValueKey('cell_$name'),
        onTap: () => _showHandDetails(name),
        child: Stack(
          children: [
            Positioned.fill(
              child: Container(
                margin: const EdgeInsets.all(1),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: kMatrixSurface),
                ),
              ),
            ),
            Center(
              child: FittedBox(
                child: Text(
                  delta == 0
                      ? name
                      : '$name\n${delta > 0 ? '+' : ''}${(delta * 100).round()}pp',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: (cell * 0.28).clamp(8.0, 9.0),
                    fontWeight: FontWeight.w700,
                    // Pick the text colour from the blended band luminance:
                    // white on dark low-alpha fills, dark on bright raises.
                    color: _onBand(Color.alphaBlend(color, kMatrixSurface)),
                    height: 1.1,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _legend() {
    Widget swatch(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
    return Wrap(
      key: widget.compact ? const ValueKey('compact-legend') : null,
      spacing: 12,
      runSpacing: 4,
      children: [
        for (final (int index, (String, int?) action)
            in widget.spot.actions.indexed)
          swatch(
            actionColor(action.$1),
            choiceLabel(widget.spot, index, widget.pack.stackMbb),
          ),
        if (_view == _View.diff) ...[
          swatch(_matrixPositive, 'B higher'),
          swatch(kMatrixAllIn, 'B lower'),
        ],
      ],
    );
  }

  // ---- List view (accessible editor) -------------------------------------------

  Widget _list() {
    return ListView.builder(
      itemCount: handNames.length,
      itemBuilder: (context, index) {
        final String name = handNames[index];
        final Strategy? hand = widget.spot.hands[name];
        final double user = _editing ? _vector(name)[_paintAction] : 0;
        return ListTile(
          key: ValueKey('row_$name'),
          dense: true,
          title: Text(name),
          subtitle: Text(
            '${comboCount(name)} combos'
            '${hand == null ? ' • unavailable' : ''}'
            '${hand != null && !hand.reachable ? ' • unreachable' : ''}',
          ),
          onTap: _editing
              ? (hand != null && hand.reachable ? () => _editSplit(name) : null)
              : () => _showHandDetails(name),
          trailing: _editing
              ? TextButton(
                  key: ValueKey('cycle_$name'),
                  onPressed: hand != null && hand.reachable
                      ? () => _cycle(name)
                      : null,
                  // >=48dp touch target for the cycle control.
                  style: TextButton.styleFrom(
                    minimumSize: const Size(
                      kMinInteractiveDimension,
                      kMinInteractiveDimension,
                    ),
                  ),
                  child: Text('${(user * 100).round()}%'),
                )
              : Text(
                  hand == null || !hand.reachable
                      ? '—'
                      : percentage(hand.p[_paintAction]),
                ),
        );
      },
    );
  }

  // ---- Results (locked after submit or previous) --------------------------------

  Widget _resultView() {
    final GridResult result = _result!;
    final ActionBreakdown breakdown = result.byAction[_reportAction];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      children: [
        Text(
          'Score ${result.score.toStringAsFixed(1)} • boundary '
          '${result.boundaryScore?.toStringAsFixed(1) ?? 'n/a'} • '
          'coverage ${result.scoredClasses}/${result.totalClasses}'
          '${result.weightedByReach ? '' : ' • combo-weighted fallback (reach unavailable)'}',
          key: const ValueKey('scoreLine'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 8),
        if (widget.spot.actions.length > 1) ...[
          DropdownButtonFormField<int>(
            key: const ValueKey('reportAction'),
            decoration: const InputDecoration(labelText: 'Report action'),
            initialValue: _reportAction,
            items: [
              for (int k = 0; k < widget.spot.actions.length; k++)
                DropdownMenuItem<int>(
                  value: k,
                  child: Text(
                    choiceLabel(widget.spot, k, widget.pack.stackMbb),
                  ),
                ),
            ],
            onChanged: (int? v) => setState(() => _reportAction = v ?? 0),
          ),
          const SizedBox(height: 8),
        ],
        Text(
          '${breakdown.actionId}: extra ${breakdown.extraCombos.toStringAsFixed(1)} '
          '• missed ${breakdown.missedCombos.toStringAsFixed(1)} combos',
          key: const ValueKey('breakdownLine'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        for (final String family in kReportFamilies)
          Text(
            '$family: extra ${breakdown.byFamily[family]!.$1.toStringAsFixed(1)}, '
            'missed ${breakdown.byFamily[family]!.$2.toStringAsFixed(1)}',
            key: ValueKey('familyRow_$family'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const SizedBox(height: 8),
        if (widget.onPractise != null && result.differences.isNotEmpty)
          OutlinedButton.icon(
            key: const ValueKey('practiseButton'),
            onPressed: () => widget.onPractise!(result.differences),
            icon: const Icon(Icons.refresh),
            label: const Text('Practise these hands'),
          ),
        if (result.scoredClasses == 0)
          const Text('No reachable rows to score.')
        else if (result.cells.isEmpty)
          const Text('Grid matched the reference exactly.')
        else ...[
          Text(
            'Individual cells',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final (index, c) in result.cells.indexed)
            Text(
              '${c.hand}: ${choiceLabel(widget.spot, c.actionIndex, widget.pack.stackMbb)} '
              '${percentage(c.user)} vs ${percentage(c.reference)}',
              key: ValueKey('cellDiff_${c.hand}'),
              style: index < 3
                  ? Theme.of(context).textTheme.titleSmall
                  : Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ],
    );
  }

  // ---- Build ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // Brief §8: the heading is the friendly spot label only — no pack id,
    // no node key. The chart identity lives on the Ranges tab header.
    final String title = preflopSpotLabel(widget.spot);
    return Scaffold(
      appBar: widget.showAppBar
          ? AppBar(
              title: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            )
          : null,
      body: SafeArea(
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
                      if (_view == _View.diff && widget.otherPack != null)
                        Text(
                          'A: ${preflopSpotLabel(widget.spot)} '
                          '· ${bb(widget.pack.stackMbb)}\n'
                          'B: ${preflopSpotLabel(widget.otherSpot!)} '
                          '· ${bb(widget.otherPack!.stackMbb)}',
                          key: const ValueKey('diffLabels'),
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      if (widget.compact) Center(child: _legend()),
                      if (!_locked && !widget.compact) ...[
                        // Wrap keeps the view switch from overflowing on
                        // narrow windows with scaled text.
                        Wrap(
                          key: const ValueKey('viewToggle'),
                          children: [
                            SegmentedButton<_View>(
                              segments: [
                                const ButtonSegment(
                                  value: _View.grid,
                                  label: Text('Grid'),
                                ),
                                const ButtonSegment(
                                  value: _View.list,
                                  label: Text('List'),
                                ),
                                if (widget.otherSpot != null && !_editing)
                                  const ButtonSegment(
                                    value: _View.diff,
                                    label: Text('Diff'),
                                  ),
                              ],
                              selected: {_view},
                              showSelectedIcon: false,
                              onSelectionChanged: (s) =>
                                  setState(() => _view = s.first),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (_editing)
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              SegmentedButton<double>(
                                segments: [
                                  for (final double v in kBrushValues)
                                    ButtonSegment(
                                      value: v,
                                      label: Text('${(v * 100).round()}'),
                                    ),
                                ],
                                selected: {_brush},
                                showSelectedIcon: false,
                                onSelectionChanged: (s) =>
                                    setState(() => _brush = s.first),
                              ),
                              // >=48dp touch strips for the action pickers.
                              SizedBox(
                                height: kMinInteractiveDimension,
                                child: PopupMenuButton<int>(
                                  key: const ValueKey('paintAction'),
                                  tooltip: 'Painted action',
                                  onSelected: (int v) =>
                                      setState(() => _paintAction = v),
                                  itemBuilder: (BuildContext context) => [
                                    for (
                                      int k = 0;
                                      k < widget.spot.actions.length;
                                      k++
                                    )
                                      PopupMenuItem<int>(
                                        value: k,
                                        child: Text(
                                          choiceLabel(
                                            widget.spot,
                                            k,
                                            widget.pack.stackMbb,
                                          ),
                                        ),
                                      ),
                                  ],
                                  child: Center(
                                    child: Chip(
                                      label: Text(
                                        actionLabel(
                                          widget.spot.actions[_paintAction],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (widget.spot.actions.length > 1)
                                SizedBox(
                                  height: kMinInteractiveDimension,
                                  child: PopupMenuButton<int>(
                                    key: const ValueKey('baselineAction'),
                                    tooltip: 'Baseline action',
                                    onSelected: (int v) =>
                                        setState(() => _baselineAction = v),
                                    itemBuilder: (BuildContext context) => [
                                      for (
                                        int k = 0;
                                        k < widget.spot.actions.length;
                                        k++
                                      )
                                        PopupMenuItem<int>(
                                          value: k,
                                          child: Text(
                                            'Start: ${choiceLabel(widget.spot, k, widget.pack.stackMbb)}',
                                          ),
                                        ),
                                    ],
                                    child: Center(
                                      child: Chip(
                                        label: Text(
                                          'Start: ${actionLabel(widget.spot.actions[_baselineAction])}',
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              IconButton(
                                key: const ValueKey('undoButton'),
                                tooltip: 'Undo',
                                onPressed: _undoStack.isEmpty ? null : _undo,
                                icon: const Icon(Icons.undo),
                              ),
                              IconButton(
                                key: const ValueKey('clearButton'),
                                tooltip: 'Clear',
                                onPressed: _clear,
                                icon: const Icon(Icons.layers_clear),
                              ),
                            ],
                          ),
                        const SizedBox(height: 4),
                        if (_view != _View.list) _legend(),
                        if (!_editing && _view != _View.grid)
                          DropdownButton<int>(
                            value: _paintAction,
                            isExpanded: true,
                            items: [
                              for (
                                int i = 0;
                                i < widget.spot.actions.length;
                                i++
                              )
                                DropdownMenuItem(
                                  value: i,
                                  child: Text(
                                    '${_view == _View.diff ? "B − A · " : ""}${choiceLabel(widget.spot, i, widget.pack.stackMbb)}',
                                  ),
                                ),
                            ],
                            onChanged: (v) => setState(() => _paintAction = v!),
                          ),
                        // One hint line makes the view switch and the
                        // zoom/pan gesture discoverable without a tour.
                        Text(
                          _editing
                              ? (_view == _View.grid
                                    ? 'Drag paints the selected action · '
                                          'pinch to zoom'
                                    : 'Tap a percentage to cycle the painted '
                                          'action; tap the row for an exact '
                                          'split.')
                              : (_view == _View.list
                                    ? 'Tap a row for exact values and combos.'
                                    : 'Tap a cell for exact values · pinch to '
                                          'zoom, drag to pan'),
                          key: const ValueKey('view-hint'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: _locked
                      ? _resultView()
                      : _view != _View.list
                      ? LayoutBuilder(builder: (context, c) => _grid(c))
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: _list(),
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_saveError != null)
                        Text(
                          _saveError!,
                          key: const ValueKey('saveError'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: kMatrixAllIn),
                        ),
                      Row(
                        children: [
                          const Spacer(),
                          if (_locked && widget.previous == null)
                            OutlinedButton(
                              key: const ValueKey('retryButton'),
                              onPressed: _retry,
                              child: const Text('Retry'),
                            ),
                          if (_editing)
                            FilledButton(
                              key: const ValueKey('submitButton'),
                              onPressed: _saving ? null : _submit,
                              child: Text(_saving ? 'Saving…' : 'Submit'),
                            ),
                        ],
                      ),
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
