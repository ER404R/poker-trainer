/// Milestone 3 (spec §6A.C): pure-Dart typed feedback builder. No Flutter
/// imports: every statement is a typed [Fact] with local English template
/// output and an evidence reference tracing the numbers to a node, an attempt
/// or a calculation. No solver rationale is ever invented, and optional
/// clauses are suppressed when data is missing.
///
/// Priority (spec §6A.C): data warnings first, then near ties, then supported
/// or unsupported decisions. A missing EV yields the 'EV unavailable for this
/// spot.' fact and omits EV rankings, costs and missing comparisons (spec §6:
/// missing EV is null, never zero).
library;

import '../packs/labels.dart';
import '../packs/pack.dart';
import 'engine.dart';
import 'types.dart';

/// Kinds of traceable statements (spec §6A.C table).
enum FactKind {
  /// What the player chose, or the non-answer status (attempt).
  outcome,

  /// Reference frequencies at the node (node strategy row).
  reference,

  /// EV loss in BB, only when the reference provides EVs (calc).
  evLoss,

  /// Unsupported action within the visible EV tolerance (calc).
  nearTie,

  /// Nearest-hand contrast (engine neighbour + node row).
  comparison,

  /// User vs reference split and its score (attempt + calc splitScore).
  split,

  /// RNG ticket and its reference mapping (calc tickets).
  ticket,

  /// Missing or unreachable data (node row).
  evidenceGap,

  /// Pack-level data warning such as a flagged contradiction (pack + calc).
  dataWarning,

  /// Meta note: assistance, confidence flags (attempt).
  note,

  /// Reconstruction extra/missing combos, selected action only (calc).
  reconstruction,

  /// Same hand across two stack depths (calc).
  depthContrast,
}

/// One rendered, traceable statement. [evidence] names the node, attempt or
/// calculation the numbers come from.
class Fact {
  const Fact(this.kind, this.text, this.evidence);

  final FactKind kind;
  final String text;
  final String evidence;
}

/// The primary next-exercise link (spec §6A.B: Compare, Range, Drill this
/// spot; §6D: offer a frequency estimate for mixed references).
enum NextExercise { none, compare, range, practise, frequency }

/// One reference action for the visual frequency bars: the displayed share,
/// whether the player chose it and whether it is the chart's unique main
/// play. Ties produce no dominant marker, so the card never implies a single
/// best action when the chart is genuinely balanced.
typedef MixEntry = ({String label, double p, bool chosen, bool dominant});

/// Typed feedback. [warnings] render once before [facts]; [mix] drives the
/// proportional frequency bars that replace the old duplicate reference line.
///
/// [headline] is the plain verdict word ('Correct', 'Mix', 'Wrong', 'Unknown'
/// or a split score) and [detail] the one supporting sentence; [tag] carries
/// the retired-chip vocabulary and, in RNG mode, the execution verdict so a
/// ticket miss stays separate from chart validity.
class StudyFeedback {
  const StudyFeedback({
    required this.templateId,
    required this.facts,
    this.warnings = const <String>[],
    this.next = NextExercise.none,
    this.headline,
    this.detail,
    this.tag,
    this.mix,
  });

  /// Which §6A.C pattern produced this feedback.
  final String templateId;
  final List<Fact> facts;
  final List<String> warnings;
  final NextExercise next;
  final String? headline;
  final String? detail;
  final String? tag;

  /// Per-action reference shares for the bars; null until a row exists.
  final List<MixEntry>? mix;
}

/// The spot named by [prompt.node], or null when the pack lacks it.
Spot? spotOf(Pack pack, String nodeId) {
  for (final Spot spot in pack.nodes) {
    if (spot.id == nodeId) return spot;
  }
  return null;
}

/// The reference row for [prompt.hand]. A missing row is null, never a fold
/// (spec §3); an explicit unreachable row keeps [Strategy.reachable] false.
Strategy? strategyOf(Pack pack, Prompt prompt) =>
    spotOf(pack, prompt.node)?.hands[prompt.hand];

String _two(int n) => n.toString().padLeft(2, '0');

String _num(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

/// Contiguous ranges of an engine ticket map (spec §5 frequency: 100 tickets,
/// fixed action ordering): (action index, first ticket, last ticket).
List<(int, int, int)> ticketRanges(List<int> map) {
  final ranges = <(int, int, int)>[];
  for (int i = 0; i < map.length;) {
    int j = i;
    while (j < map.length && map[j] == map[i]) {
      j++;
    }
    ranges.add((map[i], i, j - 1));
    i = j;
  }
  return ranges;
}

/// English rendering of a built feedback: warnings first, then every fact.
String describeFeedback(StudyFeedback feedback) => <String>[
  ...feedback.warnings,
  ...feedback.facts.map((Fact fact) => fact.text),
].join('\n');

/// Spec §6 near tie: an unsupported action whose EV loss is within the
/// visible tolerance. Missing EV is never treated as zero.
bool isNearTie(Grade grade) {
  final double? loss = grade.loss;
  return grade.supported == false && loss != null && loss <= grade.tolerance;
}

/// 'You raised to 3 BB.' style outcome sentence for a chosen action.
String _past(Spot spot, int index) {
  final (String id, int? to) = spot.actions[index];
  final amount = to == null ? '' : ' to ${bb(to)}';
  return switch (id) {
    'fold' => 'folded',
    'check' => 'checked',
    'call' => 'called$amount',
    'complete' => 'completed$amount',
    'raise' => 'raised$amount',
    'allIn' => 'moved all-in',
    _ => 'chose ${actionLabel((id, to))}',
  };
}

/// 'Fold 70% · Raise to 3 BB 30%' for a strategy row. Two decimals: the
/// matrix and list views keep the exact solver precision.
String splitText(Spot spot, List<double> p, int stackMbb) => <String>[
  for (int i = 0; i < p.length; i++)
    '${choiceLabel(spot, i, stackMbb)} ${percentage(p[i])}',
].join(' · ');

/// Whole-percent split text for feedback headline and reveal rows (brief
/// §4): mixes read as instructions ('Raise 62% / Fold 38%'), not solver
/// noise. The 2-decimal [splitText] stays for the matrix and list views.
String mixSplitText(Spot spot, List<double> p, int stackMbb) => <String>[
  for (int i = 0; i < p.length; i++)
    '${choiceLabel(spot, i, stackMbb)} ${mixPercentage(p[i])}',
].join(' · ');

/// Index of the most-played action: the 'Best' marker of a reveal row.
int dominantAction(List<double> p) {
  var best = 0;
  for (var i = 1; i < p.length; i++) {
    if (p[i] > p[best]) best = i;
  }
  return best;
}

/// Only name a main play when the displayed shares distinguish it.
int? uniqueDominant(List<double> p) {
  if (p.isEmpty) return null;
  final best = dominantAction(p);
  final share = mixPercentage(p[best]);
  for (var i = 0; i < p.length; i++) {
    if (i != best && mixPercentage(p[i]) == share) return null;
  }
  return best;
}

/// The typed facts for one attempt against the reference (spec §6A.C).
///
/// [nearest] resolves the spec §6A.B nearest hand; the default uses the
/// engine. Returns the evidence-gap template when the node, hand or row is
/// missing, so a partial dataset never produces invented numbers.
StudyFeedback buildFeedback({
  required Pack pack,
  required Prompt prompt,
  required Attempt answer,
  required Grade grade,
  String? Function(String hand)? nearest,
}) {
  final facts = <Fact>[];
  final warnings = <String>[];
  String templateId = 'unknown';
  final Spot? spot = spotOf(pack, prompt.node);
  final Strategy? row = spot?.hands[prompt.hand];
  final bool hasRow = row != null && row.reachable;

  // Data warnings render first (spec §6A.C priority).
  if (grade.contradiction) {
    warnings.add(
      'Data review: the reference flags a contradiction between supported '
      'actions and EV gaps. Excluded from adaptive scoring until reviewed.',
    );
  }

  // Outcome or non-answer status (spec §5: a timeout never records an
  // automatic fold; skipped and timed-out answers stay separate).
  switch (answer.status) {
    case 'skipped':
      templateId = 'status';
      facts.add(
        const Fact(
          FactKind.outcome,
          'Skipped — no answer recorded.',
          'attempt.status',
        ),
      );
    case 'timeout':
      templateId = 'status';
      facts.add(
        const Fact(
          FactKind.outcome,
          'Timed out — no answer recorded. Not recorded as a fold.',
          'attempt.status',
        ),
      );
    default:
      if (answer.split != null) {
        facts.add(
          const Fact(
            FactKind.outcome,
            'You submitted a split estimate.',
            'attempt.split',
          ),
        );
      } else if (answer.choice != null && spot != null) {
        facts.add(
          Fact(
            FactKind.outcome,
            'You ${_past(spot, answer.choice!)}.',
            'attempt.choice',
          ),
        );
      } else {
        facts.add(
          const Fact(FactKind.outcome, 'No answer recorded.', 'attempt'),
        );
      }
  }

  if (spot == null) {
    facts.add(
      Fact(
        FactKind.evidenceGap,
        'This spot is missing from the chart.',
        'pack ${pack.key}/nodes',
      ),
    );
    return StudyFeedback(
      templateId: 'evidence-gap',
      facts: facts,
      warnings: warnings,
      headline: 'No chart data for this hand',
      tag: 'No data for this hand',
    );
  }
  if (!hasRow) {
    facts.add(
      Fact(
        FactKind.evidenceGap,
        row == null
            ? 'Hand ${prompt.hand} is not in the reference for this spot.'
            : 'Hand ${prompt.hand} is marked unreachable in the reference '
                  'for this spot.',
        'node ${prompt.node}/hands/${prompt.hand}',
      ),
    );
    return StudyFeedback(
      templateId: 'evidence-gap',
      facts: facts,
      warnings: warnings,
      headline: 'No chart data for this hand',
      tag: 'No data for this hand',
    );
  }

  // The visual frequency bars replace the old duplicate 'Reference:' line
  // (brief §4): whole-percent shares, epsilon noise excluded, chosen and
  // unique-dominant actions marked.
  final int? choice = answer.choice;
  final int? chosenIndex =
      choice != null && choice >= 0 && choice < row.p.length ? choice : null;
  final int? domIndex = uniqueDominant(row.p);
  final List<MixEntry> mix = <MixEntry>[
    for (int i = 0; i < row.p.length; i++)
      if (row.p[i] >= kFrequencyEpsilon)
        (
          label: choiceLabel(spot, i, pack.stackMbb),
          p: row.p[i],
          chosen: chosenIndex == i,
          dominant: domIndex == i,
        ),
  ];

  // EV clauses: only what the data supports (spec §6A.C, §6). The missing-EV
  // gap surfaces only when it changes the verdict, never as filler.
  final bool nearTie = isNearTie(grade);
  if (row.evBb == null) {
    if (grade.error == true) {
      facts.add(
        Fact(
          FactKind.evidenceGap,
          'EV unavailable for this spot.',
          'node ${prompt.node}/hand ${prompt.hand}/evBb',
        ),
      );
    }
  } else if (grade.loss != null) {
    if (nearTie) {
      facts.add(
        Fact(
          FactKind.nearTie,
          'The reference does not use this action. Its EV is within '
              '${grade.tolerance} BB of the best action.',
          'calc max(evBb) - evBb[choice] <= tolerance',
        ),
      );
    } else {
      facts.add(
        Fact(
          FactKind.evLoss,
          'EV loss ${grade.loss!.toStringAsFixed(grade.loss! > 0 && grade.loss! < .01 ? 5 : 2)} BB.',
          'calc max(evBb) - evBb[choice]',
        ),
      );
    }
  }

  // Verdict for a chosen action (spec §6: supported, near tie, unsupported
  // and unknown stay distinct). The duplicate 'in the chart at' and
  // 'does not use' lines are gone: the headline word and the bars carry
  // them once (brief §4).
  NextExercise next = NextExercise.none;
  if (nearTie) templateId = 'near-tie';
  if (choice != null && choice >= 0 && choice < row.p.length) {
    final int positives = row.p
        .where((double x) => x >= kFrequencyEpsilon)
        .length;
    if (grade.supported == true) {
      if (positives >= 2) {
        templateId = 'supported-mix';
        next = NextExercise.frequency;
      } else {
        templateId = 'supported';
      }
    } else if (grade.supported == false && !nearTie) {
      templateId = 'unsupported';
      final (String actionId, _) = spot.actions[choice];
      if (actionId == 'fold' && spot.state.scenario == 'RFI') {
        final int raise = spot.actions.indexWhere(
          ((String, int?) a) => a.$1 == 'raise',
        );
        final double openP = raise >= 0 ? row.p[raise] : 0;
        if (openP > 0) {
          templateId = 'missed-open';
          facts.add(
            Fact(
              FactKind.reference,
              'The chart opens ${prompt.hand} '
                  '${mixPercentage(openP)} of the time.',
              'node ${prompt.node}/hand ${prompt.hand}/p[$raise]',
            ),
          );
        }
      }
    } else if (grade.supported == null) {
      templateId = 'unknown';
      facts.add(
        Fact(
          FactKind.evidenceGap,
          'Action support is unknown for this hand.',
          'node ${prompt.node}/hands/${prompt.hand}',
        ),
      );
    }
  } else if (answer.split == null && answer.status == 'answered') {
    templateId = 'unknown';
  }

  // RNG ticket mapping, shown after answering (spec §5 frequency, §6).
  var ticketMapped = false;
  if (prompt.mode == Mode.rng) {
    List<int> map = const <int>[];
    try {
      map = tickets(row.p);
    } on ArgumentError {
      map = const <int>[];
    }
    final int ticket = prompt.ticket;
    if (map.isNotEmpty && ticket >= 0 && ticket < map.length) {
      ticketMapped = true;
      final int refIndex = map[ticket];
      facts.add(
        Fact(
          FactKind.ticket,
          'Ticket ${_two(ticket)} maps to '
              '${choiceLabel(spot, refIndex, pack.stackMbb)}.',
          'calc tickets(p)[$ticket]',
        ),
      );
      facts.add(
        Fact(
          FactKind.ticket,
          'Reference mapping: '
              '${ticketRanges(map).map((r) => '${choiceLabel(spot, r.$1, pack.stackMbb)} '
                  '${_two(r.$2)}–${_two(r.$3)}').join(' · ')}.',
          'calc tickets(p)',
        ),
      );
      templateId = 'ticket';
      if (grade.error == true && choice != refIndex) {
        facts.add(
          const Fact(
            FactKind.note,
            'RNG execution is graded separately from strategy knowledge.',
            'calc tickets(p)',
          ),
        );
      }
    }
  }

  // Split estimate grading (spec §6 frequency score). The reveal row marks
  // the chart's best action next to the player's estimate, and stays silent
  // on a genuine tie so no single best is implied (brief §4).
  if (answer.split != null) {
    final int? best = uniqueDominant(row.p);
    facts.add(
      Fact(
        FactKind.split,
        'Your estimate: ${mixSplitText(spot, answer.split!, pack.stackMbb)}.'
            '${best == null ? '' : ' Best: ${choiceLabel(spot, best, pack.stackMbb)}.'}',
        'attempt.split',
      ),
    );
    if (grade.score != null) {
      facts.add(
        Fact(
          FactKind.split,
          'Frequency score ${grade.score!.toStringAsFixed(0)} / 100.',
          'calc splitScore(p, q)',
        ),
      );
    }
    templateId = 'split';
  }

  // Nearest-hand contrast (spec §6A.B); hidden when none exists. An
  // injected resolver is authoritative, even when it finds nothing.
  final String? nearName = nearest != null
      ? nearest(prompt.hand)
      : _engineNearest(spot, prompt.hand);
  if (nearName != null && nearName != prompt.hand) {
    final Strategy? nearRow = spot.hands[nearName];
    if (nearRow != null && nearRow.reachable) {
      facts.add(
        Fact(
          FactKind.comparison,
          'Nearest contrast: $nearName — '
              '${mixSplitText(spot, nearRow.p, pack.stackMbb)}.',
          'calc neighbour(spot, ${prompt.hand})',
        ),
      );
      if (next == NextExercise.none) next = NextExercise.compare;
    }
  }

  // Attempt meta notes (spec §6A.A.2, §5: assistance and confidence).
  if (answer.assisted) {
    facts.add(
      const Fact(
        FactKind.note,
        'Assisted attempt — excluded from tests.',
        'attempt.assisted',
      ),
    );
  }
  if (answer.sure == true && grade.error == true) {
    facts.add(
      const Fact(
        FactKind.note,
        'Confident error flagged for review.',
        'attempt.sure',
      ),
    );
  }
  if (answer.sure == false &&
      grade.error == false &&
      grade.supported != null &&
      !answer.assisted) {
    facts.add(
      const Fact(
        FactKind.note,
        'Uncertain correct answer flagged for a later check.',
        'attempt.sure',
      ),
    );
  }

  // Brief §4 verdict copy: one plain outcome word ('Correct', 'Mix', 'Wrong',
  // 'Unknown', or a split score) beside the verdict icon, one supporting
  // sentence, and the retired-chip tag. Near ties read positive. In RNG mode
  // the tag carries the execution verdict, so a ticket miss stays separate
  // from chart validity.
  String? headline;
  String? detail;
  String? tag;
  if (chosenIndex != null) {
    final int positives = row.p
        .where((double x) => x >= kFrequencyEpsilon)
        .length;
    if (grade.supported == true) {
      headline = positives >= 2 ? 'Mix' : 'Correct';
    } else if (grade.supported == false) {
      headline = nearTie ? 'Correct' : 'Wrong';
      tag = nearTie ? 'Also acceptable (within 0.01 BB)' : 'Not in chart';
      if (!nearTie && domIndex != null) {
        detail =
            'The chart plays ${choiceLabel(spot, domIndex, pack.stackMbb)}.';
      }
    } else {
      headline = 'Unknown';
      tag = 'No data for this hand';
      detail = 'The chart has no answer for this hand.';
    }
  }
  if (answer.split != null && grade.score != null) {
    headline = 'Score ${grade.score!.toStringAsFixed(0)} / 100';
  }
  if (prompt.mode == Mode.rng &&
      ticketMapped &&
      grade.error != null &&
      !grade.contradiction) {
    tag = grade.error == true ? 'Ticket miss' : 'Correct ticket';
    if (grade.error == true) {
      detail = facts.firstWhere((fact) => fact.kind == FactKind.ticket).text;
    }
  }

  return StudyFeedback(
    templateId: templateId,
    facts: facts,
    warnings: warnings,
    next: next,
    detail: detail,
    mix: mix,
    headline: headline,
    tag: tag,
  );
}

/// Engine neighbour with the demo-model convention: no eligible class is a
/// hidden comparison, not an error (spec §6A.B).
String? _engineNearest(Spot spot, String hand) {
  try {
    return neighbour(spot, hand);
  } on StateError {
    return null;
  }
}

/// Spec §6A.C reconstruction pattern, for the selected action only: the
/// positive and negative parts of (user − reference) × combos are reported
/// even when their net difference is zero. Rendered by the reconstruct
/// widget; typed here so every §6A.C template exists in one place.
Fact reconstructionFact({
  required double extra,
  required double missing,
  required String largestFamily,
  required String evidence,
}) => Fact(
  FactKind.reconstruction,
  'You included ${_num(extra)} extra combos and missed '
  '${_num(missing)}. Your largest gap was $largestFamily.',
  evidence,
);

/// Spec §6A.C depth contrast pattern: the same hand across two matched
/// stack depths, with a signed percentage-point change.
Fact depthContrastFact({
  required String action,
  required int depthLow,
  required double low,
  required int depthHigh,
  required double high,
  required String evidence,
}) {
  final double delta = (high - low) * 100;
  final String sign = delta >= 0 ? '+' : '-';
  return Fact(
    FactKind.depthContrast,
    'At $depthLow BB the $action frequency is ${percentage(low)}. '
    'At $depthHigh BB it is ${percentage(high)}. The change is '
    '$sign${delta.abs().toStringAsFixed(0)} percentage points.',
    evidence,
  );
}
