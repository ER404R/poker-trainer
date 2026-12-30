/// Milestone 3 strict cross-profile comparison (spec §6B "Change one
/// variable", §6F worked examples): depth and position contrasts only between
/// rigorously comparable profiles. Pure Dart, no Flutter imports.
///
/// Comparability (spec §6B): solution family, rake, table size, bet sizes,
/// calculation settings, prior action roles and tree rules must all match.
/// Exactly one study variable may differ:
/// - depth: the same node (id, history, actor, actions) across the two legal
///   stack depths, within one explicit family;
/// - position: the same actions at the same depth where the hero moves from
///   one seat to another and every action between the two seats is a fold
///   with target 0 — only the folds implied by the position change may
///   differ. This covers unopened RFI openers (everyone folds until hero)
///   and facing-open lines (e.g. BTN versus SB facing the same CO open);
///   one raise, call or any other difference in the shared prior action ends
///   the match.
///
/// Cross-pack matching requires an explicit, equal `source.family`; without
/// it the comparison disappears (spec §6F: change the rake in one profile and
/// the comparison disappears). Ambiguous equivalences get no curated mapping
/// in V1: anything not strictly comparable is hidden — [contrast] returns
/// null and [matches] leaves the spot out.
library;

import 'dart:convert';

import '../packs/pack.dart';

/// The kind of strict comparison between two spots (spec §6B).
enum Contrast { depth, position }

/// The explicit solution family of [pack], or null when not declared.
/// Cross-pack matching is only allowed between equal non-null families.
String? family(Pack pack) {
  final value = pack.source['family'];
  return value is String && value.trim().isNotEmpty ? value : null;
}

/// Every spot of [b] that is rigorously comparable to [spot]: depth or
/// position contrast candidates (spec §6B). Empty when the profiles diverge
/// on family, rake, table size, bet sizes, calculation settings, tree rules
/// or action order. Ambiguous pairs are hidden: only strict matches appear.
List<Spot> matches(Pack a, Spot spot, Pack b) {
  final out = <Spot>[];
  for (final t in b.nodes) {
    if (contrast(a, spot, b, t) != null) out.add(t);
  }
  return out;
}

/// The comparison kind of [spot] against [t], or null when the pair is not
/// strictly comparable. A null result means the pair is ambiguous or
/// divergent and must stay hidden from the UI.
Contrast? contrast(Pack a, Spot s, Pack b, Spot t) {
  if (_depthPair(a, s, b, t)) return Contrast.depth;
  if (_positionPair(a, s, b, t)) return Contrast.position;
  return null;
}

/// Signed percentage-point changes from strategy [a] to strategy [b]:
/// `(b.p[i] - a.p[i]) * 100`. Spec §6F worked example: raise rates 40% and
/// 65% yield +25 percentage points, including decreases.
List<double> deltas(Strategy a, Strategy b) {
  if (a.p.length != b.p.length) {
    throw ArgumentError('action vectors must have equal length');
  }
  return <double>[
    for (var i = 0; i < a.p.length; i++) (b.p[i] - a.p[i]) * 100.0,
  ];
}

bool _sameFamily(Pack a, Pack b) {
  if (a.key == b.key) return true;
  final fa = family(a);
  return fa != null && fa == family(b);
}

bool _sameProfile(Pack a, Pack b) =>
    a.seats.length == b.seats.length &&
    _listEquals(a.seats, b.seats) &&
    a.blindsMbb.length == b.blindsMbb.length &&
    _listEquals(a.blindsMbb, b.blindsMbb) &&
    a.anteMbb == b.anteMbb &&
    a.openToMbb == b.openToMbb &&
    a.tree == b.tree &&
    _sameSettings(a, b) &&
    _sameRake(a, b);

/// Calculation settings must match exactly. One side declaring settings the
/// other lacks is not strictly comparable (spec §6B: bet sizes and tree
/// rules; spec §7 settings).
bool _sameSettings(Pack a, Pack b) {
  final Object? sa = a.source['settings'];
  final Object? sb = b.source['settings'];
  if (sa == null && sb == null) return true;
  if (sa == null || sb == null) return false;
  return jsonEncode(sa) == jsonEncode(sb);
}

bool _sameRake(Pack a, Pack b) =>
    a.rake.percent == b.rake.percent &&
    a.rake.capMbb == b.rake.capMbb &&
    a.rake.rule == b.rake.rule &&
    a.rake.dropMbb == b.rake.dropMbb;

/// Depth contrast: identical node across the two legal stack depths.
bool _depthPair(Pack a, Spot s, Pack b, Spot t) =>
    _sameFamily(a, b) &&
    _sameProfile(a, b) &&
    a.stackMbb != b.stackMbb &&
    t.id == s.id &&
    t.actor == s.actor &&
    _listEquals(t.history, s.history) &&
    _listEquals(t.actions, s.actions);

/// Position contrast: same actions at the same depth, hero in a different
/// seat, and the histories differ only by the folds implied by the position
/// change (spec §6B). The shared prefix is identical; the extra entries are
/// folds by exactly the seats between the two hero seats, in preflop order.
/// Covers RFI openers and facing-open heroes; anything else hides.
bool _positionPair(Pack a, Spot s, Pack b, Spot t) =>
    _sameFamily(a, b) &&
    _sameProfile(a, b) &&
    a.stackMbb == b.stackMbb &&
    _listEquals(t.actions, s.actions) &&
    (_extraFoldsOnly(a.seats, s.actor, t.actor, s.history, t.history) ||
        _openerOnly(s, t));

/// Keep hero fixed. The opener and the corresponding fold swap seats;
/// anything beyond a single open or involving another caller is ambiguous.
bool _openerOnly(Spot s, Spot t) {
  if (s.actor != t.actor || s.history.length != t.history.length) return false;
  final a = s.history.where((x) => x.$2 != 'fold').toList();
  final b = t.history.where((x) => x.$2 != 'fold').toList();
  return a.length == 1 &&
      b.length == 1 &&
      a.single.$2 == 'raise' &&
      b.single.$2 == 'raise' &&
      a.single.$3 == b.single.$3 &&
      a.single.$1 != b.single.$1;
}

/// True when the two histories share an identical prefix and differ only by
/// the folds implied by moving the hero from one seat to the other.
bool _extraFoldsOnly(
  List<String> seats,
  String sActor,
  String tActor,
  List<(String, String, int)> sHistory,
  List<(String, String, int)> tHistory,
) {
  final int i = seats.indexOf(sActor);
  final int j = seats.indexOf(tActor);
  if (i < 0 || j < 0 || i == j) return false;
  final bool sFirst = i < j;
  final List<(String, String, int)> base = sFirst ? sHistory : tHistory;
  final List<(String, String, int)> extra = sFirst ? tHistory : sHistory;
  if (extra.length != base.length + (sFirst ? j - i : i - j)) return false;
  final int lo = sFirst ? i : j;
  for (var k = 0; k < base.length; k++) {
    if (base[k] != extra[k]) return false;
  }
  for (var k = 0; k < extra.length - base.length; k++) {
    final (String seat, String action, int target) = extra[base.length + k];
    if (seat != seats[lo + k] || action != 'fold' || target != 0) return false;
  }
  return true;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
