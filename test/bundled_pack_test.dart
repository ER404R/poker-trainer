// The app ships the rake-free 6-max/100 BB charts as a bundled asset and
// installs them on first launch (lib/main.dart). These tests keep the asset
// honest: it parses, stays unverified, covers all 35 spots and carries the
// redistribution metadata the manager's backup rules rely on. Read from disk
// because rootBundle hangs inside host widget tests.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/pack.dart';

void main() {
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
}
