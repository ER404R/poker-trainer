/// The shared note editor (spec §5 annotations): one public entry point
/// reusable by the study player and the session history. Returns the edited
/// note text, or null when the user cancels. Bookmark state is owned by the
/// caller — the signature carries only the note, so callers pass their own
/// current bookmark flag through to the store unchanged.
///
/// The dialog owns its [TextEditingController] and disposes it with the
/// dialog state, so the controller outlives the route exit animation.
library;

import 'package:flutter/material.dart';

/// Edits one note and returns it, or null when cancelled.
Future<String?> editStudyNote(BuildContext context, String initial) =>
    showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => _NoteEditor(initial: initial),
    );

class _NoteEditor extends StatefulWidget {
  const _NoteEditor({required this.initial});

  final String initial;

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Note'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _controller,
              decoration: const InputDecoration(
                labelText: 'Note',
                hintText: 'Your own reasoning — never graded',
              ),
              minLines: 2,
              maxLines: 4,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey<String>('noteCancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey<String>('noteSave'),
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
