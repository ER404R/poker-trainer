import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../packs/labels.dart' show chartIdentity;
import '../packs/pack.dart';
import '../packs/providers.dart';
import 'providers.dart';
import 'types.dart';

/// Edit the same per-chart preferences as Preflop. A change here only
/// affects the next start, never a frozen session or an active timer. The
/// whole settings map round-trips, including the setup tile's open state.
class Settings extends ConsumerStatefulWidget {
  const Settings({super.key});
  @override
  ConsumerState<Settings> createState() => _SettingsState();
}

class _SettingsState extends ConsumerState<Settings> {
  late Future<(Pack, Json)> current = read();
  Future<(Pack, Json)> read() async {
    final pack = await ref.read(chartProvider.future);
    final prefs = await ref.read(storeProvider).setting('train:${pack.key}');
    if (_assessment(prefs) && prefs['count'] == 0) prefs['count'] = 10;
    return (pack, prefs);
  }

  bool _assessment(Json prefs) =>
      Mode.values.any((mode) => mode.name == prefs['mode'] && mode.assessment);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: SafeArea(
      child: FutureBuilder(
        future: current,
        builder: (_, state) {
          if (state.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (state.hasError) {
            return Center(
              child: OutlinedButton(
                onPressed: () {
                  ref.invalidate(chartProvider);
                  setState(() => current = read());
                },
                child: const Text('Could not load settings. Retry'),
              ),
            );
          }
          final (pack, prefs) = state.requireData;
          return ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Text(
                chartIdentity(pack),
                key: const ValueKey('settings-identity'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const Text(
                'Preflop remembers your last scored session. Practice doesn’t change these defaults.',
              ),
              const SizedBox(height: 16),
              const Text('Questions'),
              Wrap(
                spacing: 8,
                children: [
                  for (final n in [10, 25, 50, 100, if (!_assessment(prefs)) 0])
                    ChoiceChip(
                      label: Text(n == 0 ? 'Unlimited' : '$n'),
                      selected: (prefs['count'] ?? 10) == n,
                      onSelected: (_) => setState(() => prefs['count'] = n),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              const Text('Timer per hand'),
              Wrap(
                spacing: 8,
                children: [
                  for (final n in [0, 5, 10, 20, 30, 60])
                    ChoiceChip(
                      label: Text(n == 0 ? 'Off' : '$n s'),
                      selected: (prefs['seconds'] ?? 0) == n,
                      onSelected: (_) => setState(() => prefs['seconds'] = n),
                    ),
                ],
              ),
              SwitchListTile(
                title: const Text('Exclude pure hands'),
                value: prefs['excludeObvious'] ?? false,
                onChanged: (v) => setState(() => prefs['excludeObvious'] = v),
              ),
              FilledButton(
                onPressed: () async {
                  await ref
                      .read(storeProvider)
                      .saveSetting('train:${pack.key}', prefs);
                  if (context.mounted) Navigator.pop(context);
                },
                child: const Text('Save defaults'),
              ),
              TextButton(
                onPressed: () => setState(prefs.clear),
                child: const Text('Reset filters and defaults'),
              ),
            ],
          );
        },
      ),
    ),
  );
}
