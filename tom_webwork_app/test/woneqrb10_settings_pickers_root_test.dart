/// woneqrb10 — the desktop root binds its platform dialogs to the Settings
/// area (D4 §5): the place picker behind Locations' Add, and the key-file
/// picker behind the Keys editors.
library;

import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_app/src/local_file_actions.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

Directory _scratch() {
  var dir = Directory.current;
  while (!Directory('${dir.path}/ztmp').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('no ztmp above ${Directory.current.path}');
    }
    dir = parent;
  }
  return (Directory(
    '${dir.path}/ztmp/woneqrb10',
  )..createSync(recursive: true)).createTempSync('app-');
}

/// The platform dialogs, answered by the test.
class _Pickers extends WebworkNativeFilePickers {
  const _Pickers();

  @override
  Future<String?> directory({String? initialDirectory}) async =>
      '/Users/me/Documents/Notes';

  @override
  Future<TomKeyFile?> keyFile() async => TomKeyFile(
    locator: '/Users/me/keys/master.keyx',
    bytes: Uint8List.fromList([1, 2, 3]),
  );
}

void main() {
  testWidgets('WONEQRB10-B7: the root\'s actions are the place picker behind '
      'Settings\' Add and the key-file picker behind Keys, over the '
      'platform dialogs [1005]', (tester) async {
    final dir = _scratch();
    addTearDown(() => dir.deleteSync(recursive: true));
    await tester.binding.setSurfaceSize(const Size(1400, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      WebworkApp(
        key: UniqueKey(),
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (_) => const [],
        secrets: TomInMemorySecretStore(),
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();
    final shell = find.byType(WebworkShell);
    final app = WebworkAppState.of(tester.element(shell));
    expect(
      app.actions,
      isA<WebworkLocationPicker>(),
      reason: 'so Settings offers Add on the desktop',
    );
    expect(
      app.actions,
      isA<TomKeyFilePicker>(),
      reason: 'so the Keys editors offer a key file',
    );

    app.workspace.setActivityArea(WebworkActivityArea.settings);
    // The Settings activity opens the page in the editing area (wonetestb12).
    app.workspace.openSettings();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('webwork-settings-location-add')),
      findsOneWidget,
    );
    final setKey = find.byKey(const Key('webwork-settings-key-set-documents'));
    await tester.ensureVisible(setKey);
    await tester.pumpAndSettle();
    await tester.tap(setKey);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('webwork-settings-key-keyfile')),
      findsOneWidget,
      reason: 'the host picker reaches the dialog',
    );
    await tester.tap(find.byKey(const Key('webwork-settings-key-cancel')));
    await tester.pumpAndSettle();

    // The place picker: the tier sheet, then the platform directory dialog.
    final registry = TomInMemoryLocationRegistry();
    final actions = WebworkLocalFileActions(
      app,
      pickers: const _Pickers(),
      locations: registry,
    );
    final picked = actions.pickLocation(tester.element(shell));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-location-picker')), findsOneWidget);
    expect(
      find.byKey(const Key('webwork-location-elsewhere-localFolder')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('webwork-location-elsewhere-gitHub')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const Key('webwork-location-elsewhere-localFolder')),
    );
    await tester.pumpAndSettle();
    expect(
      await picked,
      const TomStorageLocation(
        displayName: 'Notes',
        locator: '/Users/me/Documents/Notes',
      ),
    );
    expect(
      await actions.registerLocation(
        const TomStorageLocation(
          displayName: 'My notes',
          locator: '/Users/me/Documents/Notes',
        ),
      ),
      isFalse,
      reason: 'an in-session registry says so',
    );
    expect(registry.locations.single.displayName, 'My notes');

    final file = await actions.pickKeyFile(tester.element(shell));
    expect(file!.locator, '/Users/me/keys/master.keyx');
    expect(file.name, 'master.keyx');
  });
}
