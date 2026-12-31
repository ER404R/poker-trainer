import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../packs/labels.dart';
import '../packs/pack.dart';
import 'coach.dart';
import 'contrast.dart';
import 'engine.dart';
import 'help.dart';
import 'history.dart';
import 'library.dart';
import 'matrix.dart';
import 'providers.dart';
import 'store.dart';
import 'types.dart';

class Workspace extends ConsumerStatefulWidget {
  const Workspace({
    super.key,
    required this.pack,
    required this.tab,
    required this.select,
    required this.play,
  });
  final Pack pack;
  final String tab;
  final ValueChanged<String> select;
  final void Function(Pack, Run) play;
  @override
  ConsumerState<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends ConsumerState<Workspace> {
  bool busy = false;
  StudyStore get store => ref.read(storeProvider);
  Pack get pack => widget.pack;
  void notify(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  // Personal best streak chip data. The future is cached so FutureBuilder
  // never rebuilds on a fresh future; it is invalidated when the pack or
  // the stored runs change.
  Future<int>? _streakBestFuture;
  List<Run>? _lastRuns;

  Future<int> get _streakBest =>
      _streakBestFuture ??= store.streakBest(pack.key);

  void _invalidateStreakBest() => _streakBestFuture = null;

  @override
  void didUpdateWidget(Workspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pack.key != widget.pack.key) _invalidateStreakBest();
  }

  /// Compact personal-best chip (brief §3): flame + 'Best N' near Start,
  /// explanation on tap. The future is cached so FutureBuilder never
  /// rebuilds on a fresh future; it is invalidated when the pack, the stored
  /// runs or a session changes.
  Widget _streakBestChip() => FutureBuilder<int>(
    future: _streakBest,
    builder: (BuildContext context, AsyncSnapshot<int> snapshot) =>
        GestureDetector(
          onTap: () => showHelpSheet(context, term: 'Streak'),
          // The tap area is a 48dp strip even though the chip is smaller.
          child: SizedBox(
            key: const ValueKey<String>('streak-best'),
            height: kMinInteractiveDimension,
            child: Center(
              child: Semantics(
                label: 'Best streak: ${snapshot.data ?? 0}.',
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x33F2B33D),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0x66F2B33D)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.local_fire_department,
                        size: 16,
                        color: Colors.amber,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Best ${snapshot.data ?? 0}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.amber,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
  );

  Future<void> start(
    Pack pack,
    Mode mode,
    Json filters, {
    List<Prompt>? set,
    int? selectionSeed,
    bool? moreOpen,
  }) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final seed = selectionSeed ?? Random().nextInt(1 << 31);
      final count = filters['count'] as int? ?? 10;
      final prompts =
          set ??
          selectPrompts(
            pack,
            seed: seed,
            mode: mode,
            count: count == 0 ? 25 : count,
            actor: filters['actor'],
            scenario: filters['scenario'],
            node: filters['node'],
            excludeObvious: filters['excludeObvious'] ?? false,
          );
      if (prompts.isEmpty) {
        notify('No eligible hands. Change the position, scenario or exercise.');
        return;
      }
      // Practice is ephemeral and must not overwrite the saved training
      // settings: the next launch restores the last scored configuration.
      if (set == null && filters['practice'] != true) {
        // Merge so keys the setup does not own (e.g. the panel open state)
        // survive a launch without racing the panel toggle's own write.
        await store.mergeSetting('train:${pack.key}', {
          ...filters,
          'mode': mode.name,
          'moreOpen': ?moreOpen,
        });
      }
      if (!mounted) return;
      final run = await store.start(
        pack.key,
        mode,
        seed,
        prompts,
        seconds: filters['seconds'] ?? 0,
        unlimited: count == 0,
        filters: filters,
      );
      if (mounted) widget.play(pack, run);
    } catch (error) {
      if (mounted) {
        notify(
          error is StateError
              ? 'Could not start. Resume any unfinished session first.'
              : 'Could not start this session. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _loadError() => Center(
    child: FilledButton(
      onPressed: () => ref.invalidate(runsProvider(pack.key)),
      child: const Text('Could not load sessions. Retry'),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final runs = ref.watch(runsProvider(pack.key));
    // Any stored-run change (e.g. a player session just closed) can move the
    // personal best: drop the cached future so the chip reloads.
    if (runs.hasValue && !identical(runs.value, _lastRuns)) {
      _lastRuns = runs.value;
      _invalidateStreakBest();
    }
    if (runs.hasError) return _loadError();
    if (!runs.hasValue) {
      return const Center(child: CircularProgressIndicator());
    }
    return body(pack, runs.requireValue);
  }

  Widget body(Pack pack, List<Run> runs) {
    final active = runs.where((r) => !r.finished).firstOrNull;
    // Practice runs never enter Review: only the best streak persists for
    // them, so the finished count and coach stay scored-only.
    final finished = runs
        .where((r) => r.finished && r.filters['practice'] != true)
        .toList();
    void practise(List<Prompt> prompts) {
      if (active != null) {
        notify('Finish the current session first.');
        return;
      }
      Navigator.of(context).popUntil((route) => route.isFirst);
      start(pack, Mode.repair, {}, set: prompts);
    }

    void inspect(Run run, int index) {
      final prompt = run.prompts[index];
      Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => StudyMatrix(
            pack: pack,
            spot: pack.nodes.singleWhere((s) => s.id == prompt.node),
            hand: prompt.hand,
          ),
        ),
      );
    }

    Future<void> annotate(Run run, int index, String note, bool marked) async {
      await store.annotate(run, index, note, marked);
      if (mounted) ref.invalidate(runsProvider(pack.key));
    }

    Widget coach({bool retention = false}) => Coach(
      pack: pack,
      store: store,
      runs: finished,
      demo: pack.demo,
      retention: retention,
      launch: (mode, seed, prompts) {
        if (active != null) {
          notify('Finish the current session first.');
          return;
        }
        start(pack, mode, {}, set: prompts, selectionSeed: seed);
      },
      review: (run) => Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text(run.mode.title)),
            body: SafeArea(
              child: Summary(
                run: run,
                pack: pack,
                inspect: inspect,
                retry: practise,
                annotate: annotate,
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tab == 'ranges') {
      return StudyLibrary(pack: pack, store: store, practise: practise);
    }
    if (widget.tab == 'review') {
      return StudyHistory(
        runs: finished,
        pack: pack,
        inspect: inspect,
        retry: practise,
        annotate: annotate,
        onPrimary: () => widget.select('train'),
        insights: Column(
          children: [
            coach(retention: true),
            ListTile(
              leading: const Icon(Icons.grid_on),
              title: const Text('Previous range drawings'),
              onTap: () => widget.select('ranges'),
            ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Headline with the personal best right-aligned on the same row
        // (brief §3); scored charts only — demo packs carry no statistics.
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                'Preflop',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
            if (!pack.demo) _streakBestChip(),
          ],
        ),
        if (pack.demo)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Synthetic demo · not for study or personal statistics',
              style: TextStyle(color: Colors.amber),
            ),
          ),
        const SizedBox(height: 8),
        if (active != null)
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            onPressed: () => widget.play(pack, active),
            label: Text('Resume session · ${active.answers.length} answered'),
          )
        else
          _Setup(
            pack: pack,
            store: store,
            busy: busy,
            launch: (mode, filters, moreOpen) =>
                start(pack, mode, filters, moreOpen: moreOpen),
          ),
        // Baseline, daily, repair and checkpoint launch from the coach; the
        // collapsed tile keeps the primary setup compact (brief §3).
        if (active == null && !pack.demo)
          ExpansionTile(
            key: const ValueKey('study-plan'),
            title: const Text('Study plan'),
            children: [coach()],
          ),
        if (active == null)
          ListTile(
            leading: const Icon(Icons.compare_arrows),
            title: const Text('Contrast drill'),
            subtitle: const Text(
              'Predict the change before seeing either answer',
            ),
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => ContrastDrill(pack: pack, store: store),
              ),
            ),
          ),
      ],
    );
  }
}

/// Focus presets for the Preflop tab. Each preset pins one scenario filter;
/// only scenarios with reachable spots in the pack are offered. The internal
/// tab string stays 'train'.
const List<(String?, String)> _focusPresets = [
  (null, 'Train all'),
  ('RFI', 'Opening ranges'),
  ('Facing open', '3-bet vs open'),
  ('Facing 3-bet', 'Facing a 3-bet'),
];

/// Preflop setup (brief §3): labeled 'Focus' and 'Your position' groups,
/// the summarized configuration and the count-carrying launch button above
/// the fold, and one secondary 'Session options' panel holding the exercise,
/// the practice toggle, spot, questions, timer and pure-hand exclusion.
class _Setup extends StatefulWidget {
  const _Setup({
    required this.pack,
    required this.store,
    required this.busy,
    required this.launch,
  });
  final Pack pack;
  final StudyStore store;
  final bool busy;

  /// Stored training launch. `filters['practice']` marks an unscored run:
  /// only the best streak persists for it. `moreOpen` carries the panel open
  /// state so a launch never overwrites it.
  final void Function(Mode, Json, bool) launch;
  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  Mode mode = Mode.drill;
  int count = 10, seconds = 0;
  String? actor, scenario, node;
  bool mixed = false, practice = false, ready = false;

  /// Panel open/closed state persists in the train settings map (brief §3).
  bool moreOpen = false;

  static const List<Mode> _exercises = [
    Mode.learn,
    Mode.drill,
    Mode.test,
    Mode.boundary,
    Mode.frequency,
    Mode.rng,
  ];
  static const List<int> _counts = [10, 25, 50, 100];
  static const List<int> _seconds = [0, 5, 10, 20, 30, 60];

  @override
  void initState() {
    super.initState();
    widget.store
        .setting('train:${widget.pack.key}')
        .then((prefs) {
          if (!mounted) return;
          setState(() {
            // Stale or invalid values snap back to safe defaults: a dropdown
            // value without a matching item would crash, and a failed restore
            // must not leave the spinner on screen forever.
            mode = _exerciseFrom(prefs['mode']);
            count = _countFrom(prefs['count'], mode);
            seconds = _secondsFrom(prefs['seconds']);
            actor = prefs['actor'] as String?;
            scenario = prefs['scenario'] as String?;
            node = prefs['node'] as String?;
            mixed = prefs['excludeObvious'] == true;
            practice = prefs['practice'] == true;
            moreOpen = prefs['moreOpen'] == true;
            // Restored filters must stay consistent with each other: a dropdown
            // value without a matching item would crash.
            if (!_focusAvailable(scenario)) scenario = null;
            if (actor != null && !_actorUsable(actor, scenario)) actor = null;
            if (!_nodeUsable(node, actor, scenario)) node = null;
            ready = true;
          });
        })
        .catchError((Object _) {
          if (mounted) setState(() => ready = true);
        });
  }

  Mode _exerciseFrom(Object? value) {
    for (final m in _exercises) {
      if (m.name == value) return m;
    }
    return Mode.drill;
  }

  int _countFrom(Object? value, Mode mode) {
    final n = value is int ? value : 10;
    if (n == 0) return mode.assessment ? 10 : 0;
    return _counts.contains(n) ? n : 10;
  }

  int _secondsFrom(Object? value) =>
      value is int && _seconds.contains(value) ? value : 0;

  List<Spot> get _reachable => widget.pack.nodes
      .where((s) => s.hands.values.any((h) => h.reachable))
      .toList();

  Spot? get _selectedSpot {
    for (final s in widget.pack.nodes) {
      if (s.id == node) return s;
    }
    return null;
  }

  bool _focusAvailable(String? focus) =>
      focus == null || _reachable.any((s) => s.state.scenario == focus);

  bool _actorUsable(String? actor, String? scenario) =>
      actor == null ||
      _reachable.any(
        (s) =>
            s.actor == actor &&
            (scenario == null || s.state.scenario == scenario),
      );

  bool _nodeUsable(String? node, String? actor, String? scenario) =>
      node == null ||
      _reachable.any(
        (s) =>
            s.id == node &&
            (actor == null || s.actor == actor) &&
            (scenario == null || s.state.scenario == scenario),
      );

  /// A focus change clears the spot and any position stale for the new
  /// scenario; Train all resets position, scenario and spot.
  void _applyFocus(String? focus) {
    setState(() {
      scenario = focus;
      node = null;
      if (focus == null || !_actorUsable(actor, focus)) actor = null;
    });
  }

  /// Persist the panel open/closed state into the train settings map so the
  /// next launch restores it (brief §3).
  void _toggleMore(bool open) {
    setState(() => moreOpen = open);
    widget.store.mergeSetting('train:${widget.pack.key}', {'moreOpen': open});
  }

  /// Succinct natural info for the current filter: how many spots it selects
  /// and the actions actually offered there. Raise wording follows the
  /// scenario (3-bet vs 4-bet).
  String _focusCopy(String? scenario, List<Spot> spots) {
    if (spots.isEmpty) return 'No spots match these filters.';
    final raiseTerm = switch (scenario) {
      'Facing open' => '3-bet',
      'Facing 3-bet' => '4-bet',
      _ => 'raise',
    };
    final terms = <String>[];
    for (final s in spots) {
      for (final (id, _) in s.actions) {
        final term = switch (id) {
          'fold' => 'fold',
          'call' || 'complete' => 'call',
          'raise' => raiseTerm,
          'allIn' => 'all-in',
          _ => id,
        };
        if (!terms.contains(term)) terms.add(term);
      }
    }
    final choices = switch (terms.length) {
      1 => terms[0],
      2 => '${terms[0]} or ${terms[1]}',
      _ => '${terms.sublist(0, terms.length - 1).join(', ')} or ${terms.last}',
    };
    return '${spots.length} ${spots.length == 1 ? 'spot' : 'spots'} · '
        '${choices[0].toUpperCase()}${choices.substring(1)}.';
  }

  void _launch() {
    widget.launch(mode, {
      'actor': actor,
      'scenario': scenario,
      'node': node,
      'excludeObvious': mixed,
      'count': count,
      'seconds': seconds,
      'practice': practice,
    }, moreOpen);
  }

  Widget select<T>(
    String label,
    T value,
    Map<T, String> options,
    ValueChanged<T> change,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: ValueKey(label),
          isDense: true,
          isExpanded: true,
          value: value,
          items: [
            for (final option in options.entries)
              DropdownMenuItem(
                value: option.key,
                // Long spot labels ellipsize instead of overflowing.
                child: Text(
                  option.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (next) {
            if (next != null) setState(() => change(next));
          },
        ),
      ),
    ),
  );

  Widget _label(ThemeData theme, String text) => Text(
    text,
    style: theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    ),
  );

  /// A labeled panel group: 'Focus' and 'Your position' carry their own
  /// headings instead of floating as unlabeled chip soup.
  Widget _group(ThemeData theme, String label, List<Widget> children) =>
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _label(theme, label),
            const SizedBox(height: 6),
            ...children,
          ],
        ),
      );

  /// One setup choice button: at least 48dp tall with responsive height,
  /// centred text on up to two lines (never ellipsized, so a selected
  /// checkmark cannot truncate 'UTG' or 'BTN' at large text scales) and a
  /// 16px check when selected. Deliberately not a [ChoiceChip]: its avatar
  /// scaled with the text and stretched the label to full width on narrow
  /// screens; this keeps seats in compact grid cells instead.
  Widget _choice(
    ThemeData theme,
    String key,
    String label,
    bool selected,
    VoidCallback onTap, {
    required double width,
  }) => Semantics(
    button: true,
    selected: selected,
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        key: ValueKey<String>(key),
        width: width,
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.secondaryContainer
              : theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.outlineVariant,
          ),
        ),
        // No leading check: the selected fill, mint border and bold mint
        // text carry the state without eating into the label width, so a
        // seat like 'BTN' never truncates. The label wraps to as many
        // lines as it needs (two at 1.4 text scale) and the button grows
        // with it instead of clipping.
        child: Align(
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 3,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: selected
                  ? theme.colorScheme.onSecondaryContainer
                  : theme.colorScheme.onSurface,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!ready) return const LinearProgressIndicator();
    final theme = Theme.of(context);
    final spots = _reachable;
    final filtered = spots.where(
      (s) =>
          (actor == null || s.actor == actor) &&
          (scenario == null || s.state.scenario == scenario),
    );
    final matching = filtered
        .where((s) => node == null || s.id == node)
        .toList();
    // Distinct positions offered by the current scenario, in table order;
    // every seat wraps into view — nothing hides behind a scroll.
    const seatOrder = ['UTG', 'HJ', 'CO', 'BTN', 'SB', 'BB'];
    final positionActors = <String>{
      for (final s in spots)
        if (scenario == null || s.state.scenario == scenario) s.actor,
    }.toList();
    final seats = [
      for (final seat in seatOrder)
        if (positionActors.contains(seat)) seat,
      for (final seat in positionActors)
        if (!seatOrder.contains(seat)) seat,
    ];
    final hands = count == 0 ? 'unlimited' : '$count hands';
    // The line above the CTA repeats only the options that deviate from
    // default — the launch verb and count already carry exercise and hands,
    // so restating them here is noise.
    final options = <String>[
      if (mode != Mode.drill) mode.title,
      if (_selectedSpot != null) preflopSpotLabel(_selectedSpot!),
      if (seconds > 0) 'Timer ${seconds}s',
      if (mixed) 'No pure hands',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _group(theme, 'Focus', [
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final cell = (constraints.maxWidth - 8) / 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  // Balanced two-column grid of the four focus presets.
                  for (final (focus, label) in _focusPresets)
                    if (_focusAvailable(focus))
                      _choice(
                        theme,
                        'focus_$label',
                        label,
                        scenario == focus,
                        () => _applyFocus(focus),
                        width: cell,
                      ),
                ],
              );
            },
          ),
        ]),
        const SizedBox(height: 8),
        _group(theme, 'Your position', [
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              // Four flexible columns: seats fill rows of four and 'All'
              // takes whatever row space is left (two columns' width with
              // six seats) instead of a fixed cell of its own.
              final col = (constraints.maxWidth - 24) / 4;
              final free = (4 - seats.length % 4) % 4;
              final allCols = free == 0 ? 4 : free;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final seat in seats)
                    _choice(
                      theme,
                      'position_$seat',
                      seat,
                      actor == seat,
                      () => setState(() {
                        actor = seat;
                        node = null;
                      }),
                      width: col,
                    ),
                  _choice(
                    theme,
                    'position_all',
                    'All',
                    actor == null,
                    () => setState(() {
                      actor = null;
                      node = null;
                    }),
                    width: allCols * col + (allCols - 1) * 8,
                  ),
                ],
              );
            },
          ),
        ]),
        if (options.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              options.join(' · '),
              key: const ValueKey<String>('setupSummary'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 10),
          child: Text(
            _focusCopy(_selectedSpot?.state.scenario ?? scenario, matching),
            key: const ValueKey('focusDescription'),
            style: theme.textTheme.bodySmall,
          ),
        ),
        // Start stays above the fold; the label carries the count and the
        // practice verb (brief §3).
        FilledButton(
          key: const ValueKey('launch'),
          onPressed: widget.busy || matching.isEmpty ? null : _launch,
          child: Text(
            practice ? 'Practice · $hands' : 'Start ${mode.name} · $hands',
          ),
        ),
        const SizedBox(height: 12),
        // Secondary grouped panel: exercise, practice, spot, questions,
        // timer and the pure-hand exclusion; the open state persists.
        ExpansionTile(
          key: const ValueKey('moreOptions'),
          title: const Text('Session options'),
          initiallyExpanded: moreOpen,
          onExpansionChanged: _toggleMore,
          children: [
            _label(theme, 'Exercise'),
            select('Exercise', mode, {for (final m in _exercises) m: m.title}, (
              m,
            ) {
              mode = m;
              if (mode.assessment && count == 0) count = 10;
            }),
            // Practice (unscored) (owner decision 2): the only unscored
            // notion in the app — a user-chosen mode, fully ephemeral.
            SwitchListTile(
              key: const ValueKey('practice'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Practice (unscored)'),
              subtitle: const Text(
                'Only your best streak is saved. No session in Review.',
              ),
              value: practice,
              onChanged: (v) => setState(() => practice = v),
            ),
            if (mode.assessment)
              const Text('Answers and solutions stay hidden until submission.'),
            if (mode == Mode.learn)
              const Text('Reveal hints or explore a spot from Ranges.'),
            _label(theme, 'Session'),
            select(
              'Spot',
              node ?? '',
              {
                '': 'All matching spots',
                for (final s in filtered) s.id: preflopSpotLabel(s),
              },
              (n) {
                if (n == node) return;
                node = n.isEmpty ? null : n;
              },
            ),
            select('Questions', count, {
              for (final n in _counts) n: '$n',
              if (!mode.assessment) 0: 'Unlimited',
            }, (n) => count = n),
            select('Timer', seconds, {
              0: 'Off',
              for (final s in _seconds.skip(1)) s: '$s seconds',
            }, (n) => seconds = n),
            if (mode != Mode.frequency && mode != Mode.rng)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Exclude pure hands'),
                value: mixed,
                onChanged: (v) => setState(() => mixed = v),
              ),
            const Text(
              'One card per hand where possible. Hands without range data '
              'are sampled evenly.',
            ),
          ],
        ),
      ],
    );
  }
}
