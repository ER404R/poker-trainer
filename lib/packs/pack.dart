/// Milestone 2 (spec §7, §3, §10): pure-Dart strategy pack model and strict
/// validator. No Flutter imports: validation, hashing, rounding normalization
/// and verification-gap detection must work in isolates and unit tests.
///
/// Conventions (spec §7):
/// - Monetary fields ending in `Mbb` are thousandths of a BB (1000 Mbb = 1 BB).
/// - EV fields ending in `Bb` are BB.
/// - All numbers must be finite; probabilities are within [0,1].
/// - Missing hand rows are never folds: only rows present in `hands` exist.
/// - Missing action EV is allowed only by omitting `evBb` or setting it to null.
/// - Explicit unreachable is {"unreachable":true} or `reach` 0.
/// - A pack's self-declared `status: "verified"` is never trusted; gaps are
///   computed from the content and listed in [Pack.verificationGaps].
///
/// Source metadata fields (proposed names, all under `source`). Metadata and
/// the 169-class coverage are checked for EVERY pack — the self-declared
/// status is never trusted and never gates the checks:
/// - `attribution` — who produced the data (required, non-empty).
/// - `permittedUse` — how the data may be used (required, non-empty),
///   separate from the backup flags below.
/// - `name` — source label; 'synthetic' marks demo-style data.
/// - `exportDate` — ISO-8601 source/export date (required).
/// - `solverVersion` — solver version, may be null.
/// - `solverBuild` — solver build identifier (required).
/// - `precisionBb` — declared precision in BB, may be null (exposed as
///   [Pack.precisionBb]).
/// - `settings` — calculation settings; `openToMbb` must be 3000 (the 3 BB
///   open) and `flatCallCapMbb` a non-negative integer (both required).
/// - `postflopModel` — postflop model label (required).
/// - `evConvention` — EV convention label (required).
/// - `qualityNotes` — free-text quality notes (required).
/// - `validationRecord` — object or string, must be non-empty (required).
/// - `redistributable` / `personalBackup` — backup permissions only. A pack
///   is kept in backups only when `source.redistributable == true` or
///   `source.personalBackup == true`; otherwise a warning records the
///   omission.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'betting.dart';
import 'classes.dart';

/// Hard limit for one raw pack string (spec §7: reject oversized files
/// gracefully). 8 MiB.
const int maxPackBytes = 8 * 1024 * 1024;

/// Tolerance for probability sums (spec §7: sums outside 0.0001 of one are
/// rejected; rounding is normalized only inside this tolerance).
const double kProbabilityTolerance = 0.0001;

/// The 169 hand classes of the standard grid (spec §10).
const int kHandClassCount = 169;

const Set<String> _actionIds = <String>{
  'fold',
  'check',
  'call',
  'complete',
  'raise',
  'allIn',
};

final _classes = handNames.toSet();

/// Source metadata fields that every pack must declare as non-empty strings,
/// whatever its self-declared status (spec §7: export date, solver build,
/// attribution, permitted use, postflop model, EV convention, quality notes;
/// `settings` and `validationRecord` have their own value rules). Missing or
/// empty fields are reported in [Pack.verificationGaps].
const List<String> kRequiredSourceFields = <String>[
  'name',
  'attribution',
  'exportDate',
  'solverBuild',
  'postflopModel',
  'evConvention',
  'qualityNotes',
  'permittedUse',
];

/// Immutable named rake profile (spec §3): percentage, cap in BB, collection
/// rule and any drop.
class Rake {
  const Rake({
    required this.percent,
    required this.capMbb,
    required this.rule,
    required this.dropMbb,
  });

  final double percent;
  final int capMbb;
  final String rule;
  final int dropMbb;
}

/// One hand row of a node. [p] is normalized to sum to one (only inside
/// tolerance). [evBb] is null when the source provides no EV. [reach] is null
/// when unknown. Unreachable rows have empty [p] and [reachable] false.
class Strategy {
  const Strategy({
    required this.p,
    required this.evBb,
    this.reach,
    required this.reachable,
  });

  final List<double> p;
  final List<double>? evBb;
  final double? reach;
  final bool reachable;
}

/// A decision point (spec §3): ordered prior actions, acting seat, modeled
/// actions and the betting state derived from them by the shared betting
/// engine.
class Spot {
  const Spot({
    required this.id,
    required this.actor,
    required this.history,
    required this.actions,
    required this.hands,
    required this.state,
  });

  final String id;
  final String actor;
  final List<(String, String, int)> history;
  final List<(String, int?)> actions;
  final Map<String, Strategy> hands;
  final BettingState state;
}

/// A validated strategy pack (spec §7). [raw] is the exact original string;
/// [digest] is its SHA-256 hex, used for content deduplication.
class Pack {
  const Pack({
    required this.raw,
    required this.digest,
    required this.id,
    required this.revision,
    required this.demo,
    required this.status,
    required this.tree,
    required this.seats,
    required this.stackMbb,
    required this.blindsMbb,
    required this.anteMbb,
    required this.openToMbb,
    required this.rake,
    required this.source,
    required this.precisionBb,
    required this.nodes,
    required this.warnings,
    required this.verificationGaps,
  });

  final String raw;
  final String digest;
  final String id;
  final int revision;
  final bool demo;
  final String status;
  final String tree;
  final List<String> seats;
  final int stackMbb;
  final List<int> blindsMbb;
  final int anteMbb;
  final int openToMbb;
  final Rake rake;
  final Map<String, dynamic> source;
  final double? precisionBb;
  final List<Spot> nodes;
  final List<String> warnings;
  final List<String> verificationGaps;

  /// Stable identity for storage and scheduling: `packId@revision`.
  String get key => '$id@$revision';
}

// ---- small parsing helpers --------------------------------------------------

Never _fail(String path, String message) =>
    throw FormatException('$path: $message');

Map<String, dynamic> _map(Object? value, String path) {
  if (value is Map<String, dynamic>) return value;
  _fail(path, 'expected a JSON object');
}

List<dynamic> _list(Object? value, String path) {
  if (value is List) return value;
  _fail(path, 'expected a JSON array');
}

int _int(Object? value, String path) {
  if (value is int) return value;
  _fail(path, 'expected an integer');
}

double _double(Object? value, String path) {
  if (value is num) {
    final double d = value.toDouble();
    if (!d.isFinite) _fail(path, 'must be finite');
    return d;
  }
  _fail(path, 'expected a number');
}

String _string(Object? value, String path) {
  if (value is String) return value;
  _fail(path, 'expected a string');
}

/// Pack, node and hand ids are restricted to [A-Za-z0-9_.-]+ so they stay
/// safe in keys and file names.
bool _validId(String s) {
  if (s.isEmpty) return false;
  for (final int u in s.codeUnits) {
    final bool ok =
        (u >= 65 && u <= 90) || // A-Z
        (u >= 97 && u <= 122) || // a-z
        (u >= 48 && u <= 57) || // 0-9
        u == 46 || // .
        u == 45 || // -
        u == 95; // _
    if (!ok) return false;
  }
  return true;
}

// ---- the validator ----------------------------------------------------------

/// Validates a raw pack string and returns the parsed [Pack]. Throws
/// [FormatException] with a JSON-path message on any violation.
Pack validatePack(String raw) {
  if (raw.length > maxPackBytes || utf8.encode(raw).length > maxPackBytes) {
    throw FormatException(
      'root: pack is ${raw.length} characters; limit is $maxPackBytes bytes',
    );
  }
  final dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (e) {
    throw FormatException('root: ${e.message}');
  }
  final Map<String, dynamic> root = _map(decoded, 'root');

  // --- top-level scalars -----------------------------------------------------
  final int schemaVersion = _int(root['schemaVersion'], 'schemaVersion');
  if (schemaVersion != 1) {
    _fail(
      'schemaVersion',
      'unsupported version $schemaVersion; only 1 is supported',
    );
  }
  final String packId = _string(root['packId'], 'packId');
  if (!_validId(packId)) {
    _fail('packId', 'must be non-empty and match [A-Za-z0-9_.-]+');
  }
  final int revision = _int(root['revision'], 'revision');
  if (revision < 1) _fail('revision', 'must be at least 1');

  final String status = _string(root['status'], 'status');
  if (status != 'demo' && status != 'unverified' && status != 'verified') {
    _fail('status', 'expected demo, unverified or verified');
  }
  final bool demo = status == 'demo';

  // --- seats (spec §3: 4-9, canonical preflop action order) ------------------
  final List<dynamic> seatsRaw = _list(root['seats'], 'seats');
  if (seatsRaw.length < 4 || seatsRaw.length > 9) {
    _fail('seats', 'expected 4 to 9 seats, got ${seatsRaw.length}');
  }
  final List<String> seats = <String>[];
  for (int i = 0; i < seatsRaw.length; i++) {
    final String s = _string(seatsRaw[i], 'seats/$i');
    if (seats.contains(s)) _fail('seats/$i', 'duplicate seat $s');
    seats.add(s);
  }
  final List<String> canonical = seatsFor(seats.length);
  for (int i = 0; i < seats.length; i++) {
    if (seats[i] != canonical[i]) {
      _fail('seats/$i', 'expected ${canonical[i]} for ${seats.length} seats');
    }
  }

  // --- game dimensions -------------------------------------------------------
  final int stackMbb = _int(root['stackMbb'], 'stackMbb');
  if (stackMbb != 100000 && stackMbb != 200000) {
    _fail(
      'stackMbb',
      'expected 100000 (100 BB) or 200000 (200 BB), got $stackMbb',
    );
  }

  final List<dynamic> blindsRaw = _list(root['blindsMbb'], 'blindsMbb');
  if (blindsRaw.length != 2) _fail('blindsMbb', 'expected [small, big]');
  final List<int> blinds = <int>[];
  for (int i = 0; i < 2; i++) {
    final int v = _int(blindsRaw[i], 'blindsMbb/$i');
    if (v <= 0) _fail('blindsMbb/$i', 'must be positive');
    blinds.add(v);
  }
  if (blinds[0] != sbMbb || blinds[1] != bbMbb) {
    _fail('blindsMbb', 'expected [500, 1000]');
  }
  if (blinds[1] > stackMbb) _fail('blindsMbb/1', 'big blind exceeds the stack');

  final int anteMbb = root.containsKey('anteMbb')
      ? _int(root['anteMbb'], 'anteMbb')
      : 0;
  if (anteMbb != 0) _fail('anteMbb', 'game has no antes; expected 0');

  final int openToMbb = _int(root['openToMbb'], 'openToMbb');
  if (openToMbb != 3000) _fail('openToMbb', 'expected 3000 (3 BB)');

  // --- rake ------------------------------------------------------------------
  final Map<String, dynamic> rakeMap = _map(root['rake'], 'rake');
  final Rake rake = Rake(
    percent: _double(rakeMap['percent'], 'rake/percent'),
    capMbb: _int(rakeMap['capMbb'], 'rake/capMbb'),
    rule: _string(rakeMap['rule'], 'rake/rule'),
    dropMbb: _int(rakeMap['dropMbb'], 'rake/dropMbb'),
  );
  if (rake.percent < 0 || rake.percent > 100) {
    _fail('rake/percent', 'must be within 0..100');
  }
  if (rake.capMbb < 0) _fail('rake/capMbb', 'must be non-negative');
  if (rake.rule.isEmpty) _fail('rake/rule', 'must be a named non-empty rule');
  if (rake.dropMbb < 0) _fail('rake/dropMbb', 'must be non-negative');

  final String tree = _string(root['tree'], 'tree');
  if (tree.trim().isEmpty) _fail('tree', 'must be a non-empty label');

  // --- source metadata -------------------------------------------------------
  final Map<String, dynamic> source = _map(root['source'], 'source');

  void checkString(String key, {bool allowNull = false}) {
    if (!source.containsKey(key)) return;
    final dynamic v = source[key];
    if (v == null) {
      if (!allowNull) _fail('source/$key', 'must be a string');
      return;
    }
    _string(v, 'source/$key');
  }

  checkString('name');
  checkString('attribution');
  checkString('permittedUse');
  checkString('solverVersion', allowNull: true);
  checkString('solverBuild');
  checkString('postflopModel');
  checkString('evConvention');
  checkString('qualityNotes');

  if (source.containsKey('exportDate') && source['exportDate'] != null) {
    final String s = _string(source['exportDate'], 'source/exportDate');
    if (DateTime.tryParse(s) == null) {
      _fail('source/exportDate', 'must be an ISO-8601 date');
    }
  }
  if (source.containsKey('redistributable') &&
      source['redistributable'] is! bool) {
    _fail('source/redistributable', 'must be a boolean');
  }
  if (source.containsKey('personalBackup') &&
      source['personalBackup'] is! bool) {
    _fail('source/personalBackup', 'must be a boolean');
  }
  if (source.containsKey('settings') && source['settings'] != null) {
    final Map<String, dynamic> settings = _map(
      source['settings'],
      'source/settings',
    );
    if (settings.containsKey('openToMbb') && settings['openToMbb'] != null) {
      final int v = _int(settings['openToMbb'], 'source/settings/openToMbb');
      if (v <= 0) _fail('source/settings/openToMbb', 'must be positive');
    }
    if (settings.containsKey('flatCallCapMbb') &&
        settings['flatCallCapMbb'] != null) {
      // The non-negative value rule is reported as a gap, not a hard reject.
      _int(settings['flatCallCapMbb'], 'source/settings/flatCallCapMbb');
    }
  }
  if (source.containsKey('validationRecord') &&
      source['validationRecord'] != null) {
    final dynamic v = source['validationRecord'];
    if (v is! Map && v is! String) {
      _fail('source/validationRecord', 'must be an object or a string');
    }
  }

  final double? precisionBb = source['precisionBb'] == null
      ? null
      : _double(source['precisionBb'], 'source/precisionBb');
  if (precisionBb != null && precisionBb < 0) {
    _fail('source/precisionBb', 'must be non-negative');
  }

  // --- nodes -----------------------------------------------------------------
  final List<dynamic> nodesRaw = _list(root['nodes'], 'nodes');
  if (nodesRaw.isEmpty) _fail('nodes', 'at least one node is required');
  final List<Spot> nodes = <Spot>[];
  final Set<String> nodeIds = <String>{};
  final decisions = <String>{};
  bool normalized = false;

  for (int i = 0; i < nodesRaw.length; i++) {
    final String nPath = 'nodes/$i';
    final Map<String, dynamic> nMap = _map(nodesRaw[i], nPath);

    final String id = _string(nMap['id'], '$nPath/id');
    if (!_validId(id)) {
      _fail('$nPath/id', 'must be non-empty and match [A-Za-z0-9_.-]+');
    }
    if (!nodeIds.add(id)) _fail('$nPath/id', 'duplicate node id $id');

    // history: [seat, action, targetMbb] triples (spec §7).
    final List<dynamic> histRaw = _list(nMap['history'], '$nPath/history');
    final List<(String, String, int)> history = <(String, String, int)>[];
    for (int h = 0; h < histRaw.length; h++) {
      final String hPath = '$nPath/history/$h';
      final List<dynamic> triple = _list(histRaw[h], hPath);
      if (triple.length != 3) {
        _fail(hPath, 'expected [seat, action, targetMbb]');
      }
      final String seat = _string(triple[0], '$hPath/0');
      if (!seats.contains(seat)) _fail('$hPath/0', 'unknown seat $seat');
      final String action = _string(triple[1], '$hPath/1');
      if (!_actionIds.contains(action)) {
        _fail('$hPath/1', 'unknown action $action');
      }
      final int target = _int(triple[2], '$hPath/2');
      if (target < 0) _fail('$hPath/2', 'target must be non-negative');
      if ((action == 'fold' || action == 'check') && target != 0) {
        _fail('$hPath/2', '$action must record target 0');
      }
      history.add((seat, action, target));
    }

    final String actor = _string(nMap['actor'], '$nPath/actor');
    if (!seats.contains(actor)) _fail('$nPath/actor', 'unknown actor $actor');
    if (!decisions.add(jsonEncode([histRaw, actor]))) {
      _fail(nPath, 'duplicate decision for this history and actor');
    }

    // actions: modeled options. raise carries a required size; call, complete
    // and allIn may carry an explicit correct size (replay validates it);
    // fold and check take no size.
    final List<dynamic> actsRaw = _list(nMap['actions'], '$nPath/actions');
    if (actsRaw.isEmpty) {
      _fail('$nPath/actions', 'at least one action is required');
    }
    final List<(String, int?)> actions = <(String, int?)>[];
    final Set<String> actIds = <String>{};
    for (int a = 0; a < actsRaw.length; a++) {
      final String aPath = '$nPath/actions/$a';
      final Map<String, dynamic> am = _map(actsRaw[a], aPath);
      final String aid = _string(am['id'], '$aPath/id');
      if (!_actionIds.contains(aid)) _fail('$aPath/id', 'unknown action $aid');
      int? to;
      if (am.containsKey('toMbb') && am['toMbb'] != null) {
        to = _int(am['toMbb'], '$aPath/toMbb');
        if (to <= 0) _fail('$aPath/toMbb', 'must be positive');
      }
      if (aid == 'raise' && to == null) {
        _fail('$aPath/toMbb', 'raise requires toMbb');
      } else if ((aid == 'fold' || aid == 'check') && to != null) {
        _fail('$aPath/toMbb', '$aid takes no size');
      }
      // Multiple raise sizes are allowed when their targets are distinct;
      // anything else must not repeat.
      if (!actIds.add('$aid:${to ?? ''}')) {
        _fail(
          '$aPath/id',
          aid == 'raise'
              ? 'duplicate raise target $to'
              : 'duplicate action $aid',
        );
      }
      actions.add((aid, to));
    }

    // derive the betting state through the shared betting engine (top-level
    // replay). Keep the engine's path in the wrapped message.
    final BettingState state;
    try {
      state = replay(
        seats: seats,
        stackMbb: stackMbb,
        history: history,
        actor: actor,
        actions: actions,
      );
    } on FormatException catch (e) {
      final String path = e.source == null ? nPath : '$nPath/${e.source}';
      throw FormatException('$path: ${e.message}', e.source);
    }

    // hands: rows present are the only known classes; missing rows are never
    // folds. The container is required. Unreachable rows are explicit.
    final Map<String, Strategy> hands = <String, Strategy>{};
    final Map<String, dynamic> hm = _map(nMap['hands'], '$nPath/hands');
    for (final MapEntry<String, dynamic> entry in hm.entries) {
      final String key = entry.key;
      final String hPath = '$nPath/hands/$key';
      if (!_classes.contains(key)) _fail(hPath, 'invalid hand class');
      final Map<String, dynamic> row = _map(entry.value, hPath);

      final dynamic unreachableFlag = row['unreachable'];
      if (unreachableFlag != null && unreachableFlag is! bool) {
        _fail('$hPath/unreachable', 'must be a boolean');
      }
      double? reach;
      if (row['reach'] != null) {
        reach = _double(row['reach'], '$hPath/reach');
        if (reach < 0 || reach > 1) {
          _fail('$hPath/reach', 'must be within [0,1]');
        }
      }
      if (unreachableFlag == true && reach != null && reach > 0) {
        _fail('$hPath/reach', 'unreachable row cannot carry positive reach');
      }
      final bool explicitUnreachable =
          unreachableFlag == true || (reach != null && reach == 0);
      final bool hasP = row['p'] != null;
      final bool hasEv = row['evBb'] != null;
      if (explicitUnreachable && (hasP || hasEv)) {
        _fail(hPath, 'unreachable rows must not carry p or evBb');
      }
      if (explicitUnreachable) {
        hands[key] = Strategy(
          p: const <double>[],
          evBb: null,
          reach: reach,
          reachable: false,
        );
        continue;
      }

      final List<dynamic> pRaw = _list(row['p'], '$hPath/p');
      if (pRaw.length != actions.length) {
        _fail(
          '$hPath/p',
          'expected ${actions.length} probabilities, got ${pRaw.length}',
        );
      }
      final List<double> p = <double>[];
      double sum = 0;
      for (int k = 0; k < pRaw.length; k++) {
        final double v = _double(pRaw[k], '$hPath/p/$k');
        if (v < 0) {
          _fail('$hPath/p/$k', 'probability must be non-negative');
        }
        if (v > 1) {
          _fail('$hPath/p/$k', 'probability must be at most 1');
        }
        p.add(v);
        sum += v;
      }
      final double residual = 1 - sum;
      if (residual.abs() > kProbabilityTolerance) {
        _fail('$hPath/p', 'sum $sum is outside $kProbabilityTolerance of one');
      }
      if (residual != 0) {
        // Normalize rounding inside tolerance by correcting the largest weight.
        int largest = 0;
        for (int k = 1; k < p.length; k++) {
          if (p[k] > p[largest]) largest = k;
        }
        p[largest] = p[largest] + residual;
        normalized = true;
      }

      List<double>? evBb;
      if (hasEv) {
        final List<dynamic> evRaw = _list(row['evBb'], '$hPath/evBb');
        if (evRaw.length != actions.length) {
          _fail(
            '$hPath/evBb',
            'expected ${actions.length} EVs, got ${evRaw.length}',
          );
        }
        evBb = <double>[];
        for (int k = 0; k < evRaw.length; k++) {
          evBb.add(_double(evRaw[k], '$hPath/evBb/$k'));
        }
      }
      hands[key] = Strategy(p: p, evBb: evBb, reach: reach, reachable: true);
    }

    nodes.add(
      Spot(
        id: id,
        actor: actor,
        history: history,
        actions: actions,
        hands: hands,
        state: state,
      ),
    );
  }

  // --- warnings and verification gaps ----------------------------------------
  final List<String> warnings = <String>[];
  final List<String> gaps = <String>[];

  final bool synth =
      demo || source['name']?.toString().trim().toLowerCase() == 'synthetic';
  if (synth) {
    gaps.add('demo/synthetic data: not verified strategy content');
  }

  final bool redistributable = source['redistributable'] == true;
  final bool personalBackup = source['personalBackup'] == true;

  // Metadata and coverage gaps are checked for EVERY pack: the self-declared
  // status never gates them.
  for (final String field in kRequiredSourceFields) {
    final dynamic v = source[field];
    if (v == null || (v is String && v.trim().isEmpty)) {
      gaps.add('source/$field missing');
    }
  }
  final Map<String, dynamic>? settings =
      source['settings'] is Map<String, dynamic>
      ? source['settings'] as Map<String, dynamic>
      : null;
  // Spec §3: the open is to 3 BB, i.e. 3000 Mbb.
  if (settings == null || settings['openToMbb'] != 3000) {
    gaps.add('source/settings/openToMbb must be 3000');
  }
  final Object? flatCap = settings == null ? null : settings['flatCallCapMbb'];
  if (flatCap is! int || flatCap < 0) {
    gaps.add('source/settings/flatCallCapMbb must be a non-negative integer');
  }
  final Object? record = source['validationRecord'];
  final bool recordNonEmpty =
      (record is String && record.trim().isNotEmpty) ||
      (record is Map && record.isNotEmpty);
  if (!recordNonEmpty) {
    gaps.add('source/validationRecord missing or empty');
  }
  for (final Spot node in nodes) {
    if (node.hands.length < kHandClassCount) {
      gaps.add(
        'node ${node.id}: ${node.hands.length}/$kHandClassCount class rows '
        'present (explicit unreachable rows count)',
      );
    }
  }

  if (!redistributable && !personalBackup) {
    warnings.add(
      'source is not marked redistributable or personalBackup; '
      'it will be omitted from backups unless permitted',
    );
  }
  if (normalized) {
    warnings.add('probability sums normalized within the 0.0001 tolerance');
  }

  return Pack(
    raw: raw,
    digest: sha256.convert(utf8.encode(raw)).toString(),
    id: packId,
    revision: revision,
    demo: demo,
    status: status,
    tree: tree,
    seats: seats,
    stackMbb: stackMbb,
    blindsMbb: blinds,
    anteMbb: anteMbb,
    openToMbb: openToMbb,
    rake: rake,
    source: source,
    precisionBb: precisionBb,
    nodes: nodes,
    warnings: warnings,
    verificationGaps: gaps,
  );
}
