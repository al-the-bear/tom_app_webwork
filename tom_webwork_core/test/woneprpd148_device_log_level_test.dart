/// woneprpd148 — D3 §7.1's level as a device setting, and a sink that takes
/// it on a running app.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';

const _locator = 'mem:/device/device.webwork.yaml';

void main() {
  test('WONEPRPD148-C1: the level round-trips through the device file, and '
      'states nothing by default [1001]', () async {
    final remote = MemoryRemote();
    final device = WebworkDeviceSettings(
      locator: _locator,
      storage: MemoryStorage(remote),
    );
    await device.load();
    expect(device.diagnosticsLogLevel, isNull);

    device.diagnosticsLogLevel = WebworkDiagnosticLevel.debug;
    await device.save();
    final reread = WebworkDeviceSettings(
      locator: _locator,
      storage: MemoryStorage(remote),
    );
    await reread.load();
    expect(reread.diagnosticsLogLevel, WebworkDiagnosticLevel.debug);

    reread.diagnosticsLogLevel = null;
    expect(reread.keys, isNot(contains('diagnosticsLogLevel')));
  });

  test('WONEPRPD148-C2: a value that names no level states nothing rather '
      'than failing [1001]', () async {
    final device = WebworkDeviceSettings(
      locator: _locator,
      storage: MemoryStorage(MemoryRemote()),
    );
    await device.load();
    device[WebworkDeviceSettings.diagnosticsLogLevelKey] = 'verbose';
    expect(device.diagnosticsLogLevel, isNull);
    device[WebworkDeviceSettings.diagnosticsLogLevelKey] = 3;
    expect(device.diagnosticsLogLevel, isNull);
  });

  test('WONEPRPD148-C3: the file sink keeps debug once told to, on the same '
      'instance [1001]', () {
    final scratch = Directory('${workspaceZtmp().path}/woneprpd148')
      ..createSync(recursive: true);
    final dir = scratch.createTempSync('core-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final sink = WebworkFileDiagnostics(path: '${dir.path}/webwork.log');
    expect(sink.minimumLevel, WebworkDiagnosticLevel.info);

    WebworkDiagnosticEvent debug(String op) => WebworkDiagnosticEvent(
      operation: op,
      level: WebworkDiagnosticLevel.debug,
      fields: const {},
    );
    sink.log(debug('before'));
    sink.minimumLevel = WebworkDiagnosticLevel.debug;
    sink.log(debug('after'));

    final raw = File(sink.path).readAsStringSync();
    expect(raw, contains('"operation":"after"'));
    expect(raw, isNot(contains('before')));
  });
}
