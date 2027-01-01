import 'dart:math' show max;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';
import 'store.dart';

/// No sessions, hands, timestamps or position history. An existing best
/// from before continuous play is kept; the current streak starts at zero.
typedef Streak = ({int current, int best});

Future<Streak> _read(StudyStore store, String key) async {
  final saved = await store.setting('streak:$key');
  final current = saved['current'] as int? ?? 0;
  return (current: current, best: max(current, saved['best'] as int? ?? 0));
}

final streakProvider = FutureProvider.family<Streak, String>(
  (ref, key) => _read(ref.watch(storeProvider), key),
);

/// Keep the write independent of the drill route: a player can tap Back
/// immediately after an answer and the setup screen will still refresh.
final _record = Provider((ref) {
  final store = ref.watch(storeProvider);
  var disposed = false;
  ref.onDispose(() => disposed = true);
  return (String key, bool correct) async {
    final streak = await store.db.transaction(() async {
      final old = await _read(store, key);
      final current = correct ? old.current + 1 : 0;
      final best = max(current, old.best);
      await store.saveSetting('streak:$key', {
        'current': current,
        'best': best,
      });
      return (current: current, best: best);
    });
    if (!disposed) ref.invalidate(streakProvider(key));
    return streak;
  };
});

Future<Streak> recordDecision(
  WidgetRef ref,
  String key, {
  required bool correct,
}) => ref.read(_record)(key, correct);
