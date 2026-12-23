import 'dart:async';

import 'support/test_defaults.dart';
import 'support/test_fonts.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await loadTestFonts();
  applyTestDefaults();
  await testMain();
}
