/// woneprpd118 — the browser root asks before a tab closes on work at risk.
///
/// The page cannot show the shell's own prompts, so what is asserted is the
/// one thing that raises the browser's: `beforeunload` is cancelled exactly
/// when the predicate says work is at risk, and not after the guard is
/// removed.
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_web/src/unload_guard.dart';
import 'package:web/web.dart' as web;

bool _dispatch() {
  final event = web.Event('beforeunload', web.EventInit(cancelable: true));
  web.window.dispatchEvent(event);
  return event.defaultPrevented;
}

void main() {
  group('WONEPRPD118 unload guard', () {
    test('WONEPRPD118-W1: cancels beforeunload only while work is at risk '
        '[0930]', () {
      var atRisk = false;
      final remove = installUnloadGuard(() => atRisk);
      addTearDown(remove);

      expect(_dispatch(), isFalse, reason: 'nothing at risk: leave quietly');
      atRisk = true;
      expect(
        _dispatch(),
        isTrue,
        reason: 'unsaved or undelivered work: the browser must ask',
      );
    });

    test('WONEPRPD118-W2: a removed guard asks nothing [0930]', () {
      final remove = installUnloadGuard(() => true);
      remove();
      expect(_dispatch(), isFalse);
    });
  });
}
