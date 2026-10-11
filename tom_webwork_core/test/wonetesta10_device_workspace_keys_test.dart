/// wonetesta10 — D36 §13: the Workspace browser's four device keys, written
/// under their names, read back from the device file, and cleared by an
/// empty value rather than stored empty.
library;

import 'package:test/test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';

const _locator = 'mem:/device/device.webwork.yaml';

void main() {
  test('WONETESTA10-D1: roots, last root, filters and presets round-trip '
      'through the device file under their keys [1011]', () async {
    final remote = MemoryRemote();
    final device =
        WebworkDeviceSettings(locator: _locator, storage: MemoryStorage(remote));
    await device.load();
    device
      ..workspaceRoots = [
        {'name': 'notes', 'path': '/n'},
      ]
      ..workspaceLastRoot = '/n'
      ..workspaceFilters = {
        '/n': {'preset': 'All files'},
      }
      ..workspacePresets = [
        {'name': 'Mine', 'rules': <Object?>[]},
      ];
    await device.save();

    final reread =
        WebworkDeviceSettings(locator: _locator, storage: MemoryStorage(remote));
    await reread.load();
    expect(reread.keys, containsAll([
      WebworkDeviceSettings.workspaceRootsKey,
      WebworkDeviceSettings.workspaceLastRootKey,
      WebworkDeviceSettings.workspaceFiltersKey,
      WebworkDeviceSettings.workspacePresetsKey,
    ]));
    expect(reread.workspaceRoots!.single, {'name': 'notes', 'path': '/n'});
    expect(reread.workspaceLastRoot, '/n');
    expect(reread.workspaceFilters!['/n'], {'preset': 'All files'});
    expect((reread.workspacePresets!.single as Map)['name'], 'Mine');
  });

  test('WONETESTA10-D2: an empty value removes the key [1011]', () async {
    final device = WebworkDeviceSettings(
        locator: _locator, storage: MemoryStorage(MemoryRemote()));
    await device.load();
    device
      ..workspaceRoots = [
        {'path': '/n'},
      ]
      ..workspaceLastRoot = '/n'
      ..workspaceRoots = const []
      ..workspaceLastRoot = null
      ..workspaceFilters = const {}
      ..workspacePresets = const [];
    expect(device.keys, isEmpty);
    expect(device.workspaceRoots, isNull);
  });
}
