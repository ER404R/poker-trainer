import 'package:flutter/material.dart';

import 'demo/model.dart';

class Home extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = active;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      children: [
        Text(
          training ? 'Train' : 'Poker Trainer',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Offline demo • Synthetic data only',
          style: TextStyle(color: Colors.amber),
        ),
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
          'No verified solutions installed. These artificial frequencies are not poker advice. Demo scores stay out of personal statistics.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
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

class ProfileDetails extends StatelessWidget {
  const ProfileDetails({super.key});

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Demo profile', style: type.headlineMedium),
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
          '0% · 0 BB cap · No collection · No drop\nThis restricted tree does not represent a casino or a solver export. No other spots are installed.',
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
