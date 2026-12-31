import 'package:flutter/material.dart';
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

  void select(int index) => setState(() => tab = _Tab.values[index]);

  Widget page() {
    if (tab == _Tab.more) {
      return ProfileDetails(statistics: () => select(_Tab.review.index));
    }
    if (tab == _Tab.home) return Home(key: ValueKey(tab));
    // Train, Ranges and Review all work on the single bundled chart; the
    // chart loads once through chartProvider (rootBundle + validatePack).
    return ref
        .watch(chartProvider)
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: FilledButton(
              onPressed: () => ref.invalidate(chartProvider),
              child: const Text('Could not load the bundled chart. Retry'),
            ),
          ),
          data: (pack) => Workspace(
            key: ValueKey(pack.key),
            pack: pack,
            tab: tab.name,
            select: (name) => select(_Tab.values.byName(name).index),
            play: (pack, run) => setState(() => playing = (pack, run)),
          ),
        );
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
