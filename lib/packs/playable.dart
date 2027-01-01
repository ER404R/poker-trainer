/// The effective strategy the app trains on: the validated chart with the
/// solver noise and dead branches cut. Pure Dart, no Flutter imports, no
/// mutation of the source pack — [derivePlayable] returns a new [Pack] that
/// keeps the source's raw file text, digest, identity and metadata. This is
/// the single source for the Ranges tab and the endless drill; the offline
/// tools and the asset keep the untouched [validatePack] output.
///
/// Derivation rules:
/// - Action frequencies strictly below [kPlayableFrequencyCut] (10%) are
///   cut; the survivors are proportionally renormalised to one, a frequency
///   of exactly 10% included. Cut actions become exact zeros, never a tiny
///   drift value, and untouched rows keep their original doubles bit for bit.
/// - Missing rows stay missing and already-unreachable rows stay unreachable;
///   nothing is promoted, and no fold or EV is invented.
/// - The only follow-ups where the hero opened first in are the 'Facing
///   3-bet' spots. When the matching first-in chart exists with the same seat
///   and open size, the row's reach is recomputed from the hero's simplified
///   opening raise frequency. If the simplified opener no longer opens the
///   hand, the follow-up is unreachable: never dealt, never marked available.
///   Every other spot keeps its original reach.
library;

import 'betting.dart';
import 'pack.dart';

/// Frequencies strictly below this cut are removed from every reachable row;
/// a frequency of exactly the cut survives.
const double kPlayableFrequencyCut = 0.10;

/// Derives the playable strategy from validated pack [source].
Pack derivePlayable(Pack source) {
  final nodes = <Spot>[
    for (final node in source.nodes) _deriveNode(source, node),
  ];
  return Pack(
    raw: source.raw,
    digest: source.digest,
    id: source.id,
    revision: source.revision,
    demo: source.demo,
    status: source.status,
    tree: source.tree,
    seats: source.seats,
    stackMbb: source.stackMbb,
    blindsMbb: source.blindsMbb,
    anteMbb: source.anteMbb,
    openToMbb: source.openToMbb,
    rake: source.rake,
    source: source.source,
    precisionBb: source.precisionBb,
    nodes: nodes,
    warnings: source.warnings,
    verificationGaps: source.verificationGaps,
  );
}

Spot _deriveNode(Pack source, Spot node) {
  final rfi = _openingRfi(source, node);
  return Spot(
    id: node.id,
    actor: node.actor,
    history: node.history,
    actions: node.actions,
    hands: <String, Strategy>{
      for (final entry in node.hands.entries)
        entry.key: _deriveRow(entry.key, entry.value, rfi),
    },
    state: node.state,
  );
}

/// The first-in chart matching [node] when its actor opened first in and
/// faces a 3-bet: same seat and same open size as the follow-up's opening
/// raise. Null for every other spot, so their reaches stay untouched.
Spot? _openingRfi(Pack source, Spot node) {
  if (node.state.scenario != 'Facing 3-bet') return null;
  for (final (seat, action, target) in node.history) {
    if (action != 'raise' && action != 'allIn') continue;
    // The first raise of the hand must be the actor's own opening raise.
    if (seat != node.actor || target != openToMbb) return null;
    break;
  }
  for (final candidate in source.nodes) {
    if (candidate.actor != node.actor || candidate.state.scenario != 'RFI') {
      continue;
    }
    for (final (id, to) in candidate.actions) {
      if (id == 'raise' && to == openToMbb) return candidate;
    }
  }
  return null;
}

Strategy _deriveRow(String hand, Strategy row, Spot? rfi) {
  // Unreachable rows stay unreachable and untouched: never promoted.
  if (!row.reachable) {
    return row;
  }
  final p = _simplify(row.p);
  if (p == null) {
    // Defensive: a reachable row always keeps at least one survivor because
    // its frequencies sum to one; nothing survives only on malformed data.
    return Strategy(
      p: const <double>[],
      evBb: null,
      reach: 0.0,
      reachable: false,
    );
  }
  if (rfi == null) {
    return Strategy(p: p, evBb: row.evBb, reach: row.reach, reachable: true);
  }

  final rfiRow = rfi.hands[hand];
  final rfiP = rfiRow != null && rfiRow.reachable ? _simplify(rfiRow.p) : null;
  final raiseIndex = _openRaiseIndex(rfi);
  if (rfiRow == null ||
      rfiP == null ||
      raiseIndex == null ||
      raiseIndex >= rfiP.length) {
    // No usable opening reference for this hand: keep the original reach.
    return Strategy(p: p, evBb: row.evBb, reach: row.reach, reachable: true);
  }
  final simplifiedRaise = rfiP[raiseIndex];
  if (simplifiedRaise == 0.0) {
    // The simplified opener no longer opens this hand: the follow-up is
    // unreachable, never dealt and never marked available.
    return Strategy(
      p: const <double>[],
      evBb: null,
      reach: 0.0,
      reachable: false,
    );
  }
  final rfiReach = rfiRow.reach ?? row.reach;
  return Strategy(
    p: p,
    evBb: row.evBb,
    reach: rfiReach == null ? null : rfiReach * simplifiedRaise,
    reachable: true,
  );
}

/// Cuts the frequencies strictly below [kPlayableFrequencyCut] and
/// proportionally renormalises the survivors to one, correcting rounding on
/// the largest survivor so the sum is exactly one. Cut positions are exact
/// zeros. Returns [p] itself when nothing is cut (already sums to one after
/// validation), and null when nothing survives.
List<double>? _simplify(List<double> p) {
  final kept = <int>[
    for (int i = 0; i < p.length; i++)
      if (p[i] >= kPlayableFrequencyCut) i,
  ];
  if (kept.isEmpty) return null;
  if (kept.length == p.length) return p;
  double sum = 0;
  for (final i in kept) {
    sum += p[i];
  }
  final out = List<double>.filled(p.length, 0.0);
  int largest = kept[0];
  for (final i in kept) {
    out[i] = p[i] / sum;
    if (p[i] > p[largest]) largest = i;
  }
  double total = 0;
  for (final v in out) {
    total += v;
  }
  out[largest] += 1 - total;
  return out;
}

/// Index of the opening raise action of [rfi], or null when it has none.
int? _openRaiseIndex(Spot rfi) {
  for (int i = 0; i < rfi.actions.length; i++) {
    final (id, to) = rfi.actions[i];
    if (id == 'raise' && to == openToMbb) return i;
  }
  return null;
}
