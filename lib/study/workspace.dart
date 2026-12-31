import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../maths/page.dart';
import '../packs/catalog.dart';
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

  @override
  Widget build(BuildContext context) {
    if (!profile.demo && !profile.verified) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          profileCard(),
          const Text(
            'Preview only. Complete the source checks or choose a demo before training.',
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
    final runs = ref.watch(runsProvider(profile.key));
    if (pack.hasError || runs.hasError) {
      return Center(
        child: FilledButton(
          onPressed: manage,
          child: const Text('Cannot load revision. Change profile'),
        ),
      );
    }
    if (!pack.hasValue || !runs.hasValue) {
      return const Center(child: CircularProgressIndicator());
    }
    return body(pack.requireValue, runs.requireValue);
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
      padding: const EdgeInsets.all(18),
      children: [
        Text(
          train ? 'Train' : 'Poker Trainer',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        profileCard(),
        if (profile.demo)
          const Text(
            'Synthetic demo · not for study or personal statistics',
            style: TextStyle(color: Colors.amber),
          ),
        const SizedBox(height: 16),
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
        const MathsLink(),
        const LessonLink(),
        ListTile(
          leading: const Icon(Icons.swap_horiz),
          title: const Text('Switch profile or depth'),
          onTap: manage,
        ),
      ],
    );
  }
}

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
  final void Function(Mode, Json) launch;
  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  Mode mode = Mode.drill;
  int count = 10, seconds = 0;
  String? actor, scenario, node;
  bool mixed = false, ready = false;
  @override
  void initState() {
    super.initState();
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
        ready = true;
      });
    });
  }

  Widget select<T>(
    String label,
    T value,
    Map<T, String> options,
    ValueChanged<T> change,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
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
              DropdownMenuItem(value: option.key, child: Text(option.value)),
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
    final spots = widget.pack.nodes.where(
      (s) => s.hands.values.any((h) => h.reachable),
    );
    final filtered = spots.where(
      (s) =>
          (actor == null || s.actor == actor) &&
          (scenario == null || s.state.scenario == scenario),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
          const Text('Answers and solutions stay hidden until submission.'),
        if (mode == Mode.learn)
          const Text('Reveal hints or explore a spot from Ranges.'),
        select(
          'Hero',
          actor ?? '',
          {'': 'All positions', for (final s in spots) s.actor: s.actor},
          (a) {
            actor = a.isEmpty ? null : a;
            scenario = node = null;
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
          },
        ),
        select('Spot', node ?? '', {
          '': 'All matching spots',
          for (final s in filtered) s.id: '${s.actor} · ${s.id}',
        }, (n) => node = n.isEmpty ? null : n),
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
        const SizedBox(height: 10),
        FilledButton(
          key: const ValueKey('launch'),
          onPressed: widget.busy
              ? null
              : () => widget.launch(mode, {
                  'actor': actor,
                  'scenario': scenario,
                  'node': node,
                  'excludeObvious': mixed,
                  'count': count,
                  'seconds': seconds,
                }),
          child: Text('Start ${mode.title}'),
        ),
      ],
    );
  }
}
