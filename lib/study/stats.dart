/// Milestone 3/4 (spec §5, §6, §6A): pure-Dart statistics for finished study
/// sessions. No Flutter imports: every number shown by the review and history
/// UI is computed here and unit tested.
///
/// Contracts honoured (spec §6):
/// - Supported choices are reported against graded choices; skipped, timed
///   out and unknown answers get separate counts and are never errors.
/// - Missing EV is null, never zero: the EV mean is shown beside its coverage
///   fraction and stays null when no attempt has an EV.
/// - Flagged contradictions are excluded from adaptive scoring.
/// - Directional tendency labels are withheld below 30 observations (spec
///   6A.D); sample counts are always displayed.
/// - Demo results never enter personal statistics (spec §1).
library;

import '../packs/classes.dart';
import '../packs/labels.dart';
import '../packs/pack.dart';
import 'engine.dart';
import 'types.dart';

/// Spec 6A.D: directional labels are withheld below this sample size.
const int kTendencyMinSamples = 30;

/// Spec §5: weak groups are ranked only with at least this many graded
/// attempts, otherwise exploration is favoured.
const int kWeaknessMinSamples = 10;

/// Spec §6 review trigger: reconstruction/frequency scores below this are
/// review-worthy even without an unsupported choice.
const double kReviewScoreCut = 90;

/// Display labels for every exercise mode (spec §5).
String modeName(Mode mode) => switch (mode) {
  Mode.learn => 'Learn',
  Mode.drill => 'Drill',
  Mode.test => 'Test',
  Mode.boundary => 'Boundary',
  Mode.frequency => 'Frequency',
  Mode.rng => 'RNG execution',
  Mode.diagnostic => 'Diagnostic',
  Mode.daily => 'Daily 25',
  Mode.repair => 'Repair',
  Mode.contrast => 'Contrast',
  Mode.checkpoint => 'Checkpoint',
};

/// One prompt/attempt pair with its reference grading (engine.dart).
class AttemptOutcome {
  const AttemptOutcome({
    required this.index,
    required this.prompt,
    required this.answer,
    required this.grade,
  });

  final int index;
  final Prompt prompt;
  final Attempt answer;
  final Grade grade;

  bool get answered => answer.status == 'answered';
  bool get timedOut => answer.status == 'timeout';
  bool get assisted => answer.assisted;

  /// Never count absent evidence or a flagged contradiction as a success.
  bool get graded => answered && grade.error != null && !contradiction;

  /// A discrete action choice (spec §6 support grading), kept separate from
  /// split estimates and RNG ticket execution.
  bool get choice => graded && answer.choice != null;

  /// A valid submitted split estimate with a reference score (spec §6).
  bool get splitEstimate => graded && grade.score != null;

  /// Skips keep their own bucket, never merged with unknown references or
  /// timeouts.
  bool get skipped =>
      answer.status == 'skipped' || (answered && grade.label == 'skipped');

  /// Spec §6: missing reference rows or unreachable hands are unknown, never
  /// a fold and never an error. Split submissions are never unknown.
  bool get unknown => answered && grade.label == 'unknown';
  bool get supported => choice && grade.supported == true;
  bool get contradiction => answered && grade.contradiction;

  /// Spec §6 review triggers, as encoded by the engine: unsupported choice
  /// outside tolerance or without EV, wrong RNG ticket, or a split score
  /// below the review cut. Contradictions are excluded pending review.
  bool get mistake => graded && !contradiction && grade.error == true;

  bool get confidentMistake => mistake && answer.sure == true;
  bool get unsureCorrect =>
      graded &&
      !assisted &&
      !mistake &&
      !unknown &&
      !contradiction &&
      answer.sure == false;

  /// RNG ticket execution is graded separately from strategy knowledge
  /// (spec §6): a wrong ticket is an execution error, never a strategy error.
  bool get rngTicket =>
      graded && prompt.mode == Mode.rng && answer.choice != null;
  bool get rngCorrect => rngTicket && grade.label != 'rng';

  bool get hasEv => choice && grade.loss != null;
  bool get hasNote => answer.note.trim().isNotEmpty;
  bool get bookmarked => answer.bookmarked;

  /// Spec §6: EV loss only when the reference provides comparable EVs;
  /// never zero by default.
  double? get loss => hasEv ? grade.loss : null;
}

/// Grades every prompt/attempt pair of a finished run against [pack].
List<AttemptOutcome> outcomesFor(Run run, Pack pack) {
  final n = run.prompts.length < run.answers.length
      ? run.prompts.length
      : run.answers.length;
  return [
    for (var i = 0; i < n; i++)
      AttemptOutcome(
        index: i,
        prompt: run.prompts[i],
        answer: run.answers[i],
        grade: grade(
          pack,
          run.prompts[i],
          choice: run.answers[i].choice,
          split: run.answers[i].split,
        ),
      ),
  ];
}

/// Replay the same rule used by live feedback when resuming or reviewing:
/// only a graded mistake breaks the streak. Skips and timeouts don't count.
({int best, int current}) sessionStreaks(Run run, Pack pack) {
  var best = 0, current = 0;
  for (final AttemptOutcome outcome in outcomesFor(run, pack)) {
    if (!outcome.graded) continue;
    if (!outcome.mistake) {
      current += 1;
      if (current > best) best = current;
    } else {
      current = 0;
    }
  }
  return (best: best, current: current);
}

int bestStreakFor(Run run, Pack pack) => sessionStreaks(run, pack).best;

/// Aggregate session statistics (spec §5, §6). Supported choices are
/// reported over graded discrete choices, separately from split scores and
/// RNG ticket accuracy; skips, timeouts and unknown references each keep
/// their own count.
class RunStats {
  const RunStats({
    required this.total,
    required this.graded,
    required this.choices,
    required this.supported,
    required this.mistakes,
    required this.contradictions,
    required this.skipped,
    required this.timedOut,
    required this.unknown,
    required this.assisted,
    required this.evKnown,
    required this.confidentMistakes,
    required this.unsureCorrect,
    required this.splitCount,
    required this.meanScore,
    required this.rngCount,
    required this.rngCorrect,
    required this.meanLoss,
  });

  final int total;
  final int graded;

  /// Graded discrete action choices; the denominator for supported counts.
  final int choices;
  final int supported;
  final int mistakes;
  final int contradictions;
  final int skipped;
  final int timedOut;
  final int unknown;
  final int assisted;
  final int evKnown;
  final int confidentMistakes;
  final int unsureCorrect;

  /// Valid split estimates with a reference score (spec §6 frequency score).
  final int splitCount;
  final double? meanScore;

  /// RNG ticket execution, graded separately from strategy knowledge.
  final int rngCount;
  final int rngCorrect;

  /// Mean EV loss in BB over choices that actually have EVs; null when none
  /// do (spec §6: missing EV is null, never zero).
  final double? meanLoss;

  /// Spec §6: coverage shown beside the mean loss, over graded choices.
  double get evCoverage => choices == 0 ? 0 : evKnown / choices;
  double get errorRate => graded == 0 ? 0 : mistakes / graded;
}

RunStats statsFor(Run run, Pack pack) {
  final outcomes = outcomesFor(run, pack);
  var graded = 0, choices = 0, supported = 0, mistakes = 0;
  var contradictions = 0, skipped = 0, timedOut = 0, unknown = 0;
  var assisted = 0, evKnown = 0, confident = 0, unsureCorrect = 0;
  var splitCount = 0, scoreSum = 0.0, rngCount = 0, rngCorrect = 0;
  var lossSum = 0.0;
  for (final o in outcomes) {
    if (o.answered) {
      if (o.graded) graded++;
      if (o.assisted) assisted++;
      if (o.choice) {
        choices++;
        if (o.supported) supported++;
      }
      if (o.unknown) unknown++;
      if (o.contradiction) contradictions++;
      if (o.mistake) {
        mistakes++;
        if (o.answer.sure == true) confident++;
      }
      if (o.unsureCorrect) unsureCorrect++;
      if (o.hasEv) {
        evKnown++;
        lossSum += o.loss!;
      }
      if (o.splitEstimate) {
        splitCount++;
        scoreSum += o.grade.score!;
      }
      if (o.rngTicket) {
        rngCount++;
        if (o.rngCorrect) rngCorrect++;
      }
    }
    if (o.skipped) skipped++;
    if (o.timedOut) timedOut++;
  }
  return RunStats(
    total: outcomes.length,
    graded: graded,
    choices: choices,
    supported: supported,
    mistakes: mistakes,
    contradictions: contradictions,
    skipped: skipped,
    timedOut: timedOut,
    unknown: unknown,
    assisted: assisted,
    evKnown: evKnown,
    confidentMistakes: confident,
    unsureCorrect: unsureCorrect,
    splitCount: splitCount,
    meanScore: splitCount == 0 ? null : scoreSum / splitCount,
    rngCount: rngCount,
    rngCorrect: rngCorrect,
    meanLoss: evKnown == 0 ? null : lossSum / evKnown,
  );
}

/// Spec §1: demo scores never enter personal statistics.
List<Run> personalRuns(List<Run> runs, Pack pack) =>
    pack.demo ? const <Run>[] : runs;

enum BreakdownDimension { scenario, position, family }

/// One numerator/denominator group of the summary (spec 6A.A.3).
class GroupStat {
  const GroupStat({
    required this.label,
    required this.graded,
    required this.mistakes,
  });

  final String label;
  final int graded;
  final int mistakes;

  double get rate => graded == 0 ? 0 : mistakes / graded;

  /// Spec §5: weak-group ranking needs at least 10 graded attempts.
  bool get ranked => graded >= kWeaknessMinSamples;
}

String _positionOf(Pack pack, String nodeId) {
  for (final node in pack.nodes) {
    if (node.id == nodeId) return node.actor;
  }
  return '?';
}

String _scenarioOf(Pack pack, String nodeId) {
  for (final node in pack.nodes) {
    if (node.id == nodeId) return node.state.scenario;
  }
  return nodeId;
}

/// Summary by scenario, hero position or hand family with numerators and
/// denominators (spec 6A.A.3). Sorted by error rate, then label.
List<GroupStat> breakdown(Run run, Pack pack, BreakdownDimension dim) {
  final outcomes = outcomesFor(run, pack).where((o) => o.graded).toList();
  final graded = <String, int>{};
  final mistakes = <String, int>{};
  String labelFor(AttemptOutcome o) => switch (dim) {
    BreakdownDimension.scenario => _scenarioOf(pack, o.prompt.node),
    BreakdownDimension.position => _positionOf(pack, o.prompt.node),
    BreakdownDimension.family => handFamily(o.prompt.hand),
  };
  for (final o in outcomes) {
    final key = labelFor(o);
    graded[key] = (graded[key] ?? 0) + 1;
    if (o.mistake) mistakes[key] = (mistakes[key] ?? 0) + 1;
  }
  final result =
      [
        for (final key in graded.entries)
          GroupStat(
            label: key.key,
            graded: key.value,
            mistakes: mistakes[key.key] ?? 0,
          ),
      ]..sort((a, b) {
        final c = b.rate.compareTo(a.rate);
        return c != 0 ? c : a.label.compareTo(b.label);
      });
  return result;
}

/// Modes that never contribute to decision tendencies (spec 6A.D): RNG
/// execution, frequency estimation and repair rounds.
const Set<Mode> _nontendencyModes = <Mode>{
  Mode.frequency,
  Mode.rng,
  Mode.repair,
};

class Tendency {
  const Tendency({
    required this.node,
    required this.hand,
    required this.samples,
    required this.mistakes,
    required this.observedShares,
    required this.expectedShares,
    required this.evidence,
  });

  final String node;
  final String hand;
  final int samples;
  final int mistakes;

  /// Observed action shares (by action id) over the discrete choices made.
  final Map<String, double> observedShares;

  /// Expected action shares from the reference strategy for this hand.
  final Map<String, double> expectedShares;
  final List<({Run run, AttemptOutcome outcome})> evidence;

  double get errorRate => samples == 0 ? 0 : mistakes / samples;
  bool get labeled => samples >= kTendencyMinSamples;

  String? _top(Map<String, double> shares) {
    if (shares.isEmpty) return null;
    var best = '';
    var bestValue = -1.0;
    for (final entry in shares.entries) {
      if (entry.value > bestValue) {
        bestValue = entry.value;
        best = entry.key;
      }
    }
    return best;
  }

  /// Directional labels only with enough equivalent samples (spec 6A.D).
  String? get dominantAction => labeled ? _top(observedShares) : null;
  String? get expectedAction => labeled ? _top(expectedShares) : null;

  double? shareOf(Map<String, double> shares, String? action) =>
      action == null ? null : shares[action];
}

/// Reference action shares for one hand at one node, keyed by action id;
/// empty when the reference is missing or unreachable.
Map<String, double> referenceShares(Pack pack, String nodeId, String hand) {
  for (final node in pack.nodes) {
    if (node.id != nodeId) continue;
    final strategy = node.hands[hand];
    if (strategy == null || !strategy.reachable || strategy.p.isEmpty) {
      return const <String, double>{};
    }
    return <String, double>{
      for (var i = 0; i < node.actions.length && i < strategy.p.length; i++)
        _actionKey(node, i): strategy.p[i],
    };
  }
  return const <String, double>{};
}

/// Collects equivalent first-attempt samples per (node, hand) across runs
/// and compares observed shares against expected reference shares.
/// Spec 6A.D: repeated action tendencies are assessed across comparable
/// prompts (same node and hand), never from one mixed decision. Samples are
/// equivalent decision first attempts only: assisted, RNG, frequency and
/// repair attempts are excluded, and repeats of the same prompt on the same
/// local day collapse to the first attempt. Directional labels are withheld
/// below [kTendencyMinSamples] observations; sample counts always show.
List<Tendency> tendencies(List<Run> runs, Pack pack) {
  final seenDay = <String>{};
  final perKey = <String, List<AttemptOutcome>>{};
  final source = <AttemptOutcome, Run>{};
  final ordered =
      runs.where((r) => r.finished && r.profile == pack.key).toList()
        ..sort((a, b) => a.id.compareTo(b.id));
  for (final run in ordered) {
    for (final o in outcomesFor(run, pack)) {
      if (!o.graded || o.assisted || o.contradiction) continue;
      // RNG, frequency and repair attempts never feed decision tendencies,
      // whether marked on the prompt or the session.
      if (_nontendencyModes.contains(run.mode) ||
          _nontendencyModes.contains(o.prompt.mode)) {
        continue;
      }
      // Only discrete decision samples; split estimates are not decisions.
      if (!o.choice) continue;
      final date = o.answer.date.isEmpty ? dayOf(run.started) : o.answer.date;
      // At most one sample per prompt per local day (spec 6A.D).
      if (!seenDay.add('${o.prompt.node}|${o.prompt.hand}|$date')) continue;
      source[o] = run;
      perKey.putIfAbsent('${o.prompt.node}|${o.prompt.hand}', () => []).add(o);
    }
  }
  final result = <Tendency>[];
  for (final entry in perKey.entries) {
    final samples = entry.value;
    final node = samples.first.prompt.node;
    final hand = samples.first.prompt.hand;
    final counts = <String, int>{};
    var choicesMade = 0;
    for (final o in samples) {
      if (!o.choice) continue;
      choicesMade++;
      final id = referenceActionAt(pack, node, o.answer.choice!);
      counts[id] = (counts[id] ?? 0) + 1;
    }
    result.add(
      Tendency(
        node: node,
        hand: hand,
        samples: samples.length,
        mistakes: samples.where((o) => o.mistake).length,
        observedShares: <String, double>{
          for (final e in counts.entries) e.key: e.value / choicesMade,
        },
        expectedShares: referenceShares(pack, node, hand),
        evidence: [for (final o in samples) (run: source[o]!, outcome: o)],
      ),
    );
  }
  result.sort((a, b) {
    final c = b.errorRate.compareTo(a.errorRate);
    return c != 0 ? c : b.samples.compareTo(a.samples);
  });
  return result;
}

/// Action id at a choice index of a node; '?' when out of range.
String referenceActionAt(Pack pack, String nodeId, int choice) {
  for (final node in pack.nodes) {
    if (node.id == nodeId && choice >= 0 && choice < node.actions.length) {
      return _actionKey(node, choice);
    }
  }
  return '?';
}

// Do not collapse two raise sizes under the same action id.
String _actionKey(Spot spot, int index) {
  final action = spot.actions[index];
  return spot.actions.where((a) => a.$1 == action.$1).length == 1
      ? action.$1
      : actionLabel(action);
}

Mode exerciseOf(Prompt prompt) => switch (prompt.mode) {
  Mode.frequency || Mode.rng => prompt.mode,
  _ => Mode.drill,
};

/// Spec §6A.E: recurring mistakes across runs, keyed by node and hand. Each
/// insight opens its underlying attempts (the UI passes indices back).
class Recurrence {
  const Recurrence({
    required this.node,
    required this.hand,
    required this.runIds,
    required this.exercise,
  });

  final String node;
  final String hand;
  final Mode exercise;

  /// Run ids where this hand was a mistake, in order.
  final List<int> runIds;

  bool get recurring => runIds.length >= 2;
}

List<Recurrence> recurrences(List<Run> runs, Pack pack) {
  final byKey = <(String, String, Mode), Set<int>>{};
  for (final run in runs) {
    if (!run.finished || run.profile != pack.key || run.mode == Mode.repair) {
      continue;
    }
    for (final o in outcomesFor(run, pack)) {
      if (!o.mistake || o.assisted) continue;
      final key = (o.prompt.node, o.prompt.hand, exerciseOf(o.prompt));
      byKey.putIfAbsent(key, () => <int>{}).add(run.id);
    }
  }
  final result =
      [
        for (final entry in byKey.entries)
          Recurrence(
            node: entry.key.$1,
            hand: entry.key.$2,
            exercise: entry.key.$3,
            runIds: entry.value.toList(),
          ),
      ]..sort((a, b) {
        final c = b.runIds.length.compareTo(a.runIds.length);
        return c != 0 ? c : a.hand.compareTo(b.hand);
      });
  return result;
}

/// Review filters (spec §5: filter mistakes, notes and bookmarks).
class ReviewFilter {
  const ReviewFilter({
    this.mistakes = true,
    this.notes = false,
    this.bookmarks = false,
    this.timeouts = false,
  });

  final bool mistakes;
  final bool notes;
  final bool bookmarks;
  final bool timeouts;

  bool matches(AttemptOutcome o) =>
      (!mistakes && !notes && !bookmarks && !timeouts) ||
      (mistakes && o.mistake) ||
      (notes && o.hasNote) ||
      (bookmarks && o.bookmarked) ||
      (timeouts && (o.skipped || o.timedOut));
}

/// Outcomes of a run matching the active review filter.
List<AttemptOutcome> reviewOutcomes(Run run, Pack pack, ReviewFilter filter) =>
    outcomesFor(run, pack).where(filter.matches).toList();

/// Spec §5 Review: retry without revealing the prior answer — returns the
/// prompts themselves, never the stored attempts.
List<Prompt> retryPrompts(Run run, Pack pack, ReviewFilter filter) => [
  for (final o in reviewOutcomes(run, pack, filter)) o.prompt,
];
