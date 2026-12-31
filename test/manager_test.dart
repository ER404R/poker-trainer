import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_trainer/packs/betting.dart';
import 'package:poker_trainer/packs/catalog.dart';
import 'package:poker_trainer/packs/manager.dart';
import 'package:poker_trainer/packs/pack.dart';
import 'package:poker_trainer/packs/providers.dart';

/// In-memory [Catalog] for widget tests: the same lifecycle as the real
/// catalog (install lands unverified and inactive, activate switches the
/// single slot, verify records evidence) without a database.
class _MemoryCatalog implements Catalog {
  _MemoryCatalog(Iterable<Profile> profiles) : _profiles = List.of(profiles);

  final List<Profile> _profiles;

  /// Every activation, in order; null key recorded as 'null'.
  final List<String> activations = [];

  /// Every (key, record) verification pair, in order.
  final List<(String, String)> verifications = [];
  int installs = 0;

  static Profile _copy(
    Profile p, {
    bool? active,
    bool? verified,
    String? record,
  }) => Profile(
    key: p.key,
    id: p.id,
    digest: p.digest,
    tree: p.tree,
    revision: p.revision,
    seatCount: p.seatCount,
    stackMbb: p.stackMbb,
    active: active ?? p.active,
    demo: p.demo,
    verified: verified ?? p.verified,
    record: record ?? p.record,
    rake: p.rake,
    coverage: p.coverage,
  );

  @override
  Future<List<Profile>> list() async => List.of(_profiles);

  @override
  Future<void> install(Pack pack) async {
    installs++;
    // Mirrors catalog.dart: stored unverified, never auto-active, coverage
    // from reachable nodes only.
    final coverage = <String, List<String>>{};
    for (final spot in pack.nodes) {
      if (!spot.hands.values.any((s) => s.reachable)) continue;
      final actors = coverage.putIfAbsent(spot.state.scenario, () => []);
      if (!actors.contains(spot.actor)) actors.add(spot.actor);
    }
    _profiles.add(
      Profile(
        key: pack.key,
        id: pack.id,
        digest: pack.digest,
        tree: pack.tree,
        revision: pack.revision,
        seatCount: pack.seats.length,
        stackMbb: pack.stackMbb,
        active: false,
        demo: pack.demo,
        verified: false,
        record: null,
        rake: {
          'percent': pack.rake.percent,
          'capMbb': pack.rake.capMbb,
          'rule': pack.rake.rule,
          'dropMbb': pack.rake.dropMbb,
        },
        coverage: coverage,
      ),
    );
  }

  @override
  Future<Pack> load(String key) async => throw UnimplementedError();

  @override
  Future<void> activate(String? key) async {
    activations.add(key ?? 'null');
    for (var i = 0; i < _profiles.length; i++) {
      final p = _profiles[i];
      _profiles[i] = _copy(p, active: key != null && p.key == key);
    }
  }

  @override
  Future<void> verify(String key, String record) async {
    verifications.add((key, record));
    for (var i = 0; i < _profiles.length; i++) {
      final p = _profiles[i];
      if (p.key == key) {
        _profiles[i] = _copy(p, verified: true, record: record);
      }
    }
  }
}

Profile _profile({
  required String key,
  String id = 'p',
  String digest = 'd',
  String tree = 'Tree',
  int revision = 1,
  int seatCount = 6,
  int stackMbb = 100000,
  bool active = false,
  bool demo = false,
  bool verified = false,
  String? record,
  Map<String, dynamic>? rake,
  Map<String, List<String>>? coverage,
}) => Profile(
  key: key,
  id: id,
  digest: digest,
  tree: tree,
  revision: revision,
  seatCount: seatCount,
  stackMbb: stackMbb,
  active: active,
  demo: demo,
  verified: verified,
  record: record,
  rake: rake ?? {'percent': 0, 'capMbb': 0, 'rule': 'none', 'dropMbb': 0},
  coverage: coverage ?? const {},
);

Pack _pack({
  required String id,
  int revision = 1,
  String digest = 'digest',
  bool demo = false,
  int seatCount = 6,
  int stackMbb = 100000,
  List<Spot> nodes = const [],
  List<String> warnings = const [],
  List<String> gaps = const [],
}) => Pack(
  raw: '{}',
  digest: digest,
  id: id,
  revision: revision,
  demo: demo,
  status: demo ? 'demo' : 'unverified',
  tree: 'Test tree',
  seats: seatsFor(seatCount),
  stackMbb: stackMbb,
  blindsMbb: const [500, 1000],
  anteMbb: 0,
  openToMbb: 3000,
  rake: const Rake(percent: 0, capMbb: 0, rule: 'none', dropMbb: 0),
  source: const {'name': 'test'},
  precisionBb: null,
  nodes: nodes,
  warnings: warnings,
  verificationGaps: gaps,
);

Spot _spot({
  required String actor,
  required String scenario,
  String id = 'n',
  bool reachable = true,
}) => Spot(
  id: id,
  actor: actor,
  history: const [],
  actions: const [('fold', null)],
  hands: {
    'AA': Strategy(
      p: reachable ? const [1.0] : const [],
      evBb: null,
      reach: reachable ? 1 : 0,
      reachable: reachable,
    ),
  },
  state: BettingState(
    actor: actor,
    contributions: {for (final s in seatsFor(6)) s: 0},
    folded: const {},
    pending: [actor],
    potMbb: 1500,
    callMbb: 0,
    lastRaiseMbb: 0,
    scenario: scenario,
  ),
);

Future<void> _pump(
  WidgetTester tester,
  _MemoryCatalog catalog, {
  Future<Pack?> Function()? pick,
  Size size = const Size(412, 915),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [catalogProvider.overrideWithValue(catalog)],
      child: MaterialApp(home: SolutionManager(pick: pick ?? () async => null)),
    ),
  );
  await tester.pumpAndSettle();
}

/// Scrolls [finder] into view inside [scrollable] (the page ListView's own
/// Scrollable by default), then taps it. The manager is a tall ListView plus
/// nested scrollables (grid, dropdown menus), so the scrollable must be
/// named and `.first` picks the shallowest match.
Future<void> _tap(
  WidgetTester tester,
  Finder finder, {
  Finder? scrollable,
}) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable:
        scrollable ??
        find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
    maxScrolls: 40,
  );
  // Let any ensureVisible animation finish before computing the tap point.
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The scrollable inside an open AlertDialog, for tapping items below the
/// dialog fold.
Finder _dialogScrollable() => find
    .descendant(of: find.byType(AlertDialog), matching: find.byType(Scrollable))
    .first;

/// Scrolls the page ListView until [finder] is built and visible, for
/// asserting on widgets far down the solution manager.
Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first,
    maxScrolls: 40,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists installed profiles with statuses', (tester) async {
    final catalog = _MemoryCatalog([
      _profile(key: 'alpha@1', tree: 'Alpha', active: true),
      _profile(key: 'beta@1', tree: 'Beta', verified: true, record: 'ok'),
    ]);
    await _pump(tester, catalog);
    // Installed profiles are listed with distinct statuses.
    expect(find.text('Alpha'), findsWidgets); // tile plus active card
    expect(find.text('Beta'), findsOneWidget);
    expect(find.textContaining('Unverified'), findsWidgets);
    expect(find.textContaining('Verified'), findsWidgets);
    // No built-in demo entry point remains.
    expect(find.byKey(const ValueKey('use_demo')), findsNothing);
    expect(find.byKey(const ValueKey('profile_demo')), findsNothing);
    // Selecting another profile activates it.
    await _tap(tester, find.byKey(const ValueKey('use_beta@1')));
    expect(catalog.activations, ['beta@1']);
    expect(find.byKey(const ValueKey('active_beta@1')), findsOneWidget);
    // The previous profile can be above the ListView's cache after activation.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('use_alpha@1')),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('use_alpha@1')), findsOneWidget);
  });

  testWidgets('rollback is selecting the older revision', (tester) async {
    final catalog = _MemoryCatalog([
      _profile(key: 'p@2', tree: 'Pack p rev 2', revision: 2, active: true),
      _profile(key: 'p@1', tree: 'Pack p rev 1', revision: 1),
    ]);
    await _pump(tester, catalog);
    expect(find.byKey(const ValueKey('active_p@2')), findsOneWidget);
    // Selecting the older revision rolls the active profile back.
    await _tap(tester, find.byKey(const ValueKey('use_p@1')));
    expect(catalog.activations, ['p@1']);
    expect(find.byKey(const ValueKey('active_p@1')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('use_p@2')),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('use_p@2')), findsOneWidget);
  });

  testWidgets('import previews metadata, coverage, warnings and gaps, then '
      'installs unverified without activating or verifying', (tester) async {
    final catalog = _MemoryCatalog([]);
    final pack = _pack(
      id: 'test-1',
      digest: 'digest',
      nodes: [
        _spot(actor: 'CO', scenario: 'RFI'),
        _spot(actor: 'BTN', scenario: 'Facing open', id: 'n2'),
      ],
      warnings: ['Missing EVs on some rows'],
      gaps: ['source/exportDate missing (required for verified status)'],
    );
    await _pump(tester, catalog, pick: () async => pack);
    await _tap(tester, find.byKey(const ValueKey('import_pack')));
    expect(find.text('Import preview'), findsOneWidget);
    expect(find.textContaining('Pack test-1 · revision 1'), findsOneWidget);
    expect(
      find.textContaining('6-max · 100 BB · Open to 3 BB'),
      findsOneWidget,
    );
    expect(find.textContaining('RFI: CO'), findsOneWidget);
    expect(find.textContaining('Facing open: BTN'), findsOneWidget);
    expect(find.textContaining('Missing EVs on some rows'), findsOneWidget);
    expect(find.textContaining('source/exportDate missing'), findsOneWidget);
    expect(
      find.textContaining('No conflict with installed profiles.'),
      findsOneWidget,
    );
    final confirm = find.byKey(const ValueKey('confirm_import'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    // One install, no activation, no verification (spec §7: never automatic).
    expect(catalog.installs, 1);
    expect(catalog.activations, isEmpty);
    expect(catalog.verifications, isEmpty);
    expect(find.text('Import preview'), findsNothing);
    expect(find.textContaining('Imported as unverified'), findsOneWidget);
    expect(find.textContaining('Unverified'), findsWidgets);
    expect(find.byKey(const ValueKey('use_test-1@1')), findsOneWidget);
  });

  testWidgets('cancelling the picker leaves everything unchanged', (
    tester,
  ) async {
    final catalog = _MemoryCatalog([
      _profile(key: 'alpha@1', tree: 'Alpha', active: true),
    ]);
    await _pump(tester, catalog, pick: () async => null);
    await _tap(tester, find.byKey(const ValueKey('import_pack')));
    expect(catalog.installs, 0);
    expect(find.text('Import preview'), findsNothing);
    expect(find.text('Alpha'), findsWidgets);
  });

  testWidgets('a rejected file is reported and nothing is imported', (
    tester,
  ) async {
    final catalog = _MemoryCatalog([]);
    await _pump(
      tester,
      catalog,
      pick: () async {
        throw const FormatException('nodes/0: illegal bet');
      },
    );
    await _tap(tester, find.byKey(const ValueKey('import_pack')));
    expect(
      find.textContaining('Import rejected: nodes/0: illegal bet'),
      findsOneWidget,
    );
    expect(catalog.installs, 0);
    expect(find.text('Import preview'), findsNothing);
  });

  testWidgets('a duplicate pack is flagged and may be re-confirmed', (
    tester,
  ) async {
    final catalog = _MemoryCatalog([
      _profile(
        key: 'test-1@1',
        id: 'test-1',
        tree: 'Test tree',
        digest: 'same',
      ),
    ]);
    await _pump(
      tester,
      catalog,
      pick: () async => _pack(id: 'test-1', digest: 'same'),
    );
    await _tap(tester, find.byKey(const ValueKey('import_pack')));
    expect(find.textContaining('Duplicate:'), findsOneWidget);
    final confirm = find.byKey(const ValueKey('confirm_import'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
  });

  testWidgets('a conflicting revision blocks the import', (tester) async {
    final catalog = _MemoryCatalog([
      _profile(key: 'test-1@1', id: 'test-1', tree: 'Test tree', digest: 'old'),
    ]);
    await _pump(
      tester,
      catalog,
      pick: () async => _pack(id: 'test-1', digest: 'new'),
    );
    await _tap(tester, find.byKey(const ValueKey('import_pack')));
    expect(find.textContaining('Conflict:'), findsOneWidget);
    final confirm = find.byKey(const ValueKey('confirm_import'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(confirm, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(catalog.installs, 0);
  });

  testWidgets('a new revision of an installed pack is allowed and labelled', (
    tester,
  ) async {
    final catalog = _MemoryCatalog([
      _profile(key: 'test-1@1', id: 'test-1', tree: 'Test tree', digest: 'old'),
    ]);
    await _pump(
      tester,
      catalog,
      pick: () async => _pack(id: 'test-1', revision: 2, digest: 'new'),
    );
    await _tap(tester, find.byKey(const ValueKey('import_pack')));
    expect(find.textContaining('New revision 2'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('confirm_import')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('verification is manual, gated on every check plus evidence, '
      'and demo data is not eligible', (tester) async {
    final catalog = _MemoryCatalog([
      _profile(key: 'alpha@1', tree: 'Alpha', active: true),
      _profile(key: 'synthetic@1', tree: 'Synthetic', demo: true),
    ]);
    await _pump(tester, catalog);
    // A demo profile has no verification entry point.
    expect(find.byKey(const ValueKey('verify_synthetic@1')), findsNothing);
    await _tap(tester, find.byKey(const ValueKey('verify_alpha@1')));
    final record = find.byKey(const ValueKey('record_verification'));
    expect(tester.widget<FilledButton>(record).onPressed, isNull);
    // Checking every item is not enough without an evidence record.
    for (var i = 0; i < kVerificationChecks.length; i++) {
      await _tap(
        tester,
        find.byKey(ValueKey('check_$i')),
        scrollable: _dialogScrollable(),
      );
    }
    expect(tester.widget<FilledButton>(record).onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('evidence')),
      'Compared 12 rows against the source; tolerance 0.01 BB.',
    );
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(record).onPressed, isNotNull);
    await _tap(tester, record, scrollable: _dialogScrollable());
    expect(catalog.verifications, [
      ('alpha@1', 'Compared 12 rows against the source; tolerance 0.01 BB.'),
    ]);
    expect(find.text('Verify Alpha'), findsNothing);
    expect(find.textContaining('Verified'), findsWidgets);
  });

  testWidgets('coverage grid shows covered cells, missing reasons, rake and '
      'scenario filters and an import shortcut', (tester) async {
    var picked = 0;
    final catalog = _MemoryCatalog([
      _profile(
        key: 'g1@1',
        tree: 'Grid one',
        coverage: const {
          'RFI': ['CO', 'BTN'],
        },
      ),
      _profile(
        key: 'g2@1',
        tree: 'Grid two',
        coverage: const {
          'RFI': ['BB'],
        },
        rake: const {
          'percent': 10,
          'capMbb': 2000,
          'rule': 'capped',
          'dropMbb': 0,
        },
      ),
    ]);
    await _pump(
      tester,
      catalog,
      pick: () async {
        picked++;
        return null;
      },
    );
    // Two profiles cover 6-max 100 BB for the default scenario (RFI).
    await _scrollTo(tester, find.text('Coverage'));
    expect(find.textContaining('1 of 12'), findsOneWidget);
    // Coverage copy: installed study profiles only, no demo claims.
    await _scrollTo(
      tester,
      find.textContaining('counts installed study profiles only'),
    );
    expect(
      find.text('The coverage grid counts installed study profiles only.'),
      findsOneWidget,
    );
    expect(find.textContaining('synthetic demo'), findsNothing);
    await _tap(tester, find.byKey(const ValueKey('cell_6x100')));
    await _scrollTo(tester, find.textContaining('actors: CO, BTN'));
    expect(find.textContaining('actors: CO, BTN'), findsOneWidget);
    expect(find.textContaining('actors: BB'), findsOneWidget);
    // No misleading completeness claim.
    expect(
      find.textContaining('not a claim of complete strategy data'),
      findsOneWidget,
    );
    // Rake filter narrows the selection to one profile.
    await _tap(tester, find.byKey(const ValueKey('rake_select')));
    await tester.tap(find.text('10% · cap 2 BB').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('1 profile'), findsOneWidget);
    // Missing combination: disabled with a reason and an import shortcut.
    await _tap(tester, find.byKey(const ValueKey('import_shortcut_6x200')));
    expect(picked, 1);
    expect(
      find.textContaining('Missing: no pack for 6-max 200 BB'),
      findsOneWidget,
    );
    // Switching scenario changes what is covered: nothing for Facing open.
    await _tap(tester, find.byKey(const ValueKey('scenario_select')));
    await tester.tap(find.text('Facing open').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('0 of 12'), findsOneWidget);
    expect(
      find.textContaining('Missing: no pack for 6-max 100 BB'),
      findsWidgets,
    );
  });

  testWidgets('renders at 360 × 800 with enlarged text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final catalog = _MemoryCatalog([
      _profile(key: 'alpha@1', tree: 'Alpha', active: true),
    ]);
    await _pump(tester, catalog, size: const Size(360, 800));
    expect(find.byKey(const ValueKey('import_pack')), findsOneWidget);
    await _scrollTo(tester, find.text('Coverage'));
    expect(find.text('Coverage'), findsOneWidget);
    // Widget tests fail on overflow, so reaching here proves the layout.
  });
}
