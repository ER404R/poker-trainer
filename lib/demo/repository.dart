/// Milestone 1 demo session persistence (spec §8): a versioned Drift schema
/// over SQLite, ordered prompts, transactional unique attempts, immutable deal
/// snapshots (frequencies and EVs), UTC timestamps with a separate local
/// study date, one active session, and demo identity per session.
///
/// Uses Drift custom SQL statements only — no code generation, so no extra
/// dev dependencies are required.
library;

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../study/store.dart';
import 'model.dart';

/// v1 demo, v2 pack catalog, v3 training sessions and drawings, v4 single
/// bundled chart (the pack catalog tables are dropped, not created).
const int kDemoSchemaVersion = 4;

/// The pack machinery of earlier versions, dropped for existing installs.
const List<String> _retiredTables = ['packs', 'pack_nodes', 'active_profile'];

class _DemoDb extends GeneratedDatabase {
  _DemoDb(super.executor);

  /// No code-generated tables: all queries are custom SQL statements.
  @override
  Iterable<TableInfo> get allTables => const [];

  @override
  int get schemaVersion => kDemoSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await customStatement('''
CREATE TABLE demo_sessions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  seed INTEGER NOT NULL,
  started_utc_ms INTEGER NOT NULL,
  local_date TEXT NOT NULL,
  demo_pack TEXT NOT NULL,
  current_index INTEGER NOT NULL DEFAULT 0,
  active INTEGER NOT NULL DEFAULT 1
)''');
      // Spec §8: one active session at a time.
      await customStatement(
        'CREATE UNIQUE INDEX demo_sessions_one_active ON demo_sessions (active) WHERE active = 1',
      );
      // Ordered prompts with an immutable snapshot of the deal so old
      // results keep the reference data they were produced against.
      await customStatement('''
CREATE TABLE demo_prompts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id INTEGER NOT NULL,
  position INTEGER NOT NULL,
  hand_name TEXT NOT NULL,
  combos INTEGER NOT NULL,
  raise REAL NOT NULL,
  fold_ev REAL,
  raise_ev REAL,
  first_card TEXT NOT NULL,
  second_card TEXT NOT NULL,
  UNIQUE (session_id, position)
)''');
      // Spec §8: attempts are unique per prompt and committed with the
      // progress update in one transaction.
      await customStatement('''
CREATE TABLE demo_attempts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id INTEGER NOT NULL,
  prompt_index INTEGER NOT NULL,
  raised INTEGER NOT NULL,
  answered_utc_ms INTEGER NOT NULL,
  local_date TEXT NOT NULL,
  UNIQUE (session_id, prompt_index)
)''');
      await StudyStore.create(this);
    },
    onUpgrade: (migrator, from, to) async {
      // Additive v1 -> v3: the demo tables are untouched; the training
      // tables are added alongside them, preserving existing sessions.
      if (from < 3) await StudyStore.create(this);
      // v4: the app ships one bundled chart; the pack machinery is gone.
      // Idempotent for installs that never had the tables.
      for (final table in _retiredTables) {
        await customStatement('DROP TABLE IF EXISTS $table');
      }
    },
  );
}

/// Persistence for demo drill sessions. The default constructor stores the
/// database in the app documents directory (Android and Linux via
/// drift_flutter); [DemoRepository.memory] is an isolated in-memory database
/// for tests; [DemoRepository.withPath] targets an explicit file (tests of
/// restart recovery on desktop).
class DemoRepository {
  DemoRepository() : _db = _DemoDb(driftDatabase(name: 'poker_trainer_demo'));

  DemoRepository.memory() : _db = _DemoDb(NativeDatabase.memory());

  DemoRepository.withPath(String path)
    : _db = _DemoDb(NativeDatabase(File(path)));

  final _DemoDb _db;

  /// The shared database: the single owner of demo sessions, study runs,
  /// drawings and preferences.
  GeneratedDatabase get database => _db;

  /// All sessions, newest first, including unfinished ones (spec §1: review
  /// a saved session after restart). One query: sessions joined with
  /// their ordered prompts and matching attempts, grouped in Dart.
  Future<List<Session>> history() async {
    final rows = await _db.customSelect('''
SELECT s.id AS session_id,
       s.started_utc_ms,
       s.current_index,
       p.position,
       p.hand_name,
       p.combos,
       p.raise,
       p.fold_ev,
       p.raise_ev,
       p.first_card,
       p.second_card,
       a.raised AS raised
FROM demo_sessions s
JOIN demo_prompts p ON p.session_id = s.id
LEFT JOIN demo_attempts a
  ON a.session_id = s.id AND a.prompt_index = p.position
ORDER BY s.id DESC, p.position''').get();
    // Group rows (already ordered by session id desc, then position) into
    // Sessions. Each Session is built once at flush time from copied lists,
    // so clearing the accumulators cannot mutate an earlier result.
    final result = <Session>[];
    var currentId = -1;
    var startedMs = 0;
    var currentIndex = 0;
    final prompts = <Deal>[];
    final answers = <bool>[];
    void flush() {
      result.add(
        Session(
          id: currentId,
          started: DateTime.fromMillisecondsSinceEpoch(startedMs, isUtc: true),
          prompts: List<Deal>.of(prompts),
          answers: List<bool>.of(answers),
          index: currentIndex,
        ),
      );
    }

    for (final row in rows) {
      final data = row.data;
      final id = data['session_id']! as int;
      if (id != currentId) {
        if (currentId != -1) flush();
        currentId = id;
        startedMs = data['started_utc_ms']! as int;
        currentIndex = data['current_index']! as int;
        prompts.clear();
        answers.clear();
      }
      prompts.add(
        Deal(
          Hand(
            name: data['hand_name']! as String,
            combos: data['combos']! as int,
            raise: data['raise']! as double,
            foldEv: data['fold_ev'] as double?,
            raiseEv: data['raise_ev'] as double?,
          ),
          data['first_card']! as String,
          data['second_card']! as String,
        ),
      );
      final raised = data['raised'] as int?;
      if (raised != null) answers.add(raised == 1);
    }
    if (currentId != -1) flush();
    return result;
  }

  /// Starts a new session from [seed]. Rejects while another session is
  /// still active (the UI offers Continue instead) so no session is silently
  /// abandoned mid-flight.
  Future<void> start(int seed) async {
    final now = DateTime.now();
    final prompts = deals(seed);
    await _db.transaction(() async {
      final active = await _db
          .customSelect('SELECT id FROM demo_sessions WHERE active = 1')
          .get();
      if (active.isNotEmpty) {
        throw StateError(
          'Session ${active.first.data['id']} is still active; continue or finish it first.',
        );
      }
      final id = await _db.customInsert(
        'INSERT INTO demo_sessions (seed, started_utc_ms, local_date, demo_pack) VALUES (?, ?, ?, ?)',
        variables: [
          Variable<int>(seed),
          Variable<int>(now.millisecondsSinceEpoch),
          Variable<String>(_localDate(now)),
          Variable<String>(kDemoPackId),
        ],
      );
      for (var i = 0; i < prompts.length; i++) {
        final deal = prompts[i];
        final hand = deal.hand;
        await _db.customStatement(
          'INSERT INTO demo_prompts (session_id, position, hand_name, combos, raise, fold_ev, raise_ev, first_card, second_card) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            id,
            i,
            hand.name,
            hand.combos,
            hand.raise,
            hand.foldEv,
            hand.raiseEv,
            deal.first,
            deal.second,
          ],
        );
      }
    });
  }

  /// Records the answer for the prompt at [index]. Rejects stale submits
  /// (wrong index) and double submits (an attempt already exists).
  Future<void> answer(int id, int index, bool raised) async {
    await _db.transaction(() async {
      final session = await _sessionRow(id);
      if (session == null) throw StateError('Unknown session $id.');
      final current = session['current_index']! as int;
      if (current >= promptsPerSession) {
        throw StateError('Session $id is already finished.');
      }
      if (index != current) {
        throw StateError('Stale answer: expected index $current, got $index.');
      }
      final existing = await _attemptsFor(id, index);
      if (existing.isNotEmpty) {
        throw StateError('Prompt $index already answered.');
      }
      final now = DateTime.now();
      await _db.customStatement(
        'INSERT INTO demo_attempts (session_id, prompt_index, raised, answered_utc_ms, local_date) VALUES (?, ?, ?, ?, ?)',
        [
          id,
          index,
          raised ? 1 : 0,
          now.toUtc().millisecondsSinceEpoch,
          _localDate(now),
        ],
      );
    });
  }

  /// Advances past the answered prompt at [index]. The final next (index 9)
  /// sets the index to 10 and finishes the session.
  Future<void> next(int id, int index) async {
    await _db.transaction(() async {
      final session = await _sessionRow(id);
      if (session == null) throw StateError('Unknown session $id.');
      final current = session['current_index']! as int;
      if (index != current) {
        throw StateError('Stale next: expected index $current, got $index.');
      }
      if (current >= promptsPerSession) {
        throw StateError('Session $id is already finished.');
      }
      final attempted = await _attemptsFor(id, index);
      if (attempted.isEmpty) {
        throw StateError('Answer prompt $index before advancing.');
      }
      final nextIndex = index + 1;
      await _db.customStatement(
        'UPDATE demo_sessions SET current_index = ?, active = ? WHERE id = ?',
        [nextIndex, nextIndex >= promptsPerSession ? 0 : 1, id],
      );
    });
  }

  Future<void> close() => _db.close();

  static const int promptsPerSession = 10;

  Future<Map<String, Object?>?> _sessionRow(int id) async {
    final rows = await _db
        .customSelect(
          'SELECT current_index FROM demo_sessions WHERE id = ?',
          variables: [Variable<int>(id)],
        )
        .get();
    return rows.isEmpty ? null : rows.first.data;
  }

  Future<List<Map<String, Object?>>> _attemptsFor(int id, int index) => _db
      .customSelect(
        'SELECT raised FROM demo_attempts WHERE session_id = ? AND prompt_index = ?',
        variables: [Variable<int>(id), Variable<int>(index)],
      )
      .get()
      .then((rows) => [for (final r in rows) r.data]);

  /// Spec §8: UTC timestamps are stored as epoch millis; the local calendar
  /// date is kept separately for review scheduling.
  static String _localDate(DateTime t) {
    final l = t.toLocal();
    return '${l.year.toString().padLeft(4, '0')}-'
        '${l.month.toString().padLeft(2, '0')}-'
        '${l.day.toString().padLeft(2, '0')}';
  }
}
