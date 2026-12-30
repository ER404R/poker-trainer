import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/classes.dart';

void main() {
  test('complete, mutually exclusive hand and combo partition', () {
    final all = <(String, String)>{};
    final families = <String, int>{};
    for (final name in handNames) {
      final combos = holdings(name);
      expect(combos.length, comboCount(name));
      for (final (a, b) in combos) {
        expect(a, isNot(b));
        expect(all.contains((b, a)), isFalse);
        expect(all.add((a, b)), isTrue);
      }
      families.update(handFamily(name), (n) => n + 1, ifAbsent: () => 1);
    }
    expect(all.length, 1326);
    expect(families.values, unorderedEquals([13, 12, 12, 66, 66]));
    expect(holdings('AA', blocked: {'A♠'}), hasLength(3));
    expect(holdings('AKs', blocked: {'A♠', 'K♦'}), hasLength(2));
    expect(holdings('AKo', blocked: {'A♠', 'K♦'}), hasLength(7));
    expect(() => holdings('KAo'), throwsArgumentError);
  });
}
