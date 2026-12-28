/// 10_woneb1 — the mobile root boots (D3 §5, phone and tablet).
///
/// - MR-1: the shell shows; the settings container's key is minted into the
///   secret store (an in-memory one here; the platform keystore on a device,
///   `integration_test/mobile_documents_test.dart`), its handle named in the
///   device file in the app's data folder, and the container is writable;
/// - MR-2: the file actions are the native roots' shared ones over the app's
///   documents folder, the D3 §3 cache defaults to 256 MiB, and the device
///   state lives under the app's data folder, never the documents folder;
/// - MR-3: no AI transport is configured (D13 is left out on a phone);
/// - MR-4: a file section goes to another app (OR-12): the file actions
///   offer the round trip, over the hand-over folder the root was given, and
///   the browser's *Open externally* hands over through it too.
///
/// **Deadline.** The settings container runs a key derivation (seam
/// TEST-DEADLINE).
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_mobile/main.dart';
import 'package:tom_webwork_mobile/src/another_app.dart';
import 'package:tom_webwork_mobile/src/sandbox_files.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

Directory _scratch(String name) {
  var dir = Directory.current;
  while (!Directory('${dir.path}/ztmp').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('no ztmp above ${Directory.current.path}');
    }
    dir = parent;
  }
  final root = (Directory(
    '${dir.path}/ztmp/webwork_10_woneb1_boot',
  )..createSync(recursive: true)).createTempSync('$name-');
  addTearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });
  return root;
}

void main() {
  testWidgets('MR-1…3: the mobile root boots over its two folders [1228]', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = _scratch('data');
    final secrets = TomInMemorySecretStore();
    final documents = _scratch('documents');
    await tester.pumpWidget(
      WebworkMobileApp(
        dataDirectory: data.path,
        documentsDirectory: documents.path,
        auditLog: AgentMemoryAuditLog(),
        secrets: secrets,
      ),
    );
    final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
    for (
      var i = 0;
      i < 200 &&
          app.settingsStorage?.state == WebworkSettingsStorageState.keyPending;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    // MR-1
    expect(find.byType(WebworkShell), findsOneWidget);
    expect(app.settingsStorage!.state, WebworkSettingsStorageState.writable);
    // The key's handle in the device file, in the app's data folder; the key
    // in the secret store.
    final device = TomDeviceSettings(
      locator: '${data.path}/${WebworkDeviceKeys.fileName}',
      storage: const TomLocalFileSystemStorage(),
    );
    await tester.runAsync(device.load);
    final handle = device.settingsKeyHandle;
    expect(handle, isNotNull);
    expect(await tester.runAsync(() => secrets.read(handle!)), isNotNull);

    // MR-2
    final actions = app.actions! as WebworkFileActions;
    final files = actions.pickers as WebworkSandboxFiles;
    expect(files.root, documents.path);
    expect(app.cache!.settings.quotaBytes, webworkMobileCacheQuotaBytes);
    expect(webworkMobileCacheQuotaBytes, 256 * 1024 * 1024);
    expect(
      documents.listSync(),
      isEmpty,
      reason: 'no device state in the user\'s documents folder',
    );

    // MR-3
    expect(app.ai.isAvailable, isFalse);

    // MR-4
    expect(app.attachmentActions, isA<WebworkAnotherAppActions>());
    final handover = (actions as WebworkMobileFileActions).handover;
    expect(handover.folder, '${data.path}/handover');
    expect(files.handover, same(handover));

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
  });
}
