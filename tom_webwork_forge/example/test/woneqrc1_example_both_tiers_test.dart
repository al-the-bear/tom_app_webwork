/// woneqrc1 — D3 §5 / D12 §1.2: the Forge-hosted application's module
/// registers both wave-1 storage tiers, as the standalone application does.
///
/// The application names nothing about storage — the module builds the tiers
/// through `tom_webwork_desktop`'s builder on `activate` — so what is pinned
/// here is that the composition the application ships registers the local
/// filesystem **and** GitHub, with the D3 §3 cache under the directory the
/// application hands the module.
///
/// **Deadline.** The settings container runs a key derivation.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_storage/git.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_forge_example/webwork_forge_example.dart';
import 'package:tom_test_support/roots.dart';

void main() {
  late Directory scratch;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    scratch = tomWorkspaceZtmp().createTempSync('woneqrc1-example-');
  });

  tearDownAll(() {
    if (scratch.existsSync()) scratch.deleteSync(recursive: true);
  });

  test(
      'WONEQRC1-8: the application\'s module registers the local filesystem '
      'and GitHub, the cache under its app-support directory [1006]',
      () async {
    final workspace = Directory('${scratch.path}/workspace')..createSync();
    final settings = Directory('${scratch.path}/app-support')..createSync();
    final host = WebworkForgeExampleHost.create(
      workspace: workspace,
      settingsDirectory: settings.path,
      navigatorKey: GlobalKey<NavigatorState>(),
      secrets: TomInMemorySecretStore(),
      // No AI: probing the transports is a port scan.
      aiTransports: (_) => (_) => const [],
    );
    await host.webwork.settingsLoaded;
    try {
      final backends = host.webwork.storageBackends!;
      expect(backends, hasLength(3));
      expect(backends[0], isA<TomLocalFileSystemStorage>());
      expect(backends[1], isA<TomGitHubStorage>(),
          reason: 'D3 §5 gives every desktop every tier; hosted too');
      expect(backends[2], isA<TomGitStorage>(), reason: 'D3 §2.5');
      expect(
        backends.any((b) => b.handles('github:acme/handbook/doc.webwork.zip')),
        isTrue,
      );
      expect(
        host.webwork.cache!.controller.location,
        '${settings.path}/${WebworkDeviceCache.directoryName}',
        reason: 'the D3 §3 cache beside the settings container, never in '
            'Forge\'s storage',
      );
    } finally {
      host.dispose();
    }
  });
}
