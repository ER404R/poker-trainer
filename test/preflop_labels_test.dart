import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/packs/labels.dart';
import 'package:poker_trainer/packs/pack.dart';

void main() {
  test('spot labels identify hero, opponent and sizing, not the strategy', () {
    final pack = validatePack(syntheticPack());
    final labels = {for (final s in pack.nodes) s.id: preflopSpotLabel(s)};
    expect(labels['co-rfi'], 'CO · Open first in');
    expect(labels['bb-co'], 'BB · vs CO open to 3 BB');
    expect(labels['bb-sb'], 'BB · vs SB open to 3 BB');
    expect(labels['vs-three'], 'CO · vs BTN 3-bet to 9 BB');
    expect(
      labels['squeezed'],
      contains('BTN Call to 3 BB → BB Raise to 12 BB'),
    );
    expect(labels['vs-shove'], contains('BTN All-in 100 BB'));
    expect(labels.values.toSet(), hasLength(pack.nodes.length));
  });
}
