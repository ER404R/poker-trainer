import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'repository.dart';

/// The database owner for the app: study runs, drawings, preferences and the
/// legacy demo session tables all live on this repository's database.
final repositoryProvider = Provider((ref) {
  final repository = DemoRepository();
  ref.onDispose(repository.close);
  return repository;
});
