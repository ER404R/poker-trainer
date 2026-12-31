// Compare two private solver runs, not against an external poker reference.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:poker_trainer/packs/classes.dart';
import 'package:poker_trainer/packs/labels.dart';
import 'package:poker_trainer/packs/pack.dart';

bool _same<T>(List<T> a, List<T> b) =>
    a.length == b.length && a.indexed.every((e) => e.$2 == b[e.$1]);

Map _settings(Pack pack) {
  final s = pack.source['settings'];
  if (s is! Map ||
      s['config'] is! Map ||
      s['iterations'] is! int ||
      s['modelGapsBb'] is! List ||
      (s['modelGapsBb'] as List).length != pack.seats.length ||
      !(s['modelGapsBb'] as List).every((v) => v is num && v.isFinite)) {
    throw const FormatException('Expected GTOpen settings and per-seat gaps.');
  }
  return s;
}

String compareRuns(Pack before, Pack after) {
  final a = _settings(before);
  final b = _settings(after);
  // The pinned exporter writes config keys in a stable order. Fail closed
  // rather than comparing superficially similar spots in different games.
  if (before.id != after.id ||
      !_same(before.seats, after.seats) ||
      before.tree != after.tree ||
      before.stackMbb != after.stackMbb ||
      before.source['solverBuild'] != after.source['solverBuild'] ||
      before.source['postflopModel'] != after.source['postflopModel'] ||
      jsonEncode(a['config']) != jsonEncode(b['config']) ||
      (
            before.rake.percent,
            before.rake.capMbb,
            before.rake.rule,
            before.rake.dropMbb,
          ) !=
          (
            after.rake.percent,
            after.rake.capMbb,
            after.rake.rule,
            after.rake.dropMbb,
          )) {
    throw const FormatException('Different game or solver configuration.');
  }
  final nodes = {for (final spot in before.nodes) spot.id: spot};
  final out = StringBuffer()
    ..writeln(
      '${before.key} → ${after.key}: ${a['iterations']} → ${b['iterations']} iterations',
    )
    ..writeln('Model best-response gaps (BB):');
  for (final (i, seat) in before.seats.indexed) {
    out.writeln('$seat: ${a['modelGapsBb'][i]} → ${b['modelGapsBb'][i]}');
  }
  var rows = 0, changedReach = 0;
  for (final spot in after.nodes) {
    final old = nodes.remove(spot.id);
    if (old == null ||
        old.actor != spot.actor ||
        !_same(old.history, spot.history) ||
        !_same(old.actions, spot.actions) ||
        old.hands.length != handNames.length ||
        spot.hands.length != handNames.length) {
      throw FormatException('Different coverage or actions at ${spot.id}.');
    }
    double weighted = 0, total = 0, peak = 0;
    String largest = 'none';
    for (final name in handNames) {
      final x = old.hands[name]!;
      final y = spot.hands[name]!;
      if (x.reachable != y.reachable) changedReach++;
      if (!x.reachable || !y.reachable) continue;
      if (x.reach == null || y.reach == null) {
        throw FormatException('Missing reach at ${spot.id} $name.');
      }
      // Total variation: the fraction of decisions that must be reassigned.
      // The shared reach downweights rows rare in either revision.
      final weight = comboCount(name) * math.min(x.reach!, y.reach!);
      if (weight <= 0) continue;
      var delta = 0.0;
      for (var i = 0; i < x.p.length; i++) {
        delta += (x.p[i] - y.p[i]).abs() / 2;
      }
      rows++;
      total += weight;
      weighted += weight * delta;
      if (delta > peak) {
        peak = delta;
        largest = name;
      }
    }
    if (total == 0) throw FormatException('No shared reach at ${spot.id}.');
    out.write(
      '${spot.id}: moved ${percentage(weighted / total)}, peak ${percentage(peak)} ($largest)',
    );
    final start = aggregateOpen(old), end = aggregateOpen(spot);
    if (start != null && end != null) {
      out.write(', open ${percentage(start)} → ${percentage(end)}');
    }
    out.writeln();
  }
  if (nodes.isNotEmpty) throw const FormatException('Different spot sets.');
  out.writeln(
    '${after.nodes.length} spots, $rows shared positive-reach rows; '
    '$changedReach changed reachability. Stability is not verification.',
  );
  return out.toString();
}

void main(List<String> args) {
  try {
    if (args.length != 2) {
      throw const FormatException(
        'Usage: dart run tool/gtopen/compare.dart earlier.json later.json',
      );
    }
    Pack read(String path) {
      final file = File(path);
      if (file.lengthSync() > maxPackBytes) {
        throw const FormatException('File exceeds 8 MiB.');
      }
      return validatePack(file.readAsStringSync());
    }

    stdout.write(compareRuns(read(args.first), read(args.last)));
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
  } on FileSystemException catch (e) {
    stderr.writeln(e);
    exitCode = 1;
  }
}
