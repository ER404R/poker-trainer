import 'dart:convert';
import 'dart:isolate';

import 'package:drift/drift.dart';

import '../maths/exercises.dart';
import '../packs/classes.dart';
import '../study/types.dart';

const maxBackupBytes = 32 * 1024 * 1024;
// This is an allow-list, not a SQL dump. Names from the file never enter SQL.
// Sessions only: the bundled chart ships with the app, so packs are never
// part of a backup.
const _tables = {
  'study_runs': 'id profile seed started mode prompts cursor finished seconds remaining unlimited filters version',
  'study_answers': 'run idx response',
  'drawings': 'id profile node created date vectors',
  'preferences': 'key value',
};

class Archive {
  Archive._(this._data);
  final Json _data;
  Iterable<Json> rows(String table) => (_data[table] as List).cast<Json>();
  String get description =>
      '${rows('study_runs').length} study sessions · '
      '${rows('study_answers').length} responses · '
      '${rows('drawings').length} drawings · '
      '${rows('preferences').length} settings and records';
}

Future<Uint8List> exportBackup(GeneratedDatabase db) async {
  final data = await db.transaction(() async {
    return <String, dynamic>{
      'version': 1,
      for (final t in _tables.keys)
        t: [
          for (final row in await db.customSelect('SELECT * FROM $t').get())
            row.data,
        ],
    };
  });
  return _encode(data);
}

Future<Uint8List> _encode(Json data) => Isolate.run(() {
  final bytes = utf8.encode(jsonEncode(data));
  _require(bytes.length <= maxBackupBytes, 'Backup exceeds 32 MiB.');
  return bytes;
});

void _require(bool valid, String problem) {
  if (!valid) throw FormatException(problem);
}

Future<Archive> previewBackup(Uint8List bytes) => Isolate.run(() {
  _require(bytes.length <= maxBackupBytes, 'Backup exceeds 32 MiB.');
  try {
    final data = jsonDecode(utf8.decode(bytes)) as Json;
    _require(data['version'] == 1, 'Unsupported backup version.');
    // Older backups carried pack tables and an active key; the extra keys
    // are ignored and the sessions still restore.
    final archive = Archive._(data);
    for (final e in _tables.entries) {
      final columns = e.value.split(' ');
      final ids = <Object>{};
      for (final row in archive.rows(e.key)) {
        _require(
          row.length == columns.length && columns.every(row.containsKey),
          'Malformed ${e.key} record.',
        );
        final id = row['id'] ?? row['key'];
        if (id != null) {
          _require(ids.add(id), 'Duplicate ${e.key} record.');
        }
        for (final v in row.entries) {
          final ok = switch (v.key) {
            'active' ||
            'finished' ||
            'unlimited' => v.value == 0 || v.value == 1,
            'started' ||
            'created' => v.value is int && _validTimestamp(v.value),
            'date' || 'local_date' => v.value is String && _validDay(v.value),
            'profile' || 'node' || 'mode' || 'key' => v.value is String,
            'response' ||
            'prompts' ||
            'vectors' ||
            'value' ||
            'filters' => v.value is String && jsonDecode(v.value) != null,
            _ => v.value is int,
          };
          _require(ok, 'Invalid ${e.key}.${v.key}');
        }
      }
    }
    _validateStudy(archive);
    return archive;
  } on FormatException {
    rethrow;
  } on Object {
    throw const FormatException(
      'Malformed backup. Choose a Poker Trainer JSON export.',
    );
  }
});

/// Shape validation only: the chart ships with the app, so the backup never
/// carries pack data to validate questions against.
void _validateStudy(Archive a) {
  final answers = <int, Map<int, Attempt>>{};
  for (final r in a.rows('study_answers')) {
    final set = answers.putIfAbsent(r['run'], () => {});
    _require(!set.containsKey(r['idx']), 'Repeated response.');
    set[r['idx']] = Attempt.fromJson(jsonDecode(r['response']));
  }
  var pending = 0;
  final unfinished = <String>{};
  for (final r in a.rows('study_runs')) {
    final mode = Mode.values.byName(r['mode']);
    final questions = (jsonDecode(r['prompts']) as List)
        .cast<Json>()
        .map(Prompt.fromJson)
        .toList();
    final set = answers.remove(r['id']) ?? <int, Attempt>{};
    final int cursor = r['cursor'];
    final active = r['finished'] == 0;
    if (active && mode.assessment) pending++;
    if (active) {
      _require(unfinished.add(r['profile']), 'Multiple unfinished sessions.');
    }
    _require(
      r['version'] == 1 &&
          _filters(jsonDecode(r['filters'])) &&
          (!mode.assessment || r['unlimited'] == 0) &&
          r['seconds'] >= 0 &&
          r['remaining'] >= 0 &&
          r['remaining'] <= r['seconds'] &&
          cursor >= 0 &&
          questions.isNotEmpty &&
          (!active || cursor < questions.length) &&
          set.length <= questions.length &&
          (set.length == cursor ||
              active && !mode.assessment && set.length == cursor + 1),
      'Broken study progress.',
    );
    for (final (i, p) in questions.indexed) {
      _require(
        holdings(p.hand).contains((p.first, p.second)) &&
            p.ticket >= 0 &&
            p.ticket < 100,
        'Unknown question.',
      );
      if (i >= set.length) continue;
      final response = set[i]!;
      final answered = response.status == 'answered';
      _require(
        _validDay(response.date) &&
            _validTimestamp(response.utcMs) &&
            {'answered', 'skipped', 'timeout'}.contains(response.status) &&
            (answered && p.mode == Mode.frequency) ==
                (response.split != null) &&
            (answered && p.mode != Mode.frequency) ==
                (response.choice != null) &&
            (response.choice == null || response.choice! >= 0) &&
            (response.split == null || _valid(response.split!, null)),
        'Invalid response.',
      );
    }
  }
  _require(pending <= 1 && answers.isEmpty, 'Unmatched study answers.');
  for (final row in a.rows('drawings')) {
    _require(_validDay(row['date']), 'Malformed drawing date.');
    for (final e in (jsonDecode(row['vectors']) as Json).entries) {
      _require(
        handNames.contains(e.key) &&
            _valid((e.value as List).cast<double>(), null),
        'Invalid drawing.',
      );
    }
  }
  for (final row in a.rows('preferences')) {
    final value = jsonDecode(row['value']);
    final String key = row['key'];
    _require(value is Json, 'Malformed settings.');
    if (key == mathKey) {
      _require(validMaths(value), 'Invalid maths history.');
    }
    if (key.startsWith('train:')) {
      _require(_filters(value), 'Invalid training filters.');
    }
  }
}

bool _validTimestamp(int ms) => ms >= 0 && ms <= 253402300799999;

bool _validDay(String s) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)) return false;
  final date = DateTime.tryParse('${s}T00:00:00Z');
  return date != null && dayOf(date) == s;
}

bool _filters(Json prefs) {
  final mode = prefs['mode'];
  final count = prefs['count'];
  if (mode != null &&
      !{
        'learn',
        'drill',
        'test',
        'frequency',
        'rng',
        'boundary',
      }.contains(mode)) {
    return false;
  }
  if (count != null &&
      (count is! int ||
          !{0, 10, 25, 50, 100}.contains(count) ||
          count == 0 && mode == 'test')) {
    return false;
  }
  if ((prefs['excludeObvious'] ?? false) is! bool ||
      (prefs['seconds'] ?? 0) is! int ||
      !{0, 5, 10, 20, 30, 60}.contains(prefs['seconds'] ?? 0)) {
    return false;
  }
  return true;
}

bool _valid(List<double> v, Object? spot) =>
    v.every((p) => p.isFinite && p >= 0 && p <= 1) &&
    (v.fold<double>(0, (n, p) => n + p) - 1).abs() < 1e-6;

/// Sessions only: wipe the four study tables and insert the file's rows.
/// The bundled chart ships with the app, so nothing else is touched.
Future<void> restoreBackup(
  GeneratedDatabase db,
  Archive archive,
) => db.transaction(() async {
  for (final table in _tables.keys.toList().reversed) {
    await db.customStatement('DELETE FROM $table');
  }
  for (final t in _tables.entries) {
    final columns = t.value.split(' ');
    final sql =
        'INSERT INTO ${t.key} (${columns.join(',')}) VALUES (${List.filled(columns.length, '?').join(',')})';
    for (final row in archive.rows(t.key)) {
      await db.customStatement(sql, [for (final c in columns) row[c]]);
    }
  }
});
