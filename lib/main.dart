import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'design.dart';
import 'home.dart';
import 'packs/providers.dart';
import 'postflop/page.dart';
import 'study/library.dart';
import 'study/workspace.dart';

void main() {
  runApp(const ProviderScope(child: PokerTrainer()));
}

class PokerTrainer extends StatelessWidget {
  const PokerTrainer({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Poker Trainer',
      debugShowCheckedModeBanner: false,
      theme: trainerTheme(),
      home: const _Shell(),
    );
  }
}

enum _Tab {
  home('Home', Icons.home_outlined),
  train('Preflop', Icons.style_outlined),
  postflop('Postflop', Icons.filter_3_outlined),
  ranges('Ranges', Icons.grid_on_rounded),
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

  void select(int index) => setState(() => tab = _Tab.values[index]);

  /// Preflop and Ranges share the single bundled chart; the chart loads
  /// once through chartProvider (rootBundle + validatePack).
  Widget chartPage() => ref
      .watch(chartProvider)
      .when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: FilledButton(
            onPressed: () => ref.invalidate(chartProvider),
            child: const Text('Could not load the bundled chart. Retry'),
          ),
        ),
        data: (pack) => tab == _Tab.train
            ? Workspace(key: ValueKey(pack.key), pack: pack)
            : StudyLibrary(key: ValueKey(pack.key), pack: pack),
      );

  Widget page() {
    if (tab == _Tab.postflop) return const PostflopPage();
    if (tab == _Tab.more) {
      return const MorePage();
    }
    if (tab == _Tab.home) {
      return Home(
        key: ValueKey(tab),
        onStartDrill: () => select(_Tab.train.index),
      );
    }
    return chartPage();
  }

  @override
  Widget build(BuildContext context) {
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
