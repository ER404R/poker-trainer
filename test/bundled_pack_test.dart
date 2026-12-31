// The app ships the rake-free 6-max/100 BB charts as a bundled asset, loaded
// through chartProvider (lib/packs/providers.dart) — no catalog, no install,
// no profile management. These tests keep the asset honest: it parses, stays
// unverified, covers all 35 spots and carries the redistribution metadata.
// Read from disk because rootBundle hangs inside host widget tests.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/providers.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/types.dart';

void main() {
  test('chartProvider parses the bundled asset through the seam', () async {
    final raw = await File('assets/bundled/gtopen-6-100-nfnd-0-0-r2.json')
        .readAsString();
    final container = ProviderContainer(
      overrides: [
        bundledChartJsonProvider.overrideWithValue(Future<String>.value(raw)),
      ],
    );
    addTearDown(container.dispose);
    final pack = await container.read(chartProvider.future);
    expect(pack.nodes, hasLength(35));
    expect(pack.status, 'unverified');
    expect(pack.demo, isFalse);
    expect(pack.seats, hasLength(6));
    expect(pack.stackMbb, 100000);
  });

  test('bundled rake-free charts load and stay unverified', () async {
    final raw = await File('assets/bundled/gtopen-6-100-nfnd-0-0-r2.json')
        .readAsString();
    final pack = validatePack(raw);
    expect(pack.nodes, hasLength(35));
    expect(pack.status, 'unverified');
    expect(pack.seats, hasLength(6));
    expect(pack.stackMbb, 100000);
    expect(pack.rake.percent, 0.0);
    expect(pack.source['redistributable'], isTrue);
    expect(pack.source['personalBackup'], isTrue);
    expect('${pack.source['attribution']}', contains('GTOpen'));
  });

  test('solver epsilon noise never reads as range: 93o CO is a fold', () async {
    // The GTOpen chart carries ~1e-8 raise frequencies on pure-fold hands.
    // They are numerical noise, not strategy: raising 93o from CO must grade
    // as unsupported while folding is supported.
    final raw = await File('assets/bundled/gtopen-6-100-nfnd-0-0-r2.json')
        .readAsString();
    final pack = validatePack(raw);
    final prompt = Prompt(
      node: 'CO-rfi',
      hand: '93o',
      first: '9♥',
      second: '3♦',
      ticket: 0,
      mode: Mode.drill,
      reason: 'test',
    );
    final raise = grade(pack, prompt, choice: 1);
    expect(raise.supported, isFalse);
    expect(raise.error, isTrue);
    expect(raise.label, 'error');
    final fold = grade(pack, prompt, choice: 0);
    expect(fold.supported, isTrue);
    expect(fold.error, isFalse);
  });
}
