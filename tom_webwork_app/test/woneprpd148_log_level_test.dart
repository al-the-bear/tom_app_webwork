/// woneprpd148 — the D3 §7.1 log's level is a device setting.
///
/// `debug` was unreachable in any shipped build: the file sink excluded it by
/// default and the root never said otherwise, so a support request that needed
/// verbose output had no answer except a rebuild. The level now lives in the
/// device file beside the path, is read where the path is read, and is set from
/// the Settings area's Diagnostics section — which calls the shell-facing log's
/// `setLevel`, the join these cases drive through the shipped root.
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_agent_tools/tom_core_agent_tools.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_webwork_app/main.dart';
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
    '${dir.path}/ztmp/woneprpd148',
  )..createSync(recursive: true)).createTempSync('app-');
}

TomDeviceSettings _device(Directory dir) => TomDeviceSettings(
  locator: '${dir.path}/${WebworkDeviceKeys.fileName}',
  storage: const TomLocalFileSystemStorage(),
);

Future<void> _boot(WidgetTester tester, Directory dir) async {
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
}

WebworkAppState _app(WidgetTester tester) =>
    WebworkAppState.of(tester.element(find.byType(WebworkShell)));

TomDiagnosticEvent _debug(String operation) => TomDiagnosticEvent(
  operation: operation,
  level: TomDiagnosticLevel.debug,
  fields: const {},
);

void main() {
  testWidgets(
    'WONEPRPD148-A1: an unconfigured machine gets info, and debug lines '
    'are not written [1001]',
    (tester) async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      await _boot(tester, dir);
      final app = _app(tester);

      expect(app.diagnosticsLog!.level, TomDiagnosticLevel.info);
      app.diagnostics.log(_debug('d148.unconfigured'));
      app.diagnostics.log(
        TomDiagnosticEvent(operation: 'd148.info', fields: const {}),
      );
      final raw = File(app.diagnosticsLog!.path).readAsStringSync();
      expect(raw, contains('d148.info'));
      expect(raw, isNot(contains('d148.unconfigured')));

      // The default is not written down: an unconfigured machine's file states
      // no level, which is also what setting it back to info leaves.
      final device = _device(dir);
      await tester.runAsync(device.load);
      expect(device.keys, isNot(contains('diagnosticsLogLevel')));
    },
  );

  testWidgets(
    'WONEPRPD148-A2: a device file stating debug produces debug lines '
    '[1001]',
    (tester) async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      final seed = _device(dir);
      await tester.runAsync(() async {
        await seed.load();
        seed[TomDeviceSettings.diagnosticsLogLevelKey] = 'debug';
        await seed.save();
      });

      await _boot(tester, dir);
      final app = _app(tester);
      expect(app.diagnosticsLog!.level, TomDiagnosticLevel.debug);
      app.diagnostics.log(_debug('d148.stated'));
      expect(
        File(app.diagnosticsLog!.path).readAsStringSync(),
        contains('"operation":"d148.stated"'),
      );
    },
  );

  testWidgets(
    'WONEPRPD148-A3: a level set survives a restart, and setting info back '
    'removes it [1001]',
    (tester) async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      await _boot(tester, dir);

      final saved = await tester.runAsync(
        () => _app(tester).diagnosticsLog!.setLevel(TomDiagnosticLevel.debug),
      );
      expect(saved, isTrue);
      expect(
        _app(tester).diagnosticsLog!.level,
        TomDiagnosticLevel.debug,
        reason: 'applied at once, not at the next start',
      );

      // A restart: a new root over the same data directory.
      await _boot(tester, dir);
      expect(_app(tester).diagnosticsLog!.level, TomDiagnosticLevel.debug);

      await tester.runAsync(
        () => _app(tester).diagnosticsLog!.setLevel(TomDiagnosticLevel.info),
      );
      final device = _device(dir);
      await tester.runAsync(device.load);
      expect(device.keys, isNot(contains('diagnosticsLogLevel')));
      expect(
        device.diagnosticsLogPath,
        isNotNull,
        reason: 'the path beside it is left alone',
      );
    },
  );
}
