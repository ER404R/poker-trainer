// Targeted tests for the offline preflop intake audit tool
// (tool/audit_preflop.dart): synthetic pack summaries, tampering, and
// missing coverage. Structural validation only — no auto-verification.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/classes.dart';
import 'package:poker_trainer/packs/labels.dart';
import 'package:poker_trainer/packs/pack.dart';

import '../tool/audit_preflop.dart';

void main() {
  test('audits a synthetic pack with summaries only', () {
    final String raw = syntheticPack(depth: 100);
    final Pack pack = validatePack(raw);
    final String report = auditPack(raw, 'synthetic-6-100.json');

    expect(report, contains('synthetic-6-100.json'));
    expect(report, contains('id: synthetic-6-100@2 · status: demo'));
    expect(report, contains('sha256: ${pack.digest}'));
    expect(report, contains('seats: 6 [UTG, HJ, CO, BTN, SB, BB]'));
    expect(report, contains('depth: 100 BB'));
    expect(report, contains('rake: 0.0% · 0 BB cap · none · 0 BB drop'));
    expect(
      report,
      contains('scenarios: RFI 5 spots, 845 rows (845 reachable)'),
    );
    expect(report, contains('missing RFI seats: none'));
    expect(report, contains('structural validation only'));
    expect(report, contains('- source/attribution missing'));

    // The combo-weighted open per RFI seat matches the shared API.
    for (final Spot spot in pack.nodes.where(
      (s) => s.state.scenario == 'RFI',
    )) {
      expect(
        report,
        contains('${spot.actor} ${percentage(aggregateOpen(spot)!)}'),
      );
    }

    // Exactly ten representative rows per RFI seat; the mixed K7s row is
    // preferred and printed with labels, frequencies and EVs.
    final String coLine = report
        .split('\n')
        .firstWhere((String l) => l.trim().startsWith('CO:'));
    expect(coLine.split(' · '), hasLength(kRepresentativeRows));
    expect(coLine, contains('K7s Fold 70%, Raise to 3 BB 30% (ev 0.00/0.00)'));
    for (final spot in pack.nodes.where((s) => s.state.scenario != 'RFI')) {
      final line = report
          .split('\n')
          .singleWhere((s) => s.startsWith('    ${spot.id} ('));
      expect(line.split(' · '), hasLength(kRepresentativeRows));
    }
  });

  test('representative selection prefers mixed hands and spans families', () {
    final Pack pack = validatePack(syntheticPack(depth: 100));
    final Spot co = pack.nodes.singleWhere((s) => s.id == 'co-rfi');
    final List<String> names = representativeHandNames(co, 10);
    expect(names, hasLength(10));
    expect(names.toSet(), hasLength(10)); // unique
    expect(names, contains('K7s')); // the mixed 70/30 row comes first
    final Set<String> families = {for (final String n in names) handFamily(n)};
    expect(families, hasLength(5)); // pairs, aces, suited, offsuit spread
    // Every selected row is reachable and non-empty.
    for (final String name in names) {
      final Strategy row = co.hands[name]!;
      expect(row.reachable, isTrue);
      expect(row.p, isNotEmpty);
    }
  });

  test('nearly pure rows do not crowd out meaningful mixes', () {
    final raw = jsonDecode(syntheticPack()) as Map;
    final co = (raw['nodes'] as List).singleWhere((s) => s['id'] == 'co-rfi');
    co['hands']['KQs']['p'] = [0.999999, 0.000001];
    final pack = validatePack(jsonEncode(raw));
    final spot = pack.nodes.singleWhere((s) => s.id == 'co-rfi');
    final sample = representativeHandNames(spot, 10);
    expect(sample, contains('K7s'));
    expect(sample, isNot(contains('KQs')));
  });

  test('tampered packs fail loudly and exit non-zero', () {
    final Map<String, dynamic> tampered =
        jsonDecode(syntheticPack(depth: 100)) as Map<String, dynamic>;
    ((tampered['nodes'] as List).first
        as Map<String, dynamic>)['hands'] = <String, dynamic>{
      'K7s': <String, dynamic>{
        'p': <double>[0.9, 0.9], // sum outside tolerance
      },
    };
    expect(
      () => auditPack(jsonEncode(tampered), 'tampered.json'),
      throwsFormatException,
    );

    final Directory dir = Directory.systemTemp.createTempSync('audit_preflop');
    addTearDown(() => dir.deleteSync(recursive: true));
    final File good = File('${dir.path}/good.json')
      ..writeAsStringSync(syntheticPack(depth: 100));
    final File bad = File('${dir.path}/bad.json')
      ..writeAsStringSync(jsonEncode(tampered));

    final List<String> outLines = <String>[];
    final List<String> errLines = <String>[];
    expect(auditMain(<String>[], out: outLines.add, err: errLines.add), 1);
    expect(errLines.single, contains('usage:'));
    expect(
      auditMain(<String>['missing.json'], out: outLines.add, err: errLines.add),
      1,
    );
    expect(errLines.last, contains('unreadable file'));
    expect(
      auditMain(<String>[bad.path], out: outLines.add, err: errLines.add),
      1,
    );
    expect(errLines.last, contains('invalid pack'));
    final huge = File('${dir.path}/huge.json').openSync(mode: FileMode.write);
    huge.truncateSync(maxPackBytes + 1);
    huge.closeSync();
    expect(auditMain(['${dir.path}/huge.json'], err: errLines.add), 1);
    expect(errLines.last, contains('exceeds 8 MiB'));
    expect(
      auditMain(
        <String>[bad.path, good.path],
        out: outLines.add,
        err: errLines.add,
      ),
      1, // any invalid file fails the run, but both files are processed
    );
    expect(
      outLines.any((String l) => l.contains('id: synthetic-6-100@2')),
      isTrue,
    );
    expect(
      auditMain(<String>[good.path], out: outLines.add, err: errLines.add),
      0,
    );
  });

  test('reports missing coverage and missing RFI seats', () {
    final Map<String, dynamic> raw =
        jsonDecode(syntheticPack(depth: 100)) as Map<String, dynamic>;
    final List<dynamic> nodes = raw['nodes'] as List<dynamic>;
    final source = raw['source'] as Map<String, dynamic>;
    source['redistributable'] = false;
    source['personalBackup'] = false;
    nodes.removeWhere(
      (dynamic n) => (n as Map<String, dynamic>)['id'] == 'utg-rfi',
    );
    final Map<String, dynamic> coNode = nodes.firstWhere(
      (dynamic n) => (n as Map<String, dynamic>)['id'] == 'co-rfi',
    ) as Map<String, dynamic>;
    (coNode['hands'] as Map<String, dynamic>)
      ..remove('AA')
      ..remove('AKs')
      ..remove('KK');
    final String report = auditPack(jsonEncode(raw), 'gaps.json');

    expect(report, contains('warning: source is not marked redistributable'));
    expect(
      report,
      contains('scenarios: RFI 4 spots, 673 rows (673 reachable)'),
    );
    expect(report, contains('missing RFI seats: UTG'));
    expect(report, contains('CO incomplete coverage'));
    expect(report, contains('HJ ')); // remaining seats still compared
    expect(report, contains('node co-rfi: 166/169 class rows present'));
    // The removed node prints no representative rows.
    expect(
      report.split('\n').any((String l) => l.trim().startsWith('UTG:')),
      isFalse,
    );
  });
}
