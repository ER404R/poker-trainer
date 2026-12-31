import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'pack.dart';

/// The app ships exactly one chart set: the bundled GTOpen 6-max/100 BB
/// no-rake pack. There is no catalog, no import and no profile management.
const String kBundledChartAsset =
    'assets/bundled/gtopen-6-100-nfnd-0-0-r2.json';

/// The bundled chart JSON as text. A provider seam so host tests can replace
/// the rootBundle read, which does not complete inside host widget tests.
final bundledChartJsonProvider = Provider<Future<String>>(
  (ref) => rootBundle.loadString(kBundledChartAsset),
);

/// The one chart the app trains on: load the bundled asset and validate it.
/// The pack stays `unverified`; the status-driven honesty gates key off it.
final chartProvider = FutureProvider<Pack>((ref) async {
  return validatePack(await ref.watch(bundledChartJsonProvider));
});
