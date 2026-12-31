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

/// Identify the opponent and sizing without exposing a hand's strategy.
String preflopSpotLabel(Spot spot) {
  final hero = spot.actor;
  final line = spot.history.where((a) => a.$2 != 'fold');
  switch (spot.state.scenario) {
    case 'RFI':
      return '$hero · Open first in';
    case 'Facing open':
    case 'Facing 3-bet':
      final (seat, _, target) = line.last;
      final bet = spot.state.scenario == 'Facing open' ? 'open' : '3-bet';
      return '$hero · vs $seat $bet to ${bb(target)}';
    default:
      final actions = [
        for (final (seat, action, amount) in line)
          '$seat ${actionLabel((action, amount))}',
      ];
      return '$hero · ${actions.join(' → ')}';
  }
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

String rakeLabel(Map<String, dynamic> rake, {bool detailed = false}) {
  if (!detailed &&
      rake['percent'] == 0 &&
      rake['capMbb'] == 0 &&
      rake['dropMbb'] == 0) {
    return 'No rake';
  }
  return '${rake['percent']}% · ${bb(rake['capMbb'])} cap · ${rake['rule']} · ${bb(rake['dropMbb'])} drop';
}

/// The smallest frequency the app treats as a real strategy weight. Solver
/// output carries epsilon noise (e.g. 1e-8 raises on pure-fold hands); below
/// this threshold a frequency counts as zero for support, mixed-hand and
/// contrast detection, and displays as '<0.01%'. One constant keeps the
/// display and the grading contract in agreement.
const double kFrequencyEpsilon = 1e-4;

/// Display percentage, rounded to 2 decimals. A positive frequency that
/// rounds away to zero stays explicitly tiny instead of showing 0%.
/// Precision is the content in the matrix and list views; feedback and
/// reveal rows use [mixPercentage] instead.
String percentage(double frequency) {
  if (frequency > 0 && frequency < kFrequencyEpsilon) return '<0.01%';
  return '${(frequency * 100).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}%';
}

/// Whole-percent share for feedback headline and reveal rows: mixes read as
/// instructions ('Raise 62% / Fold 38%'), not solver noise.
String mixPercentage(double frequency) {
  if (frequency < kFrequencyEpsilon) return '0%';
  if (frequency < .01) return '<1%';
  if (frequency > .99 && frequency <= 1 - kFrequencyEpsilon) return '>99%';
  return '${(frequency * 100).round()}%';
}

/// One plain chart-identity line shared by Home, Preflop and Ranges:
/// '6-max · 100 BB · no rake · GTOpen'. The source label is the first word
/// of the pack's source name ('GTOpen experimental' → 'GTOpen').
String chartIdentity(Pack pack) =>
    '${pack.seats.length}-max · ${bb(pack.stackMbb)} · '
    '${rakeLabel(<String, dynamic>{'percent': pack.rake.percent, 'capMbb': pack.rake.capMbb, 'rule': pack.rake.rule, 'dropMbb': pack.rake.dropMbb})} · '
    '${sourceLabel(pack)}';

/// The short source label for the identity line.
String sourceLabel(Pack pack) {
  final String name = '${pack.source['name'] ?? ''}'.trim();
  if (name.isEmpty) return 'chart';
  return name.split(RegExp(r'\s+')).first;
}
