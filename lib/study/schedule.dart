/// Milestone 4 (spec §5, §6A.D/E/F): the pure-Dart scheduler. Replays
/// persistent, versioned attempt and drawing records into per-card spaced
/// repetition state, ranks weak groups and deals the Daily 25. No Flutter
/// imports, no Drift, no UI: everything is computed from raw records and
/// unit tested.
///
/// Replay contract:
/// - Only finished runs pinned to this pack (`run.profile == pack.key`, the
///   store convention) replay, and only prompts whose nodes exist in this
///   pack count. Demo and synthetic packs never produce adaptive state
///   (spec §6F: no fake weakness, retention figure or performance trend).
///   The catalog only offers verified packs in the app; tests use
///   non-demo synthetic packs with status 'unverified' and
///   source.name 'fixture'.
/// - Card keys are profile-scoped: '$pack.key|$node|$hand|$exercise', with
///   exercise one of 'decision', 'frequency', 'rng' or 'range' (range cards
///   carry an empty hand and come from drawing records only). Histories are
///   never merged across pack revisions.
/// - Grading reuses engine.grade: an unassisted, non-contradicted review
///   trigger (grade.error true) schedules tomorrow; an unassisted,
///   non-contradicted graded non-error is a success. Assisted attempts,
///   flagged contradictions, unknown references, skips and timeouts are
///   neutral.
/// - Spaced repetition (spec §5, §6A.D, §6F): a qualifying error resets to a
///   one-day review; successful unassisted attempts on or after the due date
///   advance through 1, 3, 7, 14 then repeat 30 days; a first success on a
///   new scheduled card starts at one day; multiple attempts on one local
///   date cannot advance twice; same-day retries never clear a scheduled
///   review and premature retries never move the due date. Days are local
///   calendar strings and day arithmetic is calendar-based, so DST
///   transitions cannot shift a day.
/// - Retention (spec §6A.D): "Corrected today" counts same-day
///   error→success repairs once per card per day; "remembered later" counts
///   the first unassisted success strictly after the last error once per
///   error cycle. A previously missed item is retained after two successful
///   scheduled checks on distinct later dates with the latest at least seven
///   days after the last error; a new error resets streak and retained.
/// - Weak groups (spec §5, §6A.D): grouped by scenario, hero position and
///   exercise within the profile; at most one attempt per prompt per day;
///   last 50 eligible attempts per group; groups with at least 10 attempts
///   rank by (errors + 1)/(attempts + 2), ties by confident error count then
///   oldest practice. RNG mistakes are never pooled with range or decision
///   evidence.
/// - Daily 25 (spec §5, §6A.D): up to 10 due reviews (single-hand cards
///   only — due range reconstructions are offered separately from the 25
///   short questions), up to 10 weak or boundary hands, five reserved
///   exploration slots and general fill. Buckets deduplicate; selection is
///   fully deterministic for a given seed and records why each prompt was
///   selected.
library;

import 'dart:math' show Random, min;

import '../packs/classes.dart';
import '../packs/pack.dart';
import 'engine.dart';
import 'types.dart';

/// Spec §5 Daily: default 25 prompts — 10 due reviews, 10 weak or boundary
/// hands and 5 general, with shortages filled from eligible general prompts.
const int kDailySize = 25;
const int kDueShare = 10;
const int kWeakBoundaryShare = 10;
const int kGeneralShare = 5;

/// Spec §5: weak groups rank only with at least this many graded attempts,
/// otherwise exploration is favoured.
const int kWeaknessMinSamples = 10;

/// Spec §6A.D weakness queue: the last 50 eligible first attempts per group.
const int kWeakWindow = 50;

/// Spec §6A.D retention: the second of two successful scheduled checks must
/// fall at least this many days after the last error.
const int kRetainGapDays = 7;

/// The spaced-repetition interval ladder in days (spec §5), repeating at 30.
const List<int> kIntervalDays = <int>[1, 3, 7, 14, 30];

/// Card exercise keys (spec §6A.D: separate keys for decision, split
/// estimate, RNG execution and reconstruction; maths is not a card).
const String kDecision = 'decision';
const String kFrequency = 'frequency';
const String kRng = 'rng';
const String kRange = 'range';

/// One replayed evidence item for a weak group.
class _Rec {
  const _Rec({
    required this.node,
    required this.hand,
    required this.date,
    required this.mistake,
    required this.confident,
  });

  final String node, hand, date;
  final bool mistake, confident;
}

/// One replayed event for a single card: a local calendar date plus the
/// graded outcome. [advance] turns these into [CardState] transitions, so
/// the same transition powers replay and the maths tests.
class CardEvent {
  const CardEvent({
    required this.date,
    required this.error,
    this.confident = false,
    required this.success,
  });

  final String date;

  /// A qualifying error: unassisted, non-contradicted review trigger.
  final bool error;

  /// The error was a confident mistake (spec §6A.D due-queue ordering).
  final bool confident;

  /// An unassisted graded success (not a mistake, contradiction or unknown).
  final bool success;
}

/// One scheduled card (spec §5: profile version, node, hand and exercise).
class CardState {
  const CardState({
    required this.id,
    required this.node,
    required this.hand,
    required this.exercise,
    required this.due,
    required this.retained,
    required this.confident,
    required this.streak,
    required this.interval,
    required this.lastError,
    required this.successesSinceError,
    required this.remembered,
  });

  /// Stable card key: '$pack.key|$node|$hand|$exercise'.
  final String id;
  final String node, hand, exercise;

  /// Local calendar day the next review is due; '' when never scheduled.
  final String due;
  final bool retained, confident;
  final int streak, interval;

  /// Replay state (spec §6A.D), kept on the card so [advance] stays a single
  /// generic transition: the last qualifying error date ('' when none), the
  /// successful scheduled checks since it, and whether remembered-later was
  /// already counted for this error cycle.
  final String lastError;
  final int successesSinceError;
  final bool remembered;
}

/// A never-seen card: not due, no streak, no interval.
CardState newCard({
  required String id,
  required String node,
  required String hand,
  required String exercise,
}) => CardState(
  id: id,
  node: node,
  hand: hand,
  exercise: exercise,
  due: '',
  retained: false,
  confident: false,
  streak: 0,
  interval: 0,
  lastError: '',
  successesSinceError: 0,
  remembered: false,
);

/// The generic single-card transition (spec §5, §6A.D, §6F): error → one-day
/// review; first success on a new card → one day; successful unassisted
/// attempts on or after the due date advance 1 → 3 → 7 → 14 → 30 → 30;
/// same-day retries and premature retries leave the due date unchanged;
/// retention needs two scheduled successes on distinct later dates with the
/// latest at least [kRetainGapDays] after the last error.
CardState advance(CardState card, CardEvent event) {
  if (!event.error && !event.success) return card;
  if (event.error) {
    // On error reset to a one-day review; a new error resets the streak.
    return CardState(
      id: card.id,
      node: card.node,
      hand: card.hand,
      exercise: card.exercise,
      due: _addDays(event.date, 1),
      retained: false,
      confident: event.confident,
      streak: 0,
      interval: 1,
      lastError: event.date,
      successesSinceError: 0,
      remembered: false,
    );
  }
  if (card.interval == 0) {
    // A first success on a new scheduled card starts at one day.
    return CardState(
      id: card.id,
      node: card.node,
      hand: card.hand,
      exercise: card.exercise,
      due: _addDays(event.date, 1),
      retained: false,
      confident: card.confident,
      streak: 1,
      interval: 1,
      lastError: card.lastError,
      successesSinceError: card.successesSinceError,
      remembered: card.remembered,
    );
  }
  if (card.lastError.isNotEmpty && event.date.compareTo(card.lastError) <= 0) {
    // A same-day fast retry is a correction: an immediate correction never
    // clears a scheduled review, so the due date stays.
    return card;
  }
  if (event.date.compareTo(card.due) < 0) return card;
  // A successful unassisted attempt on or after the due date advances one
  // interval; multiple attempts on one local date cannot advance twice
  // because the new due date is now in the future.
  final interval = _nextInterval(card.interval);
  final retained =
      card.lastError.isNotEmpty &&
      card.successesSinceError + 1 >= 2 &&
      _daysBetween(card.lastError, event.date) >= kRetainGapDays;
  return CardState(
    id: card.id,
    node: card.node,
    hand: card.hand,
    exercise: card.exercise,
    due: _addDays(event.date, interval),
    retained: retained,
    confident: card.confident,
    streak: card.streak + 1,
    interval: interval,
    lastError: card.lastError,
    successesSinceError: card.lastError.isEmpty
        ? 0
        : card.successesSinceError + 1,
    remembered: true,
  );
}

/// One weak group (spec §5, §6A.D): raw counts are always shown; ranking
/// needs [kWeaknessMinSamples] attempts and uses (errors + 1)/(attempts + 2).
class WeakGroup {
  const WeakGroup({
    required this.scenario,
    required this.actor,
    required this.exercise,
    required this.errors,
    required this.attempts,
    required this.confidentErrors,
  });

  final String scenario, actor, exercise;
  final int errors, attempts, confidentErrors;

  double get rate => (errors + 1) / (attempts + 2);

  String get key => '$scenario|$actor|$exercise';
}

/// The computed study plan for one pack as of [today] ('yyyy-MM-dd').
class Schedule {
  const Schedule._({
    required this.due,
    required this.cards,
    required this.weak,
    required this.correctedToday,
    required this.rememberedLater,
    required this.retained,
    required this.activeDays,
    required this.pack,
    required this.weakHands,
  });

  /// Overdue cards (due today or earlier), oldest due first, then confident
  /// mistakes, then stable ID. Never loses unserved due items.
  final List<CardState> due;

  /// Every card touched by the replay, sorted by stable ID.
  final List<CardState> cards;

  /// Ranked weak groups (at least [kWeaknessMinSamples] attempts).
  final List<WeakGroup> weak;

  /// Spec §6A.D: same-day error→success repairs today, once per card.
  final int correctedToday;

  /// Spec §6A.D: first unassisted successes on a later day, once per error
  /// cycle. Shown separately from [correctedToday].
  final int rememberedLater;

  /// Cards currently holding retained status.
  final int retained;

  /// Distinct local days with replayed activity on or before [today].
  final int activeDays;

  final Pack pack;

  /// Ranked weak group key → that group's window error hands (node, hand),
  /// most recent first. Feeds the daily weak bucket.
  final Map<String, List<(String, String)>> weakHands;

  /// The Daily 25 (spec §5): due reviews first (single-hand cards only),
  /// then weak/boundary hands, then five reserved exploration slots, then
  /// general fill. Fully deterministic for [seed]; every prompt carries the
  /// reason it was selected ('due', 'weak', 'boundary', 'general', 'fill').
  List<Prompt> daily(int seed) {
    final rng = Random(seed);
    final out = <Prompt>[];
    final used = <String>{};

    // Due reviews: queue order, single hands only; due range reconstructions
    // are offered separately from the 25 short questions.
    for (final card in due) {
      if (out.length >= kDueShare) break;
      if (card.hand.isEmpty) continue;
      if (!used.add('${card.node}/${card.hand}')) continue;
      out.add(_deal(card.node, card.hand, _modeOf(card.exercise), 'due', rng));
    }

    // Weak/boundary bucket: ranked weak group error hands first, then
    // boundary hands from the reference boundary subset.
    final bucket = <Prompt>[];
    for (final group in weak) {
      if (bucket.length >= kWeakBoundaryShare) break;
      for (final (node, hand)
          in weakHands[group.key] ?? const <(String, String)>[]) {
        if (bucket.length >= kWeakBoundaryShare) break;
        if (!used.add('$node/$hand')) continue;
        bucket.add(_deal(node, hand, _modeOf(group.exercise), 'weak', rng));
      }
    }
    for (final (node, hand) in _boundaryCandidates(rng)) {
      if (bucket.length >= kWeakBoundaryShare) break;
      if (!used.add('$node/$hand')) continue;
      bucket.add(_deal(node, hand, Mode.drill, 'boundary', rng));
    }
    out.addAll(bucket);

    // Five reserved exploration slots even when the due queue is large
    // (spec §6A.D general queue).
    for (final p in _general(kGeneralShare, used, seed)) {
      used.add(p.key);
      out.add(_relabel(p, 'general'));
    }

    // Fill shortages from eligible general prompts.
    while (out.length < kDailySize) {
      final fill = _general(kDailySize - out.length, used, seed);
      if (fill.isEmpty) break;
      for (final p in fill) {
        used.add(p.key);
        out.add(_relabel(p, 'fill'));
      }
    }
    // Keep scheduled items in priority order. Interleave the remaining
    // prompts, preferring to change both position and scenario when possible.
    final spots = {for (final spot in pack.nodes) spot.id: spot};
    for (var i = 1; i < out.length; i++) {
      if (out[i].reason == 'due') continue;
      final previous = spots[out[i - 1].node]!;
      int similarity(Prompt p) {
        final next = spots[p.node]!;
        return (next.actor == previous.actor ? 1 : 0) +
            (next.state.scenario == previous.state.scenario ? 1 : 0);
      }

      var best = i;
      for (var j = i + 1; j < out.length && similarity(out[best]) > 0; j++) {
        if (similarity(out[j]) < similarity(out[best])) best = j;
      }
      if (best != i) out.insert(i, out.removeAt(best));
    }
    return out;
  }

  List<Prompt> _general(int count, Set<String> used, int seed) => selectPrompts(
    pack,
    seed: seed,
    mode: Mode.drill,
    count: count,
    exclude: used,
  );

  /// Boundary hands across the pack, deterministically shuffled for the seed
  /// so positions and scenarios interleave where possible.
  List<(String, String)> _boundaryCandidates(Random rng) {
    final out = <(String, String)>[];
    for (final spot in pack.nodes) {
      for (final hand in boundaries(spot)) {
        out.add((spot.id, hand));
      }
    }
    for (var i = out.length - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final tmp = out[i];
      out[i] = out[j];
      out[j] = tmp;
    }
    return out;
  }

  static Prompt _deal(
    String node,
    String hand,
    Mode mode,
    String reason,
    Random rng,
  ) {
    final options = holdings(hand);
    final deal = options[rng.nextInt(options.length)];
    return Prompt(
      node: node,
      hand: hand,
      first: deal.$1,
      second: deal.$2,
      ticket: mode == Mode.rng || mode == Mode.frequency ? rng.nextInt(100) : 0,
      mode: mode,
      reason: reason,
    );
  }

  static Prompt _relabel(Prompt p, String reason) => Prompt(
    node: p.node,
    hand: p.hand,
    first: p.first,
    second: p.second,
    ticket: p.ticket,
    mode: p.mode,
    reason: reason,
  );
}

Mode _modeOf(String exercise) => switch (exercise) {
  kFrequency => Mode.frequency,
  kRng => Mode.rng,
  _ => Mode.drill,
};

String _exerciseOf(Mode mode) => switch (mode) {
  Mode.frequency => kFrequency,
  Mode.rng => kRng,
  _ => kDecision,
};

String _cardKey(Pack pack, String node, String hand, String exercise) =>
    '${pack.key}|$node|$hand|$exercise';

bool _isSynthetic(Pack pack) {
  final name = pack.source['name'];
  return name is String && name.trim().toLowerCase() == 'synthetic';
}

void _checkDay(String day) {
  // Strict yyyy-MM-dd: out-of-range components that DateTime would silently
  // normalise (2026-13-45) must not pass as calendar days.
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) ||
      DateTime.tryParse(day) == null ||
      dayOf(DateTime.parse(day)) != day) {
    throw ArgumentError.value(day, 'day', 'expected a yyyy-MM-dd day');
  }
}

/// Calendar-day arithmetic on local 'yyyy-MM-dd' strings. Building the next
/// day through the DateTime constructor keeps DST transitions and month
/// lengths from shifting the calendar day.
String _addDays(String date, int days) {
  final d = DateTime.parse(date);
  return dayOf(DateTime(d.year, d.month, d.day + days));
}

int _daysBetween(String from, String to) {
  final a = DateTime.parse(from);
  final b = DateTime.parse(to);
  return DateTime.utc(
    b.year,
    b.month,
    b.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
}

int _nextInterval(int interval) {
  if (interval <= 0) return 1;
  if (interval >= 30) return 30;
  for (var i = 0; i < kIntervalDays.length - 1; i++) {
    if (kIntervalDays[i] == interval) return kIntervalDays[i + 1];
  }
  return 30;
}

/// Replays the finished, versioned history for [pack] as of [today] and
/// returns the schedule. [drawings] are range reconstruction events
/// (node, local date, grid score); a score below the review cut is a range
/// error and a score at or above it is a range success.
Schedule schedule(
  Pack pack,
  List<Run> runs,
  String today, {
  List<({String node, String date, double score})> drawings = const [],
}) {
  _checkDay(today);
  for (final d in drawings) {
    _checkDay(d.date);
  }
  // Demo and synthetic packs never produce adaptive state (spec §6F).
  if (pack.demo || _isSynthetic(pack)) {
    return Schedule._(
      due: const <CardState>[],
      cards: const <CardState>[],
      weak: const <WeakGroup>[],
      correctedToday: 0,
      rememberedLater: 0,
      retained: 0,
      activeDays: 0,
      pack: pack,
      weakHands: const <String, List<(String, String)>>{},
    );
  }

  final byId = <String, Spot>{for (final s in pack.nodes) s.id: s};
  final cards = <String, CardState>{};
  final groupRecs = <String, List<_Rec>>{};
  final dates = <String>{};
  final correctedTodayKeys = <String>{};
  var correctedToday = 0;
  var rememberedLater = 0;

  // Finished runs pinned to this pack only, replayed in start order.
  final finished =
      runs.where((r) => r.finished && r.profile == pack.key).toList()
        ..sort((a, b) {
          final c = a.started.compareTo(b.started);
          return c != 0 ? c : a.id.compareTo(b.id);
        });

  for (final run in finished) {
    final n = min(run.prompts.length, run.answers.length);
    for (var i = 0; i < n; i++) {
      final prompt = run.prompts[i];
      final answer = run.answers[i];
      final node = byId[prompt.node];
      // Only this pack's prompts count.
      if (node == null) continue;
      final date = answer.date.isEmpty ? dayOf(run.started) : answer.date;
      _checkDay(date);
      // Future records never affect the state as of today.
      if (date.compareTo(today) > 0) continue;
      dates.add(date);
      // Skips and timeouts are separate statuses, never automatic results.
      if (answer.status != 'answered') continue;
      final strategy = node.hands[prompt.hand];
      if (strategy == null || !strategy.reachable) continue;
      final choice = answer.choice;
      if (choice != null && (choice < 0 || choice >= node.actions.length)) {
        continue;
      }
      final split = answer.split;
      if (split != null && split.length != node.actions.length) continue;

      final g = grade(pack, prompt, choice: choice, split: split);
      final mistake = !answer.assisted && !g.contradiction && g.error == true;
      final success = !answer.assisted && !g.contradiction && g.error == false;
      if (!mistake && !success) continue;

      final exercise = _exerciseOf(prompt.mode);
      final key = _cardKey(pack, node.id, prompt.hand, exercise);
      final before =
          cards[key] ??
          newCard(
            id: key,
            node: node.id,
            hand: prompt.hand,
            exercise: exercise,
          );
      final repair = run.mode == Mode.repair;
      if (success &&
          before.lastError == date &&
          date == today &&
          correctedTodayKeys.add(key)) {
        correctedToday++;
      }
      // A focused retry never earns a scheduled success, even if the user
      // opens it a day later. A new qualifying error still resets the card.
      if (repair && success) continue;
      cards[key] = advance(
        before,
        CardEvent(
          date: date,
          error: mistake,
          confident: answer.sure == true,
          success: success,
        ),
      );
      if (success &&
          before.lastError.isNotEmpty &&
          !before.remembered &&
          date.compareTo(before.due) >= 0) {
        rememberedLater++;
      }
      // Weak-group evidence: eligible graded first attempts only.
      if (!repair) {
        groupRecs
            .putIfAbsent(
              '${node.state.scenario}|${node.actor}|$exercise',
              () => <_Rec>[],
            )
            .add(
              _Rec(
                node: node.id,
                hand: prompt.hand,
                date: date,
                mistake: mistake,
                confident: answer.sure == true,
              ),
            );
      }
    }
  }

  // Drawing events replay after runs: range cards are separate keys, so
  // their ordering against decision cards cannot interact.
  final sortedDrawings = drawings.indexed.toList()
    ..sort((a, b) {
      final byDay = a.$2.date.compareTo(b.$2.date);
      return byDay == 0 ? a.$1.compareTo(b.$1) : byDay;
    });
  for (final (_, d) in sortedDrawings) {
    final node = byId[d.node];
    if (node == null) continue;
    if (d.date.compareTo(today) > 0) continue;
    dates.add(d.date);
    final key = _cardKey(pack, d.node, '', kRange);
    final before =
        cards[key] ??
        newCard(id: key, node: d.node, hand: '', exercise: kRange);
    final error = d.score < kReviewScoreCut;
    cards[key] = advance(
      before,
      CardEvent(date: d.date, error: error, success: !error),
    );
    if (!error) {
      if (before.lastError == d.date && d.date == today) {
        if (correctedTodayKeys.add(key)) correctedToday++;
      } else if (before.lastError.isNotEmpty &&
          !before.remembered &&
          d.date.compareTo(before.due) >= 0) {
        rememberedLater++;
      }
    }
  }

  // Weak groups: one attempt per prompt per day, last-50 window, ranked by
  // (errors + 1)/(attempts + 2) with at least kWeaknessMinSamples attempts.
  final weak = <WeakGroup>[];
  final weakHands = <String, List<(String, String)>>{};
  final oldest = <String, String>{};
  for (final entry in groupRecs.entries) {
    final seenDay = <String>{};
    final window = <_Rec>[];
    for (final rec in entry.value) {
      if (!seenDay.add('${rec.node}|${rec.hand}|${rec.date}')) continue;
      window.add(rec);
    }
    if (window.length > kWeakWindow) {
      window.removeRange(0, window.length - kWeakWindow);
    }
    if (window.isEmpty) continue;
    oldest[entry.key] = window.last.date;
    final errors = window.where((r) => r.mistake).toList();
    if (window.length >= kWeaknessMinSamples) {
      final parts = entry.key.split('|');
      weak.add(
        WeakGroup(
          scenario: parts[0],
          actor: parts[1],
          exercise: parts[2],
          errors: errors.length,
          attempts: window.length,
          confidentErrors: errors.where((r) => r.confident).length,
        ),
      );
      final seen = <String>{};
      weakHands[entry.key] = [
        for (final r in errors.reversed)
          if (seen.add('${r.node}/${r.hand}')) (r.node, r.hand),
      ];
    }
  }
  weak.sort((a, b) {
    var c = b.rate.compareTo(a.rate);
    if (c != 0) return c;
    c = b.confidentErrors.compareTo(a.confidentErrors);
    if (c != 0) return c;
    // Oldest practice first, then stable key for full determinism.
    c = oldest[a.key]!.compareTo(oldest[b.key]!);
    return c != 0 ? c : a.key.compareTo(b.key);
  });

  // Due queue: oldest overdue first, then confident mistakes, then stable
  // ID. Never lose unserved due items.
  final due =
      cards.values
          .where((c) => c.due.isNotEmpty && c.due.compareTo(today) <= 0)
          .toList()
        ..sort((a, b) {
          var c = a.due.compareTo(b.due);
          if (c != 0) return c;
          c = (b.confident ? 1 : 0).compareTo(a.confident ? 1 : 0);
          return c != 0 ? c : a.id.compareTo(b.id);
        });

  return Schedule._(
    due: due,
    cards: (cards.values.toList()..sort((a, b) => a.id.compareTo(b.id))),
    weak: weak,
    correctedToday: correctedToday,
    rememberedLater: rememberedLater,
    retained: cards.values.where((c) => c.retained).length,
    activeDays: dates.length,
    pack: pack,
    weakHands: weakHands,
  );
}
