import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'catalog.dart';
import 'labels.dart';
import 'pack.dart';
import 'providers.dart';

/// Read-only access to the actual imported rows, including missing and
/// unreachable data. This is separate from training and cannot record scores.
class ProfileInspector extends ConsumerStatefulWidget {
  const ProfileInspector(this.profile, {super.key});
  final Profile profile;

  @override
  ConsumerState<ProfileInspector> createState() => _ProfileInspectorState();
}

class _ProfileInspectorState extends ConsumerState<ProfileInspector> {
  late final data = ref.read(catalogProvider).load(widget.profile.key);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('${widget.profile.status} · ${widget.profile.key}'),
    ),
    body: SafeArea(
      child: FutureBuilder(
        future: data,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('Cannot load revision.'));
          }
          final pack = snapshot.data;
          if (pack == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: pack.nodes.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${pack.seats.length}-max · ${bb(pack.stackMbb)} · Open to 3 BB',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(rakeLabel(widget.profile.rake)),
                    Text(pack.tree),
                    if (!widget.profile.verified)
                      const Text(
                        'Preview only · Not verified for study',
                        style: TextStyle(color: Colors.amber),
                      ),
                    const Divider(),
                  ],
                );
              }
              final spot = pack.nodes[i - 1];
              return ListTile(
                title: Text('${spot.actor} · ${spot.state.scenario}'),
                subtitle: Text(
                  '${spot.id} · ${spot.hands.length}/169 rows\n${[for (final i in spot.actions.asMap().keys) choiceLabel(spot, i, pack.stackMbb)].join(' · ')}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SpotRows(widget.profile, spot),
                  ),
                ),
              );
            },
          );
        },
      ),
    ),
  );
}

class SpotRows extends StatelessWidget {
  const SpotRows(this.profile, this.spot, {super.key});
  final Profile profile;
  final Spot spot;

  @override
  Widget build(BuildContext context) {
    final names = spot.hands.keys.toList();
    return Scaffold(
      appBar: AppBar(title: Text('${profile.status} · ${spot.id}')),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: names.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              final state = spot.state;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${profile.key} · ${spot.actor} · ${state.scenario}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    spot.history
                        .map((s) => '${s.$1} ${actionLabel((s.$2, s.$3))}')
                        .join(' → '),
                  ),
                  Text(
                    'Pot ${bb(state.potMbb)} · ${bb(state.callMbb)} to call',
                  ),
                  Text('To act: ${state.pending.join(' · ')}'),
                  if (aggregateOpen(spot) case final frequency?)
                    Text('Opens ${percentage(frequency)} · 1,326 combos'),
                  if (names.length < 169)
                    Text(
                      'Partial · ${169 - names.length} missing classes, not folds',
                    ),
                ],
              );
            }
            final hand = names[index - 1];
            final row = spot.hands[hand]!;
            return Card(
              child: ListTile(
                title: Text(hand),
                subtitle: Text(
                  !row.reachable
                      ? 'Unreachable'
                      : [
                          for (final i in spot.actions.asMap().keys)
                            '${choiceLabel(spot, i, profile.stackMbb)}: ${percentage(row.p[i])}${row.evBb == null ? '' : ' · EV ${row.evBb![i]} BB'}',
                          if (row.evBb == null) 'EV unavailable',
                          'Reach: ${row.reach == null ? 'unknown' : percentage(row.reach!)}',
                        ].join('\n'),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
