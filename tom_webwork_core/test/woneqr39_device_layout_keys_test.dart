/// woneqr39 items 3–4 — the two D4 §2.1/§2.2 layout keys of the D3 §1.1
/// device scope: the side panel's width and the editing area's arrangement.
///
/// Both are device keys because both describe a screen and a session on one
/// machine; WONEQR36-B19 already proves they collide with no user-scope key,
/// because it reads every `…Key` constant of `device_settings.dart`.
library;

import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';

const _locator = 'mem:/device/device.webwork.yaml';

void main() {
  test('WONEQR39-B11: the side panel width and the workspace layout '
      'round-trip through the device file, and state nothing by default '
      '[1001]', () async {
    final remote = TomMemoryRemote();
    final device =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await device.load();
    expect(device.sidePanelWidth, isNull);
    expect(device.workspaceLayout, isNull);

    device
      ..sidePanelWidth = 312.5
      ..workspaceLayout = {
        'documents': ['mem:/a.webwork'],
        'activePane': 0,
        'panes': [
          {
            'weight': 0.5,
            'active': 0,
            'tabs': [
              {'document': 'mem:/a.webwork', 'section': 's1', 'view': 'split'},
            ],
          },
        ],
      };
    await device.save();

    final reread =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await reread.load();
    expect(reread.sidePanelWidth, 312.5);
    expect(reread.workspaceLayout, {
      'activePane': 0,
      'documents': ['mem:/a.webwork'],
      'panes': [
        {
          'active': 0,
          'tabs': [
            {'document': 'mem:/a.webwork', 'section': 's1', 'view': 'split'},
          ],
          'weight': 0.5,
        },
      ],
    });

    // A value of the wrong shape states nothing rather than failing the file.
    reread[WebworkDeviceKeys.sidePanelWidthKey] = 'wide';
    reread[WebworkDeviceKeys.workspaceLayoutKey] = ['not', 'a', 'map'];
    expect(reread.sidePanelWidth, isNull);
    expect(reread.workspaceLayout, isNull);
    reread[WebworkDeviceKeys.sidePanelWidthKey] = -4;
    expect(reread.sidePanelWidth, isNull);

    reread
      ..sidePanelWidth = null
      ..workspaceLayout = null;
    expect(reread.keys, isEmpty);
  });
}
