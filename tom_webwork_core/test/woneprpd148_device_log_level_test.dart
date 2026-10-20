/// woneprpd148 — D3 §7.1's level taken by a running sink. The level as a
/// device setting is `tom_core_settings`' (SETTINGS-DEVICE-3).
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics_io.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';

void main() {


  test('WONEPRPD148-C3: the file sink keeps debug once told to, on the same '
      'instance [1001]', () {
    final scratch = Directory('${workspaceZtmp().path}/woneprpd148')
      ..createSync(recursive: true);
    final dir = scratch.createTempSync('core-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final sink = TomFileDiagnostics(path: '${dir.path}/webwork.log');
    expect(sink.minimumLevel, TomDiagnosticLevel.info);

    TomDiagnosticEvent debug(String op) => TomDiagnosticEvent(
      operation: op,
      level: TomDiagnosticLevel.debug,
      fields: const {},
    );
    sink.log(debug('before'));
    sink.minimumLevel = TomDiagnosticLevel.debug;
    sink.log(debug('after'));

    final raw = File(sink.path).readAsStringSync();
    expect(raw, contains('"operation":"after"'));
    expect(raw, isNot(contains('before')));
  });
}
