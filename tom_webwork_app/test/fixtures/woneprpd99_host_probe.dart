// intentionally-not-discovered: run only as a child by woneprpd99_process_death_test
/// woneprpd99 — the probe `woneprpd99_process_death_test.dart` runs under a
/// child `flutter test`. Not a `_test.dart`, so no ordinary run picks it up.
///
/// `D99_MODE` selects what the first test does: `hang` holds the host so the
/// TOOL can be signalled mid-test, and `rootzone` raises an error outside the
/// test zone — the in-suite cause the todo suspected first.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final mode = Platform.environment['D99_MODE'] ?? 'hang';
  testWidgets('P1: the probe [d99]', (tester) async {
    await tester.runAsync(() async {
      switch (mode) {
        case 'rootzone':
          Zone.root.scheduleMicrotask(() => throw StateError('rootzone'));
          await Future<void>.delayed(const Duration(milliseconds: 200));
        default:
          await Future<void>.delayed(const Duration(seconds: 60));
      }
    });
  });
}
