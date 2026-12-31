/// Milestone 4 (spec §6A.B "Teach with contrasts", §6A.C): the contrast
/// drill. Pure, testable pair selection and grading plus the pushed Material
/// 3 route [ContrastDrill].
///
/// Pair sources (spec §6B "Change one variable"):
/// - matched spots through [matches]: depth and position contrasts between
///   rigorously comparable profiles. Only demo or verified profiles are ever
///   offered, and demo never mixes with verified (spec §1, §7); anything not
///   strictly comparable stays hidden.
/// - nearby hand contrasts within one node through [neighbour] (spec §6A.B
///   nearest hand): the engine's nearest eligible class, same node.
///
/// Drill contract (spec §6A.B "Predict first"): the user submits both sides'
/// dominant action plus one prediction — which side raises more, or whether
/// the dominant action changes — before either reveal. Grading compares the
/// actual vectors; ties count within the stated rounding precision (whole
/// percentage points, the precision the §6C templates display). Signed
/// percentage-point deltas are shown for every modeled action with both side
/// labels; EV is shown only when the pack provides it and is never inferred
/// from frequency. Completed attempts are saved through [StudyStore.saveSetting]
/// under `contrast:<pack.key>:<time>` with both revision refs, evidence and
/// status — separately from ordinary session stats — and a per-pack index
/// setting allows revisiting previous pairs.
library;

import 'package:flutter/material.dart';

import '../packs/catalog.dart';
import '../packs/labels.dart';
import '../packs/pack.dart';
import 'engine.dart' show neighbour;
import 'feedback.dart' show splitText;
import 'match.dart';
import 'store.dart';
import 'types.dart' show Json;

// ---- pure contrast selection and grading ------------------------------------

/// The comparison kinds (spec §6B: change one variable; §6A.B nearest hand).
enum ContrastKind { hand, position, depth }

/// The prediction question for a pair (spec §6A.B predict first): compare
/// raise frequencies when both sides model a raise, otherwise ask whether the
/// dominant action changes.
enum ContrastPrediction { raises, changes }

/// The documented rounding precision for tie grading (spec §6A.B: "Use ties
/// within stated rounding precision"): whole percentage points, the precision
/// the §6C templates display. Takes percentage-point values (e.g. 40.4).
int roundedPercent(double percentagePoints) => percentagePoints.round();

/// True when two percentage-point frequencies tie at the stated rounding
/// precision: equal when rounded to whole percentage points.
bool isTie(double a, double b) => roundedPercent(a) == roundedPercent(b);

/// True when [spot] models a raise action.
bool modelsRaise(Spot spot) =>
    spot.actions.indexWhere((action) => action.$1 == 'raise') >= 0;

/// The dominant action of a probability vector: the largest weight, lowest
/// index on ties (the engine's convention).
int dominantAction(List<double> p) {
  var best = 0;
  for (var i = 1; i < p.length; i++) {
    if (p[i] > p[best]) best = i;
  }
  return best;
}

/// This checks data class, not authorization. Only catalog Profile.verified
/// determines eligibility; the pack's own status is never evidence.
bool comparable(Pack a, Pack b) => a.demo == b.demo;

/// Spec §1/§7: only demo or verified profiles are offered, matching the
/// current pack's status class so demo never mixes with verified.
bool comparableProfile(Pack pack, Profile profile) =>
    profile.demo == pack.demo && (profile.demo || profile.verified);

/// A selected comparison pair (spec §6B, §6A.B). For [ContrastKind.hand] both
/// spots are the same node with two hands; for position and depth the same
/// hand appears at two strictly comparable spots. Invalid pairs never exist:
/// selection returns null or omits them.
class ContrastPair {
  const ContrastPair({
    required this.kind,
    required this.spotA,
    required this.handA,
    required this.spotB,
    required this.handB,
    required this.labelA,
    required this.labelB,
    required this.sideA,
    required this.sideB,
  });

  final ContrastKind kind;
  final Spot spotA, spotB;
  final String handA, handB;

  /// Side labels for the drill header and the saved record: hand names for
  /// hand contrasts, 'profile key + node id' for position/depth contrasts.
  final String labelA, labelB;

  /// Compact side labels for prediction buttons: hand names, '100 BB'/'200 BB'
  /// for depth, node ids for position.
  final String sideA, sideB;

  Strategy get strategyA => spotA.hands[handA]!;
  Strategy get strategyB => spotB.hands[handB]!;

  /// The prediction question this pair asks (spec §6A.B).
  ContrastPrediction get prediction => modelsRaise(spotA) && modelsRaise(spotB)
      ? ContrastPrediction.raises
      : ContrastPrediction.changes;

  /// A stable identity for saving and revisiting.
  String get id => '${kind.name}:${spotA.id}/$handA:${spotB.id}/$handB';

  /// Signed percentage-point changes A -> B in action order (match.dart,
  /// spec §6F worked example: +25 percentage points).
  List<double> get deltaPp => deltas(strategyA, strategyB);
}

/// Hand contrast for [hand] at [spot] (spec §6A.B nearest hand): the engine
/// neighbour pair within the same node. Null when no eligible class exists —
/// the pair hides (spec §6B).
ContrastPair? handPair(Spot spot, String hand) {
  final near = neighbour(spot, hand);
  if (near == null) return null;
  return ContrastPair(
    kind: ContrastKind.hand,
    spotA: spot,
    handA: hand,
    spotB: spot,
    handB: near,
    labelA: hand,
    labelB: near,
    sideA: hand,
    sideB: near,
  );
}

/// Compact side label: stack depth for depth contrasts, node id otherwise.
String _sideLabel(Pack pack, Spot spot, Contrast kind) =>
    kind == Contrast.depth ? '${pack.stackMbb ~/ 1000} BB' : spot.id;

/// Strict matched spots of [other] for [spot] (match.dart), turned into
/// depth and position pairs for every hand present and reachable on both
/// sides. Ambiguous or invalid pairs are absent.
List<ContrastPair> matchedPairs(Pack pack, Spot spot, Pack other) {
  final out = <ContrastPair>[];
  for (final t in matches(pack, spot, other)) {
    final kind = contrast(pack, spot, other, t);
    if (kind == null) continue;
    for (final entry in spot.hands.entries) {
      if (!entry.value.reachable) continue;
      final otherRow = t.hands[entry.key];
      if (otherRow == null || !otherRow.reachable) continue;
      out.add(
        ContrastPair(
          kind: kind == Contrast.depth
              ? ContrastKind.depth
              : ContrastKind.position,
          spotA: spot,
          handA: entry.key,
          spotB: t,
          handB: entry.key,
          labelA: '${pack.key} ${spot.id}',
          labelB: '${other.key} ${t.id}',
          sideA: _sideLabel(pack, spot, kind),
          sideB: _sideLabel(other, t, kind),
        ),
      );
    }
  }
  return out;
}

/// Every matched pair between [pack] and [other] of [kind] (position or
/// depth), across all spots. Empty when the profiles are not comparable.
List<ContrastPair> matchedPairList(
  Pack pack,
  Pack other, {
  ContrastKind? kind,
}) {
  if (!comparable(pack, other)) return const <ContrastPair>[];
  final out = <ContrastPair>[];
  for (final spot in pack.nodes) {
    for (final pair in matchedPairs(pack, spot, other)) {
      if (kind == null || pair.kind == kind) out.add(pair);
    }
  }
  return out;
}

/// The user's submitted answers for one pair, all submitted before either
/// reveal (spec §6A.B predict first).
class ContrastAnswer {
  const ContrastAnswer({
    required this.actionA,
    required this.actionB,
    required this.prediction,
  });

  /// The dominant action expected on each side (action index).
  final int actionA, actionB;

  /// For [ContrastPrediction.raises]: 0 = side A raises more, 1 = side B,
  /// -1 = tie within the stated rounding precision. For
  /// [ContrastPrediction.changes]: 0 = the same dominant action, 1 = a
  /// different dominant action.
  final int prediction;

  Json toJson() => {
    'actionA': actionA,
    'actionB': actionB,
    'prediction': prediction,
  };

  factory ContrastAnswer.fromJson(Json json) => ContrastAnswer(
    actionA: json['actionA'] as int,
    actionB: json['actionB'] as int,
    prediction: json['prediction'] as int,
  );
}

/// The graded outcome of one submitted answer against the underlying vectors
/// (spec §6A.B). [evDeltaBb] is null when either side has no EV — never
/// inferred, never zero (spec §6).
class ContrastGrade {
  const ContrastGrade({
    required this.actionsCorrect,
    required this.predictionCorrect,
    required this.deltasPp,
    this.raisedA,
    this.raisedB,
    this.tie = false,
    this.evDeltaBb,
  });

  final bool actionsCorrect, predictionCorrect;
  bool get correct => actionsCorrect && predictionCorrect;

  /// Signed percentage points A -> B in action order.
  final List<double> deltasPp;

  /// The raise frequencies as percentages; null when raise is not modelled.
  /// [tie] is true when they tie within the stated rounding precision.
  final double? raisedA, raisedB;
  final bool tie;

  /// Signed EV change A -> B in BB per action; null when EV is missing.
  final List<double>? evDeltaBb;

  String get status => correct ? 'correct' : 'incorrect';

  Json toJson() => {
    'actionsCorrect': actionsCorrect,
    'predictionCorrect': predictionCorrect,
    'correct': correct,
    'deltas': deltasPp,
    'raisedA': raisedA,
    'raisedB': raisedB,
    'tie': tie,
    'evDelta': evDeltaBb,
  };
}

/// Grades one submitted answer against the actual vectors (spec §6A.B): both
/// dominant actions and the prediction, with ties within the stated rounding
/// precision. EV deltas only when both sides provide EV; never inferred.
ContrastGrade gradeContrast(ContrastPair pair, ContrastAnswer answer) {
  final Strategy a = pair.strategyA;
  final Strategy b = pair.strategyB;
  final int domA = dominantAction(a.p);
  final int domB = dominantAction(b.p);
  final bool actionsCorrect =
      a.p[answer.actionA] == a.p[domA] && b.p[answer.actionB] == b.p[domB];

  final int raiseA = pair.spotA.actions.indexWhere((x) => x.$1 == 'raise');
  final int raiseB = pair.spotB.actions.indexWhere((x) => x.$1 == 'raise');
  bool predictionCorrect;
  double? raisedA, raisedB;
  var tie = false;
  if (raiseA >= 0 && raiseB >= 0) {
    double raisePercent(Spot spot, Strategy row) =>
        100 *
        spot.actions.indexed
            .where((e) => e.$2.$1 == 'raise')
            .fold(0.0, (total, e) => total + row.p[e.$1]);
    final double pa = raisePercent(pair.spotA, a);
    final double pb = raisePercent(pair.spotB, b);
    raisedA = pa;
    raisedB = pb;
    tie = isTie(pa, pb);
    predictionCorrect = switch (answer.prediction) {
      -1 => tie,
      0 => !tie && pa > pb,
      _ => !tie && pb > pa,
    };
  } else {
    // No raise modelled: the question is whether the dominant action changes.
    predictionCorrect = (answer.prediction == 0) == (domA == domB);
  }

  List<double>? evDelta;
  final List<double>? evA = a.evBb, evB = b.evBb;
  if (evA != null && evB != null && evA.length == evB.length) {
    evDelta = <double>[for (int i = 0; i < evA.length; i++) evB[i] - evA[i]];
  }
  return ContrastGrade(
    actionsCorrect: actionsCorrect,
    predictionCorrect: predictionCorrect,
    deltasPp: pair.deltaPp,
    raisedA: raisedA,
    raisedB: raisedB,
    tie: tie,
    evDeltaBb: evDelta,
  );
}

// ---- persistence (separate from ordinary session stats) ----------------------

/// Setting key for one completed contrast attempt: `contrast:<pack.key>:<time>`.
String contrastSettingKey(String packKey, int timeMs) =>
    'contrast:$packKey:$timeMs';

/// The per-pack index setting key listing saved contrast keys, most recent
/// first, so previous pairs can be revisited.
String contrastIndexKey(String packKey) => 'contrast:$packKey:index';

/// Prepend [key] to the index, dropping any earlier copy of it.
List<String> nextIndex(List<String> keys, String key) => [
  key,
  ...keys.where((k) => k != key),
];

/// The saved record for one completed attempt: both revision refs, the pair
/// descriptor, the submitted answer, the graded result, evidence references
/// and status. Reopens read-only without recomputation.
Json contrastRecord({
  required ContrastPair pair,
  required Pack pack,
  Pack? other,
  required ContrastAnswer answer,
  required ContrastGrade grade,
  required int timeMs,
  required int index,
  String status = 'answered',
}) {
  final Pack sideB = other ?? pack;
  return <String, dynamic>{
    'kind': pair.kind.name,
    'packA': pack.key,
    'revisionA': pack.revision,
    'packB': sideB.key,
    'revisionB': sideB.revision,
    'nodeA': pair.spotA.id,
    'handA': pair.handA,
    'nodeB': pair.spotB.id,
    'handB': pair.handB,
    'labelA': pair.labelA,
    'labelB': pair.labelB,
    'sideA': pair.sideA,
    'sideB': pair.sideB,
    'answer': answer.toJson(),
    'grade': grade.toJson(),
    'status': status,
    'timeMs': timeMs,
    'index': index,
    'evidence': <String>[
      'node ${pair.spotA.id}/hands/${pair.handA}/p',
      'node ${pair.spotB.id}/hands/${pair.handB}/p',
      'calc deltas(strategyA, strategyB)',
      'calc gradeContrast(pair, answer)',
    ],
  };
}

// ---- the pushed Material 3 route ---------------------------------------------

/// The contrast drill route (spec §6A.B "Predict first"): choose a pair to
/// compare (hand, position or depth — only where available), submit both
/// dominant actions plus the prediction before either reveal, then see exact
/// frequencies, signed deltas for every modeled action with both labels and
/// the verdict. Completed attempts save through [StudyStore.saveSetting]; the
/// index setting lists previous pairs for revisiting. No hints, no answer
/// leakage before submission; scroll-safe at 360 × 800 with scaled text.
class ContrastDrill extends StatefulWidget {
  const ContrastDrill({
    super.key,
    required this.pack,
    required this.profiles,
    required this.catalog,
    required this.store,
  });

  /// The active profile's pack; only demo or verified packs drill.
  final Pack pack;

  /// All installed profiles; only demo and verified ones may be compared,
  /// and demo never mixes with verified.
  final List<Profile> profiles;

  final Catalog catalog;
  final StudyStore store;

  @override
  State<ContrastDrill> createState() => _ContrastDrillState();
}

class _ContrastDrillState extends State<ContrastDrill> {
  ContrastKind _kind = ContrastKind.hand;
  String? _otherKey;
  Pack? _otherPack;
  String? _otherError;
  bool _loadingOther = false;
  String? _spotId;
  String? _hand;
  ContrastPair? _pair;
  int? _actionA, _actionB, _prediction;
  ContrastAnswer? _answer;
  ContrastGrade? _grade;
  bool _saving = false;
  List<Json> _previous = const <Json>[];
  Json? _openRecord;
  ContrastPair? _openPair;

  List<Spot> get _spots => widget.pack.nodes
      .where((s) => s.hands.values.any((h) => h.reachable))
      .toList();

  /// Hand contrasts exist only where the engine finds a neighbour; the pack
  /// is immutable, so the answer is cached once.
  late final bool _handAvailable = _spots.any(
    (s) => s.hands.entries.any(
      (e) => e.value.reachable && handPair(s, e.key) != null,
    ),
  );

  /// Paginated so a large match grid stays scroll-safe at 360 × 800.
  int _limit = 24;

  List<Profile> get _comparable =>
      widget.profiles.where((p) => comparableProfile(widget.pack, p)).toList();

  List<ContrastPair> get _matchedPairs {
    if (_kind == ContrastKind.hand || _otherPack == null) return const [];
    final approved = _comparable.map((p) => p.key).toSet();
    if (!approved.contains(widget.pack.key) ||
        !approved.contains(_otherPack!.key)) {
      return const [];
    }
    return matchedPairList(widget.pack, _otherPack!, kind: _kind);
  }

  @override
  void initState() {
    super.initState();
    if (!_handAvailable) _kind = ContrastKind.position;
    _refreshPrevious();
  }

  Future<void> _refreshPrevious() async {
    final index = await widget.store.setting(contrastIndexKey(widget.pack.key));
    final keys = _keys(index);
    final records = <Json>[];
    for (final key in keys) {
      final record = await widget.store.setting(key);
      if (_validRecord(record) && record['packA'] == widget.pack.key) {
        records.add(record);
      }
    }
    if (mounted) setState(() => _previous = records);
  }

  List<String> _keys(Json index) => index['keys'] is List
      ? (index['keys'] as List)
            .whereType<String>()
            .where((k) => k.startsWith('contrast:${widget.pack.key}:'))
            .toSet()
            .toList()
      : [];

  /// A saved record is only usable when every field the read-only view and
  /// the pair rebuild need is present and of the right type. Malformed or
  /// half-written settings are skipped, never rendered and never crash the
  /// route.
  static bool _validRecord(Json record) {
    bool str(Object? v) => v is String && v.isNotEmpty;
    final Object? answer = record['answer'];
    final Object? grade = record['grade'];
    return ContrastKind.values.any((k) => k.name == record['kind']) &&
        str(record['nodeA']) &&
        str(record['nodeB']) &&
        str(record['handA']) &&
        str(record['handB']) &&
        str(record['labelA']) &&
        str(record['labelB']) &&
        str(record['sideA']) &&
        str(record['sideB']) &&
        str(record['packB']) &&
        str(record['status']) &&
        record['timeMs'] is int &&
        record['timeMs'] >= 0 &&
        record['timeMs'] <= 253402300799999 &&
        answer is Map &&
        answer['actionA'] is int &&
        answer['actionB'] is int &&
        answer['prediction'] is int &&
        grade is Map &&
        grade['actionsCorrect'] is bool &&
        grade['predictionCorrect'] is bool &&
        grade['deltas'] is List;
  }

  Future<void> _selectCompare(String? key) async {
    setState(() {
      _otherKey = key;
      _otherPack = null;
      _loadingOther = key != null;
      _otherError = null;
      _limit = 24;
      _resetPair();
    });
    if (key == null) return;
    try {
      final pack = await widget.catalog.load(key);
      if (!mounted || key != _otherKey) return;
      setState(() {
        _otherPack = pack;
        _loadingOther = false;
      });
    } catch (error) {
      if (!mounted || key != _otherKey) return;
      setState(() {
        _otherError = '$error';
        _loadingOther = false;
      });
    }
  }

  void _resetPair() {
    setState(() {
      _pair = null;
      _answer = null;
      _grade = null;
      _actionA = null;
      _actionB = null;
      _prediction = null;
    });
  }

  void _open(ContrastPair pair) {
    setState(() {
      _pair = pair;
      _answer = null;
      _grade = null;
      _actionA = null;
      _actionB = null;
      _prediction = null;
    });
  }

  Future<void> _submit() async {
    if (_saving || _pair == null) return;
    final ContrastPair pair = _pair!;
    final ContrastAnswer answer = ContrastAnswer(
      actionA: _actionA!,
      actionB: _actionB!,
      prediction: _prediction!,
    );
    final ContrastGrade grade = gradeContrast(pair, answer);
    setState(() => _saving = true);
    try {
      final index = await widget.store.setting(
        contrastIndexKey(widget.pack.key),
      );
      final keys = _keys(index);
      // Unique time key: a frozen or repeated clock must never overwrite an
      // earlier attempt. Step the timestamp forward until the slot is free.
      int time = DateTime.now().millisecondsSinceEpoch;
      String key = contrastSettingKey(widget.pack.key, time);
      while (keys.contains(key) ||
          (await widget.store.setting(key)).isNotEmpty) {
        time++;
        key = contrastSettingKey(widget.pack.key, time);
      }
      await widget.store.saveSetting(
        key,
        contrastRecord(
          pair: pair,
          pack: widget.pack,
          other: pair.kind == ContrastKind.hand ? null : _otherPack,
          answer: answer,
          grade: grade,
          timeMs: time,
          index: keys.length,
        ),
      );
      await widget.store.saveSetting(
        contrastIndexKey(widget.pack.key),
        <String, dynamic>{'keys': nextIndex(keys, key)},
      );
      if (!mounted) return;
      setState(() {
        _answer = answer;
        _grade = grade;
        _saving = false;
      });
      _refreshPrevious();
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not save. $error')));
      }
    }
  }

  /// Rebuilds the pair behind a saved record so the exact stored result can
  /// reopen read-only. Null when a side is no longer installed.
  Future<ContrastPair?> _rebuild(Json record) async {
    if (!_comparable.any((p) => p.key == record['packB'])) return null;
    final String nodeA = record['nodeA'] as String;
    final String nodeB = record['nodeB'] as String;
    Spot? spotA;
    for (final spot in widget.pack.nodes) {
      if (spot.id == nodeA) {
        spotA = spot;
        break;
      }
    }
    if (spotA == null) return null;
    Spot? spotB;
    if (record['packB'] == widget.pack.key) {
      for (final spot in widget.pack.nodes) {
        if (spot.id == nodeB) {
          spotB = spot;
          break;
        }
      }
    } else {
      try {
        final pack = await widget.catalog.load(record['packB'] as String);
        for (final spot in pack.nodes) {
          if (spot.id == nodeB) {
            spotB = spot;
            break;
          }
        }
      } catch (_) {
        return null;
      }
    }
    if (spotB == null ||
        spotA.hands[record['handA']]?.reachable != true ||
        spotB.hands[record['handB']]?.reachable != true ||
        spotA.actions.length != spotB.actions.length) {
      return null;
    }
    final answer = ContrastAnswer.fromJson(record['answer'] as Json);
    if (answer.actionA < 0 ||
        answer.actionA >= spotA.actions.length ||
        answer.actionB < 0 ||
        answer.actionB >= spotB.actions.length) {
      return null;
    }
    return ContrastPair(
      kind: ContrastKind.values.byName(record['kind'] as String),
      spotA: spotA,
      handA: record['handA'] as String,
      spotB: spotB,
      handB: record['handB'] as String,
      labelA: record['labelA'] as String,
      labelB: record['labelB'] as String,
      sideA: record['sideA'] as String,
      sideB: record['sideB'] as String,
    );
  }

  Future<void> _openPrevious(Json record) async {
    final pair = await _rebuild(record);
    if (!mounted) return;
    setState(() {
      _openRecord = record;
      _openPair = pair;
    });
  }

  String _sign(double value) => value >= 0 ? '+' : '-';

  String _signedPp(double value) =>
      '${_sign(value)}${value.abs().toStringAsFixed(0)} pp';

  String _evText(ContrastPair pair, List<double> evDelta) => <String>[
    for (int i = 0; i < evDelta.length; i++)
      '${choiceLabel(pair.spotA, i, widget.pack.stackMbb)} ${_sign(evDelta[i])}${evDelta[i].abs().toStringAsFixed(2)} BB',
  ].join(' · ');

  String _actionsCorrectionText(ContrastPair pair) =>
      'incorrect — reference ${pair.labelA}: '
      '${choiceLabel(pair.spotA, dominantAction(pair.strategyA.p), widget.pack.stackMbb)}, '
      '${pair.labelB}: ${choiceLabel(pair.spotB, dominantAction(pair.strategyB.p), widget.pack.stackMbb)}';

  // ---- widgets ---------------------------------------------------------------

  Widget _select<T>(
    String label,
    T? value,
    Map<T, String> options,
    ValueChanged<T?> change, {
    String? key,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            key: ValueKey(key ?? label),
            isDense: true,
            isExpanded: true,
            value: value,
            hint: Text(switch (key) {
              'compareProfile' => 'Choose a comparison profile',
              'spotSelect' => 'Choose a decision point',
              'handSelect' => 'Choose a starting hand',
              _ => 'Choose an action',
            }),
            items: <DropdownMenuItem<T>>[
              for (final entry in options.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: change,
          ),
        ),
      ),
    );
  }

  Widget _pairTile(int index, ContrastPair pair, {bool selected = false}) {
    return ListTile(
      key: ValueKey('pair_$index'),
      selected: selected,
      leading: const Icon(Icons.compare_arrows),
      title: Text('${pair.handA} · ${pair.handB}'),
      subtitle: Text(
        '${_kindName(pair.kind)} · ${pair.labelA} → ${pair.labelB}',
      ),
      onTap: () => _open(pair),
    );
  }

  String _kindName(ContrastKind kind) => switch (kind) {
    ContrastKind.hand => 'Hand',
    ContrastKind.position => 'Position',
    ContrastKind.depth => 'Depth',
  };

  Widget _form() {
    final ContrastPair pair = _pair!;
    final bool raises = pair.prediction == ContrastPrediction.raises;
    final bool ready =
        _actionA != null && _actionB != null && _prediction != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Compare', style: Theme.of(context).textTheme.titleMedium),
                if (pair.kind == ContrastKind.hand)
                  Text(
                    '${pair.spotA.actor} · ${pair.spotA.state.scenario} · ${pair.spotA.id}',
                  )
                else
                  Text('Starting hand: ${pair.handA}'),
                Text('A: ${pair.labelA}', key: const ValueKey('sideAHeader')),
                Text('B: ${pair.labelB}', key: const ValueKey('sideBHeader')),
                const SizedBox(height: 6),
                Text(
                  'Choose the most frequent action for each side, then predict the difference.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        _select<int>(
          'Dominant action — ${pair.labelA}',
          _actionA,
          <int, String>{
            for (int i = 0; i < pair.spotA.actions.length; i++)
              i: choiceLabel(pair.spotA, i, widget.pack.stackMbb),
          },
          (int? v) => setState(() => _actionA = v),
          key: 'actionA',
        ),
        _select<int>(
          'Dominant action — ${pair.labelB}',
          _actionB,
          <int, String>{
            for (int i = 0; i < pair.spotB.actions.length; i++)
              i: choiceLabel(pair.spotB, i, widget.pack.stackMbb),
          },
          (int? v) => setState(() => _actionB = v),
          key: 'actionB',
        ),
        const SizedBox(height: 4),
        if (raises) ...<Widget>[
          Text(
            'Which side raises more often? Sum raise sizes and round to whole %.',
          ),
          const SizedBox(height: 4),
          SegmentedButton<int>(
            key: const ValueKey('prediction'),
            segments: <ButtonSegment<int>>[
              ButtonSegment<int>(
                value: 0,
                label: Text('${pair.sideA} raises more'),
              ),
              ButtonSegment<int>(
                value: 1,
                label: Text('${pair.sideB} raises more'),
              ),
              ButtonSegment<int>(
                value: -1,
                label: const Text('Same rounded %'),
              ),
            ],
            selected: <int>{_prediction ?? 99},
            showSelectedIcon: false,
            onSelectionChanged: (Set<int> s) =>
                setState(() => _prediction = s.first),
          ),
        ] else ...<Widget>[
          Text('Does the dominant action change?'),
          const SizedBox(height: 4),
          SegmentedButton<int>(
            key: const ValueKey('prediction'),
            segments: const <ButtonSegment<int>>[
              ButtonSegment<int>(value: 0, label: Text('Same action')),
              ButtonSegment<int>(value: 1, label: Text('Different action')),
            ],
            selected: <int>{_prediction ?? 99},
            showSelectedIcon: false,
            onSelectionChanged: (Set<int> s) =>
                setState(() => _prediction = s.first),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton(
          key: const ValueKey('contrastSubmit'),
          onPressed: ready && !_saving ? _submit : null,
          child: Text(_saving ? 'Saving…' : 'Submit prediction'),
        ),
      ],
    );
  }

  Widget _reveal({
    required ContrastPair pair,
    required ContrastAnswer answer,
    required ContrastGrade grade,
    required bool readOnly,
  }) {
    final Strategy a = pair.strategyA;
    final Strategy b = pair.strategyB;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Card(
          key: const ValueKey('contrastReveal'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  readOnly
                      ? 'Saved contrast'
                      : 'Result: ${grade.correct ? 'correct' : 'incorrect'}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(pair.labelA, key: const ValueKey('sideAHeader')),
                Text(
                  'Reference — ${pair.labelA}: ${splitText(pair.spotA, a.p, widget.pack.stackMbb)}',
                ),
                Text(pair.labelB, key: const ValueKey('sideBHeader')),
                Text(
                  'Reference — ${pair.labelB}: ${splitText(pair.spotB, b.p, widget.pack.stackMbb)}',
                ),
                const SizedBox(height: 8),
                Text(
                  'Signed changes (A → B):',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                for (int i = 0; i < pair.spotA.actions.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '${choiceLabel(pair.spotA, i, widget.pack.stackMbb)} '
                      '${_signedPp(grade.deltasPp[i])} · '
                      '${pair.labelA} ${percentage(a.p[i])} → '
                      '${pair.labelB} ${percentage(b.p[i])}',
                      key: ValueKey('deltaRow_$i'),
                    ),
                  ),
                if (grade.evDeltaBb != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'EV changes: ${_evText(pair, grade.evDeltaBb!)}',
                      key: const ValueKey('evRow'),
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'EV unavailable — not inferred from frequency.',
                      key: ValueKey('evMissing'),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  'Actions: ${grade.actionsCorrect ? 'correct' : _actionsCorrectionText(pair)}',
                  key: const ValueKey('actionsVerdict'),
                ),
                Text(
                  'Prediction: ${grade.predictionCorrect ? 'correct' : _predictionCorrectionText(pair, grade)}',
                  key: const ValueKey('predictionVerdict'),
                ),
                const SizedBox(height: 6),
                Text(
                  'Frequency change is not EV gain.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (readOnly)
          FilledButton(
            key: const ValueKey('recordClose'),
            onPressed: () => setState(() {
              _openRecord = null;
              _openPair = null;
            }),
            child: const Text('Close'),
          )
        else
          FilledButton(
            key: const ValueKey('newContrast'),
            onPressed: _saving ? null : _resetPair,
            child: const Text('New contrast'),
          ),
      ],
    );
  }

  String _predictionCorrectionText(ContrastPair pair, ContrastGrade grade) {
    if (pair.prediction == ContrastPrediction.raises) {
      if (grade.tie) return 'correct answer: same rounded %';
      final bool aMore = (grade.raisedA ?? 0) > (grade.raisedB ?? 0);
      return 'correct answer: ${aMore ? pair.sideA : pair.sideB} raises more';
    }
    return 'correct answer: ${dominantAction(pair.strategyA.p) == dominantAction(pair.strategyB.p) ? 'same dominant action' : 'the dominant action changes'}';
  }

  Widget _body() {
    if (_openRecord != null) {
      final Json record = _openRecord!;
      final ContrastPair? pair = _openPair;
      if (pair == null) {
        return Text(
          'Saved record ${record['labelA']} vs ${record['labelB']} — open the pair profiles to view vectors.',
          key: const ValueKey('recordUnresolved'),
        );
      }
      final saved = ContrastAnswer.fromJson(record['answer'] as Json);
      return _reveal(
        pair: pair,
        answer: saved,
        grade: gradeContrast(pair, saved),
        readOnly: true,
      );
    }
    if (_pair != null && _grade != null) {
      return _reveal(
        pair: _pair!,
        answer: _answer!,
        grade: _grade!,
        readOnly: false,
      );
    }
    if (_pair != null) return _form();
    return _setup();
  }

  Widget _setup() {
    final List<ContrastPair> pairs = _matchedPairs;
    final spots = _spots;
    final names = <String, int>{};
    String name(Spot s) => '${s.actor} · ${s.state.scenario}';
    for (final s in spots) {
      names[name(s)] = (names[name(s)] ?? 0) + 1;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const Padding(
          padding: EdgeInsets.only(bottom: 16),
          child: Text(
            'Choose a spot and a hand to compare neighbours. For position or depth, select a profile first.',
          ),
        ),
        _select<String>(
          'Compare with (position / depth)',
          _otherKey,
          <String, String>{
            for (final Profile p in _comparable)
              p.key: '${p.status} · ${p.key}',
          },
          _selectCompare,
          key: 'compareProfile',
        ),
        if (_loadingOther)
          const Text('Loading…', key: ValueKey('loadingOther')),
        if (_otherError != null)
          Text(
            _otherError!,
            key: const ValueKey('compareError'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        SegmentedButton<ContrastKind>(
          key: const ValueKey('kindSelect'),
          segments: <ButtonSegment<ContrastKind>>[
            ButtonSegment<ContrastKind>(
              value: ContrastKind.hand,
              label: const Text('Hand'),
              enabled: _handAvailable,
            ),
            ButtonSegment<ContrastKind>(
              value: ContrastKind.position,
              label: const Text('Position'),
              enabled: _otherPack != null,
            ),
            ButtonSegment<ContrastKind>(
              value: ContrastKind.depth,
              label: const Text('Depth'),
              enabled: _otherPack != null,
            ),
          ],
          selected: <ContrastKind>{_kind},
          showSelectedIcon: false,
          onSelectionChanged: (Set<ContrastKind> s) => setState(() {
            _kind = s.first;
            _limit = 24;
            _resetPair();
          }),
        ),
        const SizedBox(height: 10),
        if (_kind == ContrastKind.hand) ...<Widget>[
          _select<String>(
            'Spot',
            _spotId,
            <String, String>{
              for (final spot in spots)
                spot.id: names[name(spot)] == 1
                    ? name(spot)
                    : '${name(spot)} · ${spot.id}',
            },
            (String? v) => setState(() {
              _spotId = v;
              _hand = null;
            }),
            key: 'spotSelect',
          ),
          if (_spotId != null)
            _select<String>(
              'Hand',
              _hand,
              <String, String>{
                for (final entry
                    in _spots.firstWhere((s) => s.id == _spotId).hands.entries)
                  if (entry.value.reachable) entry.key: entry.key,
              },
              (String? v) {
                setState(() => _hand = v);
                if (v != null) {
                  final Spot spot = _spots.firstWhere((s) => s.id == _spotId!);
                  final ContrastPair? pair = handPair(spot, v);
                  if (pair != null) _open(pair);
                }
              },
              key: 'handSelect',
            ),
          if (_spotId != null &&
              _hand != null &&
              handPair(_spots.firstWhere((s) => s.id == _spotId!), _hand!) ==
                  null)
            const Text(
              'No eligible neighbouring hand — comparison hidden.',
              key: ValueKey('noNeighbour'),
            ),
        ] else if (_otherPack == null) ...<Widget>[
          const Text(
            'Choose a profile to compare — invalid pairs stay hidden.',
          ),
        ] else ...<Widget>[
          if (pairs.isEmpty)
            const Text(
              'No strictly comparable spot for this kind — comparison hidden.',
              key: ValueKey('noMatch'),
            ),
          for (final (int i, ContrastPair pair) in pairs.take(_limit).indexed)
            _pairTile(i, pair),
          if (pairs.length > _limit)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                key: const ValueKey('showMorePairs'),
                onPressed: () => setState(() => _limit += 24),
                child: Text('Show more pairs (${pairs.length - _limit} left)'),
              ),
            ),
        ],
        if (_previous.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            'Previous contrasts',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final (int i, Json record) in _previous.indexed)
            ListTile(
              key: ValueKey('previous_$i'),
              leading: const Icon(Icons.history),
              title: Text('${record['labelA']} vs ${record['labelB']}'),
              subtitle: Text(
                '${_kindName(ContrastKind.values.byName(record['kind'] as String))} · '
                '${record['status']} · ${DateTime.fromMillisecondsSinceEpoch(record['timeMs'] as int).toIso8601String().substring(0, 16).replaceFirst('T', ' ')}',
              ),
              onTap: () => _openPrevious(record),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Contrast drill')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${widget.pack.demo ? 'Demo · synthetic' : 'Study'} · ${widget.pack.key}',
                    style: widget.pack.demo
                        ? const TextStyle(color: Colors.amber)
                        : Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  _body(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
