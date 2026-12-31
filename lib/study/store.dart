import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'types.dart';

/// A run pins the chart it was drawn from (the `profile` column holds the
/// one chart key). Answer and cursor writes share one transaction even for
/// tests, where there is no intervening reveal.
class StudyStore {
  StudyStore(this.db, {this.now = DateTime.now});
  final GeneratedDatabase db;
  final DateTime Function() now;

  static const String _runsTable = '''CREATE TABLE study_runs(
        id INTEGER PRIMARY KEY AUTOINCREMENT, profile TEXT NOT NULL,
        seed INTEGER NOT NULL, started INTEGER NOT NULL, mode TEXT NOT NULL,
        prompts TEXT NOT NULL, cursor INTEGER NOT NULL DEFAULT 0,
        finished INTEGER NOT NULL DEFAULT 0, seconds INTEGER NOT NULL,
        remaining INTEGER NOT NULL, unlimited INTEGER NOT NULL,
        filters TEXT NOT NULL, version INTEGER NOT NULL)''';
  static const String _answersTable = '''CREATE TABLE study_answers(
        run INTEGER NOT NULL, idx INTEGER NOT NULL, response TEXT NOT NULL,
        PRIMARY KEY(run,idx))''';

  static Future<void> create(GeneratedDatabase db) async {
    for (final sql in const [
      _runsTable,
      'CREATE UNIQUE INDEX one_study_run ON study_runs(profile) WHERE finished=0',
      _answersTable,
      '''CREATE TABLE drawings(
        id INTEGER PRIMARY KEY AUTOINCREMENT, profile TEXT NOT NULL,
        node TEXT NOT NULL, created INTEGER NOT NULL, date TEXT NOT NULL,
        vectors TEXT NOT NULL)''',
      'CREATE TABLE preferences(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    ]) {
      await db.customStatement(sql);
    }
  }

  // ---- practice (owner decision 2): true ephemeral runs --------------------
  // A practice run (filters['practice'] == true) never touches the persistent
  // database: it lives in one lazily created in-memory database under a
  // negative id. Settings, personal best streaks and drawings stay
  // persistent; only the run and its answers are ephemeral.

  /// Negative-id sequence for practice runs. The persistent table uses
  /// positive autoincrement ids, so the two id spaces never collide.
  int _practiceSeq = 0;
  GeneratedDatabase? _practice;

  /// Practice runs carry negative ids; every run-scoped statement routes
  /// through this selector, so only a negative id — and a query that names
  /// one — reaches the isolated in-memory database.
  GeneratedDatabase _dbFor(int id) =>
      id < 0 ? _practice ??= _PracticeDb(NativeDatabase.memory()) : db;

  /// Closes the ephemeral practice database. The persistent database belongs
  /// to the repository and is left alone. Safe to call more than once.
  Future<void> dispose() async {
    final practice = _practice;
    _practice = null;
    await practice?.close();
  }

  /// Shared row insert. A null [id] lets the persistent table autoincrement
  /// (positive, never reused); a negative id pins the practice row into the
  /// ephemeral database.
  Future<int> _insertRun(
    GeneratedDatabase store,
    int? id,
    String profile,
    Mode mode,
    int seed,
    List<Prompt> prompts,
    int seconds,
    bool unlimited,
    Json filters,
  ) {
    final head = id == null ? '' : 'id,';
    final bind = id == null ? '' : '?, ';
    return store.customInsert(
      '''INSERT INTO study_runs
      ($head profile,seed,started,mode,prompts,seconds,remaining,unlimited,filters,version)
      VALUES($bind ?,?,?,?,?,?,?,?,?,1)''',
      variables: [
        if (id != null) Variable(id),
        Variable(profile),
        Variable(seed),
        Variable(now().millisecondsSinceEpoch),
        Variable(mode.name),
        Variable(jsonEncode(prompts)),
        Variable(seconds),
        Variable(seconds),
        Variable(unlimited ? 1 : 0),
        Variable(jsonEncode(filters)),
      ],
    );
  }

  Future<String?> pendingAssessment() async {
    final rows = await db
        .customSelect(
          "SELECT profile FROM study_runs WHERE finished=0 AND mode IN ('test','diagnostic','checkpoint')",
        )
        .get();
    return rows.firstOrNull?.read<String>('profile');
  }

  Future<void> saveSetting(String key, Json value) => db.customStatement(
    'INSERT OR REPLACE INTO preferences VALUES (?,?)',
    [key, jsonEncode(value)],
  );

  /// A panel toggle and a session launch can arrive in the same frame.
  /// Never let either overwrite unrelated preferences from a stale read.
  Future<void> mergeSetting(String key, Json patch) => db.transaction(() async {
    await saveSetting(key, {...await setting(key), ...patch});
  });

  Future<Json> setting(String key) async {
    final row = await db
        .customSelect(
          'SELECT value FROM preferences WHERE key=?',
          variables: [Variable(key)],
        )
        .getSingleOrNull();
    return row == null ? {} : jsonDecode(row.read<String>('value'));
  }

  // ---- personal best streaks (preferences table, no schema bump) ----------
  // Key 'streak:<packKey>', value {best, updatedAtMs}. The current streak
  // lives in memory (player); only the personal best is stored.

  /// The stored best consecutive-correct streak for [packKey]; 0 when none.
  Future<int> streakBest(String packKey) async {
    final prefs = await setting('streak:$packKey');
    return (prefs['best'] as int?) ?? 0;
  }

  /// Applies one decision to [packKey]'s personal best. [streak] is the
  /// in-memory streak after the decision rule (correct: +1, wrong: 0,
  /// no-verdict: unchanged). Only correct decisions can raise the stored
  /// best; wrong and no-verdict decisions leave it untouched. Returns the
  /// stored best.
  Future<int> recordStreak(
    String packKey,
    int streak, {
    required bool correct,
  }) async {
    if (!correct) return streakBest(packKey);
    final best = await streakBest(packKey);
    if (streak <= best) return best;
    await saveSetting('streak:$packKey', {
      'best': streak,
      'updatedAtMs': now().millisecondsSinceEpoch,
    });
    return streak;
  }

  Future<List<Run>> history(String profile, {int? id}) async {
    // A negative id addresses the ephemeral practice database; before the
    // first practice run there is nothing there, and a stale negative query
    // must not allocate the database.
    if (id != null && id < 0 && _practice == null) return const [];
    final store = _dbFor(id ?? 0);
    final filter = 'r.profile=?${id == null ? '' : ' AND r.id=?'}';
    final vars = [Variable(profile), if (id != null) Variable(id)];
    final rows = await store
        .customSelect(
          'SELECT r.* FROM study_runs r WHERE $filter ORDER BY r.id DESC',
          variables: vars,
        )
        .get();
    final answers = <int, List<Attempt>>{};
    for (final a
        in await store
            .customSelect(
              'SELECT a.* FROM study_answers a JOIN study_runs r ON r.id=a.run WHERE $filter ORDER BY a.run,a.idx',
              variables: vars,
            )
            .get()) {
      (answers[a.read<int>('run')] ??= []).add(
        Attempt.fromJson(jsonDecode(a.read<String>('response'))),
      );
    }
    return [
      for (final r in rows)
        Run(
          id: r.read('id'),
          profile: profile,
          seed: r.read('seed'),
          started: DateTime.fromMillisecondsSinceEpoch(r.read('started')),
          mode: Mode.values.byName(r.read('mode')),
          prompts: [
            for (final p in jsonDecode(r.read<String>('prompts')))
              Prompt.fromJson(p),
          ],
          answers: answers[r.read<int>('id')] ?? [],
          index: r.read('cursor'),
          finished: r.read<int>('finished') == 1,
          seconds: r.read('seconds'),
          remaining: r.read('remaining'),
          unlimited: r.read<int>('unlimited') == 1,
          filters: jsonDecode(r.read<String>('filters')),
          version: r.read('version'),
        ),
    ];
  }

  Future<Run> start(
    String profile,
    Mode mode,
    int seed,
    List<Prompt> prompts, {
    int seconds = 0,
    bool unlimited = false,
    Json filters = const {},
  }) async {
    if (prompts.isEmpty || seconds < 0 || (mode.assessment && unlimited)) {
      throw ArgumentError('Invalid question set');
    }
    final practice = filters['practice'] == true;
    final int id;
    if (practice) {
      // Practice is ephemeral: it neither consults nor occupies the
      // one-unfinished-assessment slot, and a new practice run reclaims the
      // previous one — only one practice session is reachable at a time.
      final store = _dbFor(-1);
      id = await store.transaction(() async {
        await store.customStatement('DELETE FROM study_answers');
        await store.customStatement('DELETE FROM study_runs');
        return _insertRun(
          store,
          --_practiceSeq,
          profile,
          mode,
          seed,
          prompts,
          seconds,
          unlimited,
          filters,
        );
      });
    } else {
      id = await db.transaction(() async {
        // One unfinished run per chart at a time; practice runs never reach
        // the persistent database, so they are invisible to this guard.
        if (await pendingAssessment() != null) {
          throw StateError('An assessment is already unfinished.');
        }
        return _insertRun(
          db,
          null,
          profile,
          mode,
          seed,
          prompts,
          seconds,
          unlimited,
          filters,
        );
      });
    }
    return (await history(profile, id: id)).single;
  }

  Future<Run> _current(Run run) async {
    final current = (await history(run.profile, id: run.id)).single;
    if (current.finished ||
        current.index != run.index ||
        current.answers.length != run.answers.length) {
      throw StateError('Stale prompt');
    }
    return current;
  }

  Future<void> clock(Run run, int seconds) => _dbFor(run.id).customStatement(
    'UPDATE study_runs SET remaining=? WHERE id=? AND cursor=? AND finished=0',
    [seconds, run.id, run.index],
  );

  Future<Run> submit(Run run, Attempt answer) =>
      _dbFor(run.id).transaction(() async {
        final r = await _current(run);
        if (r.feedback) throw StateError('Already answered');
        final split = answer.split;
        final answered = answer.status == 'answered';
        // The node action count lives in the bundled chart, not the database;
        // the player UI only offers real actions, so the store checks shape and
        // probability validity here.
        if (!const {'answered', 'timeout', 'skipped'}.contains(answer.status) ||
            (answered && r.current.mode == Mode.frequency) != (split != null) ||
            (answered && r.current.mode != Mode.frequency) !=
                (answer.choice != null) ||
            (answer.choice ?? 0) < 0 ||
            (split != null &&
                (split.any((p) => !p.isFinite || p < 0 || p > 1) ||
                    (split.fold<double>(0, (sum, p) => sum + p) - 1).abs() >
                        1e-6))) {
          throw ArgumentError('Expected one complete response or a non-answer');
        }
        final stamp = now();
        await _dbFor(r.id)
            .customStatement('INSERT INTO study_answers VALUES(?,?,?)', [
              r.id,
              r.index,
              jsonEncode({
                ...answer.toJson(),
                'date': dayOf(stamp),
                'utcMs': stamp.millisecondsSinceEpoch,
              }),
            ]);
        if (r.mode.assessment) await _advance(r);
        return (await history(r.profile, id: r.id)).single;
      });

  Future<void> _advance(Run r) => _dbFor(r.id).customStatement(
    'UPDATE study_runs SET cursor=cursor+1,finished=?,remaining=seconds WHERE id=?',
    [r.index + 1 == r.prompts.length && !r.unlimited ? 1 : 0, r.id],
  );

  Future<Run> next(Run run, {List<Prompt> append = const []}) =>
      _dbFor(run.id).transaction(() async {
        final r = await _current(run);
        if (!r.feedback) throw StateError('No answer');
        if (r.unlimited && r.index + 1 == r.prompts.length) {
          if (append.isEmpty) throw StateError('No further questions');
          await _dbFor(r.id)
              .customStatement('UPDATE study_runs SET prompts=? WHERE id=?', [
                jsonEncode([...r.prompts, ...append]),
                r.id,
              ]);
        }
        await _advance(r);
        return (await history(r.profile, id: r.id)).single;
      });

  Future<Run> finish(Run run) => _dbFor(run.id).transaction(() async {
    final r = await _current(run);
    await _dbFor(r.id).customStatement(
      'UPDATE study_runs SET cursor=?,finished=1 WHERE id=?',
      [r.answers.length, r.id],
    );
    return (await history(r.profile, id: r.id)).single;
  });

  Future<void> discard(Run run) => _dbFor(run.id).transaction(() async {
    final r = await _current(run);
    await _dbFor(r.id)
        .customStatement('DELETE FROM study_answers WHERE run=?', [r.id]);
    await _dbFor(r.id)
        .customStatement('DELETE FROM study_runs WHERE id=?', [r.id]);
  });

  Future<void> annotate(
    Run run,
    int index,
    String note,
    bool bookmarked,
  ) async {
    final response = {
      ...run.answers[index].toJson(),
      'note': note,
      'bookmarked': bookmarked,
    };
    await _dbFor(run.id).customStatement(
      'UPDATE study_answers SET response=? WHERE run=? AND idx=?',
      [jsonEncode(response), run.id, index],
    );
  }

  Future<void> draw(
    String profile,
    String node,
    Map<String, List<double>> answers,
  ) {
    final stamp = now();
    return db.customStatement(
      'INSERT INTO drawings(profile,node,created,date,vectors) VALUES(?,?,?,?,?)',
      [
        profile,
        node,
        stamp.millisecondsSinceEpoch,
        dayOf(stamp),
        jsonEncode(answers),
      ],
    );
  }

  Future<List<Drawing>> drawings(String profile) async => [
    for (final r
        in await db
            .customSelect(
              'SELECT * FROM drawings WHERE profile=? ORDER BY id DESC',
              variables: [Variable(profile)],
            )
            .get())
      Drawing(
        r.read('node'),
        r.read('date'),
        (jsonDecode(r.read<String>('vectors')) as Json).map(
          (k, v) => MapEntry(k, (v as List).cast<double>()),
        ),
      ),
  ];
}

class Drawing {
  const Drawing(this.node, this.date, this.answers);
  final String node, date;
  final Map<String, List<double>> answers;
}

/// The isolated in-memory database behind practice runs: the two study tables
/// only — no preferences (settings stay in the persistent database), no
/// drawings, and no one-unfinished-run index (practice sessions never block
/// each other or the persistent guard). Created lazily on the first practice
/// start; its rows are reclaimed by [StudyStore.discard] or by the next
/// practice start, so nothing accumulates and no file handle is ever held.
class _PracticeDb extends GeneratedDatabase {
  _PracticeDb(super.executor);

  @override
  Iterable<TableInfo> get allTables => const [];

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await customStatement(StudyStore._runsTable);
      await customStatement(StudyStore._answersTable);
    },
  );
}
