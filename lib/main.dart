import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'demo/controller.dart';
import 'demo/model.dart';
import 'home.dart';
import 'packs/pack.dart';
import 'packs/providers.dart';
import 'ranges/ranges.dart';
import 'study/player.dart';
import 'study/providers.dart';
import 'study/types.dart';
import 'study/workspace.dart';
import 'training/training.dart';

void main() {
  runApp(const ProviderScope(child: PokerTrainer()));
}

class PokerTrainer extends StatelessWidget {
  const PokerTrainer({super.key});

  @override
  Widget build(BuildContext context) {
    const mint = Color(0xff63e6be);
    return MaterialApp(
      title: 'Poker Trainer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          brightness: Brightness.dark,
          seedColor: mint,
          primary: mint,
          surface: const Color(0xff101820),
          surfaceContainer: const Color(0xff192630),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(64, 50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ),
      home: const _Shell(),
    );
  }
}

enum _Tab {
  home('Home', Icons.home_outlined),
  train('Preflop', Icons.style_outlined),
  ranges('Ranges', Icons.grid_on_rounded),
  review('Review', Icons.history_rounded),
  more('More', Icons.more_horiz);

  const _Tab(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _Shell extends ConsumerStatefulWidget {
  const _Shell();

  @override
  ConsumerState<_Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<_Shell> {
  _Tab tab = _Tab.home;
  bool busy = false;
  Ranges? rangeEditor;
  (Pack, Run)? playing;

  @override
  void initState() {
    super.initState();
    _installBundledCharts();
  }

  /// First launch installs the bundled rake-free 6-max/100 BB charts so the
  /// phone needs no file transfer. Hash dedup makes repeat launches no-ops;
  /// a conflicting installed revision or any failure stays silent in the log.
  Future<void> _installBundledCharts() async {
    try {
      final raw = await rootBundle.loadString(
        'assets/bundled/gtopen-6-100-nfnd-0-0-r2.json',
      );
      await ref.read(catalogProvider).install(validatePack(raw));
    } catch (error) {
      debugPrint('Bundled charts not installed: $error');
    }
  }

  void select(int index) => setState(() {
    tab = _Tab.values[index];
    // Build the editor only on first visit, then keep the drawing across tabs.
    if (tab == _Tab.ranges) rangeEditor ??= const Ranges();
  });

  Future<void> save(
    Future<void> Function(Sessions) action, {
    _Tab? then,
  }) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action(ref.read(sessionsProvider.notifier));
      if (mounted && then != null) select(then.index);
    } catch (error, stack) {
      debugPrint('$error\n$stack');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not save. Check the current hand and try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void openRange({Hand? hand, bool reconstruct = false}) {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Demo range')),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: Ranges(initialHand: hand, reconstruct: reconstruct),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget page(List<Session> sessions) {
    final profiles = ref.watch(profilesProvider).asData?.value;
    final profile = profiles?.where((p) => p.active).firstOrNull;
    if (profile != null && tab != _Tab.more) {
      return Workspace(
        key: ValueKey(profile.key),
        profile: profile,
        profiles: profiles!,
        tab: tab.name,
        select: (name) => select(_Tab.values.byName(name).index),
        play: (pack, run) => setState(() => playing = (pack, run)),
      );
    }
    final active = sessions.where((s) => !s.finished).firstOrNull;
    void inspect(Hand hand) => openRange(hand: hand);
    return switch (tab) {
      _Tab.train when active != null => Drill(
        session: active,
        busy: busy,
        inspect: inspect,
        onAnswer: (raised) => save((s) => s.answer(active, raised)),
        onNext: () => save(
          (s) => s.next(active),
          then: active.index + 1 == active.prompts.length ? _Tab.review : null,
        ),
      ),
      _Tab.review => Review(sessions: sessions, inspect: inspect),
      _Tab.more => ProfileDetails(statistics: () => select(_Tab.review.index)),
      _Tab.ranges => const SizedBox.shrink(), // Kept mounted below.
      _ => Home(
        key: ValueKey(tab),
        training: tab == _Tab.train,
        active: active,
        busy: busy,
        onStart: () => active != null
            ? select(_Tab.train.index)
            : save((s) => s.start(), then: _Tab.train),
        onReconstruct: () => openRange(reconstruct: true),
        onProfile: () => select(_Tab.more.index),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final gate = ref.watch(assessmentProvider);
    if (!gate.hasValue) {
      return Scaffold(
        body: Center(
          child: gate.hasError
              ? FilledButton(
                  onPressed: () => ref.invalidate(assessmentProvider),
                  child: const Text('Could not restore session. Retry'),
                )
              : const CircularProgressIndicator(),
        ),
      );
    }
    final current = playing ?? gate.asData?.value;
    if (current != null) {
      return StudyPlayer(
        key: ValueKey(current.$2.id),
        pack: current.$1,
        run: current.$2,
        store: ref.watch(storeProvider),
        onClose: () {
          ref.invalidate(runsProvider(current.$1.key));
          ref.invalidate(assessmentProvider);
          setState(() {
            playing = null;
            tab = _Tab.home;
          });
        },
      );
    }
    final builtIn =
        !(ref.watch(profilesProvider).asData?.value.any((p) => p.active) ??
            false);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final history = ref.watch(sessionsProvider);
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            if (wide)
              NavigationRail(
                selectedIndex: tab.index,
                labelType: NavigationRailLabelType.all,
                scrollable: true,
                onDestinationSelected: busy ? null : select,
                destinations: [
                  for (final entry in _Tab.values)
                    NavigationRailDestination(
                      icon: Icon(entry.icon),
                      label: Text(entry.label),
                    ),
                ],
              ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: IndexedStack(
                    sizing: StackFit.expand,
                    index: builtIn && tab == _Tab.ranges ? 1 : 0,
                    children: [
                      history.when(
                        data: page,
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (_, _) => Center(
                          child: FilledButton(
                            onPressed: () => ref.invalidate(sessionsProvider),
                            child: const Text('Could not load sessions. Retry'),
                          ),
                        ),
                      ),
                      if (builtIn) rangeEditor ?? const SizedBox.shrink(),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: tab.index,
              onDestinationSelected: busy ? null : select,
              destinations: [
                for (final entry in _Tab.values)
                  NavigationDestination(
                    icon: Icon(entry.icon),
                    label: entry.label,
                  ),
              ],
            ),
    );
  }
}
