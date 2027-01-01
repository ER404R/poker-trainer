import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'pack.dart';
import 'playable.dart';

/// The app ships exactly one chart set: the bundled GTOpen 6-max/100 BB
/// no-rake pack. There is no catalog, no import and no profile management.
const String kBundledChartAsset =
    'assets/bundled/gtopen-6-100-nfnd-0-0-r2.json';

/// The bundled chart JSON as text. A provider seam so host tests can replace
/// the rootBundle read, which does not complete inside host widget tests.
final bundledChartJsonProvider = Provider<Future<String>>(
  (ref) => rootBundle.loadString(kBundledChartAsset),
);

/// The one chart the app trains on: load the bundled asset, validate it with
/// the pure validator and derive the effective strategy ([derivePlayable],
/// the single source for the Ranges tab and the endless drill). The pack's
/// self-declared status stays in the data; the app ignores it.
final chartProvider = FutureProvider<Pack>((ref) async {
  return derivePlayable(
    validatePack(await ref.watch(bundledChartJsonProvider)),
  );
});
