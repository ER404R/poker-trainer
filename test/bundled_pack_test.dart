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
    'counts: the cut leaves 3815 single, 1030 two and 1070 three rows',
    () async {
      // Computed independently from the validated source: after cutting the
      // frequencies strictly below 10%, every row keeps at least one action.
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
      expect(single, 3815);
      expect(two, 1030);
      expect(three, 1070);
    },
  );

  test(
    'counts: 1580 impossible opener follow-ups drop, 4335 stay live',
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
      expect(unreachable, 1580);
      expect(live, 4335);
      expect(single, 3382);
      expect(two, 848);
      expect(three, 105);
    },
  );

  test('the 10% cut: 9.99% is cut, 10.005% survives on real rows', () async {
    final pack = await bundledProvider();
    // AJo facing SB's 3-bet: call 0.0999342… is strictly below 10%, cut.
    final ajo = pack.nodes
        .firstWhere((s) => s.id == 'UTG-vs-UTG-3000-vs-SB-9000')
        .hands['AJo']!;
    expect(ajo.p, <double>[1.0, 0.0, 0.0]);
    // 96s facing BTN's open: raise 0.1000479… is above 10%, survives and the
    // row renormalises to one; the cut fold stays an exact zero. (Expected
    // values are on the validated, sum-normalised doubles.)
    final ninety6 = pack.nodes
        .firstWhere((s) => s.id == 'BB-vs-BTN-3000')
        .hands['96s']!;
    expect(ninety6.p[0], 0.0);
    expect(ninety6.p[1], closeTo(0.8998798509359783, 1e-12));
    expect(ninety6.p[2], closeTo(0.10012014906402168, 1e-12));
    expect(ninety6.p.reduce((a, b) => a + b), 1.0);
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
      // CO opens 68 classes after the cut; that is the whole dealable pool at
      // this node and 93o is not among them.
      final prompts = selectPrompts(
        pack,
        seed: 7,
        mode: Mode.drill,
        count: 300,
        node: 'CO-vs-CO-3000-vs-BB-9000',
      );
      expect(prompts, hasLength(68));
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

  test('a 90/10 mixed opening split survives untouched', () async {
    final pack = await bundledProvider();
    // UTG QJo opens and folds 86.3/13.7: both frequencies are at or above
    // 10%, so the derivation keeps the validated doubles untouched.
    final qjo = pack.nodes.firstWhere((s) => s.id == 'UTG-rfi').hands['QJo']!;
    expect(qjo.p, <double>[0.863159716129303, 0.13684028387069702]);
    expect(qjo.reach, 1.0);
  });
}
