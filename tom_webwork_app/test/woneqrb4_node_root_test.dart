/// woneqrb4 — the desktop root wires the Node search into the standalone
/// transport and the settings section (spec_ai_integration §2.3, §9).
///
/// The root's resolver is the one both get: it searches this machine as this
/// process sees it, honours `ai.nodePath`, and writes what it found to the
/// D3 §7 log — which is how a Finder-launched app can be asked afterwards
/// what `PATH` it got and which Node it chose. And a changed `ai.nodePath`
/// rebuilds the selector the way a changed workspace pin does, because the
/// transport keeps the Node it resolved for its lifetime.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_webwork_app/main.dart';
import 'package:tom_webwork_app/src/file_actions.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart'
    show WebworkNativeFilePickers;
import 'package:tom_webwork_ai/tom_webwork_ai.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_llm/tom_llm.dart';

/// Stands in for a transport: records the settings it was built for.
class _Built implements AgentSdkServerTransport {
  /// Lives only where it was made: its state is the test's.
  @override
  AgentSdkServerTransport Function()? get sessionCopy => null;

  _Built(this.settings);

  final WebworkAiSettings settings;
  bool closed = false;
  bool _connected = false;

  @override
  String get id => 'built:${settings.nodePath ?? '<discover>'}';

  @override
  LlmCapabilities get capabilities => const LlmCapabilities(
    canComplete: true,
    canEmbed: false,
    maxContextTokens: 1000,
  );

  @override
  bool get isConnected => _connected;

  @override
  String? get unavailableReason => null;

  @override
  String? get selectionNotice => null;

  @override
  Future<bool> probe() async => !closed;

  @override
  Future<void> connect() async => _connected = true;

  @override
  Stream<AgentSdkCompletionEvent> complete(AgentSdkCompletionRequest request) =>
      Stream.value(const AgentSdkTrailed(LlmTextDelta('ok')));

  @override
  Future<void> close() async {
    closed = true;
    _connected = false;
  }
}

/// The platform dialogs, answered by the test.
class _Pickers extends WebworkNativeFilePickers {
  const _Pickers(this.answer);
  final String? answer;

  @override
  Future<String?> executable() async => answer;
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('webwork-node-'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('WONEQRB4-40: the root\'s resolver honours ai.nodePath and logs where '
      'it looked', () async {
    final log = TomInMemoryDiagnostics();
    final resolve = webworkDesktopNodeResolver(
      const WebworkAiSettings(nodePath: '/nonexistent/webwork/node'),
      diagnostics: log,
    );
    final resolution = await resolve();

    expect(resolution.found, isFalse);
    expect(resolution.setting, '/nonexistent/webwork/node');
    expect(resolution.findings.map((f) => '$f'), [
      'LlmNodeFoundAt(LlmNodeCandidate(setting: /nonexistent/webwork/node → '
          'absent))',
    ]);

    final event = log.events.single;
    expect(event.operation, 'ai.node.resolved');
    expect(event.level, TomDiagnosticLevel.warn);
    expect(event.fields['executable'], isNull);
    expect(event.fields['setting'], '/nonexistent/webwork/node');
    expect(event.fields['findings'], [
      for (final f in resolution.findings) '$f',
    ]);
    expect(event.fields['looked'], [
      'setting: /nonexistent/webwork/node → absent',
    ]);
    expect(
      event.fields['path'],
      isA<List<String>>(),
      reason:
          'the PATH the process got is in the log, which is the whole '
          'point for an app started from Finder',
    );
  });

  test('WONEQRB4-41: without a setting the resolver searches this machine, '
      'and says so at info when it finds one', () async {
    final log = TomInMemoryDiagnostics();
    final resolution = await webworkDesktopNodeResolver(
      WebworkAiSettings.defaults,
      diagnostics: log,
    )();
    final event = log.events.single;
    expect(event.fields['setting'], isNull);
    expect(resolution.looked, isNotEmpty, reason: 'it looked somewhere');
    // Whether this machine has a Node 20 is the machine's business; what the
    // root promises is that the answer and its account are logged.
    expect(
      event.level,
      resolution.found ? TomDiagnosticLevel.info : TomDiagnosticLevel.warn,
    );
    expect(event.fields['executable'], resolution.executable);
  });

  testWidgets('WONEQRB4-42: a changed ai.nodePath rebuilds the selector over '
      'the new path; a change that is neither pin nor path does not', (
    tester,
  ) async {
    final built = <_Built>[];
    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (settings) {
          final transport = _Built(settings);
          built.add(transport);
          return [transport];
        },
        secrets: TomInMemorySecretStore(),
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();
    final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
    expect([for (final t in built) t.settings.nodePath], [null]);

    app.ai.applySettings(app.ai.settings.copyWith(enabled: false));
    await tester.pumpAndSettle();
    expect(built, hasLength(1), reason: 'the switch is not the transport\'s');

    app.ai.applySettings(app.ai.settings.copyWith(nodePath: '/x/node'));
    await tester.runAsync(() async {
      for (var i = 0; i < 20 && !built.first.closed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(
      [for (final t in built) t.settings.nodePath],
      [null, '/x/node'],
      reason:
          'THE POINT: the transport keeps the Node it resolved, so a '
          'new path is a new transport',
    );
    expect(built.first.closed, isTrue);

    app.ai.applySettings(app.ai.settings.copyWith(nodePath: null));
    await tester.runAsync(() async {
      for (var i = 0; i < 20 && !built[1].closed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(
      [for (final t in built) t.settings.nodePath],
      [null, '/x/node', null],
      reason: 'back to discovery is a rebuild too',
    );
  });

  testWidgets('WONEQRB4-43: the desktop actions offer the executable dialog, '
      'through the platform pickers', (tester) async {
    await tester.pumpWidget(
      WebworkApp(
        auditLog: AgentMemoryAuditLog(),
        aiTransports: (_) => const [],
        secrets: TomInMemorySecretStore(),
        dataDirectory: dir.path,
      ),
    );
    await tester.pumpAndSettle();
    final app = WebworkAppState.of(tester.element(find.byType(WebworkShell)));
    expect(
      app.actions,
      isA<WebworkExecutablePicker>(),
      reason: 'so the settings section offers Choose on the desktop',
    );

    final actions = webworkDesktopFileActions(
      app,
      pickers: const _Pickers('/opt/homebrew/bin/node'),
    );
    expect(
      await actions.pickExecutable(tester.element(find.byType(WebworkShell))),
      '/opt/homebrew/bin/node',
    );
  });
}
