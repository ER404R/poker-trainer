import 'dart:io';

import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/pack.dart';

void main() {
  final output = Directory('build/fixtures')..createSync(recursive: true);
  for (final depth in [100, 200]) {
    final pack = validatePack(syntheticPack(depth: depth));
    final file = File('${output.path}/${pack.id}.json');
    file.writeAsStringSync(pack.raw);
    stdout.writeln('${file.path}: ${pack.nodes.length} synthetic spots');
  }
}
