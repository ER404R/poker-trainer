import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart'
    show GeneratedDatabase, MigrationStrategy, TableInfo, Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/pack.dart';

/// A minimal schema-version-1 database matching the milestone 1 layout, so
/// the v1 -> v2 upgrade path can be exercised over a real file.
class _V1Db extends GeneratedDatabase {
  _V1Db(super.executor);

  @override
  Iterable<TableInfo> get allTables => const [];

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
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
      await customStatement(
        'CREATE UNIQUE INDEX demo_sessions_one_active ON demo_sessions (active) WHERE active = 1',
      );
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
    },
  );
}

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('catalog_test');
  });
  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  String path(String name) => '${dir.path}/$name';

  Future<Pack> fixturePack() async {
    final raw = await File('fixtures/partial.json').readAsString();
    return validatePack(raw);
  }

  group('v1 -> v2 migration', () {
    test('preserves demo sessions and adds the catalog additively', () async {
      final v1Path = path('v1.sqlite');
      final v1 = _V1Db(NativeDatabase(File(v1Path)));
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      await v1.customStatement(
        'INSERT INTO demo_sessions (seed, started_utc_ms, local_date, demo_pack, current_index, active) VALUES (?, ?, ?, ?, ?, 1)',
        [7, now, '2026-01-01', 'demo-6-100', 1],
      );
      await v1.customStatement(
        'INSERT INTO demo_prompts (session_id, position, hand_name, combos, raise, fold_ev, raise_ev, first_card, second_card) VALUES (1, 0, ?, 6, 0.3, 0, 0, ?, ?)',
        ['K7s', 'A♠', 'K♦'],
      );
      await v1.close();

      // Opening with the v2 repository runs the additive upgrade.
      final repo = DemoRepository.withPath(v1Path);
      addTearDown(repo.close);
      final history = await repo.history();
      expect(history, hasLength(1));
      expect(history.single.prompts, hasLength(1));
      expect(history.single.prompts.single.hand.name, 'K7s');
      expect(history.single.index, 1);

      // The catalog tables exist alongside and the demo session is intact.
      final catalog = repo.catalog;
      expect(await catalog.list(), isEmpty);
      await catalog.activate(null); // no-op resolution to the built-in demo
      final pack = validatePack(syntheticPack());
      await catalog.install(pack);
      expect((await catalog.list()).map((p) => p.key), [pack.key]);
      expect((await repo.history()), hasLength(1));
    });
  });

  group('Catalog', () {
    test(
      'malformed replacement never changes active data or old attempts',
      () async {
        final repo = DemoRepository.memory();
        addTearDown(repo.close);
        final pack = await fixturePack();
        await repo.catalog.install(pack);
        await repo.catalog.activate(pack.key);
        await repo.start(42);
        final session = (await repo.history()).single;
        await repo.answer(session.id, 0, true);
        for (final corrupt in <void Function(Map<String, dynamic>)>[
          (raw) => raw['nodes'][0]['actor'] = 'SB',
          (raw) => raw['nodes'][0]['history'][0][0] = 'HJ',
          (raw) => raw['nodes'][0]['hands']['K7s']['p'][1] = 0.5,
          (raw) => raw['nodes'][0]['hands']['77s'] = {
            'p': [0, 1],
          },
          (raw) => raw['stackMbb'] = 150000,
        ]) {
          final raw = jsonDecode(pack.raw) as Map<String, dynamic>;
          corrupt(raw);
          Future<void> install() async =>
              repo.catalog.install(validatePack(jsonEncode(raw)));
          await expectLater(install(), throwsFormatException);
        }
        expect((await repo.catalog.list()).single.active, isTrue);
        expect((await repo.catalog.load(pack.key)).raw, pack.raw);
        expect((await repo.history()).single.answers, [true]);
      },
    );

    test('install is unverified or demo, never auto-active', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      final catalog = repo.catalog;
      final pack = await fixturePack();
      await catalog.install(pack);

      final profiles = await catalog.list();
      expect(profiles, hasLength(1));
      final profile = profiles.single;
      expect(profile.key, pack.key);
      expect(profile.id, pack.id);
      expect(profile.digest, pack.digest);
      expect(profile.revision, pack.revision);
      expect(profile.seatCount, pack.seats.length);
      expect(profile.stackMbb, pack.stackMbb);
      expect(profile.active, isFalse); // demo (null slot) stays active
      expect(profile.demo, pack.demo);
      expect(profile.status, pack.demo ? 'Demo' : 'Unverified');
      expect(profile.record, isNull);
      expect(profile.rake['percent'], pack.rake.percent);
      expect(profile.rake['capMbb'], pack.rake.capMbb);
      expect(profile.rake['rule'], pack.rake.rule);
      expect(profile.rake['dropMbb'], pack.rake.dropMbb);
      expect(profile.tree, pack.tree);
    });

    test('hash dedup: identical content installs once', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      final catalog = repo.catalog;
      final pack = await fixturePack();
      await catalog.install(pack);
      await catalog.install(pack); // same digest: no-op
      expect(await catalog.list(), hasLength(1));
    });

    test('conflict: same key with different content is rejected, data kept', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      final catalog = repo.catalog;
      final pack = await fixturePack();
      await catalog.install(pack);

      // Same key (id@revision), different content: blocked, never overwritten.
      final raw = jsonDecode(pack.raw) as Map<String, dynamic>;
      raw['tree'] = 'tampered';
      final tampered = validatePack(jsonEncode(raw));
      expect(tampered.key, pack.key);
      expect(tampered.digest, isNot(pack.digest));
      await expectLater(catalog.install(tampered), throwsStateError);

      final after = await catalog.list();
      expect(after, hasLength(1));
      expect(after.single.digest, pack.digest);
      // The stored content is still the original.
      expect((await catalog.load(pack.key)).digest, pack.digest);
    });

    test(
      'a new revision installs alongside and rollback reactivates',
      () async {
        final repo = DemoRepository.memory();
        addTearDown(repo.close);
        final catalog = repo.catalog;
        final pack = await fixturePack();
        await catalog.install(pack);

        final raw = jsonDecode(pack.raw) as Map<String, dynamic>;
        raw['revision'] = pack.revision + 1;
        final next = validatePack(jsonEncode(raw));
        expect(next.key, isNot(pack.key));
        await catalog.install(next);
        await catalog.activate(next.key);
        expect(
          (await catalog.list()).singleWhere((p) => p.active).revision,
          next.revision,
        );

        // Rollback: reactivate the earlier revision.
        await catalog.activate(pack.key);
        final active = (await catalog.list()).singleWhere((p) => p.active);
        expect(active.key, pack.key);
        expect(active.revision, pack.revision);

        // Back to the built-in demo.
        await catalog.activate(null);
        expect((await catalog.list()).every((p) => !p.active), isTrue);
        await expectLater(catalog.activate('nope@1'), throwsStateError);
      },
    );

    test('load revalidates the single stored pack in isolation', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      final catalog = repo.catalog;
      final pack = await fixturePack();
      await catalog.install(pack);
      final loaded = await catalog.load(pack.key);
      expect(loaded.digest, pack.digest);
      expect(loaded.raw, pack.raw);
      expect(loaded.nodes.length, pack.nodes.length);
      expect(loaded.nodes.first.id, pack.nodes.first.id);
      expect(loaded.nodes.first.hands.keys, pack.nodes.first.hands.keys);
      await expectLater(catalog.load('missing@1'), throwsStateError);
    });

    test('nodes are indexed with their strategies', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      final catalog = repo.catalog;
      final pack = await fixturePack();
      await catalog.install(pack);
      final rows = await repo.database
          .customSelect(
            'SELECT node_json FROM pack_nodes WHERE pack_key = ?',
            variables: [Variable<String>(pack.key)],
          )
          .get();
      expect(rows.length, pack.nodes.length);
      final doc = jsonDecode(rows.first.data['node_json']! as String);
      expect(doc['id'], pack.nodes.first.id);
      expect(doc['hands'], isA<Map>());
      expect((doc['hands'] as Map).isNotEmpty, isTrue);
    });

    test('coverage lists only reachable nodes per scenario', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      final catalog = repo.catalog;
      final pack = await fixturePack();
      await catalog.install(pack);
      final expected = <String, List<String>>{};
      for (final spot in pack.nodes) {
        if (!spot.hands.values.any((s) => s.reachable)) continue;
        final actors = expected.putIfAbsent(spot.state.scenario, () => []);
        if (!actors.contains(spot.actor)) actors.add(spot.actor);
      }
      expect((await catalog.list()).single.coverage, expected);
    });

    test('verify rejects blank records, unknown keys and demo packs', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      final catalog = repo.catalog;
      await expectLater(catalog.verify('x@1', 'ok'), throwsStateError);

      final demo = validatePack(syntheticPack());
      await catalog.install(demo);
      await expectLater(catalog.verify(demo.key, '  '), throwsStateError);
      await expectLater(
        catalog.verify(demo.key, 'checked by hand'),
        throwsStateError,
      ); // demo can never be verified

      final pack = await fixturePack();
      await catalog.install(pack);
      expect(pack.demo, isTrue); // the fixture ships as demo
      await expectLater(catalog.verify(pack.key, ''), throwsStateError);
      await expectLater(
        catalog.verify(pack.key, 'checked by hand'),
        throwsStateError,
      ); // gaps from synthetic content
      expect(
        (await catalog.list()).singleWhere((p) => p.key == pack.key).verified,
        isFalse,
      );
    });

    test('verify rejects verification gaps from content', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      final catalog = repo.catalog;
      // Non-demo, but the synthetic source name keeps a verification gap.
      final raw = jsonDecode((await fixturePack()).raw) as Map<String, dynamic>;
      raw['status'] = 'unverified';
      final pack = validatePack(jsonEncode(raw));
      expect(pack.demo, isFalse);
      expect(pack.verificationGaps, isNotEmpty);
      await catalog.install(pack);
      await expectLater(
        catalog.verify(pack.key, 'checked by hand'),
        throwsStateError,
      );
      expect((await catalog.list()).single.verified, isFalse);
    });

    test('verify records the manual validation in UTC', () async {
      final repo = DemoRepository.memory();
      addTearDown(repo.close);
      final catalog = repo.catalog;
      // Simulate documented provenance solely inside this test database.
      final raw = jsonDecode(syntheticPack()) as Map<String, dynamic>;
      raw['status'] = 'unverified';
      raw['source'] = {
        'name': 'test-only',
        'attribution': 'test harness',
        'permittedUse': 'unit tests',
        'exportDate': '2026-10-10',
        'solverBuild': 'test',
        'settings': {'openToMbb': 3000, 'flatCallCapMbb': 3000},
        'postflopModel': 'test',
        'evConvention': 'test BB',
        'qualityNotes': 'test only',
        'validationRecord': 'simulated',
        'personalBackup': true,
      };
      final pack = validatePack(jsonEncode(raw));
      expect(pack.demo, isFalse);
      expect(pack.verificationGaps, isEmpty);
      await catalog.install(pack);
      expect((await catalog.list()).single.status, 'Unverified');
      await catalog.verify(pack.key, 'Cross-checked every RFI row.');
      final profile = (await catalog.list()).single;
      expect(profile.verified, isTrue);
      expect(profile.status, 'Verified');
      expect(profile.record, 'Cross-checked every RFI row.');
      final row = await repo.database
          .customSelect(
            'SELECT verified_utc_ms FROM packs WHERE key = ?',
            variables: [Variable<String>(pack.key)],
          )
          .get();
      final ms = row.single.data['verified_utc_ms']! as int;
      expect(ms, greaterThan(0));
      // The stored value is UTC epoch millis: within a minute of now.
      final delta = (DateTime.now().toUtc().millisecondsSinceEpoch - ms).abs();
      expect(delta, lessThan(60000));
    });

    test('profiles and activation survive restart', () async {
      final dbPath = path('catalog.sqlite');
      var repo = DemoRepository.withPath(dbPath);
      final pack = await fixturePack();
      await repo.catalog.install(pack);
      await repo.catalog.activate(pack.key);
      await repo.start(3); // a demo session alongside the pack
      await repo.close();

      repo = DemoRepository.withPath(dbPath);
      addTearDown(repo.close);
      final profiles = await repo.catalog.list();
      expect(profiles, hasLength(1));
      expect(profiles.single.active, isTrue);
      expect(profiles.single.key, pack.key);
      expect(await repo.history(), hasLength(1));
    });
  });
}
