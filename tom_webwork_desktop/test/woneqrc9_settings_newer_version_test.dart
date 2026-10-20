/// woneqrc9 — the desktop end of D3 §7.2: a settings container written by a
/// newer major layout is said out loud with both versions, the session runs
/// on its defaults, and nothing this build writes reaches the file.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

void main() {
  late Directory dir;
  late String locator;

  setUp(() {
    // Scratch files go to <ws-root>/ztmp, never the system temp directory.
    dir = Directory('${workspaceZtmp().path}/woneqrc9_desktop');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    locator = '${dir.path}/$webworkSettingsFileName';
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  TomKdbxKeyProvider keyed() => TomKdbxKeyProvider(
        defaultKey: Credentials(ProtectedValue.fromString('open sesame')),
      );

  TomKdbxSettingsContainer container(TomKdbxKeyProvider keys) =>
      TomKdbxSettingsContainer(
        locator: locator,
        storage: const TomLocalFileSystemStorage(),
        keys: keys, namespace: webworkSettingsNamespace,
      );

  test(
      'WONEQRC9-23: a newer major settings layout is refused with both '
      'versions named, and the file is left as the newer build wrote it',
      () async {
    final keys = keyed();
    final writer = container(keys);
    final written = await writer.load();
    written.file.body.meta.customData['webwork.settingsVersion'] = '2.0';
    await writer.save();
    final before = File(locator).readAsBytesSync();

    final settings = WebworkAppSettings(container(keys));
    await settings.hydrate();

    expect(settings.storageState, WebworkSettingsStorageState.unreadable);
    final notice = settings.notices.single;
    expect(notice.operation, 'settings.container.newer-version');
    expect(notice.fields, containsPair('found', '2.0'));
    expect(notice.fields, containsPair('supported', '1.0'));
    expect(notice.message, allOf(contains('2.0'), contains('1.0')));

    expect(
      await settings.persistCollaboration(WebworkCollaborationSettings()),
      isFalse,
      reason: 'fail-closed: a write would replace the newer build\'s file',
    );
    expect(File(locator).readAsBytesSync(), before);
  });
}
