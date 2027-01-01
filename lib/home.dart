import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'maths/glossary.dart';
import 'maths/page.dart';
import 'packs/labels.dart';
import 'packs/pack.dart';
import 'packs/providers.dart';
import 'study/lessons.dart';
import 'study/streak.dart';

/// One primary destination: setup for the single endless drill on the
/// Preflop tab. No saved runs to resume — nothing gates the button.
class Home extends ConsumerWidget {
  const Home({super.key, required this.onStartDrill});

  /// Primary CTA destination: the Preflop tab setup.
  final VoidCallback onStartDrill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final chart = ref.watch(chartProvider);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Poker Trainer', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 20),
        chart.when(
          loading: () => const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: CircularProgressIndicator(),
            ),
          ),
          error: (_, _) => Center(
            child: FilledButton(
              onPressed: () => ref.invalidate(chartProvider),
              child: const Text(
                'Could not load the bundled chart. Retry',
                key: ValueKey('chart-error'),
              ),
            ),
          ),
          data: (pack) {
            // The only saved state in the app: the streak. Demo packs carry
            // no personal statistics.
            final streak = ref.watch(streakProvider(pack.key));
            return Container(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                  colors: [colors.secondaryContainer, colors.surfaceContainer],
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Preflop',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Train opening ranges, 3-bets and responses.',
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      const _HoleCards(),
                    ],
                  ),
                  if (!pack.demo && streak.hasValue) ...[
                    const SizedBox(height: 12),
                    Row(
                      key: const ValueKey('home-streaks'),
                      children: [
                        const Icon(
                          Icons.local_fire_department,
                          size: 18,
                          color: Colors.amber,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Streak ${streak.requireValue.current} · '
                            'Best ${streak.requireValue.best}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: Colors.amber,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    key: const ValueKey('home-primary'),
                    icon: const Icon(Icons.play_arrow),
                    onPressed: onStartDrill,
                    label: const Text('Start a drill'),
                  ),
                  const SizedBox(height: 4),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => _showChartSheet(context, pack),
                      borderRadius: BorderRadius.circular(12),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                chartIdentity(pack),
                                key: const ValueKey('chart-info'),
                                style: theme.textTheme.bodyMedium,
                                textAlign: TextAlign.center,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.info_outline, size: 18),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 24),
        Text('Study tools', style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        const _MenuGroup(children: [MathsLink(), LessonLink()]),
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.lock_outline, color: colors.onSurfaceVariant, size: 16),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Offline · Saved on this device',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _HoleCards extends StatelessWidget {
  const _HoleCards();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: 86,
      height: 80,
      child: Stack(
        children: [
          for (final (i, face, color) in const [
            (0, 'K\n♥', Color(0xffb52340)),
            (1, 'A\n♠', Color(0xff101820)),
          ])
            Positioned(
              left: 6 + 30.0 * i,
              top: 5 + 6.0 * i,
              child: Transform.rotate(
                angle: i == 0 ? -0.22 : 0.18,
                child: Material(
                  color: const Color(0xfff1f5f9),
                  elevation: 3,
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 44,
                    height: 62,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Text(
                        face,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          height: 1,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: color,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _MenuGroup extends StatelessWidget {
  const _MenuGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: ListTileTheme.merge(
      iconColor: Theme.of(context).colorScheme.primary,
      child: Column(
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) const Divider(height: 1, indent: 56),
            child,
          ],
        ],
      ),
    ),
  );
}

/// The 'What's this chart?' sheet: the plain identity, the source
/// attribution and a link to the full glossary.
void _showChartSheet(BuildContext context, Pack pack) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (BuildContext sheetContext) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              "What's this chart?",
              key: const ValueKey('chart-sheet-title'),
              textAlign: TextAlign.center,
              style: Theme.of(sheetContext).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(chartIdentity(pack)),
                  if ('${pack.source['name'] ?? ''}'.isNotEmpty)
                    Text('Source: ${pack.source['name']}'),
                  if ('${pack.source['attribution'] ?? ''}'.isNotEmpty)
                    Text('Attribution: ${pack.source['attribution']}'),
                  const SizedBox(height: 4),
                  Text(
                    'Each chart covers a specific position and bet size. '
                    'Different stacks, stakes or opponents can change the best play.',
                    style: Theme.of(sheetContext).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: TextButton.icon(
                key: const ValueKey('chart-sheet-glossary'),
                onPressed: () {
                  Navigator.pop(sheetContext);
                  Navigator.push<void>(
                    context,
                    MaterialPageRoute<void>(builder: (_) => const Glossary()),
                  );
                },
                icon: const Icon(Icons.menu_book_outlined, size: 18),
                label: const Text('Open glossary'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The tools and one short inline explanation of how feedback works: no
/// help sheet, no Review, no Settings, no Backup.
class MorePage extends StatelessWidget {
  const MorePage({super.key});

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('More', style: type.headlineMedium),
        const SizedBox(height: 16),
        _MenuGroup(
          children: [
            const MathsLink(),
            const LessonLink(),
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: const Text('Glossary'),
              onTap: () => Navigator.push<void>(
                context,
                MaterialPageRoute<void>(builder: (_) => const Glossary()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('How feedback works', style: type.titleMedium),
                const SizedBox(height: 8),
                for (final line in [
                  'Ranges and drills drop actions below 20%. A 95/5 split '
                      'becomes 100/0.',
                  'Every action left in the mix counts as correct. The bars '
                      'show how often to play each one.',
                  'At 50/50, either action is equally good.',
                  'Only your current and best streaks are saved.',
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 4, right: 8),
                          child: Icon(Icons.circle, size: 6),
                        ),
                        Expanded(child: Text(line, style: type.bodySmall)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Streaks are saved on this device only. '
          'No account or internet required.',
        ),
      ],
    );
  }
}
