import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'home.dart';
import 'packs/pack.dart';
import 'packs/providers.dart';
import 'study/player.dart';
import 'study/providers.dart';
import 'study/types.dart';
import 'study/workspace.dart';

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
  (Pack, Run)? playing;

  @override
  void initState() {
    super.initState();
    _installBundledCharts();
  }

  /// First launch installs the bundled rake-free 6-max/100 BB charts and
  /// activates them, so the phone needs no file transfer and lands in the
  /// preview-only Workspace. Only an empty catalog is touched, so repeat
  /// launches are no-ops and never steal the user's active profile; a
  /// conflicting installed revision or any failure stays silent in the log.
  Future<void> _installBundledCharts() async {
    try {
      final raw = await rootBundle.loadString(
        'assets/bundled/gtopen-6-100-nfnd-0-0-r2.json',
      );
      final pack = validatePack(raw);
      final catalog = ref.read(catalogProvider);
      if ((await catalog.list()).isNotEmpty) return;
      await catalog.install(pack);
      await catalog.activate(pack.key);
      // The shell may already have cached the empty catalog: refresh the
      // profile list so the first launch shows the active profile instead
      // of the no-profile Home until relaunch.
      if (mounted) ref.invalidate(profilesProvider);
    } catch (error) {
      debugPrint('Bundled charts not installed: $error');
    }
  }

  void select(int index) => setState(() => tab = _Tab.values[index]);

  Widget page() {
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
    // No active profile: every tab except More lands on Home.
    return switch (tab) {
      _Tab.more => ProfileDetails(statistics: () => select(_Tab.review.index)),
      _ => Home(key: ValueKey(tab)),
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
    final wide = MediaQuery.sizeOf(context).width >= 700;
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            if (wide)
              NavigationRail(
                selectedIndex: tab.index,
                labelType: NavigationRailLabelType.all,
                scrollable: true,
                onDestinationSelected: select,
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
                  child: page(),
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
              onDestinationSelected: select,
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
