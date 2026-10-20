/// woneprpd23 — the runners carry the clipboard code the Dart half calls.
///
/// The Dart half is `tom_reusable_ui`'s `TomRichClipboard`, whose suite holds
/// the CF_HTML payload, the Windows line endings and what the flow does with
/// each runner answer (WONEPRPD23-1…15). What stays here is the one thing that
/// crosses into this application: the channel name and method written in the
/// standalone application's GTK and Win32 runners.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';

void main() {
  group('WONEPRPD23 — the runners carry the code the flow calls', () {
    // The channel name and the method are written three times — in Dart, in
    // the GTK runner, in the Win32 runner — and a name that drifts is a
    // MissingPluginException at run time, on a platform nobody is looking at.
    test('WONEPRPD23-16: one channel name and one method, in all three',
        () {
      // The runners are the standalone application's; the Dart half that
      // calls them lives here, so the check reads across the package line.
      final app = '${findWebworkRepoRoot().path}/tom_webwork_app';
      String read(String path) => File('$app/$path').readAsStringSync();
      final linux = read('linux/runner/my_application.cc');
      final windows = read('windows/runner/flutter_window.cpp');

      expect(webworkClipboardChannel.name, 'tom_webwork_app/clipboard');
      for (final source in [linux, windows]) {
        expect(source, contains('"${webworkClipboardChannel.name}"'));
        expect(source, contains('"place"'));
        expect(source, contains('"html"'));
        expect(source, contains('"text"'));
      }
      expect(read('linux/runner/CMakeLists.txt'),
          contains('webwork_clipboard_gtk.cc'));
      expect(read('windows/runner/CMakeLists.txt'),
          contains('webwork_clipboard_win32.cpp'));
    });
  });
}
