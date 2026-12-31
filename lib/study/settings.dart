import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../packs/providers.dart';
import 'providers.dart';
import 'types.dart';

/// Edit the same per-revision preferences as Train. A change here only
/// affects the next start, never a frozen session or an active timer.
class Settings extends ConsumerStatefulWidget {
  const Settings({super.key});
  @override
  ConsumerState<Settings> createState() => _SettingsState();
}

class _SettingsState extends ConsumerState<Settings> {
  late final Future<(String, Json)?> current = read();
  Future<(String, Json)?> read() async {
    final catalog = ref.read(catalogProvider);
    final store = ref.read(storeProvider);
    final active = (await catalog.list()).where((p) => p.active).firstOrNull;
    if (active == null || (!active.demo && !active.verified)) return null;
    final key = active.key;
    return (key, await store.setting('train:$key'));
  }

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
          final active = state.data;
          if (active == null) {
            return const Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'The quick demo has ten untimed prompts. Activate an exercise profile in Solution manager to change session defaults.',
              ),
            );
          }
          final (key, prefs) = active;
          return ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Text(key, style: Theme.of(context).textTheme.titleLarge),
              const Text(
                'Defaults for the next session. Train also saves your last selection.',
              ),
              const SizedBox(height: 16),
              const Text('Questions'),
              Wrap(
                spacing: 8,
                children: [
                  for (final n in [
                    10,
                    25,
                    50,
                    100,
                    if (prefs['mode'] != 'test') 0,
                  ])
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
                      .saveSetting('train:$key', prefs);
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
