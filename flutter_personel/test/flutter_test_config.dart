import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/tr.dart';

/// NOHUT_TR_REPORT=<file>: writes every text the screens showed that has no
/// row in l10n.dart (names, notes and dishes of the test data included).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final report = Platform.environment['NOHUT_TR_REPORT'];
  if (report != null) {
    untranslated = {};
    tearDownAll(() => File(report).writeAsStringSync('${untranslated!.join('\u0001')}\u0001', mode: FileMode.append));
  }
  await testMain();
}
