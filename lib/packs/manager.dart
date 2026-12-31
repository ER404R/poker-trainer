/// Milestone 2 solution manager (spec §3, §7, §10): the installed profiles
/// plus the built-in demo, the import flow (pick → preview metadata, node
/// coverage, warnings, gaps and duplicate conflicts → confirm), manual
/// verification checklists with an evidence record, and the coverage grid.
///
/// Rules kept visible in the UI: imports land unverified and never activate
/// automatically; rollback is just selecting an older revision; the built-in
/// demo is activated with a null key; verification is manual cross-checking
/// only and never trusts a file's self-declared flags; the coverage grid
/// reports gaps explicitly instead of implying completeness.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../demo/model.dart' show kDemoPackId;
import 'betting.dart';
import 'catalog.dart';
import 'labels.dart';
import 'pack.dart';
import 'providers.dart';

/// Spec §3: seats dealt in and symmetric depths. Every listed combination is
/// targeted; missing ones are reported, never silently substituted.
const List<int> kManagerSeats = [4, 5, 6, 7, 8, 9];
const List<int> kManagerDepths = [100, 200];

/// Manual cross-checks required before a pack may be marked verified
/// (spec §7 verification requirements). Demo data is never eligible.
const List<String> kVerificationChecks = [
  'Source, export date and solver build are recorded',
  'Attribution and permitted use are recorded',
  'Calculation settings — sizes and flat-call limits — match the pack',
  'Postflop model and EV convention are documented',
  'Aggregate open percentage for every RFI position cross-checked against the source',
  'At least ten representative hand rows per tested node cross-checked, '
      'including mixed actions, raises and EVs where available',
  'Observed differences and rounding tolerances are recorded',
];

/// The built-in demo is not a stored catalog row (catalog.dart), so the
/// manager presents it from this fixed summary. It is synthetic data and is
/// never eligible for verification; activating it means a null key.
const Profile kDemoProfile = Profile(
  key: 'demo',
  id: kDemoPackId,
  digest: 'demo',
  tree: 'Synthetic RFI only',
  revision: 1,
  seatCount: 6,
  stackMbb: 100000,
  active: false,
  demo: true,
  verified: false,
  record: null,
  rake: {'percent': 0, 'capMbb': 0, 'rule': 'none', 'dropMbb': 0},
  coverage: {
    'RFI': ['CO'],
  },
);

/// Stable identity of a rake map for grouping and filtering, independent of
/// declaration order.
String managerRakeKey(Map<String, dynamic> rake) {
  final keys = rake.keys.toList()..sort();
  return keys.map((k) => '$k=${rake[k]}').join(',');
}

/// Compact rake label for the coverage grid's filter dropdown, where full
/// [rakeLabel] strings overflow narrow screens. The full label stays visible
/// on the profile tiles and in the selected-cell detail.
String managerRakeShortLabel(Map<String, dynamic> rake) {
  final percent = rake['percent'];
  final capMbb = rake['capMbb'];
  final noPercent = percent == null || percent == 0;
  final noCap = capMbb == null || capMbb == 0;
  if (noPercent && noCap) return 'No rake';
  return '$percent% · cap ${capMbb is int ? bb(capMbb) : '?'}';
}

/// The solution manager screen. Standalone Material 3 Scaffold; [pick] is the
/// injectable file picker (defaults to the parent-provided [pickPack], which
/// returns null on cancel and throws [FormatException] on invalid files).
class SolutionManager extends ConsumerStatefulWidget {
  const SolutionManager({super.key, this.pick});

  final Future<Pack?> Function()? pick;

  @override
  ConsumerState<SolutionManager> createState() => _SolutionManagerState();
}

class _SolutionManagerState extends ConsumerState<SolutionManager> {
  bool _busy = false;

  List<Profile> get _installed =>
      ref.read(profilesProvider).asData?.value ?? const [];

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      _notify('Something went wrong. Nothing was changed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Activate a profile (or roll back to an older revision by selecting it).
  /// The built-in demo is activated with a null key.
  Future<void> _activate(String? key) => _run(() async {
    await ref.read(catalogProvider).activate(key);
    ref.invalidate(profilesProvider);
  });

  /// Pick → preview → confirm. Nothing changes until the preview is confirmed,
  /// and a confirmed import lands unverified and inactive (spec §7).
  Future<void> _import() => _run(() async {
    Pack? pack;
    try {
      pack = await (widget.pick ?? pickPack)();
    } on FormatException catch (error) {
      _notify('Import rejected: ${error.message}');
      return;
    }
    if (pack == null) return; // Cancelled: leave everything untouched.
    if (!mounted) return;
    final picked = pack; // Promote out of the nullable local for the closure.
    await showDialog<void>(
      context: context,
      builder: (_) => _ImportPreviewDialog(pack: picked, installed: _installed),
    );
  });

  @override
  Widget build(BuildContext context) {
    final profiles = ref.watch(profilesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Solution manager')),
      body: SafeArea(
        child: profiles.when(
          data: _body,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: FilledButton(
              onPressed: () => ref.invalidate(profilesProvider),
              child: const Text('Could not load profiles. Retry'),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(List<Profile> profiles) {
    final active = profiles.where((p) => p.active).toList();
    final study = profiles.where((p) => !p.demo).toList();
    // The built-in demo occupies the activation slot whenever no stored
    // profile is active (catalog.dart: a null activation key resolves to it).
    final demoActive = active.isEmpty;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        _ActiveCard(active.isEmpty ? kDemoProfile : active.first),
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const ValueKey('import_pack'),
          onPressed: _busy ? null : _import,
          icon: const Icon(Icons.file_download_outlined),
          label: const Text('Import pack'),
        ),
        const SizedBox(height: 8),
        Text(
          'Import validates the file, previews metadata, coverage, warnings, '
          'gaps and duplicate conflicts, then asks before changing anything. '
          'Imports are stored unverified and never activate automatically.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        Text(
          'Installed profiles',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final profile in profiles)
          _ProfileTile(
            profile: profile,
            busy: _busy,
            onUse: _activate,
            onVerify: profile.demo
                ? null
                : (p) => showDialog<void>(
                    context: context,
                    builder: (_) => _VerifyDialog(profile: p),
                  ),
          ),
        _ProfileTile(
          profile: kDemoProfile,
          busy: _busy,
          active: demoActive,
          onUse: _activate,
          onVerify: null, // Demo data is never eligible for verification.
        ),
        const SizedBox(height: 24),
        _CoverageGrid(profiles: study, onImport: _import),
        const SizedBox(height: 12),
        Text(
          'The coverage grid counts installed study profiles only. The '
          'synthetic demo is not solver data and is excluded.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _ActiveCard extends StatelessWidget {
  const _ActiveCard(this.profile);

  final Profile profile;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Active profile',
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(color: colors.primary),
                  ),
                ),
                _StatusChip(profile.status),
              ],
            ),
            const SizedBox(height: 8),
            Text(profile.tree),
            Text(
              '${profile.seatCount}-max · ${bb(profile.stackMbb)} · '
              '${rakeLabel(profile.rake)}',
            ),
            if (profile.record != null && profile.record!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Evidence record: ${profile.record}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);

  /// 'Demo', 'Unverified' or 'Verified' (spec §7 data separation).
  final String status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      'Verified' => (colors.primary, colors.onPrimary),
      'Unverified' => (Colors.amber, Colors.black),
      _ => (colors.surfaceContainerHighest, colors.onSurfaceVariant),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(status, style: TextStyle(color: foreground, fontSize: 12)),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.profile,
    required this.busy,
    required this.onUse,
    required this.onVerify,
    this.active,
  });

  final Profile profile;
  final bool busy;
  final void Function(String? key) onUse;

  /// Null hides the verification entry point: demo data is never eligible.
  final void Function(Profile profile)? onVerify;

  /// Overrides the stored profile's active flag (the built-in demo is active
  /// exactly when no stored profile claims the activation slot).
  final bool? active;

  @override
  Widget build(BuildContext context) {
    final isActive = active ?? profile.active;
    final subtitle = StringBuffer()
      ..writeln(identical(profile, kDemoProfile) ? 'Built-in' : profile.id)
      ..write(
        '${profile.seatCount}-max · ${bb(profile.stackMbb)} · rev '
        '${profile.revision} · ${rakeLabel(profile.rake)}',
      );
    if (profile.demo) {
      subtitle.write(' · synthetic demo, not eligible for verification');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: ValueKey('profile_${profile.key}'),
          tileColor: Theme.of(context).colorScheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          isThreeLine: true,
          title: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [Text(profile.tree), _StatusChip(profile.status)],
          ),
          subtitle: Text(subtitle.toString()),
          trailing: isActive
              ? Icon(
                  Icons.check_circle,
                  key: ValueKey('active_${profile.key}'),
                  semanticLabel: 'Active profile',
                )
              : TextButton(
                  key: ValueKey('use_${profile.key}'),
                  // The built-in demo is activated with a null key.
                  onPressed: busy
                      ? null
                      : () => onUse(
                          identical(profile, kDemoProfile) ? null : profile.key,
                        ),
                  child: const Text('Use'),
                ),
        ),
        if (onVerify != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: ValueKey('verify_${profile.key}'),
              onPressed: busy ? null : () => onVerify!(profile),
              child: Text(
                profile.status == 'Verified'
                    ? 'Review verification record'
                    : 'Verification checklist',
              ),
            ),
          ),
      ],
    );
  }
}

/// Conflict state between a picked pack and the installed profiles
/// (spec §7: hash for deduplication, never overwrite a revision with
/// different content). Profiles are keyed `id@revision`, so matching is by
/// pack id and the revision decides duplicate, conflict or new revision.
/// [blocks] disables the confirm button.
({String message, bool blocks}) _conflict(Pack pack, List<Profile> installed) {
  final samePack = installed.where((p) => p.id == pack.id).toList();
  if (samePack.isEmpty) {
    return (message: 'No conflict with installed profiles.', blocks: false);
  }
  for (final profile in samePack) {
    if (profile.revision != pack.revision) continue;
    if (profile.digest == pack.digest) {
      return (
        message:
            'Duplicate: revision ${pack.revision} is already installed '
            'with identical content. Confirming re-registers it unchanged.',
        blocks: false,
      );
    }
    return (
      message:
          'Conflict: revision ${pack.revision} of this pack is installed '
          'with different content. Import is blocked; a revision is never '
          'overwritten with different content (spec §7).',
      blocks: true,
    );
  }
  return (
    message:
        'New revision ${pack.revision} of the installed pack '
        '"${samePack.first.tree}". Importing keeps the older revision '
        'selectable for rollback.',
    blocks: false,
  );
}

class _ImportPreviewDialog extends ConsumerStatefulWidget {
  const _ImportPreviewDialog({required this.pack, required this.installed});

  final Pack pack;
  final List<Profile> installed;

  @override
  ConsumerState<_ImportPreviewDialog> createState() =>
      _ImportPreviewDialogState();
}

class _ImportPreviewDialogState extends ConsumerState<_ImportPreviewDialog> {
  bool _busy = false;

  Future<void> _confirm() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(catalogProvider).install(widget.pack);
      ref.invalidate(profilesProvider);
      if (mounted) Navigator.pop(context);
      // Spec §7: imported as unverified; activation is a separate choice.
      _scaffoldNotify(
        widget.pack.demo ? 'Imported as demo. Choose Use to activate it.' : 'Imported as unverified. Choose Use to preview in Ranges and Preflop.',
      );
    } catch (_) {
      _scaffoldNotify('Import failed. Existing data is unchanged.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _scaffoldNotify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final conflict = _conflict(widget.pack, widget.installed);
    final byScenario = <String, List<Spot>>{};
    for (final node in widget.pack.nodes) {
      byScenario.putIfAbsent(node.state.scenario, () => <Spot>[]).add(node);
    }
    final source = widget.pack.source;
    return AlertDialog(
      title: const Text('Import preview'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _section('Metadata', [
              'Pack ${widget.pack.id} · revision ${widget.pack.revision}',
              '${widget.pack.seats.length}-max · ${bb(widget.pack.stackMbb)} · '
                  'Open to ${bb(widget.pack.openToMbb)}',
              'Tree: ${widget.pack.tree}',
              'Rake: ${rakeLabel({'percent': widget.pack.rake.percent, 'capMbb': widget.pack.rake.capMbb, 'rule': widget.pack.rake.rule, 'dropMbb': widget.pack.rake.dropMbb})}',
              'Declared precision: '
                  '${widget.pack.precisionBb == null ? 'not declared' : '${widget.pack.precisionBb} BB'}',
              if (source['name'] != null) 'Source: ${source['name']}',
              if (source['solverVersion'] != null)
                'Solver version: ${source['solverVersion']}',
              if (source['solverBuild'] != null)
                'Solver build: ${source['solverBuild']}',
              for (final field in [
                'attribution',
                'exportDate',
                'permittedUse',
                'postflopModel',
                'evConvention',
                'qualityNotes',
                'validationRecord',
              ])
                if (source[field] != null) '$field: ${source[field]}',
            ]),
            if (source['settings'] != null)
              ExpansionTile(
                title: const Text('Calculation settings'),
                tilePadding: EdgeInsets.zero,
                children: [Text('${source['settings']}')],
              ),
            _section('Node coverage', [
              for (final entry in byScenario.entries)
                '${entry.key}: ${entry.value.map((n) => n.actor).toSet().join(', ')} '
                    '(${entry.value.length} nodes, '
                    '${entry.value.fold<int>(0, (sum, n) => sum + n.actions.length)} actions, '
                    '${entry.value.fold<int>(0, (sum, n) => sum + n.hands.length)} hand rows)',
              if (byScenario.isEmpty) 'No nodes in this pack.',
            ]),
            _section('Warnings', [
              ...widget.pack.warnings,
              if (widget.pack.warnings.isEmpty) 'None reported.',
            ]),
            _section('Verification gaps', [
              ...widget.pack.verificationGaps,
              if (widget.pack.verificationGaps.isEmpty) 'None recorded.',
            ]),
            _section('Conflicts', [conflict.message]),
            Text(
              'Confirming stores this pack as unverified. Nothing is verified '
              'on import and no profile activates automatically.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('cancel_import'),
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm_import'),
          onPressed: _busy || conflict.blocks ? null : _confirm,
          child: Text(_busy ? 'Importing…' : 'Import'),
        ),
      ],
    );
  }

  Widget _section(String title, List<String> lines) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(line, style: Theme.of(context).textTheme.bodyMedium),
          ),
      ],
    );
  }
}

/// Manual verification checklist for one non-demo profile (spec §7). Every
/// check must be completed and an evidence record written before the record
/// button enables; verification calls the catalog explicitly, so nothing is
/// ever verified automatically.
class _VerifyDialog extends ConsumerStatefulWidget {
  const _VerifyDialog({required this.profile});

  final Profile profile;

  @override
  ConsumerState<_VerifyDialog> createState() => _VerifyDialogState();
}

class _VerifyDialogState extends ConsumerState<_VerifyDialog> {
  final Set<int> _checked = <int>{};
  final TextEditingController _record = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _record.dispose();
    super.dispose();
  }

  bool get _ready =>
      _checked.length == kVerificationChecks.length &&
      _record.text.trim().isNotEmpty;

  Future<void> _recordVerification() async {
    if (_busy || !_ready) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(catalogProvider)
          .verify(widget.profile.key, _record.text.trim());
      ref.invalidate(profilesProvider);
      if (mounted) Navigator.pop(context);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Verification record saved.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save the verification record.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    return AlertDialog(
      title: Text('Verify ${profile.tree}'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Manual cross-checks only (spec §7). The file\'s self-declared '
              'flags are never trusted. Demo data is not eligible.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (profile.record != null && profile.record!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Current evidence: ${profile.record}'),
            ],
            const SizedBox(height: 8),
            for (var i = 0; i < kVerificationChecks.length; i++)
              CheckboxListTile(
                key: ValueKey('check_$i'),
                value: _checked.contains(i),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(kVerificationChecks[i]),
                onChanged: _busy
                    ? null
                    : (checked) => setState(() {
                        if (checked == true) {
                          _checked.add(i);
                        } else {
                          _checked.remove(i);
                        }
                      }),
              ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('evidence'),
              controller: _record,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Evidence record',
                helperText:
                    'What was cross-checked against the source, the '
                    'differences found and the rounding tolerances used.',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('cancel_verify'),
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton(
          key: const ValueKey('record_verification'),
          onPressed: _busy || !_ready ? null : _recordVerification,
          child: Text(_busy ? 'Saving…' : 'Record verification'),
        ),
      ],
    );
  }
}

/// Coverage grid by seats × depth for the selected scenario, with rake
/// filtering (spec §3: report gaps explicitly, disable missing combinations
/// with a reason and an import shortcut, keep other profiles usable, and
/// never imply more than the data shows).
class _CoverageGrid extends ConsumerStatefulWidget {
  const _CoverageGrid({required this.profiles, required this.onImport});

  /// Installed study profiles only (demo excluded by the caller).
  final List<Profile> profiles;
  final VoidCallback onImport;

  @override
  ConsumerState<_CoverageGrid> createState() => _CoverageGridState();
}

class _CoverageGridState extends ConsumerState<_CoverageGrid> {
  String? _scenario;
  String? _rakeFilter;
  (int, int)? _selected;

  @override
  void initState() {
    super.initState();
    _scenario = scenarios.isEmpty ? null : scenarios.first;
  }

  List<Profile> _matching(int seats, int depth) {
    final scenario = _scenario;
    if (scenario == null) return const [];
    return widget.profiles.where((p) {
      // Grid depths are BB; profiles store stacks in Mbb (spec §7 units).
      if (p.seatCount != seats || p.stackMbb ~/ 1000 != depth) return false;
      final actors = p.coverage[scenario];
      if (actors == null || actors.isEmpty) return false;
      if (_rakeFilter != null && managerRakeKey(p.rake) != _rakeFilter) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final scenario = _scenario;
    final rakes = <String, String>{};
    for (final profile in widget.profiles) {
      rakes.putIfAbsent(
        managerRakeKey(profile.rake),
        () => managerRakeShortLabel(profile.rake),
      );
    }
    final covered = <(int, int)>[
      for (final seats in kManagerSeats)
        for (final depth in kManagerDepths)
          if (_matching(seats, depth).isNotEmpty) (seats, depth),
    ];
    final selected = _selected;
    final selectedMatches = selected == null
        ? const <Profile>[]
        : _matching(selected.$1, selected.$2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Coverage', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            if (scenario != null)
              SizedBox(
                width: 170,
                child: DropdownMenu<String>(
                  key: const ValueKey('scenario_select'),
                  initialSelection: scenario,
                  dropdownMenuEntries: [
                    for (final s in scenarios)
                      DropdownMenuEntry(value: s, label: s),
                  ],
                  onSelected: (value) => setState(() {
                    if (value != null) {
                      _scenario = value;
                      _selected = null;
                    }
                  }),
                ),
              ),
            SizedBox(
              width: 170,
              child: DropdownMenu<String?>(
                key: const ValueKey('rake_select'),
                initialSelection: _rakeFilter,
                dropdownMenuEntries: [
                  const DropdownMenuEntry<String?>(
                    value: null,
                    label: 'Any rake',
                  ),
                  for (final entry in rakes.entries)
                    DropdownMenuEntry<String?>(
                      value: entry.key,
                      label: entry.value,
                    ),
                ],
                onSelected: (value) => setState(() {
                  _rakeFilter = value;
                  _selected = null;
                }),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          scenario == null
              ? 'No scenarios are declared.'
              : 'Scenario "$scenario": ${covered.length} of '
                    '${kManagerSeats.length * kManagerDepths.length} seat × depth '
                    'combinations are covered by installed study profiles.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        // Hand-built grid (not DataTable): missing cells carry a reason plus
        // an import shortcut, so rows must size to their content.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const SizedBox(width: 70, child: Text('Seats')),
                  for (final depth in kManagerDepths)
                    SizedBox(
                      width: 170,
                      child: Text(
                        '$depth BB',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              for (final seats in kManagerSeats)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 70,
                        child: Text(
                          '$seats-max',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      for (final depth in kManagerDepths)
                        SizedBox(width: 170, child: _cell(seats, depth)),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (selected != null && selectedMatches.isNotEmpty) ...[
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${selected.$1}-max · ${selected.$2} BB · scenario "$scenario"',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final profile in selectedMatches)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${profile.tree} (rev ${profile.revision}, '
                        '${profile.status}) — actors: '
                        '${profile.coverage[scenario]?.join(', ') ?? '—'}',
                      ),
                    ),
                  Text(
                    'Covered for the selected scenario only; this is not a '
                    'claim of complete strategy data.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _cell(int seats, int depth) {
    final matches = _matching(seats, depth);
    if (matches.isEmpty) {
      // Missing combination: disabled with a specific reason and an import
      // shortcut (spec §3).
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Missing: no pack for $seats-max $depth BB',
            key: ValueKey('missing_${seats}x$depth'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          TextButton(
            key: ValueKey('import_shortcut_${seats}x$depth'),
            onPressed: widget.onImport,
            child: const Text('Import'),
          ),
        ],
      );
    }
    return TextButton(
      key: ValueKey('cell_${seats}x$depth'),
      onPressed: () => setState(() => _selected = (seats, depth)),
      child: Text('${matches.length} profile${matches.length == 1 ? '' : 's'}'),
    );
  }
}
