import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/demo/controller.dart';
import 'package:poker_trainer/demo/fixture.dart';
import 'package:poker_trainer/demo/repository.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/playable.dart';
import 'package:poker_trainer/study/endless.dart';
import 'package:poker_trainer/study/engine.dart';

void main() {
  test('three rounded frequencies always add to 100', () {
    expect(wholePercentages([.1657, .4066, .4277]), [16, 41, 43]);
    expect(wholePercentages([.1214, .4407, .4379]), [12, 44, 44]);
    expect(wholePercentages([.10, .90, 0]), [10, 90, 0]);
  });

  testWidgets('a small play is not an equal mix when the top two tie', (
    tester,
  ) async {
    final db = DemoRepository.memory();
    addTearDown(db.close);
    final data = jsonDecode(syntheticPack()) as Map;
    final spot = (data['nodes'] as List).singleWhere(
      (s) => s['id'] == 'btn-co',
    );
    data['nodes'] = [spot];
    spot['hands'] = {
      '87s': {
        'p': [.1214, .4407, .4379],
        'reach': 1,
      },
    };
    final pack = derivePlayable(validatePack(jsonEncode(data)));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(db)],
        child: MaterialApp(home: EndlessDrill(pack: pack)),
      ),
    );
    await tester.pumpAndSettle();
    for (final choice in [0, 1, 2]) {
      await tester.tap(find.byKey(ValueKey('action-$choice')));
      await tester.pumpAndSettle();
      expect(find.text('Correct'), findsOneWidget);
      expect(find.text('12%'), findsOneWidget);
      expect(find.text('44%'), findsNWidgets(2));
      expect(find.text('Equal mix'), findsNothing);
      expect(
        find.text(choice == 0 ? 'Less frequent' : 'Tied for most played'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('advance')));
      await tester.pumpAndSettle();
    }
  });
}
