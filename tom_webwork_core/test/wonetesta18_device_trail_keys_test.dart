/// wonetesta18 — D13 §12.5: the AI trail panel's two device keys, written
/// under their names, read back, and part of the layout reset (the panel's
/// open state and height) or not (whether a run opens it).
library;

import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';

const _locator = 'mem:/device/device.webwork.yaml';

void main() {
  test('WONETESTA18-D1: the panel state and auto-open round-trip through the '
      'device file under their keys [1012]', () async {
    final remote = TomMemoryRemote();
    final device =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await device.load();
    expect(device.aiTrailPanelOpen, isNull);
    expect(device.aiTrailPanelHeight, isNull);
    expect(device.aiTrailAutoOpen, isNull);
    device
      ..setAiTrailPanel(open: true, height: 240)
      ..aiTrailAutoOpen = false;
    await device.save();

    final reread =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await reread.load();
    expect(reread[WebworkDeviceKeys.aiTrailPanelKey],
        {'open': true, 'height': 240});
    expect(reread.aiTrailPanelOpen, isTrue);
    expect(reread.aiTrailPanelHeight, 240);
    expect(reread.aiTrailAutoOpen, isFalse);
  });

  test('WONETESTA18-D2: a layout reset closes the panel state and keeps the '
      'auto-open choice; a malformed value states nothing [1012]', () async {
    final device = TomDeviceSettings(
        locator: _locator, storage: TomMemoryStorage(TomMemoryRemote()));
    await device.load();
    device
      ..setAiTrailPanel(open: false, height: 300)
      ..aiTrailAutoOpen = false
      ..clearLayout();
    expect(device.aiTrailPanelOpen, isNull);
    expect(device.aiTrailAutoOpen, isFalse);

    device[WebworkDeviceKeys.aiTrailPanelKey] = {'open': 'yes', 'height': -4};
    expect(device.aiTrailPanelOpen, isNull);
    expect(device.aiTrailPanelHeight, isNull);
  });

  test('WONETESTA19-D3: the trail directory round-trips and is not a layout '
      'key; an empty value removes it [1012]', () async {
    final remote = TomMemoryRemote();
    final device =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await device.load();
    device.aiTrailDirectory = '/q/webwork';
    await device.save();
    final reread =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await reread.load();
    expect(reread[WebworkDeviceKeys.aiTrailDirectoryKey], '/q/webwork');
    reread.clearLayout();
    expect(reread.aiTrailDirectory, '/q/webwork');
    reread.aiTrailDirectory = '';
    expect(reread.keys, isEmpty);
  });
}
