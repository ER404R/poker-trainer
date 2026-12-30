import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../demo/controller.dart';
import '../packs/pack.dart';
import '../packs/providers.dart';
import 'store.dart';
import 'types.dart';

final storeProvider = Provider(
  (ref) => StudyStore(ref.watch(repositoryProvider).database),
);

/// Open the exact frozen assessment before routing to any solution views.
final assessmentProvider = FutureProvider<(Pack, Run)?>((ref) async {
  final store = ref.watch(storeProvider);
  final catalog = ref.watch(catalogProvider);
  final key = await store.pendingAssessment();
  if (key == null) return null;
  final run = (await store.history(key)).singleWhere((r) => !r.finished);
  return (await catalog.load(key), run);
});

final packProvider = FutureProvider.autoDispose.family<Pack, String>(
  (ref, key) => ref.watch(catalogProvider).load(key),
);
final runsProvider = FutureProvider.autoDispose.family<List<Run>, String>(
  (ref, key) => ref.watch(storeProvider).history(key),
);
