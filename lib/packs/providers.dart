import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../demo/controller.dart';
import 'catalog.dart';
import 'pack.dart';

final catalogProvider = Provider<Catalog>(
  (ref) => ref.watch(repositoryProvider).catalog,
);
final profilesProvider = FutureProvider(
  (ref) => ref.watch(catalogProvider).list(),
);

/// Never derive a filesystem path from a content URI, or trust the size
/// reported by a document provider. Enforce the limit as bytes arrive.
Future<Uint8List> boundedRead(Stream<List<int>> stream, int limit) async {
  final data = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (chunk.length > limit - data.length) {
      throw FormatException('File exceeds the $limit byte limit.');
    }
    data.add(chunk);
  }
  return data.takeBytes();
}

Future<Uint8List?> openDocument(String title, int limit) async {
  final file = await FilePicker.pickFile(dialogTitle: title);
  if (file == null) return null;
  if ((file.lengthSync() ?? 0) > limit) {
    throw FormatException('File exceeds the $limit byte limit.');
  }
  return boundedRead(file.readAsByteStream(), limit);
}

Future<Pack?> pickPack() async {
  final bytes = await openDocument('Open solution JSON', maxPackBytes);
  if (bytes == null) return null;
  return Isolate.run(() => validatePack(utf8.decode(bytes)));
}
