// Convert private 6-max/100 BB position charts, not a solver export.
// The input and action order are documented in docs/PREFLOP.md.
import 'dart:convert';
import 'dart:io';

import 'package:poker_trainer/packs/betting.dart';
import 'package:poker_trainer/packs/classes.dart';
import 'package:poker_trainer/packs/pack.dart';

final kSeats = seatsFor(6);
final kOpeningSeats = kSeats.take(kSeats.length - 1);
const _threeBet = 9000, _fourBet = 27000;

Never _fail(String path, String message) =>
    throw FormatException('$path: $message');

Map<String, dynamic> _object(
  Object? value,
  String path, {
  Set<String>? fields,
}) {
  if (value is! Map<String, dynamic>) _fail(path, 'expected a JSON object');
  if (fields != null) {
    for (final key in value.keys) {
      if (!fields.contains(key)) _fail('$path/$key', 'unknown field');
    }
  }
  return value;
}

Map<String, Object> _hands(Object? input, String path, int actionCount) {
  final rows = _object(input, path);
  if (rows.isEmpty) _fail(path, 'at least one hand is required');
  final result = <String, Object>{};
  for (final MapEntry(key: hand, value: weights) in rows.entries) {
    final at = '$path/$hand';
    if (!handNames.contains(hand)) _fail(at, 'invalid hand class');
    if (weights is! List || weights.length != actionCount) {
      _fail(at, 'expected $actionCount percentages');
    }
    final p = <double>[];
    for (final pct in weights) {
      if (pct is! num || !pct.isFinite || pct < 0 || pct > 100) {
        _fail(at, 'percentage must be within 0..100');
      }
      p.add(pct / 100);
    }
    if ((1 - p.reduce((a, b) => a + b)).abs() > kProbabilityTolerance) {
      _fail(at, 'percentages must sum to 100');
    }
    // Missing classes, EVs and reach are unknown, not zero.
    result[hand] = {'p': p};
  }
  return result;
}

Map<String, Object> _spot(Object? input, String path) {
  final range = _object(
    input,
    path,
    fields: {'opener', 'defender', 'threeBettor', 'hands'},
  );
  final opener = range['opener'];
  if (opener is! String || !kOpeningSeats.contains(opener)) {
    _fail('$path/opener', 'expected a seat before BB');
  }
  final first = kSeats.indexOf(opener);
  final facingOpen = range.containsKey('defender');
  final facingThreeBet = range.containsKey('threeBettor');
  if (facingOpen && facingThreeBet) {
    _fail(path, 'defender and threeBettor are mutually exclusive');
  }
  final history = <List<Object>>[
    for (final seat in kSeats.take(first)) [seat, 'fold', 0],
  ];
  var actor = opener;
  var id = '${opener.toLowerCase()}-rfi';
  var raiseTo = openToMbb;
  if (facingOpen || facingThreeBet) {
    final field = facingOpen ? 'defender' : 'threeBettor';
    final second = range[field];
    if (second is! String || kSeats.indexOf(second) <= first) {
      _fail('$path/$field', 'must act after the opener');
    }
    id = '${opener.toLowerCase()}-vs-${second.toLowerCase()}';
    history.add([opener, 'raise', openToMbb]);
    for (final seat in kSeats.skip(first + 1)) {
      if (seat == second) {
        if (facingOpen) break; // The defender acts now.
        history.add([second, 'raise', _threeBet]);
      } else {
        history.add([seat, 'fold', 0]);
      }
    }
    if (facingOpen) {
      actor = second;
      raiseTo = _threeBet;
    } else {
      id += '-3bet';
      raiseTo = _fourBet;
    }
  }
  final actions = [
    {'id': 'fold'},
    if (facingOpen || facingThreeBet) {'id': 'call'},
    {'id': 'raise', 'toMbb': raiseTo},
  ];
  return {
    'id': id,
    'actor': actor,
    'history': history,
    'actions': actions,
    'hands': _hands(range['hands'], '$path/hands', actions.length),
  };
}

Pack convertPositionRanges(String raw) {
  if (raw.length > maxPackBytes || utf8.encode(raw).length > maxPackBytes) {
    _fail('root', 'input exceeds $maxPackBytes bytes');
  }
  final root = _object(
    jsonDecode(raw),
    'root',
    fields: {'packId', 'revision', 'source', 'ranges'},
  );
  const fields = {'name', 'attribution', 'permittedUse'};
  final source = _object(root['source'], 'source', fields: fields);
  for (final field in fields) {
    final value = source[field];
    if (value is! String || value.trim().isEmpty) {
      _fail('source/$field', 'must be a non-empty string');
    }
  }
  final ranges = root['ranges'];
  if (ranges is! List || ranges.isEmpty || ranges.length > 35) {
    _fail('ranges', 'expected 1 to 35 position charts');
  }
  // Shared validator handles IDs, revision, duplicate decisions and replay.
  return validatePack(
    jsonEncode({
      'schemaVersion': 1,
      'packId': root['packId'],
      'revision': root['revision'],
      'status': 'unverified',
      'seats': kSeats,
      'stackMbb': 100000,
      'blindsMbb': [sbMbb, bbMbb],
      'anteMbb': 0,
      'openToMbb': openToMbb,
      'rake': {'percent': 0, 'capMbb': 0, 'rule': 'none', 'dropMbb': 0},
      'tree': 'Position charts · 3 / 9 / 27 BB · no callers',
      'source': {...source, 'redistributable': false, 'personalBackup': false},
      'nodes': [
        for (final (i, range) in ranges.indexed) _spot(range, 'ranges/$i'),
      ],
    }),
  );
}

int convertMain(
  List<String> args, {
  void Function(String)? out,
  void Function(String)? err,
}) {
  final fail = err ?? stderr.writeln;
  if (args.length != 2) {
    fail('usage: dart run tool/position_ranges.dart input.json output.json');
    return 1;
  }
  final input = File(args.first), output = File(args.last);
  try {
    if (FileSystemEntity.typeSync(output.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      fail('${output.path}: refusing to overwrite an existing file');
      return 1;
    }
    if (!input.existsSync()) {
      fail('${input.path}: unreadable file');
      return 1;
    }
    if (input.lengthSync() > maxPackBytes) {
      fail('${input.path}: input exceeds ${maxPackBytes ~/ (1024 * 1024)} MiB');
      return 1;
    }
    final pack = convertPositionRanges(input.readAsStringSync());
    output.createSync(exclusive: true);
    output.writeAsStringSync(pack.raw);
    (out ?? stdout.writeln)(
      '${output.path}: ${pack.nodes.length} spots converted',
    );
    return 0;
  } on FileSystemException catch (e) {
    fail('file error — ${e.osError?.message ?? e.message}');
  } on FormatException catch (e) {
    fail('invalid chart — ${e.message}');
  }
  return 1;
}

void main(List<String> args) => exitCode = convertMain(args);
