import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/main.dart';
import 'package:poker_trainer/packs/catalog.dart';
import 'package:poker_trainer/packs/inspector.dart';
import 'package:poker_trainer/packs/manager.dart';
import 'package:poker_trainer/packs/pack.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Validate offline, install, roll back and restart', (
    tester,
  ) async {
    final dir = await Directory.systemTemp.createTemp('profile-test');
    final path = '${dir.path}/catalog.db';
    var db = DemoRepository.withPath(path);
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    final catalog = Catalog(db.database);
    final pack = await Isolate.run(() => validatePack(syntheticPack()));
    await catalog.install(pack);
    await catalog.activate(pack.key);
    final revision = await Isolate.run(() {
      final raw = jsonDecode(syntheticPack()) as Map<String, dynamic>;
      return validatePack(jsonEncode(raw..['revision'] = 3));
    });
    await catalog.install(revision);
    await catalog.activate(revision.key);
    expect((await catalog.list()).singleWhere((p) => p.active).revision, 3);
    await catalog.activate(pack.key);
    await expectLater(
      Isolate.run(() => validatePack('{"schemaVersion": 99}')),
      throwsFormatException,
    );
    await db.close();
    db = DemoRepository.withPath(path);
    final restored = Catalog(db.database);
    final profiles = await restored.list();
    expect(profiles, hasLength(2));
    expect(profiles.singleWhere((p) => p.active).key, pack.key);
    expect(profiles.any((p) => p.verified), isFalse);
    expect((await restored.load(pack.key)).digest, pack.digest);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: const PokerTrainer(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(pack.key), findsWidgets);
    await tester.tap(find.textContaining(pack.key).first);
    await tester.pumpAndSettle();
    expect(find.byType(ProfileInspector), findsOneWidget);
    await tester.tap(find.textContaining('co-rfi').first);
    await tester.pumpAndSettle();
    expect(find.byType(SpotRows), findsOneWidget);
    expect(find.textContaining('Pot 1.5 BB'), findsOneWidget);
    expect(find.textContaining('Raise to 3 BB: 100%'), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Solution manager'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Solution manager'));
    await tester.pumpAndSettle();
    expect(find.byType(SolutionManager), findsOneWidget);
    final useRevision = find.byKey(ValueKey('use_${revision.key}'));
    await tester.scrollUntilVisible(
      useRevision,
      160,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(useRevision);
    await tester.pumpAndSettle();
    expect((await restored.list()).singleWhere((p) => p.active).revision, 3);
    expect(find.byKey(ValueKey('verify_${revision.key}')), findsNothing);
  });
}
