/// The browser's answers to the two D5 §7/§8 host capabilities — printing and
/// the rich clipboard — selected at compile time.
///
/// Same conditional-import pattern, and the same reason, as `download.dart`
/// and `session_storage.dart`: a library that imports `package:web` does not
/// compile on the VM, so a `flutter test` of this composition root would fail
/// to load before asserting anything.
library;

import 'browser_output_stub.dart'
    if (dart.library.js_interop) 'browser_output_web.dart';

/// Lays [html] out for printing and opens the browser's print dialog,
/// returning a short description or null when this process cannot print.
Future<String?> printHtmlInBrowser(String jobTitle, String html) =>
    printHtmlInBrowserImpl(jobTitle, html);

/// Writes both flavors to the system clipboard in one `ClipboardItem`.
///
/// True when both landed. The browser clipboard API takes the flavors
/// *together* by construction, which is exactly the shape §7 wants — there is
/// no way to express "HTML only" and lose the plain text.
Future<bool> placeBothFlavorsInBrowser({
  required String html,
  required String text,
}) =>
    placeBothFlavorsInBrowserImpl(html: html, text: text);
