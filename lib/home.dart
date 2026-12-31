import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'backup/page.dart';
import 'maths/glossary.dart';
import 'maths/page.dart';
import 'packs/labels.dart';
import 'packs/providers.dart';
import 'study/lessons.dart';
import 'study/settings.dart';

class Home extends ConsumerWidget {
  const Home({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final chart = ref.watch(chartProvider);
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      children: [
        Text(
          'Poker Trainer',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 16),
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
          // One honest chart line: the single bundled chart set and its
          // honesty status. There is no import and no profile management.
          data: (pack) => Row(
            children: [
              Expanded(
                child: Text(
                  '${pack.id} · ${pack.seats.length}-max · '
                  '${bb(pack.stackMbb)} · ${rakeLabel(<String, dynamic>{'percent': pack.rake.percent, 'capMbb': pack.rake.capMbb, 'rule': pack.rake.rule, 'dropMbb': pack.rake.dropMbb})}',
                  key: const ValueKey('chart-info'),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.amber,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'Unverified',
                  key: ValueKey('chart-status'),
                  style: TextStyle(color: Colors.black, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        const MathsLink(),
        const LessonLink(),
        const SizedBox(height: 22),
        Text(
          'Bundled charts are unverified; previews stay unscored until a '
          'verified revision ships.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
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
          leading: const Icon(Icons.insights),
          title: const Text('Statistics & review'),
          subtitle: const Text('Sessions and evidence for the bundled chart'),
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
