// One application process per target. This also avoids repeatedly rebuilding
// and replacing the executable while the desktop runner is shutting down.
import 'catalog_test.dart' as catalog;
import 'offline_test.dart' as offline;
import 'portability_test.dart' as portability;
import 'preflop_test.dart' as preflop;
import 'study_test.dart' as study;

void main() {
  catalog.main();
  study.main();
  preflop.main();
  offline.main();
  portability.main();
}
