import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'backup/page.dart';
import 'maths/glossary.dart';
import 'maths/page.dart';
import 'packs/inspector.dart';
import 'packs/manager.dart';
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
  const Home({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalog = ref.watch(profilesProvider);
    final profiles = catalog.asData?.value;
    final activeProfile = profiles?.where((p) => p.active).firstOrNull;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      children: [
        Text(
          'Poker Trainer',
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
        const SizedBox(height: 16),
        ListTile(
          key: const ValueKey('manage'),
          leading: const Icon(Icons.file_upload_outlined),
          title: const Text('Import pack'),
          subtitle: Text(
            catalog.hasError
                ? 'Could not load catalog. Retry'
                : 'Open a solver JSON file. Coverage and profile management.',
          ),
          onTap: () => _manage(context),
        ),
        const MathsLink(),
        const LessonLink(),
        const SizedBox(height: 22),
        // Nothing verified: say so plainly and point at the way forward
        // instead of implying nothing is installed.
        if (profiles != null && !profiles.any((p) => p.verified)) ...[
          Text(
            profiles.isEmpty
                ? 'No profiles installed yet. Import a pack to start.'
                : 'No verified solutions yet. Installed packs preview '
                      'unscored until verified.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _manage(context),
              child: const Text('Open the solution manager'),
            ),
          ),
        ],
        Text(
          'Everything runs offline; charts and sessions stay on this device.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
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
        Text('How to read feedback', style: type.titleLarge),
        const SizedBox(height: 8),
        const Text(
          'Any action with a positive frequency is supported. A missing EV is unknown, not zero. The provisional near-tie tolerance is 0.01 BB.',
        ),
        const SizedBox(height: 20),
        const Text(
          'Sessions are saved on this device only. No account or internet required.',
        ),
      ],
    );
  }
}
