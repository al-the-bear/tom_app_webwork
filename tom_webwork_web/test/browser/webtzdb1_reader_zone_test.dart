/// webtzdb1 — in a browser the time-zone database arrives over the network:
/// `tomSetupTimezones` fetches `packages/timezone/data/latest.tzf`
/// relative to the page, and no zone — the reader's, or a text's `zone:` —
/// can be read before it has arrived. The root ships that file in
/// `web/packages/timezone/data/` (kept equal to the locked `timezone`
/// version's by `test/webtzdb1_timezone_database_test.dart`).
///
/// What the root's `main.dart` awaits before its first widget, run in Chrome:
/// the database loads, the reader's zone is set, and a text with a date and
/// time pattern formats in it. The built page's `index.html` carries
/// `<base href="/">`, so the database's relative path is fetched from the
/// root; the test page lives under `/browser/`, so it is given the same base
/// first, and the test server answers `/packages/timezone/...` from the
/// package itself.
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart'
    show TomResourceContext, TomTextResourceProvider, TomTexts, TomScope;
import 'package:tom_webwork_ui/tom_webwork_ui.dart'
    show webworkSetReaderTimeZone;
import 'package:web/web.dart' as web;

void main() {
  // The built page's base (web/index.html: `<base href="$FLUTTER_BASE_HREF">`,
  // `/` when served at the root).
  setUpAll(() {
    final base = web.document.createElement('base') as web.HTMLBaseElement
      ..href = '/';
    web.document.head!.append(base);
    addTearDown(() => base.remove());
  });

  test('WEBTZDB1-B1: startup loads the database in the browser, sets the '
      'reader\'s zone, and a time formats in it', () async {
    await webworkSetReaderTimeZone('Europe/Berlin');
    expect(TomResourceContext.current.timeZone, 'Europe/Berlin');

    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from({
        'when': {'text': r"${at|date:'yyyy-MM-dd HH:mm'}"},
      }),
    );
    // 12:00 UTC on a winter day is 13:00 in Berlin.
    final shown = TomTexts(
      TomScope.defaultScope,
    ).text('when.text', params: {'at': DateTime.utc(2026, 1, 15, 12)});
    expect(shown, '2026-01-15 13:00');
  });

  test('WEBTZDB1-B2: without an id the device\'s zone is set', () async {
    await webworkSetReaderTimeZone();
    expect(TomResourceContext.current.timeZone, isNotNull);
  });
}
