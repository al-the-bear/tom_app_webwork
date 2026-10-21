/// woneqr15 — the desktop root chooses the D34 formula backend once, from
/// device settings, before the first frame (§4.1), and the Settings area's
/// choice is recorded for the next start.
library;

import 'dart:io';

import 'package:tom_core_formula/tom_core_formula.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_app/src/formula_backend.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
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

/// The device file under [dir], read — what `main` hands the choice.
Future<TomDeviceSettings> _device(Directory dir) async {
  final device = TomDeviceSettings(
    locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
    storage: const TomLocalFileSystemStorage(),
  );
  await device.load();
  return device;
}

void main() {
  tearDown(() => useFormulaBackend(const NativeFormulaBackend()));

  test('WONEQR15-A1: a device that states nothing evaluates natively',
      () async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final choice = selectWebworkFormulaBackend(await _device(dir));
    expect(choice.active, 'native');
    expect(choice.selected, 'native');
    expect(formulaBackend, isA<NativeFormulaBackend>());
  });

  test('WONEQR15-A2: a recorded choice takes effect at the next start',
      () async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final first = selectWebworkFormulaBackend(await _device(dir));
    expect(await first.select('d4rt'), isTrue);
    expect(first.active, 'native', reason: 'not applied to this process');
    expect(formulaBackend, isA<NativeFormulaBackend>());

    final second = selectWebworkFormulaBackend(await _device(dir));
    expect(second.active, 'd4rt');
    expect(formulaBackend, isA<D4rtFormulaBackend>());

    // Back to the default is recorded as nothing.
    expect(await second.select('native'), isTrue);
    final device = TomDeviceSettings(
      locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
      storage: const TomLocalFileSystemStorage(),
    );
    await device.load();
    expect(device[WebworkDeviceKeys.formulaBackendKey], isNull);
  });

  test(
      'WONEQR15-A3: a choice and another write of the device file, started '
      'together, both land — they share the file\'s one writer (woneqr41)',
      () async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    final device = await _device(dir);
    final choice = selectWebworkFormulaBackend(device);
    // The settings layer writes the log's location after the first frame.
    device.diagnosticsLogPath = '/somewhere/webwork.log';
    final log = device.save();
    final chosen = choice.select('d4rt');

    expect(await chosen, isTrue);
    await log;
    final reread = await _device(dir);
    expect(reread.formulaBackend, 'd4rt');
    expect(reread.diagnosticsLogPath, '/somewhere/webwork.log');
  });

  test('WONEQR15-A4: an unknown id is native', () {
    expect(webworkFormulaBackendFor('quantum'), isA<NativeFormulaBackend>());
    expect(webworkFormulaBackendFor(null), isA<NativeFormulaBackend>());
    expect(webworkFormulaBackendFor('d4rt'), isA<D4rtFormulaBackend>());
  });
}
