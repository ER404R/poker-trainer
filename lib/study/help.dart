/// On-demand help (brief §9): one bottom-sheet help entry, backed by the
/// glossary. No tutorial overlays — the drill carries a '?' and every
/// verdict tag opens the sheet at its own one-line explanation.
library;

import 'package:flutter/material.dart';

import '../maths/glossary.dart';

/// One-line explanations for the verdict vocabulary and session words.
/// Keys are the exact words the UI shows, so a tap always resolves.
const Map<String, String> helpTerms = <String, String>{
  'Correct':
      'Your action matches the chart for this hand, or sits inside the tie '
      'tolerance of the chart\'s best action. The bars show the shares.',
  'Mix':
      'More than one action is correct. A 50/50 split means play each '
      'action about half the time, not that either action is half wrong.',
  'Wrong':
      'Your action or frequency estimate is outside the accepted range. '
      'Compare your answer with the bars.',
  'Also acceptable (within 0.01 BB)':
      'Your action loses almost nothing: it sits inside the 0.01 BB tie '
      'tolerance of the chart\'s best action.',
  'Not in chart': 'The chart never plays this action with this hand.',
  'No data for this hand':
      'The chart has no answer for this hand, so it is not graded.',
  'Ticket':
      'Tickets 00–99 map to action bands. The mapping is shown after '
      'you answer.',
  'Correct ticket': 'Your action matches the band the ticket maps to.',
  'Ticket miss': 'Your action is outside the band the ticket maps to.',
  'Streak':
      'Consecutive correct answers in this session. A wrong answer '
      'resets the streak; your best is kept on this device only.',
  'Practice':
      'Practice sessions are not saved to Review. Only your best streak '
      'is saved.',
};

/// Terms offered by the general '?' sheet: the words most likely to come
/// up mid-drill, pulled from the glossary plus the verdict vocabulary.
const List<String> _generalTerms = <String>[
  'Correct',
  'Mix',
  'Wrong',
  'Also acceptable (within 0.01 BB)',
  'Not in chart',
  'No data for this hand',
  'Streak',
  'Practice',
];

/// Opens the help sheet at [term]'s one-line explanation, or at the general
/// list when [term] is null. Every entry links to the full Glossary.
Future<void> showHelpSheet(BuildContext context, {String? term}) {
  final List<(String, String)> rows = term == null
      ? [for (final t in _generalTerms) (t, helpTerms[t] ?? '')]
      : [
          (
            term,
            helpTerms[term] ?? terms[term] ?? 'See the glossary for details.',
          ),
        ];
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (BuildContext sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            term ?? 'Help',
            key: const ValueKey<String>('help-title'),
            textAlign: TextAlign.center,
            style: Theme.of(sheetContext).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final (String label, String body) in rows)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(body, style: const TextStyle(fontSize: 13)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextButton.icon(
              key: const ValueKey<String>('help-glossary'),
              onPressed: () {
                Navigator.pop(sheetContext);
                Navigator.push<void>(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const Glossary()),
                );
              },
              icon: const Icon(Icons.menu_book_outlined, size: 18),
              label: const Text('Open glossary'),
            ),
          ),
        ],
      ),
    ),
  );
}
