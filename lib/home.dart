import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'backup/page.dart';
import 'demo/fixture.dart';
import 'demo/model.dart';
import 'maths/glossary.dart';
import 'maths/page.dart';
import 'packs/inspector.dart';
import 'packs/manager.dart';
import 'packs/pack.dart';
import 'packs/providers.dart';
import 'study/lessons.dart';
import 'study/settings.dart';

void _manage(BuildContext context) {
  Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => const SolutionManager()),
  );
}

class Home extends ConsumerWidget {
  const Home({
    super.key,
    required this.training,
    required this.active,
    required this.busy,
    required this.onStart,
    required this.onReconstruct,
    required this.onProfile,
  });

  final bool training;
  final Session? active;
  final bool busy;
  final VoidCallback onStart;
  final VoidCallback onReconstruct;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalog = ref.watch(profilesProvider);
    final profiles = catalog.asData?.value;
    final activeProfile = profiles?.where((p) => p.active).firstOrNull;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = active;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      children: [
        Text(
          training ? 'Preflop' : 'Poker Trainer',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        if (activeProfile != null)
          Card(
            child: ListTile(
              title: Text('${activeProfile.status} · ${activeProfile.key}'),
              subtitle: Text(
                '${activeProfile.seatCount}-max · ${activeProfile.stackMbb ~/ 1000} BB · 3 BB open\n${activeProfile.tree}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => ProfileInspector(activeProfile),
                ),
              ),
            ),
          ),
        const Text(
          'Offline demo • Synthetic data only',
          style: TextStyle(color: Colors.amber),
        ),
        if (training) ...[
          const SizedBox(height: 16),
          const _Examples(preflop: true),
          ListTile(
            leading: const Icon(Icons.file_upload_outlined),
            title: const Text('Open a local profile'),
            subtitle: const Text('Import a preflop file or switch profiles.'),
            onTap: () => _manage(context),
          ),
        ],
        const SizedBox(height: 24),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '6-max  •  100 BB  •  Open to 3 BB',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.primary,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'First in from the cutoff',
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Fold or raise after UTG and HJ fold. See the reference split after each decision.',
                ),
                const SizedBox(height: 20),
                if (current != null) ...[
                  LinearProgressIndicator(
                    value: current.answers.length / current.prompts.length,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${current.answers.length} of ${current.prompts.length} answered',
                  ),
                  const SizedBox(height: 12),
                ],
                FilledButton.icon(
                  key: const ValueKey('start'),
                  onPressed: busy ? null : onStart,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(
                    current == null ? 'Start demo · 10 hands' : 'Continue demo',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        ListTile(
          key: const ValueKey('reconstruct'),
          tileColor: colors.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
          leading: Icon(Icons.grid_on_rounded, color: colors.primary),
          title: const Text('Reconstruct range'),
          subtitle: const Text('Draw all 169 hands from memory.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: busy ? null : onReconstruct,
        ),
        const SizedBox(height: 22),
        Text(
          '${profiles != null && !profiles.any((p) => p.verified) ? 'No verified solutions installed. ' : ''}These artificial frequencies are not poker advice. Demo scores stay out of personal statistics.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        if (!training)
          ListTile(
            key: const ValueKey('manage'),
            leading: const Icon(Icons.file_upload_outlined),
            title: const Text('Import solutions'),
            subtitle: Text(
              catalog.hasError
                  ? 'Could not load catalog. Retry'
                  : 'Coverage and profile management',
            ),
            onTap: () => _manage(context),
          ),
        if (!training) ...[
          const _Examples(),
          const MathsLink(),
          const LessonLink(),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: busy ? null : onProfile,
            child: const Text('View demo profile'),
          ),
        ),
      ],
    );
  }
}

class _Examples extends ConsumerStatefulWidget {
  const _Examples({this.preflop = false});
  final bool preflop;
  @override
  ConsumerState<_Examples> createState() => _ExamplesState();
}

class _ExamplesState extends ConsumerState<_Examples> {
  bool saving = false;

  Future<void> install() async {
    final catalog = ref.read(catalogProvider);
    setState(() => saving = true);
    try {
      final packs = await Isolate.run(
        () => [
          for (final depth in [100, 200])
            validatePack(syntheticPack(depth: depth)),
        ],
      );
      for (final pack in packs) {
        await catalog.install(pack);
      }
      await catalog.activate(packs.first.key);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not install examples: $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => saving = false);
        ref.invalidate(profilesProvider);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('examples'),
    leading: saving
        ? const CircularProgressIndicator()
        : const Icon(Icons.science_outlined),
    title: Text(
      widget.preflop ? 'Try all positions · demo' : 'Try all exercises · demo',
    ),
    subtitle: Text(
      widget.preflop
          ? 'Opening ranges, 3-bets and facing a 3-bet. Install synthetic examples and start at 6-max, 100 BB.'
          : 'Install synthetic 6-max 100 & 200 BB profiles and switch to 100 BB. No solver data.',
    ),
    onTap: saving ? null : install,
  );
}

class ProfileDetails extends StatelessWidget {
  const ProfileDetails({super.key, required this.statistics});
  final VoidCallback statistics;

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('More', style: type.headlineMedium),
        ListTile(
          leading: const Icon(Icons.inventory_2_outlined),
          title: const Text('Solution manager'),
          subtitle: const Text('Import · Coverage · Switch profile'),
          onTap: () => _manage(context),
        ),
        ListTile(
          leading: const Icon(Icons.insights),
          title: const Text('Statistics & review'),
          subtitle: const Text('Sessions and evidence for the current profile'),
          onTap: statistics,
        ),
        const MathsLink(),
        const LessonLink(),
        ListTile(
          leading: const Icon(Icons.menu_book_outlined),
          title: const Text('Glossary'),
          onTap: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const Glossary()),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.settings_outlined),
          title: const Text('Settings'),
          onTap: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const Settings()),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.save_outlined),
          title: const Text('Backup & restore'),
          onTap: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const BackupPage()),
          ),
        ),
        const Divider(),
        Text('Demo profile', style: type.titleLarge),
        const SizedBox(height: 12),
        const Text(
          'Synthetic • Not for study',
          style: TextStyle(color: Colors.amber),
        ),
        const SizedBox(height: 24),
        Text('6-max NLHE cash', style: type.titleLarge),
        const SizedBox(height: 8),
        const Text(
          '100 BB each · 0.5 / 1 BB blinds · No ante\nUTG and HJ fold. CO can fold or raise to 3 BB. BTN, SB and BB still have to act.',
        ),
        const SizedBox(height: 20),
        Text('No rake · Demo only', style: type.titleLarge),
        const SizedBox(height: 8),
        const Text(
          '0% · 0 BB cap · No collection · No drop\nThis restricted tree does not represent a casino or a solver export.',
        ),
        const SizedBox(height: 20),
        Text('How to read feedback', style: type.titleLarge),
        const SizedBox(height: 8),
        const Text(
          'Any action with a positive frequency is supported. A missing EV is unknown, not zero. The provisional near-tie tolerance is 0.01 BB.',
        ),
        const SizedBox(height: 20),
        const Text(
          'Demo sessions are saved on this device only. No account or internet required.',
        ),
      ],
    );
  }
}
