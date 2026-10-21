/// woneqr40 item 2 — the D4 §3.2 overlay cluster's corner and arrangement,
/// two more keys of the D3 §1.1 device scope.
///
/// WONEQR36-B19 reads every `…Key` constant of `device_settings.dart`, so it
/// already proves these collide with no user-scope key.
library;

import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';

const _locator = 'mem:/device/device.webwork.yaml';

void main() {
  test('WONEQR40-2-D: the overlay cluster corner and arrangement round-trip '
      'through the device file, state nothing by default, and ignore a value '
      'that names no corner or arrangement [1003]', () async {
    final remote = TomMemoryRemote();
    final device =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await device.load();
    expect(device.overlayClusterCorner, isNull);
    expect(device.overlayClusterArrangement, isNull);

    device
      ..overlayClusterCorner = 'topLeft'
      ..overlayClusterArrangement = 'row';
    await device.save();

    final reread =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await reread.load();
    expect(reread.overlayClusterCorner, 'topLeft');
    expect(reread.overlayClusterArrangement, 'row');

    reread[WebworkDeviceKeys.overlayClusterCornerKey] = 'middle';
    reread[WebworkDeviceKeys.overlayClusterArrangementKey] = 3;
    expect(reread.overlayClusterCorner, isNull);
    expect(reread.overlayClusterArrangement, isNull);

    reread
      ..overlayClusterCorner = null
      ..overlayClusterArrangement = null;
    expect(reread.keys, isEmpty);
  });
}
