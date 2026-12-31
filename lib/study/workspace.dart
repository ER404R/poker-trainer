import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../maths/page.dart';
import '../packs/catalog.dart';
import '../packs/classes.dart' show handNames, holdings;
import '../packs/inspector.dart';
import '../packs/labels.dart';
import '../packs/manager.dart';
import '../packs/pack.dart';
import '../packs/providers.dart';
import 'coach.dart';
import 'contrast.dart';
import 'engine.dart';
import 'history.dart';
import 'lessons.dart';
import 'library.dart';
import 'matrix.dart';
import 'preview.dart';
import 'providers.dart';
import 'store.dart';
import 'types.dart';

class Workspace extends ConsumerStatefulWidget {
  const Workspace({
    super.key,
    required this.profile,
    required this.profiles,
    required this.tab,
    required this.select,
    required this.play,
  });
  final Profile profile;
  final List<Profile> profiles;
  final String tab;
  final ValueChanged<String> select;
  final void Function(Pack, Run) play;
  @override
  ConsumerState<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends ConsumerState<Workspace> {
  bool busy = false;
  StudyStore get store => ref.read(storeProvider);
  Profile get profile => widget.profile;
  void notify(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  // Personal best streak tile data. The future is cached so FutureBuilder
  // never rebuilds on a fresh future; it is invalidated when the profile,
  // the stored runs or a preview session changes.
  Future<int>? _streakBestFuture;
  List<Run>? _lastRuns;

  Future<int> get _streakBest =>
      _streakBestFuture ??= store.streakBest(profile.key);

  void _invalidateStreakBest() => _streakBestFuture = null;

  @override
  void didUpdateWidget(Workspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.key != widget.profile.key) _invalidateStreakBest();
  }

  Widget _streakBestTile() => FutureBuilder<int>(
    future: _streakBest,
    builder: (BuildContext context, AsyncSnapshot<int> snapshot) => ListTile(
      key: const ValueKey<String>('streak-best'),
      leading: const Icon(Icons.local_fire_department, color: Colors.amber),
      title: Text('Best streak: ${snapshot.data ?? 0}'),
      subtitle: const Text(
        'Longest run of correct answers in a row on this pack. '
        'Saved on this device only.',
      ),
    ),
  );

  Future<void> start(
    Pack pack,
    Mode mode,
    Json filters, {
    List<Prompt>? set,
    int? selectionSeed,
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
      if (set == null) {
        await store.saveSetting('train:${profile.key}', {
          ...filters,
          'mode': mode.name,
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
        notify('Could not start. Resume any unfinished session first.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void manage() => Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => const SolutionManager()),
  );

  Widget profileCard() => Card(
    child: ListTile(
      title: Text('${profile.status} · ${profile.key}'),
      subtitle: Text(
        '${profile.seatCount}-max · ${bb(profile.stackMbb)} · 3 BB open\n${profile.tree}\n${rakeLabel(profile.rake)}',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => ProfileInspector(profile)),
      ),
    ),
  );

  /// Unverified profiles are gated on Home/Review only: Ranges and Preflop
  /// stay available for read-only browse and explicit unscored previews.
  bool get _previewOnly => !profile.demo && !profile.verified;

  Widget _loadError() => Center(
    child: FilledButton(
      onPressed: manage,
      child: const Text('Cannot load revision. Change profile'),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_previewOnly && widget.tab != 'train' && widget.tab != 'ranges') {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          profileCard(),
          const Text(
            'Unverified · preview only. Browse ranges and run unscored '
            'previews from the Ranges and Preflop tabs.',
            key: ValueKey('unverifiedGate'),
          ),
          const Text(
            'Verify this pack in the solution manager, or import a verified '
            'pack, for scored training.',
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => widget.select('ranges'),
                child: const Text('Browse ranges'),
              ),
              TextButton(
                onPressed: () => widget.select('train'),
                child: const Text('Preflop preview'),
              ),
            ],
          ),
          FilledButton(
            onPressed: manage,
            child: const Text('Solution manager'),
          ),
          const MathsLink(),
          const LessonLink(),
        ],
      );
    }
    final pack = ref.watch(packProvider(profile.key));
    if (_previewOnly) {
      // Unverified profiles browse read-only and preview; they never enter
      // the stored-training body.
      return pack.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => _loadError(),
        data: (pack) => widget.tab == 'ranges'
            ? StudyLibrary(
                pack: pack,
                profiles: widget.profiles,
                catalog: ref.read(catalogProvider),
                store: store,
                previewOnly: true,
                practise: (_) {},
              )
            : previewBody(pack),
      );
    }
    final runs = ref.watch(runsProvider(profile.key));
    // Any stored-run change (e.g. a player session just closed) can move the
    // personal best: drop the cached future so the tile reloads.
    if (runs.hasValue && !identical(runs.value, _lastRuns)) {
      _lastRuns = runs.value;
      _invalidateStreakBest();
    }
    if (pack.hasError || runs.hasError) return _loadError();
    if (!pack.hasValue || !runs.hasValue) {
      return const Center(child: CircularProgressIndicator());
    }
    return body(pack.requireValue, runs.requireValue);
  }

  /// Explicit unscored preview for unverified profiles: focus/hero/spot/
  /// scenario only, no stored run, no saved scores, no settings writes.
  Widget previewBody(Pack pack) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      Text('Preflop', style: Theme.of(context).textTheme.headlineMedium),
      profileCard(),
      const Text(
        'Unverified · preview only',
        key: ValueKey('previewWarning'),
        style: TextStyle(color: Colors.amber),
      ),
      const Text(
        'Previews are unscored: nothing is saved to training history.',
      ),
      // Previews count for the streak: the personal best persists, the
      // session itself never does.
      _streakBestTile(),
      const SizedBox(height: 12),
      _Setup(
        pack: pack,
        store: store,
        busy: busy,
        previewOnly: true,
        onPreview: (prompts) => _openPreview(pack, prompts),
      ),
      ListTile(
        leading: const Icon(Icons.grid_on),
        title: const Text('Browse ranges'),
        subtitle: const Text('Read-only study library'),
        onTap: () => widget.select('ranges'),
      ),
      ListTile(
        leading: const Icon(Icons.swap_horiz),
        title: const Text('Switch profile or depth'),
        onTap: manage,
      ),
    ],
  );

  Future<void> _openPreview(Pack pack, List<Prompt> prompts) async {
    if (busy) return;
    if (prompts.isEmpty) {
      notify('No eligible hands. Change the position, scenario or spot.');
      return;
    }
    setState(() => busy = true);
    FocusScope.of(context).unfocus();
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => PreflopPreview(
            pack: pack,
            prompts: prompts,
            store: store,
            packKey: pack.key,
          ),
        ),
      );
    } finally {
      // The preview may have raised the personal best: reload the tile.
      _invalidateStreakBest();
      if (mounted) setState(() => busy = false);
    }
  }

  Widget body(Pack pack, List<Run> runs) {
    final active = runs.where((r) => !r.finished).firstOrNull;
    final finished = runs.where((r) => r.finished).toList();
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
      demo: profile.demo,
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
      return StudyLibrary(
        pack: pack,
        profiles: widget.profiles,
        catalog: ref.read(catalogProvider),
        store: store,
        previewOnly: _previewOnly,
        practise: practise,
      );
    }
    if (widget.tab == 'review') {
      return StudyHistory(
        runs: finished,
        pack: pack,
        inspect: inspect,
        retry: practise,
        annotate: annotate,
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
    final train = widget.tab == 'train';
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(
          train ? 'Preflop' : 'Poker Trainer',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        profileCard(),
        if (profile.demo)
          const Text(
            'Synthetic demo · not for study or personal statistics',
            style: TextStyle(color: Colors.amber),
          )
        else
          // Scored profiles only: demo packs carry no personal statistics.
          _streakBestTile(),
        const SizedBox(height: 12),
        if (active != null)
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            onPressed: () => widget.play(pack, active),
            label: Text(
              'Continue ${active.mode.title} · ${active.answers.length} answered',
            ),
          )
        else if (train)
          _Setup(
            pack: pack,
            store: store,
            busy: busy,
            launch: (mode, filters) => start(pack, mode, filters),
          )
        else
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            onPressed: () => widget.select('train'),
            label: const Text('Choose exercise'),
          ),
        if (!train) ...[
          if (active == null) coach(),
          ListTile(
            leading: const Icon(Icons.grid_on),
            title: const Text('Study ranges'),
            subtitle: const Text('Browse, compare or reconstruct'),
            onTap: () => widget.select('ranges'),
          ),
          if (finished.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.history),
              title: Text('Review ${finished.length} sessions'),
              subtitle: Text(
                'Latest: ${finished.first.mode.title} · ${finished.first.answers.length} responses',
              ),
              onTap: () => widget.select('review'),
            ),
        ],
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
                builder: (_) => ContrastDrill(
                  pack: pack,
                  profiles: widget.profiles,
                  catalog: ref.read(catalogProvider),
                  store: store,
                ),
              ),
            ),
          ),
        // Maths and lessons belong to Home, not the focused Preflop tab.
        if (!train) ...[const MathsLink(), const LessonLink()],
        ListTile(
          leading: const Icon(Icons.swap_horiz),
          title: const Text('Switch profile or depth'),
          onTap: manage,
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

class _Setup extends StatefulWidget {
  const _Setup({
    required this.pack,
    required this.store,
    required this.busy,
    this.launch,
    this.onPreview,
    this.previewOnly = false,
  });
  final Pack pack;
  final StudyStore store;
  final bool busy;

  /// Stored training launch (verified/demo profiles).
  final void Function(Mode, Json)? launch;

  /// Unscored preview launch (unverified profiles).
  final void Function(List<Prompt>)? onPreview;

  /// Preview mode: focus/hero/spot/scenario only, no prefs or settings writes.
  final bool previewOnly;
  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  Mode mode = Mode.drill;
  int count = 10, seconds = 0;
  String? actor, scenario, node;
  String previewHand = '';
  bool mixed = false, ready = false;
  @override
  void initState() {
    super.initState();
    if (widget.previewOnly) {
      ready = true;
      return;
    }
    widget.store.setting('train:${widget.pack.key}').then((prefs) {
      if (!mounted) return;
      setState(() {
        mode = Mode.values.byName(prefs['mode'] ?? 'drill');
        count = prefs['count'] ?? 10;
        seconds = prefs['seconds'] ?? 0;
        actor = prefs['actor'];
        scenario = prefs['scenario'];
        node = prefs['node'];
        mixed = prefs['excludeObvious'] ?? false;
        // Restored filters must stay consistent with each other: a dropdown
        // value without a matching item would crash.
        if (!_focusAvailable(scenario)) scenario = null;
        if (actor != null && !_actorUsable(actor, scenario)) actor = null;
        if (!_nodeUsable(node, actor, scenario)) node = null;
        ready = true;
      });
    });
  }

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
      previewHand = '';
      if (focus == null || !_actorUsable(actor, focus)) actor = null;
    });
  }

  /// Succinct natural info for the current filter: how many spots it selects
  /// and the actions actually offered there. Raise wording follows the
  /// scenario (3-bet vs 4-bet).
  String _focusCopy(String? scenario, List<Spot> spots) {
    if (spots.isEmpty) return 'No spots for this filter in this pack.';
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

  /// Canonicalize a typed hand class: trimmed and case-insensitive, with the
  /// lowercase suited/offsuit suffix ('t9s', 'T9S' and 'T9s' all mean T9s).
  /// Null when the input is not a known class.
  String? _normalizeHand(String input) {
    final raw = input.trim();
    if (raw.isEmpty) return null;
    if (handNames.contains(raw)) return raw;
    final upper = raw.toUpperCase();
    if (handNames.contains(upper)) return upper;
    if (raw.length == 3) {
      final mixed =
          '${raw.substring(0, 2).toUpperCase()}${raw[2].toLowerCase()}';
      if (handNames.contains(mixed)) return mixed;
    }
    return null;
  }

  /// Inline validation for the optional exact preview hand: a known class,
  /// reachable in the selected spot. Availability only — never strategy.
  String? get _previewHandError {
    final raw = previewHand.trim();
    if (raw.isEmpty || node == null) return null;
    final name = _normalizeHand(raw);
    if (name == null) return 'Unknown hand class.';
    final hand = _selectedSpot?.hands[name];
    if (hand == null) return '$name is missing from this chart.';
    if (!hand.reachable) {
      return '$name is not reachable in this spot.';
    }
    return null;
  }

  void _launch() {
    if (widget.previewOnly) {
      final name = _normalizeHand(previewHand);
      final spot = name == null ? null : _selectedSpot;
      if (name == null || spot == null) {
        widget.onPreview!(
          selectPrompts(
            widget.pack,
            seed: Random().nextInt(1 << 31),
            mode: Mode.drill,
            count: kPreviewHandLimit,
            actor: actor,
            scenario: scenario,
            node: node,
          ),
        );
        return;
      }
      // Exact hand for the selected spot: one prompt, a random legal suit
      // combo, the same unscored preview route.
      final options = holdings(name);
      final (first, second) = options[Random().nextInt(options.length)];
      widget.onPreview!([
        Prompt(
          node: spot.id,
          hand: name,
          first: first,
          second: second,
          ticket: 0,
          mode: Mode.drill,
          reason: 'preview hand',
        ),
      ]);
      return;
    }
    widget.launch!(mode, {
      'actor': actor,
      'scenario': scenario,
      'node': node,
      'excludeObvious': mixed,
      'count': count,
      'seconds': seconds,
    });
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
  @override
  Widget build(BuildContext context) {
    if (!ready) return const LinearProgressIndicator();
    final spots = _reachable;
    final filtered = spots.where(
      (s) =>
          (actor == null || s.actor == actor) &&
          (scenario == null || s.state.scenario == scenario),
    );
    final matching = filtered
        .where((s) => node == null || s.id == node)
        .toList();
    final previewCount = matching
        .expand((s) => s.hands.values)
        .where((h) => h.reachable)
        .take(kPreviewHandLimit)
        .length;
    // Non-default filters only; count and seconds are session settings, not
    // filters, so they do not raise the badge.
    final setCount =
        (actor != null ? 1 : 0) +
        (scenario != null ? 1 : 0) +
        (node != null ? 1 : 0) +
        (mixed ? 1 : 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (focus, label) in _focusPresets)
              if (_focusAvailable(focus))
                // 48dp tap strip for every focus preset chip.
                SizedBox(
                  height: kMinInteractiveDimension,
                  child: ChoiceChip(
                    key: ValueKey('focus_$label'),
                    label: Text(label),
                    selected: scenario == focus,
                    onSelected: (_) => _applyFocus(focus),
                  ),
                ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 10),
          child: Text(
            _focusCopy(_selectedSpot?.state.scenario ?? scenario, matching),
            key: const ValueKey('focusDescription'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        // Start stays near the top so it is visible without scrolling.
        FilledButton(
          key: const ValueKey('launch'),
          onPressed:
              widget.busy || matching.isEmpty || _previewHandError != null
              ? null
              : _launch,
          child: Text(
            widget.previewOnly
                ? (previewHand.trim().isNotEmpty || previewCount == 1
                      ? 'Preview hand'
                      : 'Preview $previewCount hands')
                : 'Start ${mode.title}',
          ),
        ),
        const SizedBox(height: 12),
        // Advanced controls stay collapsed until asked for; they build
        // lazily so the default setup is just focus presets and launch.
        ExpansionTile(
          key: const ValueKey('moreOptions'),
          title: Text(
            setCount == 0
                ? 'More options'
                : 'More options ($setCount filters on)',
          ),
          children: [
            if (!widget.previewOnly) ...[
              select(
                'Exercise',
                mode,
                {
                  for (final m in [
                    Mode.learn,
                    Mode.drill,
                    Mode.test,
                    Mode.boundary,
                    Mode.frequency,
                    Mode.rng,
                  ])
                    m: m.title,
                },
                (m) {
                  mode = m;
                  if (mode.assessment && count == 0) count = 10;
                },
              ),
              if (mode.assessment)
                const Text(
                  'Answers and solutions stay hidden until submission.',
                ),
              if (mode == Mode.learn)
                const Text('Reveal hints or explore a spot from Ranges.'),
            ],
            select(
              'Hero',
              actor ?? '',
              {
                '': 'All positions',
                // Only positions reachable in the current scenario; All stays.
                for (final s in spots)
                  if (scenario == null || s.state.scenario == scenario)
                    s.actor: s.actor,
              },
              (a) {
                actor = a.isEmpty ? null : a;
                // A compatible focus survives a position change; the spot does
                // not, and the exact preview hand is cleared.
                node = null;
                previewHand = '';
              },
            ),
            select(
              'Scenario',
              scenario ?? '',
              {
                '': 'All scenarios',
                for (final s in spots)
                  if (actor == null || s.actor == actor)
                    s.state.scenario: s.state.scenario,
              },
              (s) {
                scenario = s.isEmpty ? null : s;
                node = null;
                previewHand = '';
              },
            ),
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
                previewHand = '';
              },
            ),
            if (widget.previewOnly && node != null) ...[
              const SizedBox(height: 4),
              KeyedSubtree(
                key: ValueKey(node),
                child: TextField(
                  key: const ValueKey('previewHand'),
                  decoration: InputDecoration(
                    labelText: 'Hand class (optional)',
                    hintText: 'e.g. T9s · empty deals random hands',
                    isDense: true,
                    border: const OutlineInputBorder(),
                    errorText: _previewHandError,
                  ),
                  onChanged: (v) => setState(() => previewHand = v),
                ),
              ),
            ],
            if (!widget.previewOnly) ...[
              select('Questions', count, {
                for (final n in [10, 25, 50, 100]) n: '$n',
                if (!mode.assessment) 0: 'Unlimited',
              }, (n) => count = n),
              select('Timer', seconds, {
                0: 'Off',
                for (final s in [5, 10, 20, 30, 60]) s: '$s seconds',
              }, (n) => seconds = n),
              if (mode != Mode.frequency && mode != Mode.rng)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Exclude pure hands'),
                  value: mixed,
                  onChanged: (v) => setState(() => mixed = v),
                ),
              const Text(
                'Distinct hands only, up to the available pool. Unknown reach uses uniform practice sampling.',
              ),
            ],
          ],
        ),
      ],
    );
  }
}
