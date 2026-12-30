import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'model.dart';
import 'repository.dart';

final repositoryProvider = Provider((ref) {
  final repository = DemoRepository();
  ref.onDispose(repository.close);
  return repository;
});

final sessionsProvider = AsyncNotifierProvider<Sessions, List<Session>>(
  Sessions.new,
);

class Sessions extends AsyncNotifier<List<Session>> {
  @override
  Future<List<Session>> build() => ref.watch(repositoryProvider).history();

  Future<void> start() => _save((db) => db.start(Random().nextInt(1 << 31)));

  Future<void> answer(Session session, bool raised) =>
      _save((db) => db.answer(session.id, session.index, raised));

  Future<void> next(Session session) =>
      _save((db) => db.next(session.id, session.index));

  // Keep the deal visible during the write. Reload even on failure: a previous
  // submission may have committed before the UI received its result.
  Future<void> _save(Future<void> Function(DemoRepository) write) async {
    final db = ref.read(repositoryProvider);
    try {
      await write(db);
    } finally {
      state = await AsyncValue.guard(db.history);
    }
  }
}
