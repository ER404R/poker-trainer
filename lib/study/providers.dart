import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../demo/controller.dart';
import 'store.dart';

final storeProvider = Provider((ref) {
  final store = StudyStore(ref.watch(repositoryProvider).database);
  ref.onDispose(store.dispose);
  return store;
});
