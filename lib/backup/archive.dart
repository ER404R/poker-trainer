import 'dart:convert';
import 'dart:isolate';

import 'package:drift/drift.dart';

import '../maths/exercises.dart';
import '../packs/catalog.dart';
import '../packs/classes.dart';
import '../packs/pack.dart';
import '../study/types.dart';

const maxBackupBytes = 32 * 1024 * 1024;
// This is an allow-list, not a SQL dump. Names from the file never enter SQL.
const _tables = {
  'demo_sessions':
      'id seed started_utc_ms local_date demo_pack current_index active',
  'demo_prompts': 'id session_id position hand_name combos raise fold_ev raise_ev first_card second_card',
  'demo_attempts':
      'id session_id prompt_index raised answered_utc_ms local_date',
  'study_runs': 'id profile seed started mode prompts cursor finished seconds remaining unlimited filters version',
  'study_answers': 'run idx response',
  'drawings': 'id profile node created date vectors',
  'preferences': 'key value',
};

class Archive {
  Archive._(this._data, this.packs, this.omitted);
  final Json _data;
  final Map<String, Pack> packs;
  final Map<String, String> omitted;
  String? get active => _data['active'];
  Iterable<Json> rows(String table) => (_data[table] as List).cast<Json>();
  String get description =>
      '${packs.length} included profiles · '
      '${rows('demo_sessions').length} demo sessions · '
      '${rows('study_runs').length} study sessions · '
      '${rows('study_answers').length} responses · '
      '${rows('drawings').length} drawings · '
      '${rows('preferences').length} settings and records';
}

bool _allowed(Pack p) =>
    p.source['redistributable'] == true || p.source['personalBackup'] == true;

Future<Uint8List> exportBackup(GeneratedDatabase db) async {
  final data = await db.transaction(() async {
    final catalog = Catalog(db);
    final contents = <String, String>{}, omitted = <String, String>{};
    String? active;
    for (final profile in await catalog.list()) {
      if (profile.active) active = profile.key;
      final p = await catalog.load(profile.key);
      if (_allowed(p)) {
        contents[p.key] = p.raw;
      } else {
        omitted[p.key] = p.digest;
      }
    }
    return <String, dynamic>{
      'version': 1,
      'active': active,
      'packs': contents,
      'omitted': omitted,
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
    final omitted = (data['omitted'] as Json).cast<String, String>();
    final packs = <String, Pack>{};
    for (final e in (data['packs'] as Json).entries) {
      final pack = validatePack(e.value);
      _require(
        pack.key == e.key && !omitted.containsKey(e.key) && _allowed(pack),
        'Wrong or restricted revision.',
      );
      packs[pack.key] = pack;
    }
    final archive = Archive._(data, packs, omitted);
    _require(
      archive.active == null ||
          packs.containsKey(archive.active) ||
          omitted.containsKey(archive.active),
      'Unknown active revision.',
    );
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
            'fold_ev' || 'raise_ev' =>
              v.value == null || v.value is num && (v.value as num).isFinite,
            'raise' => v.value is num && v.value >= 0 && v.value <= 1,
            'active' ||
            'finished' ||
            'unlimited' ||
            'raised' => v.value == 0 || v.value == 1,
            'started' ||
            'started_utc_ms' ||
            'answered_utc_ms' ||
            'created' => v.value is int && _validTimestamp(v.value),
            'local_date' => v.value is String && _validDay(v.value),
            'demo_pack' ||
            'hand_name' ||
            'first_card' ||
            'second_card' ||
            'profile' ||
            'node' ||
            'mode' ||
            'key' ||
            'date' => v.value is String,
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
    _validateDemo(archive);
    _validateStudy(archive, packs);
    return archive;
  } on FormatException {
    rethrow;
  } on Object {
    throw const FormatException(
      'Malformed backup. Choose a Poker Trainer JSON export.',
    );
  }
});

void _validateDemo(Archive a) {
  final sessions = {for (final row in a.rows('demo_sessions')) row['id']: row};
  _require(
    sessions.values.where((s) => s['active'] == 1).length <= 1,
    'Multiple unfinished demos.',
  );
  final prompts = <int, Set<int>>{}, attempts = <int, Set<int>>{};
  for (final p in a.rows('demo_prompts')) {
    final int i = p['position'], id = p['session_id'];
    final legal = holdings(p['hand_name']);
    _require(
      sessions.containsKey(id) &&
          i >= 0 &&
          i < 10 &&
          (prompts[id] ??= {}).add(i) &&
          comboCount(p['hand_name']) == p['combos'] &&
          (legal.contains((p['first_card'], p['second_card'])) ||
              legal.contains((p['second_card'], p['first_card']))),
      'Bad demo hand.',
    );
  }
  for (final r in a.rows('demo_attempts')) {
    final int id = r['session_id'];
    _require(
      sessions.containsKey(id) && (attempts[id] ??= {}).add(r['prompt_index']),
      'Invalid demo response.',
    );
  }
  for (final s in sessions.values) {
    final int id = s['id'], i = s['current_index'];
    final set = attempts[id] ?? <int>{};
    _require(
      i >= 0 &&
          i <= 10 &&
          (i < 10) == (s['active'] == 1) &&
          prompts[id]?.length == 10 &&
          set.every((k) => k >= 0 && k <= i && k < 10) &&
          List.generate(i, (i) => i).every(set.contains),
      'Broken demo progress.',
    );
  }
}

void _validateStudy(Archive a, Map<String, Pack> packs) {
  final answers = <int, Map<int, Attempt>>{};
  for (final r in a.rows('study_answers')) {
    final set = answers.putIfAbsent(r['run'], () => {});
    _require(!set.containsKey(r['idx']), 'Repeated response.');
    set[r['idx']] = Attempt.fromJson(jsonDecode(r['response']));
  }
  var pending = 0;
  final unfinished = <String>{};
  for (final r in a.rows('study_runs')) {
    final pack = packs[r['profile']];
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
          (pack != null || a.omitted.containsKey(r['profile'])) &&
          _filters(jsonDecode(r['filters']), pack) &&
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
      final spot = pack?.nodes.singleWhere((s) => s.id == p.node);
      _require(
        (spot == null || spot.hands[p.hand]?.reachable == true) &&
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
            (response.choice == null ||
                (response.choice! >= 0 &&
                    (spot == null ||
                        response.choice! < spot.actions.length))) &&
            (response.split == null || _valid(response.split!, spot)),
        'Invalid response.',
      );
    }
  }
  _require(pending <= 1 && answers.isEmpty, 'Unmatched study answers.');
  for (final row in a.rows('drawings')) {
    final pack = packs[row['profile']];
    _require(
      _validDay(row['date']) &&
          (pack != null || a.omitted.containsKey(row['profile'])),
      'Drawing without pack.',
    );
    final spot = pack?.nodes.singleWhere((s) => s.id == row['node']);
    for (final e in (jsonDecode(row['vectors']) as Json).entries) {
      _require(
        handNames.contains(e.key) &&
            _valid((e.value as List).cast<double>(), spot),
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
      _require(
        _filters(value, packs[key.substring(6)]),
        'Invalid training filters.',
      );
    }
  }
}

bool _validTimestamp(int ms) => ms >= 0 && ms <= 253402300799999;

bool _validDay(String s) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)) return false;
  final date = DateTime.tryParse('${s}T00:00:00Z');
  return date != null && dayOf(date) == s;
}

bool _filters(Json prefs, Pack? pack) {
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
  final String? node = prefs['node'],
      actor = prefs['actor'],
      scenario = prefs['scenario'];
  if (node == null && actor == null && scenario == null) return true;
  return pack == null ||
      pack.nodes.any(
        (s) =>
            (node == null || s.id == node) &&
            (actor == null || s.actor == actor) &&
            (scenario == null || s.state.scenario == scenario) &&
            s.hands.values.any((h) => h.reachable),
      );
}

bool _valid(List<double> v, Spot? spot) =>
    (spot == null || spot.actions.length == v.length) &&
    v.every((p) => p.isFinite && p >= 0 && p <= 1) &&
    (v.fold<double>(0, (n, p) => n + p) - 1).abs() < 1e-6;

/// Keep previously verified local revisions only if their full digest matches.
/// A backup can never grant verification. Omitted dependencies must already
/// exist locally, or restoring would strand the user's references.
Future<void> restoreBackup(
  GeneratedDatabase db,
  Archive archive,
) => db.transaction(() async {
  final catalog = Catalog(db);
  final local = {for (final p in await catalog.list()) p.key: p};
  final packs = {...archive.packs};
  for (final e in archive.omitted.entries) {
    if (local[e.key]?.digest != e.value) {
      throw StateError(
        'Install ${e.key} with matching content before restore.',
      );
    }
    packs[e.key] = await catalog.load(e.key);
  }
  _validateStudy(archive, packs);
  for (final row in archive.rows('study_runs')) {
    if (row['finished'] == 0 && Mode.values.byName(row['mode']).assessment) {
      final p = packs[row['profile']]!;
      final profile = local[p.key];
      if (!p.demo &&
          !(profile?.verified == true && profile?.digest == p.digest)) {
        throw StateError(
          'Verify ${p.key} locally before restoring an unfinished test.',
        );
      }
    }
  }
  await catalog.activate(null);
  for (final p in local.values) {
    if (packs[p.key]?.digest == p.digest) continue;
    if (packs.containsKey(p.key)) {
      throw StateError('Conflicting revision: ${p.key}');
    }
    await db.customStatement('DELETE FROM pack_nodes WHERE pack_key=?', [
      p.key,
    ]);
    await db.customStatement('DELETE FROM packs WHERE key=?', [p.key]);
  }
  for (final pack in archive.packs.values) {
    if (!local.containsKey(pack.key)) await catalog.install(pack);
  }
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
  await catalog.activate(archive.active);
});
