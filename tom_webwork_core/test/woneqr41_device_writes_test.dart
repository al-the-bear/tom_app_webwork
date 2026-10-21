/// woneqr41 — the keys D4 §5's "This device" tab adds to the D3 §1.1 device
/// file. Its write queue is `tom_core_settings`' (SETTINGS-DEVICE-1, -2).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_core_storage/testing.dart';

const _locator = 'mem:/device/device.webwork.yaml';

Future<Map<String, Object?>> _onDisk(TomMemoryRemote remote) async {
  final reread =
      TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
  await reread.load();
  return {for (final key in reread.keys) key: reread[key]};
}

void main() {


  test(
      'WONEQR41-B3: the device theme round-trips, states nothing by default, '
      'and a value naming no mode states nothing [1003]', () async {
    final remote = TomMemoryRemote();
    final device =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await device.load();
    expect(device.appearanceThemeMode, isNull);

    device.appearanceThemeMode = WebworkThemeMode.dark;
    await device.save();
    expect(await _onDisk(remote),
        {WebworkDeviceKeys.appearanceThemeModeKey: 'dark'});

    device.appearanceThemeMode = null;
    await device.save();
    expect(await _onDisk(remote), isEmpty);

    await TomMemoryStorage(remote).commit(
      _locator,
      TomChangeset.singleFile(
          Uint8List.fromList(utf8.encode('appearanceThemeMode: purple\n'))),
      expectedHead: remote.headOf(_locator),
    );
    await device.load();
    expect(device.appearanceThemeMode, isNull);
  });

  test(
      'WONEQR41-B4: the layout reset clears the five layout keys and nothing '
      'else [1003]', () async {
    final remote = TomMemoryRemote();
    final device =
        TomDeviceSettings(locator: _locator, storage: TomMemoryStorage(remote));
    await device.load();
    device
      ..sidePanelWidth = 320
      ..workspaceLayout = {'documents': <Object?>[], 'panes': <Object?>[]}
      ..overlayClusterCorner = 'topLeft'
      ..overlayClusterArrangement = 'row'
      ..setAiTrailPanel(open: true, height: 200)
      ..aiTrailAutoOpen = false
      ..cacheQuotaBytes = 1 << 20
      ..appearanceThemeMode = WebworkThemeMode.light;
    await device.save();

    device.clearLayout();
    await device.save();

    expect(WebworkDeviceKeys.layoutKeys, {
      WebworkDeviceKeys.sidePanelWidthKey,
      WebworkDeviceKeys.workspaceLayoutKey,
      WebworkDeviceKeys.overlayClusterCornerKey,
      WebworkDeviceKeys.overlayClusterArrangementKey,
      WebworkDeviceKeys.aiTrailPanelKey,
    });
    expect(await _onDisk(remote), {
      WebworkDeviceKeys.aiTrailAutoOpenKey: false,
      TomDeviceSettings.cacheQuotaBytesKey: 1 << 20,
      WebworkDeviceKeys.appearanceThemeModeKey: 'light',
    });
  });

  test(
      'WONEQR41-B5: a token listing names host and account and carries no '
      'secret [1003]', () async {
    final tokens = TomInMemoryTokenSource([
      const TomToken(host: 'github.com', secret: 'ghp_s', account: 'me'),
      const TomToken(host: 'gitlab.com', secret: 'glp_s'),
    ]);
    expect(tokens.listings, const [
      TomTokenListing(host: 'github.com', account: 'me'),
      TomTokenListing(host: 'gitlab.com'),
    ]);
    expect(tokens.listings.toString(), isNot(contains('_s')));
  });
}
