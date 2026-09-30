/// Writes the D33 §3.2 analysis stub into `script_api/lib/`.
///
/// Run from the package root after changing a bridge:
///
/// ```bash
/// dart run tool/write_script_api.dart
/// ```
///
/// Then rebuild the editor's summary scope in `tom_webwork_app` (its README
/// names the command), because the scope is built from this package.
library;

import 'dart:io';

import 'package:tom_webwork_scripts/src/script_api_stub.dart';

void main() {
  for (final entry in webworkScriptApiStubs().entries) {
    final file = File('script_api/lib/${entry.key}');
    file.writeAsStringSync(entry.value);
    stdout.writeln('wrote ${file.path}');
  }
}
