import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../demo/controller.dart';
import '../packs/pack.dart';
import '../packs/providers.dart';
import 'store.dart';
import 'types.dart';

final storeProvider = Provider((ref) {
  final store = StudyStore(ref.watch(repositoryProvider).database);
  // The store owns the ephemeral practice database; close it with the
  // provider so it never outlives the session that created it.
  ref.onDispose(store.dispose);
  return store;
});

/// Open the exact frozen assessment before routing to any solution views.
/// The one chart ships bundled, so a pending run restores against it.
final assessmentProvider = FutureProvider<(Pack, Run)?>((ref) async {
  final store = ref.watch(storeProvider);
  final key = await store.pendingAssessment();
  if (key == null) return null;
  final run = (await store.history(key)).singleWhere((r) => !r.finished);
  return (await ref.watch(chartProvider.future), run);
});

final runsProvider = FutureProvider.autoDispose.family<List<Run>, String>(
  (ref, key) => ref.watch(storeProvider).history(key),
);
