/// Milestone 2 pack catalog (spec §7/§8): immutable, hash-deduplicated pack
/// storage over the shared Drift database, with indexed nodes (strategies
/// stored as one JSON document per node), manual verification records and
/// activation-based switching/rollback.
///
/// This library must not import the demo repository: [createCatalog] is the
/// single wiring point DemoRepository uses, so the dependency direction is
/// demo -> catalog only, never a cycle.
library;

import 'dart:convert';
import 'dart:isolate';

import 'package:drift/drift.dart';

import 'pack.dart';

/// Wires a [Catalog] onto [db]. DemoRepository calls this so the catalog is
/// bound to the same database that owns the demo sessions, without this file
/// importing the repository (no demo -> catalog cycle).
Catalog createCatalog(GeneratedDatabase db) => Catalog(db);

/// A lightweight summary row for the solution manager (spec §4 More). Never
/// carries the raw pack file or node documents.
class Profile {
  const Profile({
    required this.key,
    required this.id,
    required this.digest,
    required this.tree,
    required this.revision,
    required this.seatCount,
    required this.stackMbb,
    required this.active,
    required this.demo,
    required this.verified,
    required this.record,
    required this.rake,
    required this.coverage,
  });

  final String key;
  final String id;
  final String digest;
  final String tree;
  final int revision;
  final int seatCount;
  final int stackMbb;
  final bool active;
  final bool demo;
  final bool verified;

  /// The manual validation record, or null while unverified.
  final String? record;
  final Map<String, dynamic> rake;

  /// Scenario to actor names, for reachable nodes only.
  final Map<String, List<String>> coverage;

  /// 'Demo' / 'Unverified' / 'Verified'. Demo data is never presented as
  /// verified strategic data (spec §1 release distinction).
  String get status => demo ? 'Demo' : (verified ? 'Verified' : 'Unverified');
}

/// Pack storage and lifecycle. All writes are transactional; imports are
/// immutable (no overwriting of an existing key with different content) and
/// deduplicated by content hash.
class Catalog {
  Catalog(this._db);

  final GeneratedDatabase _db;

  /// Creates the pack tables and the activation slot. Called from the demo
  /// schema's onCreate and its v1 -> v2 upgrade, so it must be additive and
  /// idempotent (IF NOT EXISTS / OR IGNORE). The seeded null key means
  /// nothing is active until a profile is activated.
  static Future<void> createPackTables(GeneratedDatabase db) async {
    await db.customStatement('''
CREATE TABLE IF NOT EXISTS packs (
  key TEXT PRIMARY KEY,
  pack_id TEXT NOT NULL,
  revision INTEGER NOT NULL,
  digest TEXT NOT NULL,
  demo INTEGER NOT NULL,
  tree TEXT NOT NULL,
  seat_count INTEGER NOT NULL,
  stack_mbb INTEGER NOT NULL,
  installed_utc_ms INTEGER NOT NULL,
  source_json TEXT NOT NULL,
  rake_json TEXT NOT NULL,
  coverage_json TEXT NOT NULL,
  raw TEXT NOT NULL,
  verified INTEGER NOT NULL DEFAULT 0,
  record TEXT,
  verified_utc_ms INTEGER
)''');
    // Hash dedup: the same content is never stored twice.
    await db.customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS packs_digest ON packs (digest)',
    );
    // Indexed nodes; strategies live inside the per-node JSON document.
    await db.customStatement('''
CREATE TABLE IF NOT EXISTS pack_nodes (
  pack_key TEXT NOT NULL,
  node_index INTEGER NOT NULL,
  node_json TEXT NOT NULL,
  PRIMARY KEY (pack_key, node_index)
)''');
    // One activation slot; a null key means nothing is active. list() marks
    // a profile active only when its key matches the slot.
    await db.customStatement('''
CREATE TABLE IF NOT EXISTS active_profile (
  id INTEGER PRIMARY KEY,
  pack_key TEXT
)''');
    await db.customStatement(
      'INSERT OR IGNORE INTO active_profile (id, pack_key) VALUES (1, NULL)',
    );
  }

  // Keep the isolate closure out of the transaction's scope: the database
  // connection must not be captured and sent to the worker.
  static Future<List<String>> _documents(Pack pack) => Isolate.run(
    () => [for (final node in pack.nodes) jsonEncode(_nodeDocument(node))],
  );

  /// Installs [pack] as unverified (or demo). Never auto-activates: switching
  /// is a separate [activate] call. Re-checks conflicts inside the
  /// transaction, so a failed install leaves all existing data unchanged.
  Future<void> install(Pack pack) async {
    final documents = await _documents(pack);
    await _db.transaction(() async {
      final existing = await _rowByKey(pack.key);
      if (existing != null) {
        if (existing['digest'] == pack.digest) {
          // Hash dedup: identical content is already installed.
          return;
        }
        throw StateError(
          'Pack ${pack.key} is already installed with different content '
          '(revision ${existing['revision']}, digest ${existing['digest']}); '
          'imports never overwrite an existing key.',
        );
      }
      final duplicate = await _rowByDigest(pack.digest);
      if (duplicate != null) {
        throw StateError(
          'Content ${pack.digest} is already installed as ${duplicate['key']}.',
        );
      }
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await _db.customStatement(
        'INSERT INTO packs (key, pack_id, revision, digest, demo, tree, '
        'seat_count, stack_mbb, installed_utc_ms, source_json, rake_json, '
        'coverage_json, raw, verified) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)',
        [
          pack.key,
          pack.id,
          pack.revision,
          pack.digest,
          pack.demo ? 1 : 0,
          pack.tree,
          pack.seats.length,
          pack.stackMbb,
          now,
          jsonEncode(pack.source),
          jsonEncode({
            'percent': pack.rake.percent,
            'capMbb': pack.rake.capMbb,
            'rule': pack.rake.rule,
            'dropMbb': pack.rake.dropMbb,
          }),
          jsonEncode(_coverage(pack)),
          pack.raw,
        ],
      );
      for (var i = 0; i < pack.nodes.length; i++) {
        await _db.customStatement(
          'INSERT INTO pack_nodes (pack_key, node_index, node_json) VALUES (?, ?, ?)',
          [pack.key, i, documents[i]],
        );
      }
    });
  }

  /// Loads and revalidates a single pack in isolation. The stored raw JSON is
  /// re-validated on read, so a corrupt row cannot masquerade as valid data.
  Future<Pack> load(String key) async {
    final row = await _rowByKey(key);
    if (row == null) throw StateError('Unknown pack $key.');
    final raw = row['raw'] as String;
    if (raw.isEmpty) {
      throw StateError('Stored pack $key has no content.');
    }
    final pack = await Isolate.run(() => validatePack(raw));
    if (pack.key != key || pack.digest != row['digest']) {
      throw StateError(
        'Stored pack $key does not match the installed revision.',
      );
    }
    return pack;
  }

  /// Switches the active profile, or rolls back: Reactivating an earlier key
  /// is the rollback path. A null key clears activation — nothing is active
  /// (list() then marks no profile active).
  Future<void> activate(String? key) async {
    if (key != null && await _rowByKey(key) == null) {
      throw StateError('Unknown pack $key.');
    }
    await _db.customStatement(
      'INSERT INTO active_profile (id, pack_key) VALUES (1, ?) '
      'ON CONFLICT (id) DO UPDATE SET pack_key = excluded.pack_key',
      [key],
    );
  }

  /// Records a local manual verification. Rejects demo packs and packs with
  /// verification gaps (from revalidation, never a file's self-declared
  /// status) and requires a nonblank record. Stores the record and a UTC
  /// timestamp.
  Future<void> verify(String key, String record) async {
    if (record.trim().isEmpty) {
      throw StateError('A manual validation record is required.');
    }
    final row = await _rowByKey(key);
    if (row == null) throw StateError('Unknown pack $key.');
    if ((row['demo'] as int) == 1) {
      throw StateError('Demo pack $key cannot be verified.');
    }
    final pack = await load(key);
    if (pack.verificationGaps.isNotEmpty) {
      throw StateError(
        'Cannot verify ${pack.key}: ${pack.verificationGaps.join('; ')}',
      );
    }
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await _db.customStatement(
      'UPDATE packs SET verified = 1, record = ?, verified_utc_ms = ? WHERE key = ?',
      [record, now, key],
    );
  }

  /// Lightweight list: metadata columns only, never raw files or nodes.
  Future<List<Profile>> list() async {
    final rows = await _db.customSelect('''
SELECT p.key, p.pack_id, p.digest, p.tree, p.revision, p.seat_count,
       p.stack_mbb, p.demo, p.verified, p.record, p.rake_json,
       p.coverage_json, a.pack_key AS active_key
FROM packs p
LEFT JOIN active_profile a ON a.id = 1
ORDER BY p.installed_utc_ms DESC, p.key''').get();
    return [
      for (final row in rows)
        Profile(
          key: row.data['key']! as String,
          id: row.data['pack_id']! as String,
          digest: row.data['digest']! as String,
          tree: row.data['tree']! as String,
          revision: row.data['revision']! as int,
          seatCount: row.data['seat_count']! as int,
          stackMbb: row.data['stack_mbb']! as int,
          active: row.data['active_key'] == row.data['key'],
          demo: (row.data['demo'] as int) == 1,
          verified: (row.data['verified'] as int) == 1,
          record: row.data['record'] as String?,
          rake: jsonDecode(
            row.data['rake_json']! as String,
          ) as Map<String, dynamic>,
          coverage: _decodeCoverage(row.data['coverage_json']! as String),
        ),
    ];
  }

  static Map<String, List<String>> _coverage(Pack pack) {
    final coverage = <String, List<String>>{};
    for (final spot in pack.nodes) {
      // Only reachable nodes count toward coverage.
      if (!spot.hands.values.any((s) => s.reachable)) continue;
      final actors = coverage.putIfAbsent(spot.state.scenario, () => []);
      if (!actors.contains(spot.actor)) actors.add(spot.actor);
    }
    return coverage;
  }

  static Map<String, dynamic> _nodeDocument(Spot spot) => {
    'id': spot.id,
    'actor': spot.actor,
    'scenario': spot.state.scenario,
    'history': [
      for (final h in spot.history) [h.$1, h.$2, h.$3],
    ],
    'actions': [
      for (final a in spot.actions) [a.$1, a.$2],
    ],
    'hands': {
      for (final entry in spot.hands.entries)
        entry.key: {
          'p': entry.value.p,
          'evBb': entry.value.evBb,
          'reach': entry.value.reach,
          'reachable': entry.value.reachable,
        },
    },
  };

  static Map<String, List<String>> _decodeCoverage(String json) {
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    return {
      for (final entry in decoded.entries)
        entry.key: [for (final v in entry.value as List) v as String],
    };
  }

  Future<Map<String, Object?>?> _rowByKey(String key) async {
    final rows = await _db
        .customSelect(
          'SELECT * FROM packs WHERE key = ?',
          variables: [Variable<String>(key)],
        )
        .get();
    return rows.isEmpty ? null : rows.first.data;
  }

  Future<Map<String, Object?>?> _rowByDigest(String digest) async {
    final rows = await _db
        .customSelect(
          'SELECT key FROM packs WHERE digest = ?',
          variables: [Variable<String>(digest)],
        )
        .get();
    return rows.isEmpty ? null : rows.first.data;
  }
}
