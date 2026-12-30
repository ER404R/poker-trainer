import 'classes.dart';
import 'pack.dart';

/// The denominator for a complete opening range includes all holdings.
/// Don't extrapolate from a subset, or treat a missing row as a fold.
double? aggregateOpen(Spot spot) {
  if (spot.state.scenario != 'RFI' || spot.hands.length != handNames.length) {
    return null;
  }
  final open = spot.actions.indexWhere((action) => action == ('raise', 3000));
  if (open < 0) return null;
  var total = 0.0;
  for (final name in handNames) {
    final hand = spot.hands[name];
    if (hand == null || !hand.reachable) return null;
    total += comboCount(name) * hand.p[open];
  }
  return total / 1326;
}

String bb(int mbb) {
  final value = (mbb / 1000).toStringAsFixed(3);
  return '${value.replaceFirst(RegExp(r'\.?0+$'), '')} BB';
}

/// Display implied targets without changing the order or the action vectors.
String choiceLabel(Spot spot, int index, int stackMbb) {
  final (id, target) = spot.actions[index];
  final callTo = spot.state.contributions[spot.actor]! + spot.state.callMbb;
  return switch (id) {
    'allIn' => actionLabel(('allIn', stackMbb)),
    'raise' when target == stackMbb => actionLabel(('allIn', stackMbb)),
    'call' || 'complete' => actionLabel((id, callTo)),
    _ => actionLabel((id, target)),
  };
}

String actionLabel((String, int?) action) {
  final (id, target) = action;
  final suffix = target == null || target == 0 ? '' : ' ${bb(target)}';
  return switch (id) {
    'fold' => 'Fold',
    'check' => 'Check',
    'raise' => 'Raise to$suffix',
    'call' => 'Call${suffix.isEmpty ? '' : ' to$suffix'}',
    'complete' => 'Complete$suffix',
    'allIn' => 'All-in$suffix',
    _ => throw ArgumentError.value(action),
  };
}

String rakeLabel(Map<String, dynamic> rake) =>
    '${rake['percent']}% · ${bb(rake['capMbb'])} cap · ${rake['rule']} · ${bb(rake['dropMbb'])} drop';

String percentage(double frequency) {
  if (frequency > 0 && frequency < .000001) return '<0.0001%';
  return '${(frequency * 100).toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '')}%';
}
