// The app ships the rake-free 6-max/100 BB charts as a bundled asset, loaded
// through chartProvider (lib/packs/providers.dart) — no catalog, no install,
// no profile management. chartProvider derives the effective strategy from
// the validated asset (lib/packs/playable.dart): these tests keep the asset
// and the derivation honest through the real provider seam. Read from disk
// because rootBundle hangs inside host widget tests.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/playable.dart';
import 'package:poker_trainer/packs/providers.dart';
import 'package:poker_trainer/study/engine.dart';
import 'package:poker_trainer/study/types.dart';

const String kAssetPath = 'assets/bundled/gtopen-6-100-nfnd-0-0-r2.json';

Future<Pack> bundledProvider() async {
  final raw = await File(kAssetPath).readAsString();
  final container = ProviderContainer(
    overrides: [
      bundledChartJsonProvider.overrideWithValue(Future<String>.value(raw)),
    ],
  );
  addTearDown(container.dispose);
  return container.read(chartProvider.future);
}

void main() {
  test('chartProvider parses the bundled asset through the seam', () async {
    final raw = await File(kAssetPath).readAsString();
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
    final raw = await File(kAssetPath).readAsString();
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

  test(
    'the derived pack keeps the original file, digest and identity',
    () async {
      final raw = await File(kAssetPath).readAsString();
      final pack = await bundledProvider();
      expect(pack.raw, raw);
      expect(pack.digest, sha256.convert(utf8.encode(raw)).toString());
      expect(pack.id, 'gtopen-6-100-nfnd-0-0');
      expect(pack.revision, 2);
      expect(pack.key, 'gtopen-6-100-nfnd-0-0@2');
      expect(pack.status, 'unverified');
      // Every source row survives in count: nothing is promoted or dropped.
      for (final node in pack.nodes) {
        expect(node.hands.length, 169, reason: node.id);
      }
    },
  );

  test('solver epsilon noise never reads as range: 93o CO is a fold', () async {
    // The GTOpen chart carries ~1e-8 raise frequencies on pure-fold hands.
    // They are numerical noise, not strategy: raising 93o from CO must grade
    // as unsupported while folding is supported.
    final pack = await bundledProvider();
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
    expect(
      pack.nodes.firstWhere((s) => s.id == 'CO-rfi').hands['93o']!.p,
      <double>[1.0, 0.0],
    );
  });

  test(
    'counts: the cut leaves 4215 single, 771 two and 929 three rows',
    () async {
      // Computed independently from the validated source: after cutting the
      // frequencies strictly below 20%, every row keeps at least one action.
      final source = validatePack(await File(kAssetPath).readAsString());
      var single = 0, two = 0, three = 0;
      for (final node in source.nodes) {
        for (final row in node.hands.values) {
          final kept = row.p.where((v) => v >= kPlayableFrequencyCut).length;
          switch (kept) {
            case 1:
              single++;
            case 2:
              two++;
            case 3:
              three++;
          }
        }
      }
      expect(source.nodes.length, 35);
      expect(single + two + three, 5915);
      expect(single, 4215);
      expect(two, 771);
      expect(three, 929);
    },
  );

  test(
    'counts: 1610 impossible opener follow-ups drop, 4305 stay live',
    () async {
      // In the derived pack the only unreachable rows are opener follow-ups
      // whose simplified opening raise no longer opens the hand.
      final pack = await bundledProvider();
      var unreachable = 0, live = 0;
      var single = 0, two = 0, three = 0;
      for (final node in pack.nodes) {
        for (final row in node.hands.values) {
          if (!row.reachable) {
            unreachable++;
            continue;
          }
          live++;
          final kept = row.p.where((v) => v > 0.05).length;
          switch (kept) {
            case 1:
              single++;
            case 2:
              two++;
            case 3:
              three++;
          }
        }
      }
      expect(unreachable, 1610);
      expect(live, 4305);
      expect(single, 3708);
      expect(two, 574);
      expect(three, 23);
    },
  );

  test('the 20% cut: 19.89% is cut, 20.39% survives on real rows', () async {
    final pack = await bundledProvider();
    // 87s opening from HJ: fold 0.1989220… is strictly below 20%, cut, the
    // 80/20 opening becomes a pure open.
    final eighty7 = pack.nodes
        .firstWhere((s) => s.id == 'HJ-rfi')
        .hands['87s']!;
    expect(eighty7.p, <double>[0.0, 1.0]);
    // 95s facing SB's open: call 0.2038755… is above 20%, survives and the
    // row renormalises to one; the cut fold stays an exact zero. (Expected
    // values are on the validated, sum-normalised doubles.)
    final ninety5 = pack.nodes
        .firstWhere((s) => s.id == 'BB-vs-SB-3000')
        .hands['95s']!;
    expect(ninety5.p[0], 0.0);
    expect(ninety5.p[1], closeTo(0.20387997774650385, 1e-12));
    expect(ninety5.p[2], closeTo(0.7961200222534961, 1e-12));
    expect(ninety5.p.reduce((a, b) => a + b), 1.0);
  });

  test(
    'multiway splits simplify and opener follow-ups recompute reach',
    () async {
      final pack = await bundledProvider();
      // CO opens KK, faces BB's 3-bet: the fold is cut, the 63.75/36.25
      // split survives and the reach is the simplified opening raise (1.0).
      // (Expected values are on the validated, sum-normalised doubles.)
      final kk = pack.nodes
          .firstWhere((s) => s.id == 'CO-vs-CO-3000-vs-BB-9000')
          .hands['KK']!;
      expect(kk.reachable, isTrue);
      expect(kk.p, <double>[0.0, 0.6375017151681165, 0.3624982848318835]);
      expect(kk.reach, 1.0);
      // CO never opens 93o after the cut: the follow-up is unreachable, grades
      // unknown and is never dealt.
      final ninety3 = pack.nodes
          .firstWhere((s) => s.id == 'CO-vs-CO-3000-vs-BB-9000')
          .hands['93o']!;
      expect(ninety3.reachable, isFalse);
      expect(ninety3.p, isEmpty);
      expect(ninety3.reach, 0.0);
      final unknown = grade(
        pack,
        Prompt(
          node: 'CO-vs-CO-3000-vs-BB-9000',
          hand: '93o',
          first: '9♥',
          second: '3♦',
          ticket: 0,
          mode: Mode.drill,
          reason: 'test',
        ),
      );
      expect(unknown.supported, isNull);
      expect(unknown.label, 'unknown');
      // CO opens 66 classes after the cut; that is the whole dealable pool at
      // this node and 93o is not among them.
      final prompts = selectPrompts(
        pack,
        seed: 7,
        mode: Mode.drill,
        count: 300,
        node: 'CO-vs-CO-3000-vs-BB-9000',
      );
      expect(prompts, hasLength(66));
      expect(prompts.where((p) => p.hand == '93o'), isEmpty);
      // A live follow-up keeps a meaningful reach: UTG opens AJo, faces SB's
      // 3-bet with reach recomputed from the simplified opening raise.
      final ajo = pack.nodes
          .firstWhere((s) => s.id == 'UTG-vs-UTG-3000-vs-SB-9000')
          .hands['AJo']!;
      expect(ajo.reachable, isTrue);
      expect(ajo.reach, 1.0);
    },
  );

  test('an even mixed opening split survives untouched', () async {
    final pack = await bundledProvider();
    // UTG T8s opens and folds 49.0/51.0: both frequencies are above 20%, so
    // the derivation keeps the validated doubles untouched.
    final t8s = pack.nodes.firstWhere((s) => s.id == 'UTG-rfi').hands['T8s']!;
    expect(t8s.p, <double>[0.49035561084747314, 0.5096443891525269]);
    expect(t8s.reach, 1.0);
  });
}
