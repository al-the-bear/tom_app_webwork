/// woneprpd155 — a locked settings container, through the shipped root.
///
/// The shell's banner and dialog are tested against a fake in
/// `tom_webwork_ui`; what only this root can show is the join: that a real
/// wiped keychain puts the Settings area into the locked state, that starting
/// fresh keeps the old file where a restored keychain could still open it, and
/// that the next launch is writable.
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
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
    '${dir.path}/ztmp/woneprpd155',
  )..createSync(recursive: true)).createTempSync('app-');
}

Future<void> _boot(
  WidgetTester tester,
  Directory dir,
  TomSecretStore secrets,
) async {
  await tester.pumpWidget(
    WebworkApp(
      key: UniqueKey(),
      auditLog: AgentMemoryAuditLog(),
      aiTransports: (_) => const [],
      secrets: secrets,
      dataDirectory: dir.path,
    ),
  );
  await tester.pumpAndSettle();
}

WebworkSettingsStorageStatus _status(WidgetTester tester) => WebworkAppState.of(
  tester.element(find.byType(WebworkShell)),
).settingsStorage!;

void main() {
  testWidgets(
    'WONEPRPD155-A1: a wiped keychain shows the locked state; starting '
    'fresh keeps the old file and the next launch is writable [1001]',
    (tester) async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      final container = '${dir.path}/$webworkSettingsFileName';

      // A real container with a real setting in it, under the first keychain.
      await tester.runAsync(() async {
        final seeded = await WebworkAppSettings.local(
          keys: TomKdbxKeyProvider(),
          secrets: TomInMemorySecretStore(),
          directory: dir.path,
        );
        expect(
          await seeded.persistIdentity(
            const TomIdentity(displayName: 'Ada L', authorId: 'ada'),
          ),
          isTrue,
        );
      });
      final original = File(container).readAsBytesSync();

      // The keychain is gone: this launch's store is empty, so the bootstrap
      // mints a new secret under the old handle and the file refuses it.
      final afterWipe = TomInMemorySecretStore();
      await _boot(tester, dir, afterWipe);
      expect(_status(tester).state, WebworkSettingsStorageState.locked);
      expect(_status(tester).canStartFresh, isTrue);

      final backup = await tester.runAsync(
        () => _status(tester).startFresh(keepBackup: true),
      );
      await tester.pumpAndSettle();
      expect(_status(tester).state, WebworkSettingsStorageState.writable);
      expect(backup, startsWith('$container.locked-'));
      expect(
        File(backup!).readAsBytesSync(),
        original,
        reason: 'the backup is the old file, byte for byte',
      );
      expect(File(container).readAsBytesSync(), isNot(original));

      // The next launch, on the keychain as it now is.
      await _boot(tester, dir, afterWipe);
      expect(_status(tester).state, WebworkSettingsStorageState.writable);
    },
  );

  testWidgets(
    'WONEPRPD155-A2: a first launch is writable, and offers nothing to '
    'discard [1001]',
    (tester) async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      await _boot(tester, dir, TomInMemorySecretStore());
      expect(_status(tester).state, WebworkSettingsStorageState.writable);
      expect(_status(tester).canStartFresh, isFalse);
    },
  );
}
