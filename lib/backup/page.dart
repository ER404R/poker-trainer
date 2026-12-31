import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../demo/controller.dart';
import '../study/providers.dart';
import 'archive.dart';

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

class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});
  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  bool busy = false, safety = true;
  String status = '';
  Archive? preview;

  Future<void> guard(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      status = '';
    });
    try {
      await task();
    } catch (e) {
      if (mounted) setState(() => status = 'Operation failed: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> backup({bool safetyCopy = false}) async {
    final bytes = await exportBackup(ref.read(repositoryProvider).database);
    final contents = await previewBackup(bytes);
    if (!mounted) return false;
    final uri = await FilePicker.saveFile(
      fileName:
          'poker-${safetyCopy ? "safety" : "study"}-${DateTime.now().millisecondsSinceEpoch}.json',
      mimeType: 'application/json',
      bytes: bytes,
      dialogTitle: safetyCopy
          ? 'Save current data first'
          : 'Save private backup',
    );
    if (!mounted) return false;
    setState(
      () => status = uri == null
          ? 'Save cancelled. No data replaced.'
          : 'Saved ${contents.description}.',
    );
    return uri != null;
  }

  Future<void> choose() async {
    setState(() => preview = null);
    final bytes = await openDocument(
      'Open Poker Trainer backup',
      maxBackupBytes,
    );
    if (bytes == null) return;
    final result = await previewBackup(bytes);
    if (mounted) setState(() => preview = result);
  }

  Future<void> replace() async {
    final archive = preview!;
    if (safety && !await backup(safetyCopy: true)) return;
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Replace all local data?'),
        content: const Text(
          'This removes sessions and settings not in the file. There is no merge or undo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Replace data'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await restoreBackup(ref.read(repositoryProvider).database, archive);
    if (!mounted) return;
    ref.invalidate(runsProvider);
    ref.invalidate(assessmentProvider);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Backup restored.')));
    setState(() => busy = false);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Backup & restore')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Save a private, unencrypted JSON file. Keep it somewhere safe. '
              'Includes sessions, drawings and settings. Limit: 32 MiB. '
              'The bundled chart ships with the app and is never part of a backup.',
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: busy
                  ? null
                  : () => guard(() async {
                      await backup();
                    }),
              icon: const Icon(Icons.save_outlined),
              label: const Text('Export backup'),
            ),
            const Divider(height: 32),
            OutlinedButton(
              onPressed: busy ? null : () => guard(choose),
              child: const Text('Preview a backup'),
            ),
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty) SelectableText(status),
            if (preview case final archive?) ...[
              Text(
                'Restore preview',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(archive.description),
              CheckboxListTile(
                value: safety,
                onChanged: busy ? null : (v) => setState(() => safety = v!),
                title: const Text('Save safety backup first'),
              ),
              FilledButton.tonal(
                onPressed: busy ? null : () => guard(replace),
                child: const Text('Review replacement'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
