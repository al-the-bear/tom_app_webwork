/// woneqr41 — the D3 §1.1 device file's writers, and the two keys D4 §5's
/// "This device" tab adds to it.
///
/// The device file has several writers in one process: the layout as it
/// changes, the cache settings, the log's location and level. Each save is a
/// compare-and-swap on the head the previous one left, so two saves in flight
/// at once used to carry the same expected head and the second was refused —
/// a lost layout write was only redone on the next layout change. One queue in
/// front of the file now orders them.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_testkit/memory_remote.dart';

const _locator = 'mem:/device/device.webwork.yaml';

/// Refuses the first [refusals] commits, then behaves.
class _RefusingStorage extends MemoryStorage {
  _RefusingStorage(super.remote);

  int refusals = 1;
  int commits = 0;

  @override
  Future<String> commit(
    String locator,
    TomChangeset changeset, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) {
    commits++;
    if (refusals > 0) {
      refusals--;
      throw const TomUnreachableException(_locator, 'refused');
    }
    return super.commit(
      locator,
      changeset,
      expectedHead: expectedHead,
      message: message,
      onProgress: onProgress,
    );
  }
}

Future<Map<String, Object?>> _onDisk(MemoryRemote remote) async {
  final reread =
      WebworkDeviceSettings(locator: _locator, storage: MemoryStorage(remote));
  await reread.load();
  return {for (final key in reread.keys) key: reread[key]};
}

void main() {
  test(
      'WONEQR41-B1: two saves started together both land — the second is not '
      'refused for the head the first one moved [1003]', () async {
    final remote = MemoryRemote();
    final device =
        WebworkDeviceSettings(locator: _locator, storage: MemoryStorage(remote));
    await device.load();

    // Three writers, none awaiting another: the layout, the cache, the log.
    device.sidePanelWidth = 300;
    final layout = device.save(message: 'layout');
    device.cacheQuotaBytes = 1 << 20;
    final cache = device.save(message: 'cache');
    device.diagnosticsLogLevel = TomDiagnosticLevel.debug;
    final log = device.save(message: 'log');

    final heads = await Future.wait([layout, cache, log]);
    expect(heads.toSet(), hasLength(3), reason: 'three commits, in order');
    expect(await _onDisk(remote), {
      WebworkDeviceSettings.sidePanelWidthKey: 300,
      WebworkDeviceSettings.cacheQuotaBytesKey: 1 << 20,
      WebworkDeviceSettings.diagnosticsLogLevelKey: 'debug',
    });
  });

  test(
      'WONEQR41-B2: a refused write reaches its own caller and does not stall '
      'the writes queued behind it [1003]', () async {
    final remote = MemoryRemote();
    final storage = _RefusingStorage(remote);
    final device = WebworkDeviceSettings(locator: _locator, storage: storage);
    await device.load();

    device.sidePanelWidth = 280;
    final refused = device.save();
    device.cacheQuotaBytes = 2 << 20;
    final landed = device.save();

    await expectLater(refused, throwsA(isA<TomStorageException>()));
    expect(await landed, isNotNull);
    expect(storage.commits, 2);
    // The write that landed carries what the refused one would have: it
    // commits the values as they are when its turn comes.
    expect(await _onDisk(remote), {
      WebworkDeviceSettings.sidePanelWidthKey: 280,
      WebworkDeviceSettings.cacheQuotaBytesKey: 2 << 20,
    });
  });

  test(
      'WONEQR41-B3: the device theme round-trips, states nothing by default, '
      'and a value naming no mode states nothing [1003]', () async {
    final remote = MemoryRemote();
    final device =
        WebworkDeviceSettings(locator: _locator, storage: MemoryStorage(remote));
    await device.load();
    expect(device.appearanceThemeMode, isNull);

    device.appearanceThemeMode = WebworkThemeMode.dark;
    await device.save();
    expect(await _onDisk(remote),
        {WebworkDeviceSettings.appearanceThemeModeKey: 'dark'});

    device.appearanceThemeMode = null;
    await device.save();
    expect(await _onDisk(remote), isEmpty);

    await MemoryStorage(remote).commit(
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
    final remote = MemoryRemote();
    final device =
        WebworkDeviceSettings(locator: _locator, storage: MemoryStorage(remote));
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

    expect(WebworkDeviceSettings.layoutKeys, {
      WebworkDeviceSettings.sidePanelWidthKey,
      WebworkDeviceSettings.workspaceLayoutKey,
      WebworkDeviceSettings.overlayClusterCornerKey,
      WebworkDeviceSettings.overlayClusterArrangementKey,
      WebworkDeviceSettings.aiTrailPanelKey,
    });
    expect(await _onDisk(remote), {
      WebworkDeviceSettings.aiTrailAutoOpenKey: false,
      WebworkDeviceSettings.cacheQuotaBytesKey: 1 << 20,
      WebworkDeviceSettings.appearanceThemeModeKey: 'light',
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
