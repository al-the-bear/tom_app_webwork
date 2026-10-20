/// woneprpd139 — the desktop root keeps the D35 §6 trail in the device's own
/// persisted stream, and binds the log it is given.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_app/src/audit_log.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

WebworkAuditEntry _entry(String op) => WebworkAuditEntry(
  op: op,
  targetId: null,
  entry: WebworkAuditEntryPoint.agent,
  scopeId: 'invocation',
  allowed: true,
  appliedAt: DateTime.now().toUtc(),
  toolName: 'webwork_list_documents',
  outcome: WebworkAuditOutcome.applied,
);

void main() {
  test('WONEPRPD139-R1: the trail is persisted under <data>/audit and survives '
      'a restart', () async {
    final dir = Directory.systemTemp.createTempSync('webwork-audit-');
    addTearDown(() => dir.deleteSync(recursive: true));

    final first = await openWebworkAuditLog(dir.path);
    expect(first, isA<WebworkMediumAuditLog>());
    first.append([_entry('one')]);
    await first.flush();
    expect(
      Directory(
        '${dir.path}/audit',
      ).listSync(recursive: true).whereType<File>(),
      hasLength(1),
    );

    final second = await openWebworkAuditLog(dir.path);
    expect([for (final e in second.entries) e.op], ['one']);
  });

  testWidgets('WONEPRPD139-R2: the root binds the log it was given', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('webwork-audit-root-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = WebworkMemoryAuditLog();

    await tester.pumpWidget(
      WebworkApp(
        auditLog: log,
        aiTransports: (_) => const [],
        secrets: TomInMemorySecretStore(),
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();

    final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
    expect(identical(app.audit, log), isTrue);
    expect(
      identical(app.scripts.audit, log),
      isTrue,
      reason: 'a script\'s agent calls land in the same log',
    );
  });
}
