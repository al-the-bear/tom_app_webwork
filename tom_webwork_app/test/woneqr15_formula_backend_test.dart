/// woneqr15 — the desktop root chooses the D34 formula backend once, from
/// device settings, before the first frame (§4.1), and the Settings area's
/// choice is recorded for the next start.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_app/src/formula_backend.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_scripts/tom_webwork_scripts.dart';

Directory _scratch() {
  var dir = Directory.current;
  while (!Directory('${dir.path}/ztmp').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('no ztmp above ${Directory.current.path}');
    }
    dir = parent;
  }
  return (Directory('${dir.path}/ztmp/woneqr15')..createSync(recursive: true))
      .createTempSync('app-');
}

void main() {
  tearDown(() => webworkUseFormulaBackend(const NativeFormulaBackend()));

  test('WONEQR15-A1: a device that states nothing evaluates natively',
      () async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final choice = await selectWebworkFormulaBackend(dir.path);
    expect(choice.active, 'native');
    expect(choice.selected, 'native');
    expect(webworkFormulaBackend, isA<NativeFormulaBackend>());
  });

  test('WONEQR15-A2: a recorded choice takes effect at the next start',
      () async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final first = await selectWebworkFormulaBackend(dir.path);
    expect(await first.select('d4rt'), isTrue);
    expect(first.active, 'native', reason: 'not applied to this process');
    expect(webworkFormulaBackend, isA<NativeFormulaBackend>());

    final second = await selectWebworkFormulaBackend(dir.path);
    expect(second.active, 'd4rt');
    expect(webworkFormulaBackend, isA<D4rtFormulaBackend>());

    // Back to the default is recorded as nothing.
    expect(await second.select('native'), isTrue);
    final device = WebworkDeviceSettings(
      locator: '${dir.path}/${WebworkDeviceSettings.fileName}',
      storage: const WebworkLocalFileSystemStorage(),
    );
    await device.load();
    expect(device[WebworkDeviceSettings.formulaBackendKey], isNull);
  });

  test('WONEQR15-A3: a choice survives another writer of the device file',
      () async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final choice = await selectWebworkFormulaBackend(dir.path);
    // The settings layer writes the log's location after the first frame.
    final other = WebworkDeviceSettings(
      locator: '${dir.path}/${WebworkDeviceSettings.fileName}',
      storage: const WebworkLocalFileSystemStorage(),
    );
    await other.load();
    other.diagnosticsLogPath = '/somewhere/webwork.log';
    await other.save();

    expect(await choice.select('d4rt'), isTrue);
    await other.load();
    expect(other.formulaBackend, 'd4rt');
    expect(other.diagnosticsLogPath, '/somewhere/webwork.log');
  });

  test('WONEQR15-A4: an unknown id is native', () {
    expect(webworkFormulaBackendFor('quantum'), isA<NativeFormulaBackend>());
    expect(webworkFormulaBackendFor(null), isA<NativeFormulaBackend>());
    expect(webworkFormulaBackendFor('d4rt'), isA<D4rtFormulaBackend>());
  });
}
