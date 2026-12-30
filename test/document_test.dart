import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/providers.dart';

void main() {
  test('stream limit applies before any extra data is accepted', () async {
    Stream<List<int>> chunks() async* {
      yield [1, 2];
      yield [3, 4];
    }

    expect(await boundedRead(chunks(), 4), [1, 2, 3, 4]);
    await expectLater(boundedRead(chunks(), 3), throwsFormatException);
  });
}
