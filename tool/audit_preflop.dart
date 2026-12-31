// Offline intake audit for preflop strategy packs (spec §7). Reads every
// given file through validatePack and prints a compact intake report for
// source comparison: identity and SHA-256, table shape, spot and hand counts
// by scenario, missing RFI seats, verification gaps, the combo-weighted open
// percentage per RFI seat and ten representative hand rows per decision
// (mixed and family-diverse, with action labels, frequencies and EVs where
// available). Prints summaries only — never whole data — and never
// auto-verifies content: structural validation only. Exits non-zero when no
// file is given or any file is invalid.
import 'dart:io';
import 'dart:math' as math;

import 'package:poker_trainer/packs/betting.dart';
import 'package:poker_trainer/packs/classes.dart';
import 'package:poker_trainer/packs/labels.dart';
import 'package:poker_trainer/packs/pack.dart';

/// Representative hand rows printed per decision (spec §7: at least ten).
const int kRepresentativeRows = 10;

/// Audits one raw pack string and returns the intake report text. Throws
/// [FormatException] when the pack is invalid. [label] names the source.
String auditPack(String raw, String label) {
  final Pack pack = validatePack(raw);
  final List<String> missing = _missingRfiSeats(pack);
  final StringBuffer out = StringBuffer()
    ..writeln(label)
    ..writeln('  id: ${pack.key} · status: ${pack.status} · demo: ${pack.demo}')
    ..writeln('  sha256: ${pack.digest}')
    ..writeln(
      '  seats: ${pack.seats.length} [${pack.seats.join(', ')}] · '
      'depth: ${pack.stackMbb ~/ 1000} BB',
    )
    ..writeln(
      '  rake: ${rakeLabel(<String, dynamic>{'percent': pack.rake.percent, 'capMbb': pack.rake.capMbb, 'rule': pack.rake.rule, 'dropMbb': pack.rake.dropMbb}, detailed: true)}',
    )
    ..writeln('  scenarios: ${_scenarioLine(pack)}')
    ..writeln(
      '  missing RFI seats: ${missing.isEmpty ? 'none' : missing.join(', ')}',
    );

  final Map<String, Spot> rfiBySeat = <String, Spot>{
    for (final Spot spot in pack.nodes)
      if (spot.state.scenario == 'RFI') spot.actor: spot,
  };
  // Every seat except the big blind opens; those are the expected RFI seats.
  final List<String> openers = pack.seats.sublist(0, pack.seats.length - 1);
  out.writeln(
    '  RFI open (combo-weighted): '
    '${openers.where(rfiBySeat.containsKey).map((String seat) => '$seat ${_openLabel(aggregateOpen(rfiBySeat[seat]!))}').join(', ')}',
  );

  out.writeln(
    '  representative rows (mixed preferred, family-diverse, '
    'up to $kRepresentativeRows per decision):',
  );
  for (final String seat in openers) {
    final Spot? spot = rfiBySeat[seat];
    if (spot == null) continue;
    out.writeln('    $seat: ${_rowLine(spot, pack.stackMbb)}');
  }

  for (final spot in pack.nodes.where((s) => s.state.scenario != 'RFI')) {
    out.writeln(
      '    ${spot.id} (${spot.actor} ${spot.state.scenario}): ${_rowLine(spot, pack.stackMbb)}',
    );
  }
  for (final warning in pack.warnings) {
    out.writeln('  warning: $warning');
  }
  out.writeln('  verification gaps:');
  if (pack.verificationGaps.isEmpty) {
    out.writeln('    none');
  }
  for (final String gap in pack.verificationGaps) {
    out.writeln('    - $gap');
  }
  out.writeln('  note: structural validation only; no auto-verification.');
  return out.toString();
}

String _openLabel(double? open) =>
    open == null ? 'incomplete coverage' : percentage(open);

String _scenarioLine(Pack pack) {
  final Map<String, int> spots = <String, int>{};
  final Map<String, int> rows = <String, int>{};
  final Map<String, int> reachable = <String, int>{};
  for (final Spot spot in pack.nodes) {
    final String scenario = spot.state.scenario;
    spots[scenario] = (spots[scenario] ?? 0) + 1;
    rows[scenario] = (rows[scenario] ?? 0) + spot.hands.length;
    reachable[scenario] =
        (reachable[scenario] ?? 0) +
        spot.hands.values.where((Strategy h) => h.reachable).length;
  }
  return scenarios
      .where(spots.containsKey)
      .map(
        (String scenario) =>
            '$scenario ${spots[scenario]} spots, ${rows[scenario]} rows '
            '(${reachable[scenario]} reachable)',
      )
      .join(' · ');
}

List<String> _missingRfiSeats(Pack pack) {
  final Set<String> rfi = <String>{
    for (final Spot spot in pack.nodes)
      if (spot.state.scenario == 'RFI') spot.actor,
  };
  return pack.seats
      .sublist(0, pack.seats.length - 1)
      .where((String seat) => !rfi.contains(seat))
      .toList();
}

/// Deterministic source-comparison sample of up to [count] reachable rows:
/// mixed rows first within each hand family, then families round-robin so the
/// sample spans pairs, aces, suited and offsuit hands.
List<String> representativeHandNames(Spot spot, int count) {
  final List<MapEntry<String, Strategy>> entries =
      spot.hands.entries
          .where(
            (MapEntry<String, Strategy> e) =>
                e.value.reachable && e.value.p.isNotEmpty,
          )
          .toList()
        ..sort(
          (MapEntry<String, Strategy> a, MapEntry<String, Strategy> b) =>
              handNames.indexOf(a.key).compareTo(handNames.indexOf(b.key)),
        );
  if (entries.isEmpty) return const <String>[];
  final List<String> families = <String>[];
  for (final MapEntry<String, Strategy> entry in entries) {
    final String family = handFamily(entry.key);
    if (!families.contains(family)) families.add(family);
  }
  final Map<String, List<MapEntry<String, Strategy>>> buckets =
      <String, List<MapEntry<String, Strategy>>>{};
  for (final String family in families) {
    buckets[family] = <MapEntry<String, Strategy>>[];
  }
  for (final MapEntry<String, Strategy> entry in entries) {
    buckets[handFamily(entry.key)]!.add(entry);
  }
  // Residual exploration mass can make every action nonzero. Prefer rows
  // with multiple actions at >=1% for inspection, without changing the data.
  int mixedOf(MapEntry<String, Strategy> e) =>
      e.value.p.where((double x) => x >= .01).length;
  for (final List<MapEntry<String, Strategy>> bucket in buckets.values) {
    bucket.sort((MapEntry<String, Strategy> a, MapEntry<String, Strategy> b) {
      final int mixed = mixedOf(b).compareTo(mixedOf(a));
      if (mixed != 0) return mixed;
      final int top = b.value.p
          .reduce(math.max)
          .compareTo(a.value.p.reduce(math.max));
      if (top != 0) return top;
      return handNames.indexOf(a.key).compareTo(handNames.indexOf(b.key));
    });
  }
  final List<String> out = <String>[];
  for (int round = 0; out.length < count; round++) {
    bool added = false;
    for (final String family in families) {
      final List<MapEntry<String, Strategy>> bucket = buckets[family]!;
      if (round < bucket.length && out.length < count) {
        out.add(bucket[round].key);
        added = true;
      }
    }
    if (!added) break;
  }
  return out;
}

String _rowLine(Spot spot, int stackMbb) {
  final List<String> parts = <String>[];
  for (final String name in representativeHandNames(
    spot,
    kRepresentativeRows,
  )) {
    final Strategy row = spot.hands[name]!;
    final List<String> actions = <String>[
      for (int k = 0; k < spot.actions.length; k++)
        '${choiceLabel(spot, k, stackMbb)} ${percentage(row.p[k])}',
    ];
    final String ev = row.evBb == null
        ? ''
        : ' (ev ${row.evBb!.map((double x) => x.toStringAsFixed(2)).join('/')})';
    parts.add('$name ${actions.join(', ')}$ev');
  }
  return parts.join(' · ');
}

/// CLI entry: audits each path in [args]. Returns 0 only when at least one
/// file was given and every file is a valid pack. Sinks are injectable so
/// tests can stay quiet.
int auditMain(
  List<String> args, {
  void Function(String line)? out,
  void Function(String line)? err,
}) {
  final void Function(String line) emit = out ?? stdout.writeln;
  final void Function(String line) fail = err ?? stderr.writeln;
  if (args.isEmpty) {
    fail('usage: dart run tool/audit_preflop.dart <pack.json> [more.json ...]');
    return 1;
  }
  bool ok = true;
  for (final String path in args) {
    try {
      final file = File(path);
      if (file.lengthSync() > maxPackBytes) {
        throw const FormatException('file exceeds 8 MiB');
      }
      emit(auditPack(file.readAsStringSync(), path));
    } on FileSystemException catch (e) {
      fail('$path: unreadable file (${e.osError?.message ?? e.message})');
      ok = false;
    } on FormatException catch (e) {
      fail('$path: invalid pack — ${e.message}');
      ok = false;
    }
  }
  return ok ? 0 : 1;
}

void main(List<String> args) => exit(auditMain(args));
