/// wonetesta10 — D36 §13: the Workspace browser's device keys, written
/// under their names, read back from the device file, and cleared by an
/// empty value rather than stored empty.
library;

import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';

const _locator = 'mem:/device/device.webwork.yaml';

void main() {
  test('WONETESTA10-D1: roots, last root, filters and presets round-trip '
      'through the device file under their keys [1011]', () async {
    final remote = TomMemoryRemote();
    final device =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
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
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await reread.load();
    expect(reread.keys, containsAll([
      WebworkDeviceKeys.workspaceRootsKey,
      WebworkDeviceKeys.workspaceLastRootKey,
      WebworkDeviceKeys.workspaceFiltersKey,
      WebworkDeviceKeys.workspacePresetsKey,
    ]));
    expect(reread.workspaceRoots!.single, {'name': 'notes', 'path': '/n'});
    expect(reread.workspaceLastRoot, '/n');
    expect(reread.workspaceFilters!['/n'], {'preset': 'All files'});
    expect((reread.workspacePresets!.single as Map)['name'], 'Mine');
  });

  test('WONETESTA10-D2: an empty value removes the key [1011]', () async {
    final device = TomDeviceSettings(
        locator: _locator, storage: TomMemoryStorage(TomMemoryRemote()));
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

  test('WONETESTB16-D3: a todo file\'s board round-trips under '
      'workspaceBoards, and an empty map removes the key [1013]', () async {
    final remote = TomMemoryRemote();
    final device =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await device.load();
    device.workspaceBoards = {
      '/n/todos.x.todo.yaml': {
        'columns': [
          {'name': 'Mine', 'match': {'status': 'blocked'}},
        ],
      },
    };
    await device.save();

    final reread =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await reread.load();
    expect(reread.keys, contains(WebworkDeviceKeys.workspaceBoardsKey));
    final board = reread.workspaceBoards!['/n/todos.x.todo.yaml']! as Map;
    expect(((board['columns'] as List).single as Map)['name'], 'Mine');

    reread.workspaceBoards = const {};
    expect(reread.keys, isNot(contains(WebworkDeviceKeys.workspaceBoardsKey)));
  });
}
